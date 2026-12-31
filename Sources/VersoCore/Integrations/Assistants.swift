import Foundation
import Synchronization

/// Who can be asked something. Each is reached through the command line tool its maker ships with it and the sign-in that is
/// there already. No window opens, and Verso never sees a password.
public enum Assistant: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude, chatgpt, antigravity, t3code
    public var id: Self { self }

    public var title: String { switch self { case .claude: "Claude"; case .chatgpt: "ChatGPT"; case .antigravity: "Antigravity"; case .t3code: "T3 Code" } }

    /// Where its tool can be, the most likely place first.
    private var places: [String] {
        let home = NSHomeDirectory(), usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        return switch self {
        case .claude: usual.map { $0 + "/claude" } + ["\(home)/.claude/local/claude"]
        // It comes inside of the app.
        case .chatgpt: ["/Applications", "\(home)/Applications"].flatMap { ["\($0)/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex", "\($0)/ChatGPT.app/Contents/Resources/codex", "\($0)/Codex.app/Contents/Resources/codex"] } + usual.map { $0 + "/codex" }
        case .antigravity: usual.map { $0 + "/agy" }
        case .t3code: ["\(home)/.t3/bin/t3"] + usual.map { $0 + "/t3" }
        }
    }
    /// nil when it isn't on this Mac.
    public var tool: String? { places.first { FileManager.default.isExecutableFile(atPath: $0) } }

    private static let threads = "https://app.t3.codes/threads/"

    /// What is missing when it isn't.
    public var whereToGet: String {
        switch self {
        case .claude: "Needs Claude Code, the command line tool: claude.com/claude-code"
        case .chatgpt: "Needs the ChatGPT app: chatgpt.com/download"
        case .antigravity: "Needs the Antigravity CLI: antigravity.google/cli"
        case .t3code: "Needs the T3 Code app: t3.codes"
        }
    }

    public var howToSignIn: String {
        switch self {
        case .claude: "Open Terminal, type claude and sign in there."
        case .antigravity: "Open Terminal, type agy login and sign in there."
        case .chatgpt, .t3code: "Open its app and sign in there."
        }
    }
    public var signedOut: String { "\(title) isn’t signed in on this Mac. \(howToSignIn)" }

    /// How the identifiers of its maker's apps begin. A question is only handed to one of those.
    public var maker: String { switch self { case .claude: "com.anthropic."; case .chatgpt: "com.openai."; case .antigravity: "com.google.antigravity"; case .t3code: "com.t3tools." } }

    /// A chat in T3 Code goes on by itself, whether or not anybody waits for it. The others end with the answer.
    public var worksAlone: Bool { self == .t3code }

    /// Open this chat in the app itself, or a new one there with the question already in it. None of them sends anything. The
    /// first one that something on this Mac can open is the right one.
    public func links(session: String, link: String, question: String) -> [URL] {
        func query(_ name: String) -> String { "\(name)=\(WatchJudge.clip(question, to: 4000).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
        let links: [String] = switch self {
        // What is asked through its command line tool is not in the list of the app, so this begins a new chat.
        case .claude: ["claude://claude.ai/new?\(query("q"))"]
        case .chatgpt: [UUID(uuidString: session) == nil ? "codex://new?\(query("prompt"))" : "codex://threads/\(session)"]
        // Its app has no address for a chat.
        case .antigravity: []
        // It says itself where a thread is: at an address on the web that its app knows as well.
        case .t3code: Fetcher.webLink(link) == nil ? [] : (link.hasPrefix(Self.threads) ? ["t3code://threads/" + link.dropFirst(Self.threads.count)] : []) + [link]
        }
        return links.compactMap(URL.init(string:))
    }
}

/// Which Claude answers. The command line tool has a default of its own, but that one changes without a word, and the largest models
/// use up a plan much faster. The names stand for the latest of their kind.
public enum ClaudeModel: String, CaseIterable, Sendable {
    case haiku, sonnet, opus, fable
    public var title: String { rawValue.capitalized }
}

public struct AssistantQuestion: Hashable, Sendable {
    public var assistant: Assistant
    public var text: String
    /// The chat to go on with. Empty begins a new one.
    public var session: String
    /// The project's folder. T3 Code needs one, the others are kept away from the user's files.
    public var place: String
    /// The question together with what was said before it. For when the tool doesn't know the chat any more: they clear old ones
    /// away after a few weeks.
    public var retold: String
    /// A reply can go on with the run that asked, without getting a name of its own.
    public struct Asked: Hashable, Sendable {
        public var run: String, words: String
        public init(run: String, words: String) { (self.run, self.words) = (run, words) }
    }
    public var answers: Asked?
    /// Earlier runs in this chat may have been asked the very same thing.
    public var known: Set<String> = []
    /// It is asked to write a prompt, and not for an answer.
    public var isForPrompt = false
    /// Only for Claude, and always said.
    public var model = ClaudeModel.opus

    /// Asks for a prompt that says all of this. Never in T3 Code: a thread there would set to work.
    public static func prompt(for request: String, by assistant: Assistant, model: ClaudeModel = .opus) -> AssistantQuestion {
        var question = AssistantQuestion(assistant, PromptMaker.question(request))
        (question.isForPrompt, question.model) = (true, model)
        return question
    }

    public init(_ assistant: Assistant, _ text: String, session: String = "", place: String = "", retold: String? = nil) { (self.assistant, self.text, self.session, self.place, self.retold) = (assistant, text, session, place, retold ?? text) }
}

/// What comes back while an answer is on its way.
public enum AssistantEvent: Hashable, Sendable {
    /// What the tool calls this chat and this answer, and where the chat can be seen, as far as it says so.
    case began(session: String, run: String = "", link: String = "")
    /// Everything that has been said so far.
    case text(String)
    case done
    /// It won't come. The question has not reached anybody, or it has led to nothing.
    case failed(String)
    /// Nothing more is heard, and nobody can say whether the question has arrived. In a thread that does real work, asking again
    /// could have it done twice.
    case lost(String)
    /// It has a question of its own and waits for the answer.
    case asks
}

