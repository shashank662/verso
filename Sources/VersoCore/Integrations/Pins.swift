import Foundation

/// Follows a branch, whoever started the pipeline. Only these three things are saved.
public struct Pin: Hashable, Codable, Sendable {
    public let server: String, project: String, ref: String?
    /// How many there can be, and how many of the user's projects are looked at while they choose.
    public static let limit = 8, likely = 8
    public var name: String { String(project.split(separator: "/").last ?? "") }

    public init(server: String, project: String, ref: String? = nil) { (self.server, self.project, self.ref) = (server, project, ref) }

    var isValid: Bool {
        guard let url = Fetcher.webURL(server), url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        let parts = project.split(separator: "/", omittingEmptySubsequences: false)
        return GitLab.isSafe(server) && project.utf8.count <= 512 && parts.count > 1 && parts.allSatisfy {
            $0.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.\-]*/) != nil && !$0.contains("..") && !$0.hasSuffix(".") && !$0.hasSuffix(".git")
        } && (ref.map { !$0.isEmpty && $0.utf8.count <= 1024 && $0.rangeOfCharacter(from: .controlCharacters) == nil } ?? true)
    }

    /// One damaged entry should cost only that one.
    public static func saved(_ text: String) -> [Pin] {
        struct Entry: Decodable {
            let pin: Pin?
            init(from decoder: Decoder) { pin = try? Pin(from: decoder) }
        }
        var seen = Set<Pin>()
        let entries = (try? JSONDecoder().decode([Entry].self, from: Data(text.utf8))) ?? []
        return Array(entries.compactMap(\.pin).filter { $0.isValid && seen.insert($0).inserted }.prefix(limit))
    }

    public struct State: Sendable {
        public enum Mark: Sendable { case good, going, waiting, bad, none }
        public var word: String, mark: Mark = .none, note = "", place = "", since: Date? = nil
        public var name = "", ref = "", title = "", link: URL? = nil, request: URL? = nil
    }

    static func clean(_ text: String?, _ length: Int) -> String { WatchJudge.clean(text, length) }

    struct Pipeline: Decodable {
        var id: String? = nil, ref: String? = nil, status: String? = nil, createdAt: String? = nil, finishedAt: String? = nil, path: String? = nil
        struct Merge: Decodable { var iid: String?, sourceBranch: String? }
        var mergeRequest: Merge? = nil
        var commit: GitLab.Answer.Commit? = nil, jobs: GitLab.Answer.List<Job>? = nil
    }

    struct Job: Decodable {
        var name: String, status: String, stage: GitLab.Answer.Named?, manualJob: Bool?, allowFailure: Bool?, startedAt: String?, finishedAt: String?
        var workflow: String? = nil
        struct Downstream: Decodable { let status: String? }
        var kind: String? = nil, downstreamPipeline: Downstream? = nil

        var outcome: String {
            guard kind == "BRIDGE", let child = downstreamPipeline?.status, !child.isEmpty else { return status }
            // It has been started and is about to begin.
            return child == "CREATED" ? "PENDING" : child
        }
        var unseen: Bool { kind == "BRIDGE" && status == "SUCCESS" && downstreamPipeline?.status?.isEmpty != false }
    }

    // MARK: Reading the names of steps

    private struct Step {
        let job: Job, place: String?, deploys: Bool, builds: Bool, excluded: Bool, fallback: Bool, removes: Bool, gate: Bool, asks: Bool, related: Bool
        let plainDeploy: Bool
        var production: Bool? { place.map { $0 == "production" } }
        var name: String { clean(job.name, 70) }
        var failed: Bool { job.status == "FAILED" && (job.allowFailure != true || job.manualJob == true) }
        var waits: Bool { job.status == "MANUAL" }

        init(_ job: Job) {
            self.job = job
            // A reusable workflow's caller can name the environment, but only the last job says what ran.
            let parts = job.name.components(separatedBy: " / ")
            let action = parts.last ?? ""
            let words = Self.words(action), stage = Self.words(job.stage?.name ?? "")
            let keys = Set(words)
            // Tidying up after a deployment takes nothing away from it.
            removes = !keys.isDisjoint(with: Self.removal) && keys.isDisjoint(with: Self.leftovers)
            asks = !keys.isDisjoint(with: ["approve", "approval", "approvals", "gate"])
            gate = !keys.isDisjoint(with: Self.gates) || zip(words, words.dropFirst()).contains { $0 == "pre" && ["deploy", "deployment"].contains($1) }
                || !keys.isDisjoint(with: Self.qualifiers) && Self.qualifiesDeployment(action, bridge: job.kind == "BRIDGE")
            deploys = !keys.isDisjoint(with: Self.deployments)
                || (keys.contains("helm") && !keys.isDisjoint(with: ["upgrade", "install"]))
                || (keys.contains("apply") && !keys.isDisjoint(with: ["terraform", "terragrunt", "kubectl", "kubernetes", "k8s"]))
                || (keys.contains("sync") && !keys.isDisjoint(with: ["argo", "argocd"]))
                || (keys.isSuperset(of: ["docker", "compose", "up"]))
            fallback = !keys.isDisjoint(with: Self.releases)
            builds = !deploys && !fallback && !keys.isDisjoint(with: ["build", "compile", "package", "image", "docker"])
            // An environment by itself is a common name for a manual deployment. An arbitrary action
            // mentioning that environment (e.g. npm-install-prod) tells us far less.
            let bare = Self.place(words) != nil && (words.count == 1 || words.count == 2 && ["pre", "non"].contains(words.first))
            let target = words.filter { $0 != "deploy" && $0 != "deployment" }
            plainDeploy = words.count == target.count + 1 && (target.isEmpty || Self.place(target) != nil &&
                (target.count == 1 || target.count == 2 && ["pre", "non"].contains(target.first)))
            // A GitHub workflow can name the place for a deploy job. “Dev CI / build” alone proves nothing.
            let flow = Self.words(job.workflow ?? ""), workflow = deploys || fallback ? Self.place(flow) : nil
            place = Self.place(words) ?? parts.dropLast().reversed().compactMap { Self.place(Self.words($0)) }.first ?? Self.place(stage) ?? workflow
            // An upload in a workflow called “Tests” isn’t a release. One in “Test and release” may be.
            let onlyTests = flow.contains(where: Self.never.contains) && Self.deployments.union(Self.releases).isDisjoint(with: flow)
            let otherWork = !keys.isDisjoint(with: Self.never) || !deploys && (onlyTests || stage.contains(where: Self.never.contains))
            related = !otherWork && (deploys || fallback || gate || place != nil)
            excluded = otherWork || gate || !(deploys || fallback || builds || bare)
        }

        static func words(_ name: String) -> [String] {
            name.replacingOccurrences(of: "TestFlight", with: "Testflight", options: .caseInsensitive)
                .replacingOccurrences(of: "(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", with: " ", options: .regularExpression)
                .split { !$0.isLetter && !$0.isNumber }.map { String($0.lowercased().reversed().drop(while: \.isNumber).reversed()) }
        }

        static let removal: Set<String> = ["destroy", "delete", "remove", "rollback", "revert", "uninstall", "undo", "down", "stop", "undeploy", "teardown"]
        static let leftovers: Set<String> = ["old", "previous", "stale", "unused", "image", "images", "cache", "caches", "container", "containers", "artifact", "artifacts", "branch", "branches", "tag", "tags", "tmp", "temp"]
        static let deployments: Set<String> = ["deploy", "deployment", "redeploy"]
        static let releases: Set<String> = ["release", "publish", "rollout", "promote", "ship", "upload", "pages"]
        static let gates: Set<String> = ["approve", "approval", "approvals", "gate", "prepare", "preparation", "preflight", "prep", "post", "wait", "dry", "dryrun"]
        static let qualifiers: Set<String> = ["should", "can", "skip", "no", "setup", "determine", "decide", "cancel", "lock", "trigger", "config", "configs"]
        static let never: Set<String> = Set(["test", "tests", "e2e", "lint", "check", "checks", "validate", "verify", "scan", "audit", "smoke", "sanity", "regression", "coverage", "notify", "notification", "notifications", "cleanup", "plan", "status", "diff", "template", "init"]).union(removal)

        /// “Setup and deploy” does both. “Setup deploy” only gets it ready, and “can I deploy” only asks.
        static func qualifiesDeployment(_ action: String, bridge: Bool) -> Bool {
            func qualifies(_ word: String) -> Bool { qualifiers.contains(word) && !(bridge && word == "trigger") }
            func holds(_ i: Int, _ words: [String]) -> Bool {
                let word = words[i], next = i + 1 < words.count ? words[i + 1] : ""
                guard qualifies(word) else { return false }
                // “Should build and deploy” asks about both.
                if ["should", "can"].contains(word) || ["determine", "decide"].contains(word) && ["if", "whether"].contains(next) { return true }
                // “No cache” and “config service” say something about the next word only.
                if ["no", "config", "configs"].contains(word) { return next.isEmpty }
                return !words[i...].contains { ["and", "then"].contains($0) }
            }
            return action.replacing(#/[&+;|→]|\. /#, with: " and ").split(separator: ",").contains { part in
                let tokens = words(String(part))
                let terms = tokens.indices.compactMap { i -> String? in
                    let word = tokens[i]
                    if ["pre", "non"].contains(word), i + 1 < tokens.count, place([tokens[i + 1]]) == "production" { return nil }
                    return place([word]) == nil ? word : nil
                }
                for i in terms.indices where deployments.contains(terms[i]) || releases.contains(terms[i]) {
                    let before = terms[..<i].filter { !["we", "to", "the"].contains($0) }
                    if before.indices.contains(where: { holds($0, before) }) { return true }
                    if i + 2 == terms.count, qualifies(terms[i + 1]) { return true }
                }
                return false
            }
        }

        static func place(_ words: [String]) -> String? {
            var previous = ""
            for word in words {
                switch word {
                case "prod", "production", "prd", "live":
                    if previous == "pre" { return "pre-prod" }
                    if previous == "non" { return "non-prod" }
                    if previous != "not" { return "production" }
                case "staging", "stage", "stg": if word != "stage" || words.last == word { return "staging" }
                case "qa", "uat": return word.uppercased()
                case "dev", "development": return "dev"
                case "preprod": return "pre-prod"
                case "nonprod": return "non-prod"
                case "sandbox", "preview", "review", "canary", "beta", "demo": return word
                default: break
                }
                previous = word
            }
            return nil
        }
    }

    static func deploys(_ job: Job) -> Bool {
        let step = Step(job)
        return !step.excluded && !step.builds
    }

    /// A manual step can fail without turning the pipeline red. A build can also be the whole deployment.
    static func judge(_ pipeline: Pipeline, legacy: Bool = false) -> State {
        let jobs = pipeline.jobs?.all ?? []
        if pipeline.jobs?.pageInfo?.hasNextPage == true || jobs.contains(where: { $0.name.utf8.count > 1024 || ($0.stage?.name?.utf8.count ?? 0) > 1024 || ($0.workflow?.utf8.count ?? 0) > 1024 }) {
            // One out of sight might be the one that failed. All that is certain is how the pipeline itself is doing.
            var whole = pipeline
            whole.jobs = nil
            var state = judge(whole)
            state.note = pipeline.jobs?.pageInfo?.hasNextPage == true ? "It has too many jobs to tell more" : "A job name is too long to tell more"
            return state
        }
        let steps = jobs.map { job in
            var resolved = job
            resolved.status = job.outcome
            return Step(resolved)
        }
        let status = pipeline.status ?? "UNKNOWN"
        let possible = steps.filter { !$0.excluded }
        // A named build is evidence only in the absence of a deployment, even one without a place.
        let actions = possible.filter { !$0.builds }
        let deciding = actions.isEmpty ? possible.filter { $0.place != nil } : actions.filter { step in
            step.deploys || !step.fallback || step.job.status != "SUCCESS" || !actions.contains { $0.deploys && $0.place == step.place }
        }
        let before = steps.filter { step in step.production == nil || deciding.isEmpty || deciding.contains { $0.production == step.production } }
        let active = ["PENDING", "RUNNING", "PREPARING", "WAITING_FOR_RESOURCE", "WAITING_FOR_CALLBACK", "CANCELING", "CANCELLING"]
        let known = active + ["SUCCESS", "FAILED", "SKIPPED", "CANCELED", "CANCELLED", "MANUAL", "CREATED", "SCHEDULED"]
        func state(_ word: String, _ mark: State.Mark = .none, _ note: String = "", _ jobs: [Step] = [], at time: String? = nil) -> State {
            var seen = Set<String>()
            let places = jobs.compactMap(\.place).filter { seen.insert($0).inserted }.joined(separator: " and ")
            return State(word: word, mark: mark, note: note, place: places, since: Forge.date(time) ?? Forge.date(pipeline.createdAt), ref: clean(pipeline.ref, 80), title: clean(pipeline.commit?.title, 120))
        }
        guard known.contains(status), deciding.allSatisfy({ known.contains($0.job.status) }) else {
            let plain = clean(status, 20).lowercased().replacingOccurrences(of: "_", with: " ")
            return state(plain.prefix(1).uppercased() + plain.dropFirst())
        }
        /// With nothing else to go by, a build stands for the deployment to its place, unless something there went another way.
        func stands(_ build: Step) -> Bool {
            guard status == "SUCCESS" || status == "MANUAL" && steps.contains(where: \.waits) else { return false }
            return !steps.contains { other in
                (other.place == nil || other.place == build.place) && (other.failed || other.removes || other.asks || other.related && other.waits)
            }
        }
        let skipped = deciding.filter { $0.plainDeploy && $0.job.status == "SKIPPED" }
        func blocked(_ step: Step) -> Bool {
            !step.plainDeploy && skipped.contains { $0.place == step.place }
        }
        let running = deciding.filter { active.contains($0.job.status) }, failed = deciding.filter { $0.job.status == "FAILED" }
        let successes = deciding.filter { $0.job.status == "SUCCESS" && !blocked($0) && (!$0.builds || stands($0)) }
        // GitLab calls a trigger successful once it has started the other pipeline. That alone proves nothing.
        let passed = successes.filter { !$0.job.unseen }
        if let step = running.first { return state("Deploying", .going, "", running, at: step.job.startedAt) }
        if let step = failed.first, passed.isEmpty { return state("Deploy failed", .bad, "\(step.name) failed", failed, at: step.job.finishedAt) }
        // It may be the one that deploys, unless a step of this pipeline did or still waits to.
        if status == "SUCCESS", failed.isEmpty, !steps.contains(where: \.failed),
           let trigger = successes.first(where: \.job.unseen)
               ?? (passed.allSatisfy(\.builds) && !deciding.contains { $0.waits && !$0.builds } ? steps.first(where: \.job.unseen) : nil) {
            return state("Passed", .none, "\(trigger.name) started a pipeline Verso can’t see")
        }
        if let step = passed.first {
            func isSamePlace(_ other: Step) -> Bool { passed.contains { $0.place == other.place } }
            func canBeSamePlace(_ other: Step) -> Bool { other.place == nil || passed.contains { $0.place == nil } || isSamePlace(other) }
            /// Rolled back and deployed once more, it is there again.
            func isLast(_ removal: Step) -> Bool {
                guard let gone = Forge.date(removal.job.finishedAt), let there = passed.compactMap({ Forge.date($0.job.finishedAt) }).max() else { return true }
                return gone >= there
            }
            if let removed = steps.first(where: { $0.removes && $0.job.status == "SUCCESS" && canBeSamePlace($0) && isLast($0) }) {
                return state("Not deployed", .none, "\(removed.name) passed", passed, at: removed.job.finishedAt)
            }
            if let broken = failed.first ?? steps.first(where: { $0.failed && $0.related }) {
                return state("Partly deployed", .bad, "\(broken.name) failed", passed, at: step.job.finishedAt)
            }
            // GitHub also skips what a condition rules out, such as a preview on the main branch. That is only news about the same place.
            if let missing = steps.first(where: { other in
                switch other.job.status {
                case "SUCCESS", "FAILED": false
                case "SKIPPED": other.related && !other.gate && other.place != nil && isSamePlace(other)
                case "CREATED", "SCHEDULED": other.related && !other.gate && canBeSamePlace(other)
                default: other.related && canBeSamePlace(other)
                }
            }) {
                let runs = active.contains(missing.job.status)
                if runs || active.contains(status) && ["CREATED", "SCHEDULED"].contains(missing.job.status) {
                    return state("Deploying", .going, "\(missing.name) \(runs ? "is running" : "comes next")", passed, at: step.job.finishedAt)
                }
                let cancelled = missing.job.status.hasPrefix("CANCEL"), skipped = missing.job.status == "SKIPPED"
                let why = cancelled ? "was cancelled" : skipped ? "was skipped" : missing.waits ? "waits to be started" : "comes next"
                return state("Partly deployed", missing.waits ? .waiting : .none, "\(missing.name) \(why)", passed, at: step.job.finishedAt)
            }
            if status == "FAILED" && !steps.contains(where: { $0.failed && $0.excluded }) { return state("Failed", .bad, at: pipeline.finishedAt) }
            if status.hasPrefix("CANCEL") || status == "SKIPPED" { return state(status == "SKIPPED" ? "Skipped" : "Cancelled") }
            let trouble = steps.first(where: \.failed), build = passed.first { $0.builds && !$0.deploys }
            let note = trouble.map { "\($0.name) failed" } ?? build.map { "\($0.name) passed" } ?? deciding.first(where: \.waits).map { "\($0.name) waits to be started" } ?? ""
            let mark: State.Mark = status == "MANUAL" ? .waiting : active.contains(status) ? .going : .good
            // An old GitLab doesn’t say which jobs are triggers.
            if legacy, mark == .good { return status == "SUCCESS" ? state("Passed", .none, "This GitLab can’t confirm the deployment") : state("Failed", .bad, note) }
            return state("Deployed", mark, note, passed, at: step.job.finishedAt)
        }
        let alone = deciding.isEmpty
        if let step = before.first(where: \.failed) { return state(alone ? "Failed" : "Not deployed", .bad, "\(step.name) failed", deciding, at: step.job.finishedAt) }
        if status == "FAILED" { return state("Failed", .bad, at: pipeline.finishedAt) }
        let underway = before.first { active.contains($0.job.status) }
        // Only another pipeline can still run then, and it keeps nobody from starting the deployment.
        let isReady = ["SUCCESS", "MANUAL"].contains(status) && deciding.contains(where: \.waits)
        if active.contains(status) || status == "CREATED" || underway != nil && !isReady {
            return state(alone ? "Running" : "Building", .going, underway.map { "\($0.name) is running" } ?? "", deciding, at: underway?.job.startedAt)
        }
        if status == "SUCCESS", deciding.allSatisfy({ $0.builds && $0.job.status == "SUCCESS" }) { return pipeline.jobs == nil ? state("Passed") : state("Passed", .good, "No deploy step in it") }
        // A way back can wait beside it.
        if let step = before.first(where: { $0.waits && $0.builds && !$0.deploys }) ?? deciding.first(where: \.waits) ?? before.first(where: \.waits) {
            return state(alone ? "Waiting" : "Not deployed yet", .waiting, "\(step.name) waits to be started", deciding)
        }
        if let step = deciding.first(where: { $0.job.status == "SCHEDULED" }) { return state("Not deployed yet", .waiting, "\(step.name) is scheduled", deciding) }
        if ["MANUAL", "SCHEDULED"].contains(status) { return state(alone ? "Waiting" : "Not deployed yet", .waiting, "", deciding) }
        if let step = skipped.first(where: { skipped in
            steps.contains { $0.deploys && !$0.plainDeploy && $0.place == skipped.place && $0.job.status == "SUCCESS" }
        }) {
            return state("Not deployed", .none, "\(step.name) was skipped", skipped)
        }
        let cancelled = status.hasPrefix("CANCEL") || deciding.contains { $0.job.status.hasPrefix("CANCEL") }
        if alone { return state(cancelled ? "Cancelled" : "Skipped") }
        return state("Not deployed", .none, cancelled ? "It was cancelled" : "It was skipped", deciding)
    }
}

