import AppKit
import Observation
import VersoCore

extension Watch {
    var pinServer: String? {
        guard source.forge != nil, let server = source.address, hasHeaders, GitLab.isSafe(server) else { return nil }
        return server
    }
}

/// Borrows the watch’s sign-in and its wake-ups. Nothing it hears goes into the history or the alerts.
@MainActor @Observable
final class PinDesk {
    private let store: Store, prefs: Preferences
    private let secrets: any Secrets
    private let github: GitHubSignIn
    @ObservationIgnored var get: Pin.Source.Get = { try await Fetcher.shared.get($0, headers: $1) }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var manual = false
    @ObservationIgnored private var stopped = false
    @ObservationIgnored var clock: () -> Date = { .now }
    @ObservationIgnored private var last = Date.distantPast
    @ObservationIgnored private weak var menu: NSMenu?
    private(set) var asleep = false
    private(set) var asking = false
    /// The server somebody is choosing from.
    var picking: String? { didSet { if let picking { prefs.pinServer = picking } } }
    private struct Reading {
        var failures = 0, retry = Date.distantPast
        var watch: Int, version: Int, state: Pin.State? = nil, read: Date? = nil, problem: Pin.Problem? = nil
    }
    private var readings = [Pin: Reading]()

    init(_ store: Store, _ prefs: Preferences, _ engine: WatchEngine) {
        (self.store, self.prefs, secrets) = (store, prefs, engine.secrets)
        github = engine.github
        engine.checkedForge = { [weak self] in self?.look(automatically: true) }
    }

    var servers: [String] {
        var seen = Set<String>()
        return store.watches.compactMap(\.pinServer).filter { seen.insert($0).inserted }
    }
    private func watch(_ server: String) -> Watch? { store.watches.first { $0.pinServer == server } }
    func forge(_ server: String) -> Forge { watch(server)?.source.forge ?? .gitlab }
    func title(_ server: String) -> String {
        let kind = forge(server)
        if servers.contains(where: { $0 != server && forge($0) == kind }) { return Fetcher.webURL(server)?.host() ?? server }
        return kind.name
    }

    // The source shares repository lists. A job or the user’s name can be asked for twice as well.
    private actor Questions {
        var answers = [String: Task<FetchReply, Error>]()
        func ask(_ address: String, _ headers: [String: String], with get: @escaping Pin.Source.Get) async throws -> FetchReply {
            if let task = answers[address] { return try await task.value }
            let task = Task { try await get(address, headers) }
            answers[address] = task
            do {
                let reply = try await task.value
                if reply.status != 200 { answers[address] = nil }
                return reply
            } catch { answers[address] = nil; throw error }
        }
    }

    @ObservationIgnored private var sources = [Account: (start: Date, login: String?, revision: Int?, source: GitHub.Source)]()
    @ObservationIgnored private var waits = [Account: Date]()

    private func ready(_ key: Account) -> Bool {
        guard !asleep, prefs.isOn(.watch), let watch = watch(key.server), account(key.server) == key else { return false }
        let now = clock()
        return (watch.state.retryAt ?? .distantPast) <= now && (waits[key] ?? .distantPast) <= now
    }

    private func wait(_ seconds: TimeInterval, for key: Account) {
        guard seconds > 0, account(key.server) == key else { return }
        waits = waits.filter { $0.value > clock() && account($0.key.server) == $0.key }
        waits[key] = max(waits[key] ?? .distantPast, clock() + min(seconds, 86400))
    }

    private func fetch(_ key: Account) -> Pin.Source.Get {
        // The picker and pins borrow the same sign-in. A wait applies to both.
        { [weak self, get] address, headers in
            guard !Task.isCancelled, await self?.ready(key) == true else { throw FetchFailure.offline }
            let reply = try await get(address, headers)
            if let seconds = reply.retryAfter { await self?.wait(seconds, for: key) }
            return reply
        }
    }