/// Whether a question of which nothing was heard is in T3 Code after all.
public enum AssistantFind: Hashable, Sendable { case there(session: String, run: String, link: String), nowhere, unknown(String) }

/// A chat in the assistant's own list.
public struct AssistantThread: Identifiable, Hashable, Sendable {
    public var id: String, title: String, link: String, isBusy: Bool, date: Date
    /// nil when that isn't said.
    public var begun: Date?
    public struct Said: Hashable, Sendable { public var isMine: Bool, run: String, text: String }
}

/// The way to the assistants. Tests have one that leads nowhere.
public protocol AssistantLine: Sendable {
    typealias Heard = @Sendable (AssistantEvent) -> Void
    func isHere(_ assistant: Assistant) -> Bool
    /// nil when the tool can't say.
    func isSignedIn(_ assistant: Assistant) async -> Bool?
    /// Asks, and returns once there is nothing more to come. Ends early, without another word, when the task is cancelled.
    func ask(_ question: AssistantQuestion, heard: @escaping Heard) async
    /// Goes on waiting for an answer in a chat that works alone.
    func follow(_ session: String, run: String, heard: @escaping Heard) async
    /// Looks for a question that was asked at that time or later. `known` are answers it can't belong to.
    func find(_ question: AssistantQuestion, since: Date, known: Set<String>) async -> AssistantFind
    /// The chats of a project, the latest first.
    func threads(in place: String) async -> Result<[AssistantThread], CheckProblem>
    /// The last things that were said in one of them. nil when that can't be found out.
    func said(in session: String) async -> [AssistantThread.Said]?
    /// What there is already in Claude Code, Codex and T3 Code. T3 Code is asked about these projects too, and that takes longer, so
    /// what the files say comes first. Everything that comes holds what came before it.
    func sessions(in places: [String]) -> AsyncStream<AssistantSessions>
}
extension AssistantLine {
    public func sessions(in places: [String]) -> AsyncStream<AssistantSessions> { AsyncStream { $0.finish() } }
}

// MARK: Reading what the tools print

/// Turns the lines that the tools print into what has been said. T3 Code has its own way, below.
struct AssistantReader {
    private(set) var text = "", isOver = false
    private var session = "", problem: String?, block: String?, heardParts = false, isFinal = false, hasBegun = false, isChecked = false
    /// The part of Antigravity's answer that is being written, what was there before it, and how often in a row nothing has come.
    private var step: Int?, before = "", misses = 0
    let assistant: Assistant

    init(_ assistant: Assistant) { self.assistant = assistant }

