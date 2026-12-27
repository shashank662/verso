import Darwin
import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Watch scheduling and script replay")
final class InboxReplayTests: HomeTest {
    @Test func aLongWeekendDoesNotHoldUpStartupOrLoseEventsOnRestart() async throws {
        let store = try openStore()
        let engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        let start = thisSecond - 3000
        let names = (0..<2000).map { "Event \($0)" }
        for (i, name) in names.enumerated() {
            try Inbox.drop(InboxEvent(type: i.isMultiple(of: 2) ? .idea : .task, title: name), into: home.inbox, now: start + Double(i))
        }
        var filed: [String] = []
        engine.added = { filed += $0.map(\.title) }
        let duration = ContinuousClock().measure { engine.start() }
        #expect(duration < .milliseconds(100 * slowness))
        await eventually("the first portion arrives") { !filed.isEmpty }
        engine.stop()
        #expect(filed.count < names.count)
        engine.start()
        try await eventually("every waiting file is committed", within: 60) { try self.pending() == 0 }
        #expect(filed == names)
        #expect(store.ideas.count == 1000 && store.issues.count == 1000)
        try expectScreenMatchesDisk(store)
    }

    @Test func aBurstOfScriptsIsAnnouncedOnce() async throws {
        let store = try openStore(), engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        for i in 0..<400 { try Inbox.drop(InboxEvent(type: .notify, title: "Event \(i)"), into: home.inbox) }
        var counts: [Int] = []
        engine.announce = { counts.append($0.count) }
        engine.start()
        try await eventually("the last alert arrives") { try pending() == 0 && !counts.isEmpty }
        #expect(counts == [400])
    }

    @Test(arguments: [true, false])
    func everyFiledAlertIsAnnouncedOnceAcrossAnInterruption(_ sleeps: Bool) async throws {
        let store = try openStore(), engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        engine.wakePause = 0
        var said = [String](), interrupted = false
        engine.announce = { said += $0.map(\.title) }
        // Stop after the first commit, before its files can be removed.
        try Inbox.drop(InboxEvent(type: .idea, title: "Pause here"), into: home.inbox, now: thisSecond - 200)
        for key in ["muted", "paused", "deleted"] {
            var event = InboxEvent(type: .notify, title: key)
            event.hook = key
            try Inbox.drop(event, into: home.inbox, now: thisSecond - 180)
        }
        let titles = (0..<120).map { "Event \($0)" }
        for (i, title) in titles.enumerated() {
            try Inbox.drop(InboxEvent(type: .notify, title: title), into: home.inbox, now: thisSecond - 120 + Double(i))
        }
        engine.added = { [weak engine] _ in
            for var watch in store.watches {
                switch watch.name {
                case "muted": watch.mutedUntil = .now + 60
                case "paused": watch.paused = true
                default: store.deleteWatch(watch.id); continue
                }
                store.updateWatch(watch)
            }
            interrupted = true
            if sleeps { engine?.sleep() } else { engine?.stop() }
        }
        engine.start()
        await eventually("the first portion is committed") { interrupted }
        #expect(said.count == Inbox.portion - 4)
        if sleeps { engine.wake() } else { engine.start() }
        try await eventually("the rest is announced") { try self.pending() == 0 && said.count >= titles.count }
        #expect(said == titles)
    }

    @Test func oneThatCannotBeFiledWaitsWithoutHoldingUpTheOthers() async throws {
        let store = try openStore(), engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        for i in 0..<20 { try Inbox.drop(InboxEvent(type: .idea, title: "Event \(i)"), into: home.inbox) }
        try store.db.execute("CREATE TRIGGER fail BEFORE INSERT ON ideas WHEN new.body = 'Event 10' BEGIN SELECT RAISE(ABORT, 'full'); END")
        engine.retryDelay = 0.1
        engine.start()
        try await eventually("all but one of them are filed") { try pending() == 1 }
        #expect(store.problem != nil && store.ideas.count == 19)
        try store.db.execute("DROP TRIGGER fail")
        try await eventually("the last one is tried again") { try pending() == 0 }
        #expect(store.ideas.count == 20)
    }

