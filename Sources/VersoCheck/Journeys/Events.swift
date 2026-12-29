import AppKit
@testable import VersoCore
@testable import VersoUI

extension PretendCalendars: EventSource {
    func destinations() async -> [EventCalendar] {
        if allowed == .addOnly { return books.isEmpty ? [] : [EventCalendar(id: EventCalendar.system, account: "", title: "Default")] }
        return allowed == .full ? books : []
    }

    func page(_ range: DateInterval, matching text: String, accounts: Set<String>) async -> EventPage {
        guard allowed == .full else { return EventPage() }
        ranges.append(range)
        let visible = entries.filter {
            !declined.contains($0.id) && accounts.contains($0.account) && $0.fields.start < range.end && $0.fields.until(.current.gregorian) > range.start &&
            (text.isEmpty || $0.fields.title.localizedCaseInsensitiveContains(text) || $0.fields.place.localizedCaseInsensitiveContains(text))
        }
        if readDelay > .zero { try? await Task.sleep(for: readDelay) }
        var page = EventPage(events: visible)
        page.order(searching: !text.isEmpty, now: .now)
        if page.events.count > EventPage.limit {
            page.events.removeSubrange(EventPage.limit...)
            page.incomplete = true
        }
        return page
    }

    private func destination(_ id: String) throws(EventProblem) -> EventCalendar {
        guard !refuses else { throw .rejected }
        if allowed == .addOnly, id == EventCalendar.system, let first = books.first(where: \.writable) { return first }
        guard allowed == .full, let target = books.first(where: { $0.id == id && $0.writable }) else { throw .missingCalendar }
        return target
    }

    func add(_ fields: EventFields) async throws(EventProblem) {
        let target = try destination(fields.calendar)
        var f = fields
        f.calendar = target.id
        let id = Occurrence.ID(item: UUID().uuidString, start: f.start)
        entries.append(Occurrence(id: id, account: target.account, fields: f))
        saved(id)
    }

    /// A sync provider rewrites its timestamp shortly after each save.
    private func saved(_ id: Occurrence.ID) {
        writes += 1
        change { uploaded[id] = nil }
        Task {
            try? await Task.sleep(for: .milliseconds(40))
            change { uploaded[id] = .now }
        }
    }

    private func check(_ event: Occurrence) throws(EventProblem) {
        guard allowed == .full else { throw .refused }
        guard !refuses else { throw .rejected }
        try event.check(entries.first { $0.id == event.id })
    }

    func change(_ original: Occurrence, to fields: EventFields, span: EventSpan) async throws(EventProblem) -> Occurrence {
        try check(original)
        let target = try destination(fields.calendar)
        var result = original
        for index in entries.indices {
            let id = entries[index].id
            guard id == original.id || span == .following && id.item == original.id.item && id.start > original.id.start else { continue }
            var f = fields
            f.move(to: fields.start + id.start.timeIntervalSince(original.id.start), in: .current.gregorian)
            entries[index].fields = f
            entries[index].id.start = f.start
            entries[index].account = target.account
            if id == original.id { result = entries[index] }
        }
        saved(result.id)
        return result
    }

    func remove(_ original: Occurrence, span: EventSpan) async throws(EventProblem) {
        try? await Task.sleep(for: removalDelay)
        try check(original)
        entries.removeAll { $0.id == original.id || span == .following && $0.id.item == original.id.item && $0.id.start > original.id.start }
        writes += 1
        change {}
    }

