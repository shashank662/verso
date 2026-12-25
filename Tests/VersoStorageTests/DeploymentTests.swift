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
            ("should-deploy", "Passed", ""),
            ("skip-deploy", "Passed", ""),
            ("setup-deploy", "Passed", ""),
            ("no-deploy", "Passed", ""),
            ("deploy-notification", "Passed", ""),
            ("deploy-notifications", "Passed", ""),
            ("deploy-configs", "Passed", ""),
            ("deploy-approvals", "Passed", ""),
            ("post-deploy-checks", "Passed", ""),
            ("cancel-deploy", "Passed", ""),
            ("trigger-deploy", "Passed", ""),
            ("deploy-config", "Passed", ""),
            ("can-deploy", "Passed", ""),
            ("determine-deploy", "Passed", ""),
            ("lock-deploy", "Passed", ""),
            ("deployment-status", "Passed", ""),
            ("Check if we should deploy", "Passed", ""),
            ("Decide deployment", "Passed", ""),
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

    @Test func skippedDeploymentBesideALongerName() {
        for (name, other) in [("deploy", "inspect-deploy"), ("deploy", "can-deploy"), ("deploy-prod", "deploy-prod-notification"), ("deployment-prod", "deploy-prod-metadata"), ("deploy-qa", "inspect-deploy-qa")] {
            let result = judge("SUCCESS", [step("build"), step(other), step(name, "SKIPPED")])
            #expect(result.word == "Not deployed" && result.note == "\(name) was skipped")
        }
        let preview = judge("SUCCESS", [step("deploy-preview"), step("deploy", "SKIPPED")])
        #expect(preview.word == "Deployed" && preview.place == "preview")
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

    /// What tidies up, or is left out on purpose, doesn't take a deployment back.
    @Test func whatStaysDeployed() {
        for (job, status) in [("cleanup", "SUCCESS"), ("cleanup-prod", "SUCCESS"), ("remove-old-images-prod", "SUCCESS"), ("docker-image-delete", "SUCCESS"), ("stop-previous-containers", "SUCCESS"),
                              ("deploy-preview", "SKIPPED"), ("publish", "SKIPPED"), ("post-deploy", "SKIPPED"), ("rollback-prod", "MANUAL"), ("test", "SKIPPED")] {
            let state = judge("SUCCESS", [step("deploy-prod"), step(job, status, manual: status == "MANUAL")])
            #expect(state.word == "Deployed" && state.mark == .good && state.place == "production", "\(job) \(status): \(state)")
        }
        #expect(judge("SUCCESS", [step("deploy"), step("deploy-preview", "SKIPPED")]).mark == .good)
        #expect(judge("SUCCESS", [step("deploy"), step("release", "SKIPPED")]).mark == .good)
    }

    /// A pipeline that has ended can still wait for somebody, whatever it has started elsewhere.
    @Test func aDeploymentWaitsBesideOtherPipelines() {
        func trigger(_ name: String, _ status: String, child: String?) -> Pin.Job {
            var job = step(name, status)
            (job.kind, job.downstreamPipeline) = ("BRIDGE", child.map { .init(status: $0) })
            return job
        }
        for status in ["SUCCESS", "MANUAL"] {
            for other in [trigger("trigger-e2e", "SUCCESS", child: "RUNNING"), trigger("trigger-audit-log", "SUCCESS", child: nil), step("rollback-prod", "MANUAL", manual: true)] {
                let state = judge(status, [other, step("deploy-prod", "MANUAL", manual: true)])
                #expect(state.word == "Not deployed yet" && state.mark == .waiting && state.note == "deploy-prod waits to be started", "\(status) \(other.name): \(state)")
            }
        }
        #expect(judge("RUNNING", [step("test", "RUNNING"), step("deploy-prod", "MANUAL", manual: true)]).mark == .going)
        #expect(judge("SUCCESS", [trigger("trigger-audit-log", "SUCCESS", child: nil), step("test")]).note.contains("can’t see"))
    }

    @Test func theLastOfDeployingAndRollingBackCounts() {
        func at(_ name: String, _ minute: Int) -> Pin.Job {
            Pin.Job(name: name, status: "SUCCESS", stage: nil, manualJob: true, allowFailure: true, startedAt: nil, finishedAt: "2026-01-05T09:\(minute):00Z")
        }
        #expect(judge("SUCCESS", [at("deploy-prod", 10), at("rollback-prod", 20)]).word == "Not deployed")
        #expect(judge("SUCCESS", [at("deploy-prod", 30), at("rollback-prod", 20)]).word == "Deployed")
    }

    /// The build is all there is for QA, and production is still to come.
    @Test func aBuildCountsWhileAnotherPlaceWaits() {
        let state = judge("MANUAL", [step("build-qa"), step("build-prod", "MANUAL")])
        #expect(state.word == "Deployed" && state.place == "QA" && state.mark == .waiting, "\(state)")
        #expect(judge("SUCCESS", [step("prepare"), step("build-qa")]).word == "Deployed")
        #expect(judge("SUCCESS", [step("approve"), step("build-qa")]).word != "Deployed")
        #expect(judge("SUCCESS", [step("build-qa"), step("production_build", "FAILED", manual: true)]).mark == .bad)
        #expect(judge("MANUAL", [step("build-qa"), step("approve-qa", "MANUAL")]).word != "Deployed")
    }

    @Test func theNextPartIsStillToCome() {
        let state = judge("RUNNING", [step("deploy_prod_eu"), step("deploy_prod_us", "CREATED")])
        #expect(state.word == "Deploying" && state.mark == .going && state.note.contains("deploy_prod_us"), "\(state)")
        #expect(judge("RUNNING", [step("deploy_prod"), step("post-deploy", "CREATED")]).word == "Deployed")
    }

    @Test func separateActionsAndServiceNames() {
        for name in ["Setup, Build, Publish, and Deploy", "setup-and-deploy", "deploy-config-service", "config-service-deploy", "no-cache-deploy",
                     "lock-and-deploy", "deploy-lock-service", "Build and Deploy", "Setup, Deploy", "Setup & Deploy", "cancel old runs + deploy", "deploy, config",
                     "Setup Node, then deploy", "setup-ssh-then-deploy", "setup_then_deploy", "Setup env. Deploy", "Setup env | Deploy", "Cancel previous; deploy", "Setup → Deploy",
                     "Deploy configs; restart pods", "Deploy config | us-east", "Determine version and deploy"] {
            var job = step(name)
            job.workflow = "Build and Deploy to GKE"
            #expect(judge("SUCCESS", [job]).word == "Deployed", "\(name)")
        }
        for name in ["setup-prod-deploy", "deploy-config-prod", "setup-pre-prod-deploy", "deploy-config-non-prod", "deploy-post-service", "can we deploy", "skip the deployment", "trigger-deploy-prod",
                     "can-i-deploy", "Can I deploy to production?", "should-run-deploy", "determine if deploy needed", "decide whether to deploy", "determine-what-to-deploy",
                     "should-build-and-deploy", "should build then deploy", "Should run | deploy", "Can I build and deploy?", "Determine if we build and deploy",
                     "cancel-previous-deploy", "trigger-api-deploy", "setup-kubectl-for-deploy", "build and setup deploy", "skip-no-cache-deploy", "config the deployment"] {
            #expect(judge("SUCCESS", [step(name)]).word == "Passed", "\(name)")
        }
    }
}
