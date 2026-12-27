import Foundation

public struct GitHubMemory: Hashable, Codable, Sendable {
    public var account: String
    public var askedAt: Date?
    public var projects: [String]?
    public var reviews: [Int]?
    struct Run: Hashable, Codable, Sendable { let project: String, id: Int }
    var following: [Run]?
    var remaining: [String]?
    /// What is said on the user's own pull requests. nil until the first complete look at them.
    public var talks: [String: Talk]?
    var waiting: [String]?
    /// The first unanswered question about each build's jobs, in server time.
    var held: [String: Date]?
}

private extension Pin.Person {
    init(login: String) { username = Pin.clean(login, 100); name = username }
}

public enum GitHub {
    static let jobsPerPage = 100
    static let jobsPath = "/jobs?per_page=\(jobsPerPage)"

    /// The token goes with every question as a header like any other, and is kept in the Keychain in the same way.
    public static func headers(_ token: String) -> [String: String] { ["Authorization": "Bearer " + token] }
    public static func token(in headers: [String: String]?) -> String? {
        guard let value = headers?["Authorization"], value.hasPrefix("Bearer ") else { return nil }
        let token = value.dropFirst(7).trimmingCharacters(in: .whitespaces)
        return token.isEmpty ? nil : token
    }

    static func isServer(_ server: String) -> Bool {
        guard GitLab.isSafe(server), let url = Fetcher.webURL(server), url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return url.path().trimmingCharacters(in: ["/"]).isEmpty
    }

    static func requestLink(_ html: String?, _ request: String) -> String {
        guard let html, let url = Fetcher.webLink(html), let key = Store.requestKey(url),
              URL(string: request).flatMap(Store.requestKey) == key else { return request }
        return html
    }

    static func status(_ status: String, _ conclusion: String?) -> String {
        let word = status == "completed" ? conclusion ?? status : status
        switch word {
        case "success", "neutral": return "SUCCESS"
        case "failure", "timed_out", "startup_failure": return "FAILED"
        case "cancelled", "stale": return "CANCELED"
        case "action_required", "waiting": return "MANUAL"
        case "in_progress": return "RUNNING"
        case "queued", "requested", "pending": return "PENDING"
        default: return word.uppercased()
        }
    }

    struct Entry<Value: Decodable & Sendable>: Decodable, Sendable {
        let value: Value?
        init(from decoder: Decoder) { value = try? Value(from: decoder) }
    }
    struct User: Decodable {
        let login: String, type: String?
        var person: Pin.Person? { type == "Bot" || login.lowercased().hasSuffix("[bot]") || login.isEmpty ? nil : .init(login: login) }
    }
    fileprivate struct Repo: Decodable { let fullName: String, pushedAt: String? }
    fileprivate struct Run: Decodable {
        struct Commit: Decodable { let message: String? }
        struct Pull: Decodable { let number: Int }
        let id: Int, workflowId: Int?, headBranch: String?, headSha: String, status: String
        let event: String?, name: String?, conclusion: String?, displayTitle: String?, htmlUrl: String?
        let createdAt: String?, runStartedAt: String?, updatedAt: String?, runAttempt: Int?
        let headRepository: Repo?
        func belongs(to project: String) -> Bool {
            headRepository.map { $0.fullName.lowercased() == project.lowercased() } ?? (event != "pull_request")
        }
        let headCommit: Commit?, pullRequests: [Entry<Pull>]?, actor: User?

        /// Dispatching the same workflow again creates a new run, even for the same commit.
        static func latest(_ runs: [Run]) -> [Run] {
            func key(_ run: Run) -> String {
                let workflow = run.workflowId.map { "id:\($0)" } ?? run.name.map { "name:\($0)" } ?? "run:\(run.id)"
                return (run.headBranch ?? "") + "\n" + workflow + (run.event == "pull_request" ? "\nPR" : "")
            }
            let newest = Dictionary(runs.map { (key($0), $0.id) }, uniquingKeysWith: max)
            return runs.filter { newest[key($0)] == $0.id }
        }

        var counts: Bool {
            !["schedule", "issue_comment", "issues", "dynamic", "pull_request_target", "discussion", "watch", "label", "fork", "page_build", "status"].contains(event)
        }
        var valid: Bool {
            id > 0 && headBranch != "" && headSha.wholeMatch(of: /[0-9a-fA-F]{1,64}/) != nil
                && !status.isEmpty && (status != "completed" || conclusion?.isEmpty == false)
        }
        var word: String { GitHub.status(status, conclusion) }
        var title: String {
            let first = headCommit?.message?.prefix { !$0.isNewline } ?? ""
            return Pin.clean(first.isEmpty ? displayTitle : String(first), 120)
        }
        var number: Int? { pullRequests?.compactMap(\.value?.number).first { $0 > 0 } }
    }
    fileprivate struct Page: Decodable {
        let totalCount: Int?, workflowRuns: [Entry<Run>]
        var more: Bool { (totalCount ?? 0) > workflowRuns.count }
        var unreadable: Bool {
            workflowRuns.contains { entry in
                guard let run = entry.value else { return true }
                return run.counts && !run.valid
            }
        }
        var cutShort: Bool { more || unreadable }
        // GitHub can return null for a run outside any branch. It belongs to no pin.
        var all: [Run] {
            workflowRuns.compactMap(\.value).filter { $0.counts && $0.valid && $0.headBranch != nil }
        }
    }
    fileprivate struct Runs: Sendable {
        let all: [Run], cutShort: Bool
        var missing = false, unreadable = false
    }
    fileprivate struct Jobs: Decodable {
        struct Job: Decodable { let name: String, status: String, conclusion: String?, startedAt: String?, completedAt: String? }
        // A missing job could be the one that failed. Decode the whole page or retry the build.
        let totalCount: Int?, jobs: [Job]
    }

