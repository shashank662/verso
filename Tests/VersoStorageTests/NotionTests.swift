import Foundation
import Testing
@testable import VersoCore

private enum Board {
    static let token = "fake_token_for_local_tests"
    static let id = "123456781234abcd123456781234abcd"
    static let start = Date(timeIntervalSince1970: 1_767_268_800)
    static let schema = #"{"properties":{"Watcher":{"type":"people"},"Assignee":{"type":"people","id":"a%2Bb"},"Status":{"type":"status","id":"s"},"Due":{"type":"date","id":"d"}}}"#
    static let account = #"{"bot":{"owner":{"type":"user","user":{"id":"person"}}}}"#
    static let picks = Notion.Picks(person: "person", personalToken: true, databases: [.init(id: "one", name: "Tasks")])
    static func client(_ server: TestServer) -> Notion {
        let fetcher = Fetcher()
        return Notion { path, headers, body in
            var reply = try await fetcher.send(server.url("/v1/" + path), headers: headers, post: body, redirects: false)
            guard path.contains("/query"), var list = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  var rows = list["results"] as? [[String: Any]] else { return reply }
            let requested = URLComponents(string: path)?.queryItems?.filter { $0.name == "filter_properties" }.compactMap(\.value) ?? []
            let ids = ["Name": "title", "Assignee": "a+b", "Status": "s", "Due": "d"]
            for index in rows.indices {
                guard let fields = rows[index]["properties"] as? [String: Any] else { continue }
                rows[index]["properties"] = fields.filter { requested.contains(ids[$0.key] ?? $0.key) }
            }
            list["results"] = rows
            reply.body = try JSONSerialization.data(withJSONObject: list)
            return reply
        }
    }
    static func page(_ id: String = id, title: String = "Fix login", user: String = "person", status: String = "Open",
                     due: String = "2030-01-02", editor: String = "another", trash: Bool = false) -> String {
        #"{"id":"\#(id)","url":"https://www.notion.so/Task-\#(id)","last_edited_time":"2026-01-01T13:00:00.000Z","last_edited_by":{"id":"\#(editor)"},"in_trash":\#(trash),"properties":{"Name":{"type":"title","title":[{"plain_text":"\#(title)"}]},"Assignee":{"type":"people","people":[{"id":"\#(user)"}]},"Status":{"type":"status","status":{"name":"\#(status)"}},"Due":{"type":"date","date":{"start":"\#(due)"}}}}"#
    }
    static func batch(_ rows: String = "", more: Bool = false, partial: Bool = false) -> String {
        #"{"results":[\#(rows)],"has_more":\#(more),"next_cursor":"after","request_status":{"type":"\#(partial ? "incomplete" : "complete")"}}"#
    }
    static func comment(_ second: Int, by: String = "another") -> String {
        let time = (start + Double(second)).ISO8601Format()
        return #"{"id":"remark-\#(second)","created_time":"\#(time)","created_by":{"id":"\#(by)","name":"Robin"},"rich_text":[{"plain_text":"Hello \#(second)"}]}"#
    }
    static func serve(_ server: TestServer, _ rows: String, remarks: String = "", schema: String = schema, partial: Bool = false) {
        server.answer { request in
            if request.path.contains("query") { return .text(batch(rows, partial: partial)) }
            if request.path.contains("/comments?") { return .text(batch(remarks)) }
            return .text(schema)
        }
    }
    static func look(_ line: Notion, _ watch: inout Watch, at seconds: Double = 0, opened: [String: Date] = [:]) async -> AlertDraft? {
        guard case .notion(let picks) = watch.source else { return nil }
        let now = start + seconds, result = await line.check(picks, headers: Notion.headers(token), known: watch.state, now: now)
        let (state, alert) = WatchJudge.judge(watch, result, now: now, opened: opened)
        watch.state = state
        return alert
    }
}

@Suite("Notion watches")
struct NotionTests {
    private let initial = Watch(id: 1, name: "Notion", source: .notion(Board.picks), rule: .everything, headerVersion: 1)
    private let headers = Notion.headers(Board.token)