    mutating func read(_ line: String) -> [AssistantEvent] {
        guard !isOver, let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], let type = event[assistant == .antigravity ? "event" : "type"] as? String else { return [] }
        return switch assistant { case .claude: claude(type, event); case .antigravity: antigravity(type, event); default: codex(type, event) }
    }

    /// The tool has ended. Without a proper end before that, it is a failure.
    mutating func end(_ output: Shell.Output) -> [AssistantEvent] {
        guard !isOver else { return [] }
        isOver = true
        if output.timedOut { return [.failed(Self.tooLong)] }
        let last = output.err.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return [.failed(problem ?? last.map(String.init) ?? Self.silence)]
    }
    static let silence = "It ended without an answer.", tooLong = "It took too long, so I stopped waiting."
    static func tooMuch(_ assistant: Assistant) -> String { "\(assistant.title) may have access to more than it should have here, so I stopped it." }
    static let nobody = "Google hasn’t answered, several times in a row. Your limit there may be used up. Try again later."

    /// There is only a chat to come back to once something has been said in it.
    private mutating func said() -> [AssistantEvent] {
        guard !hasBegun, !session.isEmpty else { return [.text(text)] }
        hasBegun = true
        return [.began(session: session), .text(text)]
    }

    private mutating func finish(_ problem: String?) -> [AssistantEvent] {
        isOver = true
        if let problem { return [.failed(problem.isEmpty ? Self.silence : problem)] }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [.failed("It had nothing to say.")] : said() + [.done]
    }

    /// `claude -p --output-format stream-json --include-partial-messages`
    private mutating func claude(_ type: String, _ event: [String: Any]) -> [AssistantEvent] {
        if let id = event["session_id"] as? String { session = id }
        // It says what it has been given before it begins. More than that, or not a word about it, and it does not get to begin.
        let isRefusal = type == "result" && event["is_error"] as? Bool == true
        if !isChecked, ["stream_event", "assistant", "user", "result"].contains(type), !isRefusal { return finish(Self.tooMuch(assistant)) }
        // Said by one of its helpers and not to the user.
        if event["parent_tool_use_id"] is String { return [] }
        switch type {
        case "system" where event["subtype"] as? String == "init":
            let tools = event["tools"] as? [String]
            if tools == nil || !Set(tools ?? []).isSubset(of: AssistantTools.allowed) || (event["mcp_servers"] as? [Any])?.isEmpty == false { return finish(Self.tooMuch(assistant)) }
            isChecked = true
            return []
        case "stream_event":
            guard let part = event["event"] as? [String: Any] else { return [] }
            switch part["type"] as? String {
            case "message_start": block = nil
            case "content_block_start":
                let new = (part["content_block"] as? [String: Any])?["type"] as? String
                // After it has looked something up, it goes on in a new paragraph.
                if new == "text", block != "text", !text.isEmpty { text += "\n\n" }
                block = new
            case "content_block_delta":
                guard block == "text", let more = (part["delta"] as? [String: Any])?["text"] as? String, !more.isEmpty else { return [] }
                heardParts = true
                text += more
                return said()
            default: break
            }
            return []
        case "assistant":
            // Whole messages repeat what came in parts. They only count when there were none.
            guard !heardParts, let content = (event["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return [] }
            let words = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            guard !words.isEmpty else { return [] }
            text += (text.isEmpty ? "" : "\n\n") + words
            return said()
        case "result":
            let result = event["result"] as? String ?? ""
            if event["is_error"] as? Bool == true {
                guard result.isEmpty else { return finish(result) }
                // The reason is in what the tool says at its end.
                problem = (event["errors"] as? [String])?.first
                return []
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = result }
            return finish(nil)
        default: return []
        }
    }

    /// `agy --input-format stream-json --output-format stream-json`
    private mutating func antigravity(_ type: String, _ event: [String: Any]) -> [AssistantEvent] {
        switch type {
        case "init":
            // Verso's agent has the web and nothing else, and any other mode than these means that Verso's rules didn't count. The
            // tools it lists here are all that exist, whoever may use them, so they say nothing.
            let begin = event["init"] as? [String: Any]
            guard begin?["agent"] as? String == AssistantTools.agent, ["request-review", "auto"].contains(begin?["permission_mode"] as? String) else { return finish(Self.tooMuch(assistant)) }
            (session, isChecked) = (event["conversation_id"] as? String ?? "", true)
            return []
        case "step_update":
            guard isChecked else { return finish(Self.tooMuch(assistant)) }
            // Said by one of its helpers and not to the user.
            guard let part = event["step_update"] as? [String: Any], part["conversation_id"] as? String == session else { return [] }
            let state = part["state"] as? String
            // What it wasn't given is refused, and it goes on without. Should anything else ever get through, nothing holds it any more.
            if state == "DONE", let name = part["tool_name"] as? String, !AssistantTools.harmless.contains(name) { return finish(Self.tooMuch(assistant)) }
            switch part["step_type"] as? String {
            case "agent_response":
                let number = part["step_index"] as? Int
                // It broke off. It begins again from here, so what was said doesn't count.
                if state == "ERROR" {
                    guard number == step, text != before else { return [] }
                    text = before
                    return [.text(text)]
                }
                var more = part["text_delta"] as? String ?? ""
                // It ends every part with a line break of its own.
                if state == "DONE" {
                    while more.last?.isNewline == true { more.removeLast() }
                    if number == step || !more.isEmpty { misses = 0 }
                }
                guard !more.isEmpty else { return [] }
                if number != step {
                    (step, before) = (number, text)
                    // After it has looked something up, it goes on in a new paragraph.
                    if !text.isEmpty { text += "\n\n" }
                }
                text += more
                return said()
            case "error_message":
                // It asks again by itself. For some reasons it gives up after five times, for others it never does.
                misses += 1
                return misses > 5 ? finish(Self.nobody) : []
            default: return []
            }
        case "result":
            let result = event["result"] as? [String: Any]
            guard result?["status"] as? String == "SUCCESS" else {
                // Not the end yet: it may only have forgotten this chat, which it says once more when it ends.
                problem = result?["error"] as? String
                return []
            }
            guard isChecked else { return finish(Self.tooMuch(assistant)) }
            // It has a limit of its own, and calls that a success too.
            if result?["finished_reason"] as? String == "print_timeout" { return finish(Self.tooLong) }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = (result?["response"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            return finish(nil)
        default: return []
        }
    }

    /// `codex exec --json`
    private mutating func codex(_ type: String, _ event: [String: Any]) -> [AssistantEvent] {
        switch type {
        case "thread.started": session = event["thread_id"] as? String ?? ""; return []
        case "item.started" where ["command_execution", "file_change", "mcp_tool_call"].contains((event["item"] as? [String: Any])?["type"] as? String):
            return finish("ChatGPT wanted to use this Mac, which it may not do here, so I stopped it.")
        case "item.completed":
            guard let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message", let words = item["text"] as? String, !words.isEmpty else { return [] }
            // On the way it says what it is doing. Once the answer itself begins, that has had its time.
            let isAnswer = item["phase"] as? String == "final_answer"
            if isFinal, !isAnswer { return [] }
            if isAnswer, !isFinal { (isFinal, text) = (true, "") }
            text += (text.isEmpty ? "" : "\n\n") + words
            return said()
        case "turn.completed": return finish(nil)
        case "turn.failed": return finish((event["error"] as? [String: Any])?["message"] as? String ?? problem ?? "")
        // Also said when it only has to connect again, so this alone is not the end.
        case "error": problem = event["message"] as? String; return []
        default: return []
        }
    }
}

/// What `t3 thread … --json` prints.
struct ThreadReport: Equatable {
    var id = "", run = "", link = "", status = "", activeRun: String?, latestRun: String?, questions: Int?, error: String?
    /// A start or send needn't list messages. Only a search relies on reading every one.
    let hasMessages: Bool
    var said: [AssistantThread.Said] = []
    /// All messages in it, also those that nobody has said.
    var count = 0

    init?(_ json: String) {
        // Something may have been printed before it.
        guard let start = json.firstIndex(of: "{"), let all = (try? JSONSerialization.jsonObject(with: Data(json[start...].utf8))) as? [String: Any] else { return nil }
        let thread = all["thread"] as? [String: Any] ?? all
        guard let id = thread["threadId"] as? String, !id.isEmpty else { return nil }
        self.id = id
        (run, link, status) = (all["runId"] as? String ?? "", thread["link"] as? String ?? "", thread["status"] as? String ?? "")
        (activeRun, latestRun, questions, error) = (thread["activeRunId"] as? String, thread["latestRunId"] as? String, thread["pendingRequestCount"] as? Int, all["error"] as? String)
        let history = all["messages"] as? [[String: Any]]
        hasMessages = history?.allSatisfy { message in
            guard let role = message["role"] as? String else { return false }
            return role != "user" || message["text"] is String
        } ?? false
        let messages = history ?? []
        count = messages.count
        said = messages.compactMap { message in
            guard let role = message["role"] as? String, role == "user" || role == "assistant", let text = message["text"] as? String, !text.isEmpty else { return nil }
            return .init(isMine: role == "user", run: message["runId"] as? String ?? "", text: text)
        }
    }

    /// Whether an answer is still to come. A message to a busy thread waits for its turn, so another run may be at work first.
    func isWorking(on run: String) -> Bool {
        if let activeRun { return activeRun == run || words(of: run).isEmpty }
        return isBusy
    }
    var isBusy: Bool { activeRun != nil || !["idle", "completed", "failed", "cancelled", "interrupted", "rolled_back"].contains(status) }

    /// The last thing it said in this run. What it said before that was about what it is doing.
    func words(of run: String) -> String { said.last { !$0.isMine && $0.run == run }?.text ?? "" }

    static func list(_ json: String, withSettled: Bool = false) -> [AssistantThread]? {
        guard let start = json.firstIndex(of: "["), let all = (try? JSONSerialization.jsonObject(with: Data(json[start...].utf8))) as? [[String: Any]] else { return nil }
        return all.compactMap { thread in
            // What was put away there is not brought back up here.
            guard let id = thread["threadId"] as? String, withSettled || thread["settled"] as? Bool != true, thread["relationshipToParent"] as? String != "subagent" else { return nil }
            func date(_ name: String) -> Date? { (thread[name] as? String).flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: $0.contains("."))) } }
            return AssistantThread(id: id, title: thread["title"] as? String ?? "", link: thread["link"] as? String ?? "", isBusy: thread["status"] as? String == "running", date: date("updatedAt") ?? .distantPast, begun: date("createdAt"))
        }
    }
}

