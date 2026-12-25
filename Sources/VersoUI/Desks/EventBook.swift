import Foundation
import Observation
import VersoCore

/// A single edit survives switching tabs and closing the window. None of it belongs in saved drafts.
@MainActor @Observable
final class EventEdit {
    let id = UUID()
    var original: Occurrence
    var fields: EventFields
    // All-day events have no clock times. Keep them only as long as this editor is open.
    private var times: (start: Date, end: Date)?
    func settingAllDay(_ yes: Bool, in cal: Calendar) -> EventFields {
        var next = fields
        if yes && !fields.allDay { times = (fields.start, fields.end) }
        next.setAllDay(yes, in: cal, restoring: times)
        return next
    }

    var failure: EventProblem?
    var saving = false
    var dirty: Bool { original.fields != fields }
    var reviewing = false
    var needsDecision: Bool { dirty && (asks || failure != nil) }
    var onlyFollowing: Bool { original.requiresFollowing(fields) }
    var asks: Bool { original.series || onlyFollowing || original.guests || reviewing }

    /// Only bring across fields the user changed. A phone edit to a different field must survive.
    func review(_ latest: Occurrence) {
        guard case .changed(let newer) = failure, newer == latest, latest.editable, latest.id == original.id else { return }
        let changes = EventChanges(fields, replacing: original.fields)
        var merged = latest.fields
        if changes.title { merged.title = fields.title }
        if changes.notes { merged.notes = fields.notes }
        if changes.place { merged.place = fields.place }
        if changes.link { merged.link = fields.link }
        if changes.calendar { merged.calendar = fields.calendar }
        if changes.dates {
            (merged.start, merged.end, merged.allDay) = (fields.start, fields.end, fields.allDay)
        }
        if changes.repeats && merged.repeats != .other { merged.repeats = fields.repeats }
        if changes.alert && merged.alert != .other { merged.alert = fields.alert }
        (original, fields, failure, reviewing) = (latest, merged, nil, true)
    }
    init(_ event: Occurrence) { original = event; fields = event.fields }
}

@MainActor @Observable
final class EventBook {
    private let desk: CalendarDesk
    private let prefs: Preferences
    private let store: Store
    var revealed = false
    var selected: String?
    @ObservationIgnored var draftChanged: () -> Void = {}
    var line = "" { didSet { draftChanged() } }
    var adding = false
    var edit: EventEdit?
    private var hiddenEdits: [EventEdit] = []
    var day: Date?
    private(set) var version = 0
    @ObservationIgnored private var typing: Task<Void, Never>?
    @ObservationIgnored private var writes: [UUID: Task<Void, Never>] = [:]
    private var pending: Deletion?
    private var removing: [UUID: Deletion] = [:]
    @ObservationIgnored private var departure: Task<Void, Never>?

    init(_ desk: CalendarDesk, _ prefs: Preferences, _ store: Store) {
        (self.desk, self.prefs, self.store) = (desk, prefs, store)
    }

    struct Privacy: Equatable {
        var allowed: Set<String>, hidden: Set<String>
        var searchable: Set<String> { allowed.subtracting(hidden) }
    }

    func privacy(at now: Date) -> Privacy {
        guard desk.access == .full else { return Privacy(allowed: [], hidden: []) }
        let choices = prefs.calendarChoices
        let hide = !revealed && choices.opens(.personal, after: now, chosen: desk.chosen, calendar: store.calendar) != nil
        var result = Privacy(allowed: [], hidden: [])
        for account in desk.accounts {
            if let choice = choices.accounts[account.id], choice.profile == nil { continue }
            result.allowed.insert(account.id)
            if hide && choices.accounts[account.id]?.profile != .work { result.hidden.insert(account.id) }
        }
        return result
    }

    var writable: [EventCalendar] {
        let allowed = privacy(at: desk.clock()).allowed
        return desk.calendars.filter { $0.writable && (desk.access == .addOnly || allowed.contains($0.account)) }
    }

    var destination: EventCalendar? {
        let choices = writable
        return choices.first { $0.id == (selected ?? desk.lastCalendar) } ?? choices.first(where: \.preferred) ?? choices.first
    }

