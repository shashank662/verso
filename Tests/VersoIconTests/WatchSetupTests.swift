import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor
final class WatchSetupTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-watch-\(UUID().uuidString)", directoryHint: .isDirectory))
    private let store: Store, model: AppModel
    private let secrets = MemorySecrets()

    private struct NoPhone: PhoneLine {
        func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
            Testing.Issue.record("Unexpected phone message")
            return .delivered
        }
    }

    init() throws {
        store = try Store(home: home)
        let prefs = Preferences(store: store)
        let engine = WatchEngine(store: store, checker: Checker(wispr: home.root, mail: NoMail()), secrets: secrets)
        let phone = PhoneDesk(line: NoPhone(), secrets: secrets, saved: store.setting, save: store.set)
        model = AppModel(store: store, engine: engine, prefs: prefs, voice: VoiceDesk(store: store, prefs: prefs),
                         ask: AskDesk(store: store, prefs: prefs, line: DeadLine()), phone: phone)
    }

    deinit { try? FileManager.default.removeItem(at: home.root) }

    /// Takes until it is told to go on, like a Keychain that is busy.
    private final class SlowSecrets: Secrets, Sendable {
        func entry(for watch: Int) -> SecretEntry?? { nil }
        let hold = DispatchSemaphore(value: 0)
        func headers(for watch: Int, at address: String) -> [String: String]? { [:] }
        func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
        func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { _ = hold.wait(timeout: .now() + 60); return true }
    }

    @Test(arguments: ["closed", "alerts", "typing", "cancelled"])
    func aSaveIsOnlyTakenBackByTypingOnOrCancel(_ meanwhile: String) async throws {
        let slow = SlowSecrets(), prefs = Preferences(store: store)
        let model = AppModel(store: store, engine: WatchEngine(store: store, checker: Checker(wispr: home.root, mail: NoMail()), secrets: slow), prefs: prefs,
                             voice: VoiceDesk(store: store, prefs: prefs), ask: AskDesk(store: store, prefs: prefs, line: DeadLine()),
                             phone: PhoneDesk(line: NoPhone(), secrets: slow, saved: store.setting, save: store.set))
        (model.tab, model.isOpen) = (.watch, true)
        model.edit(WatchDraft(kind: .site))
        model.editingWatch?.target = "https://one.example"
        let draft = try #require(model.editingWatch)
        let saving = Task { await model.save(draft) }
        while store.watches.isEmpty { await Task.yield() }
        switch meanwhile {
        case "closed": model.isOpen = false
        case "alerts": model.showAlerts()
        case "typing": model.editingWatch?.name = "Another name"
        default: model.cancelWatch()
        }
        slow.hold.signal()
        let isKept = ["closed", "alerts"].contains(meanwhile)
        #expect(await saving.value == isKept && store.watches.count == (isKept ? 1 : 0))
        #expect(model.interruptedWatch == nil && (model.editingWatch?.name == "Another name") == (meanwhile == "typing"))
        if meanwhile == "alerts" { #expect(model.watchPage == .alerts, "nobody is taken away from what they are reading") }
    }

    @Test func replacedDraftsCanBeExchanged() throws {
        func fill(_ kind: WatchDraft.Kind, _ target: String) throws -> WatchDraft {
            model.edit(WatchDraft(kind: kind))
            model.editingWatch?.target = target
            let draft = try #require(model.editingWatch)
            model.showAlerts()
            return draft
        }
        let first = try fill(.site, "https://a.example"), second = try fill(.feed, "https://b.example")
        #expect(model.interruptedWatch == second)
        for draft in [first, second, first] {
            #expect(model.toast?.undo != nil)
            model.undo()
            #expect(model.interruptedWatch == draft)
        }
    }

    @Test func anOpenMenuDoesNotBringBackOldSettings() throws {
        let id = try #require(store.addWatch(name: "Before", source: .site(url: "https://example.test"), rule: .outage, headerVersion: 1))
        let row = try #require(store.watches.first)
        #expect(model.change(row) { ($0.name, $0.headerVersion) = ("After", 2) })
        #expect(model.change(row) { $0.mutedUntil = Date(timeIntervalSince1970: 2_000_000_000) })
        let now = try #require(store.watches.first)
        #expect(now.name == "After" && now.headerVersion == 2 && now.mutedUntil != nil)
        store.deleteWatch(id)
        #expect(!model.change(row) { $0.mutedUntil = nil } && store.watches.isEmpty)
    }

    @Test func undoRestoresTheWatchWithItsMuteAndEverythingItCollected() async throws {
        let address = "https://example.test"
        #expect(await model.watch(.gitlab, server: address, token: "sample"))
        var watch = try #require(store.watches.first)
        watch.mutedUntil = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(store.updateWatch(watch))
        let id = watch.id, draft = AlertDraft(title: "Notes", body: "", todos: [Todo("send the offer", whose: .mine)])
        let alert = try #require(store.record(id, state: WatchState(), draft: draft, sample: 42, text: "compare this"))
        model.delete(watch)
        #expect(store.watches.isEmpty && store.alerts.isEmpty)
        #expect(await model.headers(of: watch) == ["PRIVATE-TOKEN": "sample"])
        model.undo()
        #expect(store.watches.first?.id == id && store.watches.first?.mutedUntil == watch.mutedUntil)
        #expect(await model.headers(of: watch) == ["PRIVATE-TOKEN": "sample"])
        #expect(store.alerts == [alert] && store.samples(of: id) == [42] && store.fullText(of: id) == "compare this")
    }

    @Test func tidySkipsUndoAndFinishesAnInterruptedDeletion() async throws {
        let address = "https://example.test"
        let id = try #require(store.addWatch(name: "Test", source: .site(url: address), rule: .outage, headerVersion: 1))
        let watch = try #require(store.watches.first)
        secrets.set(["Key": "sample"], for: id, at: address)
        model.delete(watch)
        await model.tidyWatchTokens()
        #expect(secrets.headers(for: id, at: address) == ["Key": "sample"])
        model.undo()
        #expect(store.watches == [watch])
        // No Undo survived the restart, even if the Mac was away for over a month.
        store.deleteWatch(id)
        store.tidy(now: .now.addingTimeInterval(31 * 86400))
        await model.tidyWatchTokens()
        #expect(secrets.headers(for: id, at: address) == [:])
        #expect(store.deletedWatchTokens(after: 0).isEmpty)
    }

    /// The initial insert succeeds. Only the final change from paused to active fails.
    private func blockStart() throws {
        try store.db.execute("""
            CREATE TEMP TRIGGER prevent_start BEFORE UPDATE OF paused ON watches
            WHEN OLD.paused = 1 AND NEW.paused = 0
            BEGIN SELECT RAISE(ABORT, 'Could not start'); END
            """)
    }

    @Test func anOldFeedAlertCannotOpenLocalFiles() throws {
        let id = try #require(store.addWatch(name: "Blog", source: .feed(url: "https://example.com"), rule: .everything))
        let alert = try #require(store.record(id, state: WatchState(), draft: AlertDraft(title: "Post", body: "", link: "file:///tmp/x")))
        #expect(model.destination(for: alert) == nil)
    }

    @Test func retryUsesTheSameRowAndKeepsNewInput() async throws {
        var draft = WatchDraft(kind: .site)
        draft.target = "https://old.example"
        draft.headerText = "Authorization: original"
        model.edit(draft)
        var started = 0, notified = 0
        model.actions.happy = { _ in started += 1 }
        model.actions.askToNotify = { notified += 1 }
        try blockStart()
        #expect(!(await model.save(draft)))
        let paused = try #require(store.watches.first)
        #expect(paused.paused && store.problem != nil)
        var retry = try #require(model.editingWatch)
        #expect(retry.pendingID == paused.id)
        retry.target = "https://new.example"
        retry.addressChanged()
        #expect(retry.headers.isEmpty)
        retry.name = "Updated"
        retry.headerText = "Authorization: replacement"
        model.editingWatch = retry
        #expect(!(await model.save(retry)))
        #expect(started == 0 && notified == 0 && model.editingWatch == retry)
        #expect(store.watches == [paused])
        #expect(await model.headers(of: paused) == ["Authorization": "original"])

        try store.db.execute("DROP TRIGGER prevent_start")
        #expect(await model.save(retry))
        #expect(started == 1 && notified == 1 && model.editingWatch == nil)
        #expect(store.watches.map(\.id) == [paused.id])
        let active = try #require(store.watches.first)
        #expect(!active.paused && active.name == "Updated" && active.source == retry.source)
        #expect(await model.headers(of: active) == ["Authorization": "replacement"])
    }

    @Test func setupReportsFailedStartsForNewAndExistingWatches() async throws {
        let server = "https://git.example"
        let existing = try #require(store.addWatch(name: "Meetings", source: .wispr, rule: .everything, paused: true))
        try blockStart()
        #expect(!(await model.watchMeetings()))
        #expect(!(await model.watch(.gitlab, server: server, token: "original")))
        let forge = try #require(store.watches.last)
        #expect(!(await model.watch(.gitlab, server: server, token: "replacement")))
        #expect(store.watches.map(\.paused) == [true, true])
        #expect(await model.headers(of: forge) == ["PRIVATE-TOKEN": "original"])
        try store.db.execute("DROP TRIGGER prevent_start")
        #expect(await model.watchMeetings())
        #expect(await model.watch(.gitlab, server: server, token: "replacement"))
        #expect(store.watches.map(\.id) == [existing, forge.id])
        #expect(store.watches.map(\.paused) == [false, false])
        #expect(await model.headers(of: forge) == ["PRIVATE-TOKEN": "replacement"])
    }

    @Test func retryingTheOriginalDraftDoesNotInsertAnotherWatch() async throws {
        var draft = WatchDraft(kind: .github)
        draft.token = "original"
        try blockStart()
        #expect(!(await model.save(draft)))
        let id = try #require(store.watches.first?.id)
        try store.db.execute("DROP TRIGGER prevent_start")
        draft.token = "replacement"
        #expect(await model.save(draft))
        #expect(store.watches.map(\.id) == [id])
        let watch = try #require(store.watches.first)
        #expect(await model.headers(of: watch) == GitHub.headers("replacement") && !watch.paused)
    }

    @Test(arguments: [WatchDraft.Kind.github, .site])
    func anOpenEditorKeepsANewerToken(_ kind: WatchDraft.Kind) async throws {
        var draft = WatchDraft(kind: kind)
        draft.target = "https://work.example"
        draft.token = "gho_old"
        draft.headerText = "Authorization: Bearer gho_old"
        #expect(await model.save(draft))
        let watch = try #require(store.watches.first)
        var edit = WatchDraft(watch, headers: draft.headers)
        secrets.set(GitHub.headers("ghu_new"), for: watch.id, at: draft.target)
        edit.name = "Renamed"
        #expect(await model.save(edit))
        #expect(await model.headers(of: watch) == GitHub.headers("ghu_new"))
        #expect(store.watches.first?.headerVersion == watch.headerVersion)
        edit.token = "ghp_mine"
        edit.headerText = "Authorization: Bearer ghp_mine"
        #expect(await model.save(edit))
        #expect(await model.headers(of: watch) == GitHub.headers("ghp_mine"))
        #expect(store.watches.first?.headerVersion == watch.headerVersion + 1)
    }

    @Test func anOlderEditNeverMixesTwoAccounts() async throws {
        func draft(_ who: String, _ password: String) -> WatchDraft {
            var draft = WatchDraft(kind: .mail)
            (draft.target, draft.token) = (who + "@gmail.com", password)
            return draft
        }
        #expect(await model.save(draft("alice", "aaaaaaaaaaaaaaaa")))
        let watch = try #require(store.watches.first)
        let alices = try #require(await model.headers(of: watch))
        var older = WatchDraft(watch, headers: alices), other = older
        (other.target, other.token) = ("bob@gmail.com", "bbbbbbbbbbbbbbbb")
        #expect(await model.save(other))
        older.name = "Renamed"
        #expect(await model.save(older))
        let saved = try #require(store.watches.first)
        #expect(saved.source == watch.source)
        #expect(await model.headers(of: saved) == alices)
    }

    /// Gmail and Notion have one address for everybody.
    @Test(arguments: [(WatchSource.github(server: "https://work.example"), true), (.gitlab(server: "https://work.example"), true),
                      (.notion(.init(person: "alice", personalToken: true, databases: [])), false), (.mail(address: "alice@gmail.com", picks: .init()), false), (.site(url: "https://work.example"), false)])
    func onlyAForgeTellsByItsAddressWhatATokenIsFor(_ source: WatchSource, _ fits: Bool) {
        let opened = WatchDraft.Opened(headers: ["a": "b"], version: 1)
        #expect(opened.fits(Watch(id: 1, name: "", source: source, rule: .everything, headerVersion: 2), source) == fits)
        #expect(opened.fits(Watch(id: 1, name: "", source: source, rule: .everything, headerVersion: 1), source))
    }

    @Test func anOlderEditKeepsTheTokenOfAReconnect() async throws {
        var draft = WatchDraft(kind: .github)
        draft.token = "gho_old"
        #expect(await model.save(draft))
        let watch = try #require(store.watches.first)
        var older = WatchDraft(watch, headers: draft.headers)
        #expect(await model.watch(.github, server: draft.target, token: "gho_new"))
        older.name = "Renamed"
        #expect(await model.save(older))
        #expect(await model.headers(of: watch) == GitHub.headers("gho_new"))
        #expect(store.watches.first?.name == "Renamed" && store.watches.first?.headerVersion == watch.headerVersion + 1)
    }

    @Test func aWatchWhoseTokenIsGoneCanBeSavedWithoutOne() async throws {
        var draft = WatchDraft(kind: .site)
        draft.target = "https://work.example"
        draft.headerText = "Authorization: Bearer secret"
        #expect(await model.save(draft))
        let watch = try #require(store.watches.first)
        secrets.set([:], for: watch.id, at: "")
        #expect(await model.save(WatchDraft(watch, headers: [:])))
        #expect(store.watches.first?.hasHeaders == false)
    }

    @Test func aRetryKeepsTheNewTokenEvenIfStartingFailsAgain() async throws {
        var draft = WatchDraft(kind: .github)
        draft.token = "gho_first"
        try blockStart()
        #expect(!(await model.save(draft)))
        let paused = try #require(store.watches.first)
        secrets.set(GitHub.headers("ghu_new"), for: paused.id, at: draft.target)
        var retry = try #require(model.editingWatch)
        retry.token = "ghp_mine"
        #expect(!(await model.save(retry)))
        #expect(await model.headers(of: paused) == GitHub.headers("ghu_new"))
        try store.db.execute("DROP TRIGGER prevent_start")
        #expect(await model.save(draft))
        #expect(await model.headers(of: paused) == GitHub.headers("ghu_new"))
        #expect(store.watches.first?.headerVersion == paused.headerVersion)
    }

    @Test func aNormalEditKeepsAnIntentionalPause() async throws {
        _ = try #require(store.addWatch(name: "Paused", source: .wispr, rule: .everything, paused: true))
        let paused = try #require(store.watches.first)
        var edit = WatchDraft(paused, headers: [:])
        edit.name = "Renamed"
        #expect(await model.save(edit))
        #expect(store.watches.first?.paused == true)
        #expect(store.watches.first?.name == "Renamed")
    }

    @Test func aLateTokenCannotReplaceNewTypingOrAnotherEditor() {
        let request = WatchDraft(kind: .github)
        var editing = request
        editing.name = "Renamed"
        #expect(editing.sameConnection(as: request))
        editing.token = "typed while waiting"
        #expect(!editing.sameConnection(as: request))
        #expect(!editing.acceptsTest(of: request))
        let reopened = WatchDraft(kind: .github)
        #expect(!reopened.sameConnection(as: request))
        #expect(!reopened.acceptsTest(of: request))
    }

    @Test func jsonValuesAndTestResultsBelongToTheirInputs() {
        var request = WatchDraft(kind: .json)
        request.target = "https://data.example"
        request.headerText = "Authorization: initial"
        request.path = "first"
        var editing = request
        editing.path = "second"
        #expect(editing.sameConnection(as: request))
        #expect(!editing.acceptsTest(of: request))
        editing.path = request.path
        editing.headerText = "Authorization: changed"
        #expect(!editing.sameConnection(as: request))
        #expect(!editing.acceptsTest(of: request))
        editing = request
        editing.target = "https://another.example"
        #expect(!editing.sameConnection(as: request))
        #expect(!editing.acceptsTest(of: request))
    }
    /// The address came from the browser, with a slash at its end. Later the token has run out, and "verso connect gitlab" brings a new one.
    @Test func aNewTokenIsAllThatChanges() async throws {
        var draft = WatchDraft(kind: .gitlab)
        (draft.target, draft.token) = ("https://git.example.com/", "old")
        #expect(await model.save(draft))
        #expect(store.watches.first?.pinServer == "https://git.example.com")
        let watch = try #require(store.watches.first), server = try #require(watch.pinServer)
        var state = WatchState()
        (state.seenItems, state.value) = (["1-SUCCESS-x"], "All quiet")
        state.gitlab = GitLabMemory(account: "sam", askedAt: .now, projects: ["gid://gitlab/Project/1"])
        store.record(watch.id, state: state, draft: nil)
        model.pickPipeline(server)
        let desk = try #require(model.pins), pin = Pin(server: server, project: "web/quiz", ref: "main")
        desk.get = { _, _ in throw FetchFailure.offline }
        desk.toggle(pin, model: model)
        #expect(desk.visible == [pin])

        #expect(await model.watch(.gitlab, server: "https://git.example.com", token: "new"))
        #expect(store.watches.count == 1 && store.watches[0].headerVersion == 2)
        #expect(store.watches[0].source == watch.source, "it was \(watch.source), and is \(store.watches[0].source)")
        #expect(store.watches[0].state.seenItems != nil, "all that it knew is gone, so what finished meanwhile is learned without a word")
        #expect(desk.visible == [pin], "the pins are gone: \(model.prefs.pins.map(\.server)) for \(store.watches.compactMap(\.pinServer))")
    }

    /// GitHub says how long to leave it alone. The panel is open.
    @Test func pinsAskOnAndOn() async throws {
        var draft = WatchDraft(kind: .github)
        draft.token = "a-secret"
        #expect(await model.save(draft))
        let server = try #require(store.watches.first?.pinServer)
        model.pickPipeline(server)
        let desk = try #require(model.pins), asked = Mutex(0)
        var time = Date.now
        desk.clock = { time }
        desk.get = { _, _ in asked.withLock { $0 += 1 }; return FetchReply(status: 429, body: Data(), retryAfter: 3600) }
        desk.toggle(Pin(server: server, project: "team/book", ref: "main"), model: model)
        for _ in 0..<10 {
            for _ in 0..<400 where desk.asking { try await Task.sleep(for: .milliseconds(5)) }
            time += 31
            desk.look(ifOlderThan: 30)
        }
        for _ in 0..<400 where desk.asking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(asked.withLock { $0 } <= 2, "asked \(asked.withLock { $0 }) times in five minutes, after it was told to wait for an hour")
    }

    @Test func reconnectKeepsASavedPathAndSlash() async throws {
        let server = "https://git.example.com/code/"
        let id = try #require(store.addWatch(name: "GitLab", source: .gitlab(server: server), rule: .everything, headerVersion: 1))
        secrets.set(["PRIVATE-TOKEN": "before"], for: id, at: server)
        #expect(await model.watch(.gitlab, server: "https://git.example.com", token: "after"))
        #expect(store.watches.first?.pinServer == server)
        #expect(secrets.headers(for: id, at: server)?["PRIVATE-TOKEN"] == "after")
    }
}
