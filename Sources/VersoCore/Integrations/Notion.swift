import Foundation

/// Only search and query have a body. Neither changes anything in Notion.
public struct Notion: Sendable {
    public static let server = "https://api.notion.com"
    public static let tokens = "https://www.notion.so/developers/tokens"
    public static let expired = "Notion’s token expired or was withdrawn. Open Notion to make a new one"
    public static let maxDatabases = 20
    static let maxPages = 200, commentPages = 15
    private static let batch = 100, maxComments = 300
    private static let commentLimit = "Verso checks comments on your \(commentPages) most recently edited pages."
    private static let unreadable = "Notion’s answer was incomplete. Try again in a moment"

    public struct Choice: Hashable, Codable, Identifiable, Sendable {
        public let id: String, name: String
    }

    public struct Catalog: Equatable, Sendable {
        public var owner: String?, people: [Choice], databases: [Choice]
        public var partial = false
        public init() { (people, databases) = ([], []) }
    }

    public struct Picks: Hashable, Codable, Sendable {
        public let person: String, personalToken: Bool, databases: [Choice], onlyMine: Bool, profile: Profile?
        public init(person: String, personalToken: Bool, databases: [Choice], onlyMine: Bool = true, profile: Profile? = nil) {
            (self.person, self.personalToken, self.databases, self.onlyMine, self.profile) = (person, personalToken, databases, onlyMine, profile)
        }
    }

    static func key(_ id: String) -> String { "notion-" + id }

    public struct Page: Hashable, Codable, Identifiable, Sendable {
        public let id: String, database: String, title: String, link: String, status: String?, due: String?
        let edited: Date, mine: Bool, editedByMe: Bool, closed: Bool
        /// nil on older watches. An empty value means the page had no deadline.
        var originalDue: String?
        public var deadline: Due? { due.flatMap(Due.init(text:)) }
        public var key: String { Notion.key(id) }
    }

    public struct Memory: Hashable, Codable, Sendable {
        public internal(set) var pages = [Page]()
        public internal(set) var warnings = [String]()
        var talks = [String: Talk]()
        var comments = [String: Point]()
        var columns = [String: Columns]()
        var partial = Set<String>(), inaccessible = Set<String>()
        var checked: Date?, day: String?
    }

    public struct Problem: Error, Sendable {
        public let reason: String
        var status: Int?, retry: Double?
        init(_ reason: String = Notion.unreadable, status: Int? = nil, retry: Double? = nil) {
            (self.reason, self.status, self.retry) = (reason, status, retry)
        }
        var denied: Bool { status == 403 || status == 404 }
    }

    /// The same limit applies to Test and all the watches together. No timer between checks.
    private actor Pace {
        private var next = ContinuousClock.now
        private var refusedUntil = ContinuousClock.now
        func wait() async throws {
            while next > .now { try await Task.sleep(until: next, clock: .continuous) }
            if refusedUntil > .now {
                throw Problem("Notion needs a break", status: 429, retry: (refusedUntil - .now) / .seconds(1))
            }
            next = .now + .milliseconds(350)
        }
        func pause(_ seconds: Double) { refusedUntil = max(refusedUntil, .now + .seconds(seconds)) }
    }

    typealias Send = @Sendable (String, [String: String], Data?) async throws -> FetchReply
    private let send: Send
    private let pace: Pace?

    init(fetcher: Fetcher) {
        pace = Pace()
        send = { path, headers, body in
            try await fetcher.send(Self.server + "/v1/" + path, headers: headers, post: body, redirects: false)
        }
    }

    /// A stand-in for the wire, also used by the window journeys.
    init(send: @escaping Send) { self.send = send; pace = nil }

