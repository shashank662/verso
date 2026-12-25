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
    }

    // MARK: Reading the names of steps

    private struct Step {
        let job: Job, place: String?, deploys: Bool, builds: Bool, excluded: Bool, fallback: Bool, removes: Bool, gate: Bool
        var production: Bool? { place.map { $0 == "production" } }
        var name: String { clean(job.name, 70) }
        var failed: Bool { job.status == "FAILED" && (job.allowFailure != true || job.manualJob == true) }
        var waits: Bool { job.status == "MANUAL" }

        init(_ job: Job) {
            self.job = job
            // A reusable workflow's caller can name the environment, but only the last job says what ran.
            let parts = job.name.components(separatedBy: " / ")
            let words = Self.words(parts.last ?? ""), stage = Self.words(job.stage?.name ?? "")
            let keys = Set(words)
            place = Self.place(words) ?? parts.dropLast().reversed().compactMap { Self.place(Self.words($0)) }.first ?? Self.place(stage)
            removes = !keys.isDisjoint(with: Self.removal)
            gate = !keys.isDisjoint(with: Self.gates) || zip(words, words.dropFirst()).contains { $0 == "pre" && ["deploy", "deployment"].contains($1) }
            deploys = !keys.isDisjoint(with: ["deploy", "deployment", "redeploy"])
                || (keys.contains("helm") && !keys.isDisjoint(with: ["upgrade", "install"]))
                || (keys.contains("apply") && !keys.isDisjoint(with: ["terraform", "terragrunt", "kubectl", "kubernetes", "k8s"]))
                || (keys.contains("sync") && !keys.isDisjoint(with: ["argo", "argocd"]))
                || (keys.isSuperset(of: ["docker", "compose", "up"]))
            fallback = !keys.isDisjoint(with: ["release", "publish", "rollout", "promote", "ship", "upload", "pages"])
            builds = !deploys && !fallback && !keys.isDisjoint(with: ["build", "compile", "package", "image", "docker"])
            // An environment by itself is a common name for a manual deployment. An arbitrary action
            // mentioning that environment (e.g. npm-install-prod) tells us far less.
            let bare = Self.place(words) != nil && (words.count == 1 || words.count == 2 && ["pre", "non"].contains(words.first))
            excluded = removes || gate || !keys.isDisjoint(with: Self.never) || !deploys && stage.contains(where: Self.never.contains)
                || !(deploys || fallback || builds || bare)
        }

        static func words(_ name: String) -> [String] {
            name.replacingOccurrences(of: "(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", with: " ", options: .regularExpression)
                .split { !$0.isLetter && !$0.isNumber }.map { String($0.lowercased().reversed().drop(while: \.isNumber).reversed()) }
        }

        static let removal: Set<String> = ["destroy", "delete", "remove", "rollback", "revert", "uninstall", "undo", "down", "cleanup", "stop", "undeploy", "teardown"]
        static let gates: Set<String> = ["approve", "approval", "gate", "prepare", "preparation", "preflight", "post", "wait", "dry", "dryrun"]
        static let never: Set<String> = Set(["test", "tests", "e2e", "lint", "check", "validate", "verify", "scan", "audit", "smoke", "sanity", "regression", "coverage", "notify", "plan", "status", "diff", "template", "init"]).union(removal)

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

    /// A manual step can fail without turning the pipeline red. A build can also be the whole deployment.
    static func judge(_ pipeline: Pipeline) -> State {
        if pipeline.jobs?.pageInfo?.hasNextPage == true {
            // One out of sight might be the one that failed. All that is certain is how the pipeline itself is doing.
            var whole = pipeline
            whole.jobs = nil
            var state = judge(whole)
            state.note = "It has too many jobs to tell more"
            return state
        }
        let steps = (pipeline.jobs?.all ?? []).map(Step.init), status = pipeline.status ?? "UNKNOWN"
        let possible = steps.filter { !$0.excluded }
        // A named build is evidence only in the absence of a deployment, even one without a place.
        let actions = possible.filter { !$0.builds }
        let deciding = actions.isEmpty ? possible.filter { $0.place != nil } : actions.filter { step in
            !step.fallback || step.job.status != "SUCCESS" || !actions.contains { $0.deploys && $0.place == step.place }
        }
        let before = steps.filter { step in step.production == nil || deciding.isEmpty || deciding.contains { $0.production == step.production } }
        let active = ["PENDING", "RUNNING", "PREPARING", "WAITING_FOR_RESOURCE", "WAITING_FOR_CALLBACK", "CANCELING", "CANCELLING"]
        let known = active + ["SUCCESS", "FAILED", "SKIPPED", "CANCELED", "CANCELLED", "MANUAL", "CREATED", "SCHEDULED"]
        func date(_ text: String?) -> Date? { text.flatMap { try? Date($0, strategy: .iso8601) } }
        func state(_ word: String, _ mark: State.Mark = .none, _ note: String = "", _ jobs: [Step] = [], at time: String? = nil) -> State {
            var seen = Set<String>()
            let places = jobs.compactMap(\.place).filter { seen.insert($0).inserted }.joined(separator: " and ")
            return State(word: word, mark: mark, note: note, place: places, since: date(time) ?? date(pipeline.createdAt), ref: clean(pipeline.ref, 80), title: clean(pipeline.commit?.title, 120))
        }
        guard known.contains(status), deciding.allSatisfy({ known.contains($0.job.status) }) else {
            let plain = clean(status, 20).lowercased().replacingOccurrences(of: "_", with: " ")
            return state(plain.prefix(1).uppercased() + plain.dropFirst())
        }
        let canUseBuild = status == "SUCCESS" && !steps.contains { $0.gate || $0.removes || $0.failed }
        let running = deciding.filter { active.contains($0.job.status) }, failed = deciding.filter { $0.job.status == "FAILED" }, passed = deciding.filter { $0.job.status == "SUCCESS" && (!$0.builds || canUseBuild) }
        if let step = running.first { return state("Deploying", .going, "", running, at: step.job.startedAt) }
        if let step = failed.first, passed.isEmpty { return state("Deploy failed", .bad, "\(step.name) failed", failed, at: step.job.finishedAt) }
        if let step = passed.first {
            func samePlace(_ other: Step) -> Bool { passed.contains { $0.place == nil || other.place == nil || $0.place == other.place } }
            if let removed = steps.first(where: { $0.removes && $0.job.status == "SUCCESS" && samePlace($0) }) {
                return state("Not deployed", .none, "\(removed.name) passed", passed, at: removed.job.finishedAt)
            }
            if let broken = failed.first ?? steps.first(where: { $0.failed && ($0.gate || !$0.excluded && $0.place != nil) }) {
                return state("Partly deployed", .bad, "\(broken.name) failed", passed, at: step.job.finishedAt)
            }
            if let missing = steps.first(where: { other in
                samePlace(other) && (other.gate || !other.excluded && (!other.builds || other.place != nil))
                    && other.job.status != "SUCCESS" && other.job.status != "FAILED"
            }) {
                let cancelled = missing.job.status.hasPrefix("CANCEL"), skipped = missing.job.status == "SKIPPED"
                let why = cancelled ? "was cancelled" : skipped ? "was skipped" : "waits to be started"
                return state("Partly deployed", cancelled || skipped ? .none : .waiting, "\(missing.name) \(why)", passed, at: step.job.finishedAt)
            }
            if status == "FAILED" && !steps.contains(where: { $0.failed && $0.excluded }) { return state("Failed", .bad, at: pipeline.finishedAt) }
            if status.hasPrefix("CANCEL") || status == "SKIPPED" { return state(status == "SKIPPED" ? "Skipped" : "Cancelled") }
            let trouble = steps.first(where: \.failed), build = passed.first { $0.builds && !$0.deploys }
            let note = trouble.map { "\($0.name) failed" } ?? build.map { "\($0.name) passed" } ?? deciding.first(where: \.waits).map { "\($0.name) waits to be started" } ?? ""
            return state("Deployed", .good, note, passed, at: step.job.finishedAt)
        }
        let alone = deciding.isEmpty
        if let step = before.first(where: \.failed) { return state(alone ? "Failed" : "Not deployed", .bad, "\(step.name) failed", deciding, at: step.job.finishedAt) }
        if status == "FAILED" { return state("Failed", .bad, at: pipeline.finishedAt) }
        let underway = before.first { active.contains($0.job.status) }
        if active.contains(status) || status == "CREATED" || underway != nil {
            return state(alone ? "Running" : "Building", .going, underway.map { "\($0.name) is running" } ?? "", deciding, at: underway?.job.startedAt)
        }
        if status == "SUCCESS", deciding.allSatisfy({ $0.builds && $0.job.status == "SUCCESS" }) { return pipeline.jobs == nil ? state("Passed") : state("Passed", .good, "No deploy step in it") }
        if let step = before.first(where: { $0.waits && $0.builds && !$0.deploys }) ?? before.first(where: \.waits) {
            return state(alone ? "Waiting" : "Not deployed yet", .waiting, "\(step.name) waits to be started", deciding)
        }
        if ["MANUAL", "SCHEDULED"].contains(status) { return state(alone ? "Waiting" : "Not deployed yet", .waiting, "", deciding) }
        let cancelled = status.hasPrefix("CANCEL") || deciding.contains { $0.job.status.hasPrefix("CANCEL") }
        if alone { return state(cancelled ? "Cancelled" : "Skipped") }
        return state("Not deployed", .none, cancelled ? "It was cancelled" : "It was skipped", deciding)
    }
}