    /// All the workflows of one commit on one branch. A retry keeps its run id.
    fileprivate struct Build: Sendable {
        let pin: Pin
        var runs: [Run], previousID: String? = nil
        func known(_ seen: Set<String>) -> Bool {
            if seen.contains(id) || previousID.map(seen.contains) == true { return true }
            // Before waiting attempts had a mark, the same build could already have been announced.
            let waiting = hasManual
            if waiting && seen.contains(key(markWaiting: false)) { return true }
            // Earlier workflows can leave the 24-hour window while a later deployment is still in it.
            // A manual run can finish without changing its attempt number.
            let prefix = "\(pin.project):\(first.headSha):"
            let current = Set(attempts(markWaiting: true)), manual = status == "MANUAL"
            let unmarked = waiting ? Set(attempts(markWaiting: false)) : current
            return seen.contains { key in
                guard key.hasPrefix(prefix) else { return false }
                let parts = key.dropFirst(prefix.count).split(separator: ":")
                guard parts.count == 2, parts[1] == "SUCCESS" || parts[1] == "FAILED" || manual && parts[1] == "MANUAL" else { return false }
                let earlier = parts[0].split(separator: ",").map(String.init)
                return (parts[0].contains(Self.waitingMark) ? current : unmarked).isStrictSubset(of: earlier)
            }
        }
        var first: Run { runs[0] }
        var number: Int? { runs.compactMap(\.number).first }
        var started: String? { runs.compactMap(\.runStartedAt).min() ?? first.createdAt }
        var ended: String? { runs.compactMap(\.updatedAt).max() }
        var status: String {
            let words = Set(runs.map(\.word))
            if !words.isDisjoint(with: ["RUNNING", "PENDING"]) { return "RUNNING" }
            if words.contains("FAILED") { return "FAILED" }
            if words.contains("MANUAL") { return "MANUAL" }
            if words == ["SKIPPED"] { return "SKIPPED" }
            if words.contains("CANCELED") { return "CANCELED" }
            return "SUCCESS"
        }
        private static let waitingMark = "m"
        var hasManual: Bool { runs.contains { $0.word == "MANUAL" } }
        func attempts(markWaiting: Bool) -> [String] {
            runs.map { "\($0.id).\($0.runAttempt ?? 1)" + (markWaiting && $0.word == "MANUAL" ? Self.waitingMark : "") }
        }
        func key(markWaiting: Bool) -> String {
            "\(pin.project):\(first.headSha):\(attempts(markWaiting: markWaiting).sorted().joined(separator: ",")):\(status)"
        }
        var id: String { key(markWaiting: true) }
        var pipeline: Pin.Pipeline {
            Pin.Pipeline(id: id, ref: first.headBranch, status: status, createdAt: started, finishedAt: ended, commit: .init(title: first.title))
        }
    }

    public struct Source: PinSource {
        package let token: String
        private let server: String, login: String?, projects: [String], get: Pin.Source.Get
        private let desk = Desk()

        public init(server: String, token: String, login: String? = nil, projects: [String] = [], get: @escaping Pin.Source.Get) {
            (self.server, self.token, self.login, self.projects, self.get) = (server, token, login, projects, get)
        }

        /// The directory and the chooser can be open together. Share their questions, including ones still on the way.
        private actor Desk {
            var active = 0, waiting = [CheckedContinuation<Void, Never>]()
            var questions = [String: Task<Result<Data, Pin.Problem>, Never>]()
            var builds = [String: Build]()

            func enter() async {
                if active < 8 { active += 1 }
                else { await withCheckedContinuation { waiting.append($0) } }
            }
            var served: Date?, retryAfter: TimeInterval?
            func leave(_ date: Date?, wait: TimeInterval?) {
                if let wait, wait > 0 { retryAfter = max(retryAfter ?? 0, wait) }
                if let date { served = date }
                if waiting.isEmpty { active -= 1 } else { waiting.removeFirst().resume() }
            }
            func read(_ path: String, _ work: @escaping @Sendable () async -> Result<Data, Pin.Problem>) async -> Result<Data, Pin.Problem> {
                if let task = questions[path] { return await task.value }
                let task = Task { await work() }
                questions[path] = task
                let result = await task.value
                if case .failure = result { questions[path] = nil }
                return result
            }
            func remember(_ list: [Build]) { for build in list { builds[build.id] = build } }
        }

        var retryAfter: TimeInterval? { get async { await desk.retryAfter } }
        var root: String { server.hasSuffix("/") ? String(server.dropLast()) : server }
        private var api: String {
            if Fetcher.isSameServer(server, "https://github.com") { return "https://api.github.com" }
            // A company in GitHub’s own cloud has an address of its own for this. A server of its own has a folder.
            if let host = Fetcher.webURL(server)?.host()?.lowercased(), host.hasSuffix(".ghe.com") { return "https://api." + host }
            return root + "/api/v3"
        }
        private func safe(_ text: String) -> Bool { !token.isEmpty && !Forge.contains(token, in: text) }
        private func valid(_ pin: Pin) -> Bool { pin.server == server && pin.isValid && pin.project.split(separator: "/").count == 2 }
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? "" }

