import Foundation
import Testing
@testable import VersoCore

/// Mail on the watchlist, from a new one in the inbox to the alert, at the right time of day.
@MainActor @Suite("Mail watches")
final class MailWatchTests: HomeTest {
    /// An inbox in memory.
    private final class Inbox: MailLine, @unchecked Sendable {
        private let lock = NSLock()
        private var mails: [Mail] = [], trouble: MailTrouble?, count = 0, passwords: [String] = []
        func arrive(_ subject: String) { lock.withLock { let id = "\(mails.count + 1)"; mails.insert(Mail(id: id, thread: id, sender: "Anna", subject: subject, date: .now), at: 0) } }
        var problem: MailTrouble? { get { lock.withLock { trouble } } set { lock.withLock { trouble = newValue } } }
        var looks: Int { lock.withLock { count } }
        var used: [String] { lock.withLock { passwords } }
        func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook {
            let (mails, trouble) = lock.withLock { count += 1; passwords.append(password); return (self.mails, self.trouble) }
            if let trouble { throw trouble }
            var look = MailLook(ids: mails.map(\.id), mails: known.map { known in mails.filter { !known.contains($0.id) } } ?? Array(mails.prefix(1)))
            look.order = MailOrder(validity: 1, next: UInt32(mails.count + 1))
            return look
        }
    }

    private let inbox = Inbox(), said = Collector<[String]>(), secrets = MemorySecrets(), source = WatchSource.mail(address: "anna@example.com", picks: MailPicks(profile: .personal))
    private func rig(every: Double = 3600) throws -> (store: Store, engine: WatchEngine, id: Int) {
        let store = try openStore(), engine = WatchEngine(store: store, checker: Checker(mail: inbox), secrets: secrets)
        engine.announce = { [said] in said.add($0.map(\.body)) }
        let id = try #require(store.addWatch(name: "Mail", source: source, rule: .everything, every: every, headerVersion: 1))
        secrets.set(["app-password": "abcdefghijklmnop"], for: id, at: source.address ?? "")
        return (store, engine, id)
    }

    @Test func switchingOffStopsChecksButKeepsTheInbox() async throws {
        let (store, engine, id) = try rig()
        defer { engine.stop() }
        engine.start()
        await eventually("baseline") { store.watches[0].checkedAt != nil }
        engine.setChecking(false)
        inbox.arrive("While away")
        engine.checkNow(id)
        engine.hoursChanged()
        engine.sleep()
        engine.wake()
        try VersoCore.Inbox.drop(.init(type: .task, title: "Saved"), into: home.inbox)
        try VersoCore.Inbox.drop(.init(type: .notify, title: "Quiet"), into: home.inbox)
        try VersoCore.Inbox.drop(.init(type: .connect, title: "GitLab"), into: home.inbox)
        var connections = 0
        engine.connect = { _ in connections += 1 }
        await eventually("other incoming work is filed") { store.issues.count == 1 && store.alerts.count == 1 }
        #expect(connections == 0 && inbox.looks == 1 && engine.isIdle && said.all.isEmpty)
        #expect(store.setTogether([WatchEngine.quietStart(for: store.watches)]))
        engine.opens = { _ in .distantFuture }
        engine.resting = { _ in true }
        engine.setChecking(true)
        engine.hoursChanged()
        await eventually("first look and deferred connection") { inbox.looks == 2 && !engine.isChecking(id) && connections == 1 }
        #expect(said.all.isEmpty && store.alerts.count == 1)
        engine.resting = { _ in false }
        engine.opens = { _ in nil }
        inbox.arrive("Afterwards")
        engine.checkNow(id)
        await eventually("only new mail is announced") { said.all == [["Afterwards"]] }
    }

    @Test(arguments: [true, false]) func aDelayedBaselineDoesNotSwallowNewMail(_ checkedBefore: Bool) async throws {
        let (store, engine, id) = try rig()
        defer { engine.stop() }
        if !checkedBefore { engine.setChecking(false) }
        engine.start()
        await eventually("first look") { !engine.isChecking(id) }
        engine.setChecking(false)
        inbox.arrive("While off")
        inbox.problem = .offline
        #expect(store.setTogether([WatchEngine.quietStart(for: store.watches)]))
        engine.setChecking(true)
        engine.checkNow(id)
        await eventually("offline") { store.watches[0].state.offlineSince != nil }
        inbox.arrive("After switching on")
        inbox.problem = nil
        // When the network reports itself late, a check can be under way that still hears “offline”. Then it has to look again.
        await eventually("back") {
            if store.watches[0].state.offlineSince != nil { engine.checkNow(id) }
            return store.watches[0].state.offlineSince == nil && !engine.isChecking(id)
        }
        #expect(said.all == [["After switching on"]])
        #expect(store.alerts.map(\.body) == ["After switching on"])
    }

