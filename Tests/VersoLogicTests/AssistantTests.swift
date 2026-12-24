import Foundation
import Testing
@testable import VersoCore

@Suite("Reading assistants")
struct AssistantReaderTests {
    private func read(_ assistant: Assistant, _ lines: [String], end: Shell.Output = .init(status: 0, out: "", err: "", timedOut: false)) -> [AssistantEvent] {
        var reader = AssistantReader(assistant)
        return lines.flatMap { reader.read($0) } + reader.end(end)
    }
    private func part(_ text: String) -> String { #"{"type":"stream_event","session_id":"s-1","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(text)"}}}"# }
    private func start(_ kind: String) -> String { #"{"type":"stream_event","session_id":"s-1","event":{"type":"content_block_start","index":0,"content_block":{"type":"\#(kind)"}}}"# }
    private let begin = #"{"type":"system","subtype":"init","session_id":"s-1","tools":[]}"#
    private let message = #"{"type":"stream_event","session_id":"s-1","event":{"type":"message_start","message":{}}}"#
    private func result(_ text: String, isError: Bool = false) -> String { #"{"type":"result","subtype":"success","is_error":\#(isError),"result":"\#(text)","session_id":"s-1"}"# }

    @Test func claudeIsHeardWhileItSpeaks() {
        let events = read(.claude, [begin, message, start("thinking"), #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hm"}}}"#, start("text"), part("Hel"), part("lo"),
                                    #"{"type":"assistant","session_id":"s-1","message":{"content":[{"type":"text","text":"Hello"}]}}"#, #"{"type":"rate_limit_event"}"#, result("Hello")])
        #expect(events == [.began(session: "s-1"), .text("Hel"), .text("Hello"), .text("Hello"), .done])
    }

    @Test func claudeGoesOnAfterLookingSomethingUp() {
        let events = read(.claude, [begin, message, start("text"), part("One moment."), start("tool_use"), message, start("text"), part("It is "), start("text"), part("42."), result("42.")])
        #expect(events.last == .done && events.dropLast().last == .text("One moment.\n\nIt is 42."), "a new paragraph after the search, none within a sentence")
    }

    @Test func claudeWithoutPartsAndHelpers() {
        #expect(read(.claude, [begin, #"{"type":"assistant","session_id":"s-1","message":{"content":[{"type":"text","text":"All at once"}]}}"#, result("All at once")]) == [.began(session: "s-1"), .text("All at once"), .text("All at once"), .done])
        #expect(read(.claude, [begin, result("Only here")]) == [.began(session: "s-1"), .text("Only here"), .done])
        #expect(read(.claude, [begin, #"{"type":"assistant","parent_tool_use_id":"t","message":{"content":[{"type":"text","text":"to myself"}]}}"#, result("Answer")]).contains(.text("to myself")) == false)
    }

    @Test func claudeFails() {
        #expect(read(.claude, [begin, result("Not logged in · Please run /login", isError: true)]) == [.failed("Not logged in · Please run /login")])
        #expect(read(.claude, [begin, result("", isError: true)]) == [.failed(AssistantReader.silence)])
        #expect(read(.claude, [begin, #"{"type":"result","is_error":true,"errors":["Something broke"]}"#], end: .init(status: 1, out: "", err: "", timedOut: false)) == [.failed("Something broke")])
        #expect(read(.claude, [begin, result("  ")]) == [.failed("It had nothing to say.")])
        #expect(read(.claude, [], end: .init(status: 1, out: "", err: "one\nerror: unknown option '--x'\n", timedOut: false)) == [.failed("error: unknown option '--x'")])
        #expect(read(.claude, [begin, message, start("text"), part("Half")], end: .init(status: -1, out: "", err: "", timedOut: true)) == [.began(session: "s-1"), .text("Half"), .failed("It took too long, so I stopped waiting.")])
        #expect(read(.claude, ["", "not json", "{", "[]", "{}", #"{"type":7}"#]) == [.failed(AssistantReader.silence)])
        #expect(read(.claude, [begin, start("text"), part("Yes"), result("Yes"), part("more"), result("again")]).filter { $0 == .done }.count == 1, "it ends once")
    }

    /// Before it begins, it says what it has been given.
    @Test func claudeWithMoreThanItShouldHave() {
        func begin(_ more: String) -> String { #"{"type":"system","subtype":"init","session_id":"s-1"\#(more)}"# }
        for fine in [#","tools":["WebFetch","WebSearch"],"mcp_servers":[]"#, #","tools":[]"#] { #expect(read(.claude, [begin(fine), result("Hi")]).last == .done, "\(fine)") }
        for wrong in ["", #","tools":["WebSearch","Bash"]"#, #","tools":["Read"],"mcp_servers":[]"#, #","tools":["WebSearch"],"mcp_servers":[{"name":"files","status":"connected"}]"#] {
            #expect(read(.claude, [begin(wrong), message, start("text"), part("Hi"), result("Hi")]) == [.failed(AssistantReader.tooMuch)], "\(wrong)")
        }
    }

    /// Not a word about what it has been given is no better.
    @Test func claudeThatDoesntSayWhatItHas() {
        for first in [message, start("text"), part("Hi"), result("Hi"), #"{"type":"assistant","session_id":"s-1","message":{"content":[{"type":"text","text":"Hi"}]}}"#, #"{"type":"user","message":{}}"#, #"{"type":"assistant","parent_tool_use_id":"t"}"#] {
            #expect(read(.claude, [first, begin, part("Hi"), result("Hi")]) == [.failed(AssistantReader.tooMuch)], "\(first)")
        }
        #expect(read(.claude, [#"{"type":"system","subtype":"status"}"#, #"{"type":"rate_limit_event"}"#, begin, result("Hi")]).last == .done, "it may clear its throat first")
        #expect(read(.claude, [result("Not logged in", isError: true)]) == [.failed("Not logged in")], "but may say at once why it can’t")
    }

    private func said(_ text: String, _ phase: String? = nil) -> String { #"{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"\#(text)"\#(phase.map { #","phase":"\#($0)""# } ?? "")}}"# }
    private let thread = #"{"type":"thread.started","thread_id":"0199-abc"}"#

    @Test func chatGPT() {
        let end = #"{"type":"turn.completed","usage":{}}"#
        #expect(read(.chatgpt, [thread, #"{"type":"turn.started"}"#, #"{"type":"item.completed","item":{"type":"reasoning","text":"hm"}}"#, said("ready"), end]) == [.began(session: "0199-abc"), .text("ready"), .text("ready"), .done])
        // What it is doing goes once the answer is there, and does not come back.
        let events = read(.chatgpt, [thread, said("Looking", "commentary"), said("Part one", "final_answer"), said("Tidying up", "commentary"), said("Part two", "final_answer"), end])
        #expect(events == [.began(session: "0199-abc"), .text("Looking"), .text("Part one"), .text("Part one\n\nPart two"), .text("Part one\n\nPart two"), .done])
        #expect(read(.chatgpt, [thread, end]) == [.failed("It had nothing to say.")])
        #expect(read(.chatgpt, [thread, #"{"type":"error","message":"Reconnecting 1/5"}"#, said("ready"), end]).last == .done, "connecting again is not the end")
        #expect(read(.chatgpt, [thread, #"{"type":"error","message":"stream disconnected"}"#]) == [.failed("stream disconnected")])
        #expect(read(.chatgpt, [thread, #"{"type":"turn.failed","error":{"message":"usage limit reached"}}"#]) == [.failed("usage limit reached")])
        for kind in ["command_execution", "file_change", "mcp_tool_call"] { #expect(read(.chatgpt, [thread, #"{"type":"item.started","item":{"type":"\#(kind)"}}"#, said("done"), end]) == [.failed("ChatGPT wanted to use this Mac, which it may not do here, so I stopped it.")]) }
    }

    // MARK: Asking

    @Test func theQuestionIsNeverAnArgument() {
        for assistant in Assistant.allCases {
            for session in ["", "0199-abc"] {
                let words = AssistantTools.arguments(for: .init(assistant, "my secret plan", session: session, place: "/p"), room: "/room")
                #expect(!words.contains { $0.contains("secret") }, "other programs can read arguments")
                #expect(words.contains(session) == !session.isEmpty)
            }
        }
    }

    @Test func theyStayAwayFromTheMac() {
        for session in ["", "s"] {
            let claude = AssistantTools.arguments(for: .init(.claude, "?", session: session), room: "/room")
            #expect(claude.firstIndex(of: "--tools").map { claude[$0 + 1] } == "WebFetch,WebSearch")
            #expect(Set(["--safe-mode", "--strict-mcp-config", "--disable-slash-commands"]).isSubset(of: claude))
            #expect(!claude.contains { $0.contains("dangerous") || $0.contains("bypass") })
            let chatgpt = AssistantTools.arguments(for: .init(.chatgpt, "?", session: session), room: "/room")
            #expect(Set(["--ignore-user-config", "--ignore-rules", "sandbox_mode=\"read-only\"", "features.shell_tool=false"]).isSubset(of: chatgpt))
            #expect(!chatgpt.contains { $0.contains("workspace-write") || $0.contains("full-access") || $0.contains("dangerous") })
            if session.isEmpty { #expect(chatgpt.firstIndex(of: "-s").map { chatgpt[$0 + 1] } == "read-only" && chatgpt.firstIndex(of: "-C").map { chatgpt[$0 + 1] } == "/room") }
            #expect(chatgpt.last == "-")
        }
    }

    @Test func whatWasInheritedStaysHere() {
        let environment = AssistantTools.environment(["CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "x", "CODEX_SANDBOX": "x", "T3CODE_CLI_PATH": "x", "ANTHROPIC_API_KEY": "k", "OPENAI_API_KEY": "k", "GITLAB_TOKEN": "k", "DATABASE_URL": "k", "https_proxy": "p", "LC_ALL": "en",
                                                      "CODEX_HOME": "/c", "CLAUDE_CONFIG_DIR": "/d", "HOME": "/h", "LANG": "en", "PATH": "/usr/bin:/my/own"])
        #expect(Set(environment.keys) == ["CODEX_HOME", "CLAUDE_CONFIG_DIR", "HOME", "LANG", "LC_ALL", "https_proxy", "PATH", "NO_COLOR", "TERM"], "nobody else’s keys")
        #expect(environment["PATH"]?.hasSuffix("/sbin:/my/own") == true && environment["PATH"]?.contains("/opt/homebrew/bin") == true)
        #expect(environment["PATH"]?.components(separatedBy: "/usr/bin").count == 2, "nothing twice")
    }

    @Test(arguments: [
        ("Not logged in · Please run /login", Assistant.claude, "signed in"), ("error: unknown option '--safe-mode'", .claude, "Update both"), ("You’ve hit your limit · resets 3pm", .claude, "resets 3pm"),
        ("unexpected status 401 Unauthorized", .chatgpt, "Open its app"), ("error: unexpected argument '--json' found", .chatgpt, "Update both"),
        ("No running T3 Code server uses /x. Start T3 Code, then retry.", .t3code, "isn’t running"), ("No T3 Code project matches '/x'. Pass a project id or a path inside a project.", .t3code, "as a project"),
    ] as [(String, Assistant, String)])
    func problemsSayWhatToDo(_ problem: String, _ assistant: Assistant, _ part: String) {
        #expect(AssistantTools.explained(problem, assistant).contains(part), "\(AssistantTools.explained(problem, assistant))")
    }

    @Test func nothingThatLooksLikeAKeyIsShown() {
        #expect(AssistantTools.explained("Bad key sk-ant-api03-Ab1Cd2Ef3Gh4Ij5Kl6Mn7 for you", .claude) == "Bad key … for you")
        #expect(AssistantTools.explained("header eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.x refused", .chatgpt) == "header … refused")
        for (problem, shown) in [
            ("only letters aBcDeFgHiJkLmNoPqRsTuVwXyZ here", "only letters … here"), ("small ones abcdefghijklmnopqrstuvwxyzabcdefgh too", "small ones … too"),
            ("begins with /Ab1Cd2Ef3Gh4Ij5Kl6Mn7Op8/Qr9St0Uv1Wx2Yz3Ab4Cd5E= so", "begins with /…/… so"), ("https://me:hunter2@example.com/x failed", "https://…@example.com/x failed"),
            ("https://example.com/x?key=a1b2c3&page=2", "https://example.com/x?key=…&page=2"), ("Authorization: Bearer a1b2c3d4", "Authorization: Bearer …"), (#"{"token":"a1b2c3d4","code":7}"#, #"{"token":"…","code":7}"#),
        ] { #expect(AssistantTools.explained(problem, .t3code) == shown, "\(AssistantTools.explained(problem, .t3code))") }
        for fine in ["Can’t write /Users/somebody/Library/Application2/Some Folder", "Your token expired yesterday", "Invalid API key · Please try later", "You’ve hit your limit, resets 3:30pm (Asia/Calcutta)", "No model called gpt-6.3-astra", "HTTP 503 from api.example.com"] {
            #expect(AssistantTools.explained(fine, .t3code) == fine, "\(AssistantTools.explained(fine, .t3code))")
        }
        // Cut before it is looked at, the first half of a key would stay.
        let long = AssistantTools.explained(String(repeating: "word ", count: 56) + "then sk-ant-api03-Ab1Cd2Ef3Gh4Ij5Kl6Mn7", .claude)
        #expect(long.count <= 300 && !long.contains("sk-ant"), "\(long)")
    }

    @Test func labelledSecretsStayOutOfErrors() {
        for name in ["password", "passwd", "secret", "credential", "credentials", "token", "key", "api_key", "access-token", "x-api-key", "ClientSecret"] {
            for value in ["abcdefghijklmnop", "x", "123", "a/b:c==", "'two short words'", #""a \"quoted\" word""#] {
                for separator in [": ", "="] {
                    let problem = "Bad \(name)\(separator)\(value) here"
                    let shown = AssistantTools.redacted(problem)
                    #expect(!shown.contains(separator + value) && shown.hasSuffix(" here") && shown.contains("…"), "\(shown)")
                }
            }
        }
        for (problem, shown) in [
            (#"{"api_key":"two words","credentials":"a \"quoted\" secret","code":7}"#, #"{"api_key":"…","credentials":"…","code":7}"#),
            ("Authorization: Bearer short more words\nNo credits left", "Authorization: Bearer …\nNo credits left"),
            ("cookie=a=b; c=d, also this\nNext", "cookie=…\nNext"),
            ("Proxy-Authorization: Digest user=someone, pass=abc", "Proxy-Authorization: …"),
            ("Bearer tiny and Basic x", "Bearer … and Basic …"),
            ("Bearer: tiny and Basic=x", "Bearer: … and Basic=…"),
            ("token=Bearer abc", "token=Bearer …"),
            ("Error: invalid key: value pair on line 3", "Error: invalid key: … pair on line 3"),
            ("token ab123c", "token …"),
            ("codex --password hunter --json failed", "codex --password … --json failed"),
            (#"claude --api-key "two words" -token=x"#, #"claude --api-key … -token=…"#),
        ] { #expect(AssistantTools.redacted(problem) == shown) }
        for fine in ["token expired", "key not found", "No credits left", "The model gpt-6 is at capacity"] {
            #expect(AssistantTools.redacted(fine) == fine)
        }
    }

    @Test func links() {
        func links(_ assistant: Assistant, _ session: String = "", link: String = "", _ question: String = "x") -> [String] { assistant.links(session: session, link: link, question: question).map(\.absoluteString) }
        #expect(links(.claude, "s", "a & b?") == ["claude://claude.ai/new?q=a%20%26%20b%3F"])
        #expect(links(.chatgpt, "", "ü") == ["codex://new?prompt=%C3%BC"])
        let id = UUID().uuidString.lowercased()
        #expect(links(.chatgpt, id) == ["codex://threads/\(id)"])
        #expect(links(.chatgpt, "../x?y")[0].hasPrefix("codex://new"))
        #expect(links(.t3code, "t", link: "https://app.t3.codes/threads/e%3A1/t%3A2") == ["t3code://threads/e%3A1/t%3A2", "https://app.t3.codes/threads/e%3A1/t%3A2"])
        #expect(links(.t3code, "t", link: "https://t3.example.com/threads/e/t") == ["https://t3.example.com/threads/e/t"])
        for odd in ["", "file:///etc/passwd", "javascript:alert(1)", "t3code://new?prompt=x"] { #expect(links(.t3code, "t", link: odd).isEmpty, "\(odd)") }
        #expect(links(.claude, "", String(repeating: "long ", count: 9000))[0].count < 13_000)
    }
}

@Suite("T3 threads")
struct ThreadReportTests {
    private func report(_ status: String, active: String? = nil, latest: String? = "r1", questions: Int = 0, _ said: [(String, String, String)] = []) throws -> ThreadReport {
        let messages = said.map { #"{"role":"\#($0.0)","runId":"\#($0.1)","text":"\#($0.2)"}"# }.joined(separator: ",")
        func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        return try #require(ThreadReport(#"{"thread":{"threadId":"t1","title":"x","link":"https://app.t3.codes/threads/e/t1","status":"\#(status)","latestRunId":\#(text(latest)),"activeRunId":\#(text(active)),"pendingRequestCount":\#(questions)},"messages":[\#(messages)],"error":null}"#))
    }

    @Test func whatWasStarted() throws {
        let started = try #require(ThreadReport("a warning\n" + #"{"threadId":"t1","projectId":"p","runId":"r1"}"#))
        #expect(started.id == "t1" && started.run == "r1")
        #expect(ThreadReport(#"{"threadId":"t1","projectId":"p","runId":null}"#)?.run == "")
        #expect(ThreadReport(#"{"threadId":"t1","requestId":"q","delivery":"answered"}"#)?.run == "")
        for text in ["", "No running T3 Code server", "{", "{}", #"{"threadId":""}"#, "[]"] { #expect(ThreadReport(text) == nil, "\(text)") }
    }

    @Test func whetherItIsStillWorking() throws {
        #expect(try report("running", active: "r1").isWorking(on: "r1"))
        #expect(try report("running", active: "r0").isWorking(on: "r1"), "it waits for its turn")
        #expect(try !report("running", active: "r2", [("assistant", "r1", "done")]).isWorking(on: "r1"), "somebody asked something else after it")
        #expect(try report("queued").isWorking(on: "r1") && report("starting").isWorking(on: "r1"))
        for over in ["idle", "completed", "failed", "cancelled", "interrupted", "rolled_back"] { #expect(try !report(over).isWorking(on: "r1"), "\(over)") }
    }

    @Test func whatItSaid() throws {
        let report = try report("completed", [("user", "r1", "do it"), ("assistant", "r1", "Looking"), ("assistant", "r1", "Done"), ("system", "r1", "note"), ("assistant", "r2", "Other")])
        #expect(report.words(of: "r1") == "Done" && report.words(of: "r2") == "Other" && report.words(of: "r3") == "")
        #expect(report.said.count == 4 && report.said[0].isMine && !report.said[1].isMine)
        #expect(report.link == "https://app.t3.codes/threads/e/t1")
        #expect(report.count == 5 && !report.isBusy, "all of them count")
    }

    @Test func theList() throws {
        let list = try #require(ThreadReport.list(#"[{"threadId":"a","title":"One","status":"running","settled":false,"link":"l","updatedAt":"2026-12-24T10:00:00.123Z"},{"threadId":"b","title":"Away","settled":true},{"threadId":"c","relationshipToParent":"subagent"},{"title":"none"},{"threadId":"d","title":"Two","status":"idle","updatedAt":"2026-12-24T10:00:00Z"}]"#))
        #expect(list.map(\.id) == ["a", "d"] && list[0].isBusy && !list[1].isBusy)
        #expect(abs(list[0].date.timeIntervalSince(list[1].date) - 0.123) < 0.001 && list[0].begun == nil)
        #expect(ThreadReport.list(#"[{"threadId":"a","createdAt":"2026-12-24T10:00:00.000Z"}]"#)?.first?.begun == list[1].date)
        #expect(ThreadReport.list(#"[{"threadId":"b","title":"Away","settled":true}]"#, withSettled: true)?.map(\.id) == ["b"])
        #expect(ThreadReport.list("[]") == [] && ThreadReport.list("No project") == nil && ThreadReport.list("{}") == nil)
    }
}

@Suite("Markdown")
struct MarkdownTests {
    @Test func blocks() {
        let text = """
            # Title #
            A first line
            and a second one

            - one
              goes on
            * two
                1. nested
            2) three
            - [ ] open
            - [x] closed

            > said
            > twice
            ---
            ```swift
            let x = 1

              x
            ```
            | a | b |
            |---|:-:|
            | 1 | 2 |
            last
            """
        #expect(Markdown.blocks(text) == [
            .heading("Title"), .text("A first line\nand a second one"), .item(marker: "•", depth: 0, text: "one\ngoes on"), .item(marker: "•", depth: 0, text: "two"), .item(marker: "1.", depth: 2, text: "nested"),
            .item(marker: "2.", depth: 0, text: "three"), .item(marker: "☐", depth: 0, text: "open"), .item(marker: "☑", depth: 0, text: "closed"), .quote("said\ntwice"), .rule,
            .code("let x = 1\n\n  x"), .table([["a", "b"], ["1", "2"]]), .text("last"),
        ])
    }

    @Test func whatIsStillBeingWritten() {
        #expect(Markdown.blocks("Look:\n```\nlet a") == [.text("Look:"), .code("let a")])
        #expect(Markdown.blocks("```") == [] && Markdown.blocks("") == [] && Markdown.blocks("\n\n") == [])
        #expect(Markdown.blocks("| a |") == [.table([["a"]])])
        #expect(Markdown.blocks("  ```\n  in a list\n  ```\nafter") == [.code("in a list"), .text("after")])
        #expect(Markdown.blocks("````\n```\nstill code\n````") == [.code("```\nstill code")])
        #expect(Markdown.blocks("~~~\na\n~~~\nb") == [.code("a"), .text("b")])
        #expect(Markdown.blocks("```let x = 1``` is short") == [.text("```let x = 1``` is short")])
        #expect(Markdown.blocks("a\r\nb") == [.text("a\nb")])
        #expect(Markdown.blocks("5 - 3 = 2\n#hash\n-dash\n**bold** start\n1.5 is not a list") == [.text("5 - 3 = 2\n#hash\n-dash\n**bold** start\n1.5 is not a list")])
    }

    /// Every beginning of a text is something it has to show while the rest is on its way.
    @Test func noBeginningIsAProblem() {
        let text = "# Über\n\nHi **there** 🕷️ `x` [link](https://example.com)\n\n1. a\n   - b\n> q\n\n```sh\nls | wc\n```\n| a | b |\n| - | - |\n| 1 | 2 |\n***\n"
        for count in 0...text.count {
            let part = String(text.prefix(count)), plain = Markdown.plain(part)
            #expect(Markdown.blocks(part).count <= 12 && plain.count <= part.count + 4)
        }
    }

    @Test func onlyTheWords() {
        #expect(Markdown.plain("## Hi\nUse **`ls`** or [this](https://example.com/x).\n- one\n```\ncode\n```") == "Hi\nUse ls or this.\n• one\ncode")
        #expect(Markdown.plain("2 * 3 * 4 and snake_case_name") == "2 * 3 * 4 and snake_case_name")
    }
}
