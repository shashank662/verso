import Darwin
import Foundation
import Testing
@testable import VersoCore

@Suite("Chats")
@MainActor
final class ChatStoreTests: HomeTest {
    @Test func startupAndRunNamesOnlyReadTheRelevantIndex() throws {
        let store = try openStore()
        for (sql, index) in [("SELECT id FROM messages WHERE state = 'running' ORDER BY id", "messages_running"),
                             ("SELECT DISTINCT run FROM messages WHERE run <> ''", "messages_named")] {
            let plan = try store.db.query("EXPLAIN QUERY PLAN " + sql) { $0.text(3) }
            #expect(plan.contains { $0.contains(index) })
        }
    }

    @Test func aChatBeginsWithItsFirstQuestion() throws {
        let store = try openStore()
        let first = try #require(store.ask("\n  What is a monad?\nIn one line.", in: nil, begins: (.claude, ""), now: thisSecond))
        #expect(store.chats.map(\.title) == ["What is a monad?"] && store.chats[0].assistant == .claude && !store.chats[0].isUnread)
        #expect(store.messages(of: first.chat) == [ChatMessage(id: first.question, isMine: true, body: "\n  What is a monad?\nIn one line.", date: thisSecond), ChatMessage(id: first.answer, isMine: false, body: "", state: .running, date: thisSecond)])
        #expect(store.unfinishedAnswers().map(\.answer.id) == [first.answer])

        store.setChat(first.chat, session: "s-1", link: "https://example.com", answer: first.answer, run: "r-1")
        store.setChat(first.chat, session: "s-1")
        #expect(store.chats[0].session == "s-1" && store.chats[0].link == "https://example.com" && store.messages(of: first.chat)[1].run == "r-1")
        #expect(store.setAnswer(first.answer, in: first.chat, "A monoid.", .done, isUnread: true, now: thisSecond))
        #expect(store.chats[0].isUnread && store.unfinishedAnswers().isEmpty && store.messages(of: first.chat)[1].body == "A monoid.")
        store.markChatRead(first.chat)
        #expect(!store.chats[0].isUnread)

        let other = try #require(store.ask("Another", in: nil, begins: (.t3code, "/p"), now: thisSecond.addingTimeInterval(1)))
        #expect(store.chats.map(\.id) == [other.chat, first.chat] && store.chats[0].place == "/p")
        let more = try #require(store.ask("And again?", in: first.chat, now: thisSecond.addingTimeInterval(2)))
        #expect(more.chat == first.chat && store.chats.map(\.id) == [first.chat, other.chat] && store.messages(of: first.chat).count == 4)
        try expectScreenMatchesDisk(store)
        #expect(try Store(home: home).chats == store.chats)
    }

    @Test func aQuestionThatCantBeSavedLeavesNothingBehind() throws {
        let store = try openStore()
        try store.db.execute("CREATE TRIGGER full BEFORE INSERT ON messages WHEN NEW.is_mine = 0 BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        #expect(store.ask("Hello", in: nil, begins: (.claude, "")) == nil)
        #expect(store.chats.isEmpty && store.problem?.contains("disk full") == true, "neither the chat nor half of it")
        store.problem = nil
        #expect(store.ask("Hello", in: nil) == nil && store.problem != nil)
        #expect(store.ask("Hello", in: 999) == nil, "a chat that isn’t there")
    }

    @Test func deletingAndLookingFor() throws {
        let store = try openStore()
        let a = try #require(store.ask("How do I bake bread?", in: nil, begins: (.claude, "")))
        store.setAnswer(a.answer, in: a.chat, "With flour, 100% of it.", .done, isUnread: false)
        let b = try #require(store.ask("Name a river", in: nil, begins: (.chatgpt, "")))
        store.setAnswer(b.answer, in: b.chat, "Ganga", .done, isUnread: false)
        #expect(store.chats(containing: "flour bread").map(\.id) == [a.chat], "one word in the answer, one in the question")
        #expect(store.chats(containing: "ganga").map(\.id) == [b.chat] && store.chats(containing: "100%").map(\.id) == [a.chat] && store.chats(containing: "river_").isEmpty)
        #expect(store.chats(containing: "  ").isEmpty)

        store.setChatDeleted(a.chat, true, now: thisSecond)
        #expect(store.chats.map(\.id) == [b.chat] && store.chats(containing: "flour").isEmpty)
        store.tidy(now: thisSecond.addingTimeInterval(days(29)))
        store.setChatDeleted(a.chat, false)
        #expect(store.chats.count == 2 && store.messages(of: a.chat).count == 2, "back with everything in it")
        store.setChatDeleted(a.chat, true, now: thisSecond)
        store.tidy(now: thisSecond.addingTimeInterval(days(31)))
        #expect(store.messages(of: a.chat).isEmpty && store.messages(of: b.chat).count == 2)
    }

    /// From the version before there were chats.
    @Test(arguments: [true, false]) func anOlderDatabaseLearnsAboutThem(_ wasHere: Bool) throws {
        do {
            let db = try Database(path: home.database.path)
            for step in Schema.migrations.prefix(3) { try db.execute(step) }
            try db.execute("PRAGMA user_version = 3")
            try db.run("INSERT INTO ideas (kind, body, created_at) VALUES ('text', 'From before', ?)", thisSecond)
            if wasHere { try db.run("INSERT INTO settings (key, value) VALUES ('welcomed', '1')") }
        }
        let store = try openStore()
        #expect(store.ideas.map(\.body) == ["From before"] && store.chats.isEmpty && store.people.isEmpty && store.recoveryNote == nil && home.backupFiles().count == 1)
        #expect(store.ask("Hi", in: nil, begins: (.claude, "")) != nil)
        #expect(store.setting("days.skipped") == (wasHere ? "[\"eid\"]" : nil), "who was here before keeps the days they had")
        store.set("days.skipped", "[]")
        try expectScreenMatchesDisk(store)
        #expect(try Store(home: home).setting("days.skipped") == "[]", "and that happens only once")
    }

    /// Somebody goes back to an older version after trying a newer one.
    @Test func anAssistantFromTheFutureIsLeftOut() throws {
        let store = try openStore()
        _ = store.ask("Hi", in: nil, begins: (.claude, ""))
        try store.db.execute("INSERT INTO chats (assistant, title, created_at, updated_at) VALUES ('somebody', 'x', 1, 1)")
        try store.loadChats()
        #expect(store.chats.count == 1)
    }
}

@Suite("Asking assistants")
@MainActor
final class AssistantToolsTests: HomeTest {
    private let heard = Collector<AssistantEvent>()
    private var room: URL { file("Chats") }