    @Test(arguments: [true, false]) func lateFeedsKeepUndatedAndNewEntries(_ checkedBefore: Bool) throws {
        let feed = """
        <feed>
          <entry><title>Before</title><published>2025-01-01T00:00:00Z</published></entry>
          <entry><title>Undated</title></entry>
          <entry><title>After</title><updated>2025-01-03T00:00:00Z</updated></entry>
          <entry><title>Older</title><pubDate>Wed, 01 Jan 2025 00:00:00 GMT</pubDate></entry>
        </feed>
        """
        let items = try #require(FeedParser.parse(Data(feed.utf8)))
        let since = try #require(Forge.date("2025-01-02T00:00:00Z"))
        var watch = Watch(id: 1, name: "Updates", source: .feed(url: "https://example.invalid"), rule: .everything)
        if checkedBefore { watch.state.seenItems = [] }
        let finding = Finding(value: "Updates", items: items)
        func check(_ immediate: Bool) -> WatchEngine.Verdict {
            WatchEngine.compare(.found(finding), .init(watch: watch, previous: nil, opened: [:], calendar: .current, isBack: false,
                                                        baseline: .init(since: since, immediate: immediate)))
        }
        #expect(check(true).draft?.body == "After")
        let delayed = check(false)
        #expect(delayed.draft?.body == "Undated\nAfter")
        #expect(delayed.state.seenItems?.count == 4)
    }

    @Test(arguments: [true, false]) func brokenOnReturnIsReportedOnce(_ resting: Bool) async throws {
        let (store, engine, id) = try rig()
        defer { engine.stop() }
        inbox.problem = .refused("Sign in again")
        engine.start()
        for look in 1...2 {
            engine.checkNow(id)
            await eventually("failure") { store.watches[0].state.failures == look }
        }
        engine.setChecking(false)
        #expect(store.setTogether([WatchEngine.quietStart(for: store.watches)]))
        engine.resting = { _ in resting }
        engine.setChecking(true)
        for look in 3...4 {
            engine.checkNow(id)
            await eventually("still broken") { store.watches[0].state.failures == look }
        }
        #expect(store.watches[0].state.problemReported && store.alerts.count == 1 && said.all.count == 1)
    }

    @Test func mailStaysWithItsMailbox() throws {
        let store = try openStore()
        let id = try #require(store.addWatch(name: "Mail", source: source, rule: .everything))
        let other = try #require(store.addWatch(name: "Other", source: source, rule: .everything))
        for watch in [id, other] { store.record(watch, state: WatchState(), draft: AlertDraft(title: "Mail", body: "Private")) }
        var edit = store.watches[0]
        edit.name = "Renamed"
        edit.source = .mail(address: "ANNA@example.com", picks: MailPicks(profile: .work))
        #expect(store.updateWatch(edit) && store.alerts.count == 2)
        edit.source = .mail(address: "new@example.com", picks: MailPicks(profile: .work))
        #expect(store.updateWatch(edit) && store.alerts.map(\.watchID) == [other])
        #expect(try Store(home: home).alerts.map(\.watchID) == [other])
    }

    @Test func anyTimeInsteadOfAfterWork() async throws {
        let (store, engine, _) = try rig()
        defer { engine.stop() }
        engine.opens = { watch in if case .mail(_, let picks) = watch.source, picks.profile == .personal { .now.addingTimeInterval(3600) } else { nil } }
        engine.start()
        await eventually("the first look") { store.watches[0].state.value == "Nothing new" }
        inbox.arrive("From this morning")
        var watch = store.watches[0]
        watch.source = .mail(address: "anna@example.com", picks: MailPicks())
        #expect(store.updateWatch(watch))
        await eventually("(it looks)") { store.watches[0].state.value == "1 important mail" }
        #expect(said.all == [["From this morning"]], "it is taken for known, without a word: \(store.watches[0].state.seenItems ?? [])")
    }

