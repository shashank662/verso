import Foundation
import Synchronization
import Testing
@testable import VersoCore

@Suite("GitHub")
struct GitHubTests {
    private let server = "https://github.com", repo = "team/book"
    private let list = "/user/repos?sort=pushed&per_page=12", recent = "/repos/team/book/actions/runs?per_page=15&exclude_pull_requests=true"
    private let branch = "/repos/team/book/actions/runs?branch=main&per_page=20&exclude_pull_requests=true"
    private let book = #"[{"full_name":"team/book","pushed_at":"2026-01-02T12:00:00Z"}]"#
    private let user = #"{"login":"sam","name":"Sam Hill"}"#

    private final class Calls: Sendable {
        let paths = Mutex<[String]>([])
        var all: [String] { paths.withLock { $0 } }
    }
    private func source(_ answers: [String: String], server: String = "https://github.com", api: String = "https://api.github.com",
                        login: String? = nil, projects: [String] = [], calls: Calls? = nil) -> GitHub.Source {
        GitHub.Source(server: server, token: "a-secret", login: login, projects: projects) { address, headers in
            #expect(!address.contains("a-secret") && address.hasPrefix(api + "/"))
            #expect(headers == ["Authorization": "Bearer a-secret", "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"])
            let path = String(address.dropFirst(api.count))
            calls?.paths.withLock { $0.append(path) }
            guard let text = answers[path] else { Issue.record("Unexpected GET \(address)"); throw FetchFailure.offline }
            if let status = Int(text) { return FetchReply(status: status, body: Data()) }
            return FetchReply(status: 200, body: Data(text.utf8))
        }
    }

    private func run(_ id: Int, _ result: String = "success", ref: String = "main", sha: String = "abc", event: String = "push",
                     second: Int = 0, attempt: Int = 1, name: String? = nil, extra: String = "") -> String {
        let status = ["queued", "in_progress", "waiting"].contains(result) ? result : "completed"
        return """
        {"id":\(id),"head_branch":"\(ref)","head_sha":"\(sha)","name":"\(name ?? "Release \(id)")","status":"\(status)","conclusion":"\(result)","event":"\(event)","run_attempt":\(attempt),
        "created_at":"2026-01-02T10:00:\(String(format: "%02d", second))Z","run_started_at":"2026-01-02T10:00:00Z","updated_at":"2026-01-02T10:04:00Z",
        "display_title":"A fallback"\(extra)}
        """
    }
    private func runs(_ list: [String], count: Int? = nil) -> String {
        #"{"total_count":\#(count ?? list.count),"workflow_runs":[\#(list.joined(separator: ","))]}"#
    }
    private func jobs(_ id: Int, _ path: String = "team/book") -> String { "/repos/\(path)/actions/runs/\(id)/jobs?per_page=100" }
    private func job(_ name: String, _ result: String = "success", count: Int = 1) -> String {
        let status = result == "waiting" ? "waiting" : "completed"
        return #"{"total_count":\#(count),"jobs":[{"name":"\#(name)","status":"\#(status)","conclusion":"\#(result)","completed_at":"2026-01-02T10:03:00Z"}]}"#
    }

