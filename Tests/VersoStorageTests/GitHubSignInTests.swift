import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Keeping a GitHub sign-in")
final class GitHubSignInTests: HomeTest {
    private let server = "https://work.example:8443"
    private let secrets = MemorySecrets()
    private let get: Pin.Source.Get = { _, _ in FetchReply(status: 200, body: Data(#"{"login":"Sam"}"#.utf8)) }

    private func setup(_ user: String = "sam", _ token: String = "gho_old") throws -> (Store, Watch, GitHubSignIn) {
        let store = try openStore()
        var state = WatchState()
        state.github = GitHubMemory(account: user)
        let id = try #require(store.addWatch(name: "Work", source: .github(server: server), rule: .everything, headerVersion: 2, state: state))
        secrets.set(GitHub.headers(token), for: id, at: server)
        return (store, try #require(store.watches.first), GitHubSignIn(store, secrets))
    }

    @Test(arguments: ["rename", "pause", "server", "delete", "disconnect", "token"])
    func onlyAChangeOfConnectionDiscardsTheAnswer(_ edit: String) async throws {
        let (store, watch, signIn) = try setup()
        let (answers, reply) = AsyncStream<String>.makeStream(), calls = Collector<String>()
        signIn.ask = { host, user in
            calls.add(host)
            return await answers.first { _ in true }
        }
        let work = Task { try await signIn.renew(watch, refused: "gho_old", manual: false, get: get) }
        await eventually("gh was asked") { calls.count == 1 }
        var next = watch
        switch edit {
        case "rename":
            next.name = "Other"
            next.labels = ["Work"]
            next.every += 60
            next.mutedUntil = .now + 60
            store.updateWatch(next)
        case "pause": next.paused = true; store.updateWatch(next)
        case "server": next.source = .github(server: "https://other.example"); store.updateWatch(next)
        case "delete": store.deleteWatch(watch.id); secrets.set([:], for: watch.id, at: server)
        case "disconnect": secrets.set([:], for: watch.id, at: server)
        default: secrets.set(GitHub.headers("ghp_mine"), for: watch.id, at: server)
        }
        let expected = secrets.headers(for: watch.id, at: server)
        reply.yield("ghu_new")
        reply.finish()
        let answer = try? await work.value
        if edit == "rename" {
            #expect(answer == "ghu_new")
            #expect(secrets.headers(for: watch.id, at: server) == GitHub.headers("ghu_new"))
            return
        }
        #expect(answer == nil)
        #expect(secrets.headers(for: watch.id, at: server) == expected)
        #expect(secrets.headers(for: watch.id, at: "https://other.example") == [:])
    }

    @Test(arguments: [true, false])
    func reconnectForgetsTheOldAccountAndItsWait(_ blocked: Bool) async throws {
        let (store, watch, signIn) = try setup()
        var state = watch.state
        state.accountVersion = watch.headerVersion
        store.record(watch.id, state: state, draft: nil)
        signIn.ask = { _, _ in nil }
        if blocked { _ = try await signIn.renew(watch, refused: "gho_old", manual: false, get: get) }
        var next = try #require(store.watches.first)
        next.headerVersion += 1
        store.updateWatch(next)
        secrets.set(GitHub.headers("ghu_after"), for: watch.id, at: server)
        signIn.ask = { _, user in
            #expect(user == nil)
            return "gho_new"
        }
        let current = try #require(store.watches.first)
        #expect(try await signIn.renew(current, refused: "ghu_after", manual: false, get: get) == "gho_new")
    }

    @Test func waitAfterTheSameOrMissingAnswer() async throws {
        let (_, watch, signIn) = try setup()
        let start = ContinuousClock.now
        var time = start
        signIn.now = { time }
        let calls = Collector<String>()
        signIn.ask = { host, user in
            calls.add(host)
            #expect(user == "sam")
            return calls.count == 1 ? "gho_old" : nil
        }
        for second in [0, 599, 600, 601] {
            time = start + .seconds(second)
            #expect(try await signIn.renew(watch, refused: "gho_old", manual: false, get: get) == nil)
            #expect(calls.count == (second < 600 ? 1 : 2))
        }
        #expect(try await signIn.renew(watch, refused: "gho_old", manual: true, get: get) == nil)
        #expect(calls.all == Array(repeating: "work.example:8443", count: 3))
        #expect(secrets.headers(for: watch.id, at: server) == GitHub.headers("gho_old"))
    }

    @Test func aManualCheckCanFindGhBusyAfterAnEarlierRefusal() async throws {
        let (_, watch, signIn) = try setup()
        let calls = Collector<String>()
        signIn.ask = { host, _ in
            calls.add(host)
            switch calls.count {
            case 1: return nil
            case 2: throw GitHubTool.TimedOut()
            default: return "ghu_new"
            }
        }
        #expect(try await signIn.renew(watch, refused: "gho_old", manual: false, get: get) == nil)
        do {
            _ = try await signIn.renew(watch, refused: "gho_old", manual: true, get: get)
            Issue.record("Expected a timeout")
        } catch is GitHubTool.TimedOut {}
        #expect(try await signIn.renew(watch, refused: "gho_old", manual: false, get: get) == "ghu_new")
    }

    @Test func theSecondRefusalUsesTheFirstAnswer() async throws {
        let (_, watch, signIn) = try setup()
        let calls = Collector<String>()
        signIn.ask = { host, _ in calls.add(host); return "ghu_new" }
        for _ in 1...2 {
            #expect(try await signIn.renew(watch, refused: "gho_old", manual: false, get: get) == "ghu_new")
        }
        #expect(calls.count == 1)
    }

    @Test(arguments: ["ghp_mine", "github_pat_mine", "not-from-gh"])
    func leavePersonalTokensAlone(_ token: String) async throws {
        let (_, watch, signIn) = try setup("sam", token)
        signIn.ask = { _, _ in Issue.record("A personal token never needs gh"); return nil }
        #expect(try await signIn.renew(watch, refused: token, manual: true, get: get) == nil)
        #expect(secrets.headers(for: watch.id, at: server) == GitHub.headers(token))
    }

    @Test(arguments: ["other", "sam' --help"])
    func anUnknownAccountCannotBorrowTheActiveOne(_ user: String) async throws {
        let (_, watch, signIn) = try setup(user)
        signIn.ask = { _, name in
            #expect(name == "other")
            return "ghu_new"
        }
        #expect(try await signIn.renew(watch, refused: "gho_old", manual: true, get: get) == nil)
        #expect(secrets.headers(for: watch.id, at: server) == GitHub.headers("gho_old"))
    }
}
