import Foundation

extension GitHub {
    fileprivate struct Own: Sendable {
        let request: Talk.Request, project: String, number: Int, updatedAt: String

        func remark(_ id: Int, _ user: User, _ text: String, _ date: Date, _ html: String?, _ me: String) -> Remark {
            // Reviews and the two kinds of comments are numbered separately.
            let number = Int(date.timeIntervalSince1970) * 1_000_000 + id % 1_000_000
            return Remark(id: number, who: Pin.clean(user.login, 40), text: text, date: date, link: GitHub.requestLink(html, request.link), isMine: user.login.lowercased() == me)
        }
    }

    fileprivate struct Review: Decodable, Identifiable {
        let id: Int, state: String, user: User?, body: String?, submittedAt: String?, htmlUrl: String?
    }
    fileprivate struct Comment: Decodable, Identifiable {
        let id: Int, user: User?, body: String?, createdAt: String, htmlUrl: String?, pullRequestReviewId: Int?
    }
    /// What GitHub calls somebody whose account is gone.
    fileprivate static let ghost = User(login: "ghost", type: nil)
}

extension GitHub.Source {
    /// Read a discussion before advancing its timestamp. Repeated IDs can mean that the
    /// pages shifted during the read. Leave this pull in the retry queue in that case.
    @discardableResult
    private func discussion<T: Decodable & Identifiable>(_ path: String, perPage: Int,
                                                         _ read: (T) throws(Pin.Problem) -> Void) async throws(Pin.Problem) -> Int where T.ID == Int {
        let query = path + (path.contains("?") ? "&" : "?") + "per_page=\(perPage)"
        var seen = Set<Int>()
        // One extra request distinguishes an exactly full final page from a truncated history.
        let limit = 100
        for page in 1...(limit + 1) {
            guard !Task.isCancelled else { throw .away }
            let batch: [T] = try await ask(query + (page == 1 ? "" : "&page=\(page)"))
            guard batch.count <= perPage, page <= limit || batch.isEmpty else { throw .away }
            // Release full comment bodies after each page. Only short remarks are needed for the alert.
            for row in batch {
                guard !Task.isCancelled, row.id > 0, seen.insert(row.id).inserted else { throw .away }
                try read(row)
            }
            if batch.count < perPage { return seen.count }
        }
        throw .away
    }

    private func read(_ pull: GitHub.Own, since: Date, me: String, now: Date) async throws(Pin.Problem) -> Talk.Conversation {
        let repo = "/repos/\(pull.project)", path = "\(repo)/pulls/\(pull.number)"
        let after = min(since, now).addingTimeInterval(-GitLab.overlap).formatted(.iso8601)
        var remarks = [Remark](), approvals = [Talk.Approval]()
        var submitted = [Int: Date](), drafts = Set<Int>()
        // GitHub lists reviews oldest first. Only the last decision by each person stands.
        let reviews = try await discussion(path + "/reviews", perPage: 100) { (review: GitHub.Review) throws(Pin.Problem) in
            let author = review.user ?? GitHub.ghost
            guard !author.login.isEmpty else { throw .away }
            if review.state == "PENDING" { drafts.insert(review.id); return }
            guard let date = Forge.date(review.submittedAt) else { throw .away }
            submitted[review.id] = date
            let name = author.login, user = name.lowercased(), text = Remark.words(review.body ?? "")
            if ["APPROVED", "CHANGES_REQUESTED", "DISMISSED"].contains(review.state) {
                approvals.removeAll { $0.user == user }
                if review.state == "APPROVED", user != me {
                    approvals.append(.init(user: user, name: Pin.clean(name, 40), date: date, text: text.isEmpty ? nil : text))
                }
            }
            let words: String
            switch review.state {
            case "CHANGES_REQUESTED": words = text.isEmpty ? "Asks for changes" : "Asks for changes: " + text
            case "COMMENTED" where !text.isEmpty: words = text
            default:
                guard user == me else { return }
                words = ""
            }
            remarks.append(pull.remark(review.id, author, words, date, review.htmlUrl, me))
        }
        let general = "\(repo)/issues/\(pull.number)/comments?since=\(after)"
        try await discussion(general, perPage: 100) { (comment: GitHub.Comment) throws(Pin.Problem) in
            let author = comment.user ?? GitHub.ghost
            guard !author.login.isEmpty, let date = Forge.date(comment.createdAt) else { throw .away }
            guard author.person != nil else { return }
            remarks.append(pull.remark(comment.id, author, Remark.words(comment.body ?? ""), date, comment.htmlUrl, me))
        }
        // A recently submitted review can contain lines drafted long before the last check.
        try await discussion(path + "/comments?sort=created&direction=desc", perPage: 50) { (line: GitHub.Comment) throws(Pin.Problem) in
            let author = line.user ?? GitHub.ghost
            guard !author.login.isEmpty, let written = Forge.date(line.createdAt) else { throw .away }
            var date: Date? = written
            // A line written hours ago only becomes visible when its review is sent. Very old ones don’t belong to any.
            if let id = line.pullRequestReviewId {
                if drafts.contains(id) { return }
                date = submitted[id] ?? (reviews >= 100 ? written : nil)
            }
            guard let date else { throw .away }
            remarks.append(pull.remark(line.id, author, Remark.words(line.body ?? ""), date, line.htmlUrl, me))
        }
        return .init(request: pull.request, remarks: remarks, approvals: approvals, created: nil, since: since, served: now)
    }