    /// A tool that writes down how it was called and then does what the test says.
    private func pretend(_ script: String, signInLimit: TimeInterval = 10, restartWait: Duration = .seconds(300)) throws -> AssistantTools {
        let tool = file("tool")
        try Data("#!/bin/sh\nhere='\(home.root.path)'\nn=$(($(cat \"$here/count\" 2>/dev/null || echo 0) + 1)); echo $n > \"$here/count\"\nprintf '%s\\n' \"$@\" > \"$here/arguments-$n\"\nenv > \"$here/env\"; pwd > \"$here/folder\"\n\(script)\n".utf8).write(to: tool)
        chmod(tool.path, 0o700)
        let path = tool.path
        return AssistantTools(room: room, pauses: [0.02], home: home.root.path, signInLimit: signInLimit, restartWait: restartWait) { _ in path }
    }
    private func written(_ name: String) -> String { ((try? String(contentsOf: file(name), encoding: .utf8)) ?? "").trimmingCharacters(in: .newlines) }
    private func ask(_ tools: AssistantTools, _ question: AssistantQuestion) async -> [AssistantEvent] {
        heard.removeAll()
        await tools.ask(question) { [heard] in heard.add($0) }
        return heard.all
    }

    @Test func signInStatus() async throws {
        let tools = try pretend("""
            echo ignored
            echo ignored >&2
            exit $((n - 1))
            """)
        #expect(await tools.isSignedIn(.claude) == true)
        #expect(written("arguments-1") == "auth\nstatus" && written("folder").hasSuffix("/Chats"))
        #expect(written("env").contains("NO_COLOR=1") && !written("env").contains("CLAUDECODE="))
        #expect(await tools.isSignedIn(.chatgpt) == false)
        #expect(written("arguments-2") == "login\nstatus")
        #expect(await tools.isSignedIn(.antigravity) == nil)
        #expect(written("arguments-3") == "login\n--status" && written("folder").hasSuffix("/Chats/Antigravity"))
        #expect(await tools.isSignedIn(.t3code) == nil)
        #expect(written("count") == "3")
        #expect(await AssistantTools(room: room) { _ in nil }.isSignedIn(.claude) == nil)
    }

    @Test func signInKeepsNothingItPrints() async {
        let output = await Shell.talk("/bin/sh", ["-c", "echo one; echo two >&2; exit 1"], input: "", in: home.root.path, environment: AssistantTools.environment(), timeout: 2)
        #expect(output.status == 1 && output.out.isEmpty && output.err.isEmpty)
    }

    @Test func signInDoesNotWaitForever() async throws {
        let tools = try pretend("sleep 5; exit 1", signInLimit: 0.2)
        #expect(await tools.isSignedIn(.antigravity) == nil)
        let count = written("count"), ready = try pretend("exit 0")
        let check = Task { await ready.isSignedIn(.chatgpt) }
        check.cancel()
        #expect(await check.value == nil)
        #expect(written("count") == count)
    }

