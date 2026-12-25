import Foundation
import Testing
@testable import VersoCore

@Suite("Recognising a deployment")
struct DeploymentTests {
    private func step(_ name: String, _ status: String = "SUCCESS", manual: Bool = false) -> Pin.Job {
        Pin.Job(name: name, status: status, stage: .init(name: "x"), manualJob: manual, allowFailure: manual, startedAt: nil, finishedAt: nil)
    }
    private func judge(_ status: String, _ jobs: [Pin.Job]) -> Pin.State { Pin.judge(.init(status: status, jobs: .init(nodes: jobs))) }

    /// GitHub calls the jobs of a reusable workflow "caller / job".
    @Test func onlyTheBuildOfAReusableWorkflow() {
        let state = judge("MANUAL", [step("deploy / build"), step("deploy / production", "MANUAL")])
        #expect(state.word != "Deployed", "\(state)")
    }
    @Test func aGateIsNoDeployment() {
        for (status, jobs) in [("SUCCESS", [step("pre-deploy"), step("deploy-prod", "MANUAL", manual: true)]),
                               ("SUCCESS", [step("prepare-deploy"), step("deploy-prod", "SKIPPED")]),
                               ("FAILED", [step("approve-prod-deploy"), step("helm-upgrade-prod", "FAILED")]),
                               ("SUCCESS", [step("approve-prod-deploy"), step("helm-upgrade-prod", "FAILED", manual: true)])] {
            let state = judge(status, jobs)
            #expect(state.word != "Deployed", "\(status) \(jobs.map { "\($0.name) \($0.status)" }): \(state.word) to \(state.place), \(state.mark), \(state.note)")
        }
    }
    @Test func onlyTheBuildNamesThePlace() {
        for (status, jobs) in [("FAILED", [step("build-prod"), step("helm-upgrade", "FAILED")]), ("CANCELED", [step("build-staging"), step("release", "CANCELED")]),
                               ("SUCCESS", [step("build-staging"), step("rollout", "FAILED", manual: true)])] {
            let state = judge(status, jobs)
            #expect(state.word != "Deployed", "\(status) \(jobs.map { "\($0.name) \($0.status)" }): \(state.word) to \(state.place), \(state.mark), \(state.note)")
        }
    }
    @Test func takingItAwayIsNoDeployment() {
        for name in ["destroy-prod", "delete-review", "remove-staging", "rollback-prod", "uninstall-qa", "revert-production"] {
            let state = judge("SUCCESS", [step(name)])
            #expect(state.word != "Deployed", "\(name): \(state.word) to \(state.place), \(state.mark)")
        }
        let back = judge("SUCCESS", [step("production"), step("rollback-production", manual: true)])
        #expect(back.word != "Deployed", "rolled back: \(back)")
    }
    @Test func halfOfProductionWasCancelled() {
        let state = judge("CANCELED", [step("deploy_prod_eu"), step("deploy_prod_us", "CANCELED")])
        #expect(state.word != "Deployed" || !state.note.isEmpty, "\(state)")
    }
    /// What the alert says about it.
    @Test func theAlertSaysTheSame() {
        let pipeline = GitLab.Answer.Pipeline(id: "gid://gitlab/Ci::Pipeline/1", status: "SUCCESS", ref: "main", duration: nil, finishedAt: "2026-01-05T09:00:00Z", path: nil)
        let news = GitLab.news(about: pipeline, in: "quiz", "https://git.example.com", .init(status: "SUCCESS", jobs: .init(nodes: [step("approve-prod-deploy"), step("helm-upgrade-prod", "FAILED", manual: true)])))
        #expect(news.alert.level != .good, "\(news.alert)")
    }

