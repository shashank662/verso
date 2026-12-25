import Darwin
import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Watch scheduling and script replay")
final class InboxReplayTests: HomeTest {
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
        #expect(try pending() == 0)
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
        #expect(try pending() == 1)
        try #require(chmod(home.inbox.path, 0o700) == 0)
        try await eventually("cleanup retries") { try pending() == 0 }
        #expect(added == [event.id] && store.ideas.count == 1)
    }
}