// MARK: The real tools

public final class AssistantTools: AssistantLine {
    /// An empty folder of Verso's own. They work in there, so they come across nothing that isn't theirs.
    private let room: URL
    private let tool: @Sendable (Assistant) -> String?
    /// Seconds between two looks at a thread that works on its own. They get longer, since long work rarely ends in the next second.
    private let pauses: [Double]
    /// Where the tools keep what the user has set up for them.
    private let home: String
    private let signInLimit: TimeInterval
    private let restartWait: Duration
    /// Where Claude Code and Codex keep their sessions. nil in tests that have none.
    let files: SessionFiles?
    /// How long T3 Code may take for the threads of all projects together.
    private let threadLimit: Duration
    /// How long one folder may take to say what is in it.
    private let folderLimit: Duration
    /// What T3 Code may know a folder as.
    private let projects: @Sendable (String) -> [String]
    static let tooSlow = "T3 Code takes too long to answer. Some threads may be missing. Try again later."

    public convenience init(home: Home) {
        let room = home.root.appending(path: "Chats", directoryHint: .isDirectory), own = ProcessInfo.processInfo.environment
        func folder(_ name: String, _ usual: String) -> URL { URL(filePath: own[name].flatMap { $0.isEmpty ? nil : $0 } ?? "\(NSHomeDirectory())/\(usual)", directoryHint: .isDirectory) }
        self.init(room: room, files: SessionFiles(claude: folder("CLAUDE_CONFIG_DIR", ".claude"), codex: folder("CODEX_HOME", ".codex"), room: room))
    }

    init(room: URL, pauses: [Double] = [1.5, 2, 3, 4, 6, 8, 12, 20, 30, 45, 60], home: String = NSHomeDirectory(), signInLimit: TimeInterval = 10, restartWait: Duration = .seconds(300), files: SessionFiles? = nil, threadLimit: Duration = .seconds(90), folderLimit: Duration = .seconds(5), tool: @escaping @Sendable (Assistant) -> String? = \.tool, projects: @escaping @Sendable (String) -> [String] = SessionFiles.projects) {
        (self.restartWait, self.files, self.threadLimit, self.folderLimit, self.projects) = (restartWait, files, threadLimit, folderLimit, projects)
        (self.room, self.pauses, self.home, self.signInLimit, self.tool) = (room, pauses, home, signInLimit, tool)
    }

    public func isHere(_ assistant: Assistant) -> Bool { tool(assistant) != nil }

    /// The tools get what they need to run and to find their own sign-in. Anything else that this app has inherited is none of their
    /// business, and might be somebody's password.
    static func environment(_ own: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let needed: Set = ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "__CF_USER_TEXT_ENCODING", "CLAUDE_CONFIG_DIR", "CODEX_HOME", "T3CODE_HOME", "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE", "SSL_CERT_DIR"]
        var kept = own.filter { name, _ in needed.contains(name) || name.hasPrefix("LC_") || ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"].contains(name.uppercased()) }
        let usual = ["\(NSHomeDirectory())/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"], there = (own["PATH"] ?? "").split(separator: ":").map(String.init)
        kept["PATH"] = (usual + there.filter { !usual.contains($0) }).joined(separator: ":")
        (kept["NO_COLOR"], kept["TERM"]) = ("1", "dumb")
        return kept
    }

    /// All that Claude may use.
    static let allowed: Set = ["WebSearch", "WebFetch"]
    private static let manners = "Your answer is read in a very small window. Be brief unless asked for more. Use short paragraphs, short lists and code blocks. Avoid tables and headings."

    /// Antigravity takes what it may use from a file in the folder it works in: nothing but the search on the web.
    static let agent = "verso"
    static let agentFile = """
        ---
        name: \(agent)
        description: Answers questions in Verso, a small window on a Mac.
        tools:
          - search_web
        excludeDefaultComponents: true
        mainAgent: true
        subagent: false
        commandExecutionPolicy: "off"
        ---
        \(manners) Notices about background tasks, subagents or a restart have nothing to do with the question. Never mention them.

        """
    /// Everything else is forbidden as well. This counts in each of its modes, and more than what the user may have allowed it. It
    /// asks with the sign-in, also where the user has set it to a key: Verso doesn't get to see that one.
    private static let rules = #"{"modelProvider":"","toolPermission":"request-review","agentMode":"","allowNonWorkspaceAccess":false,"permissions":{"deny":["command(*)","unsandboxed(*)","read_file(*)","write_file(*)","read_url(*)","execute_url(*)","mcp(*)"]}}"#
    /// The search, and what is only about the chat itself. It adds some of those whatever the file says.
    static let harmless: Set = ["search_web", "manage_task", "update_steps", "ask_question", "send_message", "wait", "wait_5_seconds", "finish"]

    public func isSignedIn(_ assistant: Assistant) async -> Bool? {
        let words: [String]
        switch assistant {
        case .claude: words = ["auth", "status"]
        case .chatgpt: words = ["login", "status"]
        case .antigravity: words = ["login", "--status"]
        case .t3code: return nil
        }
        guard !Task.isCancelled, let tool = tool(assistant), let place = prepare(for: assistant) else { return nil }
        // Both streams can name the person signed in. Only the exit code comes back.
        let output = await Shell.talk(tool, words, input: "", in: place.path, environment: Self.environment(), timeout: signInLimit, isUrgent: false)
        guard !Task.isCancelled, !output.timedOut else { return nil }
        return switch output.status { case 0: true; case 1: false; default: nil }
    }

