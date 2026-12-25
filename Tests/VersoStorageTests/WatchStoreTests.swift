import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Store: watches and alerts")
final class WatchStoreTests: HomeTest {
    @Test func deletingAHookMakesRoomForANewOneAndTidyClearsTheOldOne() throws {
        let store = try openStore()
        var event = InboxEvent(type: .notify, title: "Build")
        event.hook = "build"
        let old = try #require(store.receive(event).alert?.watchID)
        store.record(old, state: WatchState(), draft: nil, sample: 1, text: "old")
        store.deleteWatch(old)
        #expect(store.hookWatch("build") == nil && store.alerts.isEmpty)
        event.id = UUID().uuidString
        let fresh = try #require(store.receive(event).alert?.watchID)
        #expect(fresh != old && store.watches.count == 1)
        store.tidy(now: .now + days(31))
        #expect(try store.db.first("SELECT COUNT(*) FROM watches") { $0.int(0) } == 1)
        #expect(store.fullText(of: old) == nil && store.samples(of: old).isEmpty)
        #expect(try store.db.first("SELECT COUNT(*) FROM alerts WHERE watch_id = ?", old) { $0.int(0) } == 0)
    }

    private let page = WatchSource.page(url: "http://127.0.0.1/a")

    @Test(arguments: [
        .price(symbol: "RELIANCE.NS"), .page(url: "https://x.y/?a=\"b\"&c=🕷️"), .json(url: "u", path: "a[\"b c\"][0]"), .site(url: "s"), .feed(url: "f"),
        .command(line: "echo 'a\\nb' | grep -E \"x|y\"", pick: #"(\d+)"#), .file(path: "/tmp/a b", matching: "ERROR"), .hook(key: "Déploy"),
    ] as [WatchSource])
    func everySourceIsSaved(_ source: WatchSource) throws {
        let store = try openStore()
        #expect(store.addWatch(name: "n", source: source, rule: .everything) != nil)
        #expect(try openStore().watches.map(\.source) == [source])
    }

    @Test(arguments: [.changes, .above(1.5), .below(-0.1), .moves(percent: 5), .contains("“x” \"y\""), .lacks(""), .outage, .everything, .above(.infinity), .below(1e300)] as [WatchRule])
    func everyRuleIsSaved(_ rule: WatchRule) throws {
        let store = try openStore()
        #expect(store.addWatch(name: "n", source: page, rule: rule) != nil)
        #expect(store.watches.map(\.rule) == [rule], "a watch must never vanish from the list")
        #expect(try openStore().watches.map(\.rule) == [rule])
    }

    @Test func aWatchCanBeMadePaused() throws {
        let store = try openStore()
        var changes = 0
        store.watchesChanged = { changes += 1 }
        let id = try #require(store.addWatch(name: "n", source: page, rule: .changes, labels: ["a"], paused: true, state: WatchState()))
        #expect(store.watches.map(\.paused) == [true] && changes == 1)
        #expect(try openStore().watches.map(\.paused) == [true])
        #expect(store.addWatch(name: "m", source: page, rule: .changes) != nil)
        #expect(store.watches.map(\.paused) == [true, false])
        var watch = try #require(store.watches.first { $0.id == id })
        watch.paused = false
        store.updateWatch(watch)
        #expect(store.watches.map(\.paused) == [false, false])
    }

    @Test func whatAWatchRemembersSurvivesARestart() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .changes))
        var state = WatchState()
        (state.value, state.number, state.digest, state.baseline, state.holds, state.holdsSince) = ("₹1", 1.1, "abc", 0.1 + 0.2, true, .now)
        (state.failures, state.problem, state.problemReported, state.etag, state.seenItems) = (2, "p", true, "\"e\"", ["1", "2"])
        (state.fileOffset, state.fileModified, state.recentAlerts) = (5, .now, [.now, .now - 1])
        store.record(id, state: state, draft: nil, next: thisSecond + 60, now: thisSecond)
        #expect(try openStore().watches.first?.state == state, "to the last digit, or a file would seem changed after every restart")
        state.number = .infinity
        store.record(id, state: state, draft: nil, now: thisSecond)
        #expect(try openStore().watches.first?.state == state, "an odd number must not wipe the rest")
        try expectScreenMatchesDisk(store)
    }

    @Test func editing() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .changes))
        var state = WatchState()
        (state.value, state.digest) = ("v", "d")
        func seen() { store.record(id, state: state, draft: nil, sample: 5, text: "full text", next: thisSecond + 500, now: thisSecond) }
        func edit(_ change: (inout Watch) -> Void) -> Watch { var watch = store.watches[0]; change(&watch); store.updateWatch(watch); return store.watches[0] }
        seen()
        var after = edit { ($0.name, $0.labels, $0.mutedUntil) = ("renamed", ["New"], thisSecond) }
        #expect(after.name == "renamed" && after.labels == ["new"] && after.mutedUntil == thisSecond && after.state == state && after.nextCheckAt == thisSecond + 500, "renaming is no reason to check again")
        after = edit { $0.every = 60 }
        #expect(after.nextCheckAt == nil && after.state == state)
        seen(); after = edit { $0.paused = true }
        #expect(after.nextCheckAt == thisSecond + 500 && after.state == state)
        after = edit { $0.paused = false }
        #expect(after.nextCheckAt == nil && after.state == state)
        seen(); after = edit { $0.rule = .contains("x") }
        #expect(after.nextCheckAt == nil && after.state == WatchState() && store.fullText(of: id) == nil && store.samples(of: id) == [5])
        seen(); after = edit { $0.source = .page(url: "http://127.0.0.1/b") }
        #expect(after.state == WatchState() && store.fullText(of: id) == nil && store.samples(of: id) == [])
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    /// The editor holds a copy from when it was opened. Saving it must not bring back what the watch knew then, or it rings twice.
    @Test func savingAnEditorThatWasOpenForAWhileDoesNotTurnBackTime() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .changes))
        var state = WatchState()
        state.digest = "old"
        store.record(id, state: state, draft: nil, next: thisSecond + 60, now: thisSecond)
        var copy = store.watches[0]
        state.digest = "new"
        store.record(id, state: state, draft: AlertDraft(title: "changed", body: ""), next: thisSecond + 900, now: thisSecond + 60)
        copy.name = "renamed"
        store.updateWatch(copy)
        #expect(store.watches[0].name == "renamed")
        #expect(store.watches[0].state.digest == "new")
        #expect(store.watches[0].nextCheckAt == thisSecond + 900)
        #expect(store.watches[0].checkedAt == thisSecond + 60)
        try expectScreenMatchesDisk(store)
    }

    @Test func stateAndAlertGoInTogether() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .changes))
        var state = WatchState()
        state.value = "seen"
        var draft = AlertDraft(title: "T 🕷️", body: "B", details: [Detail("a", "b")], link: "https://x.y", level: .good)
        let alert = try #require(store.record(id, state: state, draft: draft, now: thisSecond))
        #expect(alert == store.alerts.first && alert.watchID == id && !alert.seen)
        #expect(alert.title == "T 🕷️" && alert.details == [Detail("a", "b")] && alert.link == "https://x.y" && alert.level == .good)
        try store.db.execute("CREATE TRIGGER broken BEFORE INSERT ON alerts BEGIN SELECT RAISE(ABORT, 'broken on purpose'); END")
        state.value = "newer"
        draft.title = "lost?"
        #expect(store.record(id, state: state, draft: draft, now: thisSecond) == nil)
        #expect(store.watches[0].state.value == "seen", "or the alert would never come")
        #expect(store.problem != nil)
        #expect(try openStore().watches[0].state.value == "seen")
        #expect(store.record(999, state: state, draft: nil) == nil, "deleted in the meantime")
    }

    @Test func samples() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .above(1)))
        for i in 0..<100 { store.record(id, state: WatchState(), draft: nil, sample: Double(i), now: thisSecond + Double(i)) }
        #expect(store.samples(of: id) == (40..<100).map(Double.init), "oldest first, the latest 60")
        #expect(store.samples(of: id, limit: 3) == [97, 98, 99])
        for odd in [Double.nan, .infinity, -.infinity] { store.record(id, state: WatchState(), draft: nil, sample: odd, now: thisSecond + 500) }
        #expect(store.problem == nil)
        #expect(store.samples(of: id, limit: 1) == [99], "nothing that cannot be drawn")
        store.tidy(now: thisSecond + days(91))
        #expect(store.samples(of: id) == [])
    }

    @Test func busyLogsLeaveRoomForUnansweredAlerts() throws {
        let store = try openStore()
        let site = try #require(store.addWatch(name: "Shop", source: page, rule: .outage))
        let down = try #require(store.record(site, state: WatchState(), draft: AlertDraft(title: "Down", body: "", level: .warning), now: thisSecond))
        for n in 1...5 {
            let log = try #require(store.addWatch(name: "Log \(n)", source: .file(path: "/tmp/x", matching: ""), rule: .everything))
            var state = WatchState()
            for i in 1...60 {
                let now = thisSecond + Double(i)
                let draft = WatchJudge.limit(AlertDraft(title: "Log changed", body: "\(i)"), &state, now)
                store.record(log, state: state, draft: draft, now: now)
            }
            #expect(try store.db.first("SELECT COUNT(*) FROM alerts WHERE watch_id = ?", log) { $0.int(0) } == Store.perWatch)
            #expect(try store.db.first("SELECT COUNT(*) FROM alerts WHERE watch_id = ? AND silent = 0", log) { $0.int(0) } == 6)
        }
        #expect(store.alerts.contains { $0.id == down.id })
        let page = Set(store.alerts.map(\.id))
        // The newest of all pushes an old one off the recent list, which still goes with its page.
        let later = try #require(store.record(site, state: WatchState(), draft: AlertDraft(title: "Back up", body: ""), now: thisSecond + 90))
        store.markAlertsSeen(on: page)
        #expect(store.alerts.first { $0.id == later.id }?.seen == false)
        store.clearAlerts(on: page)
        #expect(store.alerts.contains { $0.id == later.id })
        #expect(!store.alerts.isEmpty && store.alerts.allSatisfy { !$0.seen && !page.contains($0.id) })
        #expect(try store.db.first("SELECT COUNT(*) FROM alerts") { $0.int(0) } == 5 * Store.perWatch + 2 - page.count)
    }

    @Test func clearDoesNotBringUpAnOlderPage() throws {
        let store = try openStore()
        let watches = try (0..<10).map { i in try #require(store.addWatch(name: "Log \(i)", source: .hook(key: "log\(i)"), rule: .everything)) }
        try store.db.transaction {
            for i in 0..<400 {
                try store.db.run("INSERT INTO alerts (watch_id, title, body, created_at, seen) VALUES (?, 'Log', '', ?, 1)", watches[i % 10], thisSecond)
            }
        }
        try store.loadAlerts()
        #expect(store.alerts.count == 200)
        store.clearAlerts(on: Set(store.alerts.map(\.id)))
        #expect(store.alerts.isEmpty)
        try expectScreenMatchesDisk(store)
    }

    @Test func clearKeepsOtherUnreadAlertsAndLateArrivals() throws {
        let store = try openStore()
        let privateWatch = try #require(store.addWatch(name: "Private", source: page, rule: .changes))
        func add(_ title: String, _ time: Int, seen: Bool = true, watch: Int? = nil) throws -> Int {
            try store.db.insert("INSERT INTO alerts (watch_id, title, body, created_at, seen) VALUES (?, ?, '', ?, ?)", watch, title, time, seen)
        }
        _ = try add("Old", 1)
        _ = try add("Unread", 2, seen: false)
        _ = try add("Waiting", 3, watch: privateWatch)
        let shown = try add("Shown", 4, seen: false)
        let hidden = try add("Now private", 5, watch: privateWatch)
        _ = try add("Backdated", 0)
        _ = try add("New", 6)
        try store.loadAlerts()
        store.clearAlerts(on: [], butOf: [privateWatch])
        store.clearAlerts(on: [Int.max], butOf: [privateWatch])
        #expect(store.alerts.count == 7)
        store.clearAlerts(on: [shown, hidden], butOf: [privateWatch])
        #expect(store.alerts.map(\.title) == ["New", "Now private", "Waiting", "Unread", "Backdated"])
        try expectScreenMatchesDisk(store)
    }

    @Test func moreUnansweredAlertsThanFit() throws {
        let store = try openStore()
        for i in 0...Store.unreadLimit / Store.perWatch {
            let watch = try #require(store.addWatch(name: "Watch \(i)", source: page, rule: .changes))
            try store.db.transaction {
                for _ in 0..<Store.perWatch {
                    try store.db.run("INSERT INTO alerts (watch_id, title, body, created_at) VALUES (?, 'New', '', ?)", watch, thisSecond)
                }
            }
        }
        store.tidy()
        let total = store.watches.count * Store.perWatch
        #expect(store.alerts.count == Store.unreadLimit && store.unreadAlerts(butOf: []) == total)
        store.markAlertsSeen()
        #expect(store.unreadAlerts(butOf: []) == total - Store.unreadLimit, "the rest still count while the first page is open")
        store.clearAlerts()
        #expect(store.alerts.count == total - Store.unreadLimit && store.alerts.allSatisfy { !$0.seen })
    }

    @Test func alerts() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .changes))
        for i in 0..<520 { store.record(id, state: WatchState(), draft: AlertDraft(title: "\(i)", body: ""), now: thisSecond + Double(i)) }
        #expect(store.alerts.count == Store.perWatch && store.alerts.first?.title == "519")
        #expect(store.unreadAlerts(butOf: []) == Store.perWatch)
        #expect(store.unreadAlerts(butOf: [id]) == 0)
        store.tidy()
        #expect(try store.db.first("SELECT COUNT(*) FROM alerts") { $0.int(0) } == Store.perWatch)
        store.markAlertsSeen()
        #expect(store.alerts.count == Store.perWatch && store.alerts.allSatisfy { $0.seen })
        #expect(try store.db.first("SELECT COUNT(*) FROM alerts WHERE seen = 0") { $0.int(0) } == 0)
        let last = store.alerts[0].id
        store.clearAlerts()
        #expect(store.alerts == [])
        #expect(try #require(store.record(id, state: WatchState(), draft: AlertDraft(title: "x", body: ""))).id > last, "an old notification must not lead to a new alert")
        // Some have to wait, and nobody has seen those.
        let other = try #require(store.addWatch(name: "o", source: page, rule: .changes))
        for watch in [id, other] { store.record(watch, state: WatchState(), draft: AlertDraft(title: "of \(watch)", body: "")) }
        _ = store.receive(InboxEvent(type: .notify, title: "of nobody"))
        store.markAlertsSeen(butOf: [other])
        #expect(Set(store.alerts.filter { !$0.seen }.map(\.title)) == ["of \(other)"] && store.alerts.count == 4)
        store.clearAlerts(butOf: [other])
        #expect(store.alerts.map(\.title) == ["of \(other)"] && !store.alerts[0].seen)
        store.markAlertsSeen()
        #expect(store.alerts.map(\.seen) == [true])
        store.deleteWatch(id); store.deleteWatch(other)
        #expect(store.alerts == [] && store.watches == [])
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    /// A database from before watches knew that they have a token. GitLab ones always have.
    @Test func anOlderDatabaseIsBroughtUpToDate() throws {
        do {
            let db = try Database(path: home.database.path)
            try db.execute(Schema.migrations[0])
            try db.execute("PRAGMA user_version = 1")
            for (name, source, rule) in [("GitLab", #"{"gitlab":{"server":"https://git.example.com"}}"#, #"{"everything":{}}"#), ("Site", #"{"site":{"url":"https://example.com"}}"#, #"{"outage":{}}"#)] {
                try db.run("INSERT INTO watches (name, source, rule, every, labels, paused) VALUES (?, ?, ?, 120, '', 1)", name, source, rule)
            }
        }
        let store = try openStore()
        #expect(store.watches.map(\.name) == ["GitLab", "Site"] && store.watches.map(\.hasHeaders) == [true, false])
        #expect(store.recoveryNote == nil && home.backupFiles().count == 1, "with a backup from before")
        #expect(store.addWatch(name: "n", source: page, rule: .changes, headerVersion: 4) != nil && store.watches[2].headerVersion == 4)
        try expectScreenMatchesDisk(store)
    }

    /// A new token has to be tried at once, even if the next check is hours away and the app is quit right after saving.
    @Test func aNewTokenMakesItCheckAgain() throws {
        let store = try openStore(), id = try #require(store.addWatch(name: "n", source: page, rule: .changes, headerVersion: 1))
        var state = WatchState()
        (state.value, state.failures) = ("known", 5)
        store.record(id, state: state, draft: nil, next: thisSecond + 9999)
        var watch = store.watches[0]
        watch.name = "other"
        #expect(store.updateWatch(watch) && store.watches[0].nextCheckAt == thisSecond + 9999)
        watch.headerVersion += 1
        #expect(store.updateWatch(watch) && store.watches[0].nextCheckAt == nil && store.watches[0].state.value == "known", "and what it knew stays")
        try expectScreenMatchesDisk(store)
    }

    @Test func secretsStayOutOfTheDatabase() throws {
        let secrets = MemorySecrets(), address = "https://api.example.com/v1", token = ["Authorization": "Bearer hush"]
        #expect(secrets.headers(for: 1, at: address) == [:])
        secrets.set(token, for: 1, at: address)
        #expect(secrets.headers(for: 1, at: address) == token && secrets.headers(for: 2, at: address) == [:])
        // The same server, however the address is written. Any other server gets nothing.
        for same in ["api.example.com/other", "HTTPS://API.example.com:443/v2"] { #expect(secrets.headers(for: 1, at: same) == token, "\(same)") }
        for other in ["https://example.com/v1", "http://api.example.com/v1", "https://api.example.com:8443/v1", "https://api.example.com.evil.net/v1", "", "nonsense://"] {
            #expect(secrets.headers(for: 1, at: other) == [:], "\(other)")
        }
        secrets.set([:], for: 1, at: address)
        #expect(secrets.headers(for: 1, at: address) == [:])
    }
}
