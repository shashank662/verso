import AppKit
import Observation
import VersoCore

extension Watch {
    var pinServer: String? {
        guard case .gitlab(let server) = source, hasHeaders, GitLab.isSafe(server) else { return nil }
        return server
    }
}

/// Borrows the watch’s sign-in and its wake-ups. Nothing it hears goes into the history or the alerts.
@MainActor @Observable
final class PinDesk {
    private let store: Store, prefs: Preferences
    private let secrets: any Secrets
    @ObservationIgnored var get: Pin.Source.Get = { try await Fetcher.shared.get($0, headers: $1) }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var stopped = false
    @ObservationIgnored var clock: () -> Date = { .now }
    @ObservationIgnored private var last = Date.distantPast
    @ObservationIgnored private weak var menu: NSMenu?
    private(set) var asleep = false
    private(set) var asking = false
    /// The server somebody is choosing from.
    var picking: String?
    /// What there is to choose from before anybody has typed, by server.
    private(set) var offers = [String: [Pin]]()
    private(set) var trouble: Pin.Problem?
    @ObservationIgnored private var offeredAt = [String: Date]()
    @ObservationIgnored private var previewedAt = Date.distantPast
    @ObservationIgnored private var offering: Task<Void, Never>?
    private struct Reading {
        var watch: Int, version: Int, state: Pin.State? = nil, read: Date? = nil, problem: Pin.Problem? = nil
    }
    private var readings = [Pin: Reading]()

    init(_ store: Store, _ prefs: Preferences, _ engine: WatchEngine) {
        (self.store, self.prefs, secrets) = (store, prefs, engine.secrets)
        engine.checkedGitLab = { [weak self] in self?.look() }
    }

    var servers: [String] {
        var seen = Set<String>()
        return store.watches.compactMap(\.pinServer).filter { seen.insert($0).inserted }
    }
    private func watch(_ server: String) -> Watch? { store.watches.first { $0.source == .gitlab(server: server) && $0.hasHeaders } }
    var visible: [Pin] { prefs.pins.filter { watch($0.server) != nil } }
    private func reading(_ pin: Pin) -> Reading? {
        guard let reading = readings[pin], let watch = watch(pin.server), watch.id == reading.watch, watch.headerVersion == reading.version else { return nil }
        return reading
    }
    func state(_ pin: Pin) -> Pin.State? { reading(pin)?.state }
    func word(_ pin: Pin) -> String { state(pin)?.word ?? (reading(pin)?.problem == nil ? "Asking GitLab…" : "Unknown") }
    func problem(now: Date) -> String? {
        let failed = visible.compactMap(reading).filter { $0.problem != nil }
        guard let reason = failed.first?.problem else { return nil }
        return reason.rawValue + (failed.compactMap(\.read).min().map { ". Last checked " + WatchRow.ago($0, now: now) } ?? "")
    }

    private func cancel() { work?.cancel(); work = nil; asking = false }
    func sleep() { asleep = true; cancel(); offering?.cancel(); offering = nil }
    func wake() { if !stopped { asleep = false } }
    func stop() { stopped = true; sleep() }

    func look(ifOlderThan age: TimeInterval = 0) {
        guard !asking, !asleep, !prefs.pins.isEmpty else { return }
        let pins = visible
        guard !pins.isEmpty, age == 0 || clock().timeIntervalSince(last) >= age || pins.contains(where: { reading($0) == nil }) else { return }
        asking = true
        let groups = Dictionary(grouping: pins, by: \.server)
        work = Task {
            await withTaskGroup(of: (Watch, Pin.Answers).self) { group in
                for (server, pins) in groups {
                    guard let watch = watch(server) else { continue }
                    let source = Pin.Source(watch, secrets: secrets, get: get)
                    group.addTask { (watch, await source.look(pins)) }
                }
                for await (started, answers) in group {
                    // A cancelled request can still answer, even after a new one has finished.
                    guard !Task.isCancelled else { return }
                    keep(answers, from: started)
                    updateMenu()
                }
            }
            if !Task.isCancelled { last = clock(); asking = false; work = nil }
        }
    }

    private func keep(_ answers: Pin.Answers, from started: Watch) {
        for (pin, answer) in answers {
            guard let current = watch(pin.server), current.id == started.id, current.headerVersion == started.headerVersion else { continue }
            var result = reading(pin) ?? Reading(watch: current.id, version: current.headerVersion)
            switch answer {
            case .success(let state): (result.state, result.read, result.problem) = (state, .now, nil)
            case .failure(let error): result.problem = error
            }
            readings[pin] = result
        }
    }

    // MARK: Choosing