    public static func headers(_ token: String) -> [String: String] {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...1024).contains(value.utf8.count), value.utf8.allSatisfy({ (33...126).contains($0) }) else { return [:] }
        return GitHub.headers(value)
    }

    /// Never follow a supplied URL. Take just the id, even when a view is selected in the link.
    public static func pageID(_ link: String) -> String? {
        guard link.utf8.count <= 2048, let url = URL(string: link), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil, let host = url.host()?.lowercased(),
              ["notion.so", "notion.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              let id = url.lastPathComponent.firstMatch(of: /(?:^|-)([a-fA-F0-9]{8}-?[a-fA-F0-9]{4}-?[a-fA-F0-9]{4}-?[a-fA-F0-9]{4}-?[a-fA-F0-9]{12})$/)?.1 else { return nil }
        return String(id).replacingOccurrences(of: "-", with: "").lowercased()
    }

    private static func id(_ value: String) throws -> String {
        guard value.utf8.count <= 64, value.wholeMatch(of: /[a-zA-Z0-9_-]+/) != nil else { throw Problem() }
        return value
    }

    private static func words(_ value: String?, _ limit: Int = 80) -> String {
        WatchJudge.clean(value.map { String($0.unicodeScalars.prefix(limit * 4)) }, limit)
    }

    private struct Text: Decodable { let plain_text: String }
    private static func plain(_ parts: [Text], limit: Int) -> String {
        var text = ""
        for part in parts.prefix(100) where text.utf8.count < limit * 4 { text.unicodeScalars.append(contentsOf: part.plain_text.unicodeScalars.prefix(limit * 4)) }
        return words(text, limit)
    }

    private func read<T: Decodable>(_ path: String, _ token: String, post: Data? = nil) async throws -> T {
        var headers = Self.headers(token)
        guard !headers.isEmpty else { throw Problem("Enter a Notion token") }
        headers["Notion-Version"] = "2026-12-01"
        headers["Content-Type"] = "application/json"
        try await pace?.wait()
        try Task.checkCancellation()
        let reply = try await send(path, headers, post)
        switch reply.status {
        case 200: break
        case 401: throw Problem(Self.expired, status: 401)
        case 403, 404: throw Problem("Notion can’t see that database. Check its sharing settings", status: reply.status)
        case 429, 529:
            await pace?.pause(reply.retryAfter ?? 60)
            throw Problem("Notion is busy. Verso will try again later", status: reply.status, retry: reply.retryAfter)
        default: throw Problem(Checker.explain(reply.status), status: reply.status, retry: reply.retryAfter)
        }
        guard reply.body.count <= Fetcher.maxBytes, !reply.body.contains(Data(token.utf8)),
              let value = try? JSONDecoder().decode(T.self, from: reply.body) else { throw Problem() }
        return value
    }

    private struct Batch<T: Decodable>: Decodable {
        struct Status: Decodable { let type: String }
        let results: [T], has_more: Bool, next_cursor: String?, request_status: Status?
    }

    /// Search, people, pages and comments all use the same cursor. A missing cursor is never the end of the list.
    private func list<T: Decodable>(_ path: String, token: String, body: [String: Any]? = nil, limit: Int) async throws -> (items: [T], partial: Bool) {
        var items = [T](), cursor: String?, used = Set<String>()
        for _ in 0..<(limit / Self.batch) {
            var address = path, data: Data?
            if var params = body {
                params["page_size"] = Self.batch
                params["start_cursor"] = cursor
                data = try JSONSerialization.data(withJSONObject: params)
            } else {
                address += (path.contains("?") ? "&" : "?") + "page_size=\(Self.batch)"
                if let cursor { address += "&start_cursor=" + Self.encoded(cursor) }
            }
            let batch: Batch<T> = try await read(address, token, post: data)
            guard batch.results.count <= Self.batch else { throw Problem() }
            items += batch.results
            if batch.request_status?.type == "incomplete" { return (items, true) }
            if path.contains("/query"), batch.request_status == nil { throw Problem() }
            guard batch.has_more else { return (items, false) }
            guard let next = batch.next_cursor, (1...512).contains(next.utf8.count), used.insert(next).inserted else { throw Problem() }
            cursor = next
        }
        return (items, true)
    }

    private static func encoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    private struct Person: Decodable { let id: String, type: String?, name: String? }
    private struct Identity: Decodable {
        struct Bot: Decodable {
            struct Owner: Decodable { let type: String, user: Person? }
            let owner: Owner
        }
        let bot: Bot
    }
    private struct Source: Decodable { let id: String, title: [Text]?, name: String? }
    private struct Database: Decodable { let data_sources: [Source] }
    private static let latest = ["timestamp": "last_edited_time", "direction": "descending"]

    public func discover(token: String, link: String = "") async -> Result<Catalog, Problem> {
        do {
            let pasted = link.trimmingCharacters(in: .whitespacesAndNewlines)
            let database = Self.pageID(pasted)
            if !pasted.isEmpty, database == nil { throw Problem("Paste a database link from notion.so or notion.com") }
            let me: Identity = try await read("users/me", token)
            var catalog = Catalog(), ids = Set<String>()
            switch me.bot.owner.type {
            case "user": catalog.owner = try Self.id(me.bot.owner.user?.id ?? "")
            case "workspace":
                let result: ([Person], Bool) = try await list("users", token: token, limit: 1000)
                for user in result.0 where user.type == "person" && ids.insert(user.id).inserted {
                    let name = Self.words(user.name)
                    catalog.people.append(Choice(id: try Self.id(user.id), name: name.isEmpty ? "Person …" + user.id.suffix(6) : name))
                }
                guard !catalog.people.isEmpty else { throw Problem("Give this connection access to people, then press Test again") }
                catalog.partial = result.1
            default: throw Problem()
            }
            ids.removeAll()
            let sources: [Source]
            if let database {
                let found: Database = try await read("databases/" + database, token)
                guard !found.data_sources.isEmpty, found.data_sources.count <= Self.batch else { throw Problem() }
                sources = found.data_sources
            } else {
                let result: ([Source], Bool) = try await list("search", token: token, body: [
                    "filter": ["property": "object", "value": "data_source"], "sort": Self.latest
                ], limit: 500)
                sources = result.0
                catalog.partial = catalog.partial || result.1
            }
            for source in sources where ids.insert(source.id).inserted {
                let name = source.title.map { Self.plain($0, limit: 80) } ?? Self.words(source.name)
                catalog.databases.append(Choice(id: try Self.id(source.id), name: name.isEmpty ? "Untitled …" + source.id.suffix(6) : name))
            }
            guard catalog.owner?.contains(token) != true, !(catalog.people + catalog.databases).contains(where: {
                $0.id.contains(token) || $0.name.contains(token)
            }) else { throw Problem() }
            return .success(catalog)
        } catch let problem as Problem { return .failure(problem) }
        catch { return .failure(Problem("Couldn’t reach Notion. Check your connection and try again")) }
    }
}