// MARK: Links and branches

extension Pin {
    public enum Problem: String, Error {
        case refused = "GitLab doesn’t accept its token"
        case signIn = "Sign in again. Run gh auth login, then choose Edit, Replace and Use gh’s"
        case away = "Couldn’t ask GitLab"
        case connect = "Connect that GitLab server first."
        case link = "Paste a link to a project, branch, merge request, pipeline or job."
        case branch = "GitLab didn’t show the branch. Try a link to the branch instead."

        var isRefusal: Bool { self == .refused || self == .signIn }

        /// The same in the words of whoever was asked.
        public func words(on forge: Forge) -> String {
            guard forge == .github else { return rawValue }
            return switch self {
            case .refused: "GitHub doesn’t accept its token"
            case .signIn: rawValue
            case .away: "Couldn’t ask GitHub"
            case .connect: "Connect that GitHub server first."
            case .link: "Paste a link to a repository, branch, pull request or workflow run."
            case .branch: "GitHub didn’t show the branch. Try a link to the branch instead."
            }
        }
    }

    struct Link {
        let pin: Pin
        var lookup: String?
    }

    static func link(_ text: String, server: String) throws(Problem) -> Link {
        guard let root = Fetcher.webURL(server), let url = URL(string: text), url.user == nil, url.password == nil else { throw .link }
        guard Fetcher.isSameServer(server, text) else { throw .connect }
        let base = root.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard base.isEmpty || path.hasPrefix(base + "/") else { throw .connect }
        let parts = path.dropFirst(base.isEmpty ? 0 : base.count + 1).components(separatedBy: "/-/")
        guard let project = parts.first?.removingPercentEncoding else { throw .link }
        var ref: String?, lookup: String?
        if parts.count > 1 {
            let route = parts.dropFirst().joined(separator: "/-/").split(separator: "/", maxSplits: 1)
            let value = route.count == 2 ? route[1].removingPercentEncoding : nil
            switch route.first {
            case "tree", "commits":
                guard let value else { throw .link }
                ref = value
            case "pipelines" where route.count == 1:
                ref = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ref" }?.value
            case "merge_requests":
                guard let iid = value?.components(separatedBy: "/").first, iid.wholeMatch(of: /[0-9]+/) != nil else { throw .link }
                lookup = "mergeRequest(iid: \(quote(iid))) { sourceBranch }"
            case "pipelines", "jobs":
                guard let value, value.wholeMatch(of: /[0-9]+/) != nil else { throw .link }
                lookup = route.first == "jobs" ? "job(id: \"gid://gitlab/Ci::Build/\(value)\") { refName }" : "pipeline(id: \"gid://gitlab/Ci::Pipeline/\(value)\") { ref }"
            default: throw .link
            }
        }
        let pin = Pin(server: server, project: project, ref: ref)
        guard pin.isValid else { throw .link }
        return Link(pin: pin, lookup: lookup)
    }

