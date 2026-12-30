import Foundation
import Synchronization
import Testing
@testable import VersoCore

/// Everything in here is made up, and lies in a folder of its own. The real ones are never read.
@Suite("Sessions that are there already")
final class SessionTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "verso-sessions-\(UUID())", directoryHint: .isDirectory)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var claude: URL { root.appending(path: "claude") }
    private var codex: URL { root.appending(path: "codex") }
    private var files: SessionFiles { SessionFiles(claude: claude, codex: codex, room: root.appending(path: "Chats")) }

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    private func look() -> [AssistantSession] { files.look(now: now).sessions }
    private func stamp(_ ago: TimeInterval) -> String { now.addingTimeInterval(-ago).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    private func json(_ line: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: line)) ?? Data(), as: UTF8.self) }

    private func write(_ text: String, to file: URL, ago: TimeInterval) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-ago)], ofItemAtPath: file.path)
    }

    /// One line by the user, as Claude Code writes it.
    private func user(_ text: Any, in folder: String = "/Users/anna/shop", ago: TimeInterval = 60, by program: String = "cli", _ more: [String: Any] = [:]) -> String {
        json(["type": "user", "isSidechain": false, "message": ["role": "user", "content": text], "cwd": folder, "entrypoint": program, "timestamp": stamp(ago)].merging(more) { $1 })
    }
    private func answer(_ text: String = "Sure", ago: TimeInterval = 60, by program: String = "cli", toHelper: Bool = false) -> String {
        json(["type": "assistant", "isSidechain": toHelper, "message": ["role": "assistant", "content": [["type": "text", "text": text]]], "cwd": "/Users/anna/shop", "entrypoint": program, "timestamp": stamp(ago)])
    }
    @discardableResult
    private func addClaude(_ lines: [String], id: String = UUID().uuidString.lowercased(), project: String = "-Users-anna-shop", ago: TimeInterval = 60, end: String = "\n") throws -> String {
        try write(lines.joined(separator: "\n") + end, to: claude.appending(path: "projects/\(project)/\(id).jsonl"), ago: ago)
        return id
    }
    @discardableResult
    private func addCodex(_ lines: [String], id: String = UUID().uuidString.lowercased(), about more: [String: Any] = [:], ago: TimeInterval = 60) throws -> String {
        let begin = json(["type": "session_meta", "timestamp": stamp(ago), "payload": ["id": id, "cwd": "/Users/anna/garden", "originator": "Codex Desktop", "source": "vscode", "thread_source": "user", "base_instructions": ["text": String(repeating: "Be kind. ", count: 3000)]].merging(more) { $1 }])
        try write(([begin] + lines).joined(separator: "\n") + "\n", to: codex.appending(path: "sessions/2027/01/15/rollout-2027-01-15T08-00-00-\(id).jsonl"), ago: ago)
        return id
    }
    private func typed(_ parts: String..., ago: TimeInterval = 60) -> String {
        json(["type": "response_item", "timestamp": stamp(ago), "payload": ["type": "message", "role": "user", "content": parts.map { ["type": "input_text", "text": $0] }]])
    }

    // MARK: Claude Code

    @Test func aTitleOfTheToolComesFirst() throws {
        let id = try addClaude([user("please fix the login"), json(["type": "custom-title", "customTitle": "Old name"]), answer(), json(["type": "ai-title", "aiTitle": "Made up by the tool"]), json(["type": "custom-title", "customTitle": "Login"])])
        #expect(look() == [AssistantSession(.claude, id, title: "Login", folder: "/Users/anna/shop", date: now.addingTimeInterval(-60))])
    }

    @Test func otherwiseTheFirstWords() throws {
        try addClaude([json(["type": "summary", "summary": "Paint the shed"]), user("what colour?"), answer()], ago: 1)
        try addClaude([user("<command-message>clear</command-message><command-name>/clear</command-name><command-args></command-args>"), user("Caveat", ago: 60, ["isMeta": true]),
                       user("<system-reminder>\nBe careful\n</system-reminder>\n  Plant\n the <b>roses</b> <pasted_content id=\"1\">1000 lines</pasted_content> [Image #1] now"), answer()], ago: 2)
        try addClaude([user("<command-name>/review</command-name><command-args>the gate</command-args>"), answer()], ago: 3)
        try addClaude([user([["type": "image", "source": ["data": "AAAA"]], ["type": "text", "text": "What is this?"]]), answer()], ago: 4)
        #expect(Set(look().map(\.title)) == ["Paint the shed", "Plant the <b>roses</b> now", "/review the gate", "What is this?"], "\(look().map(\.title))")
    }

    /// The date of a file moves when it is copied or tidied. What counts is when something was said.
    @Test func theLatestIsFirst() throws {
        try addClaude([user("one", ago: 5000), answer(ago: 4000)], ago: 10)
        try addClaude([user("two", ago: 900), answer(ago: 800)], ago: 700)
        try addCodex([typed("three", ago: 2000)], ago: 100)
        #expect(look().map(\.title) == ["two", "three", "one"])
        #expect(look().map(\.date) == [800, 2000, 4000].map { now.addingTimeInterval(-$0) })
    }

    @Test func onlyWhatAPersonBegan() throws {
        try addClaude([user("told by another", ["isSidechain": true]), answer()])
        try addClaude([user("not a session", ["origin": ["kind": "task-notification"]]), answer()])
        try addClaude([user([["type": "tool_result", "content": "42"]]), answer()])
        try addClaude([answer()])
        try addClaude([user("run by a script", by: "sdk-cli"), answer(by: "sdk-cli")])
        for room in [root.path + "/Chats", root.path + "/Chats/Antigravity", "/private" + root.path + "/Chats"] { try addClaude([user("Verso asked", in: room)], project: SessionFiles.filed(room)) }
        try addClaude([user("a helper")], id: "agent-a1b2c3")
        try write(user("a helper, further in") + "\n", to: claude.appending(path: "projects/-Users-anna-shop/\(UUID())/subagents/\(UUID()).jsonl"), ago: 5)
        try write(user("nowhere") + "\n", to: claude.appending(path: "projects/\(UUID()).jsonl"), ago: 5)
        #expect(look().isEmpty, "\(look().map(\.title))")
    }

    /// Opened and closed again, or used for a command: nobody has asked anything.
    @Test func nothingWasAsked() throws {
        func slash(_ name: String, _ more: String = "") -> String { "<command-name>/\(name)</command-name>\n<command-message>\(name)</command-message>\n<command-args>\(more)</command-args>" }
        for text in [slash("exit"), slash("clear"), slash("model", "opus"), "/exit", "/clear", "<bash-input>ls</bash-input>", "[Request interrupted by user]", "[Request interrupted by user for tool use]"] { try addClaude([user(text)]) }
        try addClaude([user(slash("exit")), json(["type": "last-prompt", "lastPrompt": "/exit"])])
        try addClaude([user("<bash-input>ls</bash-input>"), user("<bash-stdout>a</bash-stdout>"), json(["type": "last-prompt", "lastPrompt": "! ls"])])
        #expect(look().isEmpty, "\(look().map(\.title))")
        try addClaude([user("[Request interrupted by user]"), user("<bash-input>ls</bash-input>"), user("Go on with the fence"), answer()])
        try addClaude([user(slash("tidy-up")), answer()])
        try addClaude([user([["type": "image", "source": ["data": "AAAA"]]]), answer()])
        #expect(Set(look().map(\.title)) == ["Go on with the fence", "/tidy-up", SessionFiles.untitled], "\(look().map(\.title))")
    }

    /// Whatever somebody typed is a question, however it looks. Only the known commands of the tool, `!` and interruptions are not.
    @Test func whateverIsTypedCounts() throws {
        let report = "<bug-report>\nThe pond leaks\non the left\n</bug-report>"
        let typed = [
            report: SessionFiles.untitled, "!important is ignored in my css": "!important is ignored in my css", "<fix-this>now</fix-this>": "<fix-this>now</fix-this>",
            "<command-name>/water</command-name>\n<command-args>the roses</command-args>": "/water the roses", "<pasted_content id=\"1\">\nlong\n</pasted_content>": SessionFiles.untitled, "[Pasted text #1 +9 lines]": SessionFiles.untitled,
        ]
        for text in typed.keys { try addClaude([user(text), answer()]) }
        #expect(look().map(\.title).sorted() == typed.values.sorted(), "\(look().map(\.title))")
        // The same in Codex, which puts things in front of a question that nobody has typed
        try addCodex([self.typed("<recommended_plugins>\nHere is a list of tools you may use.\n</recommended_plugins>"), self.typed(report), self.typed("mow the lawn")])
        #expect(look().filter { $0.assistant == .chatgpt }.map(\.title) == ["mow the lawn"])
    }

    @Test func whatIsInsideOfTagsStaysThere() throws {
        try addClaude([user("<api-key>\nsk-made-up-0123456789\n</api-key>"), answer(), user("Try it now"), answer()])
        try addClaude([user("<api-key>\nsk-made-up-9876543210\n</api-key>"), answer()])
        #expect(Set(look().map(\.title)) == ["Try it now", SessionFiles.untitled], "\(look().map(\.title))")
    }

    @Test func aKeyInTagsOnOneLineIsNoTitle() throws {
        let key = "sk4made9up7Q2x8Lm3Np5Rt6"
        for text in ["<api-key>\(key)</api-key>", "<api-key>\(key)", "<key>\(key)</key>"] {
            try addClaude([user(text), answer()])
            try addClaude([user("<api-key>\n\(key)\n</api-key>"), answer(), json(["type": "last-prompt", "lastPrompt": text])])
        }
        #expect(look().map(\.title) == Array(repeating: SessionFiles.untitled, count: 6), "\(look().map(\.title))")
    }

    @Test func codexWithoutWordsForATitle() throws {
        for text in ["<bug-report>\nThe pond leaks\n</bug-report>", "[Image #1]"] { try addCodex([typed(text), json(["type": "event_msg", "payload": ["type": "user_message", "message": text]])]) }
        // Only a tool has put something there.
        try addCodex([typed("<recommended_plugins>\nHere is a list.\n</recommended_plugins>")])
        #expect(look().map(\.title) == [SessionFiles.untitled, SessionFiles.untitled], "\(look().map(\.title))")
    }

    @Test func wordsAroundACommandCount() throws {
        try addClaude([user("why does <command-name>/clear</command-name> stand in my log?"), answer()])
        try addClaude([user("<command-message>review</command-message>\n<command-name>/review</command-name>\n<command-args>the gate squeaks</command-args>")])
        try addClaude([user("/etc"), answer()])
        try addClaude([user("<command-name>/model</command-name>\n<command-args>opus</command-args>")])
        #expect(look().map(\.title).sorted() == ["/etc", "/review the gate squeaks", "why does stand in my log?"], "\(look().map(\.title))")
    }

    @Test func twoLooksAtOneFolder() async throws {
        let tools = try t3("echo '[\(thread("t-1"))]'", folderLimit: .seconds(30)) { folder in Thread.sleep(forTimeInterval: 0.4); return [folder] }
        let first = Task { for await _ in tools.sessions(in: ["/shop"]) {} }
        try await Task.sleep(for: .milliseconds(100))
        first.cancel()
        let found = await last(tools, ["/shop"])
        #expect(found.silent.isEmpty && found.all.count == 1, "\(found)")
    }

    /// A slip, or a command of the tool that Verso doesn't know, and nothing came of it.
    @Test func aCommandCountsWithAnAnswer() throws {
        for name in ["voice", "exot", "tidy-up"] {
            try addClaude([user("<command-name>/\(name)</command-name>\n<command-args></command-args>")])
            try addClaude([user("/\(name)"), json(["type": "last-prompt", "lastPrompt": "/\(name)"])])
        }
        // Only a helper has had an answer.
        try addClaude([user("<command-name>/clear</command-name>"), answer(toHelper: true), json(["type": "ai-title", "aiTitle": "By the tool"])])
        #expect(look().isEmpty, "\(look().map(\.title))")
    }

    /// With a title and an answer there was something, even if nobody can tell what was typed.
    @Test func oneWithATitleAndAnAnswerStays() throws {
        let clear = user("<command-name>/clear</command-name>")
        try addClaude([clear, answer(), json(["type": "custom-title", "customTitle": "By hand"])])
        try addClaude([clear, answer(), json(["type": "ai-title", "aiTitle": "By the tool"])])
        try addClaude([clear, json(["type": "custom-title", "customTitle": "Never used"])])
        try addClaude([clear, answer()])
        #expect(Set(look().map(\.title)) == ["By hand", "By the tool"], "\(look().map(\.title))")
    }

    @Test func whereItBegan() throws {
        // Filed under a name that none of them leads to
        try addClaude([user("a", in: "/Users/anna/shop"), json(["type": "relocated", "relocatedCwd": "/Users/anna/moved"]), user("b", in: "/Users/anna/shop/further/in")], project: "-somewhere-else")
        #expect(look().map(\.folder) == ["/Users/anna/shop"])
    }

    @Test func threadsBelongToT3Code() throws {
        try addClaude([user("a thread", by: "t3-code"), answer(by: "t3-code")])
        try addClaude([user("the next one", by: "t3-code"), answer(by: "t3-code")])
        try addCodex([typed("with Codex")], about: ["originator": "t3code_desktop"])
        // Begun there, and gone on with here
        try addClaude([user("moved", by: "t3-code"), answer(by: "cli")])
        let found = files.look(now: now)
        #expect(found.sessions.map(\.title) == ["moved"] && found.threadFolders == ["/Users/anna/shop", "/Users/anna/garden"], "\(found)")
    }

    @Test func aFolderThatMovedAlong() throws {
        // It is filed under the second one, so that is where it can be gone on with.
        try addClaude([user("hello", in: "/Users/anna/old.place"), json(["type": "relocated", "relocatedCwd": "/Users/anna/new place"]), answer()], project: "-Users-anna-new-place")
        #expect(look().map(\.folder) == ["/Users/anna/new place"])
        #expect(SessionFiles.filed("/Users/anna/süß.x_1") == "-Users-anna-s---x-1")
    }

    // MARK: Damage and size

    @Test func damagedFilesDoNoHarm() throws {
        for bad in ["", "\n\n", "{", "[]", "null", "7", "not json", #"{"type":7}"#, #"{"type":"user"}"#, #"{"type":"user","message":[]}"#, #"{"type":"user","message":{"content":{}}}"#, #"{"type":"custom-title","customTitle":5}"#, "\u{0}\u{0}", String(repeating: "[", count: 100_000)] {
            try addClaude([bad])
            try write(bad + "\n", to: codex.appending(path: "sessions/2027/01/15/\(UUID()).jsonl"), ago: 5)
        }
        try addCodex([], id: "../../etc")
        try Data([0xFF, 0xFE, 0x0A, 0x7B]).write(to: claude.appending(path: "projects/-Users-anna-shop/\(UUID()).jsonl"))
        try Data("{\n[1]\n{\"id\":\"x\"}".utf8).write(to: codex.appending(path: "session_index.jsonl"))
        #expect(look().isEmpty, "\(look())")
        // Still being written, between damaged lines, and with a date from nowhere
        try addClaude(["{\"type\":\"us", user("Still here", ["timestamp": "yesterday"]), #"{"type":"assistant","mess"#], ago: 30, end: "")
        try addClaude([user("Only one line", ["timestamp": "2999-01-01T00:00:00Z"])], ago: 40, end: "")
        #expect(look().map(\.title) == ["Only one line", "Still here"])
        #expect(look().map(\.date) == [now, now.addingTimeInterval(-30)], "never in the future")
    }

    @Test func aHugeFirstLine() throws {
        let picture = String(repeating: "A", count: 900_000)
        try addClaude([user([["type": "image", "source": ["data": picture]], ["type": "text", "text": "Behind a picture"]]), answer()], ago: 1)
        // So large that it isn't read, but the tool remembers what was asked last.
        try addClaude([user([["type": "image", "source": ["data": String(repeating: picture, count: 6)]], ["type": "text", "text": "Never seen"]]), answer(String(repeating: "x", count: 200_000)), answer(), json(["type": "last-prompt", "lastPrompt": "Asked last"])], ago: 2)
        try addCodex([typed("# AGENTS.md instructions for /Users/anna\n" + picture), typed("<environment_context>\n<cwd>/x</cwd>\n</environment_context>", "Behind the rules")], ago: 3)
        #expect(Set(look().map(\.title)) == ["Behind a picture", "Asked last", "Behind the rules"], "\(look().map(\.title))")
    }

    @Test func noLinkLeadsAway() throws {
        let away = root.appending(path: "away"), manager = FileManager.default
        try write(user("secret") + "\n", to: away.appending(path: "\(UUID()).jsonl"), ago: 5)
        try addClaude([user("mine")])
        let secret = try #require(manager.contentsOfDirectory(at: away, includingPropertiesForKeys: nil).first)
        try manager.createSymbolicLink(at: claude.appending(path: "projects/-away"), withDestinationURL: away)
        try manager.createSymbolicLink(at: claude.appending(path: "projects/-Users-anna-shop/\(UUID()).jsonl"), withDestinationURL: secret)
        #expect(look().map(\.title) == ["mine"])
    }

    @Test func eachOneOnceAndNotTooMany() throws {
        let id = try addClaude([user("newer", ago: 10)], ago: 10)
        try addClaude([user("older", ago: 500)], id: id, project: "-Users-anna-old", ago: 500)
        #expect(look().map(\.title) == ["newer"], "one that was copied")
        try addClaude([user("long ago", ago: 70 * 86_400)], ago: 5)
        try addClaude([user("longer ago", ago: 70 * 86_400)], ago: 70 * 86_400)
        #expect(look().count == 1, "nobody remembers those")
        for i in 0..<215 { try addClaude([user("number \(i)", ago: 1000 + Double(i))], ago: 1000 + Double(i)) }
        let all = look()
        #expect(all.count == AssistantSessions.most && all[1].title == "number 0" && all.last?.title == "number 198" && all.count(where: { $0.title == "newer" }) == 1, "\(all.count) \(all.last?.title ?? "")")
    }

    // MARK: Codex

    @Test func threadsOfCodex() throws {
        let named = try addCodex([typed("make a pond")], ago: 1), plain = try addCodex([typed("# AGENTS.md instructions for /x\nrules"), typed("# Files mentioned by the user:\n## a.txt\n## My request for Codex:\nmow the lawn")], ago: 2)
        try addCodex([typed("checked by a helper")], about: ["thread_source": "subagent", "source": ["subagent": ["other": "review"]]])
        try addCodex([typed("Verso or a script")], about: ["originator": "codex_exec", "source": "exec"])
        try addCodex([])
        try Data([json(["id": named, "thread_name": "Draft"]), json(["id": named, "thread_name": "The pond"]), "{"].joined(separator: "\n").utf8).write(to: codex.appending(path: "session_index.jsonl"))
        let all = look()
        #expect(Dictionary(uniqueKeysWithValues: all.map { ($0.session, $0.title) }) == [named: "The pond", plain: "mow the lawn"], "\(all)")
        #expect(all.allSatisfy { $0.assistant == .chatgpt && $0.folderName == "garden" })
    }

    /// Codex compresses those that nobody has used for a while. What is in them can't be read here, but it has named them elsewhere.
    @Test func compressedOnes() throws {
        func add(_ id: String, in folder: String = "sessions/2027/01/15", ago: TimeInterval) throws { try write("\u{28}\u{B5}/\u{FD}", to: codex.appending(path: "\(folder)/rollout-2027-01-15T08-00-00-\(id).jsonl.zst"), ago: ago) }
        let named = UUID().uuidString.lowercased(), nameless = UUID().uuidString.lowercased(), archived = UUID().uuidString.lowercased(), both = try addCodex([typed("open")], ago: 50)
        for (id, ago) in [(named, 40.0), (nameless, 41), (archived, 42), (both, 10)] { try add(id, ago: ago) }
        try add(archived, in: "archived_sessions", ago: 42)
        try add("not-an-id", ago: 5)
        try Data([json(["id": named, "thread_name": "The old pond", "updated_at": stamp(4000)]), json(["id": archived, "thread_name": "Put away"]), json(["id": both, "thread_name": "Open again"])].joined(separator: "\n").utf8).write(to: codex.appending(path: "session_index.jsonl"))
        let all = look()
        #expect(all.map(\.title) == ["The old pond", "Open again"], "\(all)")
        #expect(all.first?.folder == "" && all.first?.date == now.addingTimeInterval(-40) && all.first?.session == named, "it was named when it began, and the file knows when it was used last")
        #expect(all.last?.folderName == "garden", "the one that can be read says more")
    }

    @Test func codexRunByT3Code() throws {
        try addCodex([typed("a thread")], about: ["originator": "T3 Code"])
        let found = files.look(now: now)
        #expect(found.sessions.isEmpty && found.threadFolders == ["/Users/anna/garden"], "\(found)")
    }

    // MARK: When

    /// One picture or a long answer can fill the end of a file.
    @Test func aHugeLineAtTheEnd() throws {
        let long = String(repeating: "x", count: 300_000), noise = json(["type": "attachment", "data": String(repeating: long, count: 40)])
        try addClaude([user("one", ago: 90_000), answer(ago: 80_000), answer(long, ago: 500)], ago: 5)
        try addCodex([typed("two", ago: 90_000), json(["type": "response_item", "timestamp": stamp(600), "payload": ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": long]]]])], ago: 6)
        // Further away than anybody looks: then the date of the file, and never that of the first question
        try addClaude([user("three", ago: 90_000), noise], ago: 700)
        #expect(Dictionary(uniqueKeysWithValues: look().map { ($0.title, now.timeIntervalSince($0.date)) }) == ["one": 500, "two": 600, "three": 700])
    }

    // MARK: Words

    @Test(arguments: [
        ("  a\n\tb  ", "a b"), ("", ""), ("a < b and c > d", "a < b and c > d"), ("the <my-button> is broken", "the <my-button> is broken"), ("<system-reminder>cut o", ""),
        ("<local-command-stdout>x</local-command-stdout>", ""), ("before <ide_opened_file>x</ide_opened_file>after", "before after"), ("[Pasted text #2 +31 lines] shorten it", "shorten it"),
        ("<user_instructions>a</user_instructions>\n\n<environment_context>b</environment_context>\nhi", "hi"), ("<<<<", "<<<<"),
        ("<my-button> is broken", "<my-button> is broken"), ("<my-button>Save</my-button> is broken", "<my-button>Save</my-button> is broken"), ("<x-card>\n<b>1</b>\n</x-card>\nwhy?", "why?"),
        ("[Request interrupted by user for tool use]", ""), ("[Request interrupted by user] stop there", "stop there"),
    ])
    func onlyWhatWasTyped(_ text: String, _ words: String) { #expect(SessionFiles.words(text) == words) }

    @Test func aLongTextIsCut() {
        #expect(SessionFiles.words(String(repeating: "word ", count: 500_000)).count <= 160)
        #expect(SessionFiles.words(String(repeating: " ", count: 5000) + String(repeating: "<", count: 500_000)).count <= 160)
        #expect(SessionFiles.words("<system-reminder>" + String(repeating: "x <y ", count: 200_000) + "</system-reminder>Done") == "Done")
    }

    /// Counted in the time of the processor, so a busy Mac makes no difference.
    @Test func manyTagsAreNoWork() {
        func spent() -> Double { var time = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time); return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9 }
        // Not as arguments, which would put four megabytes of each into the log.
        for (name, text) in [("never closed", String(repeating: "<a-b>", count: 800_000)), ("all different", (0..<400_000).map { "<a-\($0)>" }.joined()),
                             ("known, never closed", String(repeating: "<system-reminder>", count: 240_000)), ("on one line", "why " + String(repeating: "<a-b>x</a-b>", count: 340_000))] {
            let start = spent()
            #expect(SessionFiles.words(text).count <= 160)
            let time = spent() - start
            #expect(time < 1.5 * slowness, "\(name): \(time) s")
        }
    }

    /// Verso may end, or the lid close, in the middle of a file with many lines.
    @Test func aFileCanBeLeftInTheMiddle() async throws {
        try addClaude((0..<200).map { _ in json(["type": "system"]) })
        let url = try #require(FileManager.default.enumerator(at: claude, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.first { $0.pathExtension == "jsonl" })
        let files = files, size = try #require(url.resourceValues(forKeys: [.fileSizeKey]).fileSize), file = SessionFiles.File(url: url, modified: now, size: size)
        func lines(_ read: @escaping @Sendable (@escaping () -> Void) -> Void) async -> Int {
            await Task {
                var count = 0
                read {
                    count += 1
                    if count == 3 { withUnsafeCurrentTask { $0?.cancel() } }
                }
                return count
            }.value
        }
        #expect(await lines { seen in files.begin(of: file) { _ in seen(); return true } } == 3)
        #expect(await lines { seen in files.end(of: file) { _ in seen(); return (false, true) } } == 3)
    }

    // MARK: Opening

    @Test func waysToOpenOne() {
        let id = UUID().uuidString.lowercased()
        #expect(AssistantSession(.claude, id, title: "", folder: "/x", date: now).links.map(\.absoluteString) == ["claude://resume?session=\(id)"])
        #expect(AssistantSession(.chatgpt, id, title: "", folder: "/x", date: now).links.map(\.absoluteString) == ["codex://threads/\(id)"])
        #expect(AssistantSession(.t3code, "t", title: "", folder: "/x", date: now, link: "https://app.t3.codes/threads/e/t").links.map(\.absoluteString) == ["t3code://threads/e/t", "https://app.t3.codes/threads/e/t"])
        #expect(AssistantSession(.t3code, "t", title: "", folder: "/x", date: now, link: "file:///etc/passwd").links.isEmpty, "only what T3 Code itself opens")
        #expect(AssistantSession(.chatgpt, id, title: "", folder: "/x", date: now).command == nil)
        #expect(AssistantSession(.chatgpt, id.uppercased(), title: "", folder: "/x", date: now).links.map(\.absoluteString) == ["codex://threads/\(id)"], "its own spelling, and not what was in a file")
        #expect(AssistantSession(.chatgpt, id + "?x=1", title: "", folder: "/x", date: now).links.isEmpty && AssistantSession(.claude, "x&y", title: "", folder: "/x", date: now).links.isEmpty)
    }

    /// Its own scheme, its own place on the web, or its server on this Mac. Nothing else that its tool might say.
    @Test(arguments: [
        ("https://app.t3.codes/threads/e/t", ["t3code://threads/e/t", "https://app.t3.codes/threads/e/t"]), ("t3code://threads/e/t", ["t3code://threads/e/t"]),
        ("http://localhost:3773/threads/e/t", ["http://localhost:3773/threads/e/t"]), ("http://127.0.0.1:3773/e/t", ["http://127.0.0.1:3773/e/t"]), ("http://[::1]:3773/e/t", ["http://[::1]:3773/e/t"]),
        ("https://example.com/threads/e/t", []), ("https://app.t3.codes.example.com/threads/e/t", []), ("http://app.t3.codes/threads/e/t", []), ("https://app.t3.codes/login", []), ("https://me@app.t3.codes/threads/e/t", []),
        ("file:///etc/passwd", []), ("codex://threads/e", []), ("javascript:1", []), ("t3code:", []), ("t3code://settings", []), ("", []), ("http://localhost.example.com/e/t", []),
    ] as [(String, [String])])
    func onlyLinksOfT3Code(_ link: String, _ opened: [String]) {
        #expect(AssistantSession(.t3code, "t", title: "", folder: "/x", date: now, link: link).links.map(\.absoluteString) == opened)
    }

    /// Really runs it, with a tool that only writes down how it was called.
    @Test func theTerminalGetsThereWhateverTheFolderIsCalled() async throws {
        let odd = root.appending(path: "it's $HOME `id` \"x\""), tool = root.appending(path: "my claude"), script = root.appending(path: "Claude Code.command"), id = UUID().uuidString
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        try Data("#!/bin/sh\npwd\nprintf '%s\\n' \"$@\"\n".utf8).write(to: tool)
        let session = AssistantSession(.claude, id, title: "'; rm -rf x", folder: odd.path, date: now)
        try Data(session.script(tool.path).utf8).write(to: script)
        for file in [tool, script] { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path) }
        #expect(!session.script(tool.path).contains("rm -rf x"), "a title never gets in there")
        let output = await Shell.report(script.path, [], input: "", environment: ["PATH": "/usr/bin:/bin"], isUrgent: true, limit: 10_000)
        let said = output.out.split(separator: "\n").map(String.init)
        #expect(said.count == 3 && said[0].hasSuffix(odd.lastPathComponent) && Array(said.suffix(2)) == ["--resume", id], "\(output)")
        #expect(!FileManager.default.fileExists(atPath: script.path), "and leaves nothing behind")
        // The one to copy
        try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: tool, to: root.appending(path: "bin/claude"))
        let copied = await Shell.report("/bin/zsh", ["-fc", try #require(session.command)], input: "", environment: ["PATH": root.path + "/bin:/usr/bin:/bin"], isUrgent: true, limit: 10_000)
        #expect(copied.out == output.out, "\(copied)")
    }

    // MARK: T3 Code

    /// A tool that knows two projects.
    private func t3(_ script: String, threadLimit: Duration = .seconds(90), folderLimit: Duration = .seconds(5), projects: @escaping @Sendable (String) -> [String] = SessionFiles.projects) throws -> AssistantTools {
        let tool = root.appending(path: "t3")
        try Data("#!/bin/sh\necho \"$4\" >> '\(root.path)/asked'\n\(script)\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        return AssistantTools(room: root.appending(path: "Chats"), files: files, threadLimit: threadLimit, folderLimit: folderLimit, tool: { $0 == .t3code ? tool.path : nil }, projects: projects)
    }
    private func every(_ tools: AssistantTools, _ places: [String]) async -> [AssistantSessions] {
        var all: [AssistantSessions] = []
        for await one in tools.sessions(in: places) { all.append(one) }
        return all
    }
    private func last(_ tools: AssistantTools, _ places: [String]) async -> AssistantSessions { await every(tools, places).last ?? AssistantSessions(problem: "Nothing came") }
    private func asked() -> [String] { ((try? String(contentsOf: root.appending(path: "asked"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    /// These are held against the real clock.
    private func thread(_ id: String, _ more: String = "") -> String {
        #"{"threadId":"\#(id)","title":"Thread \#(id)","link":"https://app.t3.codes/threads/e/\#(id)","status":"idle","settled":false,"updatedAt":"\#(Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))"\#(more)}"#
    }

    @Test func threadsOfAllProjects() async throws {
        // One works in a copy of the project, which T3 Code doesn't know by that name.
        let copy = root.appending(path: "home/.t3/worktrees/anna/pond"), main = root.appending(path: "pond")
        try write("gitdir: \(main.path)/.git/worktrees/pond\n", to: copy.appending(path: ".git"), ago: 5)
        let shop = root.appending(path: "shop").path
        for folder in [shop, main.path] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try addClaude([user("a", in: shop, ago: now.timeIntervalSinceNow, by: "t3-code")], project: SessionFiles.filed(shop), ago: now.timeIntervalSinceNow)
        try addClaude([user("b", in: copy.path, by: "t3-code")], project: "-pond", ago: now.timeIntervalSinceNow)
        try addClaude([user("c", in: "/Users/anna/gone", by: "t3-code")], project: "-gone", ago: now.timeIntervalSinceNow)
        let tools = try t3("""
            case "$4" in
              '\(shop)') echo '[\(thread("t-1")), \(thread("t-2", #","relationshipToParent":"subagent""#)), \(thread("t-3").replacing(#""settled":false"#, with: #""settled":true"#))]' ;;
              '\(main.path)') echo '[\(thread("t-4").replacing("Thread t-4", with: "<system-reminder>x")), \(thread("t-1"))]' ;;
              *) echo "No T3 Code project matches '$4'. Pass a project id or a path inside a project." >&2; exit 1 ;;
            esac
            """)
        let found = await last(tools, [shop])
        #expect(Set(found.all.map(\.session)) == ["t-1", "t-4"] && found.problem == nil, "\(found)")
        #expect(found.all.first { $0.session == "t-4" }.map { $0.folderName == "pond" && $0.title == SessionFiles.untitled } == true && found.all.first { $0.session == "t-1" }?.title == "Thread t-1")
        #expect(asked().count == 2 && asked().first == shop && Set(asked()).contains(main.path), "each project once: \(asked())")
    }

    /// A thread can work in a copy of a folder with several repositories in it. Only those say where they are from.
    @Test func copiesOfSeveralRepositories() async throws {
        let copies = root.appending(path: "home/.t3/worktrees/anna"), ago = now.timeIntervalSinceNow
        func repository(_ copy: String, of main: String) throws { try write("gitdir: /Users/anna/\(main)/.git/worktrees/x\n", to: copies.appending(path: "\(copy)/.git"), ago: 5) }
        try repository("one/work/pond", of: "Desktop/work/pond")
        try repository("one/work/shed", of: "Desktop/work/shed")
        // Together under one roof, although they come from different places
        try repository("two/left", of: "somewhere/left")
        try repository("two/right", of: "elsewhere/right")
        // Shares one that T3 Code doesn't know with the one before
        try repository("three/left", of: "somewhere/left")
        try repository("three/barn", of: "Farm/barn")
        // Folders of all kinds in between, a link among them that leads round in a circle
        try write("x", to: copies.appending(path: "one/work/notes/a.txt"), ago: 5)
        try FileManager.default.createSymbolicLink(at: copies.appending(path: "one/again"), withDestinationURL: copies)
        // Many that are gone already come first, and one that T3 Code has forgotten.
        for i in 0..<20 { try addClaude([user("gone", in: copies.path + "/gone-\(i)", by: "t3-code")], project: "-gone-\(i)", ago: ago) }
        for (i, folder) in [copies.path + "/one", copies.path + "/two", copies.path + "/three", root.path].enumerated() { try addClaude([user("here", in: folder, by: "t3-code")], project: "-here-\(i)", ago: ago + 100) }
        let tools = try t3("""
            case "$4" in
              /Users/anna/Desktop) echo '[\(thread("t-1"))]' ;;
              /Users/anna/Farm) echo '[\(thread("t-3"))]' ;;
              /Users/anna/elsewhere/right) echo '[\(thread("t-2"))]' ;;
              *) echo "No T3 Code project matches '$4'. Pass a project id or a path inside a project." >&2; exit 1 ;;
            esac
            """)
        let found = await last(tools, [])
        #expect(Set(found.all.map(\.session)) == ["t-1", "t-2", "t-3"] && Set(asked()).count == asked().count, "\(found) \(asked())")
        #expect(!asked().contains { $0.contains("/gone-") }, "nobody asks about what isn’t there")
        #expect(found.leftOut == 1, "the one that T3 Code doesn’t know is not left out in silence")
    }

    @Test func aProjectAskedAboutTwiceTakesNoPlace() async throws {
        let folders = (0..<20).map { root.appending(path: "shop/\($0)") }
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let end = root.appending(path: "last")
        try FileManager.default.createDirectory(at: end, withIntermediateDirectories: true)
        let tools = try t3("case \"$4\" in */last) echo '[\(thread("t-9"))]' ;; *) echo '[\(thread("t-1"))]' ;; esac")
        #expect(Set(await last(tools, folders.map(\.path) + [end.path]).all.map(\.session)) == ["t-1", "t-9"])
    }

    /// Nobody waits for T3 Code to see the others.
    @Test func theFilesComeFirst() async throws {
        try addClaude([user("At once", ago: now.timeIntervalSinceNow), answer()], ago: now.timeIntervalSinceNow)
        let came = await every(try t3("echo '[\(thread("t-1"))]'"), [root.path])
        #expect(came.map { $0.all.count } == [1, 2] && came.map(\.isComplete) == [false, true], "\(came)")
        #expect(came.first?.all.first?.title == "At once")
        #expect(came.last?.places == [claude.path + "/projects", codex.path + "/sessions", "T3 Code"], "and it says where it has looked")
    }

    /// Twelve is for those that nobody has chosen.
    @Test func everyChosenProjectIsAskedAbout() async throws {
        let ago = now.timeIntervalSinceNow
        func folder(_ name: String) throws -> String {
            let folder = root.appending(path: name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.path
        }
        let chosen = try (0..<35).map { try folder("chosen-\($0)") }
        for i in 0..<15 { try addClaude([user("x", in: try folder("found-\(i)"), by: "t3-code")], project: "-found-\(i)", ago: ago + Double(i)) }
        // Everyone has a thread named after its folder.
        let tools = try t3(#"name=$(basename "$4"); echo "[{\"threadId\":\"$name\",\"title\":\"$name\",\"updatedAt\":\"\#(Date.now.formatted(.iso8601))\"}]""#)
        let found = await last(tools, chosen), names = Set(found.all.map(\.session))
        #expect(names.filter { $0.hasPrefix("chosen") }.count == 35, "\(names.count)")
        #expect(names.filter { $0.hasPrefix("found") }.count == 12)
        #expect(found.beyond == 3 && found.leftOut == 0, "the limit is something else than a folder that T3 Code doesn’t know: \(found.beyond) \(found.leftOut)")
    }

    @Test func aSlowT3CodeIsNotWaitedForForEver() async throws {
        let shop = root.appending(path: "shop"), slow = root.appending(path: "slow")
        for folder in [shop, slow] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try addClaude([user("At once", ago: now.timeIntervalSinceNow), answer()], ago: now.timeIntervalSinceNow)
        let tools = try t3("case \"$4\" in */shop) echo '[\(thread("t-1"))]' ;; *) sleep 20 ;; esac", threadLimit: .seconds(6))
        let start = ContinuousClock.now, found = await last(tools, [shop.path, slow.path])
        #expect(ContinuousClock.now - start < .seconds(19), "\(ContinuousClock.now - start)")
        #expect(found.isComplete && found.problem == AssistantTools.tooSlow && Set(found.all.map(\.title)) == ["At once", "Thread t-1"], "what has come so far is kept: \(found)")
    }

    /// A folder on a server that is gone answers when it likes, and nobody can call that off.
    @Test func aDeadFolderHoldsUpNothing() async throws {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let tools = try t3("echo '[]'", threadLimit: .milliseconds(300)) { _ in _ = gate.wait(timeout: .now() + 20); return [] }
        let start = ContinuousClock.now, found = await last(tools, ["/Volumes/gone"])
        #expect(ContinuousClock.now - start < .seconds(15) && found.isComplete && found.problem == AssistantTools.tooSlow, "\(found)")
    }

    @Test func aDeadFolderDoesNotHideTheOthers() async throws {
        let gate = DispatchSemaphore(value: 0), looks = Mutex(0)
        defer { gate.signal() }
        let tools = try t3("echo '[]'", folderLimit: .seconds(3)) { folder in
            if folder == "/Volumes/gone" { looks.withLock { $0 += 1 }; _ = gate.wait(timeout: .now() + 20) }
            return [folder]
        }
        for _ in 0..<2 {
            let found = await last(tools, ["/one", "/Volumes/gone", "/two"])
            #expect(found.isComplete && found.problem == nil && found.silent == ["/Volumes/gone"], "\(found)")
        }
        #expect(asked() == ["/one", "/two", "/one", "/two"] && looks.withLock { $0 } == 1, "and nobody waits at the same door twice: \(asked())")
    }

    @Test func t3CodeIsNotRunning() async throws {
        let tools = try t3("echo 'No running T3 Code server uses /x. Start T3 Code, then retry.' >&2; exit 1")
        let found = await last(tools, ["/usr", "/bin", "/etc"])
        #expect(found.all.isEmpty && found.problem?.contains("isn’t running") == true)
        #expect(asked() == ["/usr"], "one answer is enough")
        #expect(await last(AssistantTools(room: root) { _ in nil }, ["/a"]) == AssistantSessions(), "without folders and tools there is nothing")
    }
}
