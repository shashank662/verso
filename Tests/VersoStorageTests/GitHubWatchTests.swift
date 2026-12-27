import Foundation
import Testing
@testable import VersoCore

@Suite("GitHub watches")
struct GitHubWatchTests {
    private final class Clock {
        let server: TestServer, checker: Checker
        var watch: Watch
        var address: String { server.url("") }
        var request: String { address + "/team/book/pull/1" }
        var talk: Talk? { watch.state.talks?[request] }
        let start = Date.now + 3600

        init() throws {
            server = try TestServer { _ in .hangUp }
            checker = Checker(onlineProbe: server.url("/probe"))
            watch = Watch(id: 1, name: "GitHub", source: .github(server: server.url("")), rule: .everything)
        }

        func date(_ seconds: Int) -> String { (start + Double(seconds)).formatted(.iso8601) }

        func comment(_ id: Int, _ who: String = "Ravi", at: Int? = nil, bot: Bool = false, review: Int? = nil, link: String? = nil) -> String {
            let parent = review.map { ",\"pull_request_review_id\":\($0)" } ?? ""
            return """
            {"id":\(id),"user":{"login":"\(who)","type":"\(bot ? "Bot" : "User")"},"body":"**Line** \(id)","created_at":"\(date(at ?? id))",
            "html_url":"\(link ?? request + "#note-\(id)")"\(parent)}
            """
        }

        func review(_ id: Int, _ state: String, _ text: String = "", who: String = "Anna", at: Int? = nil) -> String {
            let submitted = state == "PENDING" ? "null" : "\"\(date(at ?? id))\""
            return """
            {"id":\(id),"user":{"login":"\(who)"},"state":"\(state)","body":"\(text)","submitted_at":\(submitted),"html_url":"\(request)#review-\(id)"}
            """
        }

