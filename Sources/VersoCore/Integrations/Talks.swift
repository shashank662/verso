import Foundation

struct Remark: Hashable, Codable, Sendable {
    let id: Int, who: String, text: String, date: Date, link: String, isMine: Bool

    static func words(_ markdown: String) -> String {
        // Even an unfinished image or comment can span megabytes. Bound the input in bytes
        // before looking for its end, and don't search across another opening tag.
        let sample = String(decoding: markdown.utf8.prefix(4096), as: UTF8.self)
        let lines = sample.replacingOccurrences(of: #"<!--[\s\S]{0,4096}?(?:-->|$)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)!\[[^\[\]]{0,256}\](?:\([^()]{0,1024}\)|\[[^\[\]]{0,256}\])|<img\b[^<>]{0,1024}>"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isNewline).filter { !$0.drop(while: \.isWhitespace).hasPrefix(">") }
        let plain = Markdown.plain(lines.joined(separator: "\n"))
        return WatchJudge.clean(plain.split(whereSeparator: \.isWhitespace).joined(separator: " "), 160)
    }
}

/// One conversation. Only the few words needed for the next announcement are kept.
public struct Talk: Hashable, Codable, Sendable {
    struct Request: Hashable, Sendable {
        let key: String, title: String, project: String, number: String, link: String
    }
    struct Approval: Hashable, Sendable {
        let user: String, name: String
        var date: Date?, text: String?
    }
    struct Conversation: Hashable, Sendable {
        var request: Talk.Request, remarks: [Remark], approvals: [Talk.Approval]?, created: Date?, since: Date?, served: Date
        var limited = false, observed: Date?
    }

    public static let commentsBeforeQuiet = 3
    public static let quietMessage = "I’ll stay quiet about this one until you open it from here, or until tomorrow."
    /// GitHub marks a request as changed even when a comment was only edited.
    var updatedAt: String?, checkedAt: Date?
    var newest = 0
    var seenThrough: Date?
    var told = 0, last: Date?
    public private(set) var unread = 0
    public private(set) var quiet: Date?
    var held = [Remark](), count = 0, firstLink: String?, only: String?
    var approved = Set<String>()
    var atLeast: Bool?, lastOpened: Date?, pendingOpen: Bool?
    public var isApproved: Bool { !approved.isEmpty }

    mutating func opened(_ date: Date) {
        // Visits come from this Mac. Only the next answer can put them on the server’s clock.
        guard date > (lastOpened ?? .distantPast) else { return }
        lastOpened = date
        pendingOpen = true
        (told, last, unread, quiet) = (0, nil, 0, nil)
        clear()
    }

    private mutating func clear() { (held, count, firstLink, only, atLeast) = ([], 0, nil, nil, nil) }

    /// The first look learns what was there. A request that turns up later can have news already.
    static func check(_ request: Request, before: Talk?, remarks: [Remark], approvals: [Approval]?, since: Date?, created: Date?,
                      opened: Date?, now: Date, calendar: Calendar, served: Date? = nil, observed: Date? = nil, limited: Bool = false) -> (Talk, [News]) {
        var talk = before ?? Talk(seenThrough: since ?? now)
        if before == nil && since == nil { talk.newest = remarks.map(\.id).max() ?? 0 }
        if let served, let seen = talk.seenThrough, seen > served { talk.seenThrough = min(since ?? served, served) }
        if let opened { talk.opened(opened) }
        if talk.pendingOpen == true, let visit = talk.lastOpened, let served {
            let read = visit.addingTimeInterval(served.timeIntervalSince(observed ?? now))
            talk.seenThrough = max(talk.seenThrough ?? .distantPast, read)
            talk.pendingOpen = nil
        } else if let opened { talk.seenThrough = max(talk.seenThrough ?? .distantPast, opened) }
        if (talk.last ?? .distantPast) > now || (talk.quiet ?? .distantPast) > now {
            (talk.last, talk.quiet, talk.told) = (nil, nil, 0)
        }
        let fresh = remarks.filter { $0.id > talk.newest && $0.date > (talk.seenThrough ?? .distantPast) }.sorted { $0.id < $1.id }
        if let reply = fresh.last(where: \.isMine) {
            talk.seenThrough = reply.date
            (talk.told, talk.last, talk.unread, talk.quiet) = (0, nil, 0, nil)
            talk.clear()
            talk.newest = reply.id
        }
        if limited && fresh.count == remarks.count && !fresh.contains(where: \.isMine) { talk.atLeast = true }
        for remark in fresh where remark.id > talk.newest && !remark.isMine {
            talk.newest = remark.id
            if talk.count == 0 { talk.firstLink = remark.link; talk.only = remark.who }
            if talk.only != remark.who { talk.only = nil }
            talk.count += 1
            talk.unread += 1
            talk.held.append(remark)
            if talk.held.count > 3 { talk.held.removeFirst() }
        }

        let title = "“\(WatchJudge.clip(request.title, to: 60))”", details = [Detail("Project", "\(request.project) \(request.number)")]
        var news = [News]()
        let tomorrow = talk.quiet.map { calendar.startOfDay(for: now) > calendar.startOfDay(for: $0) } ?? false
        if tomorrow { (talk.quiet, talk.told, talk.last) = (nil, 0, nil) }
        if talk.quiet == nil, let newest = talk.held.last, talk.last.map({ now.timeIntervalSince($0) >= 600 }) ?? true {
            let n = talk.count
            let what: String
            if talk.atLeast == true { what = "\(n) or more comments" }
            else if tomorrow { what = "\(n) more \(n == 1 ? "comment" : "comments")" }
            else if let who = talk.only { what = WatchJudge.clip(who, to: 40) + (n == 1 ? " commented" : " commented \(n) times") }
            else { what = "\(n) comments" }
            var body = n == 1 ? newest.text : talk.held.suffix(2).map { WatchJudge.clip("\(WatchJudge.clip($0.who, to: 40)): \($0.text)", to: 90) }.joined(separator: "\n")
            talk.told += n
            talk.last = now
            if talk.told >= commentsBeforeQuiet {
                talk.quiet = now
                body += (body.isEmpty ? "" : "\n") + quietMessage
            }
            news.append(News(id: "comments-\(request.key)-\(newest.id)", alert: AlertDraft(title: "\(what) on \(title)", body: body, details: details, link: talk.firstLink), date: newest.date))
            talk.clear()
        }

        if let approvals {
            var users = Set<String>()
            let added = approvals.filter { approval in
                guard users.insert(approval.user).inserted, !talk.approved.contains(approval.user) else { return false }
                if let date = approval.date { return date > (talk.seenThrough ?? .distantPast) }
                return before != nil || (created ?? .distantPast) > (since ?? .distantFuture)
            }
            talk.approved = users
            let names = added.map { WatchJudge.clip($0.name, to: 40) }
            if let first = names.first {
                let who = names.count < 3 ? names.joined(separator: " and ") : "\(first) and \(names.count - 1) others"
                let body = added.compactMap(\.text).prefix(2).joined(separator: "\n")
                news.append(News(id: "approved-\(request.key)", alert: AlertDraft(title: "\(who) approved \(title)", body: body, details: details, link: request.link, level: .good), date: added.contains { $0.date == nil } ? nil : added.compactMap(\.date).max()))
            }
        }
        return (talk, news)
    }
}
