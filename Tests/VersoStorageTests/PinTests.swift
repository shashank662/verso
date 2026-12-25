import Foundation
import Testing
@testable import VersoCore

@Suite("Pinned pipelines")
struct PinTests {
    private func step(_ name: String, _ status: String = "SUCCESS", _ stage: String = "", manual: Bool = false, optional: Bool = false) -> Pin.Job {
        Pin.Job(name: name, status: status, stage: .init(name: stage), manualJob: manual, allowFailure: manual || optional,
                startedAt: "2026-12-23T10:00:00Z", finishedAt: "2026-12-23T10:01:00Z")
    }
    private func verdict(_ jobs: [Pin.Job], _ status: String = "SUCCESS") -> Pin.State {
        Pin.judge(.init(status: status, createdAt: "2026-12-23T09:00:00Z", jobs: .init(nodes: jobs)))
    }

    @Test func deployments() {
        func check(_ jobs: [Pin.Job], _ status: String, _ word: String, _ mark: Pin.State.Mark, _ place: String = "", _ note: String = "") {
            let result = verdict(jobs, status)
            #expect(result.word == word && result.mark == mark && result.place == place && result.note == note, "\(jobs.map(\.name)): \(result)")
        }
        check([step("staging_deploy", "SUCCESS", "staging_deploy", manual: true), step("staging_build", "SUCCESS", "staging_build", manual: true)], "SUCCESS", "Deployed", .good, "staging")
        check([step("pre-prod_deploy", "MANUAL", "staging", manual: true), step("qa-build", "FAILED", "build", manual: true)], "SUCCESS", "Not deployed", .bad, "pre-prod", "qa-build failed")
        check([step("pre-prod_deploy", "CREATED", "staging"), step("qa-build", "RUNNING", "build")], "RUNNING", "Building", .going, "pre-prod", "qa-build is running")
        check([step("pre-prod_deploy", "FAILED", "staging"), step("qa-build")], "FAILED", "Deploy failed", .bad, "pre-prod", "pre-prod_deploy failed")
        check([step("staging_build", "SUCCESS", "staging_build")], "SUCCESS", "Deployed", .good, "staging", "staging_build passed")
        check([step("deploy_staging", "SUCCESS", "staging_deploy", manual: true)], "SUCCESS", "Deployed", .good, "staging")
        check([step("build", "SUCCESS", "production", manual: true), step("build-staging", "MANUAL", "staging", manual: true), step("test")], "SUCCESS", "Deployed", .good, "production", "build passed")
        check([step("production", "SUCCESS", "production", manual: true), step("staging_deploy", "MANUAL", "staging", manual: true), step("build")], "SUCCESS", "Deployed", .good, "production", "staging_deploy waits to be started")
        check([step("pre-prod-deploy", "FAILED", "deploy", manual: true), step("pre-prod-build", "SUCCESS", "build", manual: true), step("test")], "SUCCESS", "Deploy failed", .bad, "pre-prod", "pre-prod-deploy failed")
        check([step("production-deploy", "SKIPPED", "deploy", manual: true), step("production-build", "MANUAL", "build", manual: true)], "SKIPPED", "Not deployed yet", .waiting, "production", "production-build waits to be started")
        check([step("pre-prod_deploy", "SKIPPED", "staging", manual: true), step("build", "FAILED", "build")], "FAILED", "Not deployed", .bad, "pre-prod", "build failed")
        check([step("pull-requests", "SUCCESS", "pr-lint")], "SUCCESS", "Passed", .good, "", "No deploy step in it")
        check([step("build-react-job", "SUCCESS", "build_check"), step("validate", "FAILED", "build_check")], "FAILED", "Failed", .bad, "", "validate failed")
        check([step("deploy-dev"), step("deploy-qa"), step("deploy-staging", "MANUAL", manual: true), step("deploy-prod", "MANUAL", manual: true)], "SUCCESS", "Deployed", .good, "dev and QA", "deploy-staging waits to be started")
        check([step("e2e-staging", "SUCCESS", "test")], "SUCCESS", "Passed", .good, "", "No deploy step in it")
        check([step("lint", "FAILED", optional: true), step("deploy", "MANUAL", manual: true)], "SUCCESS", "Not deployed yet", .waiting, "", "deploy waits to be started")
        check([step("upload-release-candidate", manual: true), step("build-release-candidate", manual: true)], "SUCCESS", "Deployed", .good)
        check([step("deploy_prod", "CANCELED"), step("build_prod")], "CANCELED", "Not deployed", .none, "production", "It was cancelled")
        check([step("deploy_staging"), step("production_build", "FAILED", manual: true)], "SUCCESS", "Partly deployed", .bad, "staging", "production_build failed")
        check([step("deploy_prod"), step("production_build", "FAILED", optional: true)], "SUCCESS", "Deployed", .good, "production")
        check([step("deploy_prod_eu"), step("deploy_prod_us", "FAILED")], "SUCCESS", "Partly deployed", .bad, "production", "deploy_prod_us failed")
        // It is out there, but something after it has gone wrong.
        check([step("deploy_prod"), step("smoke-test", "FAILED")], "FAILED", "Deployed", .good, "production", "smoke-test failed")
        check([step("deploy_prod"), step("sonar", "FAILED", optional: true)], "SUCCESS", "Deployed", .good, "production")
    }