    @Test func jobNames() {
        // A single successful job, with no other clue in the stage name.
        let cases = [
            ("helm-upgrade-prod", "Deployed", "production"),
            ("helm install staging", "Deployed", "staging"),
            ("helm template prod", "Passed", ""),
            ("helm-diff-prod", "Passed", ""),
            ("helm-uninstall-qa", "Passed", ""),
            ("argo-cd-sync-prod", "Deployed", "production"),
            ("argocd app sync", "Deployed", ""),
            ("argocd-wait-prod", "Passed", ""),
            ("terraform-apply-prod", "Deployed", "production"),
            ("terraform-plan-prod", "Passed", ""),
            ("terraform destroy prod", "Passed", ""),
            ("terraform init staging", "Passed", ""),
            ("kubectl apply -f production", "Deployed", "production"),
            ("kubectl rollout status prod", "Passed", ""),
            ("kubectl rollout undo prod", "Passed", ""),
            ("kubectl-delete-review", "Passed", ""),
            ("k8s-deploy-staging", "Deployed", "staging"),
            ("serverless deploy --stage prod", "Deployed", "production"),
            ("sls-deploy-dev", "Deployed", "dev"),
            ("serverless remove staging", "Passed", ""),
            ("publish-to-App-Store", "Deployed", ""),
            ("upload-to-TestFlight", "Deployed", ""),
            ("promote-to-production", "Deployed", "production"),
            ("publish-to-Google-Play", "Deployed", ""),
            ("npm publish", "Deployed", ""),
            ("npm publish --dry-run", "Passed", ""),
            ("npm-install-prod", "Passed", ""),
            ("docker-build-prod", "Deployed", "production"),
            ("docker-publish", "Deployed", ""),
            ("docker-compose-up-staging", "Deployed", "staging"),
            ("docker-image-scan-prod", "Passed", ""),
            ("docker-compose-down-prod", "Passed", ""),
            ("deploy / build", "Passed", ""),
            ("deploy / production", "Deployed", "production"),
            ("production / release / deploy", "Deployed", "production"),
            ("deploy / approve", "Passed", ""),
            ("approve-prod-deploy", "Passed", ""),
            ("deployment-approval", "Passed", ""),
            ("pre-deploy", "Passed", ""),
            ("prepare-deploy", "Passed", ""),
            ("deploy-gate-prod", "Passed", ""),
            ("post-deploy", "Passed", ""),
            ("deployable-prod", "Passed", ""),
            ("deploy-preview", "Deployed", "preview"),
            ("deployPreProd", "Deployed", "pre-prod"),
            ("rollback-prod", "Passed", ""),
            ("revert-production", "Passed", ""),
            ("stop-review", "Passed", ""),
            ("destroy-prod", "Passed", ""),
            ("delete-review", "Passed", ""),
            ("remove-staging", "Passed", ""),
            ("uninstall-qa", "Passed", ""),
        ]
        for (job, word, place) in cases {
            let state = judge("SUCCESS", [step(job)])
            #expect(state.word == word && state.place == place, "\(job): \(state)")
        }
    }

    @Test func everyPartOfProductionCounts() {
        for status in ["MANUAL", "CREATED", "SKIPPED", "CANCELED", "FAILED"] {
            let state = judge("SUCCESS", [step("deploy_prod_eu"), step("helm-upgrade-prod-us", status, manual: true)])
            #expect(state.mark != .good && state.note.contains("helm-upgrade-prod-us"))
        }
        let blocked = judge("SUCCESS", [step("deploy-prod"), step("migrate-production", "MANUAL")])
        #expect(blocked.mark == .waiting && blocked.note.contains("migrate-production"))
        let long = "deploy-prod" + String(repeating: "x", count: 2000) + "-approval"
        #expect(judge("SUCCESS", [step(long)]).mark != .good)
        #expect(judge("SUCCESS", [step("deploy-release-prod")]).word == "Deployed")
        for status in ["FAILED", "CANCELED", "SKIPPED", "MANUAL", "RUNNING"] {
            #expect(judge(status, [step("build-prod")]).word != "Deployed")
        }
    }
}