extension Notion {
    struct Column: Hashable, Codable, Sendable {
        let name: String, id: String, type: String
    }
    struct Columns: Hashable, Codable, Sendable {
        let assignee: Column?, status: Column?, due: Column?, complete: Set<String>
    }
    private struct Schema: Decodable {
        struct Property: Decodable {
            struct Status: Decodable {
                struct Group: Decodable { let name: String, option_ids: [String] }
                let groups: [Group]?
            }
            let id: String?, type: String, status: Status?
        }
        let properties: [String: Property]

        func columns() throws -> Columns {
            guard properties.count <= 500 else { throw Problem() }
            func pick(_ type: String, _ names: [String]) throws -> Column? {
                func rank(_ name: String) -> Int { names.firstIndex(of: name.lowercased()) ?? names.count }
                guard let (name, property) = properties.filter({ $0.value.type == type }).min(by: {
                    (rank($0.key), $0.key) < (rank($1.key), $1.key)
                }) else { return nil }
                let id = property.id ?? name
                guard (1...512).contains(name.utf8.count), (1...512).contains(id.utf8.count) else { throw Problem() }
                return Column(name: name, id: id, type: type)
            }
            let status = try pick("status", ["status"]) ?? pick("select", ["status", "state"]) ?? pick("checkbox", ["done", "complete", "closed"])
            let ids = status.flatMap { properties[$0.name]?.status?.groups?.first { $0.name.lowercased() == "complete" }?.option_ids } ?? []
            guard ids.count <= 100, ids.allSatisfy({ $0.utf8.count <= 64 }) else { throw Problem() }
            return try Columns(assignee: pick("people", ["assignee", "owner", "assigned to"]), status: status,
                               due: pick("date", ["due", "deadline", "due date", "date"]), complete: Set(ids))
        }
    }