    /// Owned by the window that asked. A different day, permission or query cancels the old request.
    struct Request: Equatable {
        let range: DateInterval, accounts: Set<String>, text: String, revision: Int, version: Int, zone: String
    }

    func request(_ range: DateInterval, accounts: Set<String>, text: String = "") -> Request {
        Request(range: range, accounts: accounts, text: text, revision: desk.revision, version: version, zone: store.calendar.timeZone.identifier)
    }

    func read(_ query: Request) async -> EventPage {
        guard !query.accounts.isEmpty, let source = desk.events, desk.access == .full else { return EventPage() }
        return await source.page(query.range, matching: query.text, accounts: query.accounts)
    }

    /// A read already under way when Calendar confirmed a deletion can still contain that row.
    func accept(_ query: Request) -> Bool {
        guard !Task.isCancelled, query.version == version, query.revision == desk.revision else { return false }
        if !removing.isEmpty { removing = removing.filter { !$0.value.finished } }
        return true
    }

    private func write(_ body: @escaping @MainActor () async -> Void) {
        let id = UUID()
        writes[id] = Task {
            await body()
            writes[id] = nil
            if writes.isEmpty { departure?.cancel() }
        }
    }

    private func changed() {
        version += 1
        desk.lookSoon()
    }

    private func report(_ problem: EventProblem) {
        store.problem = problem.message
        changed()
    }

    func add(_ parsed: QuickParse.Event, text: String, saved: @escaping (Date) -> Void) {
        guard !adding else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, store.accepts(text, as: "event") else { return }
        guard let source = desk.events, let target = destination else { return report(.missingCalendar) }
        let fields = EventFields(parsed, into: target.id, in: store.calendar)
        adding = true
        write {
            defer { self.adding = false }
            do { try await source.add(fields) }
            catch { self.report(error as? EventProblem ?? .refused); return }
            if target.id != EventCalendar.system { self.desk.lastCalendar = target.id }
            self.changed()
            saved(self.store.calendar.startOfDay(for: fields.start))
        }
    }

    func open(_ event: Occurrence) {
        guard privacy(at: desk.clock()).searchable.contains(event.account), !hidden(event) else { return }
        guard edit?.saving != true, edit?.dirty != true else {
            store.problem = "Finish the open event before changing another one."
            return
        }
        edit = EventEdit(event)
    }

    /// An account can disappear while somebody is still typing. Hold those words off screen until it returns.
    func checkVisibility(_ visible: Set<String>, model: AppModel) {
        if let current = edit, !visible.contains(current.original.account) {
            typing?.cancel()
            for key in Array(model.unsaved.keys) where key.hasPrefix("event-\(current.id)-") { model.commit(key) }
            edit = nil
            if current.dirty {
                current.reviewing = true
                hiddenEdits.append(current)
                if !current.saving { store.problem = "An event has unsaved changes. Show its calendar again to finish editing." }
            }
        }
        hiddenEdits.removeAll { !$0.dirty }
        if edit == nil, let i = hiddenEdits.firstIndex(where: { visible.contains($0.original.account) }) {
            edit = hiddenEdits.remove(at: i)
        }
    }