    private func pending() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: home.inbox.path).count { $0.hasSuffix(".json") }
    }

    @Test func hoursAreCheckedAgainWhenAQueuedWatchGetsItsTurn() async throws {
        let store = try openStore()
        var state = WatchState()
        state.seenItems = []
        for index in 0...WatchEngine.maxAtOnce {
            try #require(store.addWatch(name: "local \(index)", source: .wispr, rule: .everything, state: state) != nil)
        }
        let last = try #require(store.watches.last?.id)
        let engine = WatchEngine(store: store, checker: Checker(wispr: file("missing")), secrets: MemorySecrets())
        defer { engine.stop() }
        engine.start()
        #expect(engine.isChecking(last))
        // No check can report back to the main actor until this test yields.
        engine.opens = { $0.id == last ? thisSecond + 3600 : nil }
        engine.hoursChanged()
        await eventually("the other checks finish") { store.watches.dropLast().allSatisfy { $0.checkedAt != nil } && !engine.isChecking(last) }
        #expect(store.watches.last?.checkedAt == nil)
        engine.opens = { _ in nil }
        engine.hoursChanged()
        await eventually("back on duty") { store.watches.last?.checkedAt != nil }
    }

    @Test func aConnectionStillWaitsIfVersoStopsBeforeHandlingIt() async throws {
        let event = InboxEvent(type: .connect, title: "wispr")
        try Inbox.drop(event, into: home.inbox)
        let first = WatchEngine(store: try openStore(), secrets: MemorySecrets())
        first.connect = { _ in Issue.record("The first engine had already stopped") }
        first.start()
        first.stop()
        #expect(try pending() == 1)

        let engine = WatchEngine(store: try openStore(), secrets: MemorySecrets())
        defer { engine.stop() }
        engine.start()
        #expect(try pending() == 1)
        var handled: [String] = []
        engine.connect = { handled.append($0.id) }
        try await eventually("the handler receives the request after restart") { try pending() == 0 }
        #expect(handled == [event.id])
    }

    @Test func aRestartUsesTheCurrentConnectionHandler() async throws {
        let event = InboxEvent(type: .connect, title: "wispr")
        try Inbox.drop(event, into: home.inbox)
        let engine = WatchEngine(store: try openStore(), secrets: MemorySecrets())
        defer { engine.stop() }
        engine.connect = { _ in Issue.record("A stale handler ran after a restart") }
        engine.start()
        engine.stop()
        var handled: [String] = []
        engine.connect = { handled.append($0.id) }
        engine.start()
        try await eventually("the current handler receives the request") { try pending() == 0 }
        #expect(handled == [event.id])
    }

    @Test func retryingAReceiptDoesNotConnectTwice() async throws {
        let store = try openStore()
        let event = InboxEvent(type: .connect, title: "github")
        try Inbox.drop(event, into: home.inbox)
        try Inbox.drop(event, into: home.inbox)
        let engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        var handled: [String] = [], added: [String] = []
        engine.connect = { incoming in
            handled.append(incoming.id)
            #expect((try? self.pending()) == 2)
            try? store.db.execute("PRAGMA query_only = ON")
        }
        engine.added = { added += $0.map(\.id) }
        engine.retryDelay = 0.05
        engine.start()
        engine.drainInbox()
        await eventually("receipt failed to save") { store.problem != nil }
        #expect(try pending() == 2)
        #expect(handled == [event.id] && added.isEmpty)
        try store.db.execute("PRAGMA query_only = OFF")
        try await eventually("receipt retried without a new event") { try pending() == 0 }
        #expect(handled == [event.id] && added == [event.id])
        engine.stop()
        try Inbox.drop(event, into: home.inbox)
        engine.start()
        try await eventually("the duplicate receipt is cleared") { try pending() == 0 }
        #expect(handled == [event.id] && added == [event.id])
    }

    @Test func failedFileRemovalDoesNotRepeatAReaction() async throws {
        let store = try openStore()
        let engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        var added: [String] = []
        engine.added = { added += $0.map(\.id) }
        engine.retryDelay = 0.05
        let event = InboxEvent(type: .idea, title: "once")
        try Inbox.drop(event, into: home.inbox)
        try #require(chmod(home.inbox.path, 0o500) == 0)
        defer { chmod(home.inbox.path, 0o700) }
        engine.start()
        engine.drainInbox()
        await eventually("the write succeeds before the unlink") { !store.ideas.isEmpty }
        #expect(try pending() == 1)
        try #require(chmod(home.inbox.path, 0o700) == 0)
        try await eventually("cleanup retries") { try pending() == 0 }
        #expect(added == [event.id] && store.ideas.count == 1)
    }
}
