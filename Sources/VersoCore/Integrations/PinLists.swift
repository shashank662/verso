import Foundation

extension Watch {
    public func pinLogin(_ me: Pin.Person?) -> String? {
        if let name = me?.username, !name.isEmpty { return name }
        guard !paused, state.accountVersion == nil || state.accountVersion == headerVersion,
              let name = state.github?.account ?? state.gitlab?.account, !name.isEmpty else { return nil }
        return name
    }
}

extension Pin {
    public struct Person: Codable, Hashable, Sendable {
        public let username: String, name: String
        public var first: String { String(name.split(separator: " ").first ?? "") }
        var robot: Bool {
            let user = username.lowercased()
            return user == "ghost" || user.contains("_bot") || user.hasSuffix("-bot")
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            username = clean(try values.decodeIfPresent(String.self, forKey: .username), 100)
            let full = clean(try values.decodeIfPresent(String.self, forKey: .name), 80)
            name = full.isEmpty ? username : full
        }
    }

    public enum Author: Codable, Hashable, Sendable {
        case everyone, me, person(Person)
        public var name: String {
            switch self { case .everyone: "Everyone"; case .me: "Me"; case .person(let person): person.name }
        }
    }

    public struct People: Sendable {
        public let me: Person?
        let recent: [Person]

        public func authors(adding others: [Person], chosen: Author) -> [Person] {
            var seen = Set<String>()
            var names = Array((recent + others).filter { !$0.username.isEmpty && !$0.robot && seen.insert($0.username).inserted }.prefix(15))
            if case .person(let person) = chosen, !names.contains(where: { $0.username == person.username }) { names.append(person) }
            return names
        }
    }

    struct Request: Decodable {
        struct Place: Decodable { var name: String?, fullPath: String? }
        var iid: String?, title: String?, draft: Bool?, conflicts: Bool?, webPath: String?, updatedAt: String?
        var sourceBranch: String?, targetBranch: String?, author: Person?, project: Place?, sourceProject: Place?, headPipeline: Pipeline?
        var approvedBy: GitLab.Answer.List<Person>?

        var verdict: State {
            if draft == true { return State(word: "Draft") }
            if conflicts == true { return State(word: "Conflicts", mark: .bad) }
            let approved = approvedBy?.all.contains { !$0.username.isEmpty && $0.username != author?.username } == true
            if let headPipeline {
                let state = judge(headPipeline)
                switch state.word {
                case "Failed", "Running", "Waiting": return state
                case "Passed" where !approved: return State(word: "Passed", mark: .good)
                default: break
                }
            }
            return approved ? State(word: "Approved", mark: .good) : State(word: "Open")
        }
    }

    public struct Row: Identifiable, Sendable {
        public let id: String, project: String, pin: Pin?, author: Person?
        public internal(set) var state: State
        let branch: String, target: String
        public let number: String?
        let date: Date?
        public var isRequest: Bool { number != nil }

        public func matches(_ text: String) -> Bool {
            text.isEmpty || [project, state.name, state.title, state.ref, branch, target, author?.name ?? "", author?.username ?? "", number ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(text) }
        }

        public static func newest(_ rows: [Row], limit: Int) -> [Row] {
            var seen = Set<String>()
            let sorted = rows.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            return Array(sorted.filter { row in
                seen.insert(row.isRequest ? row.id : row.project + ":" + (row.pin?.ref ?? row.state.ref)).inserted
            }.prefix(limit))
        }
    }

    private func route(_ tail: String) -> URL? {
        guard isValid, let root = Fetcher.webURL(server) else { return nil }
        let base = root.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return destination("/" + (base.isEmpty ? "" : base + "/") + project + "/-/" + tail)
    }