    /// One branch, and not a pattern or whichever is the newest.
    private var isExact: Bool { ref?.contains("*") == false }

    func matches(_ value: String) -> Bool {
        guard let ref else { return true }
        // Only * is special. Match the two ends first so the last piece cannot overlap an earlier one.
        let parts = ref.components(separatedBy: "*")
        guard parts.count > 1 else { return ref == value }
        let start = parts[0], end = parts.last ?? ""
        guard value.hasPrefix(start), value.hasSuffix(end), value.count >= start.count + end.count else { return false }
        var rest = value.dropFirst(start.count).dropLast(end.count)
        for part in parts.dropFirst().dropLast() where !part.isEmpty {
            guard let range = rest.range(of: part) else { return false }
            rest = rest[range.upperBound...]
        }
        return true
    }

    /// The branches to choose from. What is built most often is usually what gets deployed, so that comes first and work in progress last.
    func choices(_ refs: [String], most: Int = .max) -> [Pin] {
        var kinds = [(name: String, refs: [String], count: Int)]()
        for ref in refs where ref.utf8.count <= 1024 && !ref.hasPrefix("refs/merge-requests/") {
            // Branches that only differ in their numbers are the same thing over time, such as one for each release.
            let prefix = ref.prefix { !$0.isNumber }
            let suffix = ref.dropFirst(prefix.count)
            let numbered = !prefix.isEmpty && !suffix.isEmpty && suffix.allSatisfy { $0.isNumber || "._-/".contains($0) }
            let name = numbered ? String(prefix) + "*" : ref
            if let i = kinds.firstIndex(where: { $0.name == name }) {
                kinds[i].count += 1
                if !kinds[i].refs.contains(ref) { kinds[i].refs.append(ref) }
            } else { kinds.append((name, [ref], 1)) }
        }
        let sorted = kinds.enumerated().sorted { (-$0.element.count, $0.offset) < (-$1.element.count, $1.offset) }.prefix(most).map(\.element)
        let names = sorted.flatMap { $0.refs.count > 1 ? [$0.name] + $0.refs.prefix(3) : $0.refs }
        return (names.map { Pin(server: server, project: project, ref: $0) } + [self]).filter(\.isValid)
    }