        private func read(_ path: String, missing: Bool) async -> Result<Data, Pin.Problem> {
            let address = api + path
            guard GitHub.isServer(server), safe(address), !Task.isCancelled else { return .failure(.away) }
            let headers = ["Authorization": "Bearer " + token, "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"]
            await desk.enter()
            let waiting = await desk.retryAfter != nil
            let reply = Task.isCancelled || waiting ? nil : try? await get(address, headers)
            await desk.leave(reply?.date, wait: reply?.retryAfter)
            guard let reply else { return .failure(.away) }
            if reply.status == 401 { return .failure(GitHubSignIn.fromGh(token) ? .signIn : .refused) }
            if reply.status == 403 {
                if reply.rateLimited || reply.retryAfter != nil || reply.text.localizedCaseInsensitiveContains("rate limit") { return .failure(.away) }
                // One project that is closed to this token says nothing about the others. It is as good as gone.
                guard path.hasPrefix("/repos/") else { return .failure(.refused) }
                return missing ? .success(Data("null".utf8)) : .failure(.away)
            }
            if reply.status == 404 && missing { return .success(Data("null".utf8)) }
            guard (200..<300).contains(reply.status), reply.status != 206, reply.body.range(of: Data(token.utf8)) == nil,
                  let json = try? JSONSerialization.jsonObject(with: reply.body) else { return .failure(.away) }
            return Forge.contains(token, inJSON: json) ? .failure(.away) : .success(reply.body)
        }

        func ask<T: Decodable>(_ path: String, shared: Bool = false, missing: Bool = false) async throws(Pin.Problem) -> T {
            let result = shared ? await desk.read(path) { await read(path, missing: false) } : await read(path, missing: missing)
            let data = try result.get()
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            guard let answer = try? decoder.decode(T.self, from: data) else { throw .away }
            return answer
        }

        func many<Key: Hashable & Sendable, Value: Sendable>(_ keys: [Key], _ work: @escaping @Sendable (Key) async throws -> Value) async -> [Key: Result<Value, Pin.Problem>] {
            await withTaskGroup(of: (Key, Result<Value, Pin.Problem>).self) { group in
                for key in Set(keys) {
                    group.addTask {
                        do { return (key, .success(try await work(key))) }
                        catch { return (key, .failure(error as? Pin.Problem ?? .away)) }
                    }
                }
                var answers = [Key: Result<Value, Pin.Problem>]()
                for await (key, answer) in group { answers[key] = answer }
                return answers
            }
        }
    }
}

// MARK: Branches and their steps

extension GitHub.Source {
    /// A busy project can fill a whole page with scheduled jobs and reports on issues.
    private func runs(_ path: String, events: [String] = ["push", "pull_request", "workflow_dispatch"],
                      shared: Bool = false, missing: Bool = false) async throws(Pin.Problem) -> GitHub.Runs {
        let first: GitHub.Page? = try await ask(path, shared: shared, missing: missing)
        guard let first else { return .init(all: [], cutShort: false, missing: true) }
        var all = first.all, short = first.cutShort, unreadable = first.unreadable
        if !events.isEmpty, first.more, first.workflowRuns.contains(where: { $0.value?.counts == false }) {
            let answers = await many(events) { event -> GitHub.Page in
                try await ask(path + "&event=" + event, shared: shared)
            }
            // Only the pages for the events we asked for can tell us how much is missing.
            short = false
            for event in events {
                guard let answer = answers[event] else { throw .away }
                let page = try answer.get()
                short = short || page.cutShort
                unreadable = unreadable || page.unreadable
                all += page.all
            }
        }
        var seen = Set<Int>()
        let sorted = all.filter { seen.insert($0.id).inserted }.sorted { ($0.createdAt ?? $0.runStartedAt ?? "") > ($1.createdAt ?? $1.runStartedAt ?? "") }
        return .init(all: sorted, cutShort: short || unreadable, unreadable: unreadable)
    }

    private func builds(_ project: String, _ runs: GitHub.Runs) -> [GitHub.Build] {
        let all = runs.all.filter { $0.belongs(to: project) }
        func key(_ run: GitHub.Run) -> String { run.headSha + ":" + (run.headBranch ?? "") }
        let groups = Dictionary(grouping: all, by: key)
        var seen = Set<String>()
        return all.compactMap { run in
            let pin = Pin(server: server, project: project, ref: run.headBranch)
            guard seen.insert(key(run)).inserted, valid(pin), let group = groups[key(run)] else { return nil }
            var build = GitHub.Build(pin: pin, runs: group)
            let latest = GitHub.Run.latest(group)
            if latest.count != group.count {
                // Older versions remembered every run, including the ones since replaced.
                build.previousID = build.key(markWaiting: false)
                build.runs = latest
            }
            return build
        }
    }

    private func link(_ html: String?, _ path: String) -> URL? {
        if let html, let url = Fetcher.webLink(html), Fetcher.isSameServer(server, html) { return url }
        return Fetcher.webLink(root + "/" + path)
    }

    private func checks(_ runs: [GitHub.Run], in project: String) -> URL? {
        guard let run = runs.first else { return nil }
        return runs.count == 1 ? link(run.htmlUrl, "\(project)/actions/runs/\(run.id)") : link(nil, "\(project)/commit/\(run.headSha)/checks")
    }

    private func state(_ build: GitHub.Build, _ pipeline: Pin.Pipeline) -> Pin.State {
        var state = Pin.judge(pipeline)
        let project = build.pin.project
        state.name = Pin.clean(build.pin.name, 60)
        state.link = checks(build.runs, in: project)
        if let number = build.number {
            state.request = link(nil, "\(project)/pull/\(number)")
            state.ref = "#\(number)"
        }
        return state
    }