    /// The page with everything that has run for it.
    public func pipelines(on forge: Forge) -> URL? {
        guard forge == .github else { return pipelines }
        guard isValid, let root = Fetcher.webURL(server), var parts = URLComponents(url: root, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/\(project)/actions"
        if let ref, !ref.contains("*") {
            parts.queryItems = [URLQueryItem(name: "query", value: "branch:" + ref)]
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts.url.flatMap { Fetcher.webLink($0.absoluteString) }
    }

    public var pipelines: URL? {
        guard let url = route("pipelines"), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard let ref, !ref.contains("*") else { return url }
        parts.queryItems = [URLQueryItem(name: "ref", value: ref)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url.flatMap { Fetcher.webLink($0.absoluteString) }
    }

    static func number(_ ref: String) -> String? { ref.firstMatch(of: /^refs\/merge-requests\/([0-9]+)\//).map { String($0.1) } }
    func requestLink(ref: String) -> URL? { Self.number(ref).flatMap { route("merge_requests/" + $0) } }

    private func branch(_ ref: String?) -> Pin? {
        guard let ref, !ref.contains("*"), !ref.hasPrefix("refs/merge-requests/") else { return nil }
        let pin = Pin(server: server, project: project, ref: ref)
        return pin.isValid ? pin : nil
    }

    func row(_ pipeline: Pipeline, name: String?) -> Row? {
        guard isValid, let id = pipeline.id, let match = id.wholeMatch(of: /gid:\/\/gitlab\/Ci::Pipeline\/([0-9]+)/),
              let ref = pipeline.ref, !ref.isEmpty, pipeline.status != nil else { return nil }
        var state = Pin.judge(pipeline)
        state.name = Pin.clean(name ?? self.name, 60)
        state.link = destination(pipeline.path) ?? route("pipelines/" + match.1)
        let iid = pipeline.mergeRequest?.iid.flatMap { $0.wholeMatch(of: /[0-9]+/) == nil ? nil : $0 } ?? Self.number(ref)
        let source = iid == nil ? ref : pipeline.mergeRequest?.sourceBranch
        if let iid {
            state.ref = "!" + iid
            state.request = route("merge_requests/" + iid)
        }
        return Row(id: id, project: project, pin: branch(source), author: nil, state: state, branch: Pin.clean(source, 1024), target: "", number: nil,
                   date: Forge.date(pipeline.createdAt))
    }

    func row(_ request: Request) -> Row? {
        guard isValid, let iid = request.iid, iid.wholeMatch(of: /[0-9]+/) != nil, let title = request.title else { return nil }
        var state = request.verdict
        state.name = Pin.clean(request.project?.name ?? name, 60)
        state.title = Pin.clean(title, 160)
        state.ref = Pin.clean(request.sourceBranch, 80)
        state.since = Forge.date(request.updatedAt)
        state.request = destination(request.webPath) ?? route("merge_requests/" + iid)
        state.link = destination(request.headPipeline?.path)
        let pin = request.sourceProject?.fullPath == project ? branch(request.sourceBranch) : nil
        return Row(id: project + "!" + iid, project: project, pin: pin, author: request.author, state: state,
                   branch: Pin.clean(request.sourceBranch, 1024), target: Pin.clean(request.targetBranch, 1024), number: "!" + iid, date: state.since)
    }
}

extension Pin.Source {
    var knownIDs: [String] {
        (watch.state.gitlab?.projects ?? []).filter { $0.wholeMatch(of: /gid:\/\/gitlab\/Project\/[0-9]+/) != nil }
    }

    func projectQuestion(_ fields: String, search: String = "") -> String {
        let ids = knownIDs.map(Pin.quote).joined(separator: ", ")
        let known = !search.isEmpty || ids.isEmpty ? "" : "known: projects(ids: [\(ids)], first: 30) { nodes { \(fields) } } "
        let filter = search.isEmpty ? "" : ", search: \(Pin.quote(search))" + (search.contains("/") ? ", searchNamespaces: true" : "")
        return "\(known)recent: projects(membership: true, sort: \"latest_activity_desc\", first: 20\(filter)) { nodes { \(fields) } }"
    }

    func list(_ fields: String, search: String = "") async throws(Pin.Problem) -> [Pin.Project] {
        let result = try await ask(projectQuestion(fields, search: search))
        let lists = ["known", "recent"].compactMap { result[$0] }.compactMap { try? JSONDecoder().decode(GitLab.Answer.List<Pin.Project>.self, from: $0) }
        guard lists.contains(where: { $0.nodes != nil }) else { throw .away }
        return lists.flatMap(\.all)
    }

    @concurrent public func pipelines(_ username: String) async throws(Pin.Problem) -> [Pin.Row] {
        let fields = "id status ref createdAt finishedAt path commit { title } mergeRequest { iid sourceBranch }"
        let projects = try await list("fullPath name pipelines(username: \(Pin.quote(username)), first: 5) { nodes { \(fields) } }")
        var rows = [Pin.Row]()
        for project in projects {
            guard let path = project.fullPath, let pipelines = project.pipelines?.all else { continue }
            let pin = Pin(server: server, project: path)
            rows += pipelines.compactMap { pin.row($0, name: project.name) }
        }
        guard projects.isEmpty || !rows.isEmpty || projects.contains(where: { $0.pipelines?.nodes?.isEmpty == true }) else { throw .away }
        return Pin.Row.newest(rows, limit: 30)
    }

    /// Ask by id. A newer run on the same branch may have started meanwhile.
    @concurrent public func jobs(_ rows: [Pin.Row]) async -> ([Pin.Row], Pin.Problem?) {
        var rows = rows, problem: Pin.Problem?
        let first = rows.indices.prefix(Pin.likely).filter { !rows[$0].isRequest }
        let answers = await projects(first, path: { rows[$0].project }) { "pipeline(id: \(Pin.quote(rows[$0].id))) { \(Pin.fields) }" }
        for i in first {
            if case .failure(let reason) = answers[i] { problem = reason; continue }
            guard case .success(let data) = answers[i], let project = try? JSONDecoder().decode(Pin.Project.self, from: data),
                  let pipeline = project.pipeline, pipeline.id == rows[i].id, pipeline.status != nil,
                  let jobs = pipeline.jobs?.nodes, !jobs.contains(where: { $0 == nil }) else { problem = .away; continue }
            let old = rows[i].state
            var state = Pin.judge(pipeline, legacy: GitLab.needsOlderFields(server))
            (state.name, state.ref, state.title, state.link, state.request) = (old.name, old.ref, old.title, old.link, old.request)
            rows[i].state = state
        }
        return (rows, problem)
    }

    @concurrent public func requests(_ author: Pin.Author, search: String = "") async throws(Pin.Problem) -> [Pin.Row] {
        struct User: Decodable { var authoredMergeRequests: GitLab.Answer.List<Pin.Request>? }
        let fields = "iid title draft conflicts webPath updatedAt sourceBranch targetBranch author { username name } project { name fullPath } sourceProject { fullPath } headPipeline { id status path createdAt finishedAt }"
        let order = "state: opened, sort: UPDATED_DESC"
        let requests: [Pin.Request]
        if author == .everyone {
            let projects = try await list("name fullPath mergeRequests(\(order), first: 5) { nodes { \(fields) } }", search: search)
            guard projects.isEmpty || projects.contains(where: { $0.mergeRequests?.nodes != nil }) else { throw .away }
            requests = projects.flatMap { $0.mergeRequests?.all ?? [] }
        } else {
            let who: String
            if case .person(let person) = author { who = "user(username: \(Pin.quote(person.username)))" } else { who = "currentUser" }
            let approvals = if case .gitlab(_, false) = watch.source { "" } else { " approvedBy { nodes { username name } }" }
            let result = try await ask("\(who) { authoredMergeRequests(\(order), first: 20) { nodes { \(fields)\(approvals) } } }")
            guard let data = result[author == .me ? "currentUser" : "user"], let user = try? JSONDecoder().decode(User.self, from: data),
                  let list = user.authoredMergeRequests, list.nodes != nil else { throw .away }
            requests = list.all
        }
        let rows = requests.compactMap { Pin(server: server, project: $0.project?.fullPath ?? "").row($0) }
        guard requests.isEmpty || !rows.isEmpty else { throw .away }
        return Pin.Row.newest(rows, limit: 40)
    }

    @concurrent public func people() async throws(Pin.Problem) -> Pin.People {
        struct Project: Decodable {
            struct Run: Decodable { var user: Pin.Person? }
            var pipelines: GitLab.Answer.List<Run>?
        }
        let result = try await ask("currentUser { username name } recent: projects(membership: true, sort: \"latest_activity_desc\", first: 20) { nodes { pipelines(first: 30) { nodes { user { username name } } } } }")
        let me = result["currentUser"].flatMap { try? JSONDecoder().decode(Pin.Person.self, from: $0) }
        guard let data = result["recent"], let list = try? JSONDecoder().decode(GitLab.Answer.List<Project>.self, from: data), list.nodes != nil else { throw .away }
        let people = list.all.flatMap { $0.pipelines?.all.compactMap(\.user) ?? [] }
        let groups = Dictionary(grouping: people, by: \.username)
        let recent = groups.values.sorted { $0.count == $1.count ? $0[0].name < $1[0].name : $0.count > $1.count }.compactMap(\.first)
        return Pin.People(me: me, recent: recent)
    }
}