    private struct Record: Decodable {
        struct Value: Decodable {
            struct Option: Decodable { let id: String?, name: String }
            struct Deadline: Decodable { let start: String, time_zone: String? }
            let type: String, title: [Text]?, people: [Person]?, status: Option?, select: Option?, checkbox: Bool?, date: Deadline?
            private enum Keys: String, CodingKey { case type, title, people, status, select, checkbox, date }
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Keys.self)
                type = try fields.decode(String.self, forKey: .type)
                if let key = Keys(rawValue: type), !fields.contains(key) { throw Problem() }
                title = try fields.decodeIfPresent([Text].self, forKey: .title)
                people = try fields.decodeIfPresent([Person].self, forKey: .people)
                status = try fields.decodeIfPresent(Option.self, forKey: .status)
                select = try fields.decodeIfPresent(Option.self, forKey: .select)
                checkbox = try fields.decodeIfPresent(Bool.self, forKey: .checkbox)
                date = try fields.decodeIfPresent(Deadline.self, forKey: .date)
            }
        }
        let id: String, url: String, last_edited_time: String, last_edited_by: Person, in_trash: Bool
        let properties: [String: Value]
    }

    private static func instant(_ text: String) throws -> Date {
        guard text.utf8.count <= 50 else { throw Problem() }
        let utc = text.contains(/[Zz]|[+-][0-9]{2}:?[0-9]{2}$/) ? text : text + "Z"
        guard let date = Forge.date(utc) else { throw Problem() }
        return date
    }

    private static func deadline(_ field: Record.Value.Deadline) throws -> String {
        let text = field.start
        guard text.utf8.count <= 50, (field.time_zone?.utf8.count ?? 0) <= 100 else { throw Problem() }
        if text.contains("T") {
            if let name = field.time_zone, !text.contains(/[Zz]|[+-][0-9]{2}:?[0-9]{2}$/) {
                guard let match = text.wholeMatch(of: /([0-9-]+T[0-9:]+)(?:\.[0-9]+)?/),
                      let local = Due(text: String(match.1)), local.hasTime else { throw Problem() }
                guard let zone = TimeZone(identifier: name) else { return String(local.text.prefix(10)) }
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = zone
                return Due(local.date(calendar: calendar), hasTime: true, calendar: .current.gregorian).text
            }
            return try Due(instant(text), hasTime: true, calendar: .current.gregorian).text
        }
        guard let due = Due(text: text) else { throw Problem() }
        return due.text
    }

    private static func pageID(of row: Record) throws -> String {
        let id = try id(row.id).replacingOccurrences(of: "-", with: "").lowercased()
        guard id.wholeMatch(of: /[a-f0-9]{32}/) != nil else { throw Problem() }
        return id
    }

    private static func page(_ row: Record, id: String, in database: Choice, columns: Columns, picks: Picks) throws -> Page? {
        guard !row.in_trash else { return nil }
        func value(_ column: Column?) throws -> Record.Value? {
            guard let column else { return nil }
            guard let field = row.properties[column.name], field.type == column.type else { throw Problem() }
            return field
        }
        let people = try value(columns.assignee)?.people
        if columns.assignee != nil && people == nil { throw Problem() }
        let mine = people?.contains { $0.id == picks.person } == true
        guard !picks.onlyMine || mine else { return nil }
        let field = try value(columns.status), selected = field?.status ?? field?.select
        let status: String?, closed: Bool
        if field?.type == "checkbox" {
            guard let done = field?.checkbox else { throw Problem() }
            (status, closed) = (done ? "Done" : "Open", done)
        } else {
            status = selected.map { words($0.name, 48) }
            closed = columns.complete.isEmpty ? ["done", "closed", "complete", "completed", "cancelled", "canceled"].contains(status?.lowercased() ?? "")
                : columns.complete.contains(selected?.id ?? "")
        }
        guard let parts = row.properties.values.first(where: { $0.type == "title" })?.title,
              !row.last_edited_by.id.isEmpty else { throw Problem() }
        let title = plain(parts, limit: 160)
        let link = pageID(row.url) == id ? row.url : "https://www.notion.so/" + id
        let date = try value(columns.due)?.date
        return try Page(id: id, database: database.id, title: title.isEmpty ? "Untitled" : title, link: link, status: status,
                        due: date.map(deadline), edited: instant(row.last_edited_time),
                        mine: mine, editedByMe: row.last_edited_by.id == picks.person, closed: closed,
                        originalDue: date.map { $0.start + " " + ($0.time_zone ?? "") } ?? "")
    }

    /// Include recently finished pages too, or the last status change would disappear along with the page.
    /// An edit-only query would silently keep pages that have been unassigned or moved to the trash.
    private func pages(_ source: Choice, _ columns: Columns, _ picks: Picks, _ token: String, since: Date?) async throws -> (pages: [Page], seen: Set<String>, partial: Bool) {
        let properties = ["title"] + [columns.assignee, columns.status, columns.due].compactMap { $0 }.map { Self.encoded($0.id.removingPercentEncoding ?? $0.id) }
        let path = "data_sources/\(source.id)/query?" + properties.map { "filter_properties=" + $0 }.joined(separator: "&")
        var filters = [[String: Any]]()
        if picks.onlyMine, let who = columns.assignee {
            filters.append(["property": who.name, "people": ["contains": picks.personalToken ? "me" : picks.person]])
        }
        if let status = columns.status, status.type == "status" {
            let open: [String: Any] = ["property": status.name, "status": ["group_does_not_equal": "Complete"]]
            if let since {
                let changed: [String: Any] = ["timestamp": "last_edited_time", "last_edited_time": ["on_or_after": since.ISO8601Format()]]
                filters.append(["or": [open, changed]])
            } else { filters.append(open) }
        }
        var body: [String: Any] = ["sorts": [Self.latest]]
        if !filters.isEmpty { body["filter"] = ["and": filters] }
        let result: ([Record], Bool) = try await list(path, token: token, body: body, limit: Self.maxPages)
        var seen = Set<String>(), pages = [Page]()
        for row in result.0 {
            let id = try Self.pageID(of: row)
            guard seen.insert(id).inserted else { throw Problem() }
            if let page = try Self.page(row, id: id, in: source, columns: columns, picks: picks) { pages.append(page) }
        }
        return (pages, seen, result.1)
    }
}