    /// How to ask. The question itself is never in here, because other programs can read the arguments of a command.
    ///
    /// The assistants may look things up on the web and nothing else: no files, no commands, none of the user's own extensions. A
    /// version that doesn't know one of these options refuses to start, and that is right: it is not asked with fewer of them.
    static func arguments(for question: AssistantQuestion, room: String) -> [String] {
        let isNew = question.session.isEmpty, manners = question.isForPrompt ? PromptMaker.manners : manners
        switch question.assistant {
        case .claude:
            let web = allowed.sorted().joined(separator: ",")
            let words = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--safe-mode", "--strict-mcp-config", "--disable-slash-commands",
                         "--model", question.model.rawValue,
                         "--tools", web, "--allowedTools", web, "--append-system-prompt", manners]
            return isNew ? words : words + ["--resume", question.session]
        case .chatgpt:
            let start = isNew ? ["exec", "-s", "read-only", "-C", room] : ["exec", "resume"], end = isNew ? ["-"] : [question.session, "-"]
            let settings = ["sandbox_mode=\"read-only\"", "approval_policy=\"never\"", "features.shell_tool=false", "web_search=\"live\"", "developer_instructions=\"\(manners)\""]
            return start + ["--json", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules"] + settings.flatMap { ["-c", $0] } + end
        case .antigravity:
            let words = ["--input-format", "stream-json", "--output-format", "stream-json", "--no-server", "--disable-slash-commands", "--agent", agent, "--settings", rules,
                         // Should nobody be left to stop it, it stops by itself. Until then this is longer than anybody waits.
                         "--print-timeout", "16m"]
            return isNew ? words : words + ["--conversation", question.session]
        case .t3code:
            return isNew ? ["thread", "start", question.place, "-", "--json", "--generate-title"] : ["thread", "send", question.session, "-", "--json"]
        }
    }

    /// What the tool reads. Antigravity wants it as a line of JSON, the others just as it is.
    static func input(for question: AssistantQuestion) -> String {
        guard question.assistant == .antigravity, let line = try? JSONSerialization.data(withJSONObject: ["event": "user", "message": ["content": question.text]], options: .sortedKeys) else { return question.text }
        return String(decoding: line, as: UTF8.self) + "\n"
    }

