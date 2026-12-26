import Foundation
import Synchronization

/// Something that happened, with the alert to show for it.
public struct News: Hashable, Sendable {
    /// Recognises it when it is listed again. A pipeline that was run again counts as something new.
    public var id: String
    public var alert: AlertDraft
    var date: Date?
    /// It only comes into sight now but is old. From now on it is known, without a word.
    public var isLate = false
    var waitingStep: String?
    /// An informative alert can also be about a pipeline that passed.
    enum Outstanding { case needsYou, incomplete }
    var outstanding: Outstanding?

    // GitHub starts a build id with owner/project, GitLab with a number.
    var isPipeline: Bool { id.first?.isNumber == true || id.prefix { $0 != ":" }.contains("/") }
    var isTalk: Bool { !isPipeline && (id.hasPrefix("comments-") || id.hasPrefix("approved-")) }
    public init(id: String, alert: AlertDraft, date: Date? = nil) { (self.id, self.alert, self.date) = (id, alert, date) }
}

/// What a GitLab watch remembers between checks.
public struct GitLabMemory: Hashable, Codable, Sendable {
    /// Whose pipelines these are.
    public var account: String
    /// Everything up to here has been seen. In the server's own time: the clock of this Mac may be wrong.
    public var askedAt: Date?
    /// Projects in which the user has started something lately. They are asked about however quiet they are otherwise.
    public var projects: [String] = []
    /// To-dos are numbered in the order they come up, so anything above this one is new.
    public var lastTodo = 0
    /// nil until the first complete look at open requests.
    public var talks: [String: Talk]?
    /// Requests whose comments didn't arrive or didn't fit.
    var waiting: [String]?
    /// The first unanswered question about each pipeline's steps, in server time.
    var held: [String: Date]?
    /// A child can finish days after its parent has stopped appearing in updatedAfter.
    struct Parent: Hashable, Codable, Sendable {
        let id: String, project: String, name: String, since: Date
    }
    var parents: [Parent]?

    func following(at time: Date) -> [Parent] {
        (parents ?? []).filter { time.timeIntervalSince($0.since) < GitLab.parentLifetime }
    }
}

/// The user's own pipelines and to-dos on a GitLab server.
///
/// Everything is asked with a single GET request as a rule, so it is light on both sides, and nothing on the server can be
/// changed by it. A token that may only read (`read_api`) is enough.
public enum GitLab {
    /// How soon to look again while something is running.
    static let whileRunning = 60.0
    /// Looks back a little further than the last check. What comes up twice is recognised.
    static let overlap = 900.0

    static func address(_ server: String, _ query: String) -> String? {
        guard var parts = Fetcher.webURL(server).flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else { return nil }
        // A server may live in a folder: https://example.com/gitlab
        parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + "/api/graphql"
        parts.fragment = nil
        parts.queryItems = [URLQueryItem(name: "query", value: query)]
        // A plus sign would arrive as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url?.absoluteString
    }

    /// A token must not travel where others could read it. Only a server on this Mac or this network may do without https.
    public static func isSafe(_ server: String) -> Bool {
        guard let url = Fetcher.webURL(server), let host = url.host() else { return false }
        return url.scheme?.lowercased() == "https" || Checker.isLocal(host)
    }

    static let whoAmI = "{ currentUser { username } }"

    /// How much to ask for at once.
    struct Size: Equatable {
        var projects: Int, pipelines: Int
        static let usual = Size(projects: 20, pipelines: 10)
        /// After a night's sleep there is more to catch up on.
        static let afterAWhile = Size(projects: 60, pipelines: 40)
        /// As much as GitLab ever hands out at once.
        static let most = Size(projects: 100, pipelines: 100)

        static func fitting(_ memory: GitLabMemory?, now: Date) -> Size { memory?.askedAt.map { now.timeIntervalSince($0) < 3600 } == true ? .usual : .afterAWhile }
    }

