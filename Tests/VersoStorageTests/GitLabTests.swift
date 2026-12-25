import Foundation
import Synchronization
import Testing
@testable import VersoCore

/// Pipelines and to-dos, against a small stand-in for a GitLab server.
@Suite("GitLab")
struct GitLabTests {
    static func pipeline(_ id: Int, _ status: String, finished: String? = "2026-12-23T10:00:00Z", commit: String = "Fix the timer", merge: Int? = nil, failed: [String] = [], seconds: Int = 252) -> String {
        """
        {"id":"gid://gitlab/Ci::Pipeline/\(id)","status":"\(status)","source":"push","ref":"feature/timer","duration":\(status == "RUNNING" ? "null" : String(seconds)),"finishedAt":\(finished.map { "\"\($0)\"" } ?? "null"),
        "path":"/web/quiz/-/pipelines/\(id)","commit":{"title":"\(commit)"},"mergeRequest":\(merge.map { "{\"iid\":\"\($0)\"}" } ?? "null"),"jobs":{"nodes":[\(failed.map { "{\"name\":\"\($0)\"}" }.joined(separator: ","))]}}
        """
    }
    static func todo(_ id: Int, _ action: String, type: String = "MERGEREQUEST", body: String = "Please look at this") -> String {
        """
        {"id":"gid://gitlab/Todo/\(id)","action":"\(action)","body":"\(body)","targetType":"\(type)","targetUrl":"https://git.example.com/web/quiz/-/merge_requests/7","author":{"name":"Asha"},"project":{"name":"quiz"}}
        """
    }
    static func project(_ id: Int, _ name: String, _ pipelines: [String], more: Bool = false) -> String {
        #"{"id":"gid://gitlab/Project/\#(id)","name":"\#(name)","pipelines":{"pageInfo":{"hasNextPage":\#(more)},"nodes":[\#(pipelines.joined(separator: ","))]}}"#
    }
    /// Also has a project without pipelines, one where they are switched off, and one that may not be seen.
    static func answer(_ pipelines: [String], todos: [String] = [], user: String = "sam", known: [String] = [], more: Bool = false) -> String {
        """
        {"data":{"currentUser":{"username":"\(user)","todos":{"nodes":[\(todos.joined(separator: ","))]}},"recent":{"nodes":[\(project(1, "quiz", pipelines, more: more)),\(project(2, "empty", [])),{"id":"gid://gitlab/Project/3","name":"off","pipelines":null},null]},
        "known":{"nodes":[\(known.joined(separator: ","))]}}}
        """
    }

    /// Answer the separate question about jobs for exactly the pipelines it names.
    private static func steps(_ request: TestServer.Request) -> TestServer.Reply? {
        let question = request.path.removingPercentEncoding ?? ""
        let parts = question.matches(of: /Ci::Pipeline\/(\d+)/).enumerated().map { i, match in
            #""p\#(i)":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/\#(match.1)","status":"SUCCESS","jobs":{"nodes":[]}}}"#
        }
        return parts.isEmpty ? nil : .text("{\"data\":{\(parts.joined(separator: ","))}}")
    }