    @Test func offlineIsNoCheck() async throws {
        let (store, engine, id) = try rig()
        defer { engine.stop() }
        engine.start()
        await eventually("the first look") { store.watches[0].checkedAt != nil }
        let checked = store.watches[0].checkedAt
        inbox.problem = .offline
        try await Task.sleep(for: .milliseconds(50))
        engine.checkNow(id)
        await eventually("(it tries)") { inbox.looks == 2 && !engine.isChecking(id) }
        let since = try #require(store.watches[0].state.offlineSince)
        #expect(store.watches[0].checkedAt == checked)
        engine.checkNow(id)
        await eventually("still offline") { inbox.looks == 3 && !engine.isChecking(id) }
        let saved = try Store(home: home).watches[0]
        // SQLite stores seconds since 1970, so compare in that clock’s precision.
        #expect(saved.checkedAt?.timeIntervalSince1970 == checked?.timeIntervalSince1970)
        #expect(saved.state.offlineSince == since && saved.nextCheckAt != nil)
        inbox.problem = nil
        engine.checkNow(id)
        await eventually("back online") { store.watches[0].state.offlineSince == nil }
        #expect(store.watches[0].checkedAt != checked)
    }

    @Test func aNewMailIsToldOnce() async throws {
        let (store, engine, id) = try rig()
        defer { engine.stop() }
        inbox.arrive("Old one")
        engine.start()
        await eventually("the first look") { store.watches[0].state.value == "1 important mail" }
        #expect(said.all.isEmpty && inbox.used == ["abcdefghijklmnop"])
        inbox.arrive("Contract")
        for look in 2...3 { engine.checkNow(id); await eventually("look \(look)") { inbox.looks == look && !engine.isChecking(id) } }
        #expect(said.all == [["Contract"]] && store.alerts.map(\.title) == ["Anna"])
        let fresh = try Store(home: home)
        #expect(fresh.alerts.map(\.body) == ["Contract"] && fresh.watches[0].state.seenItems == ["2", "1"] && fresh.watches[0].source == source && fresh.watches[0].state.lookedAt != nil, "a restart forgets nothing")
        #expect(fresh.watches[0].state.mailOrder == MailOrder(validity: 1, next: 3))
        var other = fresh.watches[0]
        other.source = .mail(address: "other@example.com", picks: MailPicks())
        #expect(fresh.updateWatch(other) && fresh.watches[0].state == WatchState())
        #expect(!(try String(decoding: Data(contentsOf: home.database), as: UTF8.self)).contains("abcdefghijklmnop"), "the password is not in the database")
    }

    @Test func itWaitsForItsPartOfTheDay() async throws {
        let (store, engine, id) = try rig(every: 1)
        defer { engine.stop() }
        var opening: Date? = .now.addingTimeInterval(3600)
        engine.opens = { _ in opening }
        engine.start()
        await eventually("the first look doesn’t wait: it says nothing and shows that it works") { store.watches[0].state.value == "Nothing new" }
        inbox.arrive("From a friend")
        // Whatever makes the engine look around, nobody looks into this inbox.
        for _ in 0..<4 { engine.hoursChanged(); engine.checkNow(id); try await Task.sleep(for: .milliseconds(400)) }
        #expect(inbox.looks == 1 && said.all.isEmpty && !engine.isIdle, "but it will")

        opening = nil
        engine.hoursChanged()
        await eventually("then it is told, whenever it came") { said.all == [["From a friend"]] }
        let end = Date.now.addingTimeInterval(1.5)
        engine.opens = { _ in end > .now ? end : nil }
        inbox.arrive("Another")
        await eventually("nobody has to say that it is time") { said.count == 2 }
        #expect(Date.now >= end)
    }

    /// Otherwise nobody would know before the evening whether a new password is right.
    @Test func oneThatIsInTroubleLooksWheneverItCan() async throws {
        let (store, engine, id) = try rig(every: 1)
        defer { engine.stop() }
        engine.start()
        await eventually("(the first look)") { store.watches[0].state.seenItems == [] }
        inbox.problem = .refused("Make a new one.")
        engine.checkNow(id)
        await eventually("it is refused") { store.watches[0].state.problem == "Make a new one." }
        engine.opens = { _ in .now.addingTimeInterval(3600) }
        inbox.problem = nil
        engine.checkNow(id)
        await eventually("and works again") { store.watches[0].state.problem == nil }
        let looks = inbox.looks
        try await Task.sleep(for: .seconds(1.5))
        #expect(inbox.looks == looks, "and from then on it waits")
    }
}