    private func own(_ issue: GitHub.Issue) -> GitHub.Own? {
        guard let project = project(issue), let title = issue.title, let updated = issue.updatedAt, Forge.date(updated) != nil,
              let url = URL(string: "\(root)/\(project)/pull/\(issue.number)"), let key = Store.requestKey(url) else { return nil }
        let request = Talk.Request(key: key, title: Pin.clean(title, 60), project: Pin.clean(project, 80), number: "#\(issue.number)",
                                   link: GitHub.requestLink(issue.htmlUrl, url.absoluteString))
        return .init(request: request, project: project, number: issue.number, updatedAt: updated)
    }

    func conversations(_ old: GitHubMemory?, now: Date, next: inout GitHubMemory) async throws(Pin.Problem) -> [Talk.Conversation] {
        let name = next.account, query = "is:pr+is:open+archived:false+author:" + escape(name)
        let answer: GitHub.Search
        do { answer = try await ask("/search/issues?q=\(query)&sort=updated&order=desc&per_page=20") }
        catch {
            if error.isRefusal { throw error }
            (next.talks, next.waiting, next.askedAt) = (old?.talks, old?.waiting, old?.askedAt)
            return []
        }
        var keys = Set<String>()
        let pulls = answer.items.prefix(20).compactMap(\.value).compactMap(own).filter { keys.insert($0.request.key).inserted }
        var talks = old?.talks ?? [:]
        // The newest twenty are enough: whatever is said on another one moves it up. But it can’t be told which of the others are closed.
        let complete = !answer.cutShort && pulls.count == answer.items.count
        if complete { talks = talks.filter { keys.contains($0.key) } }
        else if talks.count > 60 {
            let latest = talks.sorted { ($0.value.checkedAt ?? $0.value.seenThrough ?? .distantPast) > ($1.value.checkedAt ?? $1.value.seenThrough ?? .distantPast) }.prefix(60)
            talks = talks.filter { talk in keys.contains(talk.key) || latest.contains { $0.key == talk.key } }
        }
        if answer.incompleteResults == true { next.askedAt = old?.askedAt }

        var changed = [String](), result = [Talk.Conversation]()
        for pull in pulls {
            let key = pull.request.key
            // Keep the first look as the starting point even for requests that have to wait.
            if talks[key] == nil { talks[key] = Talk(seenThrough: old?.talks == nil ? now : old?.askedAt ?? now) }
            if talks[key]?.updatedAt != pull.updatedAt { changed.append(key) }
            else {
                // There may be comments to announce together even when nothing has changed.
                result.append(.init(request: pull.request, remarks: [], approvals: nil, created: nil, since: nil, served: now))
            }
        }
        let waiting = (old?.waiting ?? []).filter(changed.contains)
        let queue = waiting + changed.filter { !waiting.contains($0) }
        let first = Array(queue.prefix(5)), previous = talks
        let requests = Dictionary(uniqueKeysWithValues: pulls.map { ($0.request.key, $0) })
        let answers = await many(first) { key -> Talk.Conversation in
            guard let pull = requests[key], let talk = previous[key] else { throw Pin.Problem.away }
            return try await read(pull, since: talk.checkedAt ?? talk.seenThrough ?? now, me: name.lowercased(), now: now)
        }
        var later = complete ? [] : (old?.waiting ?? []).filter { !keys.contains($0) }
        later += queue.dropFirst(5)
        for key in first {
            if case .failure(let error) = answers[key], error.isRefusal { throw error }
            guard case .success(let conversation) = answers[key] else { later.append(key); continue }
            result.append(conversation)
            talks[key]?.updatedAt = requests[key]?.updatedAt
            talks[key]?.checkedAt = now
        }
        (next.talks, next.waiting) = (talks, later)
        return result
    }
}