    @Test func words() {
        for (word, answers) in ["SUCCESS": ["success", "neutral"], "FAILED": ["failure", "timed_out", "startup_failure"], "CANCELED": ["cancelled", "stale"],
                                "SKIPPED": ["skipped"], "MANUAL": ["action_required"], "NEW_KIND": ["new_kind"]] {
            for answer in answers { #expect(GitHub.status("completed", answer) == word) }
        }
        for (status, word) in ["waiting": "MANUAL", "in_progress": "RUNNING", "queued": "PENDING", "requested": "PENDING", "pending": "PENDING", "something": "SOMETHING"] {
            #expect(GitHub.status(status, nil) == word)
        }
    }

    @Test func pushAndPullRequestRunSideBySide() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        let failed = run(1, "failure", name: "Release")
        let pull = run(2, event: "pull_request", second: 1, name: "Release", extra: #","head_repository":{"full_name":"TEAM/book"}"#)
        let page = runs([pull, failed])
        let api = source([branch: page, "/user": user, repos: book, mine: page, reviews: #"{"items":[]}"#,
                          jobs(1): job("deploy-prod", "failure"), jobs(2): job("deploy-prod", "skipped")])
        let result = try await api.look(GitHubMemory(account: "sam", askedAt: now), now: now, known: [], comments: false)
        #expect(result.finding.news?.first?.alert.level == .warning)
        #expect(try await api.look([pin])[pin]?.get().mark == .bad)
        let dispatch = run(3, event: "workflow_dispatch", name: "Release")
        let again = source([branch: runs([dispatch, failed]), jobs(3): job("deploy-prod")])
        #expect(try await again.look([pin])[pin]?.get().word == "Deployed")
    }

    @Test func aForkIsNotThePinnedBranch() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        let other = #","head_repository":{"full_name":"another/book"}"#
        let page = runs([run(3, sha: "a1", event: "pull_request", second: 3, extra: other),
                         run(4, ref: "foreign", event: "pull_request", second: 2),
                         run(2, sha: "a2", event: "pull_request", second: 1), run(1, "failure")])
        let api = source([branch: page, recent: page, list: book, jobs(1): job("deploy-prod", "failure"),
                          "/repos/team/book/actions/runs/3": run(3, event: "pull_request", extra: other),
                          "/user": user, repos: book, mine: page, reviews: #"{"items":[]}"#])
        #expect(try await api.look([pin])[pin]?.get().word == "Deploy failed")
        #expect(try await api.choices("").compactMap(\.ref) == ["main"])
        await #expect(throws: Pin.Problem.branch) { try await api.choices(server + "/team/book/actions/runs/3") }
        let found = try await api.look(GitHubMemory(account: "sam", askedAt: now), now: now, known: [], comments: false)
        #expect(found.finding.news?.map(\.id) == ["team/book:abc:1.1:FAILED"])
    }

    @Test func unreadableRunsCannotLeaveAnOlderGreen() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        for broken in ["null", "{}", #"{"id":31,"head_branch":"main","head_sha":"bbb","status":null,"event":"push"}"#] {
            let answer = await source([branch: runs([broken, run(1)])]).look([pin])
            #expect(throws: Pin.Problem.away) { try answer[pin]?.get() }
        }
    }

    @Test func theLastPullOnAPage() async throws {
        let path = "/repos/team/book/pulls?state=open&sort=updated&direction=desc&per_page=8"
        let checks = "/repos/team/book/actions/runs?event=pull_request&per_page=30"
        let page = runs((1...29).map { run($0, sha: "a1", second: 1) } + [run(30, sha: "a2")], count: 31)
        for (reply, word) in [(page, "Open"), ("503", "Open"), (runs([run(30, sha: "a2"), run(31, "failure", sha: "a2")]), "Failed")] {
            let api = source([list: book, path: "[" + pull(1, fork: true) + "," + pull(2) + "]", checks: page, checks + "&head_sha=a2": reply])
            let rows = try await api.requests(.everyone)
            #expect(rows.first?.state.word == word && rows.last?.state.word == "Passed" && rows.last?.pin == nil)
        }
    }

    @Test func workflowNamesGiveOnlyDeployJobsAPlace() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        for (workflow, name, word, place) in [
            ("Dev CI", "build", "Passed", ""), ("Dev CI", "deploy", "Deployed", "dev"), ("Dev CI", "deploy-qa", "Deployed", "QA"),
            ("Tests", "upload", "Passed", ""), ("E2E tests", "publish", "Passed", ""), ("Test and release", "publish", "Deployed", ""), ("Tests", "deploy", "Deployed", "")
        ] {
            let api = source([branch: runs([run(1, name: workflow)]), jobs(1): job(name)])
            let state = try #require(try await api.look([pin])[pin]?.get())
            #expect(state.word == word && state.place == place)
        }
    }

    @Test func verdict() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        let ignored = ["schedule", "issue_comment", "issues", "dynamic", "pull_request_target", "discussion", "watch", "label", "fork", "page_build", "status"]
        let other = ignored.map { run(99, event: $0, second: 9) } + [run(8, sha: "bad"), run(7, ref: "else")]
        let one = run(1, second: 3, extra: #","head_commit":{"message":"First line\nAnd more"}"#)
        let answer = source([branch: runs(other + [one, run(2, "failure")]), jobs(1): job("deploy_qa"), jobs(2): job("test", "failure")])
        let state = try #require(try await answer.look([pin])[pin]?.get())
        #expect(state.word == "Deployed" && state.note == "test failed" && state.place == "QA" && state.title == "First line")
        #expect(state.link?.absoluteString == server + "/team/book/commit/abc/checks")
        #expect(state.since?.formatted(.iso8601) == "2026-01-02T10:03:00Z")
        for (result, word) in [("failure", "Deploy failed"), ("waiting", "Not deployed yet"), ("neutral", "Deployed")] {
            let single = run(1, result, extra: #","html_url":"https://elsewhere.test/bad""#)
            let check = source([branch: runs([single]), jobs(1): job("deploy_staging", result)])
            let value = try #require(try await check.look([pin])[pin]?.get())
            #expect(value.word == word && value.title == "A fallback" && value.link?.absoluteString == server + "/team/book/actions/runs/1")
        }
        for (body, word) in [("404", "Not found"), (runs([]), "No pipeline yet")] {
            let check = source([branch: body])
            let value = try #require(try await check.look([pin])[pin]?.get())
            #expect(value.word == word)
        }
    }

    @Test func incompleteJobsCannotClaimADeployment() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        let passed = #"{"name":"deploy_qa","status":"completed","conclusion":"success"}"#
        for other in ["null", "{}", #"{"name":"deploy_prod","status":"completed"}"#, #"{"name":"","status":"completed","conclusion":"failure"}"#] {
            let body = #"{"total_count":2,"jobs":[\#(passed),\#(other)]}"#
            let answer = await source([branch: runs([run(1, "failure")]), jobs(1): body]).look([pin])
            #expect(throws: Pin.Problem.away) { try answer[pin]?.get() }
        }
        for count in [0, 2] {
            let answer = await source([branch: runs([run(1)]), jobs(1): job("deploy_qa", count: count)]).look([pin])
            #expect(throws: Pin.Problem.away) { try answer[pin]?.get() }
        }
    }