    private static let hello = #"""
        cat > "$here/asked"
        echo '{"type":"system","subtype":"init","session_id":"s-1","tools":["WebFetch","WebSearch"],"mcp_servers":[]}'
        echo '{"type":"stream_event","session_id":"s-1","event":{"type":"content_block_start","content_block":{"type":"text"}}}'
        echo '{"type":"stream_event","session_id":"s-1","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}}}'
        sleep 0.05
        printf '{"type":"stream_event","session_id":"s-1","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"lo"}}}\n{"type":"result","is_error":false,"result":"Hello","session_id":"s-1"}'
        """#

    @Test func aQuestionAndItsAnswer() async throws {
        let tools = try pretend(Self.hello), text = "Say “hello”; $(rm -rf /) `x`\nनमस्ते"
        #expect(await ask(tools, .init(.claude, text)) == [.began(session: "s-1"), .text("Hel"), .text("Hello"), .text("Hello"), .done], "also when the last line has no end")
        #expect(written("asked") == text, "word for word, and nobody else gets to read it")
        #expect(!written("arguments-1").contains("hello") && !written("arguments-1").contains("--resume"))
        #expect(written("folder").hasSuffix("/Chats"))
        #expect(!written("env").contains("CLAUDECODE="))
        #expect((try FileManager.default.attributesOfItem(atPath: room.path)[.posixPermissions] as? Int) == 0o700)
        _ = await ask(tools, .init(.claude, "More", session: "s-1"))
        #expect(written("arguments-2").contains("--resume\ns-1"))
    }

    /// Rather no answer than one from an assistant that may do more than it should.
    @Test func aVersionThatCantBeHeldBackIsNotAsked() async throws {
        let old = try pretend(#"case "$*" in *--safe-mode*) echo "error: unknown option '--safe-mode'" >&2; exit 1;; esac"# + "\n" + Self.hello)
        #expect(await ask(old, .init(.claude, "Hi")) == [.failed("Verso and this version of Claude don’t fit together. Update both and try again.")])
        #expect(written("count") == "1", "it is not tried with fewer restrictions")
        // One that has more tools than it was given is stopped at once, before it has done anything.
        let bold = try pretend(#"cat > /dev/null; echo $$ > "$here/pid"; echo '{"type":"system","subtype":"init","session_id":"s","tools":["WebSearch","Bash"]}'; sleep 60; touch "$here/did""#), start = ContinuousClock.now
        #expect(await ask(bold, .init(.claude, "Hi")) == [.failed(AssistantReader.tooMuch(.claude))])
        #expect(ContinuousClock.now - start < .seconds(20) && written("did").isEmpty)
        let pid = try #require(pid_t(written("pid")))
        await eventually("it is gone") { kill(pid, 0) != 0 }
    }

    /// They clear old chats away after a few weeks. Going on with one must still work.
    @Test func aChatTheToolHasForgotten() async throws {
        let claude = try pretend(#"case "$*" in *--resume*) cat > /dev/null; echo '{"type":"result","is_error":true,"errors":["No conversation found with session ID: old"],"session_id":"old"}'; echo 'No conversation found with session ID: old' >&2; exit 1;; esac"# + "\n" + Self.hello)
        #expect(await ask(claude, .init(.claude, "And?", session: "old", retold: "Before: x. Now: And?")) == [.began(session: "s-1"), .text("Hel"), .text("Hello"), .text("Hello"), .done])
        #expect(written("asked") == "Before: x. Now: And?" && written("count") == "2")
        let chatgpt = try pretend(#"cat > "$here/asked"; case "$*" in *resume*) echo 'Error: thread/resume failed: no rollout found for thread id old (code -32600)' >&2; exit 1;; esac; echo '{"type":"thread.started","thread_id":"new"}'; echo '{"type":"item.completed","item":{"type":"agent_message","text":"Yes"}}'; echo '{"type":"turn.completed"}'"#)
        #expect(await ask(chatgpt, .init(.chatgpt, "And?", session: "old", retold: "All of it")) == [.began(session: "new"), .text("Yes"), .text("Yes"), .done])
        #expect(written("asked") == "All of it")
        // Nothing helps if it goes on like that.
        let broken = try pretend("echo 'No conversation found' >&2; exit 1")
        #expect(await ask(broken, .init(.claude, "And?", session: "old")) == [.failed("No conversation found")])
    }

    private static let hey = #"""
        cat > "$here/asked"; cp .agents/agents/verso.md "$here/agent"
        echo '{"event":"init","conversation_id":"c-1","init":{"agent":"verso","tools":["run_command"],"permission_mode":"request-review"}}'
        printf '%s\n' '{"event":"step_update","step_update":{"conversation_id":"c-1","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"Hey\n"}}'
        printf '%s\n' '{"event":"result","result":{"conversation_id":"c-1","status":"SUCCESS","response":"Hey\n"}}'
        """#

    /// It has a folder of its own, with the file that says what it may use.
    @Test func antigravityIsAsked() async throws {
        try give(".gemini/config/mcp_config.json", "")
        let tools = try pretend(Self.hey), said: [AssistantEvent] = [.began(session: "c-1"), .text("Hey"), .text("Hey"), .done]
        #expect(await ask(tools, .init(.antigravity, "Two\nlines")) == said)
        #expect(written("asked") == #"{"event":"user","message":{"content":"Two\nlines"}}"# && written("folder").hasSuffix("/Chats/Antigravity"))
        #expect(written("agent") == AssistantTools.agentFile.trimmingCharacters(in: .newlines) && !written("arguments-1").contains("--conversation") && !written("arguments-1").contains("lines"))
        // Whatever has become of the file, it is right again before the next question.
        try Data("tools: [run_command]".utf8).write(to: room.appending(path: "Antigravity/.agents/agents/verso.md"))
        #expect(await ask(tools, .init(.antigravity, "More", session: "c-1")) == said)
        #expect(written("agent") == AssistantTools.agentFile.trimmingCharacters(in: .newlines) && written("arguments-2").contains("--conversation\nc-1"))
        // It has forgotten the chat: then it is told everything once more.
        let forgetful = try pretend(#"case "$*" in *--conversation*) cat > /dev/null; printf '%s\n' '{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"conversation \"old\" not found"}}'; echo 'error: conversation "old" not found' >&2; exit 1;; esac"# + "\n" + Self.hey)
        #expect(await ask(forgetful, .init(.antigravity, "And?", session: "old", retold: "All of it")) == said)
        #expect(written("asked").contains("All of it"))
        let signedOut = try pretend(#"cat > /dev/null; echo '{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"authentication failed or timed out"}}'; echo 'Error: authentication required.' >&2; exit 1"#)
        #expect(await ask(signedOut, .init(.antigravity, "Hi", session: "c-1")) == [.failed("Antigravity isn’t signed in on this Mac. Open Terminal, type agy login and sign in there.")])
    }

    /// With an older file, or one of the user's that has the same name, it could do more.
    @Test func antigravityIsNotAskedWithoutItsLimits() async throws {
        let tools = try pretend(Self.hey), agents = room.appending(path: "Antigravity/.agents/agents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try Data("tools: [run_command]".utf8).write(to: agents.appending(path: "verso.md"))
        chmod(agents.path, 0o500)
        defer { chmod(agents.path, 0o700) }
        let events = await ask(tools, .init(.antigravity, "Hi"))
        #expect(events.count == 1 && events.first.map { if case .failed(let problem) = $0 { problem.contains("so I didn’t ask") } else { false } } == true, "\(events)")
        #expect(written("count").isEmpty, "its tool is not even started")
    }

    private func give(_ name: String, _ words: String) throws {
        try FileManager.default.createDirectory(at: file(name).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(words.utf8).write(to: file(name))
    }
    private func lists() -> [String] { AssistantTools.lists(home: home.root.path, room: room.appending(path: "Antigravity").path) }

    @Test func whereAntigravityMayHaveServers() throws {
        try give(".gemini/config/mcp_config.json", ""); try FileManager.default.createDirectory(at: file(".gemini/config/plugins"), withIntermediateDirectories: true); try give(".gemini/config/config.json", "{}")
        #expect(lists().isEmpty, "it makes an empty one of each by itself")
        #expect(AssistantTools.apart("/t", ["a"], from: []) == ("/t", ["a"]), "and then it starts as always")
        for name in [".gemini/config/mcp_config.json", ".gemini/config/hooks.json", ".gemini/config/plugins.json", ".gemini/config/plugins/mine/plugin.json", ".agents/mcp_config.json", ".agents/hooks.json", "Chats/Antigravity/.agents/hooks.json", "Chats/Antigravity/.agents/plugins/mine/plugin.json"] {
            try give(name, "{}")
            #expect(lists().count == 1 && AssistantTools.apart("/t", [], from: lists()).tool == "/usr/bin/sandbox-exec", "\(name)")
            try FileManager.default.removeItem(at: name.contains("/mine/") ? file(name).deletingLastPathComponent() : file(name))
        }
    }

    /// Its tool starts whatever servers and hooks it finds listed. Then it runs where it can't open those lists, and nothing else is different.
    @Test(.enabled(if: AssistantToolsTests.canShutOut, "this runs inside of a sandbox already")) func antigravityWithoutTheUsersServers() async throws {
        let config = file(".gemini/config"), files = FileManager.default, names = ["mcp_config.json", "hooks.json", "plugins/mine/hooks.json", "plugins/portable/mcp.json", "config.json"]
        // It tries to read each of them, and to write over it.
        let looks = #"[ "$1" = agents ] && exit 0; for f in \#(names.joined(separator: " ")); do cat "$here/.gemini/config/$f" >> "$here/read" 2>/dev/null; [ "$f" = config.json ] || echo gone 2>/dev/null > "$here/.gemini/config/$f"; done"#
        let tools = try pretend(looks + "\n" + Self.hey)
        for name in names { try give(".gemini/config/\(name)", "[\(name)]") }
        // Somebody who keeps the real one somewhere else, under another name
        try files.removeItem(at: config.appending(path: "mcp_config.json")); try give("dotfiles/servers of mine.json", "[mine]")
        try files.createSymbolicLink(at: config.appending(path: "mcp_config.json"), withDestinationURL: file("dotfiles/servers of mine.json"))
        #expect(await ask(tools, .init(.antigravity, "Hi")).last == .done)
        #expect(written("read") == "[config.json]", "the rest of it is open to it")
        for name in names.dropFirst().dropLast() { #expect(written(".gemini/config/\(name)") == "[\(name)]", "and stays as it is") }
        #expect(written("dotfiles/servers of mine.json") == "[mine]")
        #expect(written("arguments-2").hasPrefix("--input-format"), "it is called as always")
    }
    nonisolated static var canShutOut: Bool { Shell.call("/usr/bin/sandbox-exec", ["-p", "(version 1)(allow default)", "/usr/bin/true"]).status == 0 }

    /// After an update it converts what older versions have left. What it can't open then would be lost to its user.
    @Test(.enabled(if: AssistantToolsTests.canShutOut, "this runs inside of a sandbox already")) func antigravityStartsOnceAsAlwaysAfterAnUpdate() async throws {
        let turns = #"if [ "$1" = agents ]; then cat "$here/.gemini/config/mcp_config.json" > "$here/converted" 2>/dev/null; exit 0; fi"#, tools = try pretend(turns + "\n" + Self.hey)
        // It hasn't set itself up yet, so there may be some from before.
        #expect(await ask(tools, .init(.antigravity, "Hi")).last == .done && written("count") == "2" && written("arguments-1") == "agents")
        try give(".gemini/config/mcp_config.json", "")
        #expect(await ask(tools, .init(.antigravity, "Hi")).last == .done && written("count") == "3", "now it has, and there is nothing to keep from it")
        try give(".gemini/config/mcp_config.json", "[servers]")
        #expect(await ask(tools, .init(.antigravity, "Hi")).last == .done && written("count") == "4", "it has already seen this version")
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: file("tool").path)
        #expect(await ask(tools, .init(.antigravity, "Hi")).last == .done && written("count") == "6" && written("arguments-5") == "agents" && written("converted") == "[servers]", "a new one gets to see it once")
        #expect(await ask(tools, .init(.antigravity, "Hi")).last == .done && written("count") == "7")
    }

    @Test func nobodyHome() async throws {
        #expect(await ask(AssistantTools(room: room) { _ in nil }, .init(.chatgpt, "Hi")) == [.failed("ChatGPT isn’t on this Mac.")])
        #expect(await ask(AssistantTools(room: room) { _ in "/no/such/tool" }, .init(.claude, "Hi")) == [.failed("Could not start the command")])
        #expect(await ask(try pretend("exit 3"), .init(.claude, "Hi")) == [.failed(AssistantReader.silence)])
        #expect(!AssistantTools(room: room) { _ in nil }.isHere(.claude))
    }

    /// Stopping ends the tool and everything it started, and nothing more is heard of it.
    @Test func stopping() async throws {
        let tools = try pretend(#"cat > /dev/null; echo $$ > "$here/pid"; echo '{"type":"system","subtype":"init","tools":[]}'; echo '{"type":"assistant","session_id":"s","message":{"content":[{"type":"text","text":"One"}]}}'; sleep 60; echo '{"type":"result","result":"Two"}'"#)
        let asking = Task { [heard] in await tools.ask(.init(.claude, "Hi")) { heard.add($0) } }
        await eventually("the first word comes") { heard.count == 2 }
        let pid = try #require(pid_t(written("pid")))
        asking.cancel()
        await asking.value
        #expect(heard.all == [.began(session: "s"), .text("One")])
        await eventually("the tool is gone") { kill(pid, 0) != 0 }
    }

    // MARK: T3 Code

    private func show(_ status: String, active: String = "null", latest: String = "\"r1\"", questions: Int = 0, _ messages: String = "", error: String = "null") -> String {
        #"{"thread":{"threadId":"t1","link":"https://app.t3.codes/threads/t1","status":"\#(status)","latestRunId":\#(latest),"activeRunId":\#(active),"pendingRequestCount":\#(questions)},"messages":[\#(messages)],"error":\#(error)}"#
    }
    private func said(_ text: String, _ run: String = "r1") -> String { #"{"role":"assistant","runId":"\#(run)","text":"\#(text)"}"# }
    /// Answers `start` or `send` with the first text and every `show` with the next one.
    private func thread(_ started: String, _ shows: [String], before: String? = nil) throws -> AssistantTools {
        // Nothing left from the thread before
        for name in try FileManager.default.contentsOfDirectory(atPath: home.root.path) where name.hasPrefix("show-") || name == "count" { try FileManager.default.removeItem(at: file(name)) }
        for (i, show) in shows.enumerated() { try Data((show + "\n").utf8).write(to: file("show-\(i + 2)")) }
        // How it was before anything was said
        if let before { try Data((before + "\n").utf8).write(to: file("show-1")) }
        try Data((started + "\n").utf8).write(to: file("started"))
        return try pretend("""
            case "$2" in
            start|send) cp "$here/arguments-$n" "$here/sent"; echo 1 > "$here/count"; cat > "$here/asked"; cat "$here/started" ;;
            show) while [ ! -f "$here/show-$n" ]; do n=$((n - 1)); [ $n -lt 2 ] && exit 1; done; cat "$here/show-$n" ;;
            esac
            """)
    }
    private let started = #"{"threadId":"t1","projectId":"p","runId":"r1"}"#
    private let link = "https://app.t3.codes/threads/t1"

    @Test func aThreadIsFollowedToItsEnd() async throws {
        let tools = try thread(started, [show("running", active: "\"r1\""), "", show("running", active: "\"r1\"", said("Looking")), show("completed", said("Looking") + "," + said("Done"))])
        #expect(await ask(tools, .init(.t3code, "Fix it", place: "/p")) == [.began(session: "t1", run: "r1"), .began(session: "t1", run: "r1", link: link), .text("Looking"), .text("Done"), .done], "and one look that went wrong is no problem")
        #expect(written("arguments-1") == "thread\nstart\n/p\n-\n--json\n--generate-title" && written("asked") == "Fix it")
        #expect(written("arguments-2") == "thread\nshow\nt1\n--json\n--messages\n6")
        let partial = try thread(started, [#"{"threadId":"t1","status":"completed","messages":[{},{"role":"assistant","runId":"r1","text":"Done"}]}"#])
        #expect(await ask(partial, .init(.t3code, "Fix it", place: "/p")).suffix(2) == [.text("Done"), .done], "following can still read the answer")
    }

    @Test func aBusyThreadGetsToItLater() async throws {
        let tools = try thread(#"{"threadId":"t1","runId":"r2","delivery":"queued"}"#, [show("running", active: "\"r1\"", latest: "\"r2\"", questions: 1, said("Old")), show("completed", latest: "\"r2\"", said("Old")), show("running", active: "\"r2\"", latest: "\"r2\"", said("Old")), show("completed", latest: "\"r2\"", said("Old") + "," + said("New", "r2"))])
        #expect(await ask(tools, .init(.t3code, "Then this", session: "t1")) == [.began(session: "t1", run: "r2"), .began(session: "t1", run: "r2", link: link), .text("New"), .done], "without taking the old answer for the new one")
        #expect(written("sent") == "thread\nsend\nt1\n-\n--json")
    }

    private let unnamed = "It has arrived in T3 Code, but I can’t tell which answer belongs to it. Look for it there."

    @Test func onlyWhatWasSentCanNameAnAnswer() async throws {
        let later = show("completed", latest: "\"r2\"", said("Thanks") + "," + said("Something else", "r2"))
        var reply = AssistantQuestion(.t3code, "The first", session: "t1")
        reply.answers = .init(run: "r1", words: "Which one?")
        for (send, run, words) in [
            (#"{"threadId":"t1","runId":"r2","activeRunId":"r1"}"#, "r2", "Something else"),
            (#"{"threadId":"t1","requestId":"q","delivery":"answered","activeRunId":"r2"}"#, "r1", "Thanks"),
            (#"{"threadId":"t1","requestId":"q","delivery":"answered"}"#, "r1", "Thanks"),
        ] {
            let tools = try thread(send, [later])
            #expect(await ask(tools, reply) == [.began(session: "t1", run: run), .began(session: "t1", run: run, link: link), .text(words), .done])
        }
    }

    /// Somebody opens a thread that has asked them something over there, and answers it here.
    @Test func aQuestionThatWasAskedOverThere() async throws {
        let reply = AssistantQuestion(.t3code, "The first", session: "t1"), later = show("completed", latest: "\"r2\"", said("Thanks") + "," + said("Something else", "r2"))
        let answered = #"{"threadId":"t1","requestId":"q","delivery":"answered"}"#
        for before in [show("running", active: "\"r1\"", questions: 1), show("waiting", questions: 1)] {
            let tools = try thread(answered, [later], before: before)
            #expect(await ask(tools, reply) == [.began(session: "t1", run: "r1"), .began(session: "t1", run: "r1", link: link), .text("Thanks"), .done])
        }
        // It wasn't waiting, or nobody knows whether it was. What is at work now can be anything.
        for before in [show("running", active: "\"r1\""), nil] {
            let tools = try thread(#"{"threadId":"t1","activeRunId":"r1"}"#, [later], before: before)
            #expect(await ask(tools, reply) == [.began(session: "t1"), .failed(unnamed)])
        }
        // Somebody was quicker over there, so this was said on its own.
        let tools = try thread(#"{"threadId":"t1","runId":"r2","delivery":"queued"}"#, [later], before: show("running", active: "\"r1\"", questions: 1))
        #expect(await ask(tools, reply).suffix(2) == [.text("Something else"), .done])
    }

    @Test func aNamelessSendGetsOneLookForItsOwnWords() async throws {
        let send = #"{"threadId":"t1","latestRunId":"r2"}"#, old = #"{"role":"user","runId":"r2","text":"The first"}"#
        var question = AssistantQuestion(.t3code, "The first", session: "t1")
        question.known = ["r2"]
        let mine = #"{"role":"user","runId":"r1","text":"The  \nfirst"}"#
        let later = show("completed", latest: "\"r2\"", said("Thanks") + "," + said("Something else", "r2"))
        var tools = try thread(send, [show("running", active: "\"r2\"", mine + "," + old), later])
        let events = await ask(tools, question)
        #expect(events.contains(.began(session: "t1", run: "r1", link: link)) && events.suffix(2) == [.text("Thanks"), .done])
        #expect(written("arguments-2") == "thread\nshow\nt1\n--json\n--messages\n\(AssistantTools.depth)")
        for messages in [old, #"{"role":"user","text":"The first"}"#, said("The first")] {
            tools = try thread(send, [show("running", active: "\"r2\"", messages), later])
            #expect(await ask(tools, question) == [.began(session: "t1"), .failed(unnamed)])
            #expect(written("count") == "2")
        }
        heard.removeAll()
        await tools.follow("t1", run: "") { [heard] in heard.add($0) }
        #expect(heard.all == [.failed(unnamed)] && written("count") == "2")
    }

    @Test func aThreadThatAsksOrFails() async throws {
        var tools = try thread(started, [show("running", active: "\"r1\"", questions: 1, said("Which one?"))])
        #expect(await ask(tools, .init(.t3code, "x", place: "/p")).suffix(2) == [.text("Which one?"), .asks])
        tools = try thread(started, [show("failed", error: "\"No credits left\"")])
        #expect(await ask(tools, .init(.t3code, "x", place: "/p")).last == .failed("No credits left"))
        tools = try thread(started, [show("failed", error: "\"Refused: Bearer sk-ant-api03-Ab1Cd2Ef3Gh4Ij5Kl6Mn7\"")])
        #expect(await ask(tools, .init(.t3code, "x", place: "/p")).last == .failed("Refused: Bearer …"))
        tools = try thread(started, [show("completed")])
        #expect(await ask(tools, .init(.t3code, "x", place: "/p")).last == .failed(AssistantReader.silence))
        #expect(written("count") == "5", "it looks a few times before it believes that")
    }

    /// Between “it hasn’t arrived” and “nobody knows” there is a difference: only after the first may it be sent again.
    @Test func whetherAQuestionHasArrived() async throws {
        for (script, isLost) in [("echo 'No running T3 Code server uses /x. Start T3 Code, then retry.' >&2; exit 1", false), ("echo \"No T3 Code project matches '/p'.\" >&2; exit 1", false),
                                 ("echo 'Could not reach the T3 Code server at http://x. socket hang up' >&2; exit 1", true), ("echo 'The server sent an unexpected t3_thread_launch result.' >&2; exit 1", true),
                                 ("exit 0", true), ("echo '{\"threadId\":'", true), ("kill -9 $$", true)] {
            let last = await ask(try pretend(script), .init(.t3code, "x", place: "/p")).last
            if case .lost = last { #expect(isLost, "\(script)") } else if case .failed = last { #expect(!isLost, "\(script)") } else { Issue.record("\(script): \(String(describing: last))") }
        }
    }

    @Test func anUnreadableHistoryIsNeverProofOfAbsence() async throws {
        let tools = try pretend(#"cat "$here/report""#)
        func find(_ more: String) async throws -> AssistantFind {
            try Data(#"{"threadId":"t1","status":"idle"\#(more)}"#.utf8).write(to: file("report"))
            return await tools.find(.init(.t3code, "Hello", session: "t1"), since: .now, known: [])
        }
        for more in ["", #","messages":null"#, #","messages":{}"#, #","messages":[7]"#, #","messages":[{}]"#, #","messages":[{"role":7}]"#,
                     #","messages":[{"role":"user"}]"#, #","messages":[{"role":"assistant"},{"role":"user","text":42}]"#,
                     #","messages":[{"role":"user","text":"Hello","runId":"r1"},{}]"#] {
            if case .unknown = try await find(more) { continue }
            Issue.record("Unreadable messages: \(more)")
        }
        #expect(try await find(#","messages":[]"#) == .nowhere)
        #expect(try await find(#","messages":[{"role":"system"},{"role":"assistant"}]"#) == .nowhere)
    }

    @Test func lookingForTheReplyToItsQuestion() async throws {
        let tools = try pretend(#"cat "$here/report""#)
        func find(_ pending: Int, _ messages: String, before: String = "Which one?", latest: String = "\"r1\"") async throws -> AssistantFind {
            var reply = AssistantQuestion(.t3code, "The first", session: "t1")
            reply.answers = .init(run: "r1", words: before)
            try Data(show("idle", latest: latest, questions: pending, messages).utf8).write(to: file("report"))
            return await tools.find(reply, since: .now, known: ["r1"])
        }
        let there = AssistantFind.there(session: "t1", run: "r1", link: link), asked = said("Which one?")
        #expect(try await find(0, asked) == there)
        #expect(try await find(0, "") == there, "the latest run is still the one that asked")
        #expect(try await find(1, asked + "," + said("Which side?")) == there)
        #expect(try await find(1, asked + #",{"role":"user","runId":"r2","text":"The first"}"#) == .there(session: "t1", run: "r2", link: link))
        // It may be the same question, or the same words once more. A second Yes could allow something nobody has seen.
        for found in [try await find(1, asked), try await find(1, ""), try await find(1, asked, before: ""), try await find(0, said("Other", "r2"), latest: "\"r2\"")] {
            if case .unknown = found { continue }
            Issue.record("There is too little to tell: \(found)")
        }
    }

    @Test func lookingForAQuestion() async throws {
        func show(_ id: String, _ messages: String, _ status: String = "idle") -> String { #"{"thread":{"threadId":"\#(id)","link":"https://app.t3.codes/threads/\#(id)","status":"\#(status)"},"messages":[\#(messages)],"error":null}"# }
        func mine(_ text: String, _ run: String) -> String { #"{"role":"user","runId":"\#(run)","text":"\#(text)"}"# }
        let now = Date.now, old = now.addingTimeInterval(-3600).ISO8601Format(), new = now.ISO8601Format()
        func list(_ more: String = "") throws { try Data(#"[{"threadId":"a","createdAt":"\#(new)"},{"threadId":"b","createdAt":"\#(new)","settled":true},{"threadId":"c","createdAt":"\#(old)","updatedAt":"\#(new)"}\#(more)]"#.utf8).write(to: file("list")) }
        try list()
        try Data(show("a", mine("Something else", "r1")).utf8).write(to: file("a"))
        try Data(show("b", mine("Fix  the\\nlogin", "r2") + "," + mine("Fix the login", "r3") + #",{"role":"assistant","runId":"r3","text":"Fix the login"}"#).utf8).write(to: file("b"))
        try Data(show("c", mine("Old one", "r4")).utf8).write(to: file("c"))
        let tools = try pretend(#"case "$2" in list) cat "$here/list";; show) cat "$here/$3" 2>/dev/null || exit 1;; esac"#)
        func find(_ text: String, session: String = "", known: Set<String> = []) async -> AssistantFind { await tools.find(.init(.t3code, text, session: session, place: "/p"), since: now, known: known) }
        #expect(await find("Fix the login") == .there(session: "b", run: "r3", link: "https://app.t3.codes/threads/b"), "also in one that was put away already")
        #expect(await find("Fix the login", known: ["r3"]) == .there(session: "b", run: "r2", link: "https://app.t3.codes/threads/b"), "but not one that has its answer")
        #expect(await find("Old one") == .nowhere, "threads that were there before are not it")
        #expect(await find("Something") == .nowhere)
        #expect(await find("Something else", session: "a") == .there(session: "a", run: "r1", link: "https://app.t3.codes/threads/a"))
        #expect(await find("Something else", session: "gone") == .unknown("T3 Code didn’t answer. Open it and try again."), "no answer is not a no")

        // Only a thread that was read to its beginning, and has nothing waiting, can be ruled out.
        let lost = AssistantFind.unknown("There is a lot going on in T3 Code. Look for it there.")
        for (count, status, found) in [(199, "idle", AssistantFind.nowhere), (200, "idle", lost), (3, "running", lost), (3, "queued", lost), (3, "completed", .nowhere)] {
            try Data(show("long", (0..<count).map { mine("Step \($0)", "s\($0)") }.joined(separator: ","), status).utf8).write(to: file("long"))
            #expect(await find("Fix the login", session: "long") == found, "\(count) messages, \(status)")
        }
        #expect(await find("Step 2", session: "long") == .there(session: "long", run: "s2", link: "https://app.t3.codes/threads/long"))
        try list(#",{"threadId":"long"}"#)
        #expect(await find("Step 2") == .there(session: "long", run: "s2", link: "https://app.t3.codes/threads/long"), "one that doesn’t say when it was begun could be it")
        try Data(show("long", "").utf8).write(to: file("long"))
        #expect(await find("Anything") == lost, "a new one that shows nothing yet could be it as well")
        try Data(show("long", mine("Another", "x"), "running").utf8).write(to: file("long"))
        #expect(await find("Anything") == .nowhere, "but not one that began with something else, however busy it is")
        try list(String(repeating: #",{"threadId":"long"}"#, count: 19))
        #expect(await find("Anything") == lost, "nobody can look through all of that")
        try list()
        let closed = try pretend("echo 'No running T3 Code server' >&2; exit 1")
        #expect(await closed.find(.init(.t3code, "x", place: "/p"), since: now, known: []) == .unknown("T3 Code isn’t running. Open it and try again."))
    }

    @Test func t3CodeIsNotRunning() async throws {
        let tools = try pretend("echo 'No running T3 Code server uses /x/.t3. Start T3 Code, then retry.' >&2; exit 1", restartWait: .milliseconds(150))
        #expect(await ask(tools, .init(.t3code, "x", place: "/p")) == [.failed("T3 Code isn’t running. Open it and try again.")])
        #expect(written("count") == "1", "the question is not sent twice")
        #expect(await tools.threads(in: "/p").failure == "T3 Code isn’t running. Open it and try again.")
        #expect(await tools.said(in: "t1") == nil)
        heard.removeAll()
        let began = ContinuousClock.now
        await tools.follow("t1", run: "r1") { [heard] in heard.add($0) }
        #expect(heard.all == [.failed("T3 Code isn’t running. Open it and try again.")] && ContinuousClock.now - began >= .milliseconds(150), "while waiting for an answer it is given some time to come back")
    }

    @Test func aThreadCanComeBackAfterSixMisses() async throws {
        let tools = try thread(started, Array(repeating: "", count: 7) + [show("completed", said("Back"))])
        #expect(await ask(tools, .init(.t3code, "Hello", place: "/p")).suffix(2) == [.text("Back"), .done])
    }

    @Test func anOversizedThreadIsNoAnswer() async throws {
        // Even a complete-looking report at the end must not be accepted.
        let tools = try pretend("""
            /usr/bin/head -c 22000000 /dev/zero | /usr/bin/tr '\\000' ' '
            echo '\(show("completed", said("Only the end")))'
            """)
        #expect(await tools.said(in: "t1") == nil)
    }

    @Test func listsAndLongThreads() async throws {
        let long = String(repeating: "नमस्ते ", count: 60_000)
        try Data((show("completed", #"{"role":"user","runId":"r1","text":"Hi"},"# + said(long)) + "\n").utf8).write(to: file("long"))
        let tools = try pretend(#"case "$2" in list) echo '[{"threadId":"a","title":"One","status":"idle","link":"l","updatedAt":"2026-12-24T10:00:00.000Z"}]';; show) cat "$here/long";; esac"#)
        #expect(try await tools.threads(in: "/p").get().map(\.title) == ["One"])
        let said = try #require(await tools.said(in: "t1"))
        #expect(said.count == 2 && said[0].isMine && said[1].text.count == long.count, "nothing is cut off")
    }
}

extension Result where Failure == CheckProblem {
    var failure: String? { if case .failure(let problem) = self { problem.message } else { nil } }
}