    private func steps(_ build: GitHub.Build) async throws(Pin.Problem) -> Pin.Pipeline {
        let runs = Array(build.runs.prefix(10))
        var pipeline = build.pipeline, jobs = [Pin.Job](), more = build.runs.count > runs.count
        let answers = await many(runs.map(\.id)) { id -> GitHub.Jobs in
            try await ask("/repos/\(build.pin.project)/actions/runs/\(id)\(GitHub.jobsPath)")
        }
        for case .failure(let error) in answers.values where error.isRefusal { throw error }
        for run in runs {
            guard let answer = try answers[run.id]?.get() else { throw .away }
            let count = answer.totalCount ?? answer.jobs.count
            guard count > GitHub.jobsPerPage || count == answer.jobs.count else { throw .away }
            more = more || count > GitHub.jobsPerPage
            for job in answer.jobs {
                guard !job.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !job.status.isEmpty,
                      job.status != "completed" || job.conclusion?.isEmpty == false else { throw .away }
                let status = GitHub.status(job.status, job.conclusion)
                jobs.append(Pin.Job(name: job.name, status: status, stage: nil, manualJob: status == "MANUAL",
                                    allowFailure: false, startedAt: job.startedAt, finishedAt: job.completedAt, workflow: run.name))
            }
        }
        pipeline.jobs = .init(nodes: jobs, pageInfo: .init(hasNextPage: more))
        return pipeline
    }

    @concurrent public func look(_ pins: [Pin]) async -> Pin.Answers {
        await many(pins.filter(valid)) { pin in
            let query = pin.ref.flatMap { $0.contains("*") ? nil : "branch=\(escape($0))&per_page=20" } ?? "per_page=50"
            let runs = try await runs("/repos/\(pin.project)/actions/runs?\(query)&exclude_pull_requests=true", events: ["push", "workflow_dispatch"], missing: true)
            guard !runs.unreadable else { throw Pin.Problem.away }
            guard !runs.missing else { return Pin.State(word: "Not found", note: "GitHub doesn’t show it to this token") }
            guard let build = builds(pin.project, runs).first(where: { pin.matches($0.first.headBranch ?? "") }) else {
                return Pin.State(word: "No pipeline yet", name: Pin.clean(pin.name, 60))
            }
            return try await state(build, steps(build))
        }
    }

    private func list(_ text: String = "") async throws(Pin.Problem) -> [String] {
        let repos: [GitHub.Entry<GitHub.Repo>] = try await ask("/user/repos?sort=pushed&per_page=\(text.isEmpty ? 12 : 100)", shared: true)
        return unique(projects + repos.compactMap(\.value?.fullName), matching: text, limit: 12)
    }

    private func unique(_ paths: [String], matching text: String = "", limit: Int) -> [String] {
        var seen = Set<String>()
        return Array(paths.filter {
            valid(Pin(server: server, project: $0)) && safe($0) && (text.isEmpty || $0.localizedCaseInsensitiveContains(text)) && seen.insert($0.lowercased()).inserted
        }.prefix(limit))
    }

    private func recent(_ project: String) async throws(Pin.Problem) -> [GitHub.Run] {
        try await runs("/repos/\(project)/actions/runs?per_page=15&exclude_pull_requests=true", events: ["push", "pull_request"], shared: true).all.filter { $0.belongs(to: project) }
    }

    /// Preserve the projects' order even when the last one answers first.
    private func collect<T: Sendable>(_ paths: [String], _ work: @escaping @Sendable (String) async throws -> [T]) async throws(Pin.Problem) -> [[T]] {
        let answers = await many(paths, work)
        var lists = [[T]]()
        for path in paths {
            if case .failure(let error) = answers[path], error.isRefusal { throw error }
            if case .success(let list) = answers[path] { lists.append(list) }
        }
        guard paths.isEmpty || !lists.isEmpty else { throw .away }
        return lists
    }

    @concurrent public func choices(_ text: String) async throws(Pin.Problem) -> [Pin] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard safe(text) else { throw .away }
        if text.contains("://") {
            let link = try GitHub.link(text, server: server), pin = link.pin
            if pin.ref != nil { return [pin] }
            if let lookup = link.lookup {
                struct Branch: Decodable {
                    struct Head: Decodable { let ref: String?, repo: GitHub.Repo? }
                    let headBranch: String?, head: Head?, headRepository: GitHub.Repo?, event: String?
                }
                let branch: Branch? = try await ask("/repos/\(pin.project)/\(lookup)", missing: true)
                let owner = branch?.headRepository ?? branch?.head?.repo
                guard owner.map({ $0.fullName.lowercased() == pin.project.lowercased() }) ?? (branch?.event != "pull_request") else { throw .branch }
                let found = Pin(server: server, project: pin.project, ref: branch?.headBranch ?? branch?.head?.ref)
                guard found.ref != nil, valid(found) else { throw .branch }
                return [found]
            }
            return try await pin.choices(recent(pin.project).compactMap(\.headBranch))
        }
        let choices = try await collect(list(text)) { path in
            try await Pin(server: server, project: path).choices(recent(path).compactMap(\.headBranch), most: text.isEmpty ? 5 : .max)
        }
        let likely = text.isEmpty ? choices.prefix(Pin.likely).compactMap(\.first) : []
        return likely + choices.flatMap { $0 }.filter { !likely.contains($0) }
    }

    @concurrent public func pipelines(_ username: String) async throws(Pin.Problem) -> [Pin.Row] {
        guard safe(username), !username.isEmpty else { throw .away }
        let all = try await collect(list()) { path in
            let runs = try await runs("/repos/\(path)/actions/runs?actor=\(escape(username))&per_page=10")
            return builds(path, runs)
        }.flatMap { $0 }
        let rows = all.map { build in
            Pin.Row(id: build.id, project: build.pin.project, pin: build.pin, author: nil, state: state(build, build.pipeline),
                    branch: build.first.headBranch ?? "", target: "", number: nil, date: Forge.date(build.first.createdAt ?? build.started))
        }
        let newest = Pin.Row.newest(rows, limit: 30)
        let ids = Set(newest.prefix(Pin.likely).map(\.id))
        await desk.remember(all.filter { ids.contains($0.id) })
        return newest
    }

    @concurrent public func jobs(_ rows: [Pin.Row]) async -> ([Pin.Row], Pin.Problem?) {
        let first = rows.indices.prefix(Pin.likely).filter { !rows[$0].isRequest }
        let builds = await desk.builds
        let answers = await many(first) { i in
            guard let build = builds[rows[i].id] else { throw Pin.Problem.away }
            return try await state(build, steps(build))
        }
        var result = rows, problem: Pin.Problem?
        for (i, answer) in answers {
            switch answer {
            case .success(let state): result[i].state = state
            case .failure(let error): if problem?.isRefusal != true { problem = error }
            }
        }
        return (result, problem)
    }

    @concurrent public func people() async throws(Pin.Problem) -> Pin.People {
        let me: GitHub.User = try await ask("/user", shared: true)
        let people = try await collect(list()) { path in try await self.recent(path).compactMap(\.actor?.person) }.flatMap { $0 }
        let groups = Dictionary(grouping: people, by: \.username)
        let recent = groups.values.sorted { (-$0.count, $0[0].name) < (-$1.count, $1[0].name) }.compactMap(\.first)
        return Pin.People(me: me.person, recent: recent)
    }
}

