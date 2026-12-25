import Foundation
import Synchronization
import Testing
@testable import VersoCore

@Suite("Following GitHub activity")
struct GitHubActivityTests {
    private let now = Date(timeIntervalSince1970: 1767603600)
    private final class Asked: Sendable { let paths = Mutex<[String]>([]) }
    /// `answer` gives the body for a path, a status, or nil for nothing in it.
    private func source(_ asked: Asked? = nil, _ answer: @escaping @Sendable (String) -> String?) -> GitHub.Source {
        GitHub.Source(server: "https://github.com", token: "a-secret") { address, _ in
            let path = String(address.dropFirst("https://api.github.com".count))
            asked?.paths.withLock { $0.append(path) }
            let text = answer(path) ?? (path == "/user" ? #"{"login":"sam"}"# : path.hasPrefix("/user/repos") ? "[]" : path.hasPrefix("/search") ? #"{"items":[]}"# : path.contains("/jobs?") ? #"{"jobs":[]}"# : #"{"workflow_runs":[]}"#)
            return FetchReply(status: Int(text) ?? 200, body: Data(text.utf8))
        }
    }
    private func run(_ id: Int, _ status: String, _ conclusion: String?, created: String = "2026-01-05T08:00:00Z", attempt: Int = 1) -> String {
        """
        {"id":\(id),"head_branch":"main","head_sha":"abc","name":"Release","status":"\(status)","conclusion":\(conclusion.map { "\"\($0)\"" } ?? "null"),"event":"push","run_attempt":\(attempt),
        "created_at":"\(created)","run_started_at":"2026-01-05T08:00:00Z","updated_at":"2026-01-05T08:50:00Z","display_title":"Fix"}
        """
    }

    /// Eight others were pushed to since. The workflow somebody waits for is in the ninth.
    @Test func theOwnProjectComesFirst() async throws {
        let asked = Asked(), others = (1...8).map { #"{"full_name":"team/p\#($0)","pushed_at":"2026-01-05T08:59:00Z"}"# }.joined(separator: ","), mine = run(1, "completed", "failure")
        let api = source(asked) { path in path.hasPrefix("/user/repos") ? "[\(others)]" : path.hasPrefix("/repos/team/mine/actions/runs?") ? #"{"workflow_runs":[\#(mine)]}"# : nil }
        let found = try await api.look(GitHubMemory(account: "sam", askedAt: now - 120, projects: ["team/mine"], reviews: []), now: now, known: [], comments: false)
        #expect(asked.paths.withLock { $0.contains { $0.hasPrefix("/repos/team/mine/") } }, "it isn’t even asked about")
        #expect(found.finding.news?.isEmpty == false && found.memory.askedAt != now, "and nothing says that something is missing: \(String(describing: found.memory.askedAt))")
    }

    @Test func aReviewIsAskedForAgain() async throws {
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: "https://github.com"), rule: .everything), time = now
        func look(asked: Bool) async throws -> String? {
            let issue = #"{"id":42,"number":2,"title":"The ending","user":{"login":"Anna"},"repository_url":"https://api.github.com/repos/team/book","html_url":"https://github.com/team/book/pull/2"}"#
            let api = source { $0.contains("review-requested") && asked ? #"{"items":[\#(issue)]}"# : nil }
            let (state, alert) = WatchJudge.judge(watch, .found(try await api.look(watch.state.github, now: time, known: watch.state.seenItems).finding), now: time)
            (watch.state, time) = (state, time + 120)
            return alert?.title
        }
        #expect(try await look(asked: false) == nil)
        #expect(try await look(asked: true) == "Anna asks for your review")
        #expect(try await look(asked: false) == nil, "(reviewed)")
        #expect(try await look(asked: true) == "Anna asks for your review", "asked once more")
    }

    /// Its organisation wants a new sign-in, or the project isn't open to this token any more. All the others are fine.
    @Test func oneClosedProjectCostsOnlyItself() async throws {
        let good = run(1, "completed", "failure")
        let api = source { path in
            path.hasPrefix("/user/repos") ? #"[{"full_name":"team/book","pushed_at":"2026-01-05T08:59:00Z"}]"# : path.hasPrefix("/repos/corp/closed/") ? "403" : path.hasPrefix("/repos/team/book/actions/runs?") ? #"{"workflow_runs":[\#(good)]}"# : nil
        }
        let found = try? await api.look(GitHubMemory(account: "sam", askedAt: now - 120, projects: ["corp/closed", "team/book"], reviews: []), now: now, known: [], comments: false)
        #expect(found?.finding.news?.count == 1)
        #expect(found?.memory.askedAt == now, "it doesn’t keep all others from counting as looked at")
    }

    /// Started on Friday, waited for its approval over the weekend, approved on Monday, and failed.
    @Test func approvedAfterTheWeekend() async throws {
        let friday = "2026-01-02T16:00:00Z"
        func look(_ memory: GitHubMemory, _ run: String, _ known: [String]) async throws -> (finding: Finding, memory: GitHubMemory) {
            // The way GitHub does it: only runs created since then.
            try await source { path in
                if path == "/repos/team/book/actions/runs/1" { return run }
                guard path.hasPrefix("/repos/team/book/actions/runs?"), let since = path.firstMatch(of: /created=%3E%3D([0-9TZ:\-]+)/) else { return nil }
                return friday >= String(since.1) ? #"{"workflow_runs":[\#(run)]}"# : nil
            }.look(memory, now: now, known: known, comments: false)
        }
        let waiting = try await look(GitHubMemory(account: "sam", askedAt: try Date("2026-01-02T16:05:00Z", strategy: .iso8601), projects: ["team/book"], reviews: []), run(1, "waiting", nil, created: friday), [])
        #expect(waiting.finding.news?.count == 1, "(told on Friday that it waits)")
        let saved = try JSONDecoder().decode(GitHubMemory.self, from: JSONEncoder().encode(waiting.memory))
        #expect(saved.following?.map(\.id) == [1])
        let done = try await look(saved, run(1, "completed", "failure", created: friday), waiting.finding.news?.map(\.id) ?? [])
        #expect(done.memory.following == nil)
        #expect(done.finding.news?.contains { !$0.isLate } == true, "that it failed on Monday is never said")
    }

    @Test func theSecondApproval() async throws {
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: "https://github.com"), rule: .everything), time = now
        func look(_ status: String?, _ jobs: String = "") async throws -> String? {
            let list = status.map { run(1, $0, nil) } ?? ""
            let api = source { path in
                path.hasPrefix("/user/repos") ? #"[{"full_name":"team/book","pushed_at":"2026-01-05T08:59:00Z"}]"# : path.contains("/jobs?") ? #"{"jobs":[\#(jobs)]}"# : path.hasPrefix("/repos/team/book/actions/runs?") ? #"{"workflow_runs":[\#(list)]}"# : nil
            }
            let (state, alert) = WatchJudge.judge(watch, .found(try await api.look(watch.state.github, now: time, known: watch.state.seenItems, comments: false).finding), now: time)
            (watch.state, time) = (state, time + 120)
            return alert?.title
        }
        func job(_ name: String, _ status: String, _ conclusion: String? = nil) -> String { #"{"name":"\#(name)","status":"\#(status)","conclusion":\#(conclusion.map { "\"\($0)\"" } ?? "null")}"# }
        #expect(try await look(nil) == nil)
        #expect(try await look("waiting", job("deploy-staging", "waiting")) == "book: deploy-staging waits to be started")
        #expect(try await look("in_progress") == nil)
        let second = try await look("waiting", job("deploy-staging", "completed", "success") + "," + job("deploy-production", "waiting"))
        #expect(second == "book: deployed to staging, deploy-production waits to be started")
    }

    @Test func yearsThatDontFit() {
        for text in ["300000-01-01T00:00:00Z", "+300000-01-01T00:00:00Z", "99999-01-01T00:00:00Z", "9999-12-31T23:59:59Z", "-300000-01-01T00:00:00Z"] {
            let date = Forge.date(text)
            #expect(date.map { abs($0.timeIntervalSince1970) < 9e12 } ?? true, "\(text) would overflow: \(date?.timeIntervalSince1970 ?? 0)")
        }
    }

    /// More of the user's own runs since the last look than fit on one page.
    @Test func moreRunsThanOnePage() async throws {
        let start = try Date("2026-01-05T08:00:00Z", strategy: .iso8601)
        @Sendable func run(_ i: Int) -> String {
            #"{"id":\#(i),"head_branch":"main","head_sha":"a\#(i)","name":"Release","status":"completed","conclusion":"failure","event":"push","created_at":"\#((start + Double(i * 60)).formatted(.iso8601))","updated_at":"\#((start + Double(i * 60 + 30)).formatted(.iso8601))"}"#
        }
        let asked = Mutex(0)
        let source = GitHub.Source(server: "https://github.com", token: "a-secret") { address, _ in
            let path = String(address.dropFirst("https://api.github.com".count))
            if path.contains("&page=2") { asked.withLock { $0 += 1 } }
            let page = (path.contains("&page=2") ? 1...10 : 11...40).reversed().map(run).joined(separator: ",")
            let text = path == "/user" ? #"{"login":"sam"}"# : path.hasPrefix("/user/repos") ? #"[{"full_name":"team/book","pushed_at":"2026-01-05T08:59:00Z"}]"# : path.hasPrefix("/search") ? #"{"items":[]}"#
                : path.contains("/jobs?") ? #"{"jobs":[]}"# : #"{"total_count":40,"workflow_runs":[\#(page)]}"#
            return FetchReply(status: 200, body: Data(text.utf8))
        }
        var memory = GitHubMemory(account: "sam", askedAt: start, projects: ["team/book"], reviews: []), known = [String]()
        for look in 1...3 {
            let found = try await source.look(memory, now: start + 3000 + Double(look * 120), known: known, comments: false)
            (memory, known) = (found.memory, known + (found.finding.news?.map(\.id) ?? []))
        }
        #expect(asked.withLock { $0 } > 0)
        #expect(known.contains { $0.contains(":a1:") } && memory.askedAt != start, "the first ten are never said, and it goes on asking since \(String(describing: memory.askedAt)): \(Set(known).count) of 40")
    }

    @Test func anImpossibleCommentDateLeavesTheConversationForRetry() async throws {
        let api = source { path in
            if path.contains("+author:sam") {
                return #"{"items":[{"number":1,"title":"New page","repository_url":"https://api.github.com/repos/team/book","updated_at":"2026-01-05T08:00:00Z"}]}"#
            }
            if path.contains("/issues/1/comments") {
                return #"[{"id":1,"user":{"login":"Ravi"},"body":"Hi","created_at":"300000-01-01T00:00:00Z"}]"#
            }
            if path.contains("/reviews?") { return "[]" }
            return nil
        }
        let found = try await api.look(nil, now: now)
        #expect(found.memory.waiting?.count == 1 && found.finding.conversations.isEmpty)
    }

    @Test func aRunningProjectStaysOnTop() async throws {
        let asked = Asked(), mine = run(7, "in_progress", nil)
        let api = source(asked) { path in
            path.hasPrefix("/repos/team/mine/actions/runs?") ? #"{"workflow_runs":[\#(mine)]}"# : nil
        }
        var memory = GitHubMemory(account: "sam", askedAt: now, projects: (1...8).map { "team/p\($0)" } + ["team/mine"])
        memory.following = [.init(project: "team/mine", id: 7)]
        let found = try await api.look(memory, now: now, known: [], comments: false)
        #expect(found.memory.projects?.first == "team/mine" && found.finding.again == 60)
        #expect(found.memory.remaining == ["team/p8"])
        let next = try await api.look(found.memory, now: now + 120, known: [], comments: false)
        #expect(next.memory.remaining == nil && next.memory.following == memory.following)
        #expect(asked.paths.withLock { $0.contains { $0.contains("team/p8") } })
    }

    /// CI at 10:00, the deployment that follows it at 10:05. The day after, only the second is still in the window of 24 hours.
    @Test func deploymentDoesNotRepeatWhenCIFallsOffThePage() async throws {
        let ci = "2026-01-05T10:00:00Z", deploy = "2026-01-05T10:05:00Z"
        let a = run(1, "completed", "success", created: ci), b = run(2, "completed", "success", created: deploy).replacingOccurrences(of: "Release", with: "Deploy")
        let api = source { path in
            if path.hasPrefix("/user/repos") { return #"[{"full_name":"team/book","pushed_at":"2026-01-05T10:00:00Z"}]"# }
            if path.contains("/runs/2/jobs") { return #"{"jobs":[{"name":"deploy-prod","status":"completed","conclusion":"success"}]}"# }
            guard path.hasPrefix("/repos/team/book/actions/runs?"), let since = path.firstMatch(of: /created=%3E%3D([0-9TZ:\-]+)/) else { return nil }
            return #"{"workflow_runs":[\#([(deploy, b), (ci, a)].filter { $0.0 >= String(since.1) }.map(\.1).joined(separator: ","))]}"#
        }
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: "https://github.com"), rule: .everything), said = [String]()
        for text in ["2026-01-05T09:58:00Z", "2026-01-05T10:07:00Z", "2026-01-05T10:12:00Z", "2026-01-06T10:02:00Z", "2026-01-06T10:07:00Z", "2026-01-06T10:12:00Z"] {
            let now = try Date(text, strategy: .iso8601)
            // Before 10:05 nothing had been started.
            let empty = source { _ in nil }
            let found = try await (text < ci ? empty : api).look(watch.state.github, now: now, known: watch.state.seenItems, comments: false)
            let (state, alert) = WatchJudge.judge(watch, .found(found.finding), now: now)
            watch.state = state
            if let alert { said.append(text + " " + alert.title) }
        }
        #expect(said.count == 1, "\(said)")
    }

    /// One discussion is larger than 5 MB. The failed build next to it is never said.
    @Test func oneHugeDiscussionLeavesOtherNewsIntact() async throws {
        let huge = "[" + String(repeating: " ", count: Fetcher.maxBytes + 1) + "]"
        let holder = Mutex("")
        let server = try TestServer { request in
            let path = String(request.path.dropFirst("/api/v3".count)), root = holder.withLock { $0 }
            if path == "/user" { return .text(#"{"login":"sam"}"#) }
            if path.hasPrefix("/user/repos") { return .text(#"[{"full_name":"team/book","pushed_at":"2099-01-05T08:59:00Z"}]"#) }
            if path.contains("author:sam") { return .text(#"{"items":[{"number":1,"title":"Big","repository_url":"\#(root)/api/v3/repos/team/book","updated_at":"2026-01-05T08:00:00Z"}]}"#) }
            if path.hasPrefix("/search") { return .text(#"{"items":[]}"#) }
            if path.contains("/reviews") || path.contains("/issues/") { return .text("[]") }
            if path.contains("/pulls/1/comments") { return .text(huge) }
            if path.contains("/jobs") { return .text(#"{"jobs":[]}"#) }
            if path.contains("/actions/runs?") { return .text(#"{"workflow_runs":[{"id":5,"head_branch":"main","head_sha":"abc","status":"completed","conclusion":"failure","event":"push"}]}"#) }
            return .text("Success")
        }
        let root = server.url("").trimmingCharacters(in: ["/"])
        holder.withLock { $0 = root }
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: root), rule: .everything)
        watch.state.seenItems = []
        watch.state.github = GitHubMemory(account: "sam", askedAt: .now - 300, projects: ["team/book"], reviews: [], talks: [:])
        let result = await Checker(onlineProbe: server.url("/probe")).check(watch.source, headers: GitHub.headers("a-secret"), known: watch.state)
        guard case .found(let finding) = result else { Issue.record("Nothing found: \(result)"); return }
        #expect(finding.news?.first?.alert.level == .warning && finding.github?.waiting?.count == 1)
    }

    /// The clock of this Mac is ten minutes ahead. A request is opened and commented on between two looks.
    @Test(arguments: [0.0, 600]) func commentsFollowTheServerClock(_ ahead: Double) async throws {
        let first = try Date("2026-01-05T12:00:00Z", strategy: .iso8601)
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: "https://github.com"), rule: .everything), said = [String]()
        for look in 0...3 {
            let real = first + Double(look) * 300, now = real + ahead
            let api = GitHub.Source(server: "https://github.com", token: "a-secret") { address, _ in
                let path = String(address.dropFirst("https://api.github.com".count))
                let pull = look == 0 ? "" : #"{"number":1,"title":"New page","repository_url":"https://api.github.com/repos/team/book","updated_at":"2026-01-05T12:03:00Z"}"#
                let text = path == "/user" ? #"{"login":"sam"}"# : path.contains("author:sam") ? #"{"items":[\#(pull)]}"# : path.hasPrefix("/search") ? #"{"items":[]}"#
                    : path.contains("/issues/1/comments") ? #"[{"id":1,"user":{"login":"Ravi"},"body":"Hi","created_at":"2026-01-05T12:03:00Z"}]"# : "[]"
                var reply = FetchReply(status: 200, body: Data(text.utf8))
                reply.date = real
                return reply
            }
            let (state, alert) = WatchJudge.judge(watch, .found(try await api.look(watch.state.github, now: now, known: watch.state.seenItems).finding), now: now)
            watch.state = state
            if let alert { said.append(alert.title) }
        }
        #expect(said == ["Ravi commented on “New page”"], "\(said)")
    }

    /// CI can finish a day before somebody approves the release of the same commit.
    @Test(arguments: ["failure", "success"], ["same day", "two days later", "CI unreadable", "CI deleted", "release failed", "old key"])
    func approvedBesideAnotherWorkflow(_ ci: String, _ scenario: String) async throws {
        let check = run(1, "completed", ci).replacing("Release", with: "CI")
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: "https://github.com"), rule: .everything)
        watch.state.github = GitHubMemory(account: "sam", askedAt: now - 120, projects: ["team/book"])
        let old = scenario == "old key"
        watch.state.seenItems = old ? ["team/book:abc:1.1,2.1:" + (ci == "failure" ? "FAILED" : "MANUAL")] : []
        func look(_ time: Date, _ status: String, _ result: String? = nil) async throws -> String? {
            let release = run(2, status, result)
            let api = source { path in
                if path.contains("/runs/1/jobs") { return #"{"jobs":[{"name":"lint","status":"completed","conclusion":"\#(ci)"}]}"# }
                if path.contains("/runs/2/jobs") {
                    return #"{"jobs":[{"name":"deploy-prod","status":"\#(status)","conclusion":\#(result.map { "\"\($0)\"" } ?? "null")}]}"#
                }
                if path.hasSuffix("/runs/1") { return scenario == "CI unreadable" ? nil : scenario == "CI deleted" ? "404" : check }
                if path.hasSuffix("/runs/2") { return release }
                guard let since = path.firstMatch(of: /created=%3E%3D([0-9TZ:\-]+)/), String(since.1) <= "2026-01-05T08:00:00Z" else { return nil }
                return #"{"workflow_runs":[\#(check),\#(release)]}"#
            }
            let found = try await api.look(watch.state.github, now: time, known: watch.state.seenItems, comments: false)
            let (state, alert) = WatchJudge.judge(watch, .found(found.finding), now: time)
            watch.state = state
            return alert?.title
        }
        let first = try await look(now, "waiting")
        #expect((first == nil) == old)
        #expect(watch.state.github?.following?.map(\.id).sorted() == [1, 2])
        let later = ["two days later", "CI unreadable", "CI deleted"].contains(scenario) ? now + 2 * 86400 : now + 120
        #expect(try await look(later, "waiting") == nil)
        #expect(try await look(later + 120, "waiting") == nil)
        #expect(try await look(later + 240, "in_progress") == nil)
        let fails = scenario == "release failed", result = fails ? "failure" : "success"
        let end = try await look(later + 360, "completed", result)
        if old && ci == "failure" { #expect(end == nil) } // The old key already covers this outcome.
        else { #expect(end?.contains(fails ? "deploy to production failed" : "deployed to production") == true) }
        #expect(try await look(later + 480, "completed", result) == nil)
    }

    @Test func aRunWithoutABranch() async throws {
        let good = run(1, "completed", "success")
        let other = run(2, "completed", "failure").replacing(#""head_branch":"main""#, with: #""head_branch":null"#)
        let api = source { path in
            if path.hasPrefix("/user/repos") { return #"[{"full_name":"team/book","pushed_at":"2026-01-05T08:59:00Z"}]"# }
            return path.contains("/runs?") ? #"{"workflow_runs":[\#(other),\#(good)]}"# : nil
        }
        let pin = Pin(server: "https://github.com", project: "team/book", ref: "main")
        #expect(try await api.look([pin])[pin]?.get().word == "Passed")
        #expect(try await api.pipelines("sam").map(\.branch) == ["main"])
        let found = try await api.look(GitHubMemory(account: "sam"), now: now, known: [], comments: false)
        #expect(found.finding.news?.map(\.id) == ["team/book:abc:1.1:SUCCESS"] && found.memory.askedAt == now)
        let broken = source { _ in #"{"workflow_runs":[\#(other.replacing("abc", with: "?")),\#(good)]}"# }
        let answer = await broken.look([pin])
        #expect(throws: Pin.Problem.away) { try answer[pin]?.get() }
    }
}