    @Test func malformedJobsAreTriedAgainBeforeAnnouncing() async throws {
        let when = try now, memory = GitHubMemory(account: "sam", askedAt: when)
        let incomplete = #"{"jobs":[{"name":"deploy_qa","status":"completed","conclusion":"success"},null]}"#
        var replies = ["/user": user, repos: book, mine: runs([run(1)]), reviews: #"{"items":[]}"#, jobs(1): incomplete]
        let first = try await source(replies).look(memory, now: when + 10, comments: false)
        #expect(first.finding.news == [] && first.memory.held != nil && first.memory.askedAt == when)
        replies[jobs(1)] = job("deploy_prod", "failure")
        let retry = try await source(replies).look(first.memory, now: when + 20, comments: false)
        #expect(retry.memory.held == nil && retry.finding.news?.map(\.alert.title) == ["book: deploy to production failed"])
    }

    @Test func limitsAndPatterns() async throws {
        let path = "/repos/team/book/actions/runs?per_page=50&exclude_pull_requests=true"
        let pattern = Pin(server: server, project: repo, ref: "release-*"), any = Pin(server: server, project: repo)
        let list = (11...21).map { run($0, ref: "release-2") } + [run(9, sha: "bbb", second: 5)]
        var replies = [path: runs(list), jobs(9): job("deploy", count: 101)]
        for id in 11...20 { replies[jobs(id)] = job("deploy") }
        let answers = await source(replies).look([pattern, any])
        let chosen = try #require(try answers[pattern]?.get()), latest = try #require(try answers[any]?.get())
        #expect(chosen.ref == "release-2" && latest.ref == "main" && chosen.word == "Passed")
        #expect(chosen.note.contains("too many") && latest.note.contains("too many"))
        // Ten workflows of one commit are looked into. If one of them can’t be read, nothing is claimed about any.
        let main = Pin(server: server, project: repo, ref: "main")
        var ten = [branch: runs((1...10).map { run($0, second: $0) })]
        for id in 1...10 { ten[jobs(id)] = job(id == 1 ? "deploy_qa" : "lint \(id)") }
        let state = try #require(try await source(ten).look([main])[main]?.get())
        #expect(state.word == "Deployed" && state.place == "QA" && state.note.isEmpty)
        ten[jobs(4)] = "500"
        let partly = await source(ten).look([main])
        #expect(throws: Pin.Problem.away) { try partly[main]?.get() }
    }

    /// github.com, a company in GitHub’s cloud, and a server of its own each want to be asked in another place.
    @Test(arguments: [("https://github.com", "https://api.github.com"), ("https://acme.ghe.com", "https://api.acme.ghe.com"),
                      ("https://code.example.org", "https://code.example.org/api/v3"), ("https://ghe.com.example.org", "https://ghe.com.example.org/api/v3")])
    func whereEachServerIsAsked(_ server: String, _ api: String) async {
        let asked = Mutex<[String]>([])
        let source = GitHub.Source(server: server, token: "pretend", get: { address, _ in
            asked.withLock { $0.append(address) }
            throw FetchFailure.failed("enough")
        })
        _ = try? await source.look(nil, now: .now, known: nil, comments: false)
        let all = asked.withLock { $0 }
        #expect(!all.isEmpty && all.allSatisfy { $0.hasPrefix(api + "/") }, "\(all)")
    }

    @Test func linksAndEnterprise() async throws {
        let host = "https://code.example.org:8443", root = host + "/team/book"
        let link = Pin(server: host, project: repo, ref: "a/b+c")
        let path = "/repos/team/book/actions/runs?branch=a%2Fb%2Bc&per_page=20&exclude_pull_requests=true"
        let answer = source([recent: runs([run(1, ref: "a/b+c")]), "/repos/team/book/actions/runs/17": #"{"head_branch":"a/b+c"}"#,
                             "/repos/team/book/pulls/12": #"{"head":{"ref":"a/b+c"}}"#, path: runs([])],
                            server: host + "/", api: host + "/api/v3")
        for suffix in ["", "/tree/a/b+c", "/commits/a%2Fb+c", "/actions/runs/17", "/actions/runs/17/job/42", "/pull/12", "/pull/12/files",
                       "/actions?query=branch%3Aa%2Fb%2Bc", "/actions/workflows/run.yml?query=branch%3Aa%2Fb%2Bc"] {
            let pins = try await answer.choices(root + suffix)
            #expect(pins.first?.ref == link.ref && pins.first?.project == repo)
            if suffix == "" { #expect(pins.count == 2) }
        }
        let pin = Pin(server: host + "/", project: repo, ref: link.ref)
        #expect(try await answer.look([pin])[pin]?.get().word == "No pipeline yet")
        for suffix in ["/actions/runs/a", "/actions/runs/17/job/1x", "/pull/1%2F2", "/tree", "/other", "/tree/a%0Ab"] {
            #expect(throws: Pin.Problem.link) { try GitHub.link(root + suffix, server: host) }
        }
        for bad in ["https://user@code.example.org:8443/team/book", host + "/%2e%2e/book", host + "/team%2Fa/book", host + "/team/book.git"] {
            #expect(throws: Pin.Problem.link) { try GitHub.link(bad, server: host) }
        }
        #expect(throws: Pin.Problem.connect) { try GitHub.link("https://github.com/team/book", server: host) }
        await #expect(throws: Pin.Problem.away) { try await answer.choices(root + "/tree/a%2Dsecret") }
    }

    @Test func sharedChoicesAndPeople() async throws {
        let calls = Calls(), other = recent.replacingOccurrences(of: "team/book", with: "team/page")
        func actor(_ id: Int, _ login: String, type: String = "User") -> String {
            run(id, ref: "release-\(id)", extra: #","actor":{"login":"\#(login)","type":"\#(type)"}"#)
        }
        let repos = #"[{"full_name":"team/book"},null,{"full_name":"bad/../x"},{"full_name":"team/page"}]"#
        let answers = [list: repos, "/user": user, recent: runs([actor(1, "zoe"), actor(2, "anna"), actor(3, "zoe"), actor(4, "machine", type: "Bot"), actor(5, "runner[bot]")]),
                       other: runs([run(6)]), "/user/repos?sort=pushed&per_page=100": repos]
        let api = source(answers, projects: ["team/page", "team/book"], calls: calls)
        async let people = api.people()
        let pins = try await api.choices("")
        let names = try await people
        #expect(pins.prefix(2).map(\.ref) == ["main", "release-*"])
        #expect(names.me?.username == "sam" && names.recent.map(\.name) == ["zoe", "anna"])
        #expect(calls.all.sorted() == [list, "/user", recent, other].sorted())
        let found = try await api.choices("BOOK")
        #expect(!found.isEmpty && found.allSatisfy { $0.project == repo })
        #expect(calls.all.count == 5)
    }

    @Test func byAuthor() async throws {
        let path = "/repos/team/book/actions/runs?actor=a%2Bb%26c&per_page=10"
        let pulls = #","head_repository":{"full_name":"team/book"},"pull_requests":[{"number":12}],"html_url":"https://github.com/team/book/actions/runs/5/attempts/2""#
        let all = [run(1, "failure", sha: "123"), run(2, "in_progress", sha: "123"), run(3, "success", ref: "topic", second: 1),
                   run(4, "failure", ref: "topic", sha: "def"), run(5, ref: "feature", event: "pull_request", second: 5, extra: pulls)]
        let api = source([list: book, path: runs(all), jobs(1): job("lint", "failure"), jobs(2): job("test"), jobs(3): "503", jobs(5): job("deploy_prod")])
        let rows = try await api.pipelines("a+b&c")
        #expect(rows.map(\.state.word) == ["Passed", "Passed", "Running"])
        #expect(rows.first?.state.request?.absoluteString == server + "/team/book/pull/12")
        #expect(rows.first?.state.link?.lastPathComponent == "2" && rows.first?.state.ref == "#12" && rows.first?.pin?.ref == "feature")
        let (checked, problem) = await api.jobs(rows)
        #expect(problem == .away && checked.first?.state.word == "Deployed" && checked.first?.state.place == "production" && checked.first?.state.ref == "#12")
        #expect(checked[1].state.word == "Passed")
    }

    @Test func pageLimits() async throws {
        let paths = (1...14).map { "team/p\($0)" }, calls = Calls()
        var answers = [list: "[" + paths.map { #"{"full_name":"\#($0)"}"# }.joined(separator: ",") + "]"]
        for path in paths.prefix(12) {
            answers["/repos/\(path)/actions/runs?actor=sam&per_page=10"] = runs((1...4).map { run($0, ref: "branch-\($0)", second: $0) })
            answers[jobs(4, path)] = job("deploy")
        }
        let api = source(answers, calls: calls)
        let rows = try await api.pipelines("sam")
        #expect(rows.count == 30 && rows.first?.project == paths.first && rows.first?.pin?.ref == "branch-4")
        let (checked, problem) = await api.jobs(rows)
        #expect(checked.count { $0.state.word == "Deployed" } == 8 && problem == nil && calls.all.count == 21)
    }

    private func pull(_ number: Int, fork: Bool = false, draft: Bool = false) -> String {
        """
        {"number":\(number),"title":"Add a page","user":{"login":"anna"},"draft":\(draft),"updated_at":"2026-01-02T10:00:\(String(format: "%02d", number))Z",
        "head":{"ref":"new","sha":"a\(number)","repo":{"full_name":"\(fork ? "other/book" : repo)"}},"base":{"ref":"main","repo":{"full_name":"team/book"}},"html_url":"https://outside.test/bad"}
        """
    }
    private func issue(_ number: Int) -> String {
        #"{"number":\#(number),"id":\#(number + 10),"user":{"login":"Anna"},"title":"New page","repository_url":"https://api.github.com/repos/team/book","html_url":"https://github.com/team/book/pull/\#(number)"}"#
    }

    @Test func openRequests() async throws {
        let path = "/repos/team/book/pulls?state=open&sort=updated&direction=desc&per_page="
        let checks = "/repos/team/book/actions/runs?event=pull_request&per_page=30"
        let pulls = "[" + ["null", pull(1, fork: true), pull(2), pull(3), pull(4), pull(5), pull(6, draft: true)].joined(separator: ",") + "]"
        let workflows = runs([run(1, sha: "a2"), run(2, "waiting", sha: "a3"), run(3, "queued", sha: "a4"), run(4, "failure", sha: "a5"),
                              run(5, "in_progress", sha: "a5"), run(6, "failure", sha: "a6")])
        let all = try await source([list: book, path + "8": pulls, checks: workflows]).requests(.everyone)
        #expect(all.map(\.state.word) == ["Draft", "Failed", "Running", "Waiting", "Passed", "Open"])
        #expect(all.last?.number == "#1" && all.last?.pin == nil && all.first?.pin?.ref == "new" && all.first?.author?.name == "anna")
        #expect(all.last?.state.request?.absoluteString == server + "/team/book/pull/1")
        let person = try #require(all.first?.author)
        for (who, query) in [(Pin.Author.me, "sam"), (.person(person), "anna+repo:team/book")] {
            let search = "/search/issues?q=is:pr+is:open+archived:false+author:\(query)&sort=updated&order=desc&per_page=30"
            let api = source([list: book, search: #"{"items":[null,\#(issue(2))]}"#, path + "50": pulls, checks: workflows], login: "sam")
            let rows = try await api.requests(who)
            #expect(rows.map(\.number) == ["#2"] && rows.first?.state.word == "Passed")
        }
        let large = "[" + (1...45).map { pull($0) }.joined(separator: ",") + "]"
        let limited = try await source([list: book, path + "8": large, checks: runs([])]).requests(.everyone)
        #expect(limited.count == 40 && limited.first?.number == "#45" && limited.last?.number == "#6")
    }

    private let repos = "/user/repos?sort=pushed&per_page=30"
    private let mine = "/repos/team/book/actions/runs?actor=sam&created=%3E%3D2026-01-01T12:00:00Z&per_page=30&exclude_pull_requests=true"
    private let authored = "/search/issues?q=is:pr+is:open+archived:false+author:sam&sort=updated&order=desc&per_page=20"
    private let reviews = "/search/issues?q=is:pr+is:open+archived:false+review-requested:sam&sort=updated&per_page=20"
    private var now: Date { get throws { try Date("2026-01-02T12:00:00Z", strategy: .iso8601) } }

    @Test func redeployingTheSameCommit() async throws {
        let pin = Pin(server: server, project: repo, ref: "main"), when = try now
        for workflow in [#","workflow_id":7"#, ""] {
            let old = run(1, "failure", event: "workflow_dispatch", second: 9, name: "Release", extra: workflow)
            let new = run(2, event: "workflow_dispatch", name: "Release", extra: workflow)
            let page = runs([old, new, run(3, name: "Release", extra: #","workflow_id":8"#)])
            let calls = Calls()
            let api = source([branch: page, jobs(1): job("deploy_prod", "failure"), jobs(2): job("deploy_prod"), jobs(3): job("lint")], calls: calls)
            let state = try #require(try await api.look([pin])[pin]?.get())
            #expect(state.word == "Deployed" && !calls.all.contains(jobs(1)) && calls.all.contains(jobs(3)))
            let memory = GitHubMemory(account: "sam", askedAt: when)
            let watch = source(["/user": user, repos: book, mine: page, reviews: #"{"items":[]}"#, jobs(1): job("deploy_prod", "failure"), jobs(2): job("deploy_prod"), jobs(3): job("lint")])
            let next = try await watch.look(memory, now: when, known: ["team/book:abc:1.1,3.1:FAILED"], comments: false)
            #expect(next.finding.news?.first?.id == "team/book:abc:2.1,3.1:SUCCESS" && next.finding.news?.first?.isLate == false)
            let same = try await watch.look(memory, now: when, known: ["team/book:abc:1.1,2.1,3.1:FAILED"], comments: false)
            #expect(same.finding.news?.first?.isLate == true)
        }
    }

    @Test func ownRuns() async throws {
        let when = try now
        let first = source(["/user": user, authored: #"{"items":[]}"#, repos: book, mine: runs([run(1)]), reviews: #"{"items":[\#(issue(1))]}"#])
        let (learn, memory) = try await first.look(nil, now: when)
        #expect(learn.value == "1 review" && learn.news?.first?.isLate == true && learn.news?.count == 1)
        #expect(memory.account == "sam" && memory.projects == [repo] && memory.askedAt == when && memory.reviews == [11])
        let data = try JSONEncoder().encode(memory)
        #expect(try JSONDecoder().decode(GitHubMemory.self, from: data) == memory)
        #expect(try JSONDecoder().decode(GitHubMemory.self, from: Data(#"{"account":"sam"}"#.utf8)).reviews == nil)
        let active = source(["/user": user, authored: #"{"items":[]}"#, repos: "[]", mine: runs([run(1), run(2, "queued"), run(3, "in_progress", sha: "def")]), reviews: #"{"items":[]}"#])
        let (busy, _) = try await active.look(memory, now: when, known: learn.news?.map(\.id))
        #expect(busy.value == "2 running" && busy.again == 60 && busy.news?.isEmpty == true)
        let pull = #","pull_requests":[{"number":12}]"#
        let newReviews = #"{"items":[\#(issue(2)),\#(issue(1))]}"#
        let answers = ["/user": user, authored: #"{"items":[]}"#, repos: book, mine: runs([run(1), run(2, "failure", extra: pull)]), reviews: newReviews]
        var done = answers
        done[jobs(1)] = job("deploy_qa")
        done[jobs(2)] = job("lint", "failure")
        let (finished, next) = try await source(done).look(memory, now: when, known: learn.news?.map(\.id))
        let news = try #require(finished.news)
        #expect(news.map(\.alert.title) == ["book: deployed to QA, but lint failed", "Anna asks for your review"])
        #expect(news.first?.alert.details == [Detail("For", "Pull request #12"), Detail("Took", "4 min")])
        #expect(news.last?.alert.body == "New page" && news.last?.alert.details == [Detail("Project", repo)])
        let known = news.map(\.id)
        let (again, _) = try await source(answers).look(next, now: when, known: known)
        #expect(again.news?.filter { !$0.isLate }.isEmpty == true)
        done[mine] = runs([run(1), run(2, "failure", attempt: 2)])
        let (retry, _) = try await source(done).look(next, now: when, known: known)
        #expect(retry.news?.first?.id != known.first && retry.news?.first?.isLate == false)
    }

    @Test func deploymentNews() async throws {
        let memory = GitHubMemory(account: "sam", askedAt: try now, reviews: [])
        for (status, task, title) in [("success", "deploy_prod", "deployed to production"), ("failure", "deploy_qa", "deploy to QA failed"),
                                      ("failure", "test", "workflow failed"), ("success", "lint", "workflow passed"),
                                      ("waiting", "lint", "workflow waits for you to start the next step")] {
            let api = source(["/user": user, authored: #"{"items":[]}"#, repos: book, mine: runs([run(1, status)]), jobs(1): job(task, status), reviews: #"{"items":[]}"#])
            let (found, _) = try await api.look(memory, now: now)
            let item = try #require(found.news?.first)
            #expect(item.alert.title == "book: " + title)
            if task == "test" { #expect(item.alert.details.first == Detail("Failed job", "test")) }
            #expect(found.value == "All quiet" && found.again == nil)
        }
    }

    @Test func onlyAnInvalidTokenStopsAllBuilds() async throws {
        let when = try now, memory = GitHubMemory(account: "sam", askedAt: when)
        var replies = ["/user": user, repos: book, mine: runs([run(1), run(2, sha: "def")]), reviews: #"{"items":[]}"#, jobs(1): job("test")]
        replies[jobs(2)] = "403"
        let partial = try await source(replies).look(memory, now: when, comments: false)
        #expect(partial.finding.news?.map(\.alert.title) == ["book: workflow passed"])
        #expect(partial.memory.held?.count == 1)
        replies[jobs(2)] = "401"
        await #expect(throws: Pin.Problem.refused) { try await source(replies).look(memory, now: when, comments: false) }
        var together = replies
        together[mine] = runs([run(1), run(2)])
        together[jobs(1)] = "503"
        let api = source(together)
        await #expect(throws: Pin.Problem.refused) { try await api.look(memory, now: when, comments: false) }
        replies[jobs(2)] = job("deploy_prod", "failure")
        let (found, _) = try await source(replies).look(memory, now: when, comments: false)
        #expect(found.news?.map(\.alert.title).sorted() == ["book: deploy to production failed", "book: workflow passed"])
    }

    @Test func aMissingJobGetsFifteenMinutesOnTheServer() async throws {
        let when = try now
        let answers = ["/user": user, repos: book, mine: runs([run(1)]), reviews: #"{"items":[]}"#, jobs(1): "503"]
        let first = try Date("2026-01-02T10:30:00Z", strategy: .iso8601)
        var memory = GitHubMemory(account: "sam", askedAt: when)
        for age in [0, 899, 901] {
            let served = first + Double(age)
            let api = GitHub.Source(server: server, token: "pretend") { address, _ in
                let text = answers[String(address.dropFirst("https://api.github.com".count))] ?? ""
                return FetchReply(status: Int(text) ?? 200, body: Data(text.utf8), date: served)
            }
            let (found, saved) = try await api.look(memory, now: when + 120, comments: false)
            #expect(found.news?.count == (age > 900 ? 1 : 0))
            #expect(saved.askedAt == (age > 900 ? served : when) && saved.held == (age > 900 ? nil : ["team/book:abc:1.1:SUCCESS": first]))
            memory = saved
        }
    }

    @Test func eachBuildGetsItsOwnWait() async throws {
        let when = try now, memory = GitHubMemory(account: "sam", askedAt: when)
        var replies = ["/user": user, repos: book, mine: runs([run(1)]), reviews: #"{"items":[]}"#, jobs(1): "503"]
        let first = try await source(replies).look(memory, now: when, comments: false)
        #expect(first.finding.news == [])
        replies[mine] = runs([run(1), run(2, sha: "def")])
        replies[jobs(2)] = "503"
        let second = try await source(replies).look(first.memory, now: when + 901, comments: false)
        #expect(second.finding.news?.map(\.id) == ["team/book:abc:1.1:SUCCESS"])
        #expect(second.memory.askedAt == when && second.memory.held == ["team/book:def:2.1:SUCCESS": when + 901])
        replies[jobs(2)] = job("deploy_prod", "failure")
        let last = try await source(replies).look(second.memory, now: when + 950, known: second.finding.news?.map(\.id), comments: false)
        #expect(last.memory.held == nil)
        #expect(last.finding.news?.filter { !$0.isLate }.map(\.alert.title) == ["book: deploy to production failed"])
    }

    @Test func partialAnswers() async throws {
        let when = try now, next = when.addingTimeInterval(120)
        let memory = GitHubMemory(account: "sam", askedAt: when, projects: [repo], reviews: [])
        // One damaged entry, or more than fit on a page that reaches back far enough, keep nobody waiting.
        for (path, answer, isWhole) in [(mine, "503", false), (mine, runs([run(1)], count: 31), true), (mine, runs(["null", run(1)]), true),
                                        (reviews, #"{"incomplete_results":true,"items":[]}"#, false), (reviews, #"{"total_count":45,"items":[null]}"#, true),
                                        (reviews, "503", false), (jobs(1), "503", false)] {
            var replies = ["/user": user, authored: #"{"items":[]}"#, repos: "[]", mine: runs([run(1)]), reviews: #"{"items":[]}"#, jobs(1): job("test")]
            replies[path] = answer
            if path == jobs(1) { replies[mine] = runs([run(1).replacing("10:04:00Z", with: "11:59:00Z")]) }
            let (found, saved) = try await source(replies).look(memory, now: next)
            #expect(saved.askedAt == (isWhole ? next : when) && saved.projects == [repo], "\(path) \(answer.prefix(40))")
            if path == jobs(1) { #expect(found.news?.isEmpty == true) }
        }
    }

    @Test func aWholePageOfBuildsGetsItsJobsAtOnce() async throws {
        let when = try now, next = when + 120
        let memory = GitHubMemory(account: "sam", askedAt: when, projects: [repo])
        let all = (1...30).map { run($0, sha: "a\($0)") }
        var replies = ["/user": user, authored: #"{"items":[]}"#, repos: "[]", mine: runs(all), reviews: #"{"items":[]}"#]
        for i in 1...29 { replies[jobs(i)] = job("test") }
        replies[jobs(30)] = job("deploy_prod", "failure")
        let (found, saved) = try await source(replies).look(memory, now: next)
        #expect(saved.askedAt == next && found.news?.count == 30)
        #expect(found.news?.last?.alert.title == "book: deploy to production failed")
    }

    @Test func trouble() async throws {
        let pin = Pin(server: server, project: repo, ref: "main")
        for (status, text, limited, problem) in [(401, "rate limit", false, Pin.Problem.refused),
                                                (403, "API rate limit exceeded", false, .away), (403, "", true, .away), (429, "", false, .away),
                                                (200, #"{"workflow_runs":[],"message":"a-\u0073ecret"}"#, false, .away)] {
            let api = GitHub.Source(server: server, token: "a-secret") { _, _ in
                FetchReply(status: status, body: Data(text.utf8), rateLimited: limited)
            }
            let answers = await api.look([pin])
            guard case .failure(let failed) = answers[pin] else { Issue.record("Used an unsafe answer"); continue }
            #expect(failed == problem)
        }
        // A project that is closed to this token looks like one that is gone. The token itself is fine.
        let closed = GitHub.Source(server: server, token: "a-secret") { _, _ in FetchReply(status: 403, body: Data("No".utf8)) }
        #expect(try await closed.look([pin])[pin]?.get().word == "Not found")
        let api = source([:])
        await #expect(throws: Pin.Problem.away) { try await api.pipelines("a-secret") }
        let bad = Pin(server: server, project: repo, ref: "a-secret")
        if case .failure(.away) = await api.look([bad])[bad] {} else { Issue.record("Sent the token") }
        let unsafe = source([:], server: "http://code.example.org")
        await #expect(throws: Pin.Problem.away) { try await unsafe.people() }
        let lookup = source(["/user": #"{"login":"a-secret"}"#])
        await #expect(throws: Pin.Problem.away) { try await lookup.look(nil, now: now) }
    }

    @Test func eightAtOnce() async throws {
        final class Count: Sendable { let requests = Mutex((active: 0, peak: 0)) }
        let count = Count(), empty = runs([])
        let api = GitHub.Source(server: server, token: "a-secret") { _, _ in
            count.requests.withLock { $0.active += 1; $0.peak = max($0.active, $0.peak) }
            try await Task.sleep(for: .milliseconds(20))
            count.requests.withLock { $0.active -= 1 }
            return FetchReply(status: 200, body: Data(empty.utf8))
        }
        let pins = (1...8).map { Pin(server: server, project: "team/p\($0)") }
        async let first = api.look(pins)
        async let second = api.look(pins)
        let answers = await (first, second)
        #expect(answers.0.count == 8 && answers.1.count == 8)
        #expect(count.requests.withLock { $0.peak } <= 8)
    }

    @Test func recentlyPushedAndRemembered() async throws {
        let when = try now, calls = Calls()
        let names = (1...7).map { "team/p\($0)" }
        let reposList = names.map { #"{"full_name":"\#($0)","pushed_at":"2026-01-01T12:00:00Z"}"# }
        let old = #"{"full_name":"team/old","pushed_at":"2025-01-01T12:00:00Z"}"#
        var answers = ["/user": user, authored: #"{"items":[]}"#, repos: "[" + (reposList + [old]).joined(separator: ",") + "]", reviews: #"{"items":[]}"#]
        let paths = [repo] + (1...25).map { "old/p\($0)" }
        for name in paths.prefix(8) { answers[mine.replacingOccurrences(of: repo, with: name)] = runs([]) }
        let memory = GitHubMemory(account: "sam", askedAt: when, projects: paths)
        let (found, next) = try await source(answers, calls: calls).look(memory, now: when)
        #expect(found.value == "All quiet" && calls.all.count == 12 && next.projects?.count == 20)
        #expect(Set(calls.all) == Set(answers.keys))
    }
}

extension GitHubTests {
    @Test func signIn() {
        let settings = """
        github.com:
            user: sam
            oauth_token: keep-this-out-of-it
            users:
                sam:
        # hosts
        work.example.org:8443: # work
        bad'host:
        ../bad:
        """
        #expect(GitHubTool.hosts(in: settings) == ["github.com", "work.example.org:8443"])
        var answer = Shell.Output(status: 0, out: "ghp_aMadeUpToken123\n", err: "ignore", timedOut: false)
        #expect(GitHubTool.token(in: answer) == "ghp_aMadeUpToken123")
        answer.status = 1
        #expect(GitHubTool.token(in: answer) == nil)
        answer.status = 0
        answer.out += "warning"
        #expect(GitHubTool.token(in: answer) == nil)
    }
}

extension GitHubTests {
    @Test func busyBranch() async throws {
        let pin = Pin(server: server, project: repo, ref: "main"), report = run(9, event: "schedule")
        let push = run(1, second: 1), dispatch = run(2, "failure", event: "workflow_dispatch", second: 2)
        let calls = Calls()
        var replies = [branch: runs([report, push], count: 2500), branch + "&event=push": runs([push]),
                       branch + "&event=workflow_dispatch": runs([dispatch]), jobs(1): job("lint"), jobs(2): job("test", "failure")]
        let checked = await source(replies, calls: calls).look([pin])
        #expect(try checked[pin]?.get().word == "Failed")
        #expect(calls.all.sorted() == replies.keys.sorted())
        replies[branch + "&event=push"] = "503"
        let failed = await source(replies).look([pin])
        if case .failure(.away) = failed[pin] {} else { Issue.record("Used half a build") }
        for page in [runs([report, push]), runs([push], count: 2500)] {
            let quiet = Calls()
            _ = await source([branch: page, jobs(1): job("lint")], calls: quiet).look([pin])
            #expect(quiet.all == [branch, jobs(1)])
        }
    }

    @Test func busyDirectoryAndPulls() async throws {
        let noise = runs([run(9, event: "issues")], count: 2500), calls = Calls()
        let push = run(2, ref: "trunk", extra: #","actor":{"login":"ana"}"#)
        let topic = run(3, ref: "topic", event: "pull_request", second: 3, extra: #","head_repository":{"full_name":"team/book"},"actor":{"login":"bo"}"#)
        let answers = [list: book, "/user": user, recent: noise, recent + "&event=push": runs([push]), recent + "&event=pull_request": runs([topic])]
        let api = source(answers, calls: calls)
        async let people = api.people()
        let pins = try await api.choices("")
        let names = try await people
        #expect(Set(names.recent.map(\.username)) == ["ana", "bo"])
        #expect(Set(pins.compactMap(\.ref)) == ["trunk", "topic"] && calls.all.sorted() == answers.keys.sorted())
        let pulls = "/repos/team/book/pulls?state=open&sort=updated&direction=desc&per_page=8"
        let checks = "/repos/team/book/actions/runs?event=pull_request&per_page=30", requests = Calls()
        let rows = try await source([list: book, pulls: "[" + pull(1) + "]", checks: noise], calls: requests).requests(.everyone)
        #expect(rows.first?.state.word == "Open" && requests.all == [list, pulls, checks])
    }

    @Test func busyWatch() async throws {
        let when = try now, first = run(1, second: 1), second = run(2, "failure", event: "workflow_dispatch", second: 2)
        var replies = ["/user": user, repos: book, mine: runs([first, run(8, event: "dynamic")], count: 2500),
                       authored: #"{"items":[]}"#, reviews: #"{"items":[]}"#, mine + "&event=push": runs([first]),
                       mine + "&event=workflow_dispatch": runs([second]), mine + "&event=pull_request": runs([])]
        let calls = Calls()
        let (finding, memory) = try await source(replies, calls: calls).look(nil, now: when)
        #expect(finding.news?.map(\.id) == ["team/book:abc:1.1,2.1:FAILED"] && memory.askedAt == when)
        #expect(calls.all.count == 8 && calls.all.first == "/user")
        for bad in ["503", runs([first], count: 31)] {
            replies[mine + "&event=push"] = bad
            let (found, next) = try await source(replies).look(memory, now: when + 60, known: finding.news?.map(\.id))
            // What came goes back further than the last look, so nothing can be missing.
            #expect(next.askedAt == (bad == "503" ? when : when + 60))
            if bad == "503" { #expect(found.news?.isEmpty == true) }
        }
        let actor = "/repos/team/book/actions/runs?actor=sam&per_page=10"
        let page = [list: book, actor: replies[mine]!, actor + "&event=push": runs([first]), actor + "&event=workflow_dispatch": runs([second]),
                    actor + "&event=pull_request": runs([run(3, ref: "new", sha: "def", event: "pull_request", second: 4, extra: #","head_repository":{"full_name":"team/book"}"#)])]
        let rows = try await source(page).pipelines("sam")
        #expect(rows.map(\.branch) == ["new", "main"] && rows.last?.id == finding.news?.first?.id)
    }
}
