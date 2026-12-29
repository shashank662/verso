import Darwin
import Foundation
import Testing
@testable import VersoCore

/// The whole watchlist, from a real change on a real server or file to the alert.
@MainActor @Suite("Watch engine")
final class WatchEngineTests: HomeTest {
    private struct Rig {
        let store: Store, engine: WatchEngine, server: TestServer, secrets: MemorySecrets
        /// One entry per announcement, each with the titles in it.
        let said: Collector<[String]>
        /// How things stand, for when a wait was in vain.
        @MainActor var sofar: String {
            "said \(said.all), asked for \(server.requests.map(\.path)), problem \(store.problem ?? "none"), " + store.watches.map { watch in
                let next = watch.nextCheckAt.map { String(format: "%.1f s", $0.timeIntervalSinceNow) } ?? "–", offset = watch.state.fileOffset.map(String.init) ?? "–"
                return "\(watch.name): \(watch.state.value ?? "–"), \(watch.state.problem ?? "fine"), offset \(offset), next in \(next)"
            }.joined(separator: "; ")
        }
    }

    /// The user's own files. Verso never looks at changes in its own folder.
    nonisolated private let desk = FileManager.default.temporaryDirectory.appending(path: "verso-desk-\(UUID().uuidString)", directoryHint: .isDirectory)

    override init() throws {
        try super.init()
        try FileManager.default.createDirectory(at: desk, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: desk) }

    override func file(_ name: String) -> URL { desk.appending(path: name) }

    /// What the server answers right now, per path.
    private final class Pages: @unchecked Sendable {
        private let lock = NSLock()
        private var pages: [String: TestServer.Reply] = [:]
        subscript(_ path: String) -> TestServer.Reply {
            get { lock.withLock { pages[path] ?? .text("nothing here", status: 404) } }
            set { lock.withLock { pages[path] = newValue } }
        }
    }
    private let pages = Pages()

    private func rig(on store: Store? = nil) throws -> Rig {
        let server = try TestServer { [pages] in pages[$0.path] }
        let store = try store ?? openStore(), secrets = MemorySecrets(), said = Collector<[String]>()
        let checker = Checker(fetcher: Fetcher(silence: 8, total: 10), priceHost: server.url("").trimmingCharacters(in: ["/"]), onlineProbe: server.url("/probe"))
        let engine = WatchEngine(store: store, checker: checker, secrets: secrets)
        engine.announce = { said.add($0.map(\.title)) }
        return Rig(store: store, engine: engine, server: server, secrets: secrets, said: said)
    }

    private func watch(_ rig: Rig, _ name: String, _ source: WatchSource, _ rule: WatchRule = .changes, every: Double = 3600, headerVersion: Int = 0) throws -> Int {
        try #require(rig.store.addWatch(name: name, source: source, rule: rule, every: every, headerVersion: headerVersion))
    }
    private func value(_ rig: Rig, _ id: Int) -> String? { rig.store.watches.first { $0.id == id }?.state.value }

    /// "Check now", and wait until it has been.
    private func check(_ rig: Rig, _ id: Int) async {
        rig.engine.checkNow(id)
        await eventually("the check is done: \(rig.sofar)") { !rig.engine.isChecking(id) }
    }