extension Notion {
    /// Comment ids are UUIDs, not sequence numbers as they are on the code hosts. Several comments
    /// can have the same timestamp, and resolving one removes it from the next answer.
    struct Point: Hashable, Codable, Sendable {
        var date: Date, ids = Set<String>()
        mutating func take(_ id: String, _ time: Date) -> Bool {
            guard time >= date else { return false }
            if time > date { date = time; ids.removeAll() }
            guard ids.count < Notion.maxComments else { return false }
            return ids.insert(id).inserted
        }
    }
    private struct Comment: Decodable {
        let id: String, created_time: String, created_by: Person, rich_text: [Text]
    }

    private func conversations(_ memory: inout Memory, _ picks: Picks, token: String, now: Date) async throws -> [Talk.Conversation] {
        var conversations = [Talk.Conversation](), names = [String: String]()
        if memory.pages.count(where: \.mine) > Self.commentPages {
            memory.warnings.append(Self.commentLimit)
        }
        for page in memory.pages.lazy.filter(\.mine).prefix(Self.commentPages) {
            let result: ([Comment], Bool)
            do { result = try await list("comments?block_id=" + page.id, token: token, limit: Self.maxComments) }
            catch let error as Problem where error.denied {
                memory.warnings.append("Can’t read comments on “\(page.title)”. Check access in Notion.")
                continue
            }
            if result.1 {
                memory.warnings.append("Notion didn’t show all comments on “\(page.title)”.")
                continue
            }
            let since = memory.checked ?? now, previous = memory.talks[page.key]
            var point = memory.comments[page.id] ?? Point(date: since), remarks = [Remark]()
            for comment in result.0 {
                let time = try Self.instant(comment.created_time), author = try Self.id(comment.created_by.id)
                guard try point.take(Self.id(comment.id), time), time > (previous?.seenThrough ?? since) else { continue }
                let mine = author == picks.person
                var name = Self.words(comment.created_by.name ?? names[author], 40)
                if !mine && name.isEmpty && names.count < 5 {
                    do {
                        let user: Person = try await read("users/" + author, token)
                        name = Self.words(user.name, 40)
                    } catch let error as Problem where error.denied { name = "Someone" }
                    names[author] = name
                }
                remarks.append(Remark(id: (previous?.newest ?? 0) + remarks.count + 1, who: name.isEmpty ? "Someone" : name,
                                      text: Self.plain(comment.rich_text, limit: 160), date: time, link: page.link, isMine: mine))
            }
            memory.comments[page.id] = point
            let database = picks.databases.first { $0.id == page.database }?.name ?? "Notion"
            let request = Talk.Request(key: page.key, title: page.title, project: database, number: "", link: page.link)
            conversations.append(.init(request: request, remarks: remarks, approvals: nil, created: nil, since: since, served: now))
        }
        return conversations
    }