extension GitHub {
    static func link(_ text: String, server: String) throws(Pin.Problem) -> Pin.Link {
        guard let url = URL(string: text), url.user == nil, url.password == nil else { throw .link }
        guard Fetcher.isSameServer(server, text) else { throw .connect }
        var parts = url.path().components(separatedBy: "/")
        if parts.last == "" { parts.removeLast() }
        guard parts.count >= 3, parts[0].isEmpty, let project = parts[1...2].joined(separator: "/").removingPercentEncoding,
              project.split(separator: "/", omittingEmptySubsequences: false).count == 2 else { throw .link }
        let route = Array(parts.dropFirst(3))
        var ref: String?, lookup: String?
        func number(_ text: String) -> Bool { text.wholeMatch(of: /[0-9]+/) != nil && (Int(text) ?? 0) > 0 }
        switch route.first {
        case nil: break
        case "tree", "commits":
            guard let branch = route.dropFirst().joined(separator: "/").removingPercentEncoding else { throw .link }
            ref = branch
        case "pull" where route.count >= 2 && number(route[1]): lookup = "pulls/" + route[1]
        case "actions" where route.count == 1 || (route.count == 3 && route[1] == "workflows" && !route[2].isEmpty):
            let query = URLComponents(string: text.replacingOccurrences(of: "+", with: "%20"))?.queryItems?.first { $0.name == "query" }?.value
            if let branch = query?.split(separator: " ").first(where: { $0.hasPrefix("branch:") }) { ref = String(branch.dropFirst(7)) }
        case "actions" where (route.count == 3 || (route.count == 5 && route[3] == "job" && number(route[4]))) && route[1] == "runs" && number(route[2]):
            lookup = "actions/runs/" + route[2]
        default: throw .link
        }
        let pin = Pin(server: server, project: project, ref: ref)
        guard pin.isValid else { throw .link }
        return Pin.Link(pin: pin, lookup: lookup)
    }
}

// MARK: Open pull requests

extension GitHub {
    struct Issue: Decodable {
        let id: Int?, number: Int, title: String?, user: User?, htmlUrl: String?, repositoryUrl: String?, updatedAt: String?
    }
    struct Search: Decodable {
        let totalCount: Int?, incompleteResults: Bool?, items: [Entry<Issue>]
        var cutShort: Bool { incompleteResults == true || (totalCount ?? 0) > items.count || items.contains { $0.value == nil } }
    }
    fileprivate struct Pull: Decodable {
        struct Side: Decodable { let ref: String, sha: String?, repo: Repo? }
        let number: Int, title: String, user: User?, htmlUrl: String?, updatedAt: String?, draft: Bool?, head: Side, base: Side

        func verdict(_ runs: [Run]) -> Pin.State {
            if draft == true { return .init(word: "Draft") }
            let words = Set(runs.map(\.word))
            if words.contains("FAILED") { return .init(word: "Failed", mark: .bad) }
            if !words.isDisjoint(with: ["RUNNING", "PENDING"]) { return .init(word: "Running", mark: .going) }
            if words.contains("MANUAL") { return .init(word: "Waiting", mark: .waiting) }
            if words.contains("SUCCESS") { return .init(word: "Passed", mark: .good) }
            return .init(word: "Open")
        }
    }
}

extension GitHub.Source {
    func account(_ known: String?) async throws(Pin.Problem) -> String {
        if let known, !known.isEmpty {
            guard safe(known) else { throw .away }
            return known
        }
        let user: GitHub.User = try await ask("/user")
        guard !user.login.isEmpty else { throw .away }
        return user.login
    }

    /// Search supplies URLs, not repository names. Only keep a checked owner and name.
    func project(_ issue: GitHub.Issue) -> String? {
        guard issue.number > 0 else { return nil }
        if let address = issue.repositoryUrl, address.hasPrefix(api + "/repos/") {
            let path = String(address.dropFirst(api.count + 7))
            if valid(Pin(server: server, project: path)) { return path }
        }
        guard let html = issue.htmlUrl, let link = try? GitHub.link(html, server: server), link.lookup == "pulls/\(issue.number)" else { return nil }
        return link.pin.project
    }

    private func row(_ pull: GitHub.Pull, _ project: String, _ runs: [GitHub.Run]) -> Pin.Row? {
        guard pull.number > 0 else { return nil }
        let pin = Pin(server: server, project: project, ref: pull.head.ref)
        let same = pull.head.repo?.fullName == project && pull.base.repo?.fullName == project
        var state = pull.verdict(runs)
        state.name = Pin.clean(pin.name, 60)
        state.title = Pin.clean(pull.title, 160)
        state.ref = Pin.clean(pull.head.ref, 80)
        state.since = Forge.date(pull.updatedAt)
        state.request = link(pull.htmlUrl, "\(project)/pull/\(pull.number)")
        state.link = checks(runs, in: project)
        return Pin.Row(id: "\(project)#\(pull.number)", project: project, pin: same && valid(pin) ? pin : nil, author: pull.user?.person,
                       state: state, branch: Pin.clean(pull.head.ref, 1024), target: Pin.clean(pull.base.ref, 1024), number: "#\(pull.number)", date: state.since)
    }

