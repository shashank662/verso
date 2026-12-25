import Foundation
import Testing
@testable import VersoCore

/// A pipeline can start others, which end hours after it. Each outcome is news once.
@Suite("Pipelines that start others")
struct FollowedPipelineTests {
    private static let root = "https://git.example.com", start = Date(timeIntervalSince1970: 1_766_484_000)

    /// How things stand at some minute. `jobs` is nil if there is no answer about them.
    private struct Look {
        let minute: Double, status: String, jobs: [String]?
        var finished: Double? = nil, isListed = true, hasMore = false, count = 1
    }
    private static func job(_ name: String, _ status: String) -> String { #"{"name":"\#(name)","status":"\#(status)","kind":"BUILD"}"# }
    private static func trigger(_ name: String, _ child: String?) -> String {
        #"{"name":"\#(name)","status":"SUCCESS","kind":"BRIDGE","downstreamPipeline":\#(child.map { "{\"status\":\"\($0)\"}" } ?? "null")}"#
    }

    /// What is said at each look, and the watch afterwards.
    private static func told(_ looks: [Look], known: WatchState? = nil) throws -> (titles: [String?], alerts: [AlertDraft?], watch: Watch) {
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: root), rule: .everything)
        if let known { watch.state = known } else { watch.state.seenItems = [] }
        watch.state.gitlab = GitLabMemory(account: "sam", askedAt: start)
        let alerts = try looks.map { look -> AlertDraft? in
            let now = start + look.minute * 60
            func pipeline(_ i: Int) -> String {
                let end = look.finished.map { "\"\((start + $0 * 60 + Double(i)).formatted(.iso8601))\"" } ?? "null"
                return #""id":"gid://gitlab/Ci::Pipeline/\#(7 + i)","status":"\#(look.status)","ref":"main","finishedAt":\#(end),"path":"/web/quiz/-/pipelines/\#(7 + i)","commit":{"title":"Fix the timer"}"#
            }
            let list = GitLabTests.answer(look.isListed ? (0..<look.count).map { #"{\#(pipeline($0)),"jobs":{"nodes":[]}}"# } : [])
            let content = try GitLab.read(Data(list.utf8)).get().content, memory = watch.state.gitlab
            let pending = GitLab.pending(content, known: watch.state.seenItems, server: root, parents: memory?.following(at: now) ?? [])
            var steps = [String: Pin.Pipeline](), deleted = Set<String>()
            if let jobs = look.jobs {
                let answers = pending.enumerated().map { i, asked in
                    let number = Int(asked.id.split(separator: "/").last ?? "") ?? 0
                    return #""p\#(i)":{"pipeline":{\#(pipeline(number - 7)),"jobs":{"pageInfo":{"hasNextPage":\#(look.hasMore)},"nodes":[\#(jobs.joined(separator: ","))]}}}"#
                }
                steps = GitLab.steps(Data("{\"data\":{\(answers.joined(separator: ","))}}".utf8), for: pending, deleted: &deleted) ?? [:]
            }
            let finding = GitLab.finding(content, server: root, memory: memory, isWhole: true, served: now, pending: Set(pending.filter { !$0.known }.map(\.id)),
                                         asked: Set(pending.map(\.id)), deleted: deleted, steps: steps)
            let (state, alert) = WatchJudge.judge(watch, .found(finding), now: now)
            watch.state = state
            return alert
        }
        return (alerts.map { $0?.title }, alerts, watch)
    }

    @Test func theSameOutcomeIsSaidOnce() throws {
        let failed = { (e2e: String) in [Self.job("lint", "FAILED"), Self.trigger("trigger-e2e", e2e)] }
        #expect(try Self.told([Look(minute: 1, status: "FAILED", jobs: failed("RUNNING"), finished: 1), Look(minute: 5, status: "FAILED", jobs: failed("SUCCESS"), finished: 1),
                               Look(minute: 7, status: "FAILED", jobs: failed("SUCCESS"), finished: 1)]).titles == ["quiz: pipeline failed", nil, nil])
        let waiting = { (e2e: String) in [Self.trigger("trigger-e2e", e2e), Self.job("deploy-prod", "MANUAL")] }
        #expect(try Self.told([Look(minute: 1, status: "MANUAL", jobs: waiting("RUNNING")), Look(minute: 5, status: "MANUAL", jobs: waiting("SUCCESS"))]).titles
            == ["quiz: deploy-prod waits to be started", nil])
        // It waits an hour for the other pipeline and then doesn't say the same again.
        let passed = { (docs: String) in [Self.job("test", "SUCCESS"), Self.trigger("trigger-docs", docs)] }
        let slow = [Look(minute: 1, status: "SUCCESS", jobs: passed("RUNNING"), finished: 1), Look(minute: 62, status: "SUCCESS", jobs: passed("RUNNING"), finished: 1)]
        #expect(try Self.told(slow + [Look(minute: 70, status: "SUCCESS", jobs: passed("SUCCESS"), finished: 1, isListed: false)]).titles == [nil, "quiz: pipeline passed", nil])
        #expect(try Self.told(slow + [Look(minute: 70, status: "SUCCESS", jobs: passed("FAILED"), finished: 1, isListed: false)]).titles == [nil, "quiz: pipeline passed", "quiz: trigger-docs failed"])
    }

    @Test func aNewOutcomeIsSaidAtOnce() throws {
        // Tests that still run hold nothing back.
        let jobs = { (deploy: String, e2e: String) in [Self.trigger("deploy-prod", deploy), Self.trigger("trigger-e2e", e2e)] }
        let result = try Self.told([Look(minute: 1, status: "SUCCESS", jobs: jobs("MANUAL", "RUNNING"), finished: 1), Look(minute: 3, status: "SUCCESS", jobs: jobs("RUNNING", "RUNNING"), finished: 1),
                                    Look(minute: 5, status: "SUCCESS", jobs: jobs("SUCCESS", "RUNNING"), finished: 1), Look(minute: 300, status: "SUCCESS", jobs: jobs("SUCCESS", "FAILED"), finished: 1, isListed: false)])
        #expect(result.titles == ["quiz: deploy-prod waits to be started", nil, "quiz: deployed to production", nil] && result.watch.state.gitlab?.parents == nil)
        #expect(try Self.told([Look(minute: 1, status: "MANUAL", jobs: [Self.trigger("trigger-e2e", "RUNNING"), Self.job("deploy-prod", "MANUAL")]),
                               Look(minute: 5, status: "FAILED", jobs: [Self.trigger("trigger-e2e", "RUNNING"), Self.job("deploy-prod", "FAILED")], finished: 4),
                               Look(minute: 9, status: "FAILED", jobs: [Self.trigger("trigger-e2e", "SUCCESS"), Self.job("deploy-prod", "FAILED")], finished: 4)]).titles
            == ["quiz: deploy-prod waits to be started", "quiz: deploy to production failed", nil])
        // Run again, it can fail again, even in the same words.
        let failed = [Self.job("lint", "FAILED"), Self.trigger("trigger-e2e", "RUNNING")]
        #expect(try Self.told([Look(minute: 1, status: "FAILED", jobs: failed, finished: 1), Look(minute: 5, status: "RUNNING", jobs: failed), Look(minute: 9, status: "FAILED", jobs: failed, finished: 8),
                               Look(minute: 11, status: "FAILED", jobs: failed, finished: 8)]).titles == ["quiz: pipeline failed", nil, "quiz: pipeline failed", nil])
    }

    /// Staging ends while production waits for somebody. That is what they wait for.
    @Test func aDeploymentBesideAWaitingStep() throws {
        for production in [Self.job("deploy-prod", "MANUAL"), Self.trigger("deploy-prod", "MANUAL")] {
            for (end, words) in [("FAILED", "quiz: deploy to staging failed"), ("SUCCESS", "quiz: deployed to staging, deploy-prod waits to be started")] {
                let look = { (minute: Double, staging: String) in Look(minute: minute, status: "MANUAL", jobs: [Self.trigger("deploy-staging", staging), production]) }
                let result = try Self.told([look(1, "RUNNING"), look(3, "RUNNING"), look(5, end), look(7, end)])
                #expect(result.titles == ["quiz: deploy-prod waits to be started", nil, words, nil] && result.watch.state.gitlab?.parents == nil)
            }
            // Scheduled first, it waits in the same words.
            let later = Look(minute: 1, status: "MANUAL", jobs: [#"{"name":"deploy-staging","status":"SCHEDULED","kind":"BRIDGE"}"#, production])
            #expect(try Self.told([later, Look(minute: 5, status: "MANUAL", jobs: [Self.trigger("deploy-staging", "RUNNING"), production])]).titles == ["quiz: deploy-prod waits to be started", nil])
        }
        // Run again after a failure, it waits for the next step.
        let e2e = Self.trigger("trigger-e2e", "RUNNING")
        #expect(try Self.told([Look(minute: 1, status: "MANUAL", jobs: [Self.job("deploy-staging", "MANUAL"), e2e]), Look(minute: 5, status: "FAILED", jobs: [Self.job("deploy-staging", "FAILED"), e2e], finished: 4),
                               Look(minute: 9, status: "MANUAL", jobs: [Self.job("deploy-staging", "SUCCESS"), Self.job("deploy-prod", "MANUAL"), e2e])]).titles
            == ["quiz: deploy-staging waits to be started", "quiz: deploy to staging failed", "quiz: deployed to staging, deploy-prod waits to be started"])
    }

    @Test func oneFailureInTheSameWords() throws {
        let look = { (minute: Double, deploy: String) in Look(minute: minute, status: "FAILED", jobs: [Self.job("test-api", "FAILED"), Self.trigger("deploy-prod", deploy)], finished: 1) }
        for states in [["MANUAL", "RUNNING"], ["RUNNING", "MANUAL"], ["RUNNING", "CANCELED"]] {
            #expect(try Self.told([look(1, states[0]), look(5, states[1])]).titles == ["quiz: test-api failed", nil], "\(states)")
        }
        for name in ["deploy-web", "deploy-staging", "smoke-qa", "migrate-staging"] {
            let titles = try Self.told(["RUNNING", "CANCELED"].enumerated().map { i, state in
                Look(minute: Double(1 + i * 4), status: "FAILED", jobs: [Self.job(name, "FAILED"), Self.trigger("deploy-prod", state)], finished: 1)
            }).titles
            #expect(titles[0]?.hasSuffix("failed") == true && titles[1] == nil, "\(name): \(titles)")
        }
        // Half of it is there and the rest is on its way. Nobody has cancelled anything.
        let half = Look(minute: 1, status: "FAILED", jobs: [Self.job("test-api", "FAILED"), Self.job("deploy-web", "SUCCESS"), Self.trigger("deploy-api", "RUNNING")], finished: 1)
        #expect(try Self.told([half]).titles == ["quiz: pipeline failed"])
        // Red and waiting at once.
        let several = { (worker: String) in [Self.job("lint", "FAILED"), Self.job("deploy-web", "SUCCESS"), Self.job("deploy-api", "MANUAL"), Self.trigger("deploy-worker", worker)] }
        let both = try Self.told([Look(minute: 1, status: "FAILED", jobs: several("RUNNING"), finished: 1), Look(minute: 5, status: "FAILED", jobs: several("SUCCESS"), finished: 1)])
        #expect(both.titles == ["quiz: pipeline failed", "quiz: partly deployed, deploy-api waits to be started"])
        #expect(both.alerts.allSatisfy { $0?.level == .warning && $0?.details.contains(Detail("Failed job", "lint")) == true })
        #expect(try Self.told([look(1, "RUNNING"), look(5, "SUCCESS")]).titles == ["quiz: test-api failed", "quiz: deployed to production, but test-api failed"])
    }

    /// Only ten are followed, the newest ones.
    @Test func manyAtOnce() throws {
        let look = { (minute: Double, tests: String) in
            Look(minute: minute, status: "FAILED", jobs: [Self.job("lint", "FAILED"), Self.trigger("trigger-e2e", tests)], finished: 1, count: 12)
        }
        let first = try Self.told([look(2, "RUNNING")]).watch.state.gitlab?.parents?.map(\.id)
        #expect(first?.count == GitLab.parentLimit && first?.last?.hasSuffix("/18") == true && first?.contains { $0.hasSuffix("/7") || $0.hasSuffix("/8") } == false)
    }

    @Test func onePlaceAfterTheOther() throws {
        let jobs = { (staging: String, production: String) in [Self.trigger("deploy-staging", staging), Self.trigger("deploy-prod", production)] }
        #expect(try Self.told([Look(minute: 1, status: "SUCCESS", jobs: jobs("RUNNING", "MANUAL"), finished: 1), Look(minute: 9, status: "SUCCESS", jobs: jobs("SUCCESS", "MANUAL"), finished: 1),
                               Look(minute: 11, status: "SUCCESS", jobs: jobs("SUCCESS", "MANUAL"), finished: 1), Look(minute: 400, status: "SUCCESS", jobs: jobs("SUCCESS", "RUNNING"), finished: 1, isListed: false),
                               Look(minute: 410, status: "SUCCESS", jobs: jobs("SUCCESS", "SUCCESS"), finished: 1, isListed: false)]).titles
            == [nil, "quiz: deployed to staging", nil, nil, "quiz: deployed to staging and production"])
    }

    /// What nobody can see never changes, so waiting for it is no use.
    @Test func pipelinesOutOfSight() throws {
        let jobs = { (deploy: String?) in [Self.trigger("trigger-audit-log", nil), Self.trigger("deploy-prod", deploy)] }
        let look = { (minute: Double, deploy: String?) in Look(minute: minute, status: "SUCCESS", jobs: jobs(deploy), finished: 1) }
        #expect(try Self.told([look(1, "MANUAL"), look(10, "FAILED"), look(12, "FAILED")]).titles == ["quiz: deploy-prod waits to be started", "quiz: deploy to production failed", nil])
        let hidden = try Self.told([look(1, "MANUAL"), look(10, nil), look(12, nil)])
        #expect(hidden.titles == ["quiz: deploy-prod waits to be started", "quiz: pipeline passed. deploy-prod started a pipeline Verso can’t see", nil] && hidden.watch.state.gitlab?.parents == nil)
        // The same goes for the jobs beyond the first hundred.
        let many = try Self.told([Look(minute: 1, status: "SUCCESS", jobs: jobs("RUNNING"), finished: 1, hasMore: true)])
        #expect(many.titles[0]?.contains("too many jobs") == true && many.watch.state.gitlab?.parents == nil)
    }

    /// A way back is only an offer. Nobody has to wait for it.
    @Test func anOptionalTriggerHoldsNothingBack() throws {
        let result = try Self.told([Look(minute: 1, status: "SUCCESS", jobs: [Self.job("test", "SUCCESS"), Self.trigger("trigger-rollback", "MANUAL")], finished: 1)])
        #expect(result.titles == ["quiz: pipeline passed"] && result.watch.state.gitlab?.parents == nil)
    }

    @Test func aLookWithoutAnAnswerSaysNothing() throws {
        let look = { (minute: Double, jobs: [String]?) in Look(minute: minute, status: "SUCCESS", jobs: jobs, finished: 1) }
        #expect(try Self.told([look(1, [Self.trigger("deploy-prod", "MANUAL")]), look(20, nil), look(22, [Self.trigger("deploy-prod", "SUCCESS")])]).titles
            == ["quiz: deploy-prod waits to be started", nil, "quiz: deployed to production"])
    }

    /// Verso up to version 1 saved nothing but the pipeline's own ID.
    @Test func whatAnOlderVersionHasSaid() throws {
        var state = WatchState()
        (state.seenItems, state.waitingSteps) = (["7-MANUAL-"], ["7-MANUAL-": WatchJudge.fingerprint("deploy-prod")])
        let waiting = Look(minute: 1, status: "MANUAL", jobs: [Self.job("build", "SUCCESS"), Self.trigger("deploy-prod", "MANUAL")])
        #expect(try Self.told([waiting], known: state).titles == [nil])
    }
}