    func fill(_ model: AppModel, count: Int) {
        let cal = model.calendar, today = cal.startOfDay(for: .now)
        accounts = [Self.office, Self.google]
        books = [EventCalendar(id: "office", account: Self.office.id, title: "Studio", preferred: true),
                 EventCalendar(id: "team", account: Self.office.id, title: "Design", red: 0.93, green: 0.57, blue: 0.32),
                 EventCalendar(id: "own", account: Self.google.id, title: "Home"),
                 EventCalendar(id: "days", account: Self.office.id, title: "Holidays", writable: false)]
        allowed = .full
        model.calendars.source = self
        model.calendars.claim([Self.office], .work)
        model.calendars.claim([Self.google], .personal)
        let names = ["Planning day", "Review the sketches", "Lunch with Anna", "Print samples", "Exhibition opening", "Visit the gallery"]
        entries = (0..<count).map { i in
            let day = cal.date(byAdding: .day, value: i / 3, to: today) ?? today
            let start = i == 0 ? day : cal.date(byAdding: .hour, value: [9, 11, 13][i % 3], to: day) ?? day
            let title = i >= names.count ? "Workshop \(i)" : names[i]
            let f = EventFields(calendar: books[i % 2].id, title: title, start: start, end: i == 0 ? start : start + 3600,
                                allDay: i == 0, place: i == 2 ? "Cafe Zoe" : i % 2 == 1 ? "North studio" : "")
            return Occurrence(id: .init(item: "item-\(i)", start: start), account: Self.office.id, fields: f)
        }
    }
}

