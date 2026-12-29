import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

private final class WatchingSecrets: Secrets, Sendable {
    func entry(for watch: Int) -> SecretEntry?? { nil }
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
    func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool {
        inner.replace(old, with: headers, for: watch, at: address)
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

extension PinDeskTests {
    @Test(arguments: ["pins", "people", "list", "search", "watch", "saved", "echo", "offline", "wait"])
    func aRenewedSignInKeepsTheSameLists(_ operation: String) async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let server = "https://work.example", secrets = MemorySecrets(), calls = Mutex([String]())
        let store = try Store(home: home), prefs = Preferences(store: store)
        var state = WatchState()
        state.github = GitHubMemory(account: "sam")
        let id = try #require(store.addWatch(name: "Work", source: .github(server: server), rule: .everything, headerVersion: 1, state: state))
        secrets.set(GitHub.headers("gho_old"), for: id, at: server)
        let engine = WatchEngine(store: store, secrets: secrets), desk = PinDesk(store, prefs, engine)
        let fixed = Date.now
        desk.clock = { fixed }
        desk.picking = server
        let account = try #require(desk.account(server)), key = PinDesk.ListKey(account: account, page: .init())
        let pin = Pin(server: server, project: "team/book", ref: "main")
        prefs.savePins([pin])
        engine.github.ask = { host, user in
            calls.withLock { $0.append(host) }
            #expect(user == "sam")
            return "ghu_new"
        }
        let sent = Mutex([String]())
        desk.get = { address, headers in
            let token = GitHub.token(in: headers) ?? ""
            sent.withLock { $0.append(token) }
            func reply(_ body: String) -> FetchReply { FetchReply(status: 200, body: Data(body.utf8)) }
            if address.contains("search/issues") { return reply(#"{"items":[]}"#) }
            if token == "gho_old" {
                return FetchReply(status: 401, body: Data(), retryAfter: operation == "wait" ? 60 : nil)
            }
            if operation == "offline" { throw FetchFailure.offline }
            if address.hasSuffix("/user") { return reply(#"{"login":"sam"}"#) }
            if address.contains("user/repos") { return reply("[]") }
            if operation == "echo" { return reply(#"{"workflow_runs":[],"message":"ghu%5Fnew"}"#) }
            return reply(#"{"workflow_runs":[]}"#)
        }
        let previous = PinDesk.ListKey(account: account, page: .init(requests: true, author: .me))
        await desk.load(previous)
        let read = try #require(desk.lists[previous]?.read)
        func look() async {
            desk.look(manual: true)
            while desk.asking { await Task.yield() }
        }
        switch operation {
        case "people": await desk.people(account); #expect(desk.peopleProblem(account) == nil)
        case "list": await desk.load(key); #expect(desk.lists[key] != nil && desk.lists[key]?.problem == nil)
        case "search": await desk.load(key, text: "book"); #expect(desk.search?.text == "book" && desk.search?.list.problem == nil)
        case "offline", "wait":
            await look()
            #expect(desk.problem(now: fixed) == Pin.Problem.away.words(on: .github))
            #expect(secrets.headers(for: id, at: server) == GitHub.headers("gho_old"))
            desk.clock = { fixed + 120 }
            desk.look(automatically: true)
            while desk.asking { await Task.yield() }
            #expect(calls.withLock { $0.count } == 2)
            return
        case "saved":
            secrets.set(GitHub.headers("ghu_new"), for: id, at: server)
            await look()
            #expect(calls.withLock { $0.isEmpty })
            #expect(desk.word(pin) == "No workflow yet")
            return
        case "watch":
            let watch = try #require(store.watches.first)
            #expect(try await engine.github.renew(watch, refused: "gho_old", manual: false, get: desk.get) == "ghu_new")
        case "echo":
            await look()
            #expect(desk.state(pin) == nil && desk.problem(now: fixed) == Pin.Problem.away.words(on: .github))
            return
        default: await look(); #expect(desk.word(pin) == "No workflow yet")
        }
        #expect(calls.withLock { $0 } == ["work.example"])
        #expect(secrets.headers(for: id, at: server) == GitHub.headers("ghu_new"))
        #expect(desk.account(server) == account && desk.lists[previous]?.read == read)
        sent.withLock { $0 = [] }
        await look()
        #expect(!sent.withLock { $0.contains("gho_old") })
        #expect(desk.word(pin) == "No workflow yet" && desk.problem(now: fixed) == nil)
    }
}