    func update(_ current: EventEdit, afterTyping: Bool = false, _ change: (inout EventFields) -> Void) {
        guard current === edit, current.original.editable else { return }
        typing?.cancel()
        change(&current.fields)
        guard !current.asks, current.failure == nil, current.dirty else { return }
        // AutosavingText already waited for the last keystroke.
        if afterTyping { save(current, span: .one); return }
        typing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.save(current, span: .one) }
        }
    }

    func discard(_ current: EventEdit) {
        guard edit === current, !current.saving else { return }
        typing?.cancel()
        edit = nil
    }

    func flush() {
        typing?.cancel()
        if let edit, !edit.asks, edit.failure == nil { save(edit, span: .one) }
    }

    func save(_ current: EventEdit, span: EventSpan) {
        guard current === edit, current.original.editable, current.dirty, !current.saving else { return }
        guard span == .following || !current.onlyFollowing,
              privacy(at: desk.clock()).searchable.contains(current.original.account) else { return }
        if case .changed = current.failure { return }
        typing?.cancel()
        let fields = current.fields, old = current.original
        // Validation failures also need an explicit way to retry or discard.
        current.reviewing = true
        guard let source = desk.events, writable.contains(where: { $0.id == fields.calendar }) else { report(.missingCalendar); return }
        guard [fields.title, fields.place, fields.link, fields.notes].allSatisfy({ store.accepts($0, as: "event field") }) else { return }
        guard !fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { store.problem = "Give the event a title."; return }
        guard fields.link == old.fields.link || fields.link.isEmpty || fields.webLink != nil else { store.problem = "Use a link starting with https:// or http://."; return }
        guard fields.until(store.calendar) > fields.start else { store.problem = "Choose an end after the start."; return }
        current.reviewing = false
        current.saving = true
        write {
            do {
                let new = try await source.change(old, to: fields, span: span)
                current.original = new
                if current.fields == fields { current.fields = new.fields }
                current.failure = nil
                current.reviewing = false
                current.saving = false
                if !current.dirty { self.hiddenEdits.removeAll { $0 === current } }
                self.changed()
                // Typing may have continued while EventKit was busy.
                if current === self.edit, current.dirty, !current.asks { self.flush() }
            } catch {
                current.saving = false
                let problem = error as? EventProblem ?? .refused
                current.failure = problem
                self.report(problem)
            }
        }
    }

    /// Keep the original and its exceptions in Calendar until Undo is gone.
    private struct Deletion {
        let original: Occurrence, span: EventSpan, notice: UUID
        var finished = false
        func includes(_ event: Occurrence) -> Bool {
            event.id == original.id || span == .following && original.id.item == event.id.item && event.id.start >= original.id.start
        }
    }

    func hidden(_ event: Occurrence) -> Bool {
        pending?.includes(event) == true || removing.values.contains { $0.includes(event) }
    }

    func delete(_ event: Occurrence, span: EventSpan, model: AppModel) {
        guard event.editable, !hidden(event), privacy(at: desk.clock()).searchable.contains(event.account),
              edit?.dirty != true, edit?.saving != true else { return }
        edit = nil
        model.say("Event deleted") { [weak self] in self?.pending = nil }
        if let notice = model.toast?.id { pending = Deletion(original: event, span: span, notice: notice) }
    }

    func isNotice(_ id: UUID?) -> Bool { id != nil && pending?.notice == id }

    func finishDeletion(_ notice: UUID? = nil) {
        guard let deletion = pending, notice == nil || notice == deletion.notice else { return }
        pending = nil
        guard let source = desk.events else { return report(.refused) }
        removing[deletion.notice] = deletion
        write {
            do {
                try await source.remove(deletion.original, span: deletion.span)
                self.removing[deletion.notice]?.finished = true
                self.changed()
            } catch {
                self.removing[deletion.notice] = nil
                self.report(error as? EventProblem ?? .refused)
            }
        }
    }

    func canRevealEdit(_ privacy: Privacy) -> Bool {
        hiddenEdits.contains { $0.dirty && privacy.hidden.contains($0.original.account) }
    }

    var unfinished: Bool { edit?.needsDecision == true || hiddenEdits.contains { $0.dirty } }
    var busy: Bool { pending != nil || !writes.isEmpty || unfinished }

    func finishEdit(_ current: EventEdit) async -> Bool {
        while current.saving, let write = writes.values.first { await write.value }
        return !current.dirty
    }

    /// How many seconds quitting waits for a calendar.
    nonisolated static let patience = 5.0

    /// Wait only for writes already requested. A stalled calendar must not block a restart or an update.
    func finish(byHand: Bool, limit: Duration = .seconds(patience)) async -> Bool {
        flush()
        finishDeletion()
        if !writes.isEmpty {
            let timer = Task<Void, Never> { try? await Task.sleep(for: limit) }
            departure = timer
            await timer.value
            departure = nil
        }
        return !byHand || !writes.isEmpty || !unfinished
    }
}