    func destination(_ path: String?) -> URL? {
        guard let path, path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"), path.utf8.count <= Fetcher.linkLimit,
              path.rangeOfCharacter(from: .controlCharacters) == nil, let root = Fetcher.webURL(server),
              let url = URL(string: path, relativeTo: root)?.absoluteURL, Fetcher.isSameServer(server, url.absoluteString) else { return nil }
        return Fetcher.webLink(url.absoluteString)
    }
}

// MARK: Asking GitLab

extension Pin {
    /// Each alias by id costs 39 (40 with project name). A branch costs 3 + 2 × 10 + 4 × 14 = 79:
    /// both the pipelines and jobs connections double the fields below them.
    static let branchesPerQuestion = 2
    static let bridgeFields = "kind downstreamPipeline { status } "
    static let fields = "id status ref createdAt finishedAt path commit { title } jobs(first: 100, retried: false) { pageInfo { hasNextPage } nodes { name status \(bridgeFields)stage { name } manualJob allowFailure startedAt finishedAt } }"

    static func quote(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(text)) ?? Data(), as: UTF8.self)
    }

    struct Project: Decodable {
        struct Build: Decodable { var refName: String? }
        var id: String?, name: String?, fullPath: String?, pipelines: GitLab.Answer.List<Pipeline>?, pipeline: Pipeline?, job: Build?
        var mergeRequest: Request?, mergeRequests: GitLab.Answer.List<Request>?
    }

    public typealias Answers = [Pin: Result<State, Problem>]
    public struct Source: Sendable {
        public typealias Get = @Sendable (String, [String: String]) async throws -> FetchReply
        let watch: Watch, secrets: any Secrets, get: Get
        public init(_ watch: Watch, secrets: any Secrets, get: @escaping Get) { (self.watch, self.secrets, self.get) = (watch, secrets, get) }

        var server: String { watch.source.address ?? "" }

        private var token: String? {
            guard case .gitlab = watch.source, GitLab.isSafe(server), !Task.isCancelled,
                  let value = secrets.headers(for: watch.id, at: server)?["PRIVATE-TOKEN"], !value.isEmpty else { return nil }
            return value
        }

        /// Decode each alias separately. Even an escaped copy of the token in a title disqualifies that answer.
        func ask(_ question: String) async throws(Problem) -> [String: Data] {
            guard let token, !Forge.contains(token, in: question),
                  let reply = try? await GitLab.jobReply("{ \(question) }", server: server, get: { try await get($0, ["PRIVATE-TOKEN": token]) }) else { throw .away }
            if [401, 403].contains(reply.status) { throw .refused }
            guard (200..<300).contains(reply.status), let answers = GitLab.aliases(reply.body, token: token) else { throw .away }
            return answers
        }

        /// One bad answer costs only its own pin.
        func projects<Key: Hashable & Sendable>(_ pins: [Key], batchSize: Int = 4, path: (Key) -> String, field: (Key) -> String) async -> [Key: Result<Data, Problem>] {
            await withTaskGroup(of: [Key: Result<Data, Problem>].self) { group in
                for start in stride(from: 0, to: pins.count, by: batchSize) {
                    let batch = pins[start...].prefix(batchSize)
                    let query = batch.enumerated().map { i, pin in "p\(i): project(fullPath: \(quote(path(pin)))) { name \(field(pin)) }" }.joined(separator: " ")
                    group.addTask {
                        var results = [Key: Result<Data, Problem>]()
                        do {
                            let data = try await ask(query)
                            for (i, pin) in batch.enumerated() {
                                results[pin] = data["p\(i)"].map { .success($0) } ?? .failure(.away)
                            }
                        } catch { for pin in batch { results[pin] = .failure(error as? Problem ?? .away) } }
                        return results
                    }
                }
                var results = [Key: Result<Data, Problem>]()
                for await part in group { results.merge(part) { _, new in new } }
                return results
            }
        }

        @concurrent public func look(_ pins: [Pin]) async -> Answers {
            let pins = pins.filter { $0.server == server && $0.isValid }
            let patterns = pins.filter { $0.ref?.contains("*") == true }
            var answers = Answers(), ids = [Pin: String]()
            // A pattern needs a cheap first pass to find the right id.
            for finding in [true, false] {
                let asking = finding ? patterns : pins.filter { answers[$0] == nil }
                guard !asking.isEmpty else { continue }
                let results = await projects(asking, batchSize: finding ? 4 : Pin.branchesPerQuestion, path: \.project) { pin in
                    if finding { return "pipelines(first: 100) { nodes { id ref } }" }
                    if let id = ids[pin] { return "pipeline(id: \(quote(id))) { \(Pin.fields) }" }
                    return "pipelines(\(pin.ref.map { "ref: \(quote($0)), " } ?? "")first: 1) { nodes { \(Pin.fields) } }"
                }
                for (pin, result) in results {
                    let data: Data
                    switch result {
                    case .failure(let error): answers[pin] = .failure(error); continue
                    case .success(let value): data = value
                    }
                    if data == Data("null".utf8) {
                        answers[pin] = .success(State(word: "Not found", note: "GitLab doesn’t show it to this token")); continue
                    }
                    answers[pin] = .failure(.away)
                    guard let project = try? JSONDecoder().decode(Project.self, from: data) else { continue }
                    let name = clean(project.name, 60)
                    var pipeline = project.pipeline
                    if ids[pin] == nil {
                        guard let nodes = project.pipelines?.nodes, !nodes.contains(where: { $0?.ref == nil }) else { continue }
                        // Asked for a branch, GitLab also counts the pipelines of its merge request, which go by another name.
                        pipeline = nodes.compactMap { $0 }.first { pin.isExact || pin.matches($0.ref ?? "") }
                        if pipeline == nil, finding || nodes.isEmpty { answers[pin] = .success(State(word: "No pipeline yet", name: name)); continue }
                    }
                    guard let pipeline, let ref = pipeline.ref, pin.isExact || pin.matches(ref) else { continue }
                    if finding {
                        guard let id = pipeline.id, id.wholeMatch(of: /gid:\/\/gitlab\/Ci::Pipeline\/\d+/) != nil else { continue }
                        ids[pin] = id
                        answers[pin] = nil
                        continue
                    }
                    guard pipeline.status != nil, let jobs = pipeline.jobs?.nodes, !jobs.contains(where: { $0 == nil }) else { continue }
                    var state = judge(pipeline, legacy: GitLab.needsOlderFields(server))
                    (state.name, state.link) = (name, pin.destination(pipeline.path))
                    state.request = pin.requestLink(ref: ref)
                    state.ref = clean(pin.isExact ? pin.ref : Pin.number(ref).map { "!" + $0 } ?? ref, 80)
                    answers[pin] = .success(state)
                }
            }
            return answers
        }

        @concurrent public func choices(_ text: String) async throws(Problem) -> [Pin] {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let fields = "id fullPath name pipelines(first: 30) { nodes { ref } }"
            if text.contains("://") {
                let link = try Pin.link(text, server: server), pin = link.pin
                if let ref = pin.ref {
                    guard let token, !Forge.contains(token, in: ref), !Forge.contains(token, in: pin.project) else { throw .away }
                    return [pin]
                }
                let result = try await ask("project(fullPath: \(quote(pin.project))) { \(link.lookup ?? fields) }")
                guard let data = result["project"], let project = try? JSONDecoder().decode(Project.self, from: data) else { throw .branch }
                if link.lookup == nil { return pin.choices(project.pipelines?.all.compactMap(\.ref) ?? []) }
                let branch = Pin(server: server, project: pin.project, ref: project.mergeRequest?.sourceBranch ?? project.pipeline?.ref ?? project.job?.refName)
                guard branch.ref != nil, branch.isValid else { throw .branch }
                return [branch]
            }
            let ids = knownIDs
            let projects = try await list(fields, search: text)
            // GitLab answers in an order of its own. Where somebody has started something last comes first.
            func place(_ project: Project) -> Int { ids.firstIndex(of: project.id ?? "") ?? ids.count }
            var seen = Set<String>(), choices = [[Pin]]()
            for project in projects.enumerated().sorted(by: { (place($0.element), $0.offset) < (place($1.element), $1.offset) }).map(\.element) {
                guard let path = project.fullPath, seen.insert(path).inserted else { continue }
                choices.append(Pin(server: server, project: path).choices(project.pipelines?.all.compactMap(\.ref) ?? [], most: text.isEmpty ? 5 : .max))
            }
            // The likely one of each project on top, so that nobody has to look for it. Everything else follows after that.
            let likely = text.isEmpty ? choices.prefix(Pin.likely).compactMap(\.first) : []
            return likely + choices.flatMap { $0 }.filter { !likely.contains($0) }
        }
    }
}