    /// GitLab takes seconds to list projects. So this is asked for as soon as somebody may want to choose, and kept for a while. With it
    /// comes how the likely ones are doing, which is to be seen before anything is pinned.
    func prepare(_ server: String) {
        let now = clock(), isOld = now.timeIntervalSince(offeredAt[server] ?? .distantPast) > 300
        guard !asleep, offering == nil, watch(server) != nil, isOld || now.timeIntervalSince(previewedAt) >= 30 else { return }
        if offers[server] == nil { trouble = nil }
        offering = Task {
            do throws(Pin.Problem) {
                if isOld {
                    let pins = try await choices("", server: server)
                    guard !Task.isCancelled else { return }
                    (offers[server], offeredAt[server], trouble) = (pins, clock(), nil)
                }
                if let watch = watch(server), let offer = offers[server] {
                    let answers = await Pin.Source(watch, secrets: secrets, get: get).look(Array(offer.prefix(Pin.likely)))
                    guard !Task.isCancelled else { return }
                    keep(answers.filter { if case .success = $0.value { true } else { false } }, from: watch)
                    previewedAt = clock()
                }
            } catch { if !Task.isCancelled { trouble = error } }
            if !Task.isCancelled { offering = nil }
        }
    }

    func choices(_ text: String, server: String) async throws(Pin.Problem) -> [Pin] {
        guard !asleep, let watch = watch(server) else { throw .connect }
        let choices = try await Pin.Source(watch, secrets: secrets, get: get).choices(text)
        guard !asleep, let current = self.watch(server), current.id == watch.id, current.headerVersion == watch.headerVersion else { throw .connect }
        return choices
    }

    func toggle(_ pin: Pin, model: AppModel) {
        guard watch(pin.server) != nil else { return }
        var list = prefs.pins
        if let index = list.firstIndex(of: pin) {
            list.remove(at: index)
            prefs.savePins(list)
            guard prefs.pins == list else { return }
            // Still among the suggestions, so how it is doing can still be seen.
            if offers[pin.server]?.contains(pin) != true { readings[pin] = nil }
            if asking { cancel(); look() }
            model.say("Pipeline unpinned") { [weak self] in self?.insert(pin, at: index) }
        } else if list.count == Pin.limit { model.say("You can pin up to eight pipelines.") }
        else { insert(pin, at: list.count) }
    }

    private func insert(_ pin: Pin, at index: Int) {
        var list = prefs.pins
        guard list.count < Pin.limit, !list.contains(pin) else { return }
        list.insert(pin, at: min(index, list.count))
        prefs.savePins(list)
        cancel()
        look()
    }

    // MARK: The figure’s menu

    func add(to menu: NSMenu, model: AppModel) {
        let pins = visible
        guard !pins.isEmpty else { return }
        self.menu = menu
        for pin in pins {
            let item = MenuAction.item("", keys: nil) { [weak self, weak model] in if let url = self?.state(pin)?.link { model?.visit(url) } }
            item.identifier = NSUserInterfaceItemIdentifier(pin.server + ":" + pin.project + ":" + (pin.ref ?? ""))
            menu.addItem(item)
        }
        menu.addItem(.separator())
        updateMenu()
        look(ifOlderThan: 30)
    }

    private func updateMenu() {
        guard let menu else { return }
        for pin in visible {
            let row = PinLabel(pin, self)
            guard let item = menu.items.first(where: { $0.identifier?.rawValue == pin.server + ":" + pin.project + ":" + (pin.ref ?? "") }) else { continue }
            item.title = WatchJudge.clip(row.name + "  " + row.ref, to: 55)
            item.subtitle = row.subtitle
            // A menu has the colours of macOS and not those of the theme.
            let color: NSColor = switch row.state?.mark ?? .none { case .good: .systemGreen; case .going: .controlAccentColor; case .waiting: .systemOrange; case .bad: .systemRed; case .none: .tertiaryLabelColor }
            item.image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: row.symbol.hasSuffix(".fill") ? [.white, color] : [color]))
            item.setAccessibilityLabel(row.spoken)
        }
    }
}

@MainActor
struct PinLabel {
    let state: Pin.State?, name: String, ref: String, word: String, group: String
    /// Something that isn't pinned has nothing to say about itself until it has been looked at.
    init(_ pin: Pin, _ desk: PinDesk, isPinned: Bool = true) {
        state = desk.state(pin)
        name = state.flatMap { $0.name.isEmpty ? nil : $0.name } ?? WatchJudge.clip(pin.name, to: 60)
        ref = state.flatMap { $0.ref.isEmpty ? nil : $0.ref } ?? WatchJudge.clip(pin.ref ?? "Any branch", to: 80)
        word = isPinned || state != nil ? desk.word(pin) : ""
        group = String(pin.project.dropLast(pin.name.count + 1))
    }
    var symbol: String {
        switch state?.mark ?? .none { case .good: "checkmark.circle.fill"; case .going: "circle.dotted"; case .waiting: "pause.circle"; case .bad: "xmark.circle.fill"; case .none: "circle" }
    }
    var place: String { state?.place ?? "" }
    var detail: String { state.map { $0.note.isEmpty ? $0.title : $0.note } ?? group }
    private var verdict: String { word + (place.isEmpty ? "" : (word == "Deployed" ? " to " : " · ") + place) }
    var subtitle: String { verdict + (state?.since.map { ", " + WatchRow.ago($0, now: .now) } ?? "") }
    var spoken: String {
        let age = state?.since.map { ", " + $0.formatted(.relative(presentation: .numeric, unitsStyle: .wide)) } ?? ""
        return "\(name), \(ref): \(verdict)\(age)" + (detail.isEmpty ? "" : ". " + detail)
    }
}
