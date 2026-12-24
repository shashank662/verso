import Foundation
import Testing
@testable import VersoCore

@Suite("GitLab lists")
struct PinListTests {
    let server = "https://example.org:444/code/"
    private func source(_ data: String, check: @escaping @Sendable (String) -> Void = { _ in }) -> Pin.Source {
        let secrets = MemorySecrets()
        var watch = Watch(id: 1, name: "GitLab", source: .gitlab(server: server), rule: .everything, headerVersion: 1)
        watch.state.gitlab = GitLabMemory(account: "sam", projects: ["gid://gitlab/Project/17", "bad-id", "gid://gitlab/Project/1x"])
        secrets.set(["PRIVATE-TOKEN": "a-secret"], for: 1, at: server)
        return Pin.Source(watch, secrets: secrets) { address, headers in
            #expect(!address.contains("a-secret") && headers["PRIVATE-TOKEN"] == "a-secret")
            let query = URLComponents(string: address)?.queryItems?.first?.value ?? ""
            check(query)
            return FetchReply(status: 200, body: Data("{\"data\":{\(data)}}".utf8))
        }
    }

    private func person(_ username: String) throws -> Pin.Person {
        try JSONDecoder().decode(Pin.Person.self, from: Data(#"{"username":\#(Pin.quote(username))}"#.utf8))
    }

    @Test func meFollowsTheToken() throws {
        var watch = Watch(id: 1, name: "GitHub", source: .github(server: server), rule: .everything)
        watch.state.github = GitHubMemory(account: "old")
        let current = try person("current")
        #expect(watch.pinLogin(nil) == "old" && watch.pinLogin(current) == "current")
        watch.paused = true
        #expect(watch.pinLogin(nil) == nil && watch.pinLogin(current) == "current")
        watch.state.github = nil
        watch.state.gitlab = GitLabMemory(account: "old")
        #expect(watch.pinLogin(nil) == nil && watch.pinLogin(current) == "current")
    }

    @Test func meWaitsForTheNewTokenButNewsCarriesOn() throws {
        for source in [WatchSource.github(server: server), .gitlab(server: server)] {
            var watch = Watch(id: 1, name: "Code", source: source, rule: .everything, headerVersion: 1)
            var finding = Finding(value: "Quiet")
            if source.forge == .github { finding.github = GitHubMemory(account: "sam") }
            else { finding.gitlab = GitLabMemory(account: "sam") }
            finding.news = [News(id: "1", alert: AlertDraft(title: "Earlier", body: ""))]
            watch.state = WatchJudge.judge(watch, .found(finding), now: .now).0
            #expect(watch.pinLogin(nil) == "sam")
            watch.headerVersion += 1
            #expect(watch.pinLogin(nil) == nil)
            #expect(try watch.pinLogin(person("current")) == "current")
            finding.news?.append(News(id: "2", alert: AlertDraft(title: "New", body: "")))
            let (state, alert) = WatchJudge.judge(watch, .found(finding), now: .now)
            watch.state = state
            #expect(watch.pinLogin(nil) == "sam" && alert?.title == "New")
        }
    }

    @Test func questions() async throws {
        let empty = #""recent":{"nodes":[]},"known":{"nodes":[]}"#, user = try person(#"a"b\c"#)
        @Sendable func known(_ query: String) -> Bool { query.contains(#"known: projects(ids: ["gid://gitlab/Project/17"], first: 30)"#) && !query.contains("bad-id") }
        _ = try await source(empty) { query in
            #expect(query.contains(#"pipelines(username: "a\"b\\c", first: 5)"#) && query.contains("mergeRequest { iid sourceBranch }"))
            #expect(known(query) && !query.contains("jobs("))
        }.pipelines(user.username)
        _ = try await source(empty) { query in
            #expect(known(query) && query.contains("mergeRequests(state: opened, sort: UPDATED_DESC, first: 5)"))
            #expect(!query.contains("detailedMergeStatus") && !query.contains("approved"))
        }.requests(.everyone)
        _ = try await source(empty) { query in
            #expect(query.contains(#"search: "a/b\"", searchNamespaces: true"#) && !query.contains("known:"))
        }.requests(.everyone, search: "a/b\"")
        for author in [Pin.Author.me, .person(user)] {
            let field = author == .me ? "currentUser" : "user"
            let prefix = author == .me ? field : #"user(username: "a\"b\\c")"#
            _ = try await source(#""\#(field)":{"authoredMergeRequests":{"nodes":[]}}"#) { query in
                #expect(query.contains(prefix + " { authoredMergeRequests(state: opened, sort: UPDATED_DESC, first: 20)"))
                #expect(!query.contains("projects(") && query.contains("sourceProject { fullPath } headPipeline"))
                #expect(query.contains("approvedBy { nodes { username name } }"))
            }.requests(author)
        }
        let safe = source(empty) { _ in Issue.record("The token was in the question") }
        await #expect(throws: Pin.Problem.away) { try await safe.pipelines("a-secret") }
        await #expect(throws: Pin.Problem.away) { try await safe.requests(.everyone, search: "a-secret") }
    }

    @Test func pipelines() async throws {
        let runs = (0...32).map { i in
            let ref = i == 32 ? "refs/merge-requests/12/head" : "branch\(min(i, 30))"
            let merge = i == 32 ? #","mergeRequest":{"iid":"12","sourceBranch":"feature"}"# : ""
            return #"{"id":"gid://gitlab/Ci::Pipeline/\#(i)","ref":"\#(ref)","status":"SUCCESS","createdAt":"2026-01-01T12:00:\#(String(format: "%02d", i))Z","commit":{"title":"A\npage"}\#(merge)}"#
        }
        let project = #"{"fullPath":"team/book","pipelines":{"nodes":[null,\#(runs.joined(separator: ","))]}}"#
        let rows = try await source(#""known":{"nodes":[\#(project)]},"recent":{"nodes":[\#(project)]}"#).pipelines("anna")
        #expect(rows.count == 30 && rows[0].state.ref == "!12" && rows[0].pin?.ref == "feature")
        #expect(rows[1].id.hasSuffix("/31") && rows[2].id.hasSuffix("/29"))
        #expect(rows[0].state.word == "Passed" && rows[0].state.mark == .none && rows[0].state.note.isEmpty)
        #expect(rows[0].state.request?.absoluteString == server + "team/book/-/merge_requests/12")
        #expect(rows[0].matches("FEAT") && rows[0].matches("book") && rows[0].matches("A page"))
        let answers = [32, 31, 29, 28].enumerated().map { i, number in
            #""p\#(i)":{"pipeline":{"id":"gid://gitlab/Ci::Pipeline/\#(number)","status":"SUCCESS","jobs":{"nodes":[{"name":"deploy_qa","status":"SUCCESS"}]}}}"#
        }
        let (checked, problem) = await source(answers.joined(separator: ",")) { query in
            #expect(query.components(separatedBy: "pipeline(id:").count == 5 && query.contains("retried: false"))
            #expect(!query.contains("Pipeline/23\""))
        }.jobs(rows)
        #expect(checked[0].state.word == "Deployed" && checked[0].state.place == "QA" && checked[0].state.ref == "!12")
        #expect(checked[4].state.word == "Passed" && problem == .away, "the second batch answered for the wrong ids")
        #expect(checked[8].state.mark == .none)
    }

    @Test func requests() async throws {
        let rows = (0...42).map { i in
            let date = String(format: "2026-01-01T12:00:%02dZ", i)
            return #"{"iid":"\#(i)","title":"New\tshelf","updatedAt":"\#(date)","sourceBranch":"feat","targetBranch":"main","author":{"username":"anna","name":"Anna Berg"},"project":{"fullPath":"team/book"},"sourceProject":{"fullPath":"team/\#(i == 42 ? "fork" : "book")"},"webPath":"//away.example.org","headPipeline":{"status":"SUCCESS","path":"/\\away.example.org"}}"#
        }.joined(separator: ",")
        let project = #"{"mergeRequests":{"nodes":[\#(rows)]}}"#
        let list = try await source(#""recent":{"nodes":[\#(project)]},"known":{"nodes":[\#(project)]}"#).requests(.everyone)
        #expect(list.count == 40 && list.first?.number == "!42" && list.last?.number == "!3")
        #expect(list[0].pin == nil && list[1].pin?.ref == "feat")
        #expect(list[0].state.link == nil && list[0].state.request?.absoluteString == server + "team/book/-/merge_requests/42")
        for text in ["new shelf", "MAIN", "feat", "!42", "berg", "anna", "team"] { #expect(list[0].matches(text)) }
        for (status, word, mark) in [("SUCCESS", "Passed", Pin.State.Mark.good), ("FAILED", "Failed", .bad), ("RUNNING", "Running", .going), ("MANUAL", "Waiting", .waiting), ("SKIPPED", "Open", .none), ("UNKNOWN", "Open", .none)] {
            var request = Pin.Request(headPipeline: .init(status: status))
            #expect(request.verdict.word == word && request.verdict.mark == mark)
            request.approvedBy = .init(nodes: [try person("ravi")])
            let stays = ["Failed", "Running", "Waiting"].contains(word)
            #expect(request.verdict.word == (stays ? word : "Approved") && request.verdict.mark == (stays ? mark : .good))
            request.conflicts = true
            #expect(request.verdict.word == "Conflicts" && request.verdict.mark == .bad)
            request.draft = true
            #expect(request.verdict.word == "Draft" && request.verdict.mark == .none)
        }
        #expect(Pin.Request().verdict.word == "Open")
    }

    @Test func links() async throws {
        let pin = Pin(server: server, project: "team/book", ref: "work/a+b&x#1")
        let url = try #require(pin.pipelines)
        #expect(url.absoluteString.hasPrefix(server + "team/book/-/pipelines?ref=work/a%2Bb%26x%231"))
        #expect(try Pin.link(url.absoluteString, server: server).pin == pin)
        for ref in ["release-*", nil] { #expect(Pin(server: server, project: pin.project, ref: ref).pipelines?.absoluteString == server + "team/book/-/pipelines") }
        #expect(Pin(server: server, project: "../evil").pipelines == nil)
        for path in ["//evil.example.com", "https://evil.example.com", "/\\evil.example.com", "/\n/evil.example.com"] {
            let row = try #require(pin.row(.init(id: "gid://gitlab/Ci::Pipeline/17", ref: "refs/merge-requests/1/head", status: "RUNNING", path: path), name: nil))
            #expect(row.pin == nil && row.state.link?.absoluteString == server + "team/book/-/pipelines/17")
        }
        let client = source(#""project":{"mergeRequest":{"sourceBranch":"feat/book"}}"#) { query in
            #expect(query.contains(#"mergeRequest(iid: "12") { sourceBranch }"#))
        }
        let base = server + "team/book/-/merge_requests/"
        for tail in ["12", "12/diffs?foo=bar#note_3"] {
            #expect(try await client.choices(base + tail).first?.ref == "feat/book")
        }
        await #expect(throws: Pin.Problem.link) { try await client.choices(base + "abc") }
    }

    @Test func people() async throws {
        let users = ["a_bot1", "team-bot", "ghost", "sam", "anna", "anna"] + (0..<20).map { "z\($0)" }
        let runs = users.map { #"{"user":{"username":"\#($0)"}}"# }.joined(separator: ",")
        let people = try await source(#""currentUser":{"username":"sam"},"recent":{"nodes":[{"pipelines":{"nodes":[\#(runs)]}}]}"#) { query in
            #expect(query.contains("currentUser { username name }") && query.contains("pipelines(first: 30) { nodes { user { username name } } }"))
            #expect(!query.contains("known:"))
        }.people()
        let extra = try person("extra")
        let names = people.authors(adding: [], chosen: .person(extra)).map(\.username)
        #expect(people.me?.username == "sam" && names.first == "anna" && names.last == "extra" && names.count == 16)
        #expect(!names.contains("a_bot1") && !names.contains("team-bot") && !names.contains("ghost"))
        let few = Pin.People(me: nil, recent: [])
        let robot = try person("robot-bot")
        #expect(few.authors(adding: [extra, extra, robot], chosen: .everyone) == [extra])
    }

    @Test func partial() async throws {
        let good = #""known":{"nodes":[{"fullPath":"a/b","pipelines":{"nodes":[{"id":"gid://gitlab/Ci::Pipeline/3","ref":"main","status":"FAILED"}]}}]}"#
        for data in ["", #""recent":null"#, #""recent":{"nodes":null}"#, #""recent":{"nodes":[{"fullPath":"a/b","pipelines":{}}]}"#, #""recent":{"nodes":[{"name":"a\u002dsecret"}]}"#] {
            await #expect(throws: Pin.Problem.away) { try await source(data).pipelines("sam") }
            #expect(try await source(good + (data.isEmpty ? "" : "," + data)).pipelines("sam").first?.state.word == "Failed")
        }
        await #expect(throws: Pin.Problem.away) { try await source(#""user":null"#).requests(.me) }
        await #expect(throws: Pin.Problem.away) { try await source(#""recent":{"nodes":[{"mergeRequests":{"nodes":null}}]}"#).requests(.everyone) }
        await #expect(throws: Pin.Problem.away) { try await source(#""recent":{"nodes":[{"pipelines":{"nodes":[{"user":{"name":"a-secret"}}]}}]}"#).people() }
    }
}