    static func question(user: String, memory: GitLabMemory?, size: Size, now: Date, comments: Bool = true) -> String {
        let name = user.filter { ($0.isLetter || $0.isNumber || "._-".contains($0)) && $0.isASCII }
        // The first time it looks back over a week, to learn where the user is at work.
        let after = (memory?.askedAt.map { min($0, now).addingTimeInterval(-overlap) } ?? now.addingTimeInterval(-7 * 86400)).formatted(.iso8601)
        let known = (memory?.projects ?? []).filter { $0.wholeMatch(of: /gid:\/\/gitlab\/Project\/\d+/) != nil }.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        { currentUser { username todos(state: pending, first: 100) { nodes { id action body targetType targetUrl author { name username } project { name } } }\(comments ? " " + authored : "") } \
        recent: projects(membership: true, sort: "latest_activity_desc", first: \(size.projects)) { nodes { ...Mine } } \
        \(known.isEmpty ? "" : "known: projects(ids: [\(known)], first: 50) { nodes { ...Mine } } ")} \
        fragment Mine on Project { id name pipelines(username: "\(name)", updatedAfter: "\(after)", first: \(size.pipelines)) { pageInfo { hasNextPage } nodes { \
        id status ref duration finishedAt path commit { title } mergeRequest { iid } jobs(statuses: FAILED, first: 3) { nodes { name } } } } }
        """
    }

    // MARK: The answer

    struct Answer: Decodable {
        struct Page: Decodable { var hasNextPage: Bool? }
        struct List<Item: Decodable>: Decodable { var nodes: [Item?]?, pageInfo: Page?; var all: [Item] { (nodes ?? []).compactMap { $0 } } }
        struct Named: Decodable { var name: String?, username: String? }
        struct Commit: Decodable { var title: String? }
        struct MergeRequest: Decodable { var iid: String? }
        struct Pipeline: Decodable {
            var id: String, status: String, ref: String?, duration: Double?, finishedAt: String?, path: String?
            var commit: Commit?, mergeRequest: MergeRequest?, jobs: List<Named>?
        }
        struct Project: Decodable { var id: String?, name: String?, pipelines: List<Pipeline>? }
        struct Todo: Decodable { var id: String, action: String?, body: String?, targetType: String?, targetUrl: String?, author: Named?, project: Named? }
        struct User: Decodable { var username: String?, todos: List<Todo>?, authoredMergeRequests: List<Merge>? }
        struct Content: Decodable {
            var currentUser: User?, recent: List<Project>?, known: List<Project>?
            /// Each project once, although it may be in both lists.
            var projects: [Project] { var seen = Set<String>(); return ((known?.all ?? []) + (recent?.all ?? [])).filter { seen.insert($0.id ?? UUID().uuidString).inserted } }
            /// There were more pipelines in one of the projects than were asked for.
            var isCutShort: Bool { projects.contains { $0.pipelines?.pageInfo?.hasNextPage == true } }
        }
        struct Problem: Decodable {}
        var data: Content?
        var errors: [Problem]?
    }

    /// An error with a path belongs to just one question. Without a path no part is certain.
    static func aliases(_ body: Data, token: String? = nil) -> [String: Data]? {
        guard let reply = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              var data = reply["data"] as? [String: Any] else { return nil }
        if let errors = reply["errors"] {
            guard let errors = errors as? [[String: Any]] else { return nil }
            for error in errors {
                guard let key = (error["path"] as? [Any])?.first as? String else { return nil }
                data[key] = nil
            }
        }
        return data.compactMapValues { value in
            if let token, Forge.contains(token, inJSON: value) { return nil }
            return try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        }
    }

    /// Part of an answer is no reason to believe that nothing else has happened, so it says whether this is all of it.
    ///
    /// What is wrong is said in words of its own. Those of a server could contain anything, even the token itself.
    static func read(_ body: Data) -> Result<(content: Answer.Content, isWhole: Bool), CheckProblem> {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: body) else { return .failure(CheckProblem("It didn’t answer the way GitLab does")) }
        guard let content = answer.data, content.currentUser?.username != nil else {
            // GitLab answers a stranger politely, and with nothing in it.
            return .failure(CheckProblem(answer.errors?.isEmpty == false ? "GitLab couldn’t make sense of the question" : "GitLab doesn’t accept its token"))
        }
        return .success((content, answer.errors?.isEmpty != false))
    }

    private static let active: Set<String> = ["CREATED", "WAITING_FOR_RESOURCE", "PREPARING", "WAITING_FOR_CALLBACK", "PENDING", "RUNNING", "CANCELING"]
    private static func number(_ id: String) -> Int { id.split(separator: "/").last.flatMap { Int($0) } ?? 0 }

    private static func all(_ content: Answer.Content) -> [(String, Answer.Pipeline)] { content.projects.flatMap { project in (project.pipelines?.all ?? []).map { (project.name ?? "GitLab", $0) } } }
    /// A remembered parent can be missing from the list. Its steps include the pipeline itself.
    private static func finished(_ content: Answer.Content, parents: [GitLabMemory.Parent] = [], steps: [String: Pin.Pipeline] = [:]) -> [(String, Answer.Pipeline)] {
        var list = all(content)
        if !parents.isEmpty {
            let listed = Set(list.map { $0.1.id })
            for parent in parents where !listed.contains(parent.id) {
                guard let result = steps[parent.id], let status = result.status else { continue }
                list.append((parent.name, Answer.Pipeline(id: parent.id, status: status, ref: result.ref, duration: nil,
                                                          finishedAt: result.finishedAt, path: result.path, commit: result.commit)))
            }
        }
        return list.filter { ["SUCCESS", "FAILED", "MANUAL"].contains($0.1.status) }.sorted { ($0.1.finishedAt ?? "") > ($1.1.finishedAt ?? "") }
    }
    /// When it is run again, or a step of it, it finishes at another time.
    private static func id(_ pipeline: Answer.Pipeline) -> String { "\(number(pipeline.id))-\(pipeline.status)-\(pipeline.finishedAt ?? "")" }
    private static func root(_ server: String) -> String { Fetcher.webURL(server).map { "\($0.scheme ?? "https")://\($0.host() ?? "")\($0.port.map { ":\($0)" } ?? "")" } ?? server }

    typealias Pending = (id: String, project: String, known: Bool)

    private static func project(_ pipeline: Answer.Pipeline, root: String, server: String) -> String? {
        let id = number(pipeline.id)
        guard id > 0, pipeline.id == "gid://gitlab/Ci::Pipeline/\(id)",
              let path = pipeline.path, let link = try? Pin.link(root + path, server: server), link.lookup != nil else { return nil }
        return link.pin.project
    }

    /// Only pipelines we can ask about should wait for a reply.
    static func pending(_ content: Answer.Content, known: [String]?, server: String, parents: [GitLabMemory.Parent] = []) -> [Pending] {
        let seen = Set(known ?? []), root = root(server)
        let following = Set(parents.map(\.id))
        // Learn even the first waiting step, so that we recognise the second one.
        let list = finished(content).filter { !following.contains($0.1.id) && (known != nil || $0.1.status == "MANUAL") }
        // Never let a long-standing approval or a remembered parent crowd out a new finish.
        var result = [Pending](), manual = [Pending]()
        for (_, pipeline) in list {
            let known = seen.contains(id(pipeline))
            guard !known || pipeline.status == "MANUAL", let path = project(pipeline, root: root, server: server) else { continue }
            if known { manual.append((pipeline.id, path, true)) }
            else { result.append((pipeline.id, path, false)) }
        }
        for parent in parents where result.count < perLook { result.append((parent.id, parent.project, true)) }
        return result + manual.prefix(max(0, perLook - result.count))
    }

    /// So many finished ones are looked into at once. After a night there can be more than a few.
    static let perLook = 20, stepsPerQuestion = 5
    /// Nobody waits longer than this for steps that don't come.
    static let patience: TimeInterval = 900
    /// After an hour, say how far the child got and keep looking for its result.
    static let followUp: TimeInterval = 3600
    static let parentLimit = 10
    static let parentLifetime: TimeInterval = 7 * 86400

    /// A finish beyond this check's limit waits too, but its clock only starts when we ask.
    static func waits(_ id: String, since: Date?, asked: Bool, served: Date, held: inout [String: Date]) -> Bool {
        if let since, served.timeIntervalSince(since) > patience { return false }
        held[id] = since ?? (asked ? served : nil)
        return true
    }

    private static let olderServers = Mutex<Set<String>>([])
    static func needsOlderFields(_ server: String) -> Bool {
        olderServers.withLock { $0.contains(server.trimmingCharacters(in: ["/"])) }
    }

    /// Schema errors reject the whole question. A failure of one alias, or a transport error,
    /// says nothing about the server's version.
    static func jobReply(_ question: String, server: String, get: (String) async throws -> FetchReply) async throws -> FetchReply {
        func ask(_ query: String) async throws -> FetchReply {
            guard !Task.isCancelled, let url = address(server, query) else { throw Pin.Problem.away }
            return try await get(url)
        }
        guard question.contains(Pin.fields) else { return try await ask(question) }
        let older = question.replacingOccurrences(of: Pin.fields, with: Pin.fields.replacingOccurrences(of: Pin.bridgeFields, with: ""))
        if needsOlderFields(server) { return try await ask(older) }
        let reply = try await ask(question)
        guard [200, 400].contains(reply.status), reply.retryAfter == nil,
              let json = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
              json["data"] as? [String: Any] == nil, let errors = json["errors"] as? [[String: Any]],
              errors.contains(where: { error in
                  let info = error["extensions"] as? [String: Any]
                  let message = error["message"] as? String ?? ""
                  return ["kind", "downstreamPipeline"].contains { field in
                      info?["code"] as? String == "undefinedField" && info?["fieldName"] as? String == field ||
                      message.contains(field) && (message.contains("doesn't exist") || message.contains("Cannot query field"))
                  }
              }) else { return reply }
        olderServers.withLock { _ = $0.insert(server.trimmingCharacters(in: ["/"])) }
        return try await ask(older)
    }

    /// A green pipeline can hide a failed deployment. Ask separately, five at a time, or the question gets too large.
    static func steps(_ pending: [Pending]) -> String? {
        let parts = pending.prefix(stepsPerQuestion).enumerated().map { i, pipeline in
            "p\(i): project(fullPath: \(Pin.quote(pipeline.project))) { pipeline(id: \(Pin.quote(pipeline.id))) { \(Pin.fields) } }"
        }
        return parts.isEmpty ? nil : "{ \(parts.joined(separator: " ")) }"
    }

    /// Only an explicit null without errors means a parent is gone. A missing alias is worth another look.
    static func steps(_ body: Data, for batch: [Pending], deleted: inout Set<String>) -> [String: Pin.Pipeline]? {
        struct Reply: Decodable { var data: [String: [String: Pin.Pipeline?]?]?, errors: [Answer.Problem]? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: body), let data = reply.data else { return nil }
        let partial = reply.errors?.isEmpty == false
        let reliable = partial ? aliases(body) : nil
        var steps = [String: Pin.Pipeline]()
        for (i, request) in batch.enumerated() {
            let key = "p\(i)"
            guard let project = data[key] else { continue }
            if partial, reliable?[key] == nil, request.known || reliable != nil { continue }
            guard let pipeline = project?["pipeline"] ?? nil else {
                if !partial, project == nil || project?.keys.contains("pipeline") == true { deleted.insert(request.id) }
                continue
            }
            guard pipeline.id == request.id, let jobs = pipeline.jobs?.nodes, !jobs.contains(where: { $0 == nil }) else { continue }
            steps[request.id] = pipeline
        }
        return steps
    }

    private enum Child { case waiting, active }

    /// A pipeline that this one has started, or can still start. It can change the outcome long after this one has ended.
    private static func child(of pipeline: Answer.Pipeline, _ steps: Pin.Pipeline?) -> Child? {
        // Of more than a hundred jobs, some are out of sight.
        guard let steps, let jobs = steps.jobs, jobs.pageInfo?.hasNextPage != true else { return nil }
        let triggers = jobs.all.filter { $0.kind == "BRIDGE" }
        let running = triggers.filter { active.contains($0.outcome) || $0.outcome == "SCHEDULED" }
        // One that waits for somebody changes as soon as it goes on. Until then only a deployment is worth following.
        if pipeline.status == "MANUAL" { return running.contains(where: Pin.deploys) ? .active : nil }
        // Tests that still run after a deployment don't change that it is there. Another place can still follow.
        if !running.isEmpty, Pin.judge(steps).word != "Deployed" { return .active }
        return triggers.contains { ["MANUAL", "SCHEDULED"].contains($0.outcome) && Pin.deploys($0) } ? .waiting : nil
    }

    /// Sums up an answer: how things stand, and everything in it that is worth an alert once.
    /// A batch can answer for just some of the pipelines we asked about.
    static func finding(_ content: Answer.Content, server: String, memory: GitLabMemory?, isWhole: Bool, served: Date, pending: Set<String> = [], asked: Set<String> = [], deleted: Set<String> = [], steps: [String: Pin.Pipeline] = [:], comments: [String: [Remark]] = [:], enabled: Bool = true) -> Finding {
        let root = root(server), projects = content.projects
        var parents = memory?.following(at: served) ?? []
        let finished = finished(content, parents: parents, steps: steps)
        let todos = content.currentUser?.todos?.all ?? []
        var running = all(content).count { active.contains($0.1.status) }
        let failed = finished.filter { $0.1.status == "FAILED" }.map(\.1)
        let last = memory?.lastTodo ?? .max
        var conversations = enabled ? conversations(content, server: server, memory: memory, served: served, comments: comments) : []
        let mine = Set(conversations.map { $0.request.key })
        var through = todos.map { number($0.id) }.max() ?? 0
        let complete = isWhole && content.currentUser?.authoredMergeRequests?.nodes?.contains(where: { $0 == nil }) == false
        func doubles(_ todo: Answer.Todo) -> Bool {
            guard let key = todo.targetUrl.flatMap(Fetcher.webURL).flatMap(Store.requestKey) else { return false }
            // A partial list of conversations is discarded. Leave its approvals for the next look too.
            if !complete, enabled, todo.action == "review_approved", mine.contains(key) || memory?.talks?[key] != nil {
                through = min(through, number(todo.id) - 1)
                return true
            }
            guard mine.contains(key) else { return false }
            guard todo.action == "review_approved" else { return ["mentioned", "directly_addressed", "review_submitted"].contains(todo.action) }
            // A submitted review and its to-do may arrive in either order.
            guard let index = conversations.firstIndex(where: { $0.request.key == key }) else { return false }
            let author = todo.author
            if conversations[index].approvals?.contains(where: { approval in
                author?.username.map { $0 == approval.user } ?? (approval.name == author?.name)
            }) == true { return true }
            guard let user = author?.username, !user.isEmpty, memory?.talks?[key] != nil else { return false }
            var approvals = conversations[index].approvals ?? []
            approvals.append(.init(user: user, name: Pin.clean(author?.name ?? user, 40)))
            conversations[index].approvals = approvals
            return true
        }
        // Without its steps, one that failed to deploy would pass for a good one. So it comes with one of the next looks. What is red
        // already is told at once.
        var held = [String: Date](), waiting = Set<String>()
        for (_, pipeline) in finished where pending.contains(pipeline.id) && steps[pipeline.id] == nil && pipeline.status != "FAILED" {
            let key = id(pipeline)
            if waits(key, since: memory?.held?[key], asked: asked.contains(pipeline.id), served: served, held: &held) { waiting.insert(pipeline.id) }
        }
        let legacy = needsOlderFields(server)
        var updates = [News](), added = [GitLabMemory.Parent]()
        for (name, pipeline) in finished where !waiting.contains(pipeline.id) {
            let result = steps[pipeline.id]
            let following = parents.contains { $0.id == pipeline.id }
            // Without an answer nobody knows how the deployment went. With another status, it has just been run again.
            if following, result?.status != pipeline.status { continue }
            var item = news(about: pipeline, in: name, root, result, legacy: legacy)
            let child = child(of: pipeline, result)
            // What is red, or needs the user, is said at once. Anything else can wait an hour for what is still running.
            if child == .active, item.alert.level != .warning, item.outstanding != .needsYou {
                if pipeline.status == "SUCCESS", let end = Forge.date(pipeline.finishedAt), served.timeIntervalSince(end) < followUp {
                    running += 1
                    if !following { waiting.insert(pipeline.id) }
                    continue
                }
                if following { continue }
            }
            if child != nil || following {
                if child == nil {
                    // This was the last look, so from now on the pipeline itself is known.
                    parents.removeAll { $0.id == pipeline.id }
                    var known = item
                    known.isLate = true
                    updates.append(known)
                } else if !following, let path = project(pipeline, root: root, server: server) {
                    added.append(.init(id: pipeline.id, project: path, name: Pin.clean(name, 60), since: served))
                }
                // Its own ID stays the same whatever becomes of the other pipelines. Only different words are news.
                item.id += "-" + WatchJudge.fingerprint(item.alert.title)
            }
            updates.append(item)
        }
        // The newest came first, and the oldest are the first to go.
        parents += added.reversed()
        let news = updates + todos.filter { number($0.id) > last && !doubles($0) && !isKnown($0, by: failed) }.map(news)
        var details: [Detail] = []
        if running > 0 { details.append(Detail("Running now", "\(running)")) }
        details.append(Detail("Waiting for you", todos.isEmpty ? "nothing" : todos.count == 1 ? "1 to-do" : "\(todos.count) to-dos"))
        var finding = Finding(value: running > 0 ? "\(running) running" : todos.isEmpty ? "All quiet" : todos.count == 1 ? "1 to-do" : "\(todos.count) to-dos", details: details, link: server)

        // What was not answered has to be asked again, from the same moment on.
        let isEverything = isWhole && !content.isCutShort && content.recent?.nodes != nil && content.currentUser?.todos?.nodes != nil && (memory?.projects.isEmpty != false || content.known?.nodes != nil)
        var new = GitLabMemory(account: content.currentUser?.username ?? "")
        new.askedAt = isEverything && waiting.isEmpty ? served : memory?.askedAt
        new.held = held.isEmpty ? nil : held
        parents.removeAll { deleted.contains($0.id) }
        new.parents = parents.isEmpty ? nil : Array(parents.suffix(parentLimit))
        new.lastTodo = max(memory?.lastTodo ?? 0, through)
        if enabled {
            if complete {
                finding.conversations = conversations
                let talks = memory?.talks ?? [:]
                new.talks = talks.filter { mine.contains($0.key) }
                if content.currentUser?.authoredMergeRequests?.pageInfo?.hasNextPage == true {
                    // A quieter request can slip off the first page while it is still open.
                    let others = talks.filter { !mine.contains($0.key) }.sorted {
                        ($0.value.last ?? $0.value.seenThrough ?? .distantPast) > ($1.value.last ?? $1.value.seenThrough ?? .distantPast)
                    }
                    for (key, talk) in others.prefix(100 - mine.count) { new.talks?[key] = talk }
                }
                let ids = changed(content, memory)
                // A damaged reply shouldn't keep the next five waiting forever.
                new.waiting = Array((ids.dropFirst(commentBatch) + ids.prefix(commentBatch).filter { comments[$0] == nil }).prefix(40))
            } else if let talks = memory?.talks {
                // Nothing missing from half an answer can be taken for a closed request.
                (new.talks, new.waiting, new.askedAt) = (talks, memory?.waiting, memory?.askedAt)
            }
        }
        var listed = Set<String>()
        new.projects = Array((projects.filter { $0.pipelines?.all.isEmpty == false }.compactMap(\.id) + (memory?.projects ?? [])).filter { listed.insert($0).inserted }.prefix(30))
        (finding.news, finding.gitlab, finding.again) = (news, new, running > 0 ? whileRunning : nil)
        return finding
    }

    /// GitLab makes a to-do of a pipeline that failed. When it is one of the user's own, that has been said already.
    private static func isKnown(_ todo: Answer.Todo, by failed: [Answer.Pipeline]) -> Bool {
        guard todo.action == "build_failed", let target = todo.targetUrl else { return false }
        return failed.contains { pipeline in
            guard let merge = pipeline.mergeRequest?.iid, let path = pipeline.path?.split(separator: "/-/").first else { return false }
            return target.contains("\(path)/-/merge_requests/\(merge)/") || target.hasSuffix("\(path)/-/merge_requests/\(merge)")
        }
    }

    /// What is said while a deployment still runs has to be true when it stops, or the same news comes again in other words.
    private static func verdict(on steps: Pin.Pipeline, _ status: String, legacy: Bool) -> Pin.State {
        let now = Pin.judge(steps, legacy: legacy)
        guard now.word == "Deploying", ["FAILED", "MANUAL"].contains(status), let jobs = steps.jobs?.all else { return now }
        var stopped = steps
        stopped.jobs?.nodes = jobs.map { job in
            var job = job
            if active.contains(job.outcome) { (job.status, job.downstreamPipeline) = ("CANCELED", nil) }
            return job
        }
        let then = Pin.judge(stopped, legacy: legacy)
        // One that is red says so first, even if another step waits.
        return then.mark == .bad || then.mark == .waiting && status == "MANUAL" ? then : now
    }

    static func news(about pipeline: Answer.Pipeline, in project: String, _ root: String, _ steps: Pin.Pipeline?, on forge: Forge = .gitlab, legacy: Bool = false) -> News {
        let title = pipeline.commit?.title.map { WatchJudge.clip($0, to: 120) } ?? "", ref = pipeline.ref ?? "", merge = pipeline.mergeRequest?.iid
        // GitLab's name for the branch of a merge request is of no use to anyone.
        let place = merge.map { "Merge request !\($0)" } ?? ref
        let failed = steps?.jobs?.all.filter { $0.outcome == "FAILED" }.prefix(3).map(\.name) ?? (pipeline.jobs?.all ?? []).compactMap(\.name)
        var details = [Detail(merge == nil ? "Branch" : "For", WatchJudge.clip(place, to: 80))].filter { !$0.value.isEmpty }
        if let seconds = pipeline.duration, seconds > 0, seconds < 90 * 86400 { details.append(Detail("Took", WatchJudge.duration(seconds))) }
        var alert = AlertDraft(title: "", body: title, details: details, link: pipeline.path.map { root + $0 })
        let name = WatchJudge.clip(project, to: 60)
        let verdict = steps.map { Self.verdict(on: $0, pipeline.status, legacy: legacy) }, there = verdict.map { $0.place.isEmpty ? "" : " to \($0.place)" } ?? "", note = verdict?.note ?? ""
        var outstanding: News.Outstanding?
        switch (verdict?.word, pipeline.status) {
        case ("Passed", "SUCCESS") where verdict?.mark == Pin.State.Mark.none && !note.isEmpty:
            alert.title = "\(name): \(forge.run) passed. \(note)"
        case ("Partly deployed", _) where verdict?.mark != .bad:
            alert.title = "\(name): partly deployed\(there), \(note)"
            // Something else can have failed. The details name it.
            if pipeline.status == "FAILED" { alert.level = .warning }
            else { outstanding = verdict?.mark == .waiting ? .needsYou : .incomplete }
        case ("Partly deployed", _): (alert.title, alert.level) = ("\(name): deployed\(there), but \(note)", .warning)
        case ("Deployed", "FAILED"): (alert.title, alert.level) = ("\(name): deployed\(there), but \(note.hasSuffix("failed") ? note : "the \(forge.run) failed")", .warning)
        case ("Deployed", "MANUAL"):
            outstanding = .needsYou
            let next = note.hasSuffix("waits to be started") ? note : "the next step waits for you"
            alert.title = "\(name): deployed\(there), \(next)"
        case ("Deployed", _): (alert.title, alert.level) = ("\(name): deployed\(there)", .good)
        case ("Deploy failed", _): (alert.title, alert.level) = ("\(name): deploy\(there) failed", .warning)
        case ("Not deployed", _) where verdict?.mark == .bad, ("Failed", "SUCCESS"): (alert.title, alert.level) = ("\(name): \(note)", .warning)
        case ("Not deployed", "SUCCESS"):
            alert.title = "\(name): not deployed. \(note)"
            outstanding = .incomplete
        case ("Not deployed yet", _) where !note.isEmpty:
            alert.title = "\(name): \(note)"
            outstanding = steps?.jobs?.all.contains { $0.outcome == "MANUAL" } == true ? .needsYou : .incomplete
        case ("Deploying", "SUCCESS"): alert.title = "\(name): \(forge.run) passed, still deploying\(there)"
        case (_, "SUCCESS"): (alert.title, alert.level) = ("\(name): \(forge.run) passed", .good)
        case (_, "FAILED"): (alert.title, alert.level) = ("\(name): \(forge.run) failed", .warning)
        default:
            alert.title = "\(name): \(forge.run) waits for you to start the next step"
            outstanding = .needsYou
        }
        if verdict?.word == "Deployed", alert.level == .good, !failed.isEmpty {
            alert.details.insert(Detail("Also failed", WatchJudge.clip(failed.joined(separator: ", "), to: 160)), at: 0)
        } else if alert.level == .warning, let first = failed.first, !alert.title.contains(first) {
            alert.details.insert(Detail(failed.count == 1 ? "Failed job" : "Failed jobs", WatchJudge.clip(failed.joined(separator: ", "), to: 160)), at: 0)
        }
        var item = News(id: id(pipeline), alert: alert, date: Forge.date(pipeline.finishedAt))
        item.outstanding = outstanding
        let isWaiting = pipeline.status == "MANUAL"
        if let jobs = steps?.jobs, jobs.pageInfo?.hasNextPage != true, isWaiting || jobs.all.contains(where: { $0.kind == "BRIDGE" && $0.outcome == "MANUAL" }) {
            let names = jobs.all.filter { $0.outcome == "MANUAL" }.map(\.name).sorted()
            if !names.isEmpty {
                if isWaiting { item.waitingStep = WatchJudge.fingerprint(names.joined(separator: "\n")) }
                if let first = names.first, !alert.title.contains(first) {
                    alert.details.append(Detail("Waiting", WatchJudge.clip(names.joined(separator: ", "), to: 160)))
                    item.alert = alert
                }
            }
        }
        return item
    }

    private static func news(about todo: Answer.Todo) -> News {
        let who = todo.author?.name.map { WatchJudge.clip($0, to: 50) } ?? "Somebody", what = todo.targetType == "MERGEREQUEST" ? "a merge request" : todo.targetType == "ISSUE" ? "an issue" : "something"
        var level = Alert.Level.info
        let title: String
        switch todo.action {
        case "build_failed": (title, level) = ("The pipeline of your merge request failed", .warning)
        case "review_requested": title = "\(who) asks for your review"
        case "review_approved": (title, level) = ("\(who) approved your merge request", .good)
        case "review_changes_requested": title = "\(who) asks for changes"
        case "review_submitted": title = "\(who) has reviewed your merge request"
        case "assigned": title = "\(who) assigned you \(what)"
        case "mentioned", "directly_addressed": title = "\(who) mentioned you"
        case "approval_required", "added_approver": title = "Your approval is needed"
        case "unmergeable": (title, level) = ("Your merge request can’t be merged", .warning)
        case "merge_train_removed": (title, level) = ("Your merge request left the merge train", .warning)
        case "marked": title = "You marked \(what)"
        default: title = "GitLab has something for you"
        }
        let details = [todo.project?.name.map { Detail("Project", WatchJudge.clip($0, to: 80)) }].compactMap { $0 }
        return News(id: "todo-\(number(todo.id))", alert: AlertDraft(title: title, body: WatchJudge.clip(todo.body ?? "", to: 200), details: details, link: todo.targetUrl.flatMap { Fetcher.webURL($0) != nil ? $0 : nil }, level: level))
    }

    /// Whether a secret turns up anywhere in what would be saved and shown. No honest server sends a token back.
    static func gives(away secret: String, _ finding: Finding) -> Bool {
        guard !secret.isEmpty else { return false }
        func has(_ text: String?) -> Bool { text.map { Forge.contains(secret, in: $0) } == true }
        func has(_ details: [Detail]) -> Bool { details.contains { has($0.label) || has($0.value) } }
        func has(_ note: Remark) -> Bool { has(note.who) || has(note.text) || has(note.link) }
        if let talks = finding.gitlab?.talks ?? finding.github?.talks {
            for (key, talk) in talks where has(key) || has(talk.updatedAt) || has(talk.only) || has(talk.firstLink) || talk.approved.contains(where: has) || talk.held.contains(where: has) { return true }
        }
        for change in finding.conversations {
            let request = change.request
            if has(request.title) || has(request.project) || has(request.number) || has(request.link) || has(request.key) || change.remarks.contains(where: has)
                || change.approvals?.contains(where: { has($0.user) || has($0.name) || has($0.text) }) == true { return true }
        }
        if finding.gitlab?.parents?.contains(where: { has($0.id) || has($0.project) || has($0.name) }) == true { return true }
        if finding.gitlab?.held?.keys.contains(where: has) == true || finding.github?.held?.keys.contains(where: has) == true { return true }
        if finding.gitlab?.waiting?.contains(where: has) == true || finding.github?.waiting?.contains(where: has) == true { return true }
        if finding.github?.following?.contains(where: { has($0.project) }) == true || finding.github?.remaining?.contains(where: has) == true { return true }
        if has(finding.github?.account) || finding.github?.projects?.contains(where: has) == true { return true }
        return has(finding.gitlab?.account) || finding.gitlab?.projects.contains { has($0) } == true
            || finding.news?.contains { has($0.id) || has($0.alert.title) || has($0.alert.body) || has($0.alert.link) || has($0.alert.details) } == true
    }

    // MARK: Several at once

    /// One alert for everything that is new, or nil when nothing is. What went wrong comes first.
    static func alert(for news: [News], forge: Forge = .gitlab) -> AlertDraft? {
        guard let only = news.first else { return nil }
        if news.count == 1 { return only.alert }
        let sorted = news.filter { $0.alert.level == .warning } + news.filter { $0.alert.level != .warning }
        func count(_ matching: (News) -> Bool, _ one: String, _ many: String) -> String? { let n = news.count(where: matching); return n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
        let title = [
            count({ $0.isPipeline && $0.alert.level == .warning }, "\(forge.run) failed", "\(forge.run)s failed"),
            count({ $0.isTalk && $0.id.hasPrefix("comments-") }, "\(forge.request) with new comments", "\(forge.request)s with new comments"),
            count({ $0.isTalk && $0.id.hasPrefix("approved-") }, "approved", "approved"),
            count({ $0.isPipeline && $0.alert.level != .warning && $0.outstanding == nil }, "\(forge.run) passed", "\(forge.run)s passed"),
            count({ $0.outstanding == .incomplete }, "deployment incomplete", "deployments incomplete"),
            count({ $0.outstanding == .needsYou }, "waits for you", "wait for you"),
            count({ !$0.isPipeline && $0.id.hasPrefix("todo-") }, "to-do", "to-dos"),
        ].compactMap { $0 }.joined(separator: ", ")
        let lines = sorted.map { item in item.alert.body.isEmpty ? item.alert.title : "\(item.alert.title): \(item.alert.body)" }
        return AlertDraft(title: title, body: lines.prefix(4).map { WatchJudge.clip($0, to: 110) }.joined(separator: "\n") + (lines.count > 4 ? "\nand \(lines.count - 4) more" : ""),
                          details: sorted.dropFirst(4).prefix(12).map { Detail($0.alert.title, $0.alert.body) }, link: sorted.first?.alert.link,
                          level: news.contains { $0.alert.level == .warning } ? .warning : news.allSatisfy { $0.alert.level == .good } ? .good : .info)
    }
}

/// GitLab's own command line tool, glab. Whoever uses it is signed in already and does not have to look for a token.
public enum GitLabTool {
    public struct SignIn: Sendable, Hashable { public let server: String, token: String }

    private static var files: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let own = ProcessInfo.processInfo.environment["GLAB_CONFIG_DIR"].map { URL(filePath: $0) }
        return ([own] + [home.appending(path: "Library/Application Support/glab-cli"), home.appending(path: ".config/glab-cli")]).compactMap { $0?.appending(path: "config.yml") }
    }

    /// The servers in its settings. Those it is signed in to through a browser are left out: such a sign-in lasts two hours.
    static func hosts(in settings: String) -> [String] {
        var hosts: [String] = [], isInside = false
        for line in settings.split(whereSeparator: \.isNewline) {
            if !line.hasPrefix(" ") { isInside = line.hasPrefix("hosts:"); continue }
            guard isInside else { continue }
            if let host = line.wholeMatch(of: /\s{4}([A-Za-z0-9.:\-]+):\s*/)?.1 { hosts.append(String(host)) }
            else if line.contains(/^\s+is_oauth2:\s*"?true/), !hosts.isEmpty { hosts.removeLast() }
        }
        return hosts
    }

    public static var servers: [String] { files.lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first.map(hosts) ?? [] }

    /// Asks glab for the token of one server. It may keep it in the Keychain, where only glab itself can get at it.
    public static func token(for host: String) async -> String? {
        guard host.wholeMatch(of: /[A-Za-z0-9.:\-]+/) != nil else { return nil }
        let answer = await Shell.run("glab config get token --host '\(host)'", timeout: 20)
        let token = answer.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.status == 0 && token.wholeMatch(of: /[A-Za-z0-9_.\-]{16,}/) != nil ? token : nil
    }

    /// Every server it can sign in to right now.
    public static func signIns() async -> [SignIn] {
        var found: [SignIn] = []
        for host in servers { if let token = await token(for: host) { found.append(SignIn(server: "https://\(host)", token: token)) } }
        return found
    }
}
