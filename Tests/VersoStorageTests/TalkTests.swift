import Foundation
import Testing
@testable import VersoCore

@Suite("Comments and approvals")
struct TalkTests {
    let request = Talk.Request(key: "7", title: "Keep the timer", project: "quiz", number: "!7", link: "request")
    let start = Date(timeIntervalSince1970: 1_766_484_000)
    let quiet = "I’ll stay quiet about this one until you open it from here, or until tomorrow."
    func note(_ id: Int, _ who: String = "Ravi") -> Remark {
        Remark(id: id, who: who, text: "Line \(id)", date: start + Double(id), link: "link-\(id)", isMine: who == "Sam")
    }

    func look(_ talk: inout Talk, _ ids: [Int], at seconds: Double, opened: Date? = nil, approvals: [String] = []) -> [AlertDraft] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let (next, news) = Talk.check(request, before: talk, remarks: ids.map { note(abs($0), $0 < 0 ? "Sam" : "Ravi") },
                                     approvals: approvals.map { .init(user: $0, name: $0) }, since: start, created: nil,
                                     opened: opened, now: start + seconds, calendar: calendar)
        talk = next
        return news.map(\.alert)
    }

    @Test func threeInARow() throws {
        var talk = Talk()
        let one = try #require(look(&talk, [1], at: 10).first)
        #expect(one == AlertDraft(title: "Ravi commented on “Keep the timer”", body: "Line 1", details: [Detail("Project", "quiz !7")], link: "link-1"))
        #expect(look(&talk, [1, 2], at: 50).isEmpty && talk.unread == 2)
        #expect(look(&talk, [3, 2], at: 609).isEmpty && talk.count == 2)
        let two = try #require(look(&talk, [], at: 610).first)
        #expect(two.title == "Ravi commented 2 times on “Keep the timer”" && two.link == "link-2")
        #expect(two.body == "Ravi: Line 2\nRavi: Line 3\n" + quiet && talk.quiet == start + 610 && talk.unread == 3)
        #expect(look(&talk, [3], at: 1500).isEmpty)
        #expect(look(&talk, [], at: 86400).isEmpty && talk.quiet == nil && talk.unread == 3)
        #expect(look(&talk, [4], at: 86500).first?.body == "Line 4")
    }

    @Test func aBusyDay() throws {
        var talk = Talk()
        let eight = try #require(look(&talk, Array(1...8), at: 10).first)
        #expect(eight.link == "link-1" && eight.title == "Ravi commented 8 times on “Keep the timer”")
        #expect(eight.body == "Ravi: Line 7\nRavi: Line 8\n" + quiet)
        #expect(look(&talk, Array(9...12), at: 900).isEmpty && talk.held.map(\.id) == [10, 11, 12])
        let next = try #require(look(&talk, [], at: 86400).first)
        #expect(next.title == "4 more comments on “Keep the timer”" && next.link == "link-9" && next.body.hasSuffix(quiet))
        #expect(look(&talk, [13], at: 90000).isEmpty && talk.unread == 13)
        #expect(look(&talk, [], at: 2 * 86400).first?.title == "1 more comment on “Keep the timer”" && talk.quiet == nil)
    }

    @Test func midnightHere() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let late = try Date("2025-12-23T18:29:00Z", strategy: .iso8601)
        let (talk, _) = Talk.check(request, before: Talk(), remarks: [note(1), note(2), note(3)], approvals: nil, since: nil, created: nil, opened: nil, now: late, calendar: calendar)
        let (next, news) = Talk.check(request, before: talk, remarks: [note(4)], approvals: nil, since: nil, created: nil, opened: nil, now: late + 60, calendar: calendar)
        #expect(next.quiet == nil && news.first?.alert.title == "1 more comment on “Keep the timer”")
    }

    @Test func replyingAndOpening() {
        var talk = Talk()
        _ = look(&talk, [1, 2, 3], at: 10)
        #expect(look(&talk, [4, -5, 6], at: 12).first?.body == "Line 6" && talk.unread == 1 && talk.quiet == nil)
        #expect(look(&talk, [-5, 6, 7], at: 15).isEmpty && talk.count == 1)
        #expect(look(&talk, [8, 9], at: 18, opened: start + 8).first?.body == "Line 9" && talk.unread == 1)
        #expect(look(&talk, [10], at: 20, opened: start + 8).isEmpty && talk.unread == 2)
        #expect(look(&talk, [-11], at: 30).isEmpty && talk.unread == 0 && talk.count == 0)
    }

    @Test func approvedAgain() throws {
        var talk = Talk()
        _ = look(&talk, [1, 2, 3], at: 10)
        let one = try #require(look(&talk, [], at: 11, approvals: ["Ravi Shah"]).first)
        #expect(one == AlertDraft(title: "Ravi Shah approved “Keep the timer”", body: "", details: [Detail("Project", "quiz !7")], link: "request", level: .good))
        #expect(look(&talk, [4], at: 20, approvals: ["Ravi Shah"]).isEmpty)
        #expect(look(&talk, [], at: 30).isEmpty)
        #expect(look(&talk, [], at: 40, approvals: ["Ravi Shah", "Meera"]).first?.title == "Ravi Shah and Meera approved “Keep the timer”")
        #expect(look(&talk, [], at: 50, approvals: ["Samir", "Mo", "Cal", "Meera"]).first?.title == "Samir and 2 others approved “Keep the timer”")
        #expect(talk.quiet != nil && talk.count == 1)
    }

    @Test func firstLookAndLater() {
        func first(_ since: Date?, _ created: Date) -> [String] {
            Talk.check(request, before: nil, remarks: [note(1), note(2, "Meera"), note(3)], approvals: [.init(user: "a", name: "Anna")],
                       since: since, created: created, opened: nil, now: start + 10, calendar: .current).1.map { $0.alert.title }
        }
        #expect(first(nil, start).isEmpty)
        #expect(first(start + 1, start) == ["2 comments on “Keep the timer”"])
        #expect(first(start, start + 1) == ["3 comments on “Keep the timer”", "Anna approved “Keep the timer”"])
    }

    @Test func onlyTheWords() {
        let text = "  > a quote\n<!-- hi\nthere -->\n![status](https://example.org) <img alt='gone'>\n**Please** [rename](link) `this`.\n\nNext point."
        #expect(Remark.words(text) == "Please rename this. Next point.")
        let long = Remark.words("> no\n" + String(repeating: "abc ", count: 50000))
        #expect(long.count <= 160 && long.hasSuffix("…") && long.hasPrefix("abc"))
        let who = String(repeating: "x", count: 80)
        let item = Talk.Request(key: "1", title: who, project: "quiz", number: "!1", link: "url")
        let notes = (1...2).map { Remark(id: $0, who: who, text: long, date: start, link: "", isMine: false) }
        let news = Talk.check(item, before: Talk(), remarks: notes, approvals: nil, since: nil, created: nil, opened: nil, now: start, calendar: .current).1
        #expect(news.first?.alert.title == "\(WatchJudge.clip(who, to: 40)) commented 2 times on “\(WatchJudge.clip(who, to: 60))”")
        #expect(news.first?.alert.body.split(separator: "\n").allSatisfy { $0.count <= 90 } == true)
    }

    static let ravi = #"{"username":"ravi","name":"Ravi Shah"}"#
    static func merge(_ id: Int = 7, count: Int = 1, updated: String = "2025-12-23T12:01:00Z", approvals: String = "") -> String {
        #"{"id":"gid://gitlab/MergeRequest/\#(id)","iid":"\#(id)","title":"Keep the timer","webPath":"/web/quiz/-/merge_requests/\#(id)","createdAt":"2025-12-21T12:00:00Z","updatedAt":"\#(updated)","userNotesCount":\#(count),"project":{"name":"quiz","fullPath":"web/quiz"},"approvedBy":{"nodes":[\#(approvals)]}}"#
    }
    static func answer(_ requests: [String], todos: [String] = []) -> String {
        #"{"data":{"currentUser":{"username":"sam","todos":{"nodes":[\#(todos.joined(separator: ","))]},"authoredMergeRequests":{"nodes":[\#(requests.joined(separator: ","))]}},"recent":{"nodes":[]}}}"#
    }
    static func notes(_ server: String, _ text: String = "Looks good") -> String {
        let nodes = ["Note", "DiffNote", "DiscussionNote", "Note"].enumerated().map { i, type in
            #"{"id":"gid://gitlab/\#(type)/\#(10+i)","system":\#(i == 3),"internal":false,"createdAt":"2025-12-23T12:01:0\#(i).123Z","url":"\#(server)/web/quiz/-/merge_requests/7#note_\#(10+i)","body":"\#(text)","author":\#(ravi)}"#
        }
        return #"{"data":{"m0":{"id":"gid://gitlab/MergeRequest/7","notes":{"nodes":[\#(nodes.joined(separator: ","))]}}}}"#
    }

    @Test func questionsAndLimits() throws {
        let now = try Date("2025-12-23T12:00:00Z", strategy: .iso8601)
        let old = GitLabMemory(account: "sam", askedAt: now, talks: [:])
        let query = GitLab.question(user: "sam", memory: old, size: .usual, now: now)
        #expect(query.contains("authoredMergeRequests(state: opened, sort: UPDATED_DESC, first: 20) { pageInfo { hasNextPage } nodes { id iid title webPath createdAt updatedAt userNotesCount project { name fullPath } approvedBy { nodes { username name } } } } } recent:"))
        #expect(!query.contains("approvalsRequired") && !query.contains("approvalsLeft") && !query.contains(" approved "))
        let requests = [Self.merge(9, count: 0), Self.merge(8, updated: "2025-12-23T11:44:59Z"), Self.merge().replacing("MergeRequest/7", with: "MergeRequest/1x")] + (1...7).map { Self.merge($0) }
        let content = try GitLab.read(Data(Self.answer(requests).utf8)).get().content
        let ids = GitLab.changed(content, old)
        #expect(ids == (1...7).map { "gid://gitlab/MergeRequest/\($0)" })
        #expect(GitLab.comments([ids[0]]) == #"{ m0: mergeRequest(id: "gid://gitlab/MergeRequest/1") { id notes(filter: ONLY_COMMENTS, last: 20) { nodes { id system createdAt url body author { username name } } } } }"#)
        #expect(GitLab.comments(["gid://gitlab/MergeRequest/3x", "1", "gid://gitlab/Project/1"]) == nil)
        #expect(GitLab.comments(ids)?.contains("m4:") == true && GitLab.comments(ids)?.contains("m5:") == false)
        let found = GitLab.finding(content, server: "https://git.example.com", memory: old, isWhole: true, served: now, comments: Dictionary(uniqueKeysWithValues: ids.prefix(5).map { ($0, [Remark]()) }))
        #expect(GitLab.changed(content, found.gitlab).prefix(2) == ids.suffix(2))
    }

    @Test func retryAndReapproval() async throws {
        let server = try TestServer { _ in .text(Self.answer([Self.merge(approvals: Self.ravi)]), headers: ["Date": "Tue, 23 Dec 2025 12:00:00 GMT"]) }
        let address = server.url(""), checker = Checker()
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: address), rule: .everything)
        func look() async -> AlertDraft? {
            let checked = await checker.check(watch.source, headers: ["PRIVATE-TOKEN": "pretend-token"], known: watch.state)
            let (state, draft) = WatchJudge.judge(watch, checked, now: start)
            watch.state = state
            return draft
        }
        #expect(await look() == nil && watch.state.gitlab?.talks?.count == 1 && server.requests.count == 2)
        let good = Self.notes(address)
        for reply in [TestServer.Reply.text("", status: 503), .text("broken"), .text(#"{"data":{"m0":null}}"#), .text(good.replacing("DiffNote", with: "Fault")), .text(good.replacing(#"{"data":"#, with: #"{"errors":[{}],"data":"#))] {
            server.answer { request in request.path.contains("ONLY_COMMENTS") ? reply : .text(Self.answer([Self.merge()]), headers: ["Date": "Tue, 23 Dec 2025 13:00:00 GMT"]) }
            #expect(await look() == nil && watch.state.gitlab?.waiting == ["gid://gitlab/MergeRequest/7"])
        }
        server.answer { request in request.path.contains("ONLY_COMMENTS") ? .text(good) : .text(Self.answer([Self.merge()])) }
        let alert = try #require(await look())
        #expect(alert.title == "Ravi Shah commented 3 times on “Keep the timer”" && alert.link == address + "/web/quiz/-/merge_requests/7#note_10")
        #expect(watch.state.gitlab?.waiting == [] && server.requests.allSatisfy { $0.method == "GET" })
        for name in [Self.ravi, "", Self.ravi] {
            let approval = [name, #"{"username":"sam","name":"Sam"}"#].filter { !$0.isEmpty }.joined(separator: ",")
            server.answer { _ in .text(Self.answer([Self.merge(approvals: approval)])) }
            let draft = await look()
            #expect(draft?.title == (name.isEmpty ? nil : "Ravi Shah approved “Keep the timer”"))
        }
        server.answer { _ in .text(Self.answer([])) }
        #expect(await look() == nil && watch.state.gitlab?.talks?.isEmpty == true)
    }

    @Test func toDosAndSummary() throws {
        let actions = ["review_submitted", "mentioned", "directly_addressed", "assigned", "build_failed", "approval_required"]
        let todos = actions.enumerated().map { GitLabTests.todo($0 + 1, $1).replacing("requests/7", with: "requests/7/diffs#note_9") } + [GitLabTests.todo(7, "mentioned").replacing("requests/7", with: "requests/70")]
        let content = try GitLab.read(Data(Self.answer([Self.merge()], todos: todos).utf8)).get().content
        let old = GitLabMemory(account: "sam", askedAt: start, talks: [:])
        let finding = GitLab.finding(content, server: "https://git.example.com", memory: old, isWhole: true, served: start)
        #expect(finding.news?.map(\.id) == ["todo-4", "todo-5", "todo-6", "todo-7"])
        let news = ["comments-1", "comments-2", "approved-1", "1-FAILED"].map { News(id: $0, alert: AlertDraft(title: $0, body: "", level: $0 == "1-FAILED" ? .warning : .info)) }
        #expect(GitLab.alert(for: news)?.title == "1 pipeline failed, 2 merge requests with new comments, 1 approved")
    }

    @Test func nothingPrivate() throws {
        let server = "https://git.example.com"
        let content = try GitLab.read(Data(Self.answer([Self.merge(approvals: Self.ravi)]).utf8)).get().content
        let text = Self.notes(server, "pretend-token")
        let comments = GitLab.comments(Data(text.utf8), for: ["gid://gitlab/MergeRequest/7"], user: "sam")
        let found = GitLab.finding(content, server: server, memory: GitLabMemory(account: "sam", askedAt: start, talks: [:]), isWhole: true, served: start, comments: comments)
        for word in ["pretend-token", "Ravi Shah", "ravi", "note_11", "Keep the timer"] { #expect(GitLab.gives(away: word, found)) }
        #expect(!GitLab.gives(away: "safe", found))
        var talk = Talk(), waiting = Finding(value: "")
        _ = look(&talk, [1], at: 5)
        _ = look(&talk, [2], at: 10)
        waiting.gitlab = GitLabMemory(account: "sam", talks: ["request": talk])
        for word in ["Line 2", "Ravi", "link-2"] { #expect(GitLab.gives(away: word, waiting)) }
    }

    @Test @MainActor func oldMemorySwitchAndVisits() throws {
        let old = try JSONDecoder().decode(GitLabMemory.self, from: Data(#"{"account":"sam","projects":[],"lastTodo":4}"#.utf8))
        let source = try JSONDecoder().decode(WatchSource.self, from: Data(#"{"gitlab":{"server":"https://git.example.com"}}"#.utf8))
        #expect(old.talks == nil && source == .gitlab(server: "https://git.example.com"))
        let place = try HomeTest(), store = try place.openStore()
        let url = try #require(URL(string: "https://git.example.com/team/sub/quiz/-/merge_requests/1/diffs#note_43"))
        let key = try #require(Store.requestKey(url))
        var state = WatchState(), talk = Talk()
        _ = look(&talk, [1, 2, 3], at: 10)
        state.gitlab = GitLabMemory(account: "sam", lastTodo: 4, talks: [key: talk])
        _ = store.addWatch(name: "GitLab", source: source, rule: .everything, state: state)
        for i in 1...51 { store.visited(URL(string: "https://host/team/project/pull/\(i)/files?x=1")!, now: start + Double(i)) }
        store.visited(url, now: start + 60)
        #expect(store.openedRequests.count == 50 && store.openedRequests[key] == start + 60)
        #expect(store.openedRequests["https://host:443/team/project/pull/51"] != nil && store.openedRequests["https://host:443/team/project/pull/1"] == nil)
        #expect(Store.requestKey(URL(string: "https://host/owner/project/pull/1x")!) == nil)
        try store.loadWatches()
        var watch = store.watches[0]
        #expect(watch.state.gitlab?.talks?[key]?.unread == 0 && watch.state.gitlab?.talks?[key]?.quiet == nil)
        watch.source = .gitlab(server: "https://git.example.com", comments: false)
        #expect(store.updateWatch(watch))
        #expect(store.watches[0].state.gitlab?.talks == nil && store.watches[0].state.gitlab?.lastTodo == 4)
        watch.source = source
        #expect(store.updateWatch(watch) && store.watches[0].state.gitlab?.talks == nil)
    }

    @Test func offThenOn() async throws {
        let server = try TestServer { _ in .text(Self.answer([Self.merge(approvals: Self.ravi)])) }
        let checker = Checker(), headers = ["PRIVATE-TOKEN": "pretend-token"]
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: server.url(), comments: false), rule: .everything)
        watch.state.gitlab = GitLabMemory(account: "sam", askedAt: start, talks: [:])
        watch.state.seenItems = []
        let off = await checker.check(watch.source, headers: headers, known: watch.state)
        let (state, alert) = WatchJudge.judge(watch, off, now: start)
        #expect(server.requests.count == 1 && !server.requests[0].path.contains("authoredMergeRequests"))
        #expect(state.gitlab?.talks == nil && alert == nil)
        watch.state = state
        watch.source = .gitlab(server: server.url())
        let on = await checker.check(watch.source, headers: headers, known: watch.state)
        let (next, draft) = WatchJudge.judge(watch, on, now: start + 120)
        #expect(server.requests.count == 2 && server.requests.last?.path.contains("authoredMergeRequests") == true)
        #expect(next.gitlab?.talks?.values.first?.approved == ["ravi"] && draft == nil)
    }

    @Test func aQuietRequestCanSlipOffTheFirstPage() throws {
        let server = "https://git.example.com", key = server + "/web/quiz/-/merge_requests/7"
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: server), rule: .everything)
        var quiet = Talk()
        _ = look(&quiet, [1, 2, 3], at: 30)
        watch.state.gitlab = GitLabMemory(account: "sam", askedAt: start, talks: [key: quiet])
        func page(_ ids: [Int], more: Bool) throws {
            var content = try GitLab.read(Data(Self.answer(ids.map { Self.merge($0) }).utf8)).get().content
            content.currentUser?.authoredMergeRequests?.pageInfo = .init(hasNextPage: more)
            let finding = GitLab.finding(content, server: server, memory: watch.state.gitlab, isWhole: true, served: start + 60)
            watch.state = WatchJudge.judge(watch, .found(finding), now: start + 60).0
        }
        try page(Array(8...27), more: true)
        #expect(quiet.quiet != nil && watch.state.talks?[key] == quiet)
        try page([7], more: true)
        #expect(watch.state.talks?[key]?.quiet == quiet.quiet)
        for i in 1...6 { try page((1...20).map { i * 100 + $0 }, more: true) }
        #expect(watch.state.talks?.count == 100)
        try page([], more: false)
        #expect(watch.state.talks == [:])
    }

    @Test func incompleteListAndBoundedMemory() throws {
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: "https://git.example.com"), rule: .everything)
        let content = try GitLab.read(Data(Self.answer((1...45).map { Self.merge($0) }).utf8)).get().content
        let first = GitLab.finding(content, server: "https://git.example.com", memory: nil, isWhole: true, served: start)
        watch.state = WatchJudge.judge(watch, .found(first), now: start).0
        #expect(watch.state.gitlab?.talks?.count == 40)
        let empty = try GitLab.read(Data(Self.answer([]).utf8)).get().content
        let partial = GitLab.finding(empty, server: "https://git.example.com", memory: watch.state.gitlab, isWhole: false, served: start + 100)
        #expect(partial.gitlab?.askedAt == start && partial.gitlab?.talks?.count == 40)
    }

    @Test @MainActor func openWhileChecking() async throws {
        let place = try HomeTest(), store = try place.openStore(), gate = Gate(patience: .never)
        let server = try TestServer { _ in .hangUp }
        let address = server.url(""), good = Self.notes(address), secrets = MemorySecrets()
        server.answer { request in
            if !request.path.contains("ONLY_COMMENTS") { return .text(Self.answer([Self.merge()])) }
            var reply = TestServer.Reply.text(good)
            reply.gate = gate
            return reply
        }
        // The answer is held back for as long as the main thread is busy with other tests, so nobody may run out of patience.
        let engine = WatchEngine(store: store, checker: Checker(fetcher: Fetcher(silence: 86400, total: 86400)), secrets: secrets)
        var state = WatchState()
        state.gitlab = GitLabMemory(account: "sam", askedAt: try Date("2025-12-23T12:00:00Z", strategy: .iso8601), talks: [:])
        state.seenItems = []
        let id = try #require(store.addWatch(name: "GitLab", source: .gitlab(server: address), rule: .everything, headerVersion: 1, state: state))
        secrets.set(["PRIVATE-TOKEN": "pretend-token"], for: id, at: address)
        engine.start()
        defer { gate.open(); engine.stop() }
        await eventually("waiting for notes") { server.requests.count == 2 }
        store.visited(URL(string: address + "/web/quiz/-/merge_requests/7#note_10")!, now: try Date("2025-12-23T12:01:01.500Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        gate.open()
        await eventually("check finished") { !engine.isChecking(id) }
        #expect(store.alerts.count == 1 && store.alerts.first?.link?.hasSuffix("#note_12") == true && store.watches[0].state.gitlab?.talks?.values.first?.unread == 1)
    }
}

extension TalkTests {
    @Test func savedBeforeGitHub() throws {
        let text = #"{"newest":23,"told":2,"unread":2,"held":[],"count":0,"approved":["anna"]}"#
        let talk = try JSONDecoder().decode(Talk.self, from: Data(text.utf8))
        #expect(talk.newest == 23 && talk.approved == ["anna"] && talk.checkedAt == nil && talk.updatedAt == nil)
        var finding = Finding(value: "")
        finding.github = GitHubMemory(account: "sam", projects: ["team/book"], talks: ["request": talk], waiting: ["later"])
        for word in ["sam", "team/book", "request", "anna", "later"] { #expect(GitLab.gives(away: word, finding)) }
        let approval = Talk.Approval(user: "ravi", name: "Ravi", date: start, text: "never-save-this")
        finding.conversations = [.init(request: request, remarks: [], approvals: [approval], created: nil, since: nil, served: start)]
        #expect(GitLab.gives(away: "never-save-this", finding))
    }
}

extension TalkTests {
    /// Opened from here with a clock five minutes ahead. A minute later somebody comments.
    @Test func openedWithAFastClock() {
        let real = Date(timeIntervalSince1970: 1_766_484_000), ahead = 300.0
        var (talk, _) = Talk.check(request, before: nil, remarks: [], approvals: nil, since: nil, created: nil, opened: nil, now: real, calendar: .current)
        talk.opened(real + 60 + ahead)
        let remark = Remark(id: 5, who: "Ravi", text: "Please change this", date: real + 120, link: "", isMine: false)
        for minutes in [3.0, 10, 60] {
            let (next, news) = Talk.check(request, before: talk, remarks: [remark], approvals: nil, since: real, created: nil, opened: nil, now: real + ahead + minutes * 60, calendar: .current)
            if !news.isEmpty { return }
            talk = next
        }
        Issue.record("The comment is never said")
    }

    @Test(arguments: ["![", "<img ", "![a](", "<img x", "<!--", "###      ", "[x](", "1"]) func longComments(_ piece: String) {
        let text = String(repeating: piece, count: 32_768 / piece.utf8.count)
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        #expect(Remark.words(text).count <= 160)
        #expect(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start < 1_000_000_000)
    }

    @Test func aFullPageAndAClockSetBack() {
        let notes = (1...GitLab.commentLimit).map { note($0) }
        let (talk, first) = Talk.check(request, before: Talk(), remarks: notes, approvals: nil, since: start, created: nil,
                                      opened: nil, now: start + 3600, calendar: .current, limited: true)
        #expect(first.first?.alert.title.contains("20 or more") == true)
        let (_, next) = Talk.check(request, before: talk, remarks: [note(21)], approvals: nil, since: start, created: nil,
                                   opened: nil, now: start + 60, calendar: .current)
        #expect(next.first?.alert.body == "Line 21")
    }

    @Test func anOpenInServerTime() {
        let (talk, news) = Talk.check(request, before: Talk(), remarks: [note(1), note(3)], approvals: nil, since: start, created: nil,
                                      opened: start + 302, now: start + 305, calendar: .current, served: start + 5)
        #expect(talk.unread == 1 && news.first?.alert.body == "Line 3")
    }
}
