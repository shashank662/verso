import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

private final class WatchingSecrets: Secrets, Sendable {
    let inner = MemorySecrets(), onMain = Mutex(0)
    let reading = Mutex(false), hold = DispatchSemaphore(value: 0)
    let slow: Bool
    init(slow: Bool = false) { self.slow = slow }
    func headers(for watch: Int, at address: String) -> [String: String]? {
        if Thread.isMainThread { onMain.withLock { $0 += 1 } }
        if slow {
            reading.withLock { $0 = true }
            _ = hold.wait(timeout: .now() + 5)
        }
        return inner.headers(for: watch, at: address)
    }
    func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool {
        return inner.set(headers, for: watch, at: address)
    }
}

@Suite("Pinned builds in Watch and the menu", .serialized) @MainActor
struct PinDeskTests {
    private func desk(_ home: Home, _ source: WatchSource, _ secrets: WatchingSecrets, _ headers: [String: String]) throws -> (PinDesk, Store, Preferences, WatchEngine) {
        let store = try Store(home: home), prefs = Preferences(store: store)
        let engine = WatchEngine(store: store, checker: Checker(wispr: home.root, mail: NoMail()), secrets: secrets)
        let id = try #require(store.addWatch(name: "Code", source: source, rule: .everything, paused: true, headerVersion: 1))
        _ = secrets.set(headers, for: id, at: source.address ?? "")
        return (PinDesk(store, prefs, engine), store, prefs, engine)
    }

    /// The figure's menu and VoiceOver, a day after the token ran out.
    @Test func failedRefreshShowsWhenThePinWasLastSeen() async throws {
        let server = "https://git.example.com", works = Mutex(true)
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let (desk, _, prefs, engine) = try desk(home, .gitlab(server: server), WatchingSecrets(), ["PRIVATE-TOKEN": "glpat-abc"])
        desk.get = { _, _ in
            FetchReply(status: works.withLock { $0 } ? 200 : 401, body: Data(#"{"data":{"p0":{"name":"quiz","pipelines":{"nodes":[{"id":"gid://gitlab/Ci::Pipeline/1","status":"SUCCESS","ref":"main","jobs":{"nodes":[{"name":"deploy-prod","status":"SUCCESS"}]}}]}}}}"#.utf8))
        }
        let pin = Pin(server: server, project: "web/quiz", ref: "main")
        prefs.savePins([pin])
        func look() async throws { desk.look(manual: true); while desk.asking { try await Task.sleep(for: .milliseconds(10)) } }
        try await look()
        let good = PinLabel(pin, desk)
        #expect(good.word == "Deployed")
        works.withLock { $0 = false }
        try await look()
        #expect(desk.problem(now: .now) != nil)
        let stale = PinLabel(pin, desk)
        #expect(stale.symbol == "clock" && stale.state?.mark != .good)
        #expect(stale.subtitle.hasPrefix("Deployed to production, seen at ") && stale.spoken.contains(stale.subtitle))
        works.withLock { $0 = true }
        try await look()
        #expect(PinLabel(pin, desk).symbol == good.symbol)
        _ = engine
    }

    @Test func removingAWatchDuringTheTokenRead() async throws {
        let secrets = WatchingSecrets(slow: true), sent = Mutex(false)
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let (desk, store, prefs, engine) = try desk(home, .github(server: "https://github.com"), secrets, GitHub.headers("a-secret"))
        desk.get = { _, _ in sent.withLock { $0 = true }; throw FetchFailure.offline }
        prefs.savePins([Pin(server: "https://github.com", project: "team/book", ref: "main")])
        desk.look(manual: true)
        while desk.asking && !secrets.reading.withLock({ $0 }) { await Task.yield() }
        store.deleteWatch(try #require(store.watches.first?.id))
        secrets.hold.signal()
        while desk.asking { await Task.yield() }
        #expect(!sent.withLock { $0 } && desk.visible.isEmpty)
        _ = engine
    }

    @Test func readTheTokenOffTheMainThread() async throws {
        let secrets = WatchingSecrets()
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let (desk, _, prefs, engine) = try desk(home, .github(server: "https://github.com"), secrets, GitHub.headers("a-secret"))
        desk.get = { _, _ in FetchReply(status: 200, body: Data(#"{"workflow_runs":[]}"#.utf8)) }
        prefs.savePins([Pin(server: "https://github.com", project: "team/book", ref: "main")])
        desk.look(manual: true)
        while desk.asking { try await Task.sleep(for: .milliseconds(10)) }
        #expect(secrets.onMain.withLock { $0 } == 0)
        _ = engine
    }
}