    func check(_ picks: Picks, headers: [String: String], known: WatchState, now: Date = .now) async -> CheckResult {
        guard let token = GitHub.token(in: headers), !Self.headers(token).isEmpty else { return .unreadable("Enter a Notion token") }
        do {
            guard (1...Self.maxDatabases).contains(picks.databases.count), Set(picks.databases.map(\.id)).count == picks.databases.count else {
                throw Problem("Choose up to \(Self.maxDatabases) databases")
            }
            _ = try Self.id(picks.person)
            let old = known.notion
            let refresh = known.failures > 0 || old?.checked.map { !Calendar.current.isDate($0, inSameDayAs: now) } == true
            var memory = old ?? Memory(), pages = [Page](), closed = [Page]()
            memory.partial = []; memory.warnings = []; memory.inaccessible = []
            for source in picks.databases {
                _ = try Self.id(source.id)
                do {
                    if memory.columns[source.id] == nil || refresh || old?.inaccessible.contains(source.id) == true {
                        let schema: Schema = try await read("data_sources/" + source.id, token)
                        memory.columns[source.id] = try schema.columns()
                    }
                    guard let columns = memory.columns[source.id] else { throw Problem() }
                    if picks.onlyMine && columns.assignee == nil {
                        memory.warnings.append("“\(source.name)” has no people field. Switch off “Only what’s mine” to see it.")
                        continue
                    }
                    let result = try await self.pages(source, columns, picks, token, since: old?.checked.map { $0 - GitLab.overlap })
                    pages += result.pages.filter { !$0.closed }
                    closed += result.pages.filter(\.closed)
                    if result.partial {
                        memory.partial.insert(source.id)
                        pages += memory.pages.filter { $0.database == source.id && !result.seen.contains($0.id) }
                    }
                } catch let problem as Problem where problem.denied {
                    memory.inaccessible.insert(source.id)
                    memory.warnings.append("Can’t see “\(source.name)”. Check its sharing settings in Notion.")
                }
            }
            var ids = Set<String>()
            pages = pages.sorted { $0.edited > $1.edited }.filter { ids.insert($0.id).inserted }
            if pages.count > Self.maxPages { memory.partial.formUnion(pages.dropFirst(Self.maxPages).map(\.database)) }
            if !memory.partial.isEmpty { memory.warnings.append("Notion showed only part of the list. Verso keeps up to \(Self.maxPages) open pages.") }
            memory.pages = Array(pages.prefix(Self.maxPages))
            let kept = Set(memory.pages.map(\.id)), keys = Set(memory.pages.map(\.key))
            memory.talks = memory.talks.filter { keys.contains($0.key) }
            memory.comments = memory.comments.filter { kept.contains($0.key) }
            let talks = try await conversations(&memory, picks, token: token, now: now)
            // Comments need the most recent edits first. The list and the morning note need due dates first.
            memory.pages.sort { a, b in
                if a.due != b.due { return (a.due ?? "~") < (b.due ?? "~") }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
            memory.checked = now
            // The limit on comments is a fact, not something to look into.
            let count = memory.pages.count, isFine = memory.warnings.allSatisfy { $0 == Self.commentLimit }
            let summary = isFine ? "\(count) open" : count == 0 ? "See details" : "\(count) shown · See details"
            var finding = Finding(value: summary)
            finding.notion = memory
            finding.news = Self.changes(memory, closed: closed, old: old, picks: picks)
            finding.conversations = talks
            // A token split over rich text fragments, or escaped in JSON, only appears after decoding.
            guard !GitLab.gives(away: token, finding), !memory.pages.contains(where: {
                $0.title.contains(token) || $0.originalDue?.contains(token) == true || $0.status?.contains(token) == true || $0.link.contains(token)
            }), !memory.columns.values.contains(where: { fields in
                [fields.assignee, fields.status, fields.due].compactMap { $0 }.contains { $0.name.contains(token) || $0.id.contains(token) }
            }) else { throw Problem() }
            return .found(finding)
        } catch FetchFailure.offline { return .offline }
        catch let problem as Problem {
            if let status = problem.status, status != 401 { return .down(problem.reason, retryAfter: problem.retry) }
            return .unreadable(problem.reason)
        } catch { return .down("Couldn’t reach Notion. Verso will try again later") }
    }

    private static func due(_ page: Page) -> String? { page.deadline.map { "Due " + $0.fixedLabel(now: .now, calendar: .current.gregorian) } }

    private static func changes(_ memory: Memory, closed: [Page], old: Memory?, picks: Picks) -> [News] {
        guard let old else { return [] }
        let before = Dictionary(old.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var news = [News]()
        for page in memory.pages + closed where !page.editedByMe && !old.inaccessible.contains(page.database) {
            let previous = before[page.id]
            let database = picks.databases.first { $0.id == page.database }?.name ?? "Notion"
            var alert = AlertDraft(title: page.title, body: "", details: [Detail("Database", database)], link: page.link)
            if previous == nil || (page.mine && previous?.mine != true) {
                guard !page.closed, !old.partial.contains(page.database) || page.edited >= (old.checked.map { Calendar.current.dateInterval(of: .minute, for: $0)?.start ?? $0 } ?? .distantFuture) else { continue }
                alert.title = (page.mine ? "New for you: " : "New in \(database): ") + page.title
                alert.body = [page.status, due(page)].compactMap { $0 }.joined(separator: " · ")
                if page.mine {
                    var todo = Todo(page.title, whose: .mine)
                    (todo.due, todo.link) = (page.due, page.link)
                    alert.todos = [todo]
                }
            } else if let previous, page.mine {
                var lines = [String]()
                if previous.status != page.status { lines.append("\(previous.status ?? "No status") → \(page.status ?? "No status")") }
                if let original = previous.originalDue, original != page.originalDue { lines.append(due(page) ?? "Due date removed") }
                guard !lines.isEmpty else { continue }
                alert.body = lines.joined(separator: " · ")
            } else { continue }
            news.append(News(id: page.id, alert: alert, date: page.edited))
        }
        return news
    }

    /// Keep one spoken alert per check without losing any of the assignments in a busy database.
    static func alert(_ changes: [News], old: Memory?, state: inout WatchState, now: Date, calendar: Calendar, quiet: Bool = false) -> AlertDraft? {
        let today = Due(now, hasTime: false, calendar: calendar).text
        state.notion?.day = today
        guard let old, let memory = state.notion else { return nil }
        var alerts = changes.map(\.alert)
        if !quiet, old.day != today {
            let due = memory.pages.filter { $0.mine && $0.due?.hasPrefix(today) == true }
            if let first = due.first {
                alerts.append(AlertDraft(title: "Due today in Notion", body: due.prefix(4).map(\.title).joined(separator: "\n"),
                                         details: due.dropFirst(4).map { Detail("Due today", $0.title) }, link: first.link))
            }
        }
        for warning in memory.warnings where warning != commentLimit && !old.warnings.contains(warning) {
            alerts.append(AlertDraft(title: "Check Notion", body: warning, level: .warning))
        }
        guard let first = alerts.first else { return nil }
        if alerts.count == 1 { return first }
        let lines = alerts.map { $0.title + ($0.body.isEmpty ? "" : " · " + $0.body) }
        return AlertDraft(title: "\(alerts.count) updates in Notion", body: lines.prefix(3).map { WatchJudge.clip($0, to: 120) }.joined(separator: "\n"),
                          details: alerts.flatMap { [Detail($0.title, $0.body)] + $0.details.filter { $0.label == "Due today" } },
                          link: first.link, level: alerts.contains { $0.level == .warning } ? .warning : .info, todos: alerts.flatMap(\.todos))
    }
}