/// A delayed reply needs the main queue even while AppKit is waiting for it.
@MainActor final class Quitting: NSObject, NSApplicationDelegate {
    private var signals: [any DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        signals = VersoApp.quitOnSignal()
        print("ready")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            print("reply")
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

extension Drive {
    static func quittingDuringAnUpdate() async throws {
        let child = Process(), pipe = Pipe()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["quit-on-signal"]
        child.standardOutput = pipe
        try child.run()
        defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
        let output = pipe.fileHandleForReading
        var listener = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
        await eventually("the child listens for an update") { poll(&listener, 1, 0) > 0 }
        guard listener.revents != 0, output.availableData == Data("ready\n".utf8) else { return expect(false, "ready to quit") }
        guard child.isRunning else { return expect(false, "the child waits for a signal") }
        child.terminate()
        await eventually("an update can wait for a save and still quit", seconds: 4) { !child.isRunning }
        if !child.isRunning {
            expect(child.terminationStatus == 0 && output.readDataToEndOfFile() == Data("reply\n".utf8), "AppKit received the reply")
        }
    }

    static func events() async throws {
        let controller = try await makeController(demo: false, line: PretendLine()), mac = PretendCalendars()
        defer { finish(controller) }
        let model = controller.model, desk = model.calendars, book = model.events, cal = model.calendar
        let hands: Hands
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.prefs.wrapsUp = false
        desk.source = mac
        desk.patience = .milliseconds(60)
        controller.start()
        controller.showPanel(.calendar)
        guard let panel = controller.panel else { return expect(false, "Calendar opens") }
        hands = Hands(window: panel)
        expect(await hands.sees("Connect calendars"), "access starts with a button")
        expect(mac.asked == 0 && mac.ranges.isEmpty, "opening Calendar asks nothing")
        await hands.click("Connect calendars")
        await eventually("access only by request") { mac.asked == 1 && desk.access == .full }
        expect(await hands.sees("No calendars yet"), "a Mac without calendars")
        for access in [CalendarAccess.managed, .refused, .unasked] {
            mac.allowed = access
            await desk.look()
            expect(book.writable.isEmpty && model.eventPrivacy.allowed.isEmpty, "nothing to read or write with \(access)")
        }
        mac.fill(model, count: 6)
        await desk.look()
        await eventually("a day and a fortnight") { !mac.ranges.isEmpty && hands.find("Review the sketches") != nil }
        expect(book.destination?.id == "office" && !book.writable.contains { $0.id == "days" }, "the system default and no read-only choices")
        guard let sample = mac.entries.first else { return expect(false, "sample event") }
        if let range = mac.ranges.last {
            expect(range.start == cal.dateInterval(of: .weekOfYear, for: .now)?.start && range.end == cal.date(byAdding: .day, value: 14, to: cal.startOfDay(for: .now)), "only the week strip and the visible fortnight")
        }
        desk.chosen = .work
        await pause(150)
        expect(hands.find("Private events are hidden") == nil, "no privacy notice without a private event on the page")
        await hands.click("Next week")
        await eventually("the strip visits another week") { book.day != nil }
        await hands.click("Previous week")
        await hands.click("Previous week")
        expect((book.day ?? .now) < sample.id.start, "including the past")
        await hands.click("Go to today")
        model.focusRequest += 1
        await pause(250)
        await hands.type("Sketch tomorrow 1pm at West Hall")
        expect(await hands.sees("West Hall"), "the preview includes the place")
        mac.refuses = true
        await hands.enter()
        await eventually("a refusal keeps the line") { model.store.problem != nil && !book.line.isEmpty && mac.entries.count == 6 }
        mac.refuses = false
        model.store.problem = nil
        book.selected = "team"
        await pause(180)
        model.focusRequest += 1
        await pause(160)
        await hands.enter()
        await eventually("Return adds it to the chosen calendar once") { mac.entries.count == 7 && book.line.isEmpty && desk.lastCalendar == "team" }
        guard let added = mac.entries.last, added.fields.title == "Sketch" else { return expect(false, "the event was saved") }
        await hands.click("Sketch", role: "AXButton")
        await eventually("a click opens that occurrence") { book.edit?.original == added }
        expect(await hands.sees("Back") && hands.find("Save", role: "AXButton") == nil, "the editor has a back arrow and no Save for ordinary changes")
        await hands.click("Back", role: "AXButton")
        await eventually("the arrow closes the editor") { book.edit == nil }
        book.open(added)
        guard let edit = book.edit else { return expect(false, "reopen for changes") }
        mac.refuses = true
        book.update(edit) { $0.title = "First draft"; $0.calendar = "office"; $0.notes = "文字" }
        model.flush()
        await eventually("a refused change keeps every field") { edit.failure == .rejected && edit.fields.notes == "文字" && mac.entries.last == added }
        model.choose(.calendar, on: false)
        expect(model.confirming == nil && model.tabs.contains(.calendar) && edit.dirty, "a refused save needs attention before switching off")
        model.confirming = nil
        mac.refuses = false
        model.store.problem = nil
        book.save(edit, span: .one)
        await eventually("retry also moves it") { mac.entries.last?.fields.calendar == "office" && !edit.dirty }
        await eventually("the provider rewrites the date after upload") { mac.uploaded[edit.original.id] != nil }
        book.update(edit) { $0.notes = "Keep typing" }
        await pause(150)
        expect(hands.find("Save", role: "AXButton") == nil, "Save never flashes during ordinary typing")
        await eventually("typing on after sync saves without conflict") { mac.entries.last?.fields.notes == "Keep typing" && !edit.dirty }
        book.update(edit) { $0.title = "Second draft" }
        mac.entries[6].fields.title = "Changed outside"
        model.flush()
        await eventually("a newer version wins and the edit stays") { edit.failure == .changed(mac.entries.last) && edit.fields.title == "Second draft" }
        expect(await hands.sees("Changed outside"), "the newer event is shown")
        book.edit = nil
        model.store.problem = nil
        let current = mac.entries[6]
        book.delete(current, span: .one, model: model)
        expect(book.hidden(current) && mac.entries.contains(current), "the row disappears before the calendar changes")
        model.choose(.calendar, on: false)
        expect(model.confirming == nil && model.tabs.contains(.calendar) && model.store.problem == nil && book.hidden(current), "Undo survives an attempt to switch off")
        await hands.click("Undo")
        expect(!book.hidden(current) && mac.entries.contains(current), "Undo needs no write")
        mac.refuses = true
        book.delete(current, span: .one, model: model)
        model.say("Another notice")
        await eventually("refusal puts the row back") { !book.hidden(current) && model.store.problem != nil && mac.entries.contains(current) }
        mac.refuses = false
        model.store.problem = nil
        book.delete(current, span: .one, model: model)
        mac.entries[6].fields.notes = "From outside"
        model.settleEvents()
        await eventually("an outside change during Undo prevents deletion") { !book.hidden(current) && model.store.problem != nil && mac.entries.count == 7 }
        model.store.problem = nil
        book.delete(mac.entries[6], span: .one, model: model)
        controller.sleep()
        await eventually("sleep completes the delete") { mac.entries.count == 6 && model.toast == nil }
        controller.showPanel(.calendar)
        await desk.look()
        await series(model, mac)
        await privacy(controller, mac, hands)
        controller.closePanel()
        mac.allowed = .addOnly
        await desk.look()
        controller.showCapture(.event)
        await pause(400)
        if let capture = controller.capture {
            let quick = Hands(window: capture)
            let before = mac.entries.count
            await quick.type("Capture on Friday at noon")
            for kind in [AppModel.CaptureKind.idea, .task, .reminder, .event, .ask, .event] {
                model.captureKind = kind
                await pause(200)
                expect(quick.find("Capture on Friday at noon") != nil, "the words stay when switching to " + kind.title)
            }
            book.line = "A line for tomorrow"
            model.saveDrafts()
            expect(!book.busy && !book.unfinished, "neither new line holds up quitting")
            let back = try await makeController(demo: false, at: controller.store.home, line: PretendLine())
            expect(back.model.events.line == book.line && back.model.captureDraft == "Capture on Friday at noon", "both composers reopen with their own words")
            book.line = ""
            await quick.enter()
            await eventually("Add Only works in quick capture") { !capture.isOpen && mac.entries.count == before + 1 }
            expect(model.store.setting("drafts")?.contains("Capture on") != true, "a sent line leaves the saved drafts immediately")
        } else { expect(false, "quick capture opens") }
        mac.allowed = .full
        mac.books.removeAll { $0.id == "team" }
        await desk.look()
        expect(book.destination?.id == "office", "a removed calendar gives way to the default")
        model.setFeature(.calendar, on: false)
        expect(!model.tabs.contains(.calendar) && !model.captureKinds.contains(.event), "Calendar can be hidden")
        model.setFeature(.calendar, on: true)
        controller.showPanel(.calendar)
        await desk.look()
        guard let reopened = mac.entries.first(where: { $0.editable && model.eventPrivacy.searchable.contains($0.account) }) else { return expect(false, "an editable event after reopening") }
        book.delete(reopened, span: .one, model: model)
        expect(book.hidden(reopened) && book.isNotice(model.toast?.id), "the live event is waiting for Undo")
        expect(await book.finish(byHand: true) && !mac.entries.contains(reopened), "quit waits for the undoable delete")
        mac.removalDelay = .milliseconds(350)
        if let slow = mac.entries.first {
            book.delete(slow, span: .one, model: model)
            expect(await book.finish(byHand: true, limit: .milliseconds(25)) && book.busy, "a slow calendar cannot keep Verso running past the limit")
            await eventually("the delayed delete finishes") { !book.busy }
        }
        mac.removalDelay = .zero
        await many(model, mac)
        await readingEvents(controller, mac, hands)
    }

    private static func readingEvents(_ controller: Controller, _ mac: PretendCalendars, _ hands: Hands) async {
        let model = controller.model, book = model.events, desk = model.calendars, cal = model.calendar
        mac.fill(model, count: 30)
        desk.chosen = .personal
        await desk.look()
        book.day = nil
        let previous = RowButtonsForTests.usesMenus
        RowButtonsForTests.usesMenus = true
        defer { RowButtonsForTests.usesMenus = previous }
        controller.showPanel(.calendar)
        expect(await hands.sees("Review the sketches"), "the calendar is back")
        await choose("Open", in: "More for this event", hands)
        expect(MenuHand.titles.contains("Delete") && book.edit != nil, "the row menu can open or delete an event")
        book.edit = nil
        await pause(400)
        var list: NSScrollView? { hands.lists.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) } }
        guard let scroll = list, let last = mac.entries.last else { return expect(false, "a long calendar") }
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 260))
        scroll.reflectScrolledClipView(scroll.contentView)
        await pause(400)
        book.delete(last, span: .one, model: model)
        await pause(400)
        let y = scroll.contentView.bounds.minY
        mac.readDelay = .milliseconds(250)
        model.settleEvents()
        await eventually("the write finishes before the next read") { !book.busy }
        expect(book.hidden(last), "the old list cannot bring a deleted row back")
        var lowest = scroll.documentView?.frame.height ?? 0
        for _ in 0..<40 { await pause(10); lowest = min(lowest, list?.documentView?.frame.height ?? 0) }
        mac.readDelay = .zero
        await eventually("the new page replaces the deleted row") { !book.hidden(last) }
        expect(y > 0 && lowest > y && abs((list?.contentView.bounds.minY ?? -1) - y) < 60, "the list keeps its place after deleting", "offset \(y) → \(list?.contentView.bounds.minY ?? -1), height \(lowest)")

        model.searchText = "workshop"
        model.isSearching = true
        // The same workshop may still be on the calendar while Search opens.
        await eventually("the search has its own results") { hands.find("Calendar  23") != nil && hands.find("Workshop 10") != nil }
        var gaps = 0
        for _ in 0..<3 {
            await desk.look()
            for _ in 0..<12 { await pause(20); if hands.find("Workshop 10") == nil { gaps += 1 } }
            await pause(500)
        }
        expect(gaps == 0, "a refresh keeps the search results in place", "\(gaps) gaps")

        let today = cal.startOfDay(for: .now)
        mac.entries = (-80...60).compactMap { i in
            cal.date(byAdding: .day, value: i, to: today).map { day in
                let start = day + 36000
                return Occurrence(id: .init(item: "daily", start: start), account: PretendCalendars.office.id,
                                  fields: EventFields(calendar: "office", title: "Standup", start: start, end: start + 900, repeats: .daily))
            }
        }
        model.searchText = "standup"
        expect(await hands.sees("Calendar  First 50 of 141"), "all matches count, even the past ones")
        guard let tomorrow = mac.entries.first(where: { cal.isDateInTomorrow($0.id.start) }) else { return expect(false, "a meeting tomorrow") }
        let next = Due(tomorrow.id.start, hasTime: true, calendar: cal).fixedLabel(now: .now, calendar: cal)
        expect(hands.things().contains { $0.label.contains("Standup") && $0.label.contains(next) }, "tomorrow’s meeting is near the top")
        model.isSearching = false
        book.open(tomorrow)
        guard let edit = book.edit else { return expect(false, "a daily meeting") }
        book.update(edit) { $0.notes = "Unfinished" }
        var asked = false
        model.actions.quitByHand = { asked = book.unfinished }
        model.showsSettings = true
        expect(VersoApp.quitQuestion().window.level.rawValue > NSWindow.Level.statusBar.rawValue, "the question is above the pinned panel")
        expect(await hands.click("Quit Verso", role: "AXButton") && asked, "quitting in Settings asks about the unfinished series")
        let calendar = edit.fields.calendar
        book.update(edit) { $0.calendar = calendar == "team" ? "office" : "team" }
        book.save(edit, span: .one)
        expect(edit.onlyFollowing && !edit.saving && edit.dirty, "one date cannot change calendars by itself")
        model.showsSettings = false
        await choose("This and all that follow", in: "Save", hands)
        expect(!MenuHand.titles.contains("Only this one"), "the menu offers only the whole series from here")
        await eventually("the rest of the series changes calendar") { mac.entries.last?.fields.calendar == edit.fields.calendar && !edit.dirty }
    }

    private static func many(_ model: AppModel, _ mac: PretendCalendars) async {
        let book = model.events, cal = model.calendar
        mac.fill(model, count: 1000)
        await model.calendars.look()
        let day = cal.startOfDay(for: .now)
        for i in mac.entries.indices {
            mac.entries[i].fields.move(to: day + Double(i * 60), in: cal)
            mac.entries[i].id.start = mac.entries[i].fields.start
        }
        mac.entries[8].fields.title = String(repeating: "朝", count: 20_000)
        mac.entries[8].fields.place = String(repeating: "ご飯", count: 8000)
        let query = book.request(cal.dateInterval(of: .day, for: day) ?? .init(start: day, duration: 1), accounts: [PretendCalendars.office.id])
        let page = await book.read(query)
        expect(page.events.count == 1000 && !page.incomplete, "a thousand events in a day")
        expect(page.events.contains { $0.fields.title.rowPreview.count == 1501 && $0.fields.place.rowPreview.count == 1501 }, "large non-English names fit in a row")
        mac.declined.insert(mac.entries[1].id)
        let visible = await book.read(query)
        let hints = await mac.look(in: [query.range])
        expect(visible.events.count == 999 && !hints.events.contains { $0.id == mac.entries[1].id.item }, "declined invitations leave the page and hints")
        mac.declined.removeAll()
        var invite = mac.entries[1]
        invite.invitation = "Organizer"
        let writes = mac.writes
        book.open(invite)
        if let edit = book.edit { book.update(edit) { $0.title = "Wrong" }; model.flush() }
        book.delete(invite, span: .one, model: model)
        expect(mac.writes == writes && !book.hidden(invite) && book.edit?.dirty == false, "invitations can only be read")
        book.edit = nil
        let first = mac.entries[0]
        book.delete(first, span: .one, model: model)
        await eventually("when the notice times out, Calendar receives exactly one delete", seconds: 9) { mac.writes == writes + 1 && model.toast == nil && !mac.entries.contains(first) }
    }

    private static func series(_ model: AppModel, _ mac: PretendCalendars) async {
        let book = model.events
        guard var event = mac.entries.last else { return expect(false, "a meeting") }
        event.id.item = "series"
        event.fields.repeats = .weekly
        event.fields.alert = .other
        event.guests = true
        var next = event
        next.fields.move(to: event.id.start + 7 * 86400, in: model.calendar)
        next.id.start = next.fields.start
        mac.entries += [event, next]
        book.open(event)
        guard let edit = book.edit else { return expect(false, "series editor") }
        book.update(edit) { $0.title = "Later" }
        model.flush()
        expect(!edit.saving && edit.dirty, "a change with guests waits for a choice")
        expect(await !book.finish(byHand: true), "manual quit asks before losing a change awaiting a decision")
        expect(await book.finish(byHand: false), "an update never waits for a decision")
        model.saveDrafts()
        expect(model.store.setting("drafts")?.contains("Later") != true, "an existing event never joins the drafts")
        book.save(edit, span: .one)
        await eventually("only one changes") { !edit.saving && !edit.dirty && mac.entries.last == next }
        expect(edit.fields.alert == .other, "an unfamiliar alert survives")
        book.update(edit) { $0.repeats = .monthly }
        book.save(edit, span: .one)
        expect(edit.onlyFollowing && !edit.saving && edit.dirty, "a different rhythm cannot change just one occurrence")
        book.update(edit) { $0.place = "Atelier" }
        book.save(edit, span: .following)
        await eventually("following occurrences also change") { !edit.saving && mac.entries.last?.fields.place == "Atelier" && mac.entries.last?.fields.repeats == .monthly }
        book.delete(edit.original, span: .following, model: model)
        expect(book.hidden(next), "the following dates leave the list")
        model.undo()
        expect(!book.hidden(next) && mac.entries.count == 8, "the series and its exceptions are untouched")
        if let last = mac.entries.last {
            book.delete(last, span: .one, model: model)
            book.delete(edit.original, span: .following, model: model)
            await eventually("the next delete commits the previous one") { mac.entries.count == 7 }
            model.settleEvents()
            await eventually("the second deletion finishes too") { mac.entries.count == 6 }
        }
    }

    private static func privacy(_ controller: Controller, _ mac: PretendCalendars, _ hands: Hands) async {
        let model = controller.model, book = model.events, desk = model.calendars
        guard var event = mac.entries.first else { return expect(false, "a private sample") }
        event.account = PretendCalendars.google.id
        event.id.item = "private"
        event.fields.calendar = "own"
        event.fields.title = "Checkup"
        event.fields.place = "West clinic"
        desk.chosen = .work
        mac.entries.append(event)
        book.day = nil
        await desk.look()
        expect(await hands.sees("Private") && hands.find("Checkup") == nil && hands.find("West clinic") == nil, "no private title or place at work")
        expect(hands.find("Private events are hidden") != nil, "a private row brings the Show button")
        model.searchText = "clinic"
        model.isSearching = true
        await pause(550)
        expect(hands.find("Checkup") == nil, "search cannot give a private match away")
        model.isSearching = false
        await hands.click("Show", role: "AXButton")
        expect(await hands.sees("Checkup"), "one click reveals them")
        book.open(event)
        await pause(150)
        desk.claim([PretendCalendars.google], nil)
        await eventually("turning an account off closes its editor") { book.edit == nil }
        desk.claim([PretendCalendars.google], .personal)
        book.open(event)
        if let privateEdit = book.edit {
            book.update(privateEdit) { $0.notes = "Still here" }
            book.revealed = false
            await eventually("private changes are held off screen") { book.edit == nil && book.unfinished && model.store.problem != nil }
            expect(mac.entries.last == event && hands.find("Still here") == nil, "hidden edits are neither shown nor sent")
            model.store.problem = nil
            book.day = model.calendar.date(byAdding: .month, value: 2, to: .now)
            await pause(400)
            expect(await hands.click("Show", role: "AXButton"), "Show reaches a held edit on another day")
            await eventually("revealing the calendar restores unsaved words for review") { book.edit?.fields.notes == "Still here" && privateEdit.needsDecision }
            book.discard(privateEdit)
        } else { expect(false, "open the private event again") }
        book.day = nil
        for action in ["lock", "close", "sleep"] {
            guard let latest = mac.entries.last else { break }
            book.revealed = true
            book.open(latest)
            guard let edit = book.edit else { return expect(false, "an open private edit") }
            book.update(edit) { $0.notes = action }
            switch action {
            case "lock": controller.lockChanged(true)
            case "close": controller.closePanel()
            default: controller.sleep()
            }
            expect(!book.revealed, "private events hide on " + action)
            await eventually("the last words are saved before " + action, seconds: 2) { mac.entries.last?.fields.notes == action }
            controller.lockChanged(false)
            controller.showPanel(.calendar)
            book.revealed = true
            await pause(200)
            if let open = book.edit { book.discard(open) }
            model.store.problem = nil
        }
        model.isSearching = true
        expect(await hands.sees("Checkup"), "search finds places after Show")
        model.isSearching = false
        controller.closePanel()
        expect(!book.revealed, "closing hides private details again")
        desk.chosen = nil
        let work = Due(year: 2026, month: 12, day: 23, minutes: 660).date(calendar: model.calendar)
        let today = Due(work, hasTime: false, calendar: model.calendar)
        expect(book.privacy(at: work).hidden.contains(event.account), "a work morning")
        if let day = DayOff(today, through: today, title: "Day off") { _ = desk.add(day) }
        expect(book.privacy(at: work).searchable.contains(event.account), "a day off")
        desk.forget(event.account)
        desk.chosen = .work
        expect(book.privacy(at: work).hidden.contains(event.account), "an unsorted account is private")
        desk.claim([PretendCalendars.google], nil)
        expect(!book.privacy(at: work).allowed.contains(event.account), "off is absent")
    }
}