    @concurrent public func requests(_ author: Pin.Author, search: String = "") async throws(Pin.Problem) -> [Pin.Row] {
        guard safe(search) else { throw .away }
        let paths: [String], wanted: Set<String>
        if author == .everyone {
            paths = try await list(search)
            wanted = []
        } else {
            let name: String, scope: [String]
            if case .person(let person) = author {
                name = person.username
                scope = try await list()
                if scope.isEmpty { return [] }
            } else {
                name = try await account(login)
                scope = []
            }
            guard !name.isEmpty, safe(name) else { throw .away }
            let query = "is:pr+is:open+archived:false+author:" + escape(name) + scope.map { "+repo:" + $0 }.joined()
            let answer: GitHub.Search = try await ask("/search/issues?q=\(query)&sort=updated&order=desc&per_page=30")
            let issues = answer.items.compactMap(\.value)
            paths = unique(issues.compactMap(project), limit: 8)
            wanted = Set(issues.compactMap { issue in project(issue).map { "\($0)#\(issue.number)" } })
        }
        let rows: [[Pin.Row]] = try await collect(paths) { path in
            let pulls: [GitHub.Entry<GitHub.Pull>] = try await ask("/repos/\(path)/pulls?state=open&sort=updated&direction=desc&per_page=\(author == .everyone ? 8 : 50)")
            let selected = pulls.compactMap(\.value).filter { author == .everyone || wanted.contains("\(path)#\($0.number)") }
            guard !selected.isEmpty else { return [] }
            let runs: GitHub.Runs
            do { runs = try await self.runs("/repos/\(path)/actions/runs?event=pull_request&per_page=30", events: []) }
            catch Pin.Problem.away { return selected.compactMap { row($0, path, []) } }
            var groups = Dictionary(grouping: runs.all, by: \.headSha).mapValues(GitHub.Run.latest)
            // At most one extra question per repository, for the commit that can straddle two pages.
            if runs.unreadable {
                groups = groups.filter { $0.value.contains { $0.word == "FAILED" } }
            } else if runs.cutShort, let sha = runs.all.last?.headSha, selected.contains(where: { $0.head.sha == sha }) {
                let partial = groups.removeValue(forKey: sha) ?? []
                do {
                    let page = try await self.runs("/repos/\(path)/actions/runs?event=pull_request&per_page=30&head_sha=\(sha)", events: [])
                    if !page.cutShort, page.all.allSatisfy({ $0.headSha == sha }) { groups[sha] = GitHub.Run.latest(page.all) }
                } catch Pin.Problem.away {}
                if groups[sha] == nil, partial.contains(where: { $0.word == "FAILED" }) { groups[sha] = partial }
            }
            return selected.compactMap { row($0, path, groups[$0.head.sha ?? ""] ?? []) }
        }
        return Pin.Row.newest(rows.flatMap { $0 }, limit: 40)
    }
}

// MARK: The user's own runs and reviews

extension GitHub.Source {
    /// The list is ordered by creation, not completion. An approval can come days later.
    private func ownRuns(_ project: String, actor: String, after: String, since: Date?) async throws(Pin.Problem) -> GitHub.Runs {
        let path = "/repos/\(project)/actions/runs?actor=\(escape(actor))&created=%3E%3D\(after)&per_page=30&exclude_pull_requests=true"
        let first = try await runs(path, missing: true)
        guard first.cutShort else { return first }
        var all = first.all, seen = Set(all.map(\.id))
        // Don't page through a project's entire history on a busy day.
        for number in 2...4 {
            if let since, let last = Forge.date(all.last?.createdAt), last <= since { return .init(all: all, cutShort: false) }
            let page: GitHub.Page
            do { page = try await ask(path + "&page=\(number)") }
            catch { if error.isRefusal { throw error }; break }
            let extra = page.all.filter { seen.insert($0.id).inserted }
            guard !extra.isEmpty else { break }
            all += extra
            if let total = page.totalCount, seen.count >= total { return .init(all: all, cutShort: false) }
            if page.workflowRuns.count < 30 { break }
        }
        return .init(all: all, cutShort: true)
    }

