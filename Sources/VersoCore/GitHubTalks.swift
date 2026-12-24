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

    fileprivate struct Review: Decodable {
        let id: Int, state: String, user: User, body: String?, submittedAt: String?, htmlUrl: String?
    }
    fileprivate struct Comment: Decodable {
        let id: Int, user: User, body: String, createdAt: String, htmlUrl: String?, pullRequestReviewId: Int?
    }
}

extension GitHub.Source {
    private func read(_ pull: GitHub.Own, since: Date, me: String, now: Date) async throws(Pin.Problem) -> Talk.Conversation {
        let repo = "/repos/\(pull.project)", path = "\(repo)/pulls/\(pull.number)"
        let after = since.addingTimeInterval(-GitLab.overlap).formatted(.iso8601)
        let reviews: [GitHub.Review] = try await ask(path + "/reviews?per_page=100")
        let comments: [GitHub.Comment] = try await ask("\(repo)/issues/\(pull.number)/comments?since=\(after)&per_page=100")
        let lines: [GitHub.Comment] = try await ask(path + "/comments?sort=created&direction=desc&per_page=50")

        var remarks = [Remark](), approvals = [Talk.Approval]()
        var submitted = [Int: Date](), drafts = Set<Int>()
        // GitHub lists reviews oldest first. Only the last decision by each person stands.
        for review in reviews {
            guard review.id > 0, !review.user.login.isEmpty else { throw .away }
            if review.state == "PENDING" { drafts.insert(review.id); continue }
            guard let date = GitHub.date(review.submittedAt) else { throw .away }
            submitted[review.id] = date
            let name = review.user.login, user = name.lowercased(), text = Remark.words(review.body ?? "")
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
                guard user == me else { continue }
                words = ""
            }
            remarks.append(pull.remark(review.id, review.user, words, date, review.htmlUrl, me))
        }
        for comment in comments {
            guard comment.id > 0, !comment.user.login.isEmpty, let date = GitHub.date(comment.createdAt) else { throw .away }
            guard comment.user.person != nil else { continue }
            remarks.append(pull.remark(comment.id, comment.user, Remark.words(comment.body), date, comment.htmlUrl, me))
        }
        for line in lines {
            guard line.id > 0, !line.user.login.isEmpty, let id = line.pullRequestReviewId, let written = GitHub.date(line.createdAt) else { throw .away }
            // A line written hours ago only becomes visible when its review is sent.
            if drafts.contains(id) { continue }
            guard let date = submitted[id] ?? (reviews.count >= 100 ? written : nil) else { throw .away }
            remarks.append(pull.remark(line.id, line.user, Remark.words(line.body), date, line.htmlUrl, me))
        }
        return .init(request: pull.request, remarks: remarks, approvals: approvals, created: nil, since: since, served: now)
    }

    private func own(_ issue: GitHub.Issue) -> GitHub.Own? {
        guard let project = project(issue), let title = issue.title, let updated = issue.updatedAt, GitHub.date(updated) != nil,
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
            if error == .refused { throw error }
            (next.talks, next.waiting, next.askedAt) = (old?.talks, old?.waiting, old?.askedAt)
            return []
        }
        var keys = Set<String>()
        let pulls = answer.items.prefix(20).compactMap(\.value).compactMap(own).filter { keys.insert($0.request.key).inserted }
        var talks = old?.talks ?? [:]
        let complete = !answer.cutShort && pulls.count == answer.items.count
        if complete { talks = talks.filter { keys.contains($0.key) } }
        else { next.askedAt = old?.askedAt }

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
            if case .failure(.refused) = answers[key] { throw .refused }
            guard case .success(let conversation) = answers[key] else { later.append(key); continue }
            result.append(conversation)
            talks[key]?.updatedAt = requests[key]?.updatedAt
            talks[key]?.checkedAt = now
        }
        (next.talks, next.waiting) = (talks, later)
        return result
    }
}