// MARK: Links and branches

extension Pin {
    public enum Problem: String, Error {
        case refused = "GitLab doesn’t accept its token"
        case away = "Couldn’t ask GitLab"
        case connect = "Connect that GitLab server first."
        case link = "Paste a link to a project, branch, merge request, pipeline or job."
        case branch = "GitLab didn’t show the branch. Try a link to the branch instead."

        /// The same in the words of whoever was asked.
        public func words(on forge: Forge) -> String {
            guard forge == .github else { return rawValue }
            return switch self {
            case .refused: "GitHub doesn’t accept its token"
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
        for ref in refs where !ref.hasPrefix("refs/merge-requests/") {
            // Branches that only differ in their numbers are the same thing over time, such as one for each release.
            let name = ref.wholeMatch(of: /(\D+)[\d._\-\/]+/).map { $0.1 + "*" } ?? ref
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
        guard let path, path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"), path.utf8.count < 2048,
              path.rangeOfCharacter(from: .controlCharacters) == nil, let root = Fetcher.webURL(server),
              let url = URL(string: path, relativeTo: root)?.absoluteURL, Fetcher.isSameServer(server, url.absoluteString) else { return nil }
        return url
    }
}

// MARK: Asking GitLab

extension Pin {
    /// Everything the verdict needs. With four of these a question stays well under GitLab’s limit.
    static let fields = "id status ref createdAt finishedAt path commit { title } jobs(first: 100, retried: false) { pageInfo { hasNextPage } nodes { name status stage { name } manualJob allowFailure startedAt finishedAt } }"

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
            guard let token, !question.contains(token), let address = GitLab.address(server, "{ \(question) }"), !Task.isCancelled,
                  let reply = try? await get(address, ["PRIVATE-TOKEN": token]) else { throw .away }
            if [401, 403].contains(reply.status) { throw .refused }
            guard (200..<300).contains(reply.status), let answer = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  let data = answer["data"] as? [String: Any] else { throw .away }
            let broken = (answer["errors"] as? [[String: Any]] ?? []).compactMap { ($0["path"] as? [Any])?.first as? String }
            func unsafe(_ value: Any) -> Bool {
                if let text = value as? String { return text.contains(token) }
                if let items = value as? [Any] { return items.contains(where: unsafe) }
                return (value as? [String: Any])?.values.contains(where: unsafe) == true
            }
            return data.filter { !broken.contains($0.key) && !unsafe($0.value) }.compactMapValues { try? JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) }
        }

        /// Four projects leave room under GitLab’s limit. One bad answer costs only its own pin.
        func projects<Key: Hashable & Sendable>(_ pins: [Key], path: (Key) -> String, field: (Key) -> String) async -> [Key: Result<Data, Problem>] {
            await withTaskGroup(of: [Key: Result<Data, Problem>].self) { group in
                for start in stride(from: 0, to: pins.count, by: 4) {
                    let batch = pins[start...].prefix(4)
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
                let results = await projects(asking, path: \.project) { pin in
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
                    var state = judge(pipeline)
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
                    guard let token, !ref.contains(token), !pin.project.contains(token) else { throw .away }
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