        @discardableResult func look(_ stamp: Int, at: Double = 0, ids: [Int] = [1], reviews: [String] = [], comments: [String] = [], lines: [String] = [],
                                     login: String = "sam", opened: [String: Date] = [:], search: String? = nil, fail: String? = nil, build: Bool = false, asked: Bool = false) async -> AlertDraft? {
            let repo = address + "/api/v3/repos/team/book", updated = date(stamp)
            let items = ids.map { #"{"number":\#($0),"title":"New page","repository_url":"\#(repo)","updated_at":"\#(updated)"}"# }
            let path = "/search/issues?q=is:pr+is:open+archived:false+"
            let count = server.requests.count
            server.answer { request in
                let route = String(request.path.dropFirst("/api/v3".count))
                if let fail, route.contains(fail) { return .text("", status: 500) }
                func page(_ rows: [String], size: Int) -> TestServer.Reply {
                    let number = Int(route.components(separatedBy: "&page=").last ?? "") ?? 1
                    return .text("[" + rows.dropFirst((number - 1) * size).prefix(size).joined(separator: ",") + "]")
                }
                switch route {
                case "/user": return .text(#"{"login":"\#(login)"}"#)
                case "/user/repos?sort=pushed&per_page=30":
                    return .text(build ? #"[{"full_name":"team/book","pushed_at":"\#(updated)"}]"# : "[]")
                case path + "review-requested:\(login)&sort=updated&per_page=20":
                    let issue = #"{"id":42,"number":2,"title":"The ending","user":{"login":"Bo"},"repository_url":"\#(repo)","html_url":"https://else.test/bad"}"#
                    return .text(#"{"items":[\#(asked ? issue : "")]}"#)
                case path + "author:\(login)&sort=updated&order=desc&per_page=20":
                    return .text(search ?? #"{"items":[\#(items.joined(separator: ","))]}"#)
                case let p where p.contains("/actions/runs?actor="):
                    return .text(#"{"workflow_runs":[{"id":52,"head_branch":"main","head_sha":"abc","status":"completed","conclusion":"failure"}]}"#)
                case "/repos/team/book/actions/runs/52/jobs?per_page=100": return .text(#"{"jobs":[]}"#)
                case let p where p.contains("/reviews?per_page=100"): return page(reviews, size: 100)
                case let p where p.contains("/issues/") && p.contains("/comments?since=") && p.contains("&per_page=100"): return page(comments, size: 100)
                case let p where p.contains("/comments?sort=created&direction=desc&per_page=50"): return page(lines, size: 50)
                default: Issue.record("Unexpected request \(route)"); return .text("", status: 404)
                }
            }
            let result = await checker.check(watch.source, headers: GitHub.headers("fake-token"), known: watch.state)
            guard case .found(let finding) = result else { Issue.record("No answer: \(result)"); return nil }
            #expect(finding.github?.account == login)
            #expect(server.requests.dropFirst(count).first?.path == "/api/v3/user")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let (next, alert) = WatchJudge.judge(watch, result, now: Date(timeIntervalSince1970: 1_766_484_000 + at), opened: opened, calendar: calendar)
            watch.state = next
            return alert
        }
    }

    @Test func commentsAndQuiet() async throws {
        let c = try Clock()
        #expect(await c.look(0, comments: [c.comment(99, at: -7200)]) == nil)
        let checked = try #require(c.talk?.checkedAt)
        #expect(c.server.requests.count == 7 && c.talk?.unread == 0)
        let one = await c.look(1, at: 10, comments: [c.comment(1), c.comment(2, bot: true), c.comment(3, "checks[bot]")])
        #expect(one?.title == "Ravi commented on “New page”" && one?.body == "Line 1" && one?.link == c.request + "#note-1")
        #expect(c.server.requests.count == 14 && c.server.requests.contains { $0.path.contains("since=\((checked - 900).formatted(.iso8601))&") })
        let two = [c.comment(1).replacing("Line", with: "Edited"), c.comment(5, at: 4), c.comment(4)]
        #expect(await c.look(2, at: 20, comments: two) == nil && c.talk?.unread == 3)
        let grouped = await c.look(2, at: 610)
        #expect(c.server.requests.count == 25 && grouped?.body == "Ravi: Line 4\nRavi: Line 5\n" + Talk.quietMessage)
        #expect(c.talk?.quiet != nil && c.watch.state.seenItems == [])
        #expect(await c.look(3, at: 1300, comments: [c.comment(6)]) == nil)
        #expect(await c.look(3, at: 86400)?.title == "1 more comment on “New page”")
        let many = await c.look(4, at: 87100, comments: [c.comment(7), c.comment(8), c.comment(9)])
        #expect(many?.body.hasSuffix(Talk.quietMessage) == true)
        let opened = await c.look(5, at: 87120, comments: [c.comment(10), c.comment(12)], opened: [c.request: c.start + 11])
        #expect(opened?.body == "Line 12" && c.talk?.quiet == nil && c.talk?.unread == 1)
        await c.look(6, at: 88000, comments: [c.comment(13), c.comment(14)])
        #expect(c.talk?.quiet != nil)
        let reply = await c.look(7, at: 88005, comments: [c.comment(15), c.comment(16, "SAM"), c.comment(17)])
        #expect(reply?.body == "Line 17" && c.talk?.unread == 1 && c.talk?.quiet == nil)
        #expect(c.server.requests.allSatisfy { $0.method == "GET" && $0.headers["authorization"] == "Bearer fake-token" && !$0.path.contains("fake-token") })
    }

    @Test func allCommentPagesCountIncludingADraftSubmittedLater() async throws {
        let c = try Clock()
        await c.look(0)
        let checked = try #require(c.talk?.checkedAt)
        let comments = (1...101).map { c.comment($0) }
        let lines = (102...151).reversed().map { c.comment($0) } + [c.comment(152, at: -7200, review: 900)]
        let reviews = [c.review(900, "COMMENTED", at: 200)]
        let result = await c.look(1, reviews: reviews, comments: comments, lines: lines)
        #expect(result?.body.contains("Line 152") == true && c.talk?.unread == 152)
        let since = (checked - GitLab.overlap).formatted(.iso8601)
        #expect(c.server.requests.contains { $0.path.hasSuffix("issues/1/comments?since=\(since)&per_page=100&page=2") })
        #expect(c.server.requests.contains { $0.path.hasSuffix("pulls/1/comments?sort=created&direction=desc&per_page=50&page=2") })
        #expect(await c.look(2, reviews: reviews, comments: comments, lines: lines) == nil)
        #expect(c.talk?.unread == 152 && c.watch.state.github?.waiting == [])
    }

    @Test func incompletePagesLeaveTheDiscussionPending() async throws {
        let c = try Clock()
        await c.look(0)
        let before = c.talk
        let comments = (1...100).map { c.comment($0) }
        let lines = (101...150).reversed().map { c.comment($0) }
        for (general, inline) in [(comments, []), ([], lines)] {
            #expect(await c.look(1, comments: general, lines: inline, fail: "&page=2") == nil)
            #expect(c.talk == before && c.watch.state.github?.waiting == [c.request])
        }
        // A server ignoring the page parameter must neither spin nor claim a complete answer.
        let count = c.server.requests.count
        #expect(await c.look(1, lines: lines + lines) == nil)
        #expect(c.server.requests.dropFirst(count).count { $0.path.contains("/comments?sort") } == 2)
        #expect(c.talk == before && c.watch.state.github?.waiting == [c.request])
        await c.look(1, comments: comments, lines: lines)
        #expect(c.talk?.unread == 150 && c.watch.state.github?.waiting == [])
    }

    @Test func laterReviewsHaveTheLastWord() async throws {
        let c = try Clock()
        await c.look(0)
        let reviews = (1...100).map { c.review($0, "COMMENTED") } + [c.review(101, "APPROVED")]
        await c.look(1, reviews: reviews, fail: "&page=2")
        #expect(c.talk?.updatedAt == c.date(0) && c.watch.state.github?.waiting == [c.request])
        #expect(await c.look(1, reviews: reviews)?.title == "Anna approved “New page”")
        #expect(c.server.requests.count { $0.path.contains("/reviews?") } == 5)
        let many = [c.review(1, "APPROVED")] + (2...1000).map { c.review($0, "COMMENTED") }
        let lines = (1...500).reversed().map { c.comment($0, at: -7200) }
        await c.look(2, reviews: many, lines: lines)
        #expect(c.talk?.isApproved == true && c.talk?.updatedAt == c.date(2))
        #expect(c.server.requests.count { $0.path.contains("/reviews?") } == 16)
        #expect(c.server.requests.contains { $0.path.hasSuffix("per_page=50&page=11") })
        let more = many + [c.review(1001, "DISMISSED")]
        let line = c.comment(501, at: -18000, review: 1001)
        let published = await c.look(3, reviews: more, lines: lines + [line])
        #expect(published?.body == "Line 501" && c.talk?.isApproved == false)
        #expect(c.talk?.updatedAt == c.date(3) && c.watch.state.github?.waiting == [])
    }

    @Test func aFullLastPageNeedsAnEmptyProbe() async throws {
        let c = try Clock()
        await c.look(0)
        let many = (1...10000).map { #"{"id":\#($0),"state":"PENDING"}"# }
        let before = c.talk
        let count = c.server.requests.count
        await c.look(1, reviews: many + [c.review(10001, "APPROVED")])
        #expect(c.server.requests.dropFirst(count).count { $0.path.contains("/reviews?") } == 101)
        #expect(c.talk == before && c.watch.state.github?.waiting == [c.request])
        await c.look(1, reviews: many)
        #expect(c.talk?.updatedAt == c.date(1) && c.watch.state.github?.waiting == [])
        #expect(c.server.requests.filter { $0.path.contains("/reviews?") }.last?.path.hasSuffix("&page=101") == true)
    }

    @Test func reviewsAndDrafts() async throws {
        let c = try Clock()
        let line = c.comment(900, "lint[bot]", at: -18000, bot: true, review: 2, link: c.request + "0#other")
        await c.look(0)
        #expect(await c.look(1, reviews: [c.review(2, "PENDING", "Later")], lines: [line]) == nil && c.talk?.unread == 0)
        let published = await c.look(2, reviews: [c.review(2, "COMMENTED")], lines: [line])
        #expect(published?.title == "lint[bot] commented on “New page”" && published?.link == c.request && published?.body == "Line 900")
        let change = await c.look(3, at: 610, reviews: [c.review(3, "CHANGES_REQUESTED", "**Fix** this")], lines: [line])
        #expect(change == nil && c.talk?.updatedAt == c.date(2))
        let retry = await c.look(3, at: 610, reviews: [c.review(2, "COMMENTED"), c.review(3, "CHANGES_REQUESTED", "**Fix** this")], lines: [line])
        #expect(retry?.body == "Asks for changes: Fix this" && retry?.link == c.request + "#review-3")
        #expect(await c.look(4, at: 1220, reviews: [c.review(4, "CHANGES_REQUESTED")])?.body == "Asks for changes\n" + Talk.quietMessage)
        let mine = await c.look(5, at: 1221, reviews: [c.review(5, "APPROVED", who: "Sam"), c.review(6, "COMMENTED", "Now")])
        #expect(mine?.body == "Now" && c.talk?.unread == 1 && c.talk?.isApproved == false)
        let hundred = (10...109).map { c.review($0, "COMMENTED") }
        let fallback = await c.look(6, at: 1900, reviews: hundred, lines: [c.comment(111, review: 200, link: "https://else.test/team/book/pull/1")])
        #expect(fallback?.body == "Line 111" && fallback?.link == c.request)
    }

    /// Accounts get deleted, and very old comments on a line belong to no review.
    @Test func goneAccounts() async throws {
        let c = try Clock()
        await c.look(0)
        func gone(_ text: String) -> String { text.replacing(/"user":\{[^}]*\}/, with: "\"user\":null") }
        let alert = await c.look(1, reviews: [gone(c.review(1, "COMMENTED", "Bye"))], comments: [gone(c.comment(2))], lines: [c.comment(3)])
        #expect(alert?.title == "3 comments on “New page”" && alert?.body.hasPrefix("ghost: Line 2\nRavi: Line 3") == true)
        #expect(c.watch.state.github?.waiting == [])
    }

    /// Only the newest twenty are asked for. The others are still open, and nothing waits because of them.
    @Test func moreThanTwenty() async throws {
        let c = try Clock(), repo = c.address + "/api/v3/repos/team/book"
        func list(_ ids: [Int], _ stamp: Int) -> String {
            #"{"total_count":45,"items":["# + ids.map { #"{"number":\#($0),"title":"New page","repository_url":"\#(repo)","updated_at":"\#(c.date(stamp))"}"# }.joined(separator: ",") + "]}"
        }
        await c.look(0, search: list(Array(2...21), 0))
        let first = try #require(c.watch.state.github?.askedAt)
        #expect(c.watch.state.talks?.count == 20 && c.talk == nil)
        let alert = await c.look(1, comments: [c.comment(1)], search: list([1], 1))
        #expect(alert?.body == "Line 1" && c.watch.state.talks?.count == 21 && c.watch.state.github.flatMap(\.askedAt).map { $0 > first } == true)
        for i in 1...4 { await c.look(10 + i, search: list((1...20).map { i * 100 + $0 }, 10 + i)) }
        #expect((60...81).contains(c.watch.state.talks?.count ?? 0))
    }

    @Test func approvals() async throws {
        let c = try Clock()
        let first = c.review(1, "APPROVED", "Looks **good**")
        await c.look(0)
        let approved = await c.look(1, reviews: [first])
        #expect(approved?.title == "Anna approved “New page”" && approved?.body == "Looks good" && approved?.level == .good)
        #expect(c.talk?.unread == 0 && c.talk?.approved == ["anna"])
        #expect(await c.look(2, reviews: [first, c.review(2, "DISMISSED", who: "ANNA")]) == nil && c.talk?.isApproved == false)
        #expect(await c.look(3, reviews: [c.review(3, "APPROVED")])?.title == approved?.title && c.watch.state.seenItems == [])
        await c.look(4, reviews: [first, c.review(4, "CHANGES_REQUESTED")])
        #expect(c.talk?.isApproved == false)
        #expect(await c.look(5, reviews: [c.review(5, "APPROVED")], opened: [c.request: c.start + 6]) == nil && c.talk?.isApproved == true)
    }

    @Test func waitingAndPartialAnswers() async throws {
        let c = try Clock(), ids = Array(1...20)
        await c.look(0, ids: ids)
        #expect(c.server.requests.count == 19 && c.watch.state.github?.waiting?.count == 15)
        for i in 1...3 {
            await c.look(i, ids: ids.reversed())
            let done = c.server.requests.suffix(19).filter { $0.path.contains("/reviews?") }.map { $0.path }
            #expect(Set(done) == Set((1...5).map { "/api/v3/repos/team/book/pulls/\(i * 5 + $0)/reviews?per_page=100" }))
        }
        let old = c.talk
        for search in [#"{"items":[],"incomplete_results":true}"#, #"{"items":[],"total_count":45}"#, #"{"items":[null,{"number":1}]}"#] {
            await c.look(4, search: search)
            #expect(c.talk == old)
        }
        for failed in ["/reviews?", "/issues/", "/comments?sort"] {
            let result = await c.look(5, reviews: [c.review(1, "APPROVED")], comments: [c.comment(2)], fail: failed)
            #expect(result == nil && c.talk == old && c.watch.state.github?.waiting == [c.request])
        }
        for bad in ["{}", "null", c.comment(1, "fake-token"), c.comment(1, "fake-\\u0074oken")] {
            await c.look(5, comments: [bad])
            #expect(c.talk == old)
        }
        let retry = await c.look(5, comments: [c.comment(2)])
        #expect(retry?.body == "Line 2" && c.talk?.updatedAt == c.date(5))
        await c.look(6, ids: [])
        #expect(c.watch.state.talks == [:])
    }

    @Test func reviewRequestsAndHourlyLimit() async throws {
        let c = try Clock()
        await c.look(0)
        let first = await c.look(1, asked: true)
        #expect(first?.title == "Bo asks for your review" && first?.link == c.address + "/team/book/pull/2")
        #expect(await c.look(2, asked: true) == nil)
        for i in 1...7 {
            let alert = await c.look(i + 2, reviews: [c.review(i, "APPROVED", who: "person-\(i)")])
            #expect(alert?.silent == false)
        }
        #expect(c.watch.state.seenItems == ["todo-review-42"])
    }

    @Test func togetherAndAnotherAccount() async throws {
        let c = try Clock()
        await c.look(0)
        let alert = await c.look(1, reviews: [c.review(1, "APPROVED", "Ship")], comments: [c.comment(2)], build: true)
        #expect(alert?.title == "1 workflow failed, 1 pull request with new comments, 1 approved" && alert?.level == .warning)
        #expect(alert?.body.contains("Ship") == true && alert?.link == c.address + "/team/book/actions/runs/52")
        #expect(c.watch.state.seenItems == ["team/book:abc:52.1:FAILED"])
        let changed = await c.look(2, comments: [c.comment(3, at: -7200)], login: "kim")
        #expect(changed == nil && c.watch.state.seenItems == [] && c.talk?.unread == 0 && c.watch.state.github?.projects == [])
        #expect(c.talk?.approved == [] && c.watch.state.recentAlerts.isEmpty)
    }
}

extension GitHubWatchTests {
    private final class Offline: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        override func stopLoading() {}
    }

    @Test func failures() async throws {
        let c = try Clock(), headers = GitHub.headers("fake-token"), source = c.watch.source
        #expect(await c.checker.check(source) == .unreadable("It needs a token"))
        let unsafe = WatchSource.github(server: "http://outside.test")
        #expect(await c.checker.check(unsafe, headers: headers) == .unreadable("The address has to start with https, or others could read the token on its way"))
        #expect(await c.checker.check(.github(server: c.address + "/path"), headers: headers) == .unreadable("That isn’t a web address"))
        #expect(c.server.requests.isEmpty)
        let offline = Checker(fetcher: Fetcher(silence: 2, total: 3, protocols: [Offline.self]))
        #expect(await offline.check(source, headers: headers) == .offline)
        for status in [401, 403, 429, 500] {
            c.server.answer { _ in .text("", status: status) }
            let result = await c.checker.check(source, headers: headers)
            #expect(result == (status <= 403 ? .unreadable("GitHub doesn’t accept its token any more") : .down(status == 500 ? "The server had an error (HTTP 500)" : "GitHub didn’t answer")))
        }
        c.server.answer { _ in .text("", status: 403, headers: ["X-RateLimit-Remaining": "0"]) }
        for _ in 1...4 {
            let result = await c.checker.check(source, headers: headers)
            #expect(result == .down("GitHub didn’t answer"))
            let (state, alert) = WatchJudge.judge(c.watch, result, now: .now)
            #expect(alert == nil)
            c.watch.state = state
        }
        c.server.stop()
        #expect(await c.checker.check(source, headers: headers) == .down("The server refused the connection"))
    }

    @Test func switchAndVisits() async throws {
        let c = try Clock()
        await c.look(0)
        await c.look(1, comments: [c.comment(1), c.comment(2), c.comment(3)], build: true)
        #expect(c.talk?.quiet != nil)
        let watch = c.watch, request = c.request
        let edited = try await MainActor.run {
            let home = try HomeTest(), store = try home.openStore()
            _ = store.addWatch(name: watch.name, source: watch.source, rule: watch.rule, state: watch.state)
            store.visited(try #require(URL(string: request + "/files#discussion")), now: .now + 7200)
            try store.loadWatches()
            var edit = store.watches[0]
            #expect(edit.state.talks?[request]?.quiet == nil && edit.state.talks?[request]?.unread == 0)
            edit.source = .github(server: watch.source.address!, comments: false)
            #expect(store.updateWatch(edit))
            #expect(store.watches[0].state.talks == nil && store.watches[0].state.github?.waiting == nil)
            #expect(store.watches[0].state.seenItems == watch.state.seenItems)
            return store.watches[0]
        }
        c.watch = edited
        let count = c.server.requests.count
        #expect(await c.look(2, build: true) == nil && c.watch.state.talks == nil)
        #expect(!c.server.requests.dropFirst(count).contains { $0.path.contains("author:") })
        c.watch.source = watch.source
        let on = await c.look(3, reviews: [c.review(4, "APPROVED", at: -7200)], comments: [c.comment(3, at: -7200)], build: true)
        #expect(on == nil && c.talk?.isApproved == true && c.talk?.unread == 0)
    }
}

extension GitHubWatchTests {
    @Test func honourTheServersWait() async throws {
        let server = try TestServer { _ in .text("", status: 429, headers: ["Retry-After": "3600"]) }
        let checker = Checker(onlineProbe: server.url("/probe"))
        for source in [WatchSource.github(server: server.url("")), .site(url: server.url("/"))] {
            let watch = Watch(id: 1, name: "Busy", source: source, rule: .outage, every: 60)
            let result = await checker.check(source, headers: GitHub.headers("fake-token"))
            guard case .down(_, let wait) = result else { Issue.record("Expected a refusal"); return }
            #expect(wait == 3600)
            for failures in [1, 5] {
                var state = WatchState()
                state.failures = failures
                #expect(WatchJudge.delay(after: result, for: watch, state: state) >= 3600)
            }
        }
    }
}

extension GitHubWatchTests {
    @Test func onlyAnExpiredSignInNeedsGh() async throws {
        let c = try Clock()
        for (token, status, needsGh) in [("gho_old", 401, true), ("ghu_old", 401, true), ("ghp_mine", 401, false),
                                         ("github_pat_mine", 401, false), ("gho_old", 403, false)] {
            c.server.answer { _ in .text("", status: status) }
            let result = await c.checker.check(c.watch.source, headers: GitHub.headers(token))
            guard case .unreadable(let words) = result else { Issue.record("Expected a refusal"); continue }
            #expect(words.contains("gh auth login") == needsGh)
            #expect(words.contains("Use gh’s") == needsGh)
        }
    }
}