    private func activity(_ old: GitHubMemory?, name: String, repos: [GitHub.Entry<GitHub.Repo>], now: Date) async throws(Pin.Problem)
        -> (builds: [GitHub.Build], remaining: [String], following: [GitHubMemory.Run], whole: Bool) {
        let recent = repos.compactMap(\.value).filter { (Forge.date($0.pushedAt) ?? .distantPast) >= now.addingTimeInterval(-3 * 86400) }
        let following = (old?.following ?? []).filter { $0.id > 0 && valid(Pin(server: server, project: $0.project)) && safe($0.project) }
        // Complete a round before starting another. The busiest eight mustn't hide the ninth forever.
        let known = old?.projects ?? (old == nil ? projects : [])
        let active = unique(following.map(\.project), limit: 20)
        let queue = old?.remaining ?? (active + known + recent.map(\.fullName))
        // Reserve at least one place for the rest of the queue on every subsequent look.
        let paths = unique(Array(active.prefix(7)) + queue, limit: 50)
        let first = Array(paths.prefix(8)), remaining = Array(paths.dropFirst(8))
        let after = min(old?.askedAt ?? now, now).addingTimeInterval(-86400).formatted(.iso8601)
        let answers = await many(first) { path in try await ownRuns(path, actor: name, after: after, since: old?.askedAt) }
        var whole = remaining.isEmpty && !repos.contains { $0.value == nil }
        var groups = [String: [GitHub.Run]]()
        for path in first {
            if case .failure(let error) = answers[path], error.isRefusal { throw error }
            guard case .success(let runs) = answers[path] else { whole = false; continue }
            if runs.cutShort { whole = false }
            groups[path] = runs.all
        }
        let missing = following.filter { run in groups[run.project]?.contains { $0.id == run.id } != true }
        let extra = await many(Array(missing.filter { groups[$0.project] != nil }.prefix(30))) { key -> GitHub.Run? in
            try await ask("/repos/\(key.project)/actions/runs/\(key.id)", missing: true)
        }
        var later = [GitHubMemory.Run]()
        for key in missing {
            switch extra[key] {
            case .failure(let error) where error.isRefusal: throw error
            case .success(nil): break  // deleted
            case .success(let run?) where run.id == key.id && run.valid:
                if run.headBranch != nil { groups[key.project, default: []].append(run) }
            default:
                later.append(key)
                if first.contains(key.project) { whole = false }
            }
        }
        let all = first.flatMap { builds($0, .init(all: groups[$0] ?? [], cutShort: false)) }
        return (all, remaining, later, whole)
    }

    /// Pass the watch's seenItems so only a new finish needs a second trip for its jobs.
    @concurrent public func look(_ memory: GitHubMemory?, now: Date, known: [String]? = nil, comments: Bool = true) async throws(Pin.Problem) -> (finding: Finding, memory: GitHubMemory) {
        let name = try await account(nil)
        let old = memory?.account.lowercased() == name.lowercased() ? memory : nil
        let repos: [GitHub.Entry<GitHub.Repo>] = try await ask("/user/repos?sort=pushed&per_page=30")
        let activity = try await activity(old, name: name, repos: repos, now: now)
        let all = activity.builds
        var whole = activity.whole
        let query = "is:pr+is:open+archived:false+review-requested:" + escape(name)
        var reviews = [GitHub.Issue](), heardReviews = false, completeReviews = false
        do {
            let answer: GitHub.Search = try await ask("/search/issues?q=\(query)&sort=updated&per_page=20")
            reviews = answer.items.compactMap(\.value)
            heardReviews = true
            completeReviews = !answer.cutShort
            if answer.incompleteResults == true { whole = false }
        } catch {
            if error.isRefusal || (all.isEmpty && !whole) { throw error }
            whole = false
        }

        let finished = all.filter { ["SUCCESS", "FAILED", "MANUAL"].contains($0.status) }.sorted { ($0.ended ?? "") > ($1.ended ?? "") }
        let seen = Set(known ?? [])
        let familiar = finished.map { old == nil || $0.known(seen) }
        let new = finished.indices.filter { !familiar[$0] }
        let fresh = new + finished.indices.filter { finished[$0].status == "MANUAL" && familiar[$0] }
        @Sendable func item(_ build: GitHub.Build, _ pipeline: Pin.Pipeline) -> News {
            let start = Forge.date(build.started), end = Forge.date(build.ended)
            let duration = start.flatMap { start in end.map { $0.timeIntervalSince(start) } }
            let result = GitLab.Answer.Pipeline(id: build.id, status: build.status, ref: Pin.clean(build.first.headBranch, 80),
                                                duration: duration, finishedAt: build.ended, path: nil, commit: pipeline.commit)
            var item = GitLab.news(about: result, in: build.pin.name, root, pipeline, on: .github)
            item.id = build.id
            item.alert.link = checks(build.runs, in: build.pin.project)?.absoluteString
            if let number = build.number, let i = item.alert.details.firstIndex(where: { $0.label == "Branch" }) {
                item.alert.details[i] = Detail("For", "Pull request #\(number)")
            }
            return item
        }
        let jobs = await many(Array(fresh.prefix(30))) { i in try await item(finished[i], steps(finished[i])) }
        let served = await desk.served ?? now
        var following = activity.following
        func follow(_ build: GitHub.Build) {
            following += build.runs.map { GitHubMemory.Run(project: build.pin.project, id: $0.id) }
        }
        for build in all where build.status == "RUNNING" || build.hasManual { follow(build) }
        var news = [News](), held = [String: Date](), isHeld = false
        for (i, build) in finished.enumerated() {
            if case .failure(let error) = jobs[i], error.isRefusal { throw error }
            let known = familiar[i]
            var result: News
            if case .success(let answer) = jobs[i] { result = answer }
            else if !known, build.status != "FAILED", GitLab.waits(build.id, since: old?.held?[build.id], asked: jobs[i] != nil, served: served, held: &held) {
                isHeld = true
                if build.status != "MANUAL" { follow(build) }
                continue
            } else { result = item(build, build.pipeline) }
            result.isLate = known
            news.append(result)
        }

        var ids = [Int]()
        for review in reviews {
            guard let id = review.id, let project = project(review), let title = review.title, !ids.contains(id) else { continue }
            ids.append(id)
            guard old?.reviews?.contains(id) == false else { continue }
            let who = Pin.clean(review.user?.login ?? "Somebody", 50)
            let alert = AlertDraft(title: "\(who) asks for your review", body: Pin.clean(title, 200), details: [Detail("Project", Pin.clean(project, 80))],
                                   link: GitHub.requestLink(review.htmlUrl, "\(root)/\(project)/pull/\(review.number)"))
            news.append(News(id: "todo-review-\(id)", alert: alert, date: Forge.date(review.updatedAt)))
        }
        let active = following.map(\.project) + all.sorted { ($0.ended ?? "") > ($1.ended ?? "") }.map(\.pin.project)
        let remembered = unique(active + (old?.projects ?? []), limit: 20)
        var next = GitHubMemory(account: name, askedAt: whole && !isHeld ? served : old?.askedAt, projects: remembered,
                               reviews: old?.reviews)
        if heardReviews {
            let keep = completeReviews && ids.count == reviews.count ? [] : (old?.reviews ?? []).filter { !ids.contains($0) }
            next.reviews = Array((ids + keep).prefix(120))
        }
        next.remaining = activity.remaining.isEmpty ? nil : activity.remaining
        next.following = following.isEmpty ? nil : Array(following.prefix(120))
        if following.count > 120 { next.askedAt = old?.askedAt }
        next.held = held.isEmpty ? nil : held
        var finding = GitHub.finding(server: server, running: all.count { $0.status == "RUNNING" }, reviews: ids.count, news: news)
        if comments {
            finding.conversations = try await conversations(old, now: served, next: &next)
            for i in finding.conversations.indices { finding.conversations[i].observed = now }
        }
        finding.github = next
        finding.retryAfter = await retryAfter
        guard !GitLab.gives(away: token, finding), safe(server), remembered.allSatisfy(safe) else { throw .away }
        return (finding, next)
    }
}

