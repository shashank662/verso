import Foundation

extension GitLab {
    static let authored = "authoredMergeRequests(state: opened, sort: UPDATED_DESC, first: 20) { nodes { id iid title webPath createdAt updatedAt userNotesCount project { name fullPath } approvedBy { nodes { username name } } } }"

    struct Merge: Decodable {
        var id: String, iid: String, title: String, webPath: String, createdAt: String, updatedAt: String, userNotesCount: Int
        var project: Pin.Request.Place, approvedBy: Answer.List<Pin.Person>?

        func request(_ server: String) -> Talk.Request? {
            let pin = Pin(server: server, project: project.fullPath ?? "")
            guard iid.wholeMatch(of: /[0-9]+/) != nil, let url = pin.destination(webPath), let key = Store.requestKey(url) else { return nil }
            return .init(key: key, title: Pin.clean(title, 60), project: Pin.clean(project.name ?? pin.name, 60), number: "!" + iid, link: url.absoluteString)
        }
    }

    static func date(_ text: String) -> Date? { try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))) }

    /// Those that didn't fit last time come first, even if their projects have gone quiet.
    static func changed(_ content: Answer.Content, _ memory: GitLabMemory?) -> [String] {
        guard let memory, memory.talks != nil, let after = memory.askedAt else { return [] }
        let requests = (content.currentUser?.authoredMergeRequests?.all ?? []).filter {
            $0.userNotesCount > 0 && $0.id.wholeMatch(of: /gid:\/\/gitlab\/MergeRequest\/[0-9]+/) != nil
        }
        let ids = Set(requests.map(\.id)), waiting = (memory.waiting ?? []).filter(ids.contains)
        return waiting + requests.filter { !waiting.contains($0.id) && (date($0.updatedAt) ?? .distantFuture) >= after.addingTimeInterval(-overlap) }.map(\.id)
    }

    static func comments(_ ids: [String]) -> String? {
        let parts = ids.prefix(5).enumerated().compactMap { i, id -> String? in
            guard id.wholeMatch(of: /gid:\/\/gitlab\/MergeRequest\/[0-9]+/) != nil else { return nil }
            return "m\(i): mergeRequest(id: \(Pin.quote(id))) { id notes(filter: ONLY_COMMENTS, last: 20) { nodes { id system internal createdAt url body author { username name } } } }"
        }
        return parts.isEmpty ? nil : "{ \(parts.joined(separator: " ")) }"
    }

    struct Note: Decodable {
        var id: String, system: Bool, createdAt: String, url: String?, body: String, author: Pin.Person
    }

    /// A missing alias, a wrong id or a broken note leaves that whole request for next time.
    static func comments(_ body: Data, for ids: [String], user: String) -> [String: [Remark]] {
        struct Reply: Decodable {
            struct Item: Decodable { var id: String, notes: Answer.List<Note>? }
            var data: [String: Item?]?, errors: [Answer.Problem]?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: body), reply.errors?.isEmpty != false else { return [:] }
        var result = [String: [Remark]]()
        for (i, id) in ids.prefix(5).enumerated() {
            guard let item = reply.data?["m\(i)"] ?? nil, item.id == id, let nodes = item.notes?.nodes else { continue }
            guard !nodes.contains(where: { $0 == nil }) else { continue }
            let comments = nodes.compactMap { $0 }.filter { !$0.system }
            let remarks = comments.compactMap { note -> Remark? in
                guard let match = note.id.wholeMatch(of: /gid:\/\/gitlab\/(?:Note|DiffNote|DiscussionNote)\/([0-9]+)/),
                      let number = Int(match.1), let when = date(note.createdAt), !note.author.username.isEmpty else { return nil }
                return Remark(id: number, who: Pin.clean(note.author.name, 40), text: Remark.words(note.body), date: when, link: note.url ?? "", isMine: note.author.username == user)
            }
            if remarks.count == comments.count { result[id] = remarks }
        }
        return result
    }

    struct Conversation: Hashable, Sendable {
        var request: Talk.Request, remarks: [Remark], approvals: [Talk.Approval]?, created: Date?, since: Date?, served: Date
    }

    static func conversations(_ content: Answer.Content, server: String, memory: GitLabMemory?, served: Date, comments: [String: [Remark]]) -> [Conversation] {
        guard let user = content.currentUser else { return [] }
        return (user.authoredMergeRequests?.all ?? []).prefix(40).compactMap { merge in
            guard let request = merge.request(server) else { return nil }
            let remarks = (comments[merge.id] ?? []).map { note in
                guard let url = Fetcher.webURL(note.link), Store.requestKey(url) == request.key, note.link.utf8.count < 2048 else {
                    return Remark(id: note.id, who: note.who, text: note.text, date: note.date, link: request.link, isMine: note.isMine)
                }
                return note
            }
            let approvals = merge.approvedBy?.nodes?.contains(where: { $0 == nil }) == true ? nil : merge.approvedBy?.all.compactMap { person -> Talk.Approval? in
                guard !person.username.isEmpty, person.username != user.username else { return nil }
                return .init(user: person.username, name: person.name)
            }
            return Conversation(request: request, remarks: remarks, approvals: approvals, created: date(merge.createdAt),
                                since: memory?.talks == nil ? nil : memory?.askedAt, served: served)
        }
    }
}