    private func source(_ watch: Watch) async -> (any PinSource)? {
        let key = Account(server: watch.pinServer ?? "", id: watch.id, version: watch.headerVersion), start = clock()
        let fetch = fetch(key)
        guard case .github(let server, _) = watch.source else { return Pin.Source(watch, secrets: secrets, get: fetch) }
        let revision = github.revision[key.id]
        let login = watch.pinLogin(directories[key]?.people?.me)
        if let recent = sources[key], recent.revision == revision, recent.login == login, start.timeIntervalSince(recent.start) < 5 { return recent.source }
        let token = await Task.detached(priority: .utility) { [secrets] in
            GitHub.token(in: secrets.headers(for: key.id, at: server)) ?? ""
        }.value
        guard !Task.isCancelled, !asleep, account(server) == key, let current = self.watch(server),
              current.pinLogin(directories[key]?.people?.me) == login else { return nil }
        if github.revision[key.id] != revision { return await source(current) }
        // Another picker may already have finished reading the same sign-in.
        if let recent = sources[key], recent.revision == revision, recent.login == login, clock().timeIntervalSince(recent.start) < 5 { return recent.source }
        let memory = current.state.github
        let source = GitHub.Source(server: server, token: token, login: login, projects: memory?.projects ?? []) { [questions = Questions()] in
            try await questions.ask($0, $1, with: fetch)
        }
        sources[key] = (start, login, revision, source)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.sources[key]?.start == start { self?.sources[key] = nil }
        }
        return source
    }

    /// No problem left means we can repeat the question once.
    private func renew(_ watch: Watch, _ source: any PinSource, manual: Bool = false, retry: Bool) async -> Pin.Problem? {
        guard let source = source as? GitHub.Source, let server = watch.pinServer, let key = account(server), key.id == watch.id else { return .away }
        if retry { github.failed(watch); return .signIn }
        do { return try await github.renew(watch, refused: source.token, manual: manual, get: fetch(key)) == nil ? .signIn : nil }
        catch { return .away }
    }

    private func look(_ pins: [Pin], on watch: Watch, manual: Bool, retry: Bool = false) async -> Pin.Answers {
        guard let source = await source(watch) else { return [:] }
        var answers = await source.look(pins)
        let refused = answers.keys.filter { if case .failure(.signIn) = answers[$0] { true } else { false } }
        guard !refused.isEmpty else { return answers }
        guard let problem = await renew(watch, source, manual: manual, retry: retry) else {
            return await look(pins, on: watch, manual: manual, retry: true)
        }
        for pin in refused { answers[pin] = .failure(problem) }
        return answers
    }

    var restsUntil: Date? { prefs.calendarChoices.restsUntil(at: clock(), calendar: store.calendar) }
    func hoursChanged() { if restsUntil != nil && !manual { cancel() } }
    var visible: [Pin] { prefs.pins.filter { watch($0.server) != nil } }
    private func reading(_ pin: Pin) -> Reading? {
        guard let reading = readings[pin], let watch = watch(pin.server), watch.id == reading.watch, watch.headerVersion == reading.version else { return nil }
        return reading
    }
    func state(_ pin: Pin) -> Pin.State? { reading(pin)?.state }
    func lastSeen(_ pin: Pin) -> String? {
        guard let reading = reading(pin), reading.problem != nil, let date = reading.read else { return nil }
        let calendar = store.calendar
        let time = Due.clock(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: clock()) { return "seen at " + time }
        return "seen " + date.formatted(date: .abbreviated, time: .shortened)
    }
    func word(_ pin: Pin) -> String {
        let host = forge(pin.server)
        guard let word = state(pin)?.word else {
            if restsUntil != nil && !asking { return "Not checked" }
            return reading(pin)?.problem == nil ? "Asking \(host.name)…" : "Unknown"
        }
        return host == .github && word == "No pipeline yet" ? "No workflow yet" : word
    }
    func problem(now: Date) -> String? {
        let failed = visible.filter { reading($0)?.problem != nil }
        guard let pin = failed.first, let reason = reading(pin)?.problem else { return nil }
        return reason.words(on: forge(pin.server)) + (failed.compactMap { reading($0)?.read }.min().map { ". Last checked " + WatchRow.ago($0, now: now) } ?? "")
    }

    private func cancel() { work?.cancel(); work = nil; asking = false }
    func sleep() { asleep = true; cancel() }
    func wake() { if prefs.isOn(.watch), !stopped { asleep = false } }
    func stop() { stopped = true; sleep() }

    /// `manual` is somebody asking for it. That also counts on a day off, but never before the server allows it again.
    func look(ifOlderThan age: TimeInterval = 0, manual: Bool = false, automatically: Bool = false) {
        guard prefs.isOn(.watch), !asking, !asleep, !prefs.pins.isEmpty, manual || restsUntil == nil else { return }
        let pins = visible.filter { pin in
            guard let key = account(pin.server), ready(key) else { return false }
            return !automatically && age == 0 || (reading(pin)?.retry ?? .distantPast) <= clock()
        }
        guard !pins.isEmpty, age == 0 || clock().timeIntervalSince(last) >= age || pins.contains(where: { reading($0) == nil }) else { return }
        asking = true
        self.manual = manual
        let groups = Dictionary(grouping: pins, by: \.server)
        work = Task {
            await withTaskGroup(of: (Watch, Pin.Answers).self) { group in
                for (server, pins) in groups {
                    guard !Task.isCancelled, manual || restsUntil == nil, let watch = watch(server) else { continue }
                    group.addTask { (watch, await self.look(pins, on: watch, manual: manual)) }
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
            case .success(let state):
                (result.state, result.read, result.problem) = (state, clock(), nil)
                (result.failures, result.retry) = (0, .distantPast)
            case .failure(let error):
                result.problem = error
                result.failures = min(6, result.failures + 1)
                result.retry = clock() + 30 * pow(2, Double(result.failures))
            }
            readings[pin] = result
        }
    }

    // MARK: Choosing

    /// A different sign-in must never see the previous one's lists.
    struct Account: Hashable {
        let server: String, id: Int, version: Int
    }
    struct ListKey: Hashable {
        let account: Account, page: Preferences.GitLabPage
        var branches: Bool { !page.requests && page.author == .everyone }
    }
    struct List {
        var pins = [Pin](), rows = [Pin.Row](), read = Date.distantPast, problem: Pin.Problem?
    }
    private struct Directory {
        var people: Pin.People?, read = Date.distantPast, problem: Pin.Problem?
    }
    private(set) var lists = [ListKey: List]()
    private var directories = [Account: Directory]()
    private(set) var search: (key: ListKey, text: String, list: List)?

    func account(_ server: String) -> Account? {
        watch(server).map { Account(server: server, id: $0.id, version: $0.headerVersion) }
    }

    func authors(_ key: ListKey) -> [Pin.Person] {
        let others = lists.filter { $0.key.account == key.account }.values.flatMap { $0.rows.compactMap(\.author) }
        let added = search?.key.account == key.account ? search?.list.rows.compactMap(\.author) ?? [] : []
        if let people = directories[key.account]?.people { return people.authors(adding: others + added, chosen: key.page.author) }
        if case .person(let person) = key.page.author { return [person] }
        return []
    }

    func username(_ key: ListKey) -> String? {
        switch key.page.author {
        case .everyone: return nil
        case .person(let person): return person.username
        case .me:
            return watch(key.account.server)?.pinLogin(directories[key.account]?.people?.me)
        }
    }

    func peopleProblem(_ account: Account) -> Pin.Problem? { directories[account]?.problem }
    func hasList(_ account: Account) -> Bool { lists.keys.contains { $0.account == account } }

    private func current(_ key: Account) -> Bool {
        !Task.isCancelled && !asleep && picking == key.server && account(key.server) == key
    }

    func people(_ key: Account, retry: Bool = false) async {
        var directory = directories[key] ?? Directory()
        guard current(key), let watch = watch(key.server), clock().timeIntervalSince(directory.read) >= 300 else { return }
        guard let source = await source(watch), current(key) else { return }
        do throws(Pin.Problem) {
            directory.people = try await source.people()
            directory.problem = directory.people?.me?.username.isEmpty == false ? nil : .away
        } catch {
            directory.problem = error
            if error == .signIn, current(key) {
                directory.problem = await renew(watch, source, retry: retry)
                if directory.problem == nil { return await people(key, retry: true) }
            }
        }
        guard current(key) else { return }
        directory.read = clock()
        directories[key] = directory
    }

    func load(_ key: ListKey, text: String = "", retry: Bool = false) async {
        let account = key.account, page = key.page
        let list = text.isEmpty ? lists[key] : search.flatMap { $0.key == key && $0.text == text ? $0.list : nil }
        guard clock().timeIntervalSince(list?.read ?? .distantPast) >= 60 else { return }
        if !retry, !text.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
        guard current(account), let watch = watch(account.server) else { return }
        guard let source = await source(watch), current(account) else { return }
        var next = list ?? List()
        next.problem = nil
        do throws(Pin.Problem) {
            if key.branches || text.contains("://") {
                next.pins = try await source.choices(text)
                guard current(account) else { return }
                if text.isEmpty {
                    lists[key] = next
                    let answers = await source.look(Array(next.pins.prefix(Pin.likely)))
                    guard current(account) else { return }
                    keep(answers.filter { if case .success = $0.value { return true }; return false }, from: watch)
                    for case .failure(let reason) in answers.values {
                        if next.problem == nil || reason == .signIn { next.problem = reason }
                    }
                }
            } else if page.requests {
                next.rows = try await source.requests(page.author, search: text)
            } else {
                guard let name = username(key), !name.isEmpty else { return }
                next.rows = try await source.pipelines(name)
                guard current(account) else { return }
                // Leave the last verdict in place while the same run's jobs are on their way.
                let previous = list?.rows ?? []
                for i in next.rows.indices.prefix(Pin.likely) {
                    if let old = previous.first(where: { $0.id == next.rows[i].id }) { next.rows[i] = old }
                }
                lists[key] = next
                (next.rows, next.problem) = await source.jobs(next.rows)
            }
        } catch { next.problem = error }
        guard current(account) else { return }
        if next.problem == .signIn {
            next.problem = await renew(watch, source, retry: retry)
            if next.problem == nil { return await load(key, text: text, retry: true) }
        }
        guard current(account) else { return }
        next.read = clock()
        if text.isEmpty { lists[key] = next } else { search = (key, text, next) }
    }

    func toggle(_ pin: Pin, model: AppModel) {
        guard watch(pin.server) != nil else { return }
        var list = prefs.pins
        if let index = list.firstIndex(of: pin) {
            list.remove(at: index)
            prefs.savePins(list)
            guard prefs.pins == list else { return }
            // Still among the suggestions, so how it is doing can still be seen.
            if !lists.values.contains(where: { $0.pins.contains(pin) }) { readings[pin] = nil }
            if asking { cancel(); look(manual: true) }
            model.say(forge(pin.server).run.capitalized + " unpinned") { [weak self] in self?.insert(pin, at: index) }
        } else if list.count == Pin.limit { model.say("You can pin up to \(WatchJudge.inWords(Pin.limit)) \(forge(pin.server).run)s.") }
        else { insert(pin, at: list.count) }
    }

    private func insert(_ pin: Pin, at index: Int) {
        var list = prefs.pins
        guard list.count < Pin.limit, !list.contains(pin) else { return }
        list.insert(pin, at: min(index, list.count))
        prefs.savePins(list)
        cancel()
        look(manual: true)
    }

    // MARK: The figure’s menu

    func add(to menu: NSMenu, model: AppModel) {
        let pins = visible
        guard !pins.isEmpty else { return }
        self.menu = menu
        for pin in pins {
            let item = MenuAction.item("", keys: nil) { [weak self, weak model] in if let self, let url = self.state(pin)?.link ?? pin.pipelines(on: self.forge(pin.server)) { model?.visit(url) } }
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
    let state: Pin.State?, name: String, ref: String, word: String, place: String, detail: String
    var lastSeen: String?
    /// Something that isn't pinned has nothing to say about itself until it has been looked at.
    init(_ pin: Pin, _ desk: PinDesk, isPinned: Bool = true) {
        lastSeen = desk.lastSeen(pin)
        var verdict = desk.state(pin)
        if lastSeen != nil { verdict?.mark = .none }
        state = verdict
        name = state.flatMap { $0.name.isEmpty ? nil : $0.name } ?? WatchJudge.clip(pin.name, to: 60)
        ref = state.flatMap { $0.ref.isEmpty ? nil : $0.ref } ?? WatchJudge.clip(pin.ref ?? "Any branch", to: 80)
        word = isPinned || state != nil ? desk.word(pin) : ""
        let group = String(pin.project.dropLast(pin.name.count + 1))
        detail = state.map { $0.note.isEmpty ? $0.title : $0.note } ?? group
        place = state?.place ?? ""
    }
    init(_ row: Pin.Row, everyone: Bool, approved: Bool) {
        var verdict = row.state
        if approved, verdict.word == "Open" || verdict.word == "Passed" { (verdict.word, verdict.mark) = ("Approved", .good) }
        state = verdict
        word = verdict.word
        name = row.isRequest ? row.state.title : row.state.name
        ref = row.isRequest ? "" : row.state.ref
        if let number = row.number {
            detail = "\(row.state.name) \(number) · \(row.state.ref)"
            place = everyone ? row.author?.first ?? "" : ""
        } else {
            // Why it failed or waits says more than what is in it.
            detail = row.state.note.isEmpty ? row.state.title : row.state.note
            place = row.state.place
        }
    }
    var symbol: String {
        if lastSeen != nil { return "clock" }
        return switch state?.mark ?? .none { case .good: "checkmark.circle.fill"; case .going: "circle.dotted"; case .waiting: "pause.circle"; case .bad: "xmark.circle.fill"; case .none: "circle" }
    }
    var verdict: String { word + (place.isEmpty ? "" : (word == "Deployed" ? " to " : " · ") + place) }
    var subtitle: String {
        if let lastSeen { return verdict + ", " + lastSeen }
        return verdict + (state?.since.map { ", " + WatchRow.ago($0, now: .now) } ?? "")
    }
    var spoken: String {
        let age = lastSeen.map { ", " + $0 } ?? state?.since.map { ", " + $0.formatted(.relative(presentation: .numeric, unitsStyle: .wide)) } ?? ""
        return name + (ref.isEmpty ? "" : ", " + ref) + ": \(verdict)\(age)" + (detail.isEmpty ? "" : ". " + detail)
    }
}