    @Test func identityAndDiscovery() async throws {
        let server = try TestServer { request in
            switch request.path {
            case "/v1/users/me": return .text(Board.account)
            case "/v1/search": return .text(Board.batch(#"{"id":"one","title":[{"plain_text":"Plan\nfor next week"}]}"#))
            default: return .text("", status: 404)
            }
        }
        let line = Board.client(server)
        let found = try await line.discover(token: Board.token).get()
        #expect(found.owner == "person" && found.people.isEmpty && found.databases.first?.name == "Plan for next week")
        #expect(server.requests.allSatisfy { $0.headers["authorization"] == "Bearer " + Board.token && $0.headers["notion-version"] == "2026-12-01" })
        let search = try #require(server.requests.last)
        #expect(search.method == "POST" && String(decoding: search.body, as: UTF8.self).contains("data_source"))
        server.answer { request in
            if request.path == "/v1/users/me" { return .text(#"{"bot":{"owner":{"type":"workspace"}}}"#) }
            if request.path.hasPrefix("/v1/users?") { return .text(Board.batch(#"{"id":"person","type":"person","name":"Jo"},{"id":"bot","type":"bot"}"#)) }
            if request.path == "/v1/databases/" + Board.id { return .text(#"{"data_sources":[{"id":"one","name":"Design"}]}"#) }
            return .text("", status: 404)
        }
        let workspace = try await line.discover(token: Board.token, link: "https://www.notion.so/Title-" + Board.id + "?v=other").get()
        #expect(workspace.owner == nil && workspace.people.map(\.id) == ["person"] && workspace.databases.map(\.name) == ["Design"])
        var watch = initial
        watch.source = .notion(.init(person: "person", personalToken: false, databases: workspace.databases))
        Board.serve(server, Board.page())
        _ = await Board.look(line, &watch)
        let query = try #require(server.requests.first { $0.path.contains("/query") })
        let text = String(decoding: query.body, as: UTF8.self)
        #expect(query.method == "POST" && query.path.contains("filter_properties=a%2Bb") && query.path.contains("filter_properties=title") && query.path.components(separatedBy: "filter_properties=").count == 5)
        #expect(text.contains("Assignee") && text.contains("person") && !text.contains("Watcher") && text.contains("group_does_not_equal"))
    }

    @Test func deadlinesInAnotherZone() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        for zone in ["America/Los_Angeles", "Nowhere/Unknown"] {
            let row = Board.page(due: "2026-09-15T09:00:00").replacingOccurrences(of: #""start":"#, with: #""time_zone":"\#(zone)","start":"#)
            Board.serve(server, row)
            _ = await Board.look(line, &watch)
            let due = try #require(watch.state.notion?.pages.first?.deadline)
            if zone == "America/Los_Angeles" {
                let instant = try Date("2026-09-15T16:00:00Z", strategy: .iso8601)
                #expect(due == Due(instant, hasTime: true, calendar: .current.gregorian))
            } else { #expect(due.text == "2026-09-15") }
        }
    }

    @Test func sameDeadlineAfterAFlight() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        Board.serve(server, Board.page(due: "2030-01-02T09:00:00.000+05:30"))
        _ = await Board.look(line, &watch)
        // Simulate the previous display zone without changing the clock for other tests.
        let data = try JSONEncoder().encode(watch.state)
        let due = try #require(watch.state.notion?.pages.first?.due)
        let moved = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""due":"\#(due)""#, with: #""due":"2030-01-02T00:01""#)
        watch.state = try JSONDecoder().decode(WatchState.self, from: Data(moved.utf8))
        #expect(await Board.look(line, &watch, at: 300) == nil)
    }

    @Test func finishedInTheMinuteOfTheLastLook() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        Board.serve(server, Board.page())
        _ = await Board.look(line, &watch, at: 20)
        let edited = Board.start.ISO8601Format()
        server.answer { request in
            let body = String(decoding: request.body, as: UTF8.self)
            guard let since = body.firstMatch(of: /on_or_after":"([^"]+)"/)?.1, edited >= String(since) else { return .text(Board.batch()) }
            return .text(Board.batch(Board.page(status: "Done").replacingOccurrences(of: "2026-01-01T13:00:00.000Z", with: edited)))
        }
        #expect(await Board.look(line, &watch, at: 320)?.body.contains("Done") == true)
        #expect(watch.state.notion?.pages.isEmpty == true)
        #expect(await Board.look(line, &watch, at: 620) == nil)
    }

    @Test func offline() async throws {
        let server = try TestServer { _ in .hangUp }
        let line = Notion { _, _, _ in throw FetchFailure.failed("The address couldn’t be found") }
        let checker = Checker(onlineProbe: server.url("/probe"), notion: line)
        #expect(await checker.check(initial.source, headers: headers) == .offline)
    }

    @Test func commentLimitIsVisible() async throws {
        let server = try TestServer { _ in .text("") }
        var watch = initial
        Board.serve(server, (0...Notion.commentPages).map { Board.page(String(format: "%032d", $0)) }.joined(separator: ","))
        _ = await Board.look(Board.client(server), &watch)
        #expect(watch.state.notion?.warnings.first?.contains("15") == true && watch.state.value == "16 open", "\(watch.state.value ?? "")")
        #expect(server.requests.count { $0.path.contains("comments") } == Notion.commentPages)
    }

    @Test func changesAndDepartures() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        Board.serve(server, Board.page())
        #expect(await Board.look(line, &watch) == nil)
        #expect(watch.state.notion?.pages.count == 1)
        Board.serve(server, Board.page(status: "In progress", due: "2030-02-01"))
        let news = await Board.look(line, &watch)
        #expect(news?.body.contains("Open → In progress") == true && news?.body.contains("Feb") == true && news?.body.contains("2030") == true)
        #expect(await Board.look(line, &watch) == nil)
        Board.serve(server, Board.page(editor: "person"))
        #expect(await Board.look(line, &watch) == nil)
        #expect(watch.state.notion?.pages.first?.status == "Open")
        Board.serve(server, Board.page(status: "Done"))
        #expect(await Board.look(line, &watch)?.body.contains("Done") == true)
        #expect(watch.state.notion?.pages.isEmpty == true)
        for gone in [Board.page(user: "elsewhere"), Board.page(trash: true), ""] {
            Board.serve(server, Board.page())
            #expect(await Board.look(line, &watch)?.title == "New for you: Fix login")
            Board.serve(server, gone)
            #expect(await Board.look(line, &watch) == nil)
            #expect(watch.state.notion?.pages.isEmpty == true)
        }
        #expect(server.count("/v1/data_sources/one") == 1)
    }

    @Test func commentsWithoutEdits() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        Board.serve(server, Board.page(), remarks: Board.comment(-100))
        #expect(await Board.look(line, &watch) == nil)
        let remarks = [10, 11, 12].map { Board.comment($0) }.joined(separator: ",")
        Board.serve(server, Board.page(), remarks: remarks)
        let alert = await Board.look(line, &watch, at: 15)
        #expect(alert?.body.hasSuffix(Talk.quietMessage) == true)
        Board.serve(server, Board.page(), remarks: Board.comment(20))
        #expect(await Board.look(line, &watch, at: 25) == nil)
        let key = try #require(alert?.link.flatMap(URL.init(string:)).flatMap(Store.requestKey))
        #expect(watch.state.talks?[key]?.unread == 4)
        Board.serve(server, Board.page(), remarks: Board.comment(30))
        #expect(await Board.look(line, &watch, at: 35, opened: [key: Board.start + 26])?.body == "Hello 30")
        Board.serve(server, Board.page(), remarks: Board.comment(40, by: "person"))
        #expect(await Board.look(line, &watch, at: 42) == nil)
        #expect(watch.state.talks?[key]?.unread == 0)
    }

    @Test func dueTogetherOnce() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        let tomorrow = Due(Board.start + 86400, hasTime: false, calendar: .current).text
        Board.serve(server, Board.page(due: tomorrow) + "," + Board.page(String(repeating: "a", count: 32), title: "Other", due: tomorrow))
        #expect(await Board.look(line, &watch) == nil)
        let alert = await Board.look(line, &watch, at: 86400)
        #expect(alert?.title == "Due today in Notion" && alert?.body.contains("Other") == true && alert?.body.contains("Fix login") == true)
        #expect(await Board.look(line, &watch, at: 86700) == nil)
    }

    @Test func partialOrFailed() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        Board.serve(server, Board.page())
        _ = await Board.look(line, &watch)
        Board.serve(server, "", partial: true)
        _ = await Board.look(line, &watch)
        #expect(watch.state.notion?.pages.count == 1 && watch.state.notion?.partial == ["one"])
        let before = watch.state.notion
        server.answer { request in
            if String(decoding: request.body, as: UTF8.self).contains("start_cursor") { return .text("", status: 502) }
            return .text(Board.batch(Board.page(title: "New"), more: true))
        }
        _ = await Board.look(line, &watch)
        #expect(server.requests.last?.method == "POST" && watch.state.failures == 1 && watch.state.notion == before)
        for broken in ["{", Board.page().replacingOccurrences(of: "\"Due\":", with: "\"Missing\":"), Board.page(due: "yesterday")] {
            Board.serve(server, broken)
            _ = await Board.look(line, &watch)
            #expect(watch.state.notion == before && watch.state.problem != nil)
        }
    }

    @Test func largeDatabase() async throws {
        let server = try TestServer { request in
            if request.path.contains("comments") { return .text(Board.batch()) }
            guard request.path.contains("query") else { return .text(Board.schema) }
            let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any]
            let offset = (body?["start_cursor"] as? String).flatMap(Int.init) ?? 0
            let end = min(offset + 100, 5000)
            let rows = (offset..<end).map { Board.page(String(format: "%032d", $0)) }.joined(separator: ",")
            return .text(Board.batch(rows, more: end < 5000).replacingOccurrences(of: "after", with: String(end)))
        }
        let line = Board.client(server)
        var watch = initial
        #expect(await Board.look(line, &watch) == nil)
        #expect(watch.state.notion?.pages.count == 200 && watch.state.notion?.partial == ["one"])
        #expect(server.requests.count { $0.path.contains("comments") } == 15)
        #expect(server.requests.count { $0.path.contains("query") } == 2)
        #expect(await Board.look(line, &watch) == nil)
        #expect(server.peak == 1)
    }

    @Test(arguments: [403, 404])
    func inaccessible(_ status: Int) async throws {
        let server = try TestServer { request in
            if request.path.contains("hidden") { return .text("", status: status) }
            if request.path.contains("comments") { return .text(Board.batch()) }
            return .text(request.path.contains("query") ? Board.batch(Board.page()) : Board.schema)
        }
        var watch = initial
        watch.source = .notion(.init(person: "person", personalToken: true, databases: [.init(id: "hidden", name: "Planning")] + Board.picks.databases))
        _ = await Board.look(Board.client(server), &watch)
        #expect(watch.state.notion?.warnings.first?.contains("Planning") == true && watch.state.notion?.pages.count == 1)
    }

    @Test(arguments: [401, 429, 529])
    func refused(_ status: Int) async throws {
        let server = try TestServer { _ in .text(Board.token, status: status, headers: ["Retry-After": "2000"]) }
        let result = await Checker(notion: Board.client(server)).check(initial.source, headers: headers)
        let (state, _) = WatchJudge.judge(initial, result, now: .now)
        #expect(state.problem?.contains(Board.token) == false)
        if status == 401 { #expect(state.problem == Notion.expired) }
        else { #expect(WatchJudge.delay(after: result, for: initial, state: state) == 2000) }
    }

    @Test func redirectsAndLinks() async throws {
        let stranger = try TestServer { _ in .text("No") }
        let server = try TestServer { request in
            if request.method == "POST" { return .redirect(to: stranger.url(), status: 307) }
            return .text(Board.account)
        }
        let line = Board.client(server)
        if case .success = await line.discover(token: Board.token) { Issue.record("A redirect is not an answer") }
        #expect(stranger.requests.isEmpty && server.requests.count == 2)
        for host in ["http://www.notion.so", "https://notion.so.example.org", "https://someone@notion.com", "https://notnotion.com"] {
            #expect(Notion.pageID(host + "/" + Board.id) == nil)
        }
        #expect(Notion.headers("one\ntwo").isEmpty)
    }

    @Test func statusAlternativesAndTokenEcho() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        for type in ["select", "checkbox"] {
            var watch = initial
            let schema = Board.schema.replacingOccurrences(of: "\"status\"", with: "\"\(type)\"")
            func row(done: Bool) -> String {
                if type == "select" {
                    return Board.page(status: done ? "Completed" : "Pending").replacingOccurrences(of: "\"status\"", with: "\"select\"")
                }
                return Board.page().replacingOccurrences(of: #""type":"status","status":{"name":"Open"}"#, with: #""type":"checkbox","checkbox":\#(done)"#)
            }
            Board.serve(server, row(done: false), schema: schema)
            _ = await Board.look(line, &watch)
            #expect(watch.state.notion?.pages.count == 1)
            Board.serve(server, row(done: true), schema: schema)
            #expect(await Board.look(line, &watch) != nil)
            #expect(watch.state.notion?.pages.isEmpty == true)
        }
        var watch = initial
        Board.serve(server, Board.page(title: #"fake_token_"},{"plain_text":"for_local_tests"#))
        _ = await Board.look(line, &watch)
        #expect(watch.state.notion == nil && watch.state.problem?.contains(Board.token) == false)
    }

    @Test func withoutStatusOrAssignee() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        var watch = initial
        watch.source = .notion(.init(person: "person", personalToken: true, databases: Board.picks.databases, onlyMine: false))
        Board.serve(server, "", schema: #"{"properties":{"Name":{"type":"title"}}}"#)
        _ = await Board.look(line, &watch)
        Board.serve(server, Board.page(title: "Title\\n" + String(repeating: "界", count: 8000)), schema: #"{"properties":{}}"#)
        let news = await Board.look(line, &watch)
        #expect(news?.todos.isEmpty == true && news?.title.hasPrefix("New in Tasks: Title ") == true)
        #expect(watch.state.notion?.pages.first?.title.count == 160 && watch.state.notion?.pages.first?.status == nil)
        #expect(!server.requests.contains { $0.path.contains("comments") })
    }
}

@MainActor @Suite("Notion on disk")
final class NotionStoreTests: HomeTest {
    @Test func restartAndTask() async throws {
        let server = try TestServer { _ in .text("") }, line = Board.client(server)
        let store = try openStore()
        let id = try #require(store.addWatch(name: "Tasks", source: .notion(Board.picks), rule: .everything, headerVersion: 1))
        var watch = try #require(store.watches.first)
        Board.serve(server, "")
        _ = await Board.look(line, &watch)
        store.record(id, state: watch.state, draft: nil)
        Board.serve(server, Board.page())
        let news = await Board.look(line, &watch)
        let alert = try #require(store.record(id, state: watch.state, draft: news))
        let back = try openStore()
        var loaded = try #require(back.watches.first)
        let project = try #require(back.projects.first?.id)
        #expect(await Board.look(line, &loaded) == nil)
        #expect(back.addTasks(from: alert.id, [0], project: project)?.count == 1)
        #expect(back.addTasks(from: alert.id, [0], project: project)?.isEmpty == true)
        #expect(back.issues.first?.due?.text == "2030-01-02" && back.issues.first?.details == alert.link)
        #expect(try back.db.first("SELECT source || state FROM watches WHERE id = ?", id) { $0.text(0) }?.contains(Board.token) == false)
    }
}