    @Test func ghRenewsTheWatchQuietly() async throws {
        let rig = try rig(), asked = Collector<String>()
        defer { rig.engine.stop() }
        let server = rig.server.url("")
        var state = WatchState()
        state.github = GitHubMemory(account: "sam")
        let id = try #require(rig.store.addWatch(name: "Code", source: .github(server: server, comments: false), rule: .everything, headerVersion: 1, state: state))
        rig.secrets.set(GitHub.headers("gho_old"), for: id, at: server)
        rig.engine.github.ask = { host, user in
            asked.add(host)
            #expect(user == "sam")
            return "ghu_new"
        }
        rig.server.answer { request in
            guard request.headers["authorization"] == "Bearer ghu_new" else { return .text("", status: 401) }
            if request.path == "/api/v3/user" { return .text(#"{"login":"sam"}"#) }
            if request.path.contains("/user/repos") { return .text("[]") }
            return .text(#"{"items":[]}"#)
        }
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { !rig.engine.isChecking(id) && rig.store.watches[0].checkedAt != nil }
        #expect(asked.all == [String(server.dropFirst("http://".count))])
        #expect(rig.secrets.headers(for: id, at: server) == GitHub.headers("ghu_new"))
        #expect(rig.store.watches[0].state.github?.account == "sam")
        #expect(rig.store.watches[0].headerVersion == 1 && rig.said.all.isEmpty && rig.store.alerts.isEmpty)
        #expect(rig.server.requests.filter { $0.path == "/api/v3/user" }.count == 3)
    }

    @Test(arguments: [500, 429, 0])
    func anUnansweredAccountCheckCanTryAgain(_ status: Int) async throws {
        let rig = try rig(), calls = Collector<String>()
        let server = rig.server.url("")
        var state = WatchState()
        state.github = GitHubMemory(account: "sam")
        let id = try #require(rig.store.addWatch(name: "Work", source: .github(server: server), rule: .everything, headerVersion: 1, state: state))
        let watch = try #require(rig.store.watches.first)
        rig.secrets.set(GitHub.headers("gho_old"), for: id, at: server)
        rig.engine.github.ask = { host, _ in
            calls.add(host)
            if status == 0 { throw GitHubTool.TimedOut() }
            return "ghu_new"
        }
        rig.server.answer { request in
            if request.headers["authorization"] == "Bearer gho_old" { return .text("", status: 401) }
            return .text("", status: status, headers: status == 429 ? ["Retry-After": "121"] : [:])
        }
        var checker = rig.engine.checker
        checker.signIn = (rig.engine.github, watch, false)
        for _ in 0..<2 {
            let result = await checker.check(watch.source, headers: GitHub.headers("gho_old"), known: state)
            #expect(result == .down("GitHub didn’t answer", retryAfter: status == 429 ? 121 : nil))
        }
        #expect(calls.count == 2)
        #expect(rig.secrets.headers(for: id, at: server) == GitHub.headers("gho_old"))
    }

    @Test(arguments: ["gho_old", "ghp_mine"])
    func aRefusalThatAsksForAPauseGetsIt(_ token: String) async throws {
        let rig = try rig(), server = rig.server.url("")
        let id = try watch(rig, "Code", .github(server: server), .everything, headerVersion: 1)
        rig.secrets.set(GitHub.headers("gho_old"), for: id, at: server)
        rig.engine.github.ask = { _, _ in Issue.record("Too early to ask gh"); return nil }
        rig.server.answer { _ in .text("", status: 401, headers: ["Retry-After": "3600"]) }
        var checker = rig.engine.checker
        checker.signIn = (rig.engine.github, rig.store.watches[0], false)
        #expect(await checker.check(.github(server: server), headers: GitHub.headers(token)) == .down("GitHub didn’t answer", retryAfter: 3600))
        #expect(rig.server.requests.count == 1)
    }

    @Test func refusingTheReplacementEndsThatCheck() async throws {
        let rig = try rig(), calls = Collector<String>()
        defer { rig.engine.stop() }
        let server = rig.server.url("")
        var state = WatchState()
        state.github = GitHubMemory(account: "sam")
        let id = try #require(rig.store.addWatch(name: "Code", source: .github(server: server), rule: .everything, headerVersion: 1, state: state))
        rig.secrets.set(GitHub.headers("ghu_old"), for: id, at: server)
        rig.engine.github.ask = { host, _ in calls.add(host); return "gho_new" }
        rig.server.answer { _ in .text("", status: 401) }
        rig.engine.start()
        await eventually("the refusal: \(rig.sofar)") { rig.store.watches[0].state.problem != nil }
        #expect(rig.store.watches[0].state.problem?.contains("gh auth login") == true)
        #expect(rig.server.requests.count == 2 && calls.count == 1)
        rig.engine.checkAfterSave(id)
        await eventually("automatic check") { !rig.engine.isChecking(id) }
        #expect(calls.count == 1)
        await check(rig, id)
        #expect(calls.count == 2)
    }

    // MARK: Changes

    @Test func theFirstCheckIsSilentAndEveryChangeRingsOnce() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"))
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { value(rig, id) == "1" }
        await check(rig, id)
        #expect(rig.said.all == [])
        pages["/v"] = .text(#"{"v": 2}"#)
        for _ in 0..<3 { await check(rig, id) }
        #expect(rig.said.all == [["Value changed"]])
        #expect(rig.store.alerts.map(\.body) == ["2, was 1 (+100%)"])
        #expect(rig.store.samples(of: id) == [1, 1, 2, 2, 2])

        // A restart in between must neither repeat it nor miss the next one.
        rig.engine.stop()
        let again = try self.rig(on: openStore())
        defer { again.engine.stop() }
        again.server.answer { [pages] in pages[$0.path] }
        var moved = again.store.watches[0]
        #expect(moved.state.value == "2")
        moved.name = "Moved"
        again.store.updateWatch(moved)
        again.engine.start()
        await check(again, id)
        #expect(again.said.all == [])
        pages["/v"] = .text(#"{"v": 3}"#)
        await check(again, id)
        #expect(again.said.all == [["Moved changed"]])
    }

    @Test func anOlderPageFingerprintLearnsTheRestQuietly() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        let first = String(repeating: "word ", count: 40_000)
        pages["/p"] = .text(first + "blue")
        let id = try watch(rig, "Page", .page(url: rig.server.url("/p")))
        var state = WatchState()
        state.digest = WatchJudge.fingerprint(first)
        rig.store.record(id, state: state, draft: nil, text: first)
        rig.engine.start()
        await eventually("the first full comparison") { !rig.engine.isChecking(id) }
        #expect(rig.said.all.isEmpty)
        pages["/p"] = .text(first + "red")
        await check(rig, id)
        await check(rig, id)
        #expect(rig.said.all == [["Page changed"]])
        #expect(rig.store.fullText(of: id)?.count == first.count)
    }

    @Test func bookedWithAWrongClock() async throws {
        let store = try openStore(), server = try TestServer { _ in .text(#"{"v":1}"#) }
        let engine = WatchEngine(store: store, checker: Checker(onlineProbe: server.url("/probe")), secrets: MemorySecrets())
        defer { engine.stop() }
        let id = try #require(store.addWatch(name: "Value", source: .json(url: server.url("/v"), path: "v"), rule: .changes, every: 60))
        store.record(id, state: WatchState(), draft: nil, next: .now + 2 * 86400 + 60, now: .now + 2 * 86400)
        engine.start()
        await eventually("it checks after the clock is put right") { !server.requests.isEmpty }
    }

    @Test func theTimerChecksOnItsOwn() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"), every: 1)
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { value(rig, id) == "1" }
        pages["/v"] = .text(#"{"v": 2}"#)
        await eventually("it notices by itself: \(rig.sofar)") { rig.said.count == 1 }
        #expect(!rig.engine.isIdle)
    }

    @Test func tagsAndTokensAreSent() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/p"] = .text("<p>one</p>", headers: ["ETag": "\"v1\""]); pages["/q"] = .text("<p>q</p>")
        let id = try watch(rig, "Page", .page(url: rig.server.url("/p")), headerVersion: 1)
        rig.secrets.set(["X-Token": "hush"], for: id, at: rig.server.url("/p"))
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { value(rig, id) == "one" }
        #expect(rig.server.requests[0].headers["x-token"] == "hush" && rig.server.requests[0].headers["if-none-match"] == nil)
        pages["/p"] = Reply(status: 304)
        await check(rig, id)
        #expect(rig.server.requests[1].headers["if-none-match"] == "\"v1\"")
        #expect(value(rig, id) == "one" && rig.said.all == [])
        var edited = rig.store.watches[0]
        edited.source = .page(url: rig.server.url("/q"))
        rig.store.updateWatch(edited)
        await eventually("the new page is read: \(rig.sofar)") { value(rig, id) == "q" }
        #expect(rig.server.requests.last?.headers["if-none-match"] == nil, "a tag belongs to one page only")
    }

    /// One bad load must not cost the memory of what the page said, or the next alert compares with nothing.
    @Test func anEmptyLoadInBetweenDoesNotSpoilTheComparison() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        let words = (0..<60).map { "word\($0)" }.joined(separator: " ")
        pages["/p"] = .text("<p>\(words) price 100 end</p>")
        let id = try watch(rig, "Page", .page(url: rig.server.url("/p")))
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { value(rig, id) != nil }
        pages["/p"] = .text("")
        await check(rig, id)
        #expect(rig.store.watches[0].state.failures == 1 && rig.said.all == [])
        pages["/p"] = .text("<p>\(words) price 200 end</p>")
        await check(rig, id)
        #expect(rig.said.count == 1)
        let details = try #require(rig.store.alerts.first).details
        #expect(details.first { $0.label == "Was" }?.value.contains("100") == true && details.first { $0.label == "Now" }?.value.contains("200") == true, "\(details)")
    }

    @Test func aCheckBookedWhileTheClockWasWrongIsNotWaitedFor() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#); pages["/w"] = .text(#"{"v": 1}"#)
        let wrong = try watch(rig, "Wrong", .json(url: rig.server.url("/v"), path: "v")), fine = try watch(rig, "Fine", .json(url: rig.server.url("/w"), path: "v"))
        rig.store.record(wrong, state: WatchState(), draft: nil, next: .now + days(365))
        rig.store.record(fine, state: WatchState(), draft: nil, next: .now + days(1))    // as asked for by a server
        rig.engine.start()
        await eventually("it is checked now: \(rig.sofar)") { value(rig, wrong) == "1" }
        #expect(value(rig, fine) == nil)
    }