    /// Checks a watch again and again, the way the engine does.
    private final class Clock {
        let checker: Checker, headers: [String: String]
        var watch: Watch, now = Date(timeIntervalSince1970: 1_766_484_000)
        init(_ server: TestServer, token: String = "glpat-abc", folder: String = "") {
            // Patient, because a Mac that is busy with something else can take seconds to answer itself.
            checker = Checker(fetcher: Fetcher(silence: 20, total: 30), onlineProbe: server.url("/probe"))
            headers = token.isEmpty ? [:] : ["PRIVATE-TOKEN": token]
            watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: server.url(folder)), rule: .everything, every: 120)
        }
        @discardableResult func look() async -> (result: CheckResult, alert: AlertDraft?, delay: Double) {
            let result = await checker.check(watch.source, headers: headers, known: watch.state)
            let (state, alert) = WatchJudge.judge(watch, result, now: now)
            watch.state = state
            now += 120
            return (result, alert, WatchJudge.delay(after: result, for: watch, state: state))
        }
    }

    @Test func reportsEveryPipelineOnce() async throws {
        let server = try TestServer { request in
            request.path.contains("recent") ? .text(Self.answer([Self.pipeline(1, "SUCCESS")])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#)
        }
        let clock = Clock(server)
        let first = await clock.look()
        #expect(first.alert == nil && clock.watch.state.value == "All quiet", "the first look only learns what is there")
        #expect(server.requests.count == 2 && server.requests.allSatisfy { $0.headers["private-token"] == "glpat-abc" && $0.path.hasPrefix("/api/graphql?query=") })
        #expect(clock.watch.state.gitlab?.account == "sam" && clock.watch.state.gitlab?.projects == ["gid://gitlab/Project/1"])

        server.answer { _ in .text(Self.answer([Self.pipeline(2, "RUNNING", finished: nil), Self.pipeline(1, "SUCCESS")])) }
        let running = await clock.look()
        #expect(running.alert == nil && clock.watch.state.value == "1 running" && running.delay == 60, "it looks more often while something runs")
        #expect(server.requests.count == 3, "and asks for the name only once")

        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(2, "SUCCESS", finished: "2026-12-23T10:09:00Z", commit: "Preload the next question", merge: 12), Self.pipeline(1, "SUCCESS")])) }
        let done = await clock.look()
        let alert = try #require(done.alert)
        #expect(alert.title == "quiz: pipeline passed" && alert.body == "Preload the next question" && alert.level == .good && done.delay == 120)
        #expect(alert.link == server.url("") .trimmingCharacters(in: ["/"]) + "/web/quiz/-/pipelines/2")
        #expect(alert.details == [Detail("For", "Merge request !12"), Detail("Took", "4 min")])
        #expect(await clock.look().alert == nil, "once")

        // A step of it was started by hand, or it was run again.
        server.answer { _ in .text(Self.answer([Self.pipeline(2, "FAILED", finished: "2026-12-23T10:30:00Z", failed: ["test", "lint"])])) }
        let failed = try #require(await clock.look().alert)
        #expect(failed.title == "quiz: pipeline failed" && failed.level == .warning && failed.details.first == Detail("Failed jobs", "test, lint") && failed.details.contains(Detail("Branch", "feature/timer")))
        // It drops out of the answer after a while and must not be news when it is back.
        server.answer { _ in .text(Self.answer([])) }
        await clock.look()
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(1, "SUCCESS")])) }
        #expect(await clock.look().alert == nil)
    }

    @Test func canceledOnesAreTheUsersOwnDoing() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        server.answer { _ in .text(Self.answer([Self.pipeline(3, "CANCELED"), Self.pipeline(4, "SKIPPED")])) }
        #expect(await clock.look().alert == nil)
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(5, "MANUAL", finished: nil)])) }
        #expect(await clock.look().alert?.title == "quiz: pipeline waits for you to start the next step")
    }

    @Test func sumsUpWhatHappenedWhileAsleep() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        let many = (10...15).map { Self.pipeline($0, "SUCCESS", finished: "2026-12-23T1\($0 - 10):00:00Z", commit: "Change \($0)") } + [Self.pipeline(16, "FAILED", failed: ["build"])]
        server.answer { Self.steps($0) ?? .text(Self.answer(many, todos: [Self.todo(1, "review_requested")])) }
        let alert = try #require(await clock.look().alert)
        #expect(alert.title == "1 pipeline failed, 6 pipelines passed, 1 to-do" && alert.level == .warning)
        #expect(alert.body.hasPrefix("quiz: pipeline failed: Fix the timer") && alert.body.hasSuffix("and 4 more") && alert.details.count == 4, "\(alert)")
        #expect(alert.link?.hasSuffix("/pipelines/16") == true, "what went wrong opens first")
        // All good is good news.
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(20, "SUCCESS"), Self.pipeline(21, "SUCCESS")])) }
        let good = try #require(await clock.look().alert)
        #expect(good.title == "2 pipelines passed" && good.level == .good)
    }

    @Test func toDos() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([], todos: [Self.todo(1, "assigned")])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        #expect(await clock.look().alert == nil && clock.watch.state.value == "1 to-do")
        server.answer { _ in .text(Self.answer([], todos: [Self.todo(0, "assigned"), Self.todo(1, "assigned")])) }
        #expect(await clock.look().alert == nil, "an old one that comes back is not new")
        for (id, action, title, level) in [(2, "review_requested", "Asha asks for your review", Alert.Level.info), (3, "mentioned", "Asha mentioned you", .info), (4, "unmergeable", "Your merge request can’t be merged", .warning), (5, "something_new", "GitLab has something for you", .info),
                                           (6, "review_changes_requested", "Asha asks for changes", .info), (7, "review_approved", "Asha approved your merge request", .good)] {
            server.answer { _ in .text(Self.answer([], todos: [Self.todo(id, action), Self.todo(1, "assigned")])) }
            let alert = try #require(await clock.look().alert)
            #expect(alert.title == title && alert.level == level && alert.body == "Please look at this" && alert.link == "https://git.example.com/web/quiz/-/merge_requests/7" && alert.details == [Detail("Project", "quiz")])
        }
        // GitLab lists the user's own failed pipeline a second time, as a to-do.
        server.answer { _ in .text(Self.answer([Self.pipeline(70, "FAILED", merge: 7)], todos: [Self.todo(9, "build_failed")])) }
        #expect(await clock.look().alert?.title == "quiz: pipeline failed", "one failure, one alert")
        // One that somebody else started for the user's merge request is only there as a to-do.
        server.answer { _ in .text(Self.answer([Self.pipeline(70, "FAILED", merge: 8)], todos: [Self.todo(10, "build_failed")])) }
        #expect(await clock.look().alert?.title == "The pipeline of your merge request failed")
    }

    @Test func badTokensAndBadAnswers() async throws {
        let server = try TestServer { _ in .text(#"{"errors":[{"message":"Invalid token"}]}"#, status: 401) }
        let clock = Clock(server)
        #expect(await clock.look().result == .unreadable("GitLab doesn’t accept its token any more"))
        #expect(clock.watch.state.gitlab == nil && clock.watch.state.seenItems == nil)
        await clock.look()
        let alert = try #require(await clock.look().alert)
        #expect(alert.title == "Can’t check GitLab" && alert.level == .warning, "a token that ran out is said once")
        #expect(await clock.look().alert == nil)
        // The server is gone for a moment, and then still refuses it. That was said before.
        server.answer { _ in .text("", status: 503) }
        await clock.look()
        server.answer { _ in .text(#"{"errors":[{"message":"Invalid token"}]}"#, status: 401) }
        for _ in 0..<4 { #expect(await clock.look().alert == nil, "once is enough") }
        #expect(await Clock(server, token: "").look().result == .unreadable("It needs a token"))

        for (body, status) in [("<html>Sign in</html>", 200), (#"{"data":{"currentUser":null}}"#, 200), (#"{"data":null,"errors":[{"message":"Query has complexity of 300"}]}"#, 200), ("", 200), ("[]", 200)] {
            server.answer { _ in .text(body, status: status) }
            guard case .unreadable = await Clock(server).look().result else { Issue.record("“\(body)” was taken for an answer"); continue }
        }
    }

    /// GitLab ran out of time and left something out. What is there counts, and the rest is asked for again from the same moment on.
    @Test func halfAnAnswerIsNotTheWholeStory() async throws {
        let now = Date.now
        @Sendable func date(_ minutes: Double) -> [String: String] { ["Date": Self.header(now.addingTimeInterval(minutes * 60))] }
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([]), headers: date(0)) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        let first = try #require(clock.watch.state.gitlab?.askedAt)
        #expect(abs(first.timeIntervalSince(now)) < 1.5)
        for half in [#"{"data":{"currentUser":{"username":"sam","todos":{"nodes":[]}},"recent":null},"errors":[{"message":"Timeout"}]}"#,
                     #"{"data":{"currentUser":{"username":"sam","todos":null},"recent":{"nodes":[]}}}"#,
                     #"{"data":{"currentUser":{"username":"sam","todos":{"nodes":[]}},"recent":{"nodes":[]}},"errors":[{"message":"x"}]}"#] {
            server.answer { _ in .text(half, headers: date(30)) }
            guard case .found = await clock.look().result else { Issue.record("not an answer: \(half)"); continue }
            #expect(clock.watch.state.gitlab?.askedAt == first, "it has not seen everything up to now")
        }
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(5, "SUCCESS")]), headers: date(60)) }
        #expect(await clock.look().alert != nil && (clock.watch.state.gitlab?.askedAt ?? first).timeIntervalSince(first) > 3500)
    }

    static func header(_ date: Date) -> String {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), .gmt, "EEE, dd MMM yyyy HH:mm:ss 'GMT'")
        return format.string(from: date)
    }

    /// The Mac's clock is twenty minutes fast. Asked by that, nothing would ever have happened yet.
    @Test func goesByTheServersClock() async throws {
        let real = Date.now.addingTimeInterval(-1200)
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([]), headers: ["Date": Self.header(real)]) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        let asked = try #require(clock.watch.state.gitlab?.askedAt)
        #expect(abs(asked.timeIntervalSince(real)) < 1.5)
        await clock.look()
        let after = real.addingTimeInterval(-900)
        let path = server.requests.last?.path.removingPercentEncoding ?? ""
        #expect((-2...2).map { after.addingTimeInterval(Double($0)).formatted(.iso8601) }.contains { path.contains($0) }, "\(path)")
    }

    /// Something was started, and then twenty other projects became busier than this one.
    @Test func keepsAnEyeOnProjectsThatWentQuiet() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([Self.pipeline(1, "RUNNING", finished: nil)])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        server.answer { Self.steps($0) ?? .text(Self.answer([], known: [Self.project(77, "backend", [Self.pipeline(1, "SUCCESS")]), Self.project(1, "quiz", [])])) }
        let alert = await clock.look().alert
        #expect(server.requests.last { $0.path.contains("recent") }?.path.removingPercentEncoding?.contains("ids: [\"gid://gitlab/Project/1\"]") == true)
        #expect(alert?.title == "backend: pipeline passed")
        #expect(clock.watch.state.gitlab?.projects == ["gid://gitlab/Project/77", "gid://gitlab/Project/1"])
        // In both lists, it still counts once.
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(8, "SUCCESS")], known: [Self.project(1, "quiz", [Self.pipeline(8, "SUCCESS")])])) }
        #expect(await clock.look().alert?.title == "quiz: pipeline passed")
    }

    @Test func asksAgainWhenThereWasMore() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        let before = server.requests.count
        server.answer { request in
            if let steps = Self.steps(request) { return steps }
            return request.path.removingPercentEncoding?.contains("first: 100) { pageInfo") == true
                ? .text(Self.answer((1...30).map { Self.pipeline($0, "SUCCESS") })) : .text(Self.answer((1...10).map { Self.pipeline($0, "SUCCESS") }, more: true))
        }
        #expect(await clock.look().alert?.title == "20 pipelines passed", "\(server.requests.last?.path.suffix(700) ?? "")")
        #expect(server.requests.count == before + 2 + 4, "with a single question more, and four for the steps of twenty")
        #expect(await clock.look().alert?.title == "10 pipelines passed", "and the rest the next time")
        #expect(await clock.look().alert == nil)
    }

    /// Steps that are started by hand may fail without the pipeline turning red, and GitLab calls it a success before anybody has
    /// started the one that deploys.
    @Test func saysWhatReallyHappened() async throws {
        let quiet = #"{"data":{"currentUser":{"username":"sam"}}}"#
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(quiet) }
        let clock = Clock(server)
        await clock.look()
        func job(_ name: String, _ status: String, byHand: Bool = true) -> String { #"{"name":"\#(name)","status":"\#(status)","stage":{"name":"x"},"manualJob":\#(byHand),"allowFailure":\#(byHand)}"# }
        var id = 200
        func hear(_ status: String, _ jobs: [String], failed: [String] = []) async throws -> AlertDraft {
            id += 1
            let (id, jobs) = (id, jobs.joined(separator: ","))
            server.answer { request in
                request.path.contains("recent") ? .text(Self.answer([Self.pipeline(id, status, failed: failed)]))
                    : .text(#"{"data":{"p0":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/\#(id)","status":"\#(status)","jobs":{"nodes":[\#(jobs)]}}}}}"#)
            }
            return try #require(await clock.look().alert)
        }
        for (status, jobs, title, level) in [
            ("SUCCESS", [job("staging_deploy", "SUCCESS"), job("staging_build", "SUCCESS")], "quiz: deployed to staging", Alert.Level.good),
            ("SUCCESS", [job("staging_deploy", "MANUAL"), job("staging_build", "SUCCESS")], "quiz: staging_deploy waits to be started", .info),
            ("SUCCESS", [job("pre-prod-deploy", "FAILED"), job("pre-prod-build", "SUCCESS")], "quiz: deploy to pre-prod failed", .warning),
            ("SUCCESS", [job("pre-prod_deploy", "MANUAL"), job("qa-build", "FAILED")], "quiz: qa-build failed", .warning),
            ("SUCCESS", [job("build", "FAILED")], "quiz: build failed", .warning),
            ("SUCCESS", [job("deploy_staging", "SUCCESS"), job("production_build", "FAILED")], "quiz: deployed to staging, but production_build failed", .warning),
            ("SUCCESS", [job("staging_deploy", "SUCCESS"), job("qa_build", "FAILED")], "quiz: deployed to staging, but qa_build failed", .warning),
            ("FAILED", [job("deploy_prod", "SUCCESS"), job("look_around", "FAILED", byHand: false)], "quiz: deployed to production, but look_around failed", .warning),
            ("MANUAL", [job("production_build", "MANUAL", byHand: false)], "quiz: production_build waits to be started", .info),
            ("SUCCESS", [job("lint", "SUCCESS", byHand: false)], "quiz: pipeline passed", .good),
            ("FAILED", [job("test", "FAILED", byHand: false)], "quiz: pipeline failed", .warning),
            ("SUCCESS", [], "quiz: pipeline passed", .good),
        ] {
            let alert = try await hear(status, jobs)
            #expect(alert.title == title && alert.level == level && alert.body == "Fix the timer", "\(alert)")
            #expect(alert.details.contains { $0.label == "Failed job" } == (level == .warning && !title.hasSuffix("build failed") && !title.contains("look_around")), "\(alert.details)")
        }
        let build = try await hear("SUCCESS", [job("deploy_prod", "SUCCESS"), job("production_build", "FAILED")])
        #expect(build.title == "quiz: deployed to production, but production_build failed" && build.level == .warning)
        // What may fail without harm is mentioned, and the news stays good.
        let lint = try await hear("SUCCESS", [job("staging_deploy", "SUCCESS")] + ["lint", "test", "audit", "scan"].map { job($0, "FAILED") })
        #expect(lint.title == "quiz: deployed to staging" && lint.level == .good && lint.details.first == Detail("Also failed", "lint, test, audit"), "\(lint)")
        // The question goes to the right project, and nothing but reading is asked for.
        let last = try #require(server.requests.last), question = try #require(last.path.removingPercentEncoding)
        #expect(last.method == "GET" && last.headers["private-token"] == "glpat-abc" && question.contains(#"p0: project(fullPath: "web/quiz") { pipeline(id: "gid://gitlab/Ci::Pipeline/\#(id)")"#), "\(question)")
        // Known already, or still running: nothing is asked.
        let before = server.requests.count
        await clock.look()
        #expect(server.requests.count == before + 1)
        server.answer { _ in .text(Self.answer([Self.pipeline(400, "RUNNING", finished: nil)])) }
        await clock.look()
        #expect(server.requests.count == before + 2)
        // If it can't be found out, it is told as before. Nothing is lost.
        for (body, status) in [("", 500), ("<html>", 200), (#"{"data":{"p0":null}}"#, 200), (#"{"data":null,"errors":[{}]}"#, 200), (#"{"data":{"p0":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/1","jobs":null}}}}"#, 200)] {
            id += 1
            let number = id
            server.answer { $0.path.contains("recent") ? .text(Self.answer([Self.pipeline(number, "FAILED", failed: ["deploy"])])) : .text(body, status: status) }
            let alert = try #require(await clock.look().alert)
            #expect(alert.title == "quiz: pipeline failed" && alert.details.first == Detail("Failed job", "deploy"), "\(alert)")
        }
    }

    @Test func aGreenTriggerCanStillFail() async throws {
        let server = try TestServer { _ in .text(Self.answer([])) }
        let clock = Clock(server)
        await clock.look()
        // The parent finishes once and never changes again.
        let justNow = (Date.now - 60).formatted(.iso8601)
        func serve(_ status: String, finished: String = justNow, beside other: String = "") {
            server.answer { request in
                if request.path.contains("recent") { return .text(Self.answer([Self.pipeline(7, "SUCCESS", finished: finished)])) }
                #expect(request.path.contains("downstreamPipeline") && request.path.contains("kind"))
                let next = status.isEmpty ? "null" : #"{"status":"\#(status)"}"#, name = other.isEmpty ? "deploy-prod" : "trigger-e2e"
                return .text(#"{"data":{"p0":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/7","status":"SUCCESS","jobs":{"nodes":[\#(other){"name":"\#(name)","status":"SUCCESS","kind":"BRIDGE","downstreamPipeline":\#(next)}]}}}}}"#)
            }
        }
        serve("MANUAL")
        #expect(await clock.look().alert?.title.contains("waits to be started") == true)
        #expect(await clock.look().alert == nil)
        serve("RUNNING")
        let busy = await clock.look()
        #expect(busy.alert == nil && busy.delay == 60)
        serve("FAILED")
        let failed = await clock.look()
        #expect(failed.alert?.title == "quiz: deploy to production failed" && failed.alert?.level == .warning)
        #expect(await clock.look().alert == nil)
        let hidden = Clock(server)
        server.answer { _ in .text(Self.answer([])) }
        await hidden.look()
        serve("")
        let alert = await hidden.look().alert
        #expect(alert?.level == .info && alert?.title.contains("started a pipeline") == true)

        // Nobody waits for ever for a pipeline that hangs, nor for tests that a finished deployment has started.
        func first(_ serving: () -> Void) async -> AlertDraft? {
            let clock = Clock(server)
            server.answer { _ in .text(Self.answer([])) }
            await clock.look()
            serving()
            return await clock.look().alert
        }
        let hangs = await first { serve("RUNNING", finished: (Date.now - GitLab.followUp - 60).formatted(.iso8601)) }
        #expect(hangs?.title == "quiz: pipeline passed, still deploying to production" && hangs?.level == .info)
        let other = Clock(server)
        server.answer { _ in .text(Self.answer([])) }
        await other.look()
        let deploy = #"{"name":"deploy-prod","status":"SUCCESS","kind":"BUILD"},"#
        serve("RUNNING", beside: deploy)
        let there = await other.look().alert
        #expect(there?.title == "quiz: deployed to production" && there?.level == .good)
        serve("SUCCESS", beside: deploy)
        #expect(await other.look().alert == nil, "a test finishing later does not announce the deployment again")
    }

    @Test func asksForTheStepsOfFiveAtMost() throws {
        func question(_ pipelines: [String], known: [String]?, server: String = "https://git.example.com:8443/x") throws -> String? {
            GitLab.steps(GitLab.pending(try GitLab.read(Data(GitLabTests.answer(pipelines).utf8)).get().content, known: known, server: server))
        }
        let many = (1...9).map { GitLabTests.pipeline($0, "SUCCESS", finished: "2026-12-23T10:0\($0):00Z").replacingOccurrences(of: "/web/quiz", with: "/x/web/quiz") }
        let asked = try #require(try question(many, known: ["9-SUCCESS-2026-12-23T10:09:00Z"]))
        #expect(asked.components(separatedBy: "project(").count == 6 && asked.contains("Pipeline/8") && !asked.contains("Pipeline/9") && !asked.contains("Pipeline/3") && asked.contains(#"fullPath: "web/quiz""#), "the latest that are new: \(asked)")
        #expect(try question(many, known: nil) == nil, "not on the first look")
        #expect(try question([GitLabTests.pipeline(1, "RUNNING", finished: nil)], known: []) == nil)
        // A path that leads nowhere, or to somewhere else, isn't asked about.
        for path in ["/web/quiz/-/pipelines/1", "/x/web/\\\"quiz/-/pipelines/1", "//evil.example.com/a/b/-/pipelines/1", "/x/web/quiz/-/tree/main"] {
            #expect(try question([GitLabTests.pipeline(1, "SUCCESS").replacingOccurrences(of: "/web/quiz/-/pipelines/1", with: path)], known: []) == nil, "\(path)")
        }
    }

    /// After a night there can be many, and a question can fail right after waking up. None of them may pass for a good one meanwhile.
    @Test func everyFinishGetsItsTurn() async throws {
        let start = try Date("2026-12-24T08:00:00Z", strategy: .iso8601)
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        /// The first one that finished is green, although its deployment has failed.
        func serve(_ ids: ClosedRange<Int>, after: Double, status: Int = 200) {
            let all = ids.map { Self.pipeline($0, "SUCCESS", finished: "2026-12-24T07:\($0 + 9):00Z") }, date = ["Date": Self.header(start + after)]
            server.answer { request in
                guard !request.path.contains("recent") else { return .text(Self.answer(all), headers: date) }
                let question = request.path.removingPercentEncoding ?? "", numbers = question.matches(of: /Ci::Pipeline\/(\d+)/).compactMap { Int($0.1) }
                let parts = numbers.enumerated().map { i, id in
                    #""p\#(i)":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/\#(id)","status":"SUCCESS","jobs":{"nodes":[{"name":"deploy_prod","status":"\#(id == 1 ? "FAILED" : "SUCCESS")"}]}}}"#
                }
                return .text("{\"data\":{\(parts.joined(separator: ","))}}", status: status)
            }
        }
        serve(1...23, after: 0, status: 503)
        #expect(await clock.look().alert == nil && clock.watch.state.seenItems == [])
        #expect(clock.watch.state.gitlab?.held?.count == 5, "only the first five were asked")
        let held = clock.watch.state.gitlab?.askedAt
        serve(1...23, after: 120)
        #expect(await clock.look().alert?.title == "20 pipelines passed" && clock.watch.state.gitlab?.askedAt == held)
        #expect(clock.watch.state.gitlab?.held == nil, "the last three haven't been asked about yet")
        #expect(await clock.look().alert?.title == "1 pipeline failed, 2 pipelines passed")
        #expect(clock.watch.state.gitlab?.askedAt == start + 120 && clock.watch.state.seenItems?.count == 23)
        #expect(await clock.look().alert == nil)
        // Nobody waits forever for a project that keeps its steps to itself. What is red already doesn't wait at all.
        for (after, title) in [(200.0, nil), (1099, nil), (1101, "quiz: pipeline passed")] as [(Double, String?)] {
            serve(24...24, after: after, status: 503)
            #expect(await clock.look().alert?.title == title, "\(after)")
        }
        server.answer { $0.path.contains("recent") ? .text(Self.answer([Self.pipeline(30, "FAILED", failed: ["deploy"])])) : .text("", status: 503) }
        #expect(await clock.look().alert?.title == "quiz: pipeline failed")
    }

    @Test func eachPipelineGetsItsOwnWait() async throws {
        let start = try Date("2026-12-24T08:00:00Z", strategy: .iso8601)
        let server = try TestServer { _ in .text(Self.answer([]), headers: ["Date": Self.header(start)]) }
        let clock = Clock(server)
        await clock.look()
        func serve(_ ids: [Int], after: Double) {
            let list = Self.answer(ids.map { Self.pipeline($0, "SUCCESS") })
            server.answer { $0.path.contains("recent") ? .text(list, headers: ["Date": Self.header(start + after)]) : .text("", status: 503) }
        }
        serve([1], after: 10)
        #expect(await clock.look().alert == nil)
        serve([1, 2], after: 911)
        #expect(await clock.look().alert?.link?.hasSuffix("/pipelines/1") == true)
        #expect(clock.watch.state.gitlab?.askedAt == start)
        #expect(clock.watch.state.gitlab?.held == ["2-SUCCESS-2026-12-23T10:00:00Z": start + 911])
        serve([2], after: 1810)
        #expect(await clock.look().alert == nil)
        serve([2], after: 1812)
        #expect(await clock.look().alert?.link?.hasSuffix("/pipelines/2") == true)
    }

    @Test func onlyPipelinesWithStepsAreAnswered() async throws {
        let server = try TestServer { _ in .text(Self.answer([])) }
        let clock = Clock(server)
        await clock.look()
        let before = clock.watch.state.gitlab?.askedAt
        let missing = Self.pipeline(3, "SUCCESS").replacing(#""path":"/web/quiz/-/pipelines/3""#, with: #""path":null"#)
        let odd = Self.pipeline(4, "SUCCESS").replacing("Ci::Pipeline/4", with: "odd/4")
        let list = Self.answer([Self.pipeline(1, "SUCCESS"), Self.pipeline(2, "SUCCESS"), missing, odd, Self.pipeline(5, "SUCCESS")])
        server.answer { request in
            request.path.contains("recent") ? .text(list) : .text("""
            {"data":{"p0":null,"p1":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/2","status":"SUCCESS","jobs":{"nodes":[]}}},
            "p2":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/5","status":"SUCCESS","jobs":null}}},"errors":[{"message":"Timeout"}]}
            """)
        }
        #expect(await clock.look().alert?.title == "3 pipelines passed")
        #expect(clock.watch.state.gitlab?.askedAt == before)
        #expect(clock.watch.state.seenItems?.map { $0.prefix(1) }.sorted() == ["2", "3", "4"])
        #expect(clock.watch.state.gitlab?.held?.count == 2)
        server.answer { request in
            request.path.contains("recent") ? .text(list) : .text("""
            {"data":{"p0":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/1","status":"SUCCESS","jobs":{"nodes":[{"name":"deploy_prod","status":"FAILED"}]}}},
            "p1":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/5","status":"SUCCESS","jobs":{"nodes":[]}}}}}
            """)
        }
        #expect(await clock.look().alert?.title == "1 pipeline failed, 1 pipeline passed")
        #expect(await clock.look().alert == nil)
    }

    /// A server that means no good, or has gone mad.
    @Test func nothingItSaysCanDoHarm() async throws {
        let token = "glpat-secret-0123456789"
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server, token: token)
        await clock.look()
        // It sends the token back, in every place there is, also written in another way.
        for leak in [Self.answer([Self.pipeline(1, "SUCCESS", commit: "see \(token)")]), Self.answer([Self.pipeline(1, "FAILED", failed: [token])]), Self.answer([], todos: [Self.todo(1, "mentioned", body: token)]),
                     Self.answer([Self.pipeline(2, "SUCCESS", commit: "\\u0067lpat-secret-0123456789")]), Self.answer([Self.pipeline(3, "SUCCESS", finished: token)])] {
            server.answer { request in
                if leak.contains("SUCCESS"), let steps = Self.steps(request) { return steps }
                return .text(leak)
            }
            let (result, alert, _) = await clock.look()
            #expect(alert == nil || alert?.title == "Can’t check GitLab", "\(String(describing: alert))")
            if case .found = result { Issue.record("it was taken for an answer: \(leak)") }
        }
        for status in [200, 400, 401, 500] {
            server.answer { _ in .text(#"{"errors":[{"message":"Bad token \#(token)"}]}"#, status: status) }
            await clock.look()
        }
        let saved = String(decoding: try JSONEncoder().encode(clock.watch.state), as: UTF8.self)
        #expect(!saved.contains("secret"), "\(saved)")

        // Numbers no pipeline ever had
        let calm = Clock(server, token: token)
        server.answer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        await calm.look()
        for (i, odd) in ["1e30", "-5", "1e308", "0", "12.5"].enumerated() {
            server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(90 + i, "SUCCESS").replacingOccurrences(of: "\"duration\":252", with: "\"duration\":\(odd)")])) }
            #expect(await calm.look().alert?.title == "quiz: pipeline passed", "\(odd)")
        }
        #expect(WatchJudge.duration(.infinity) == "1 min" && WatchJudge.duration(-1e300) == "1 min" && WatchJudge.duration(1e300).hasSuffix("days") && WatchJudge.duration(.nan) == "1 min")
    }

    @Test func neverAsksInTheOpen() async throws {
        #expect(GitLab.isSafe("https://gitlab.com") && GitLab.isSafe("gitlab.com") && GitLab.isSafe("http://10.0.0.4") && GitLab.isSafe("http://localhost:8080"))
        #expect(!GitLab.isSafe("http://gitlab.com") && !GitLab.isSafe("http://10.example.com") && !GitLab.isSafe("ftp://gitlab.com") && !GitLab.isSafe(""))
        let result = await Checker(fetcher: Fetcher(silence: 1, total: 2)).check(.gitlab(server: "http://gitlab.example.invalid"), headers: ["PRIVATE-TOKEN": "x"])
        guard case .unreadable(let reason) = result else { Issue.record("\(result)"); return }
        #expect(reason.contains("https"))
        // Another server than the one it was meant for never sees it.
        let other = try TestServer { _ in .text("{}") }
        let server = try TestServer { _ in .redirect(to: other.url("/api/graphql")) }
        await Clock(server, token: "glpat-abc").look()
        #expect(other.requests.allSatisfy { $0.headers["private-token"] == nil }, "the token went to another server")
        #expect(!other.requests.isEmpty, "(the detour was taken)")
    }

    /// Out of the office, or the server is being updated: no reason to disturb anybody, and nothing is lost.
    @Test func anUnreachableServerIsNoNews() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        server.answer { _ in .text("Bad gateway", status: 502) }
        for _ in 0..<8 { #expect(await clock.look().alert == nil) }
        #expect(clock.watch.state.failures == 8 && clock.watch.state.problem == "The server had an error (HTTP 502)")
        let asked = clock.watch.state.gitlab?.askedAt
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(7, "SUCCESS")])) }
        #expect(await clock.look().alert?.title == "quiz: pipeline passed", "what finished meanwhile is said afterwards")
        #expect(clock.watch.state.failures == 0 && clock.watch.state.gitlab?.askedAt != asked)
    }

    @Test func somebodyElsesToken() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([Self.pipeline(1, "SUCCESS")])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        let asked = Mutex<[String]>([])
        server.answer { request in
            asked.withLock { $0.append(request.path) }
            return request.path.contains("recent") ? .text(Self.answer([Self.pipeline(50, "SUCCESS"), Self.pipeline(51, "FAILED")], user: "kim")) : .text(#"{"data":{"currentUser":{"username":"kim"}}}"#)
        }
        #expect(await clock.look().alert == nil, "their history is not news")
        #expect(clock.watch.state.gitlab?.account == "kim" && asked.withLock { $0.count } == 3 && asked.withLock { $0.last?.contains("kim") } == true, "and it is theirs that is asked for")
        server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(52, "SUCCESS")], user: "kim")) }
        #expect(await clock.look().alert != nil)
    }

    @Test func asksSparinglyAndSafely() throws {
        let now = Date(timeIntervalSince1970: 1_766_484_000)
        var memory = GitLabMemory(account: "x", askedAt: now.addingTimeInterval(-3600), projects: ["gid://gitlab/Project/12", "gid://gitlab/Project/1\") { evil }"])
        let question = GitLab.question(user: "a.b-c_1\") { evil } #", memory: memory, size: .usual, now: now)
        #expect(question.contains("username: \"a.b-c_1evil\"") && !question.contains("mutation") && question.contains("ids: [\"gid://gitlab/Project/12\"]"), "nothing can be smuggled in: \(question)")
        #expect(question.contains("updatedAfter: \"\(now.addingTimeInterval(-3600 - 900).formatted(.iso8601))\""), "a quarter of an hour before the last look: \(question)")
        memory.askedAt = now.addingTimeInterval(9999)
        #expect(GitLab.question(user: "x", memory: memory, size: .usual, now: now).contains(now.addingTimeInterval(-900).formatted(.iso8601)), "a clock that was wrong does no harm")
        #expect(GitLab.Size.fitting(memory, now: now) == .usual && GitLab.Size.fitting(nil, now: now) == .afterAWhile)
        memory.askedAt = now.addingTimeInterval(-8 * 3600)
        #expect(GitLab.Size.fitting(memory, now: now) == .afterAWhile, "after a night there is more to ask for")
        let address = try #require(GitLab.address("https://example.com/gitlab/", "{ a(b: \"c+d&e\") }"))
        #expect(address.hasPrefix("https://example.com/gitlab/api/graphql?query=") && address.contains("c%2Bd%26e"))
        #expect(GitLab.address("git.example.com", "{x}")?.hasPrefix("https://git.example.com/api/graphql?") == true && GitLab.address("", "{x}") == nil)
        let pipelines = (1...60).map { GitLabTests.pipeline($0, "SUCCESS", finished: "2026-12-23T10:00:\(String(format: "%02d", $0 % 60))Z") }
        guard case .success(let (content, isWhole)) = GitLab.read(Data(GitLabTests.answer(pipelines).utf8)) else { Issue.record("unreadable"); return }
        #expect(isWhole && GitLab.finding(content, server: "https://git.example.com:8443/x", memory: nil, isWhole: true, served: now).news?.first?.alert.link == "https://git.example.com:8443/web/quiz/-/pipelines/59", "links lead to the server itself")
    }

    @Test func manyInAnHourAreAllSaid() async throws {
        let server = try TestServer { $0.path.contains("recent") ? .text(Self.answer([])) : .text(#"{"data":{"currentUser":{"username":"sam"}}}"#) }
        let clock = Clock(server)
        await clock.look()
        for i in 1...20 {
            server.answer { Self.steps($0) ?? .text(Self.answer([Self.pipeline(100 + i, "SUCCESS")])) }
            clock.now -= 60
            #expect(await clock.look().alert?.silent == false, "\(i)")
        }
    }

    // MARK: Taking over glab's sign-in

    @Test func findsTheServersOfGlab() {
        let settings = """
        # comment
        git_protocol: ssh
        hosts:
            gitlab.com:
                api_protocol: https
                container_registry_domains: gitlab.com,gitlab.com:443,registry.gitlab.com
                token:
            git.example.com:
                use_keyring: "true"
                user: sam
            old.example.com:
                is_oauth2: "true"
            10.0.0.5:8080:
                token: x
        last_update_check_timestamp: 2026-12-23
            not.a.host:
        """
        #expect(GitLabTool.hosts(in: settings) == ["gitlab.com", "git.example.com", "10.0.0.5:8080"])
        #expect(GitLabTool.hosts(in: "") == [] && GitLabTool.hosts(in: "hosts:\n") == [] && GitLabTool.hosts(in: "no: hosts") == [])
    }

    @Test func neverRunsAServersNameAsACommand() async {
        for name in ["", "a b", "x'; touch /tmp/evil; '", "$(id)", "a\nb", "../x"] { #expect(await GitLabTool.token(for: name) == nil) }
    }

    @Test @MainActor func connectingIsAnEventLikeAnyOther() throws {
        let event = try #require(Inbox.parse(Data(#"{"type":"connect","title":"gitlab"}"#.utf8)))
        #expect(event.type == .connect && event.title == "gitlab")
        let place = try HomeTest(), store = try place.openStore()
        let (stored, alert) = store.receive(event)
        #expect(stored && alert == nil && store.ideas.isEmpty && store.issues.isEmpty && store.watches.isEmpty)
        #expect(store.receive(event).stored)
    }

    @Test @MainActor func survivesBeingSaved() throws {
        let place = try HomeTest(), store = try place.openStore()
        let id = try #require(store.addWatch(name: "GitLab", source: .gitlab(server: "https://git.example.com"), rule: .everything, every: 120))
        var state = WatchState()
        (state.gitlab, state.seenItems) = (GitLabMemory(account: "sam", askedAt: Date(timeIntervalSince1970: 1_766_484_000), projects: ["gid://gitlab/Project/1"], lastTodo: 7), ["1-SUCCESS-x"])
        store.record(id, state: state, draft: nil)
        try store.loadWatches()
        #expect(store.watches.first?.source == .gitlab(server: "https://git.example.com") && store.watches.first?.state == state)
        // Saved by a version that knew nothing of this.
        let old = try JSONDecoder().decode(WatchState.self, from: Data(#"{"failures":0,"problemReported":false,"recentAlerts":[]}"#.utf8))
        #expect(old.gitlab == nil)
    }
}

extension GitLabTests {
    /// Two steps by hand, one after the other. The first has been done, and the second waits.
    @Test func theSecondStepByHand() async throws {
        let server = try TestServer { _ in .text(GitLabTests.answer([])) }, clock = Clock(server)
        await clock.look()
        func job(_ name: String, _ status: String) -> String { #"{"name":"\#(name)","status":"\#(status)","stage":{"name":"x"},"manualJob":true,"allowFailure":false}"# }
        func serve(_ status: String, _ jobs: String...) {
            let list = jobs.joined(separator: ",")
            server.answer { request in
                request.path.contains("recent") ? .text(GitLabTests.answer([GitLabTests.pipeline(7, status, finished: nil)]))
                    : .text(#"{"data":{"p0":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/7","status":"\#(status)","jobs":{"nodes":[\#(list)]}}}}}"#)
            }
        }
        serve("MANUAL", job("deploy_staging", "MANUAL"), job("deploy_prod", "CREATED"))
        #expect(await clock.look().alert?.title == "quiz: deploy_staging waits to be started")
        serve("RUNNING", job("deploy_staging", "RUNNING"), job("deploy_prod", "CREATED"))
        #expect(await clock.look().alert == nil)
        serve("MANUAL", job("deploy_staging", "SUCCESS"), job("deploy_prod", "MANUAL"))
        let alert = await clock.look().alert
        #expect(alert?.level == .info && alert?.title.contains("deploy_prod") == true && alert?.title.contains("staging") == true)
        #expect(await clock.look().alert == nil)
        // As it is told when this is the first that is seen of it.
        let fresh = Clock(server)
        server.answer { _ in .text(GitLabTests.answer([])) }
        await fresh.look()
        serve("MANUAL", job("deploy_staging", "SUCCESS"), job("deploy_prod", "MANUAL"))
        let whole = await fresh.look().alert
        let text = "\(whole?.title ?? "") \(whole?.details.map(\.value) ?? [])"
        #expect(text.contains("deploy_prod"), "nor that production waits: \(String(describing: whole))")
    }

    @Test func theBiggerQuestionFails() async throws {
        let server = try TestServer { _ in .text(GitLabTests.answer([])) }, clock = Clock(server)
        await clock.look()
        server.answer { request in
            guard request.path.contains("recent") else { return .text(#"{"data":{}}"#) }
            return request.path.removingPercentEncoding?.contains(#""latest_activity_desc", first: 100"#) == true ? .text("", status: 500) : .text(GitLabTests.answer([GitLabTests.pipeline(7, "FAILED")], more: true))
        }
        let before = clock.watch.state.gitlab?.askedAt
        let look = await clock.look()
        #expect(clock.watch.state.gitlab?.askedAt == before)
        #expect(look.alert?.title == "quiz: pipeline failed", "what the first answer said is thrown away: \(look.result)")
    }

    @Test func oneBadNoteCostsOneRequest() {
        let ids = ["gid://gitlab/MergeRequest/1", "gid://gitlab/MergeRequest/2"]
        func note(_ id: Int, _ author: String) -> String { #"{"id":"gid://gitlab/Note/\#(id)","system":false,"createdAt":"2026-01-02T10:00:00Z","url":null,"body":"Hello","author":\#(author)}"# }
        func item(_ i: Int, _ note: String) -> String { #""m\#(i)":{"id":"\#(ids[i])","notes":{"nodes":[\#(note)]}}"# }
        let body = #"{"data":{\#(item(0, note(5, #"{"username":"ravi","name":"Ravi"}"#))),\#(item(1, note(6, "null")))}}"#
        #expect(GitLab.comments(Data(body.utf8), for: ids, user: "sam").keys.sorted() == [ids[0]])
    }

    @Test func aProblemOnOneAlias() {
        let good = TalkTests.notes("https://git.example.com")
        let body = good.replacing(#"{"data":"#, with: #"{"errors":[{"path":["m1","notes",0]}],"data":"#)
        let ids = ["gid://gitlab/MergeRequest/7", "gid://gitlab/MergeRequest/8"]
        #expect(GitLab.comments(Data(body.utf8), for: ids, user: "sam").keys.sorted() == [ids[0]])
    }

    @Test func oneReportFillsTheBatch() async throws {
        let body = TalkTests.answer([TalkTests.merge(), TalkTests.merge(8)])
        let server = try TestServer { _ in .text(body, headers: ["Date": "Tue, 23 Dec 2025 12:00:00 GMT"]) }
        let clock = Clock(server)
        await clock.look()
        let good = TalkTests.notes(server.url("")), large = String(repeating: "a", count: Fetcher.maxBytes + 1)
        server.answer { request in
            guard request.path.contains("ONLY_COMMENTS") else { return .text(body) }
            return .text(request.path.removingPercentEncoding?.contains("MergeRequest/8") == true ? large : good)
        }
        #expect(await clock.look().alert?.title.contains("Ravi") == true)
        #expect(clock.watch.state.gitlab?.waiting == ["gid://gitlab/MergeRequest/8"])
    }

    @Test func sharedDatesAndEscapedTokens() {
        #expect(Forge.date("2026-01-05T09:00:00.123Z") != nil)
        #expect(Forge.date("300000-01-01T00:00:00Z") == nil)
        #expect(Forge.contains("a-secret", inJSON: ["link": ["a%2Dsecret"]]))
        var finding = Finding(value: "")
        finding.gitlab = GitLabMemory(account: "a%2Dsecret")
        #expect(GitLab.gives(away: "a-secret", finding))
    }

    @Test func aWaitOnTheSecondQuestion() async throws {
        let server = try TestServer { _ in .text(Self.answer([])) }, clock = Clock(server)
        await clock.look()
        let before = server.requests.count
        server.answer { request in
            request.path.contains("recent") ? .text(Self.answer([Self.pipeline(1, "SUCCESS")]))
                : .text("", status: 429, headers: ["Retry-After": "3600"])
        }
        let look = await clock.look()
        #expect(look.alert == nil && look.delay == 3600 && server.requests.count == before + 2)
    }

    @Test func anUnansweredFirstLookStaysQuiet() async throws {
        let reply = Self.answer([Self.pipeline(7, "MANUAL", finished: nil)])
        let server = try TestServer { request in
            if request.path.contains("recent") { return .text(reply) }
            if request.path.contains("currentUser") { return .text(Self.answer([])) }
            return .text("", status: 500)
        }
        let clock = Clock(server)
        #expect(await clock.look().alert == nil)
        server.answer { request in
            request.path.contains("recent") ? .text(reply)
                : .text(#"{"data":{"p0":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/7","status":"MANUAL","jobs":{"nodes":[{"name":"deploy_prod","status":"MANUAL"}]}}}}}"#)
        }
        #expect(await clock.look().alert == nil)
        #expect(clock.watch.state.waitingSteps?.count == 1)
    }

    @Test func knownManualJobsDoNotHoldBackTheNextLook() throws {
        let start = Date(timeIntervalSince1970: 1_766_484_000)
        let list = (1...21).map { GitLabTests.pipeline($0, "MANUAL") }
        let content = try GitLab.read(Data(GitLabTests.answer(list).utf8)).get().content
        let known = (1...21).map { "\($0)-MANUAL-2026-12-23T10:00:00Z" }
        var memory = GitLabMemory(account: "sam", askedAt: start)
        for look in 1...30 {
            let pending = GitLab.pending(content, known: known, server: "https://git.example.com"), asked = pending.prefix(GitLab.perLook).map(\.id)
            let steps = Dictionary(uniqueKeysWithValues: asked.map { ($0, Pin.Pipeline(id: $0, status: "MANUAL", jobs: .init(nodes: []))) })
            let finding = GitLab.finding(content, server: "https://git.example.com", memory: memory, isWhole: true, served: start + Double(look) * 300, pending: Set(pending.filter { !$0.known }.map(\.id)), asked: Set(asked), steps: steps)
            memory = try #require(finding.gitlab)
        }
        #expect(memory.askedAt == start + 30 * 300 && memory.held == nil)
    }

    @Test func approvalAndRequestedChangesArriveOnce() throws {
        let root = "https://git.example.com", start = Date(timeIntervalSince1970: 1_766_484_000)
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: root), rule: .everything)
        watch.state.seenItems = []
        watch.state.gitlab = GitLabMemory(account: "sam", askedAt: start, talks: ["https://git.example.com:443/web/quiz/-/merge_requests/7": Talk(seenThrough: start)])
        let approval = #"{"username":"asha","name":"Asha"}"#
        func look(_ approvals: String, _ todos: [String]) throws -> String? {
            let text = TalkTests.answer([TalkTests.merge(approvals: approvals)], todos: todos)
            let content = try GitLab.read(Data(text.utf8)).get().content
            let finding = GitLab.finding(content, server: root, memory: watch.state.gitlab, isWhole: true, served: start + 60)
            let (state, alert) = WatchJudge.judge(watch, .found(finding), now: start + 60)
            watch.state = state
            return alert?.title
        }
        let todo = Self.todo(9, "review_approved"), changes = Self.todo(10, "review_changes_requested")
        #expect(try look(approval, [todo]) == "Asha approved “Keep the timer”")
        #expect(try look(approval, [todo, changes]) == "Asha asks for changes")
        #expect(try look(approval, [todo, changes]) == nil)
        #expect(try look("", []) == nil)
        let early = Self.todo(11, "review_approved").replacingOccurrences(of: #""name":"Asha""#, with: approval.dropFirst().dropLast().description)
        #expect(try look("", [early]) == "Asha approved “Keep the timer”")
        #expect(try look(approval, []) == nil)
        #expect(try look(approval, [Self.todo(12, "review_approved")]) == nil)
    }

    @Test(arguments: [false, true]) func approvalInHalfAnAnswer(_ another: Bool) throws {
        let root = "https://git.example.com", start = Date(timeIntervalSince1970: 1_766_484_000)
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: root), rule: .everything)
        watch.state.seenItems = []
        watch.state.gitlab = GitLabMemory(account: "sam", askedAt: start, talks: ["https://git.example.com:443/web/quiz/-/merge_requests/7": Talk(seenThrough: start)])
        let todos = (another ? [Self.todo(10, "assigned")] : []) + [Self.todo(9, "review_approved")]
        let text = TalkTests.answer([TalkTests.merge(approvals: #"{"username":"asha","name":"Asha"}"#)], todos: todos)
        let content = try GitLab.read(Data(text.utf8)).get().content
        var said = [String]()
        for (i, whole) in [false, false, true, true].enumerated() {
            let now = start + 60 + Double(i) * 120
            let finding = GitLab.finding(content, server: root, memory: watch.state.gitlab, isWhole: whole, served: now)
            let (state, alert) = WatchJudge.judge(watch, .found(finding), now: now)
            watch.state = state
            if let alert { said.append(alert.title) }
            if !whole {
                #expect((state.gitlab?.lastTodo ?? 9) < 9)
                #expect(state.seenItems == (another ? ["todo-10"] : []))
            }
        }
        #expect(said == (another ? ["Asha assigned you a merge request"] : []) + ["Asha approved “Keep the timer”"])
        #expect(watch.state.gitlab?.lastTodo == (another ? 10 : 9))
    }

    /// The parent's updatedAt never changes, even when its child finishes days later.
    @Test(arguments: [4, 25, 3 * 24 * 60]) func manualChildStartedLater(_ minutes: Int) async throws {
        let start = Date(timeIntervalSince1970: 1_766_484_000), end = start + 30
        let server = try TestServer { _ in .text(Self.answer([]), headers: ["Date": Self.header(start)]) }
        let clock = Clock(server)
        await clock.look()
        let parent = Self.pipeline(7, "SUCCESS", finished: end.formatted(.iso8601))
        func look(_ minute: Int, _ child: String) async throws -> AlertDraft? {
            let now = end + Double(minute * 60)
            let after = try #require(clock.watch.state.gitlab?.askedAt) - GitLab.overlap
            server.answer { request in
                if request.path.contains("recent") {
                    #expect(request.path.removingPercentEncoding?.contains(after.formatted(.iso8601)) == true)
                    return .text(Self.answer(after <= end ? [parent] : []), headers: ["Date": Self.header(now)])
                }
                #expect(request.path.removingPercentEncoding?.contains(#"project(fullPath: "web/quiz")"#) == true)
                if child.isEmpty { return .text("", status: 503) }
                let steps = parent.replacing(#""nodes":[]"#, with: #""nodes":[{"name":"deploy-prod","status":"SUCCESS","kind":"BRIDGE","downstreamPipeline":{"status":"\#(child)"}}]"#)
                return .text(#"{"data":{"p0":{"pipeline":\#(steps)}}}"#)
            }
            return await clock.look().alert
        }
        #expect(try await look(1, "MANUAL")?.title == "quiz: deploy-prod waits to be started")
        if minutes > 15 { #expect(try await look(18, "MANUAL") == nil) }
        #expect(try await look(minutes, "RUNNING") == nil)
        #expect(try await look(minutes + 1, "") == nil)
        let result = try await look(minutes + 5, minutes == 25 ? "SUCCESS" : "FAILED")
        #expect(result?.title == (minutes == 25 ? "quiz: deployed to production" : "quiz: deploy to production failed"))
        #expect(result?.body == "Fix the timer" && result?.link?.hasSuffix("/web/quiz/-/pipelines/7") == true)
        let before = server.requests.count
        #expect(try await look(minutes + 30, "FAILED") == nil)
        #expect(server.requests.count == before + 1)
    }

    @Test(arguments: ["RUNNING", "SCHEDULED"]) func aChildOutlivesTheHour(_ status: String) async throws {
        let start = Date(timeIntervalSince1970: 1_766_484_000)
        let server = try TestServer { _ in .text(Self.answer([]), headers: ["Date": Self.header(start)]) }
        let clock = Clock(server)
        await clock.look()
        let parent = Self.pipeline(7, "SUCCESS", finished: start.formatted(.iso8601))
        func serve(_ seconds: Double, _ child: String) {
            server.answer { request in
                if request.path.contains("recent") {
                    return .text(Self.answer(seconds <= GitLab.followUp ? [parent] : []), headers: ["Date": Self.header(start + seconds)])
                }
                let steps = parent.replacing(#""nodes":[]"#, with: #""nodes":[{"name":"deploy-prod","status":"SUCCESS","kind":"BRIDGE","downstreamPipeline":{"status":"\#(child)"}}]"#)
                return .text(#"{"data":{"p0":{"pipeline":\#(steps)}}}"#)
            }
        }
        serve(60, status)
        #expect(await clock.look().alert == nil)
        serve(GitLab.followUp, status)
        let first = await clock.look().alert
        #expect(first?.title == (status == "RUNNING" ? "quiz: pipeline passed, still deploying to production" : "quiz: deploy-prod is scheduled"))
        serve(GitLab.followUp + 120, "RUNNING")
        #expect(await clock.look().alert == nil)
        serve(GitLab.followUp + 240, "FAILED")
        #expect(await clock.look().alert?.title == "quiz: deploy to production failed")
        #expect(await clock.look().alert == nil)
    }

    @Test func rememberedParentsHaveLimits() async throws {
        let start = Date(timeIntervalSince1970: 1_766_484_000)
        let server = try TestServer { _ in .text(Self.answer([]), headers: ["Date": Self.header(start)]) }
        let clock = Clock(server)
        await clock.look()
        func serve(_ time: Date, _ ids: [Int], deleted: Bool = false) {
            server.answer { request in
                if request.path.contains("recent") {
                    return .text(Self.answer(ids.map { Self.pipeline($0, "SUCCESS", finished: (start + Double($0)).formatted(.iso8601)) }), headers: ["Date": Self.header(time)])
                }
                let matches = (request.path.removingPercentEncoding ?? "").matches(of: /Ci::Pipeline\/(\d+)/)
                #expect(matches.count <= GitLab.stepsPerQuestion)
                let parts = matches.enumerated().map { i, match in
                    if deleted { return #""p\#(i)":{"pipeline":null}"# }
                    return #""p\#(i)":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/\#(match.1)","status":"SUCCESS","jobs":{"nodes":[{"name":"deploy-prod","kind":"BRIDGE","status":"SUCCESS","downstreamPipeline":{"status":"MANUAL"}}]}}}"#
                }
                return .text("{\"data\":{\(parts.joined(separator: ","))}}")
            }
        }
        serve(start + 60, [1])
        await clock.look()
        serve(start + 180, Array(2...11))
        await clock.look()
        func asked() async -> [String] {
            let before = server.requests.count
            _ = await clock.look()
            return server.requests.dropFirst(before).flatMap { request in
                (request.path.removingPercentEncoding ?? "").matches(of: /Ci::Pipeline\/(\d+)/).map { String($0.1) }
            }
        }
        serve(start + 2000, [])
        let kept = await asked()
        #expect(kept.count == 10 && !kept.contains("1"))
        serve(start + 2100, Array(12...31))
        let newest = await asked()
        #expect(newest.count == GitLab.perLook && newest.allSatisfy { (Int($0) ?? 0) >= 12 })
        serve(start + 8 * 86400, [])
        #expect(await asked().isEmpty)
        serve(start + 8 * 86400 + 120, [32])
        await clock.look()
        serve(start + 8 * 86400 + 240, [], deleted: true)
        #expect(await asked() == ["32"])
        #expect(await asked().isEmpty)
    }

    @Test func savedParents() throws {
        let old = #"{"account":"sam","projects":[],"lastTodo":7}"#
        var memory = try JSONDecoder().decode(GitLabMemory.self, from: Data(old.utf8))
        #expect(memory.parents == nil && memory.lastTodo == 7)
        let id = "gid://gitlab/Ci::Pipeline/7", start = Date(timeIntervalSince1970: 1_766_484_000)
        memory.parents = [.init(id: id, project: "web/quiz", name: "Questions", since: start)]
        #expect(try JSONDecoder().decode(GitLabMemory.self, from: JSONEncoder().encode(memory)) == memory)
        var finding = Finding(value: "")
        finding.gitlab = memory
        for field in [id, "web/quiz", "Questions"] { #expect(GitLab.gives(away: field, finding)) }
        for text in [#"{"data":{}}"#, #"{"data":{"p0":{}}}"#, #"{"data":{"p0":{"pipeline":null}},"errors":[{}]}"#] {
            var deleted = Set<String>()
            _ = GitLab.steps(Data(text.utf8), for: [(id, "web/quiz", true)], deleted: &deleted)
            #expect(deleted.isEmpty)
        }
        var deleted = Set<String>()
        let partial = #"{"data":{"p0":{"pipeline":{"id":"\#(id)","status":"SUCCESS","jobs":{"nodes":[]}}}},"errors":[{"path":["p0","pipeline","jobs"]}]}"#
        let steps = GitLab.steps(Data(partial.utf8), for: [(id, "web/quiz", true)], deleted: &deleted)
        #expect(steps?[id] == nil && deleted.isEmpty)
    }
}