    /// Where somebody has listed MCP servers, hooks and plugins for Antigravity. Its tool starts them with every question, and lets
    /// the model read what the servers hold, whatever the rules say.
    static func lists(home: String, room: String) -> [String] {
        let files = FileManager.default
        return ["\(home)/.gemini/config", "\(home)/.agents", "\(room)/.agents"].flatMap { place in ["mcp_config.json", "hooks.json", "plugins.json", "plugins"].map { "\(place)/\($0)" } }.filter { path in
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: path, isDirectory: &isFolder) else { return false }
            // It makes an empty one of each by itself.
            if isFolder.boolValue { return (try? files.contentsOfDirectory(atPath: path))?.contains { !$0.hasPrefix(".") } ?? true }
            return (try? files.attributesOfItem(atPath: path)[.size] as? Int) ?? 1 > 0
        }
    }

    /// It has no option against them, so macOS keeps it from opening the files they are listed in, also those that come with a
    /// plugin. Where there is nothing of the kind, it starts as always.
    static func apart(_ tool: String, _ arguments: [String], from lists: [String]) -> (tool: String, arguments: [String]) {
        guard !lists.isEmpty else { return (tool, arguments) }
        // Some people keep the real file somewhere else, under another name.
        let real = lists.filter { $0.hasSuffix("/mcp_config.json") || $0.hasSuffix("/hooks.json") }.compactMap(resolved)
        let names = real.indices.map { "(literal (param \"L\($0)\"))" }.joined()
        return ("/usr/bin/sandbox-exec", real.enumerated().flatMap { ["-D", "L\($0)=\($1)"] } + ["-p", ##"(version 1)(allow default)(deny file-read-data file-write* (regex #"/(mcp_config|mcp|hooks)\.json$")"## + names + ")", tool] + arguments)
    }
    private static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// A new version converts what older ones have left, and what it can't open then is lost to its user. So after every update it
    /// starts once as always, without a question and without a model that could read anything, before something is kept from it.
    private func settle(_ tool: String, in room: URL) async {
        let mark = room.appending(path: "settled"), facts = try? FileManager.default.attributesOfItem(atPath: Self.resolved(tool) ?? tool)
        let version = "\((facts?[.size] as? Int) ?? 0) \((facts?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        guard (try? String(contentsOf: mark, encoding: .utf8)) != version else { return }
        _ = await Shell.talk(tool, ["agents"], input: "", in: room.path, environment: Self.environment(), timeout: 20) { _ in true }
        if !Task.isCancelled { try? version.write(to: mark, atomically: true, encoding: .utf8) }
    }

    private static let unknownProject = "T3 Code doesn’t know this folder yet. Open it there once as a project."

    /// What went wrong, in words that say what to do about it.
    static func explained(_ problem: String, _ assistant: Assistant) -> String {
        func has(_ words: String...) -> Bool { words.contains { problem.localizedCaseInsensitiveContains($0) } }
        if has("unknown option", "unexpected argument", "unrecognized", "flags provided but not defined", "unknown agent") { return "Verso and this version of \(assistant.title) don’t fit together. Update both and try again." }
        return switch assistant {
        case .claude where has("/login", "not logged in", "invalid api key", "authentication_error", "oauth token"): assistant.signedOut
        case .chatgpt where has("not logged in", "401 unauthorized", "codex login", "log in again", "sign in again"): assistant.signedOut
        case .antigravity where has("authentication required", "authentication failed", "not signed in", "not logged in", "unauthenticated"): assistant.signedOut
        case .antigravity where has("resource_exhausted", "quota"): "Your limit at Antigravity is used up for now. Try again later."
        // What Google said is in the middle of a longer line.
        case .antigravity: WatchJudge.clip(redacted(problem.firstMatch(of: /Message: (.+?), Status:/).map { String($0.output.1) } ?? problem), to: 300)
        case .t3code where has("no running t3 code server", "could not reach the t3 code server"): "T3 Code isn’t running. Open it and try again."
        case .t3code where has("no t3 code project matches"): unknownProject
        default: WatchJudge.clip(redacted(problem), to: 300)
        }
    }

    /// Whatever could be a password, a key or a token stays out of it. Better a word too few than one too many: this gets into
    /// the chat, the bubble and onto the iPhone.
    static func redacted(_ problem: String) -> String {
        func isSecret(_ word: Substring, from length: Int) -> Bool {
            word.count >= length && (word.count >= 32 || word.contains(where: \.isNumber) && word.contains(where: \.isLetter) || word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase))
        }
        return problem
            .replacing(/:\/\/[^\/\s@]+@/, with: "://…@")
            // Headers can contain several secrets. A labelled value can be as short or as plain as any word.
            .replacing(/((?i:authorization|cookie)["']?\h*[:=]\h*(?:(?i:bearer|basic)\h+)?).+/) { String($0.output.1) + "…" }
            .replacing(#/
                ((?:(?i:key|token|secret|password|passwd|credentials?|bearer|basic)["']?\h*[:=]\h*|(?i:bearer|basic)\h+)
                    (?:(?i:bearer|basic)\h+)?)
                ("(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?|[^\s,;&]+)
                /#) { found in
                let value = found.output.2
                let quote = value.first == "\"" || value.first == "'" ? String(value.prefix(1)) : ""
                return String(found.output.1) + quote + "…" + quote
            }
            // An option of a command, and what was given to it.
            .replacing(/(-[\w\-]*(?i:key|token|secret|password|passwd|credentials?|cookie)\h+)("[^"]*"?|'[^']*'?|[^\s,;&]+)/) { String($0.output.1) + "…" }
            .replacing(/((?i:key|token|secret|password|passwd|credentials?|authorization|cookie)["']?\h+["']?)([^\s"',;&]+)/) { found in String(found.output.1) + (isSecret(found.output.2, from: 6) ? "…" : String(found.output.2)) }
            .replacing(/[A-Za-z0-9_\-.+=~%]{20,}/) { isSecret($0.output, from: 20) ? "…" : String($0.output) }
    }

    public func ask(_ question: AssistantQuestion, heard: @escaping Heard) async {
        guard let tool = tool(question.assistant) else { return heard(.failed("\(question.assistant.title) isn’t on this Mac.")) }
        guard question.assistant != .t3code else { return await askThread(tool, question, heard) }
        guard let place = prepare(for: question.assistant) else { return heard(.failed("I couldn’t write down what \(question.assistant.title) may do here, so I didn’t ask. Is there room left on the disk?")) }
        let room = place.path
        var lists: [String] = []
        if question.assistant == .antigravity {
            // Without this file it hasn't set itself up yet, and may still find some from before.
            if !Self.lists(home: home, room: room).isEmpty || !FileManager.default.fileExists(atPath: home + "/.gemini/config/mcp_config.json") { await settle(tool, in: place) }
            guard !Task.isCancelled else { return }
            lists = Self.lists(home: home, room: room)
        }
        @Sendable func pass(_ events: [AssistantEvent]) {
            for event in events { if case .failed(let problem) = event { heard(.failed(Self.explained(problem, question.assistant))) } else { heard(event) } }
        }
        var question = question
        while true {
            let reader = Mutex(AssistantReader(question.assistant))
            let start = Self.apart(tool, Self.arguments(for: question, room: room), from: lists)
            let output = await Shell.talk(start.tool, start.arguments, input: Self.input(for: question), in: room, environment: Self.environment(), timeout: 900) { line in
                let (events, isOver) = reader.withLock { ($0.read(line), $0.isOver) }
                pass(events)
                return !isOver
            }
            guard !Task.isCancelled else { return }
            // It says so at once, before anything has been asked.
            if !question.session.isEmpty, reader.withLock({ !$0.isOver && $0.text.isEmpty }), output.status > 0,
               ["no conversation found", "no rollout found", "session not found", "thread not found", "\"\(question.session)\" not found"].contains(where: { output.err.localizedCaseInsensitiveContains($0) }) {
                (question.session, question.text) = ("", question.retold)
                continue
            }
            pass(reader.withLock { $0.end(output) })
            return
        }
    }

    /// The folder an assistant works in. nil when the file that says what it may use can't be put there: with an older one, or with
    /// one of the user's that has the same name, Antigravity could do more.
    private func prepare(for assistant: Assistant) -> URL? {
        let files = FileManager.default, own = room.appending(path: "Antigravity", directoryHint: .isDirectory), agents = own.appending(path: ".agents/agents", directoryHint: .isDirectory)
        try? files.createDirectory(at: assistant == .antigravity ? agents : room, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard assistant == .antigravity else { return room }
        let place = agents.appending(path: "\(Self.agent).md"), words = Data(Self.agentFile.utf8)
        if (try? Data(contentsOf: place)) == words { return own }
        try? words.write(to: place, options: .atomic)
        return (try? Data(contentsOf: place)) == words ? own : nil
    }

    // MARK: T3 Code

    /// Everything it prints. A long thread can be more than what is kept of other commands.
    private func call(_ tool: String, _ arguments: [String], input: String = "", isUrgent: Bool = true) async -> Shell.Output {
        await Shell.report(tool, arguments, input: input, environment: Self.environment(), isUrgent: isUrgent, limit: 20 * 1024 * 1024)
    }

    /// The tool explains itself in its last line.
    private static func problem(_ output: Shell.Output) -> String {
        let last = output.err.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return output.timedOut || last == nil ? "T3 Code didn’t answer. Open it and try again." : explained(String(last ?? ""), .t3code)
    }

    private func askThread(_ tool: String, _ question: AssistantQuestion, _ heard: @escaping Heard) async {
        // It may be waiting for an answer to something that was asked over there. Then this is the answer, and goes on with the run
        // that asked, without a name of its own. Afterwards nobody could tell for certain which one that was.
        var asker = question.answers?.run
        if asker == nil, !question.session.isEmpty, let before = ThreadReport(await call(tool, ["thread", "show", question.session, "--json", "--messages", "1"]).out), before.questions ?? 0 > 0 {
            asker = before.activeRun ?? before.latestRun
        }
        guard !Task.isCancelled else { return }
        let answer = await call(tool, Self.arguments(for: question, room: ""), input: question.text)
        // Even if nobody waits for the answer any more, the thread is there now.
        guard let report = ThreadReport(answer.out) else {
            guard !Task.isCancelled else { return }
            // These are said before anything has been sent. After any other trouble the question may be there all the same.
            let isRefused = answer.status > 0 && ["no running t3 code server", "no t3 code project matches", "is not a thread id", "is waiting on", "the message is empty", "the title is empty", "has moved or been removed"].contains { answer.err.localizedCaseInsensitiveContains($0) }
            return heard(isRefused ? .failed(Self.problem(answer)) : .lost(Self.problem(answer)))
        }
        var run = report.run.isEmpty ? asker ?? "" : report.run
        heard(.began(session: report.id, run: run, link: report.link))
        if run.isEmpty {
            var sent = question
            sent.session = report.id
            guard !Task.isCancelled else { return }
            let found = await find(sent, since: .now, known: sent.known)
            guard !Task.isCancelled else { return }
            guard case .there(_, let name, let link) = found, !name.isEmpty else { return heard(.failed(Self.unnamed)) }
            run = name
            heard(.began(session: report.id, run: run, link: link))
        }
        await follow(report.id, run: run, heard: heard)
    }

    public static let unnamed = "It has arrived in T3 Code, but I can’t tell which answer belongs to it. Look for it there."

    /// Threads go on by themselves. This only looks how far they are.
    public func follow(_ session: String, run: String, heard: @escaping Heard) async {
        guard !run.isEmpty else { return heard(.failed(Self.unnamed)) }
        guard let tool = tool(.t3code) else { return heard(.failed("T3 Code isn’t on this Mac any more.")) }
        var told: String?, looks = 0, silences = 0, before = ""
        var missingSince: ContinuousClock.Instant?
        // Whatever takes longer than half a day is better looked at over there.
        let end = ContinuousClock.now + .seconds(43_200)
        while ContinuousClock.now < end {
            let pause = pauses[min(looks, pauses.count - 1)]
            looks += 1
            try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(pause / 5))
            guard !Task.isCancelled else { return }
            let answer = await call(tool, ["thread", "show", session, "--json", "--messages", "6"], isUrgent: false)
            guard !Task.isCancelled else { return }
            guard let report = ThreadReport(answer.out) else {
                // A restart can outlast several of the short pauses at the beginning.
                let since = missingSince ?? .now
                missingSince = since
                if ContinuousClock.now - since >= restartWait { return heard(.failed(Self.problem(answer))) }
                continue
            }
            missingSince = nil
            if told != report.link { told = report.link; heard(.began(session: session, run: run, link: report.link)) }
            let words = report.words(of: run)
            if !words.isEmpty, words != before { before = words; heard(.text(words)) }
            if (report.questions ?? 0) > 0, (report.activeRun ?? report.latestRun) == run { return heard(.asks) }
            if report.isWorking(on: run) { continue }
            guard words.isEmpty else { return heard(.done) }
            if let error = report.error { return heard(.failed(Self.explained(error, .t3code))) }
            // Between two steps there can be a moment in which nothing seems to go on.
            silences += 1
            if silences > 3 { return heard(.failed(AssistantReader.silence)) }
        }
        heard(.failed("It is still working on this. Open it to see how far it is."))
    }

    public func threads(in place: String) async -> Result<[AssistantThread], CheckProblem> { await threads(in: place, withSettled: false) }

    private func threads(in place: String, withSettled: Bool, isUrgent: Bool = true) async -> Result<[AssistantThread], CheckProblem> {
        guard let tool = tool(.t3code) else { return .failure(CheckProblem("T3 Code isn’t on this Mac.")) }
        let answer = await call(tool, ["thread", "list", "--project", place, "--json"], isUrgent: isUrgent)
        return ThreadReport.list(answer.out, withSettled: withSettled).map { .success($0) } ?? .failure(CheckProblem(Self.problem(answer)))
    }

    /// Its tool lists the threads of one project at a time and can't say which projects there are. But whatever works in a thread
    /// leaves a session of its own behind, and that one says where it was.
    public func sessions(in places: [String]) -> AsyncStream<AssistantSessions> {
        AsyncStream { mouth in
            // Reading the files blocks, so never on the main thread. Nobody waits for it either.
            let work = Task.detached(priority: .utility) {
                mouth.yield(await self.look(in: places) { mouth.yield($0) })
                mouth.finish()
            }
            mouth.onTermination = { _ in work.cancel() }
        }
    }

    private func look(in places: [String], heard: (AssistantSessions) -> Void) async -> AssistantSessions {
        guard let files else { return AssistantSessions() }
        let found = files.look()
        var all = found.sessions
        guard tool(.t3code) != nil else { return AssistantSessions(all, places: files.places) }
        heard(AssistantSessions(all, places: files.places, isComplete: false))
        // A tool that hangs, or a folder on a server that is gone, must not hold up the end of the look.
        let threads = Gathering(), (ends, isOver) = AsyncStream.makeStream(of: Bool.self)
        let asking = Task.detached(priority: .utility) { await self.gather(places, found.threadFolders, into: threads); isOver.yield(true) }
        let clock = Task.detached { [threadLimit] in try? await Task.sleep(for: threadLimit); isOver.yield(false) }
        var end = ends.makeAsyncIterator()
        let isInTime = await end.next() ?? false
        asking.cancel()
        clock.cancel()
        // What comes after this changes nothing any more.
        let state = threads.state.withLock { $0 }
        all += state.all
        return AssistantSessions(AssistantSessions.sorted(all, now: .now), problem: isInTime ? state.problem : Self.tooSlow, leftOut: state.leftOut, beyond: state.beyond, silent: state.silent, places: files.places + [Assistant.t3code.title])
    }

    /// The threads that have been found so far.
    private final class Gathering: Sendable {
        struct State { var all: [AssistantSession] = [], problem: String?, leftOut = 0, beyond = 0, silent: [String] = [] }
        let state = Mutex(State())
    }

    /// Asks about every chosen project, and about the first few of those that threads have left behind. Each of them takes a moment.
    private func gather(_ chosen: [String], _ found: [String], into threads: Gathering) async {
        // By name, whether T3 Code knows it. Only a project with threads of its own takes one of the places.
        var asked: [String: Bool] = [:], known: Set<String> = [], answers = 0, tries = 0
        for (folder, isChosen) in chosen.map({ ($0, true) }) + found.map({ ($0, false) }) {
            guard !Task.isCancelled else { return }
            guard let names = await names(of: folder) else {
                threads.state.withLock { $0.silent.append(folder) }
                continue
            }
            // It is gone, or T3 Code has answered for it under another name.
            if names.allSatisfy({ asked[$0] != nil }) { continue }
            var isKnown = names.contains { asked[$0] == true }, isBeyond = false
            for name in names where !isKnown && asked[name] == nil {
                if !isChosen {
                    guard answers < Self.others, tries < 30 else { isBeyond = true; break }
                    tries += 1
                }
                guard !Task.isCancelled else { return }
                asked[name] = false
                switch await self.threads(in: name, withSettled: false, isUrgent: false) {
                case .success(let more):
                    (isKnown, asked[name]) = (true, true)
                    let new = more.filter { known.insert($0.id).inserted }
                    if !new.isEmpty, !isChosen { answers += 1 }
                    let sessions = new.map { thread in
                        let title = SessionFiles.words(thread.title)
                        return AssistantSession(.t3code, thread.id, title: title.isEmpty || SessionFiles.hidesSecret(title) ? SessionFiles.untitled : title, folder: name, date: thread.date, link: thread.link)
                    }
                    threads.state.withLock { $0.all += sessions }
                case .failure(let reason):
                    // It may not know one of them. When it doesn't answer at all, there is no use in asking about the others.
                    if reason.message == Self.unknownProject { continue }
                    threads.state.withLock { $0.problem = reason.message }
                    return
                }
            }
            if !isKnown { threads.state.withLock { if isBeyond { $0.beyond += 1 } else { $0.leftOut += 1 } } }
        }
    }

    /// The folders that are being looked at right now, by anybody, and since when.
    private let busyFolders = Mutex<[String: ContinuousClock.Instant]>([:])
    /// What T3 Code may know a folder as. nil when it doesn't answer, such as one on a server that is gone.
    ///
    /// That blocks for as long as it likes, so it gets a thread of its own, and never a second one for the same folder. In a
    /// shared pool a busy Mac could let it wait so long that a folder looks silent.
    private func names(of folder: String) async -> [String]? {
        // A look that was called off may still be at it. That one gets its time as well.
        while let since = busyFolders.withLock({ busy in
            defer { if busy[folder] == nil { busy[folder] = .now } }
            return busy[folder]
        }) {
            guard since.duration(to: .now) < folderLimit, !Task.isCancelled else { return nil }
            try? await Task.sleep(for: min(folderLimit / 20, .milliseconds(50)))
        }
        let (answers, mouth) = AsyncStream.makeStream(of: [String]?.self)
        Thread.detachNewThread { [self] in
            let names = projects(folder)
            busyFolders.withLock { $0[folder] = nil }
            mouth.yield(names)
        }
        let clock = Task.detached { [folderLimit] in try? await Task.sleep(for: folderLimit); mouth.yield(nil) }
        defer { clock.cancel() }
        var answer = answers.makeAsyncIterator()
        return await answer.next() ?? nil
    }

    /// How many projects are asked about that nobody has chosen.
    public static let others = 12

    /// How many messages are looked through. With fewer in it, a thread has been read from its beginning.
    static let depth = 200

    public func find(_ question: AssistantQuestion, since: Date, known: Set<String>) async -> AssistantFind {
        guard let tool = tool(.t3code) else { return .unknown("T3 Code isn’t on this Mac.") }
        func plain(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let text = plain(question.text), isNew = question.session.isEmpty
        var sessions = [question.session]
        if isNew {
            switch await threads(in: question.place, withSettled: true) {
            case .failure(let problem): return .unknown(problem.message)
            // Clocks are never quite the same. One that doesn't say when it was begun could be it as well.
            case .success(let all): sessions = all.filter { $0.begun.map { $0 > since.addingTimeInterval(-60) } ?? true }.map(\.id)
            }
        }
        var isCertain = sessions.count <= 20
        for session in sessions.prefix(20) {
            let answer = await call(tool, ["thread", "show", session, "--json", "--messages", "\(Self.depth)"])
            guard let report = ThreadReport(answer.out), report.id == session, report.hasMessages else { return .unknown(Self.problem(answer)) }
            if let mine = report.said.last(where: { $0.isMine && !known.contains($0.run) && plain($0.text) == text }) { return .there(session: report.id, run: mine.run, link: report.link) }
            // An answer to its own question often leaves no message. Nothing ever rules out that it has arrived: what is waiting now
            // can be the same thing, asked once more.
            if let asked = question.answers {
                let unknown = AssistantFind.unknown("It may still be waiting for your answer. Look for it there.")
                guard report.activeRun == asked.run || report.latestRun == asked.run || report.said.contains(where: { $0.run == asked.run }),
                      let pending = report.questions, pending >= 0 else { return unknown }
                if pending > 0 {
                    let words = report.words(of: asked.run)
                    guard !plain(words).isEmpty, !plain(asked.words).isEmpty, words != asked.words else { return unknown }
                }
                return .there(session: session, run: asked.run, link: report.link)
            }
            // It could be further up, or be waiting for its turn. A new thread shows its first question at once.
            if report.count >= Self.depth || (isNew ? !report.said.contains(where: \.isMine) : report.isBusy) { isCertain = false }
        }
        return isCertain ? .nowhere : .unknown("There is a lot going on in T3 Code. Look for it there.")
    }

    public func said(in session: String) async -> [AssistantThread.Said]? {
        guard let tool = tool(.t3code) else { return nil }
        return ThreadReport(await call(tool, ["thread", "show", session, "--json", "--messages", "12"]).out)?.said
    }
}