    // MARK: Edited, paused or deleted in the middle of a check

    @Test func anEditInTheMiddleOfACheck() async throws {
        let rig = try rig(), gate = Gate()
        defer { rig.engine.stop() }
        var slow = Reply.text(#"{"a": 1, "b": 2}"#)
        slow.gate = gate
        pages["/v"] = slow
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "a"))
        rig.engine.start()
        await eventually("the request is under way: \(rig.sofar)") { rig.server.count("/v") == 1 }
        var edited = rig.store.watches[0]
        edited.source = .json(url: rig.server.url("/v"), path: "b")
        rig.store.updateWatch(edited)
        gate.open()
        // The only watch there is, so nothing else will wake the engine up for it.
        await eventually("the edited watch gets its own check: \(rig.sofar)") { value(rig, id) == "2" }
        #expect(rig.server.count("/v") == 2)
        #expect(rig.said.all == [] && rig.store.alerts == [], "the old answer is to a question nobody asks any more")
    }

    @Test func aPauseOrDeletionInTheMiddleOfACheck() async throws {
        let rig = try rig(), gate = Gate()
        defer { rig.engine.stop() }
        var slow = Reply.text(#"{"v": 1}"#)
        slow.gate = gate
        pages["/v"] = slow
        let paused = try watch(rig, "Paused", .json(url: rig.server.url("/v"), path: "v")), deleted = try watch(rig, "Deleted", .json(url: rig.server.url("/v"), path: "v"))
        rig.engine.start()
        await eventually("both requests are under way: \(rig.sofar)") { rig.server.count("/v") == 2 }
        var edited = rig.store.watches[0]
        edited.paused = true
        rig.store.updateWatch(edited)
        rig.store.deleteWatch(deleted)
        gate.open()
        await eventually("the answers are in: \(rig.sofar)") { rig.engine.isIdle }
        #expect(rig.store.watches.map(\.id) == [paused] && rig.store.watches[0].state == WatchState())
        #expect(rig.store.problem == nil && rig.said.all == [])
        edited = rig.store.watches[0]
        edited.paused = false
        rig.store.updateWatch(edited)
        await eventually("it is checked once it goes on: \(rig.sofar)") { value(rig, paused) == "1" }
    }

    @Test func pausedAndMuted() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#); pages["/paused"] = .text(#"{"v": 1}"#)
        let muted = try watch(rig, "Muted", .json(url: rig.server.url("/v"), path: "v")), paused = try watch(rig, "Paused", .json(url: rig.server.url("/paused"), path: "v"))
        var edited = try #require(rig.store.watches.first { $0.id == paused })
        edited.paused = true
        rig.store.updateWatch(edited)
        edited = try #require(rig.store.watches.first { $0.id == muted })
        edited.mutedUntil = .now + 3600
        rig.store.updateWatch(edited)
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { value(rig, muted) == "1" }
        pages["/v"] = .text(#"{"v": 2}"#)
        await check(rig, muted)
        await check(rig, paused)
        #expect(rig.store.alerts.map(\.title) == ["Muted changed"], "muted means listed")
        #expect(rig.said.all == [], "but not announced")
        #expect(rig.server.count("/paused") == 0)
    }

    // MARK: Many at once

    @Test func neverMoreThanFourAtOnce() async throws {
        let rig = try rig(), room = Room()
        defer { rig.engine.stop() }
        rig.server.answer { _ in room.visit(); return .text(#"{"v": 1}"#) }
        for i in 0..<16 {
            // Several names for one server, because connections per name are limited as well.
            _ = try watch(rig, "\(i)", .json(url: rig.server.url("/\(i)", host: ["127.0.0.1", "localhost", "localhost.", "127.1"][i % 4]), path: "v"))
        }
        rig.engine.start()
        await eventually("all have been checked: \(rig.sofar)") { rig.store.watches.allSatisfy { $0.state.value == "1" } }
        #expect(room.most == 4)
        #expect(rig.server.requests.count == 16)
    }

    @Test func alertsOfOnePassArriveTogether() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        for i in 0..<6 { pages["/\(i)"] = .text(#"{"v": 1}"#); _ = try watch(rig, "\(i)", .json(url: rig.server.url("/\(i)"), path: "v")) }
        rig.engine.start()
        await eventually("all have been checked: \(rig.sofar)") { rig.store.watches.allSatisfy { $0.state.value == "1" } }
        for i in 0..<6 { var changed = Reply.text(#"{"v": 2}"#); changed.pause = Double(i) * 0.03; pages["/\(i)"] = changed }
        // An hour later, so to speak: all of them are due.
        for watch in rig.store.watches { rig.store.record(watch.id, state: watch.state, draft: nil, next: .now - 1) }
        rig.store.watchesChanged()
        await eventually("all six are announced: \(rig.sofar)") { rig.said.all.joined().count == 6 }
        #expect(rig.said.count == 1, "as one: \(rig.said.all)")
    }

    /// With enough slow servers there is always something being checked. An alert must not wait for a quiet moment that never comes.
    @Test func aSlowNeighbourDoesNotHoldAnAlertBackForever() async throws {
        let rig = try rig(), gate = Gate()
        defer { gate.open(); rig.engine.stop() }
        rig.engine.longestWait = 0.5
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"))
        rig.engine.start()
        await eventually("the first check: \(rig.sofar)") { value(rig, id) == "1" }
        var stuck = Reply.text("x")
        stuck.gate = gate
        pages["/stuck"] = stuck; pages["/v"] = .text(#"{"v": 2}"#)
        _ = try watch(rig, "Stuck", .site(url: rig.server.url("/stuck")), .outage)
        await eventually("the slow one is under way: \(rig.sofar)") { rig.server.count("/stuck") > 0 }
        await check(rig, id)
        await eventually("the alert comes through: \(rig.sofar)") { rig.said.all == [["Value changed"]] }
    }

    @Test func onlyAlertsStillInTheStoreAreAnnounced() throws {
        let rig = try rig()
        let source = WatchSource.json(url: rig.server.url("/v"), path: "v")
        let gone = try watch(rig, "Gone", source), kept = try watch(rig, "Kept", source)
        // Deliver one pass without yielding. Neither a server timeout nor the wait for another check can end it early.
        for value in ["1", "2"] {
            for id in [gone, kept] {
                let watch = try #require(rig.store.watches.first { $0.id == id })
                let snapshot = WatchEngine.Snapshot(watch: watch, previous: nil, opened: [:], calendar: rig.store.calendar, isBack: false)
                rig.engine.apply(WatchEngine.compare(.found(Finding(value: value)), snapshot), to: watch)
            }
        }
        #expect(rig.store.alerts.count == 2 && rig.said.all.isEmpty)
        rig.store.deleteWatch(gone)
        rig.engine.stop()
        #expect(rig.said.all == [["Kept changed"]])
    }

    // MARK: Doing nothing

    @Test func nothingIsScheduledWhenThereIsNothingToDo() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        rig.engine.start()
        #expect(rig.engine.isIdle)
        _ = try watch(rig, "File", .file(path: file("x").path, matching: ""), .everything); _ = try watch(rig, "Hook", .hook(key: "h"), .everything)
        await eventually("files and scripts report by themselves") { rig.engine.isIdle }
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"))
        await eventually("the first check: \(rig.sofar)") { value(rig, id) == "1" }
        #expect(!rig.engine.isIdle, "the next check is booked")
        var edited = try #require(rig.store.watches.first { $0.id == id })
        edited.paused = true
        rig.store.updateWatch(edited)
        #expect(rig.engine.isIdle)
        edited = try #require(rig.store.watches.first { $0.id == id })
        edited.paused = false
        rig.store.updateWatch(edited)
        await eventually("checked again: \(rig.sofar)") { rig.server.count("/v") == 2 && !rig.engine.isChecking(id) }
        rig.store.deleteWatch(id)
        #expect(rig.engine.isIdle)
    }

    @Test func stopReallyStops() async throws {
        let rig = try rig(), gate = Gate()
        try Data("x".utf8).write(to: file("watched.txt"))
        _ = try watch(rig, "File", .file(path: file("watched.txt").path, matching: ""), .everything)
        for i in 0..<10 {
            var slow = Reply.text("down", status: 500)
            slow.gate = gate
            pages["/\(i)"] = slow
            let id = try watch(rig, "\(i)", .site(url: rig.server.url("/\(i)", host: ["127.0.0.1", "localhost"][i % 2])), .outage)
            var state = WatchState()
            state.failures = 1    // one more failure and it rings
            rig.store.record(id, state: state, draft: nil)
        }
        rig.engine.start()
        await eventually("the first file position is saved and four requests are under way: \(rig.sofar)") {
            rig.store.watches[0].state.fileOffset == 1 && rig.server.requests.count == 4
        }
        rig.engine.stop()
        let before = rig.store.watches
        gate.open()
        try Data("changed".utf8).write(to: file("watched.txt"))
        try Inbox.drop(InboxEvent(type: .notify, title: "too late"), into: home.inbox)
        rig.engine.checkNow(before[1].id)
        rig.engine.wake()
        // Long enough for a file event (1.5 s) and for the answers to arrive.
        try await Task.sleep(for: .seconds(2.5))
        #expect(rig.server.requests.count == 4, "the ones still waiting their turn never start")
        #expect(rig.store.watches == before && rig.store.alerts == [] && rig.said.all == [])
        #expect(rig.engine.isIdle)

        // Starting again picks up everything that was left.
        rig.engine.start()
        await eventually("every site rings, and the file and the script are caught up on: \(rig.sofar)") { Set(rig.said.all.joined()).count == 12 }
        #expect(rig.said.all.joined().count == 12, "\(rig.said.all)")
        rig.engine.stop()
    }

    /// The Mac goes to sleep in the middle of everything, and macOS wakes up by itself now and then with the lid closed.
    @Test func nothingRunsWhileTheMacIsAsleep() async throws {
        let rig = try rig(), gate = Gate()
        defer { gate.open(); rig.engine.stop() }
        rig.engine.wakePause = 0.3
        try Data("x".utf8).write(to: file("watched.txt")); try FileManager.default.createDirectory(at: file("folder"), withIntermediateDirectories: true)
        for (name, path) in [("File", "watched.txt"), ("Folder", "folder")] { _ = try watch(rig, name, .file(path: file(path).path, matching: ""), .everything) }
        var ids: [Int] = []
        for i in 0..<8 {
            var stuck = Reply.hangUp
            stuck.gate = gate
            pages["/\(i)"] = stuck
            ids.append(try watch(rig, "\(i)", .site(url: rig.server.url("/\(i)", host: ["127.0.0.1", "localhost"][i % 2])), .outage))
            var state = WatchState()
            state.failures = 1    // one more failure and it would be called an outage
            rig.store.record(ids[i], state: state, draft: nil)
        }
        pages["/soon"] = .text("up")
        let soon = try watch(rig, "Soon", .site(url: rig.server.url("/soon", host: "localhost.")), .outage, every: 1)
        rig.store.record(soon, state: WatchState(), draft: nil, next: .now + 1.5)    // its timer goes off in the middle of the night
        rig.engine.start()
        await eventually("four are under way: \(rig.sofar)") { rig.server.requests.count == 4 }

        rig.engine.sleep()
        #expect(ids.allSatisfy { !rig.engine.isChecking($0) })
        await eventually("nothing is left to do: \(rig.sofar)") { rig.engine.isIdle }
        // macOS asks again by itself when a connection breaks before the request has been given up.
        await eventually("all four have hung up") { rig.server.abandoned == 4 }
        let before = rig.store.watches
        gate.open()    // every connection breaks
        rig.engine.checkNow(ids[7])
        rig.store.watchesChanged()
        try Data("changed".utf8).write(to: file("watched.txt"))
        try Data("x".utf8).write(to: file("folder/new.txt"))
        try Inbox.drop(InboxEvent(type: .notify, title: "from a script"), into: home.inbox)
        try await Task.sleep(for: .seconds(2.6))
        #expect(rig.server.requests.count == 4, "nothing was asked")
        #expect(rig.store.watches == before && rig.store.alerts == [] && rig.said.all == [], "nothing was concluded")
        #expect(rig.engine.isIdle)

        for i in 0..<8 { pages["/\(i)"] = .text("up") }
        rig.engine.wake()
        #expect(rig.server.requests.count == 4, "first a moment for the Wi-Fi")
        await eventually("everything overdue is checked: \(rig.sofar)") { ids.allSatisfy { value(rig, $0)?.hasPrefix("Up") == true } && value(rig, soon) != nil }
        #expect(ids.indices.allSatisfy { rig.server.count("/\($0)") == ($0 < 4 ? 2 : 1) }, "once each")
        #expect(rig.store.watches.allSatisfy { $0.state.failures == 0 && $0.state.holds != true })
        await eventually("nothing that happened meanwhile is lost: \(rig.sofar)") { Set(rig.said.all.joined()) == ["File changed", "new.txt changed", "from a script"] }
    }

    @Test func closingTheLidAgainRightAfterOpeningIt() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        rig.engine.wakePause = 0.2
        pages["/v"] = .text(#"{"v": 1}"#)
        rig.engine.wake()    // not started yet
        rig.engine.sleep()
        rig.engine.start()
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"))
        await eventually("sleeping before the start does not count: \(rig.sofar)") { value(rig, id) == "1" }
        rig.store.record(id, state: rig.store.watches[0].state, draft: nil, next: .now - 10)
        rig.engine.sleep(); rig.engine.wake(); rig.engine.sleep()
        try await Task.sleep(for: .seconds(0.6))
        #expect(rig.server.count("/v") == 1, "the pause from the first wake must not run out into the second sleep")
        rig.engine.wake(); rig.engine.wake()
        await eventually("checked after waking for good: \(rig.sofar)") { rig.server.count("/v") == 2 && !rig.engine.isChecking(id) }
        try await Task.sleep(for: .seconds(0.4))
        #expect(rig.server.count("/v") == 2, "once, however often it was told")
        rig.engine.checkNow(id)
        await eventually("and the button works again: \(rig.sofar)") { rig.server.count("/v") == 3 }
    }

    @Test func checkingByHandRightAfterWakingDoesNotHurryTheRest() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#); pages["/w"] = .text(#"{"v": 1}"#)
        rig.engine.start()
        rig.engine.sleep()
        let one = try watch(rig, "One", .json(url: rig.server.url("/v"), path: "v")), other = try watch(rig, "Other", .json(url: rig.server.url("/w"), path: "v"))
        rig.engine.wakePause = 600
        rig.engine.wake()
        await check(rig, one)
        #expect(value(rig, one) == "1", "by hand is right away")
        rig.store.watchesChanged()
        #expect(!rig.engine.isChecking(other) && rig.server.requests.map(\.path) == ["/v"], "the rest still waits")
        rig.engine.wakePause = 0
        rig.engine.wake()
        await eventually("until the pause is over: \(rig.sofar)") { value(rig, other) == "1" }
        #expect(rig.server.requests.map(\.path) == ["/v", "/w"], "and what was just checked is not checked again")
    }

    @Test func aRunningCommandEndsWhenTheMacGoesToSleep() async throws {
        let rig = try rig(), note = file("pid").path
        defer { rig.engine.stop() }
        _ = try watch(rig, "Slow", .command(line: "echo $$ > '\(note)'; sleep 50", pick: ""))
        rig.engine.start()
        var pid: pid_t = 0
        await eventually("it runs: \(rig.sofar)") {
            pid = (try? String(contentsOfFile: note, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            return pid > 0
        }
        rig.engine.sleep()
        await eventually("it is gone: \(rig.sofar)") { kill(pid, 0) != 0 }
        #expect(rig.store.watches[0].state == WatchState())
    }

    @Test func stoppingAndStartingAgain() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"))
        for round in 1...3 {
            rig.engine.start()
            rig.engine.start()    // twice is the same as once
            await eventually("round \(round): the network reports in: \(rig.sofar)") { rig.engine.hasHeardFromNetwork }
            await check(rig, id)
            #expect(value(rig, id) == "1")
            try Inbox.drop(InboxEvent(type: .notify, title: "round \(round)"), into: home.inbox)
            await eventually("round \(round): scripts are heard: \(rig.sofar)") { rig.said.all.last == ["round \(round)"] }
            round == 2 ? rig.engine.sleep() : ()
            rig.engine.stop()
            rig.engine.stop()
            #expect(rig.engine.isIdle)
        }
        #expect(rig.said.count == 3)
    }

    @Test func headersCanBeStoredBeforeTheFirstCheck() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        rig.engine.start()
        let id = try #require(rig.store.addWatch(name: "Private", source: .json(url: rig.server.url("/v"), path: "v"), rule: .changes, paused: true, headerVersion: 1))
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.server.requests.isEmpty)
        rig.secrets.set(["Authorization": "Bearer hush"], for: id, at: rig.server.url("/v"))
        var watch = rig.store.watches[0]
        watch.paused = false
        rig.store.updateWatch(watch)
        await eventually("the first check: \(rig.sofar)") { value(rig, id) == "1" }
        #expect(rig.server.requests.map { $0.headers["authorization"] } == ["Bearer hush"])
    }

    /// Without its token a check would only see what strangers see, such as a sign-in page, and call that a change.
    @Test func withoutItsTokenNothingGoesOut() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        let source = WatchSource.json(url: rig.server.url("/v"), path: "v")
        let id = try #require(rig.store.addWatch(name: "Private", source: source, rule: .changes, headerVersion: 1))
        rig.engine.start()
        await eventually("it notices: \(rig.sofar)") { rig.store.watches[0].state.problem?.contains("missing from the Keychain") == true }
        for _ in 0..<3 { await check(rig, id) }
        #expect(rig.server.requests.isEmpty && rig.said.all == [["Can’t check Private"]], "it says so, once")
        rig.secrets.set(["Authorization": "Bearer hush"], for: id, at: rig.server.url("/v"))
        var watch = rig.store.watches[0]
        watch.headerVersion += 1
        rig.store.updateWatch(watch)
        await eventually("with a new token it goes on at once: \(rig.sofar)") { value(rig, id) == "1" }
        #expect(rig.store.watches[0].state.problem == nil)
    }

    /// The old token is turned down while the new one is being entered. That must not count against the new one, which would
    /// otherwise have to wait for hours.
    @Test func aNewTokenIsTriedAtOnce() async throws {
        let rig = try rig(), gate = Gate()
        defer { rig.engine.stop(); gate.open() }
        var refusal = TestServer.Reply.text("no", status: 401)
        refusal.gate = gate
        pages["/v"] = refusal
        let address = rig.server.url("/v")
        let id = try #require(rig.store.addWatch(name: "Private", source: .json(url: address, path: "v"), rule: .changes, every: 3600, paused: true, headerVersion: 1))
        rig.secrets.set(["Authorization": "old"], for: id, at: address)
        var watch = rig.store.watches[0]
        watch.paused = false
        rig.store.updateWatch(watch)
        rig.engine.start()
        await eventually("the old one is on its way: \(rig.sofar)") { rig.server.requests.count == 1 }
        pages["/v"] = .text(#"{"v": 1}"#)
        rig.secrets.set(["Authorization": "new"], for: id, at: address)
        watch = rig.store.watches[0]
        watch.headerVersion += 1
        rig.store.updateWatch(watch)
        rig.engine.checkNow(id)
        gate.open()
        await eventually("the new one has been tried: \(rig.sofar)") { value(rig, id) == "1" }
        #expect(rig.server.requests.map { $0.headers["authorization"] } == ["old", "new"])
        #expect(rig.store.watches[0].state.failures == 0 && rig.store.watches[0].state.problem == nil)
    }

    @Test func aFullDiskDoesNotTurnIntoAStormOfRequests() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"), every: 60)
        rig.store.record(id, state: WatchState(), draft: nil, next: .now - 100)
        try rig.store.db.execute("PRAGMA query_only = ON")
        rig.engine.start()
        await eventually("a check that cannot be saved: \(rig.sofar)") { rig.store.problem != nil }
        try await Task.sleep(for: .seconds(2.5))
        #expect(rig.server.requests.count == 1, "asking again every second helps nobody")
        try rig.store.db.execute("PRAGMA query_only = OFF")
        await check(rig, id)
        #expect(value(rig, id) == "1")
    }

    @Test func aFullDiskWithSeveralWatches() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        var ids: [Int] = []
        for name in ["a", "b", "c"] {
            pages["/\(name)"] = .text(#"{"v": 1}"#)
            ids.append(try watch(rig, name, .json(url: rig.server.url("/\(name)"), path: "v"), every: 60))
            rig.store.record(ids.last!, state: WatchState(), draft: nil, next: .now - 100)
        }
        try rig.store.db.execute("PRAGMA query_only = ON")
        rig.engine.start()
        await eventually("each has been checked once: \(rig.sofar)") { rig.server.requests.count >= 3 }
        try await Task.sleep(for: .seconds(2.5))
        #expect(rig.server.requests.map(\.path).sorted() == ["/a", "/b", "/c"], "one failed write must not make the others due again")
        try rig.store.db.execute("PRAGMA query_only = OFF")
        for id in ids { await check(rig, id) }
        #expect(ids.allSatisfy { value(rig, $0) == "1" })
        #expect(rig.store.postponed.isEmpty && rig.store.watches.allSatisfy { ($0.nextCheckAt ?? .distantPast).timeIntervalSinceNow > 20 })
        let saved = try Store(home: home).watches
        #expect(zip(saved, rig.store.watches).allSatisfy { abs(($0.nextCheckAt ?? .distantPast).timeIntervalSince($1.nextCheckAt ?? .distantFuture)) < 0.01 }, "what is on screen is what was saved")
    }

    @Test func aFirstFailureIsConfirmedLaterNotRightAway() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        pages["/up"] = .text("no", status: 503); pages["/probe"] = .text("Success")
        let id = try watch(rig, "Site", .site(url: rig.server.url("/up")), .outage, every: 300)
        let start = ContinuousClock.now
        var wait: TimeInterval?
        rig.engine.start()
        await eventually("the first failure: \(rig.sofar)") {
            let watch = rig.store.watches[0]
            if watch.state.failures == 1, let next = watch.nextCheckAt, let last = watch.checkedAt { wait = next.timeIntervalSince(last) }
            return watch.state.failures > 0
        }
        try await Task.sleep(for: .seconds(1.5))
        // On a Mac too busy to look for that long, the second check has been made as well, and rightly so.
        let isEarly = ContinuousClock.now - start < .seconds(15)
        if isEarly { #expect(rig.server.requests.count { $0.path == "/up" } == 1 && rig.said.all == [], "a hiccup gets time to pass: \(rig.sofar)") }
        if isEarly || wait != nil { #expect((19...41).contains(wait ?? 0), "\(wait ?? 0) s, twice as long in Low Power Mode. \(rig.sofar)") }
        if rig.store.watches[0].state.failures == 1 { await check(rig, id) }
        #expect(rig.said.count == 1, "the second failure in a row counts: \(rig.sofar)")
    }

    @Test func aTokenOnlyGoesToItsOwnServer() async throws {
        let rig = try rig(), other = try TestServer { _ in .text(#"{"v": 1}"#) }
        defer { rig.engine.stop() }
        pages["/v"] = .text(#"{"v": 1}"#)
        let id = try watch(rig, "Value", .json(url: rig.server.url("/v"), path: "v"), headerVersion: 1), plain = try watch(rig, "Plain", .json(url: rig.server.url("/v"), path: "v"))
        // As it is when the new address could not be saved but its token was, or when an old backup came back.
        for watch in [id, plain] { rig.secrets.set(["Authorization": "Bearer other"], for: watch, at: other.url("/v")) }
        rig.engine.start()
        await eventually("the check without one: \(rig.sofar)") { value(rig, plain) == "1" }
        await eventually("the other one says what is missing: \(rig.sofar)") { rig.store.watches[0].state.problem?.contains("missing") == true }
        #expect(rig.server.requests.map { $0.headers["authorization"] } == [nil] && other.requests.isEmpty)
    }

    @Test func aLockedKeychainIsNotAnOutage() async throws {
        final class Locked: Secrets, @unchecked Sendable {
            func entry(for watch: Int) -> SecretEntry?? { nil }
            func headers(for watch: Int, at address: String) -> [String: String]? { nil }
            func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
            func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { false }
        }
        let rig = try rig(), engine = WatchEngine(store: rig.store, secrets: Locked())
        defer { engine.stop() }
        _ = try watch(rig, "Site", .site(url: rig.server.url("/up")), .outage, headerVersion: 1)
        engine.start()
        await eventually("it says why: \(rig.sofar)") { rig.store.watches[0].state.problem?.contains("Keychain") == true }
        #expect(rig.server.requests.isEmpty, "nothing is sent without the token")
    }

    // MARK: Files

    @Test func itsOwnFilesAreNotNews() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        // One level up, the way somebody would watch their whole Library.
        let above = home.root.deletingLastPathComponent().path
        _ = try watch(rig, "Everything", .file(path: home.root.path, matching: ""), .everything)
        _ = try watch(rig, "Mine", .file(path: file("mine.txt").path, matching: ""), .everything)
        #expect(home.root.path.hasPrefix(above))
        rig.engine.start()
        await eventually("the first look is over") { rig.engine.isIdle }
        for i in 0..<5 { rig.store.addIdea("note \(i)") }
        try Data("x".utf8).write(to: home.root.appending(path: "stray.txt"))
        try Data("x".utf8).write(to: file("mine.txt"))
        await eventually("other files still count: \(rig.sofar)") { rig.said.all.joined().contains("Mine changed") }
        try await Task.sleep(for: .seconds(2))
        #expect(rig.said.all.joined().allSatisfy { $0 == "Mine changed" } && rig.store.alerts.count == rig.said.all.joined().count, "\(rig.said.all)")
    }

    @Test func aLogThatCannotBeReadForAMoment() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        // Ten tries, so there is time even when the Mac is busy.
        rig.engine.retryDelay = 1
        try Data("start\n".utf8).write(to: file("app.log"))
        _ = try watch(rig, "Log", .file(path: file("app.log").path, matching: "error"), .everything)
        rig.engine.start()
        await eventually("it knows the file: \(rig.sofar)") { rig.store.watches[0].state.fileOffset == 6 }
        let handle = try FileHandle(forWritingTo: file("app.log"))
        chmod(file("app.log").path, 0o000)
        try handle.seekToEnd(); try handle.write(contentsOf: Data("ERROR while locked\n".utf8)); try handle.close()
        try await Task.sleep(for: .seconds(2.2))
        #expect(rig.said.all == [] && rig.store.watches[0].state.fileOffset == 6, "what could not be read does not count as read")
        chmod(file("app.log").path, 0o644)
        await eventually("it tries again by itself: \(rig.sofar)") { rig.said.count == 1 }
        #expect(rig.store.alerts.first?.body == "ERROR while locked")
    }

    @Test func files() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        try Data("start\n".utf8).write(to: file("app.log"))
        try FileManager.default.createDirectory(at: file("folder"), withIntermediateDirectories: true)
        let log = try watch(rig, "Log", .file(path: file("app.log").path, matching: "error"), .everything)
        _ = try watch(rig, "Plain", .file(path: file("app.log").path, matching: ""), .everything); _ = try watch(rig, "Folder", .file(path: file("folder").path, matching: ""), .everything)
        rig.engine.start()
        #expect(rig.store.watches[0].state.fileOffset == nil, "starting doesn’t wait on the disk")
        await eventually("a new watch starts from how the file looks now") { rig.engine.isIdle && rig.store.watches[0].state.fileOffset != nil }
        func write(_ text: String) throws { let f = try FileHandle(forWritingTo: file("app.log")); try f.seekToEnd(); try f.write(contentsOf: Data(text.utf8)); try f.close() }

        try write("all fine\n")
        await eventually("the plain watch rings: \(rig.sofar)") { rig.said.all.joined().contains("Plain changed") }
        #expect(!rig.said.all.joined().contains { $0.contains("Log") }, "no line matched")
        rig.said.removeAll()
        try write("ERROR disk\n")
        await eventually("the match rings: \(rig.sofar)") { rig.said.all.joined().contains("“error” in Log") }
        try Data("x".utf8).write(to: file("folder/new.txt"))
        await eventually("the folder rings: \(rig.sofar)") { rig.said.all.joined().contains("new.txt changed") }
        #expect(rig.said.all.joined().count { $0 == "“error” in Log" } == 1)
        #expect(rig.store.watches.first { $0.id == log }?.state.value == "ERROR disk")
        #expect(rig.store.problem == nil)
    }

    @Test func aLogThatIsDeletedAndStartsOver() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        try Data("ERROR old\n".utf8).write(to: file("app.log"))
        _ = try watch(rig, "Log", .file(path: file("app.log").path, matching: "error"), .everything); _ = try watch(rig, "Later", .file(path: file("later.log").path, matching: "error"), .everything)
        rig.engine.start()
        await eventually("the first look is over") { rig.engine.isIdle }
        try FileManager.default.removeItem(at: file("app.log"))
        await eventually("it is gone: \(rig.sofar)") { rig.said.all.joined().contains("Log is gone") }
        #expect(rig.said.count == 1, "a file that never existed is not gone")
        try Data("fine\nERROR in the new file\n".utf8).write(to: file("app.log")); try Data("ERROR right at the start\n".utf8).write(to: file("later.log"))
        // Something else that makes the engine look over its watches must not swallow what just arrived.
        _ = try watch(rig, "Unrelated", .hook(key: "x"), .everything)
        await eventually("everything in a new file is new: \(rig.sofar)") { Set(rig.said.all.joined()).isSuperset(of: ["“error” in Log", "“error” in Later"]) }
        #expect(rig.store.alerts.contains { $0.body == "ERROR in the new file" })
    }

    @Test func aRewrittenLogIsReadFromTheStartEvenWhenItIsLonger() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        try Data("build 1 started\nbuild 1 fine\n".utf8).write(to: file("build.log"))
        _ = try watch(rig, "Build", .file(path: file("build.log").path, matching: "error"), .everything)
        rig.engine.start()
        await eventually("the first look is over") { rig.engine.isIdle }
        try Data(("error in build 2\n" + String(repeating: "more output\n", count: 50)).utf8).write(to: file("build.log"))
        await eventually("the error at the top is seen: \(rig.sofar)") { rig.said.all.joined().contains("“error” in Build") }
        #expect(rig.said.count == 1)
    }

    @Test func filesThatChangedWhileTheAppWasClosed() async throws {
        for name in ["changed.txt", "same.txt", "gone.txt", "app.log"] { try Data("start\n".utf8).write(to: file(name)) }
        do {
            let rig = try rig()
            for name in ["changed.txt", "same.txt", "gone.txt", "missing.txt"] { _ = try watch(rig, name, .file(path: file(name).path, matching: ""), .everything) }
            _ = try watch(rig, "Log", .file(path: file("app.log").path, matching: "error"), .everything)
            rig.engine.start()
            await eventually("the file positions are saved") { rig.engine.isIdle }
            rig.engine.stop()
        }
        try Data("start\nmore\n".utf8).write(to: file("changed.txt"))
        try Data("start\nerror overnight\n".utf8).write(to: file("app.log"))
        try FileManager.default.removeItem(at: file("gone.txt"))
        let rig = try rig()
        defer { rig.engine.stop() }
        rig.engine.start()
        await eventually("all three are noticed: \(rig.sofar)") { rig.said.all.joined().count >= 3 }
        #expect(Set(rig.said.all.joined()) == ["changed.txt changed", "gone.txt is gone", "“error” in Log"])
    }

    @Test func whatHappensDuringAPauseIsNotHeldAgainstTheFile() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        func write(_ text: String) throws { let f = try FileHandle(forWritingTo: file("app.log")); try f.seekToEnd(); try f.write(contentsOf: Data(text.utf8)); try f.close() }
        func pause(_ paused: Bool) { var edited = rig.store.watches[0]; edited.paused = paused; rig.store.updateWatch(edited) }
        try Data("start\n".utf8).write(to: file("app.log"))
        _ = try watch(rig, "Log", .file(path: file("app.log").path, matching: "error"), .everything)
        rig.engine.start()
        await eventually("the first look is over: \(rig.sofar)") { rig.engine.isIdle }
        pause(true)
        for i in 0..<5 { try write("error \(i)\n") }
        pause(false)
        await eventually("it knows where to resume") { rig.engine.isIdle }
        try write("error after the pause\n")
        await eventually("the new one rings: \(rig.sofar)") { !rig.said.all.isEmpty }
        #expect(rig.said.all == [["“error” in Log"]])
        #expect(rig.store.alerts.map(\.body) == ["error after the pause"])
    }

    @Test func aFolderThatIsDeleted() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        try FileManager.default.createDirectory(at: file("folder"), withIntermediateDirectories: true)
        _ = try watch(rig, "Folder", .file(path: file("folder").path, matching: ""), .everything)
        rig.engine.start()
        await eventually("the first look is over") { rig.engine.isIdle }
        try FileManager.default.removeItem(at: file("folder"))
        await eventually("it is gone: \(rig.sofar)") { rig.said.all.joined().contains("Folder is gone") }
        try FileManager.default.createDirectory(at: file("folder"), withIntermediateDirectories: true); try Data("x".utf8).write(to: file("folder/new.txt"))
        await eventually("and back: \(rig.sofar)") { rig.said.all.joined().contains("new.txt changed") }
        #expect(rig.said.all.joined().count { $0 == "Folder is gone" } == 1)
    }

    @Test func aTagIsNotAChange() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        for name in ["tagged.txt", "other.txt"] { try Data("x".utf8).write(to: file(name)); _ = try watch(rig, name, .file(path: file(name).path, matching: ""), .everything) }
        rig.engine.start()
        await eventually("the first look is over") { rig.engine.isIdle }
        setxattr(file("tagged.txt").path, "com.apple.metadata:_kMDItemUserTags", "x", 1, 0, 0)
        try Data("y".utf8).write(to: file("other.txt"))
        await eventually("the real change rings: \(rig.sofar)") { rig.said.all.joined().contains("other.txt changed") }
        #expect(!rig.said.all.joined().contains("tagged.txt changed"))
    }

    // MARK: Scripts

    @Test func scripts() async throws {
        let tool = try versoCommand(), rig = try rig()
        defer { rig.engine.stop() }
        func verso(_ arguments: String...) throws { #expect(try launch(tool, arguments, environment: ["VERSO_HOME": home.root.path]).status == 0) }
        try verso("notify", "sent while closed", "--hook", "Deploy"); try verso("idea", "also while closed")
        rig.engine.start()
        await eventually("the first pass finishes") { rig.said.all == [["sent while closed"]] }
        #expect(rig.store.watches.map(\.name) == ["Deploy"] && rig.store.ideas.map(\.body) == ["also while closed"])
        try verso("notify", "sent while open", "--hook", "deploy")
        await eventually("it arrives by itself: \(rig.sofar)") { rig.said.all.last == ["sent while open"] }
        #expect(rig.store.watches.count == 1)
        var edited = rig.store.watches[0]
        edited.mutedUntil = .now + 60
        rig.store.updateWatch(edited)
        try verso("notify", "while muted", "--hook", "deploy"); try verso("notify", "without a hook")
        await eventually("the loud one arrives: \(rig.sofar)") { rig.said.all.last == ["without a hook"] }
        #expect(rig.store.alerts.contains { $0.title == "while muted" })
        #expect(rig.engine.isIdle)
    }

    @Test func theInboxFolderMayComeAndGo() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        rig.engine.start()
        try FileManager.default.removeItem(at: home.inbox)
        try? await Task.sleep(for: .milliseconds(100))
        try Inbox.drop(InboxEvent(type: .notify, title: "into a new folder"), into: home.inbox)
        await eventually("events still arrive: \(rig.sofar)") { rig.said.all == [["into a new folder"]] }
        try Inbox.drop(InboxEvent(type: .notify, title: "and again"), into: home.inbox)
        await eventually("and keep arriving: \(rig.sofar)") { rig.said.count == 2 }
    }

    @Test func anEventThatCannotBeSavedIsTriedAgain() async throws {
        let rig = try rig()
        defer { rig.engine.stop() }
        rig.engine.retryDelay = 0.2
        rig.engine.start()
        try rig.store.db.execute("PRAGMA query_only = ON")
        try Inbox.drop(InboxEvent(type: .notify, title: "patience"), into: home.inbox)
        await eventually("the first try fails: \(rig.sofar)") { rig.store.problem != nil }
        #expect(rig.said.all == [])
        try rig.store.db.execute("PRAGMA query_only = OFF")
        await eventually("nothing else has to happen first: \(rig.sofar)") { rig.said.all == [["patience"]] }
    }
}

private typealias Reply = TestServer.Reply

/// Requests wait in here until there are four, and then a moment longer, so that a fifth would be seen. However busy the Mac is,
/// none of that needs the main thread.
private final class Room: @unchecked Sendable {
    private let door = NSCondition()
    private var inside = 0, peak = 0
    var most: Int { door.withLock { peak } }

    func visit() {
        door.withLock {
            inside += 1
            peak = max(peak, inside)
            door.broadcast()
            let patience = Date.now + 5
            while peak < 4, door.wait(until: patience) {}
            let moment = Date.now + 0.1
            while door.wait(until: moment) {}
            inside -= 1
        }
    }
}