    @Test func names() {
        for (job, place) in ["pre_prod": "pre-prod", "preProd": "pre-prod", "nonprod-deploy": "non-prod", "nonProd": "non-prod", "prod2": "production", "deployPRD": "production", "deployLive": "production", "deployQA2": "QA", "deployUat": "UAT", "stg": "staging", "stage": "staging", "development": "dev"] {
            #expect(verdict([step(job)]).place == place, "\(job)")
        }
        for place in ["sandbox", "preview", "review", "canary", "beta", "demo"] { #expect(verdict([step(place)]).place == place) }
        for name in ["reproduce", "delivery", "not-prod", "product", "shipment", "rebuild", "undeployProd"] { #expect(verdict([step(name)]).word == "Passed") }
        for word in "test tests e2e lint check validate verify scan audit smoke sanity regression coverage notify cleanup stop undeploy teardown plan".split(separator: " ") {
            #expect(verdict([step("deploy-\(word)-prod")]).word == "Passed")
            #expect(verdict([step("prod", "SUCCESS", "\(word)")]).word == "Passed")
            #expect(verdict([step("deployment", "SUCCESS", "\(word)")]).word == "Deployed")
        }
        for word in ["release", "publish", "rollout", "promote", "ship", "upload", "pages"] {
            #expect(verdict([step(word)]).word == "Deployed")
            #expect(verdict([step(word), step("deploy", "SKIPPED")]).word == "Not deployed")
        }
        for word in ["build", "compile", "package", "image", "docker", "prepare"] {
            #expect(verdict([step("qa-" + word), step("staging", "MANUAL")]).mark == .waiting)
        }
    }

    @Test func states() {
        for active in ["PENDING", "RUNNING", "PREPARING", "WAITING_FOR_RESOURCE", "WAITING_FOR_CALLBACK", "CANCELING"] {
            let state = verdict([step("deploy", "FAILED"), step("deploy2", active)])
            #expect(state.word == "Deploying" && state.since?.formatted(.iso8601) == "2026-12-23T10:00:00Z")
            #expect(verdict([step("test", active)], active).word == "Running")
        }
        #expect(verdict([step("test", "FAILED", manual: true)]).word == "Failed")
        #expect(verdict([step("deploy-prod", "MANUAL"), step("qa-test", "FAILED")]).mark == .waiting)
        #expect(verdict([step("deploy", "FAILED")]).since?.formatted(.iso8601) == "2026-12-23T10:01:00Z")
        #expect(verdict([step("deploy")], "NOT_KNOWN").word == "Not known")
        #expect(verdict([step("deploy", "FUTURE")]).mark == .none)
        #expect(verdict([step("deploy", "SKIPPED")]).note == "It was skipped")
        // More jobs than GitLab hands out at once: nothing is claimed about the ones out of sight.
        for (status, word, mark) in [("SUCCESS", "Passed", Pin.State.Mark.none), ("FAILED", "Failed", .bad), ("RUNNING", "Running", .going)] {
            let state = Pin.judge(.init(status: status, jobs: .init(nodes: [step("deploy")], pageInfo: .init(hasNextPage: true))))
            #expect(state.word == word && state.mark == mark && state.note.hasPrefix("It has too many jobs"))
        }
        for (status, word) in ["CANCELED": "Cancelled", "SKIPPED": "Skipped", "MANUAL": "Waiting", "FAILED": "Failed"] { #expect(verdict([], status).word == word) }
    }

    @Test func links() throws {
        let server = "https://code.example.com:8443/git/", project = "tools/team/quiz"
        func link(_ tail: String) throws -> Pin.Link { try Pin.link(server + project + "/-/" + tail, server: server) }
        for tail in ["tree/feat/x/", "tree/feat%2Fx", "commits/feat/x", "pipelines?ref=feat%2Fx"] { #expect(try link(tail).pin.ref == "feat/x") }
        #expect(try link("jobs/12").lookup?.contains("Ci::Build/12") == true)
        #expect(try link("pipelines/12/").lookup?.contains("Ci::Pipeline/12") == true)
        let pin = try Pin.link(server + project + "/", server: server).pin
        #expect(pin.project == project && pin.ref == nil)
        #expect(pin.destination("/git/tools/quiz")?.absoluteString == "https://code.example.com:8443/git/tools/quiz")
        for path in ["https://away.example.org", "//evil.com", "/\\evil.com", "no", "/a\nb"] { #expect(pin.destination(path) == nil) }
        for url in ["nonsense", server + "bad", server + "a/b/-/jobs/abc", server + "a/b/-/tree/", "https://code.example.com/git/a/b", "https://code.example.com:8443/git2/a/b"] {
            #expect(throws: Pin.Problem.self) { try Pin.link(url, server: server) }
        }
        for path in ["quiz", "oops/../x", "a/b\"x", "/a/b", "a//b", "a/b/"] { #expect(!Pin(server: server, project: path).isValid) }
        let branches = pin.choices(["release-23", "refs/merge-requests/7/head", "release-22", "main", "main"])
        #expect(branches.map(\.ref) == ["release-*", "release-23", "release-22", "main", nil])
        // What is built most often comes first. Numbers of tickets make no family.
        #expect(pin.choices(["feat/AB-12-x", "v1.2", "staging", "feat/AB-13-y", "staging", "v1.1", "staging", "v1.0"]).map(\.ref) == ["v*", "v1.2", "v1.1", "v1.0", "staging", "feat/AB-12-x", "feat/AB-13-y", nil])
        #expect(pin.choices(["a", "b", "b", "c", "c", "c"], most: 2).map(\.ref) == ["c", "b", nil])
        let pattern = Pin(server: server, project: project, ref: "v*.*-rc")
        #expect(pattern.matches("v1.2-rc") && !pattern.matches("v12-rc") && !pattern.matches("v1.2-rc2"))
    }

    @Test func settings() throws {
        let pins = (0...8).map { Pin(server: "https://git.example.com", project: "docs/site", ref: "v\($0)") }
        let json = try pins.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let saved = "[" + json.joined(separator: ",null,42,{},") + "]"
        #expect(Pin.saved(saved) == Array(pins.prefix(8)))
        #expect(Pin.saved("[").isEmpty)
    }

    private func source(_ server: String, tokenAt address: String? = nil) -> Pin.Source {
        let secrets = MemorySecrets(), watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: server), rule: .everything, headerVersion: 1)
        secrets.set(["PRIVATE-TOKEN": "secret-pin"], for: 1, at: address ?? server)
        return Pin.Source(watch, secrets: secrets) { try await Self.fetcher.get($0, headers: $1) }
    }
    private static let fetcher = Fetcher()
    private static let empty = #"{"name":"quiz","pipelines":{"nodes":[]}}"#
    private static func pipeline(_ title: String = "New timer", path: String = "/a/b", ref: String = "main") -> String {
        #"{"id":"gid://gitlab/Ci::Pipeline/9","ref":"\#(ref)","commit":{"title":"\#(title)"},"status":"SUCCESS","jobs":{"nodes":[{"name":"deploy_prod","status":"SUCCESS"}]},"path":"\#(path)"}"#
    }

    @Test func triggerJobsFollowTheirPipeline() async throws {
        let server = try TestServer { _ in .text("") }
        let pin = Pin(server: server.url(), project: "web/quiz", ref: "main")
        for (status, expected) in [("FAILED", "Deploy failed"), ("RUNNING", "Deploying"), ("SUCCESS", "Deployed"), ("MANUAL", "Not deployed yet"), ("", "Passed")] {
            let downstream = status.isEmpty ? "null" : #"{"status":"\#(status)"}"#
            let pipeline = Self.pipeline().replacingOccurrences(of: #""name":"deploy_prod""#, with: #""name":"deploy_prod","kind":"BRIDGE","downstreamPipeline":\#(downstream)"#)
            server.answer { _ in .text(#"{"data":{"p0":{"name":"quiz","pipelines":{"nodes":[\#(pipeline)]}}}}"#) }
            let state = try #require(try await source(pin.server).look([pin])[pin]?.get())
            #expect(state.word == expected)
            if status.isEmpty { #expect(state.mark != .good && state.note.contains("deploy_prod started a pipeline")) }
        }
    }

    @Test func aHiddenTriggerDoesNotCountBesideAFailure() {
        var trigger = step("deploy-prod")
        trigger.kind = "BRIDGE"
        let state = verdict([trigger, step("test", "FAILED")])
        #expect(state.word == "Not deployed" && state.mark == .bad)
    }

    private func trigger(_ name: String, _ child: String? = nil) -> Pin.Job {
        var job = step(name)
        (job.kind, job.downstreamPipeline) = ("BRIDGE", child.map { .init(status: $0) })
        return job
    }

    @Test func aTriggerSpeaksOnlyForWhatItStarted() {
        let unseen = "started a pipeline Verso can’t see"
        for (jobs, word, mark, note) in [
            ([step("deploy-prod"), trigger("trigger-e2e")], "Deployed", Pin.State.Mark.good, ""),
            ([step("deploy-prod"), trigger("trigger-e2e", "RUNNING")], "Deployed", .good, ""),
            ([step("deploy-prod"), trigger("downstream")], "Deployed", .good, ""),
            ([step("deploy-web-prod"), trigger("deploy-api-prod")], "Passed", .none, "deploy-api-prod " + unseen),
            ([step("build-prod"), trigger("downstream")], "Passed", .none, "downstream " + unseen),
            ([step("test"), trigger("downstream")], "Passed", .none, "downstream " + unseen),
            ([trigger("trigger-deploy-prod", "SUCCESS")], "Deployed", .good, ""),
            ([trigger("trigger-deploy-prod", "FAILED")], "Deploy failed", .bad, "trigger-deploy-prod failed"),
            ([trigger("trigger-deploy-prod", "CREATED")], "Deploying", .going, ""),
            ([trigger("deploy-prod", "SCHEDULED")], "Not deployed yet", .waiting, "deploy-prod is scheduled"),
            ([step("deploy-prod"), trigger("warm-up-prod", "RUNNING")], "Deploying", .going, "warm-up-prod is running"),
        ] {
            let state = verdict(jobs)
            #expect(state.word == word && state.mark == mark && state.note == note, "\(jobs.map(\.name)): \(state)")
        }
        // A deployment stays one when an unrelated step fails after it, whatever else was started.
        let after = verdict([step("deploy-prod"), trigger("downstream"), step("e2e", "FAILED")], "FAILED")
        #expect(after.word == "Deployed" && after.note == "e2e failed")
    }

    @Test func anOldGitLabNeverCallsAFailureADeployment() {
        func old(_ jobs: [Pin.Job], _ status: String) -> Pin.State { Pin.judge(.init(status: status, jobs: .init(nodes: jobs)), legacy: true) }
        let passed = old([step("deploy-prod")], "SUCCESS"), failed = old([step("deploy-prod"), step("e2e", "FAILED")], "FAILED")
        #expect(passed.word == "Passed" && passed.mark == .none && passed.note == "This GitLab can’t confirm the deployment")
        #expect(failed.word == "Failed" && failed.mark == .bad && failed.note == "e2e failed")
        #expect(old([step("deploy-prod", "FAILED")], "FAILED").word == "Deploy failed")
    }

    @Test func olderGitLabIsAskedOnlyOnceAboutTriggers() async throws {
        let server = try TestServer { request in
            if request.path.contains("downstreamPipeline") {
                return .text(#"{"errors":[{"message":"Field 'downstreamPipeline' doesn't exist on type 'CiJob'","extensions":{"code":"undefinedField","fieldName":"downstreamPipeline"}}]}"#)
            }
            return .text(#"{"data":{"p0":{"name":"quiz","pipelines":{"nodes":[\#(Self.pipeline())]}}}}"#)
        }
        let pin = Pin(server: server.url(), project: "web/quiz", ref: "main")
        for _ in 1...2 {
            let state = try #require(try await source(pin.server).look([pin])[pin]?.get())
            #expect(state.word == "Passed" && state.mark != .good)
        }
        #expect(server.requests.map { $0.path.contains("downstreamPipeline") } == [true, false, false])
    }

    @Test func batching() async throws {
        let server = try TestServer { _ in
            var reply = TestServer.Reply.text(#"{"data":{ "p0":\#(Self.empty),"p1":\#(Self.empty),"p2":\#(Self.empty),"p3":\#(Self.empty) }}"#)
            reply.pause = 0.12
            return reply
        }
        let root = server.url("/git/"), pins = (0..<8).map { Pin(server: root, project: "web/quiz\($0)", ref: #"a"+\b"#) }
        let answers = await source(root).look(pins)
        #expect(answers.count == 8 && server.requests.count == 4 && server.peak <= 4)
        for request in server.requests {
            let path = try #require(request.path.removingPercentEncoding)
            #expect(path.contains("kind downstreamPipeline { status }"))
            #expect(path.hasPrefix("/git/api/graphql?query=") && request.method == "GET" && request.headers["private-token"] == "secret-pin")
            #expect(path.components(separatedBy: "project(fullPath:").count == 3 && path.contains(#"ref: "a\"+\\b""#) && path.contains("retried: false"))
        }
        #expect(try answers[pins[0]]?.get().word == "No pipeline yet")
    }

    @Test func onlyItsOwnServer() async throws {
        let a = try TestServer { _ in .text("{}") }, b = try TestServer { _ in .text("{}") }
        let other = Pin(server: b.url(), project: "web/quiz")
        _ = await source(a.url()).look([other])
        _ = await source(b.url(), tokenAt: a.url()).look([other])
        _ = await source(a.url()).look([Pin(server: a.url(), project: "oops")])
        #expect(a.requests.isEmpty && b.requests.isEmpty)
    }

    /// The pipelines of a merge request go by its name and not by that of the branch.
    @Test func branchesWithAMergeRequest() async throws {
        let server = try TestServer { _ in
            let reply = #"{"name":"quiz","pipelines":{"nodes":[\#(Self.pipeline(ref: "refs/merge-requests/3952/head"))]}}"#
            return .text(#"{"data":{"p0":\#(reply),"p1":\#(reply)}}"#)
        }
        let branch = Pin(server: server.url(), project: "web/quiz", ref: "feat/timer"), any = Pin(server: server.url(), project: "web/quiz")
        let answers = await source(branch.server).look([branch, any])
        let state = try #require(try answers[branch]?.get())
        #expect(state.word == "Deployed" && state.ref == "feat/timer" && state.link != nil, "\(state)")
        #expect(try answers[any]?.get().ref == "!3952")
    }

    @Test func wildcard() async throws {
        let server = try TestServer { request in
            let first = #"{"data":{"p0":{"pipelines":{"nodes":[{"id":"1","ref":"main"},{"id":"gid://gitlab/Ci::Pipeline/9","ref":"release-19"},{"id":"gid://gitlab/Ci::Pipeline/8","ref":"release-18"}]}}}}"#
            return .text(request.path.removingPercentEncoding?.contains("first: 100) { nodes { id ref") == true ? first : #"{"data":{"p0":{"pipeline":\#(Self.pipeline(ref: "release-19"))}}}"#)
        }
        let pin = Pin(server: server.url(), project: "web/quiz", ref: "release-*")
        let answers = await source(pin.server).look([pin])
        #expect(try answers[pin]?.get().ref == "release-19")
        #expect(server.requests.count == 2 && server.requests.last?.path.removingPercentEncoding?.contains(#"pipeline(id: "gid://gitlab/Ci::Pipeline/9")"#) == true)
    }

    @Test func choosing() async throws {
        let server = try TestServer { _ in
            .text(#"{"data":{"recent":{"nodes":[{"id":"gid://gitlab/Project/3","fullPath":"web/quiz"},{"id":"gid://gitlab/Project/7","fullPath":"web/books"}]},"known":{"nodes":[{"id":"gid://gitlab/Project/9","fullPath":"web/shop","pipelines":{"nodes":[{"ref":"dev"},{"ref":"live"},{"ref":"live"}]}},{"id":"gid://gitlab/Project/7","fullPath":"web/books","pipelines":{"nodes":[{"ref":"main"},{"ref":"refs/merge-requests/8/head"}]}}]}}}"#)
        }
        let root = server.url("/code"), client = source(root)
        var watch = client.watch
        watch.state.gitlab = GitLabMemory(account: "sam", projects: ["gid://gitlab/Project/7", "gid://gitlab/Project/9"])
        let picker = Pin.Source(watch, secrets: client.secrets, get: client.get)
        let list = try await picker.choices("")
        // First the likely branch of every project, beginning where something was started last. GitLab itself answers in any order.
        #expect(list.map { "\($0.name) \($0.ref ?? "any")" } == ["books main", "shop live", "quiz any", "books any", "shop dev", "shop any"], "\(list)")
        #expect(server.requests[0].path.removingPercentEncoding?.contains("known: projects(ids: [\"gid://gitlab/Project/7\", \"gid://gitlab/Project/9\"]") == true)
        _ = try await picker.choices("qu\"iz")
        let query = try #require(server.requests.last?.path.removingPercentEncoding)
        #expect(query.contains(#"search: "qu\"iz""#) && !query.contains("known:"))
        server.answer { _ in .text(#"{"data":{"project":{"job":{"refName":"feature/a"}}}}"#) }
        let branch = try await picker.choices(root + "/web/books/-/jobs/123")
        #expect(branch.first?.ref == "feature/a")
        #expect(server.requests.last?.path.removingPercentEncoding?.contains("job(id:") == true)
        server.answer { _ in .text(#"{"data":{"project":{"job":null}}}"#) }
        await #expect(throws: Pin.Problem.branch) { try await picker.choices(root + "/web/books/-/jobs/123") }
        await #expect(throws: Pin.Problem.connect) { try await picker.choices("https://elsewhere.example.org/web/books/-/tree/main") }
        #expect(server.requests.count == 4)
    }

    @Test func partialAndHostile() async throws {
        let long = String(repeating: "x", count: 1000)
        let server = try TestServer { request in
            if request.path.contains("web/p2") || request.path.removingPercentEncoding?.contains("web/p2") == true {
                return .text(#"{"data":{"p0":null,"p1":{"pipelines":{"nodes":[\#(Self.pipeline("secret\\u002dpin"))]}}},"errors":[{"message":"secret-pin","path":["p0"]}]}"#)
            }
            return .text(#"{"data":{"p0":null,"p1":{"name":"\#(long)","pipelines":{"nodes":[\#(Self.pipeline("a\\nb" + long, path: "//away.example.org"))]}}}}"#)
        }
        let pins = (0..<4).map { Pin(server: server.url(), project: "web/p\($0)") }, client = source(server.url())
        let answers = await client.look(pins)
        #expect(try answers[pins[0]]?.get().word == "Not found")
        let good = try #require(try answers[pins[1]]?.get())
        #expect(good.name.count == 60 && good.title.count == 120 && !good.title.contains("\n") && good.link == nil && good.word == "Deployed")
        for pin in pins.suffix(2) { #expect(throws: Pin.Problem.away) { try answers[pin]?.get() } }
        for body in ["", "{", #"{"data":{"p0":{"pipelines":{"nodes":null}}}}"#, #"{"data":{"p0":{"pipelines":{"nodes":[{"status":"SUCCESS","ref":"x","jobs":{"nodes":null}}]}}}}"#] {
            server.answer { _ in .text(body) }
            let result = await client.look([pins[0]])
            #expect(throws: Pin.Problem.away) { try result[pins[0]]?.get() }
        }
        for status in [401, 403, 500] {
            server.answer { _ in .text("secret-pin", status: status) }
            let result = await client.look([pins[0]])
            #expect(throws: status == 500 ? Pin.Problem.away : .refused) { try result[pins[0]]?.get() }
        }
    }

    @Test func summariesCountOnlyStepsThatNeedSomebody() {
        func news(_ id: Int, _ jobs: [Pin.Job], legacy: Bool = false, status: String = "SUCCESS") -> News {
            let pipeline = GitLab.Answer.Pipeline(id: "gid://gitlab/Ci::Pipeline/\(id)", status: status, ref: "main", duration: nil, finishedAt: nil, path: nil)
            return GitLab.news(about: pipeline, in: "quiz", "https://git.example.com", .init(status: status, jobs: .init(nodes: jobs)), legacy: legacy)
        }
        let old = news(1, [step("deploy-prod")], legacy: true), passed = news(2, [step("test")])
        let hidden = news(3, [trigger("deploy-prod")]), busy = news(4, [trigger("deploy-prod", "RUNNING")])
        for item in [old, hidden, busy] {
            #expect(GitLab.alert(for: [item, passed])?.title == "2 pipelines passed")
        }
        let manual = news(5, [trigger("deploy-prod", "MANUAL")])
        let next = news(6, [step("deploy-qa")], status: "MANUAL")
        let skipped = news(7, [step("deploy-prod", "SKIPPED")])
        let partial = news(8, [step("deploy-prod-eu"), step("deploy-prod-us", "SKIPPED")])
        let waiting = news(9, [step("deploy-prod-eu"), step("deploy-prod-us", "MANUAL")])
        let failed = news(10, [step("deploy-prod", "FAILED")])
        #expect(GitLab.alert(for: [manual, passed])?.title == "1 pipeline passed, 1 waits for you")
        let mixed = [old, passed, hidden, busy, manual, next, skipped, partial, waiting, failed]
        #expect(GitLab.alert(for: mixed)?.title == "1 pipeline failed, 4 pipelines passed, 2 deployments incomplete, 3 wait for you")
        #expect(GitLab.alert(for: [skipped, passed], forge: .github)?.title == "1 workflow passed, 1 deployment incomplete")
        let scheduled = trigger("deploy-prod", "SCHEDULED")
        for jobs in [[scheduled], [step("deploy-prod-eu"), scheduled]] {
            #expect(GitLab.alert(for: [news(11, jobs), passed])?.title.contains("wait") == false)
        }
    }
}