extension GitHub {
    static func finding(server: String, running: Int, reviews: Int, news: [News]) -> Finding {
        let waiting = reviews == 1 ? "1 review" : "\(reviews) reviews"
        var details = [Detail]()
        if running > 0 { details.append(Detail("Running now", "\(running)")) }
        details.append(Detail("Waiting for you", reviews == 0 ? "nothing" : waiting))
        var finding = Finding(value: running > 0 ? "\(running) running" : reviews == 0 ? "All quiet" : waiting, details: details, link: server)
        finding.news = news
        finding.again = running > 0 ? GitLab.whileRunning : nil
        return finding
    }
}

/// Takes over the sign-in of GitHub's own command line tool, if somebody has it.
public enum GitHubTool {
    public struct SignIn: Sendable, Hashable { public let server: String, token: String }

    static func hosts(in settings: String) -> [String] {
        settings.split(whereSeparator: \.isNewline).compactMap { line in
            line.wholeMatch(of: /([A-Za-z0-9][A-Za-z0-9.\-]*(?::[0-9]+)?):\s*(?:#.*)?/).map { String($0.1) }
        }
    }

    public static var servers: [String] {
        let env = ProcessInfo.processInfo.environment
        let folders = [env["GH_CONFIG_DIR"], env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 + "/gh" },
                       FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/gh").path(percentEncoded: false)]
        for folder in folders.compactMap({ $0 }) where !folder.isEmpty {
            let file = URL(filePath: folder).appending(path: "hosts.yml")
            if let settings = try? String(contentsOf: file, encoding: .utf8) { return hosts(in: settings) }
        }
        return []
    }

    static func token(in answer: Shell.Output) -> String? {
        let token = answer.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.status == 0 && !answer.timedOut && token.wholeMatch(of: /[A-Za-z0-9_.\-]{16,}/) != nil ? token : nil
    }

    static let questions = Questions()
    struct TimedOut: Error {}

    public static func token(for host: String, user: String? = nil) async -> String? {
        try? await questions.token(host, user: user)
    }

    /// Accounts that a company manages end in an underscore and its short name.
    static func valid(_ user: String) -> Bool {
        user.utf8.count <= 39 && user.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_\-]*/) != nil
    }

    /// Two accounts on one host take turns. A caller can leave, but gh may be replacing a credential.
    /// If gh never ends, this host waits until Verso starts again.
    actor Questions {
        private struct Request {
            let user: String?
            var listeners = [UUID: AsyncStream<String?>.Continuation]()
        }
        private var queue = [String: [Request]]()
        private let tool: String
        init(tool: String = "gh") { self.tool = tool }
        var waiting: Int { queue.values.flatMap { $0 }.reduce(0) { $0 + $1.listeners.count } }

        func token(_ host: String, user: String?, patience: Duration = .seconds(20)) async throws -> String? {
            guard !Task.isCancelled, host.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.\-]*(?::[0-9]+)?/) != nil,
                  user.map(GitHubTool.valid) ?? true else { return nil }
            let host = host.lowercased(), id = UUID()
            let (answers, listener) = AsyncStream<String?>.makeStream()
            if let i = queue[host]?.firstIndex(where: { $0.user == user }) {
                queue[host]?[i].listeners[id] = listener
            } else {
                queue[host, default: []].append(Request(user: user, listeners: [id: listener]))
                if queue[host]?.count == 1 { start(host) }
            }
            let timeout = Task {
                try await Task.sleep(for: patience)
                listener.finish()
            }
            defer {
                timeout.cancel()
                if let i = queue[host]?.firstIndex(where: { $0.user == user }) { queue[host]?[i].listeners[id] = nil }
            }
            for await answer in answers { return Task.isCancelled ? nil : answer }
            try Task.checkCancellation()
            throw TimedOut()
        }

        private func start(_ host: String) {
            guard let request = queue[host]?.first else { queue[host] = nil; return }
            let arguments = ["auth", "token", "--hostname", host] + (request.user.map { ["--user", $0] } ?? [])
            Task {
                let answer = await Shell.finish(tool, arguments)
                let token = GitHubTool.token(in: answer)
                guard let finished = queue[host]?.removeFirst() else { return }
                for listener in finished.listeners.values {
                    listener.yield(token)
                    listener.finish()
                }
                while queue[host]?.first?.listeners.isEmpty == true { queue[host]?.removeFirst() }
                start(host)
            }
        }
    }

    public static func signIns() async -> [SignIn] {
        var found = [SignIn]()
        for host in servers { if let token = await token(for: host) { found.append(SignIn(server: "https://\(host)", token: token)) } }
        return found
    }
}
