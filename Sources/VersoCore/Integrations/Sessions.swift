import Foundation

/// A session that somebody already has in Claude Code, Codex or T3 Code on this Mac.
///
/// It lives in memory and nowhere else. A title is what somebody typed, so none of this goes into the database, a backup, a log,
/// the search or to the iPhone. That is also what keeps it out of every sync. It is not `Codable` for that reason.
public struct AssistantSession: Identifiable, Hashable, Sendable {
    public var assistant: Assistant
    /// What its tool calls it.
    public var session: String
    public var title: String
    /// The whole path. Only its last part is shown.
    public var folder: String
    /// When something was last said in it.
    public var date: Date
    /// Where T3 Code says it is. The others don't say.
    public var link: String

    public init(_ assistant: Assistant, _ session: String, title: String, folder: String, date: Date, link: String = "") {
        (self.assistant, self.session, self.title, self.folder, self.date, self.link) = (assistant, session, title, folder, date, link)
    }

    public var id: String { "\(assistant.rawValue) \(session)" }
    public var folderName: String { folder.isEmpty ? "" : URL(filePath: folder).lastPathComponent }

    /// Opens it in its own app. The first one that something on this Mac can open is the right one.
    public var links: [URL] {
        // Spelled anew, so nothing else that was in a file gets into the link.
        let id = UUID(uuidString: session)?.uuidString.lowercased()
        switch assistant {
        // The Claude app shows a session it knows, and takes over one from the command line.
        case .claude: return [id.flatMap { URL(string: "claude://resume?session=\($0)") }].compactMap { $0 }
        case .chatgpt: return [id.flatMap { URL(string: "codex://threads/\($0)") }].compactMap { $0 }
        case .t3code: return threadLinks
        case .antigravity: return []
        }
    }

    /// Only what belongs to T3 Code: its own scheme, its place on the web, and its server on this Mac. Its tool says where a thread
    /// is, and that is still text from outside.
    private var threadLinks: [URL] {
        guard link.utf8.count < 2000, let url = URL(string: link), url.user == nil, url.password == nil, let host = url.host(), let scheme = url.scheme?.lowercased() else { return [] }
        let isThread = url.path.hasPrefix("/threads/")
        switch (scheme, host.lowercased()) {
        case ("t3code", "threads"): return [url]
        case ("https", "app.t3.codes") where isThread: return assistant.links(session: session, link: link, question: "")
        case ("http", "localhost"), ("http", "127.0.0.1"), ("http", "::1"), ("https", "localhost"), ("https", "127.0.0.1"), ("https", "::1"): return [url]
        default: return []
        }
    }

    /// Goes on with it in a terminal. nil for the ones that only their app can open.
    public var command: String? { assistant == .claude ? "cd \(Self.quoted(folder)) && claude --resume \(session)" : nil }

    /// The same as a file that a terminal runs when it is opened. The first thing it does is remove itself.
    public func script(_ tool: String) -> String {
        """
        #!/bin/zsh
        rm -f -- "$0"
        cd -- \(Self.quoted(folder)) || exit
        exec \(Self.quoted(tool)) --resume \(session)

        """
    }

    static func quoted(_ word: String) -> String { "'" + word.replacing("'", with: #"'\''"#) + "'" }
}

public struct AssistantSessions: Hashable, Sendable {
    /// The latest first.
    public var all: [AssistantSession]
    /// Why the threads of T3 Code are missing.
    public var problem: String?
    /// How many folders with threads in them T3 Code couldn't be asked about.
    public var leftOut: Int
    /// How many more there were than Verso asks about.
    public var beyond: Int
    /// The folders that didn't answer, such as those on a server that is gone.
    public var silent: [String]
    /// Where Verso has looked, to say so when there is nothing.
    public var places: [String]
    /// False while T3 Code hasn't answered yet.
    public var isComplete: Bool
    public init(_ all: [AssistantSession] = [], problem: String? = nil, leftOut: Int = 0, beyond: Int = 0, silent: [String] = [], places: [String] = [], isComplete: Bool = true) {
        (self.all, self.problem, self.leftOut, self.beyond, self.silent, self.places, self.isComplete) = (all, problem, leftOut, beyond, silent, places, isComplete)
    }

    /// More than anybody looks through, and no older than anybody remembers.
    static let most = 200, age: TimeInterval = 60 * 86_400

    /// Each one once, the latest first.
    public static func sorted(_ all: [AssistantSession], now: Date) -> [AssistantSession] {
        var seen: Set<String> = []
        let recent = all.filter { now.timeIntervalSince($0.date) < age }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        return Array(recent.filter { seen.insert($0.id).inserted }.prefix(most))
    }
}

/// Finds the sessions of Claude Code and Codex in the files that both write.
///
/// There can be thousands of them with gigabytes in them, so only the beginning and the end of a file are read.
struct SessionFiles: Sendable {
    /// The folders that belong to the tools, usually `~/.claude` and `~/.codex`.
    let claude: URL, codex: URL
    /// Verso asks its own questions in here. Those are in its chats already.
    let room: URL

    /// As somebody would write them down.
    var places: [String] { [projects, rollouts].map { ($0.path as NSString).abbreviatingWithTildeInPath } }
    private var projects: URL { claude.appending(path: "projects") }
    private var rollouts: URL { codex.appending(path: "sessions") }

    struct Found { var sessions: [AssistantSession] = [], threadFolders: [String] = [] }

    /// How many files of one tool are opened at most, and how much is read of one that hides its first question behind a picture.
    private static let files = 600, listed = 20_000, ends = [16 * 1024, 256 * 1024, 4 * 1024 * 1024], tails = [64 * 1024, 1024 * 1024, 8 * 1024 * 1024]

    func look(now: Date = .now) -> Found {
        var found = Found()
        let rooms = Set([room.path, room.resolvingSymlinksInPath().path].map(Self.plain))
        let names = titles(), archived = archived()
        let places: [(Assistant, URL, Int)] = [(.claude, projects, 2), (.chatgpt, rollouts, 4)]
        for (assistant, folder, depth) in places {
            var kept: [String: AssistantSession] = [:]
            for file in list(folder, depth: depth, now: now).prefix(Self.files) {
                guard !Task.isCancelled else { return found }
                // Nothing in a file is newer than the file. So once there are enough, the rest can't be among them.
                if kept.count >= AssistantSessions.most, kept.values.map(\.date).sorted(by: >)[AssistantSessions.most - 1] >= file.modified { break }
                let one = autoreleasepool { assistant == .claude ? readClaude(file, now: now) : file.isPacked ? readPacked(file, names, archived, now: now) : readCodex(file, names, now: now) }
                switch one {
                case .session(let session):
                    let folder = Self.plain(session.folder)
                    let isOwn = rooms.contains { folder == $0 || folder.hasPrefix($0 + "/") }
                    guard !isOwn, now.timeIntervalSince(session.date) < AssistantSessions.age else { continue }
                    // A copy that could be read says more than a compressed one. Otherwise the later one counts.
                    if let other = kept[session.id], file.isPacked || !other.folder.isEmpty && other.date >= session.date { continue }
                    kept[session.id] = session
                case .thread(let folder): if !folder.isEmpty, !found.threadFolders.contains(folder) { found.threadFolders.append(folder) }
                case .nobody: break
                }
            }
            found.sessions += kept.values
        }
        found.sessions = AssistantSessions.sorted(found.sessions, now: now)
        return found
    }

    /// `/tmp` is really `/private/tmp`, and the tools write the real one down.
    private static func plain(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path }

    // MARK: Files

    struct File {
        let url: URL, modified: Date, size: Int
        /// Codex compresses what nobody has used for a while.
        var isPacked: Bool { url.pathExtension == "zst" }
    }

    /// Files that lie exactly this deep, the ones changed last first. A link is never followed: it could lead anywhere.
    private func list(_ folder: URL, depth: Int, now: Date) -> [File] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        // The folder itself may be a link. Some people keep their settings somewhere else.
        guard let walk = FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        var all: [File] = []
        for case let url as URL in walk {
            guard all.count < Self.listed, !Task.isCancelled else { break }
            guard let facts = try? url.resourceValues(forKeys: keys) else { continue }
            if facts.isDirectory == true {
                // Below that are the helpers of a session, not sessions.
                if walk.level >= depth { walk.skipDescendants() }
                continue
            }
            guard walk.level == depth, facts.isRegularFile == true, [".jsonl", ".jsonl.zst"].contains(where: url.lastPathComponent.hasSuffix), let modified = facts.contentModificationDate else { continue }
            if now.timeIntervalSince(modified) < AssistantSessions.age { all.append(File(url: url, modified: modified, size: facts.fileSize ?? 0)) }
        }
        return all.sorted { $0.modified > $1.modified }
    }

    private static func read(_ url: URL, from start: Int, count: Int) -> Data {
        // Between the listing and now, a link could have taken its place.
        let file = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return Data() }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        guard (try? handle.seek(toOffset: UInt64(max(0, start)))) != nil else { return Data() }
        return (try? handle.read(upToCount: count)) ?? Data()
    }

    typealias Line = [String: Any]
    /// nil for whatever is damaged, half-written or cut off.
    private static func line(_ data: Data) -> Line? { (try? JSONSerialization.jsonObject(with: data)) as? Line }

    /// Goes through the last lines, the very last one first, and further back only as long as no date has turned up: one picture
    /// or long answer can fill the end of a file. What the first line has lost at its beginning is no JSON any more.
    func end(of file: File, _ take: (Line) -> (isDated: Bool, goesOn: Bool)) {
        var isDated = false
        for size in Self.tails {
            for part in Self.read(file.url, from: file.size - size, count: size).split(separator: 0x0A).reversed() {
                // The lid may close, or Verso end, in the middle of a long one.
                guard !Task.isCancelled else { return }
                guard let line = Self.line(part) else { continue }
                let answer = take(line)
                isDated = answer.isDated
                if !answer.goesOn { return }
            }
            if isDated || file.size <= size { return }
        }
    }

    /// Goes through the first lines, and further in only as long as something is missing.
    func begin(of file: File, _ take: (Line) -> Bool) {
        var done = 0
        for size in Self.ends {
            let data = Self.read(file.url, from: done, count: size - done)
            guard let last = data.lastIndex(of: 0x0A) else {
                if file.size <= size { if let line = Self.line(data) { _ = take(line) }; return }
                continue
            }
            for part in data[...last].split(separator: 0x0A) {
                guard !Task.isCancelled else { return }
                if let line = Self.line(part), !take(line) { return }
            }
            done += data.distance(from: data.startIndex, to: last) + 1
            // The very last line may not have an end yet.
            if file.size <= size { if let line = Self.line(data[(last + 1)...]) { _ = take(line) }; return }
        }
    }

    private enum Reading { case session(AssistantSession), thread(String), nobody }

    private static func date(_ text: Any?) -> Date? {
        guard let text = text as? String, text.count < 40 else { return nil }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")))
    }

    // MARK: Claude Code

    private func readClaude(_ file: File, now: Date) -> Reading {
        let id = file.url.deletingPathExtension().lastPathComponent, place = file.url.deletingLastPathComponent().lastPathComponent
        // Its helpers have other names.
        guard UUID(uuidString: id) != nil else { return .nobody }
        var title: String?, written: String?, asked: String?, first: String?, command: String?
        var origin: String?, date: Date?, folder: String?, moved: String?, isPerson = false, isCommanded = false, isAnswered = false

        end(of: file) { line in
            switch line["type"] as? String {
            case "custom-title": title = title ?? line["customTitle"] as? String
            case "ai-title": written = written ?? line["aiTitle"] as? String
            case "last-prompt": asked = asked ?? line["lastPrompt"] as? String
            case "relocated": moved = moved ?? line["relocatedCwd"] as? String
            case "user", "assistant":
                (origin, folder) = (origin ?? line["entrypoint"] as? String, folder ?? line["cwd"] as? String)
                date = date ?? Self.date(line["timestamp"])
                isPerson = isPerson || Self.asks(line)
                isCommanded = isCommanded || Self.said(line).map(Self.isOwnCommand) == true
                isAnswered = isAnswered || Self.answers(line)
            default: break
            }
            return (date != nil, title == nil || asked == nil || origin == nil || date == nil)
        }
        // T3 Code and other programs use the same tool. A thread is better opened where it was begun, and nobody talks to a script.
        if origin?.hasPrefix("sdk") == true { return .nobody }
        // It may have ended in a folder further in. Then its beginning says where the project is.
        let isThread = origin == "t3-code"
        if isThread, let folder, Self.filed(folder) == place { return .thread(folder) }

        var begun: String?
        begin(of: file) { line in
            origin = origin ?? line["entrypoint"] as? String
            begun = begun ?? line["cwd"] as? String
            if isThread { return begun == nil }
            switch line["type"] as? String {
            case "custom-title": title = title ?? line["customTitle"] as? String
            case "ai-title": written = written ?? line["aiTitle"] as? String
            case "summary": written = written ?? line["summary"] as? String
            default: break
            }
            isAnswered = isAnswered || Self.answers(line)
            guard let text = Self.said(line) else { return true }
            command = command ?? Self.command(text)
            isCommanded = isCommanded || Self.isOwnCommand(text)
            guard Self.asks(line) else { return true }
            isPerson = true
            first = Self.title(of: text)
            return first == nil
        }
        if origin == "t3-code" { return .thread(begun ?? folder ?? "") }
        guard origin?.hasPrefix("sdk") != true else { return .nobody }
        let last = asked.map(Self.words) ?? ""
        isCommanded = isCommanded || Self.isOwnCommand(last)
        // With a title and an answer there was something, even if nobody can tell any more what was typed. A command alone can also be
        // one of the tool itself, or a slip, and only somebody's own is answered.
        let isNamed = title != nil || written != nil
        // This one is written down the way it was typed. In a message, a `!` at the beginning is somebody's own.
        let isLast = !last.hasPrefix("!") && Self.isAsked(last)
        guard isPerson || isLast || (isNamed || isCommanded) && isAnswered else { return .nobody }
        // It looks for a session in the folder that this one is filed under. If none of them is that, it is where it began.
        let folders = [begun, moved, folder].compactMap { $0 }
        guard let home = folders.first(where: { Self.filed($0) == place }) ?? folders.first else { return .nobody }
        let names = [title.map(Self.words), written.map(Self.words), first, command, isLast ? last : nil]
        let name = names.compactMap { $0 }.first { !$0.isEmpty && !Self.hidesSecret($0) } ?? Self.untitled
        return .session(AssistantSession(.claude, id, title: name, folder: home, date: min(date ?? file.modified, now)))
    }

    static let untitled = "Without a title"

    /// What stands in tags on one line is still a title, unless it looks like a key.
    static func hidesSecret(_ title: String) -> Bool { title.hasPrefix("<") && AssistantTools.redacted(title) != title }

    /// The name Claude Code gives to the folder with the sessions of a project.
    static func filed(_ folder: String) -> String {
        String(folder.utf16.map { unit in
            let letter = Unicode.Scalar(unit).map(Character.init) ?? "-"
            return letter.isASCII && (letter.isLetter || letter.isNumber) ? letter : "-"
        })
    }

    /// What a person wrote in this line. nil when it is something else, such as what a tool gave back or a helper was told.
    private static func said(_ line: Line) -> String? {
        guard line["type"] as? String == "user", let message = line["message"] as? Line else { return nil }
        for mark in ["isMeta", "isSidechain", "isCompactSummary", "isVisibleInTranscriptOnly"] where line[mark] as? Bool == true { return nil }
        if let kind = (line["origin"] as? Line)?["kind"] as? String, kind != "human" { return nil }
        if let text = message["content"] as? String { return text }
        guard let parts = message["content"] as? [Line], !parts.isEmpty, !parts.contains(where: { $0["type"] as? String == "tool_result" }) else { return nil }
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// Whether somebody wants something in this line. A picture alone counts too.
    private static func asks(_ line: Line) -> Bool {
        guard let text = said(line) else { return false }
        let parts = (line["message"] as? Line)?["content"] as? [Line] ?? []
        return isAsked(text) || parts.contains { $0["type"] as? String == "image" }
    }

    /// Commands that tell Claude Code something about itself. Any other can be somebody's own, and those do work.
    private static let builtIn: Set = [
        "add-dir", "agents", "bug", "clear", "color", "compact", "config", "context", "copy", "cost", "desktop", "doctor", "effort", "exit", "export", "extra-usage", "fast", "feedback", "help", "hooks", "ide",
        "keybindings", "login", "logout", "mcp", "memory", "mobile", "model", "new", "output-style", "permissions", "plugin", "privacy-settings", "quit", "release-notes", "reload-plugins", "remote-control", "rename", "reset",
        "resume", "rewind", "sandbox", "settings", "skills", "stats", "status", "statusline", "tasks", "terminal-setup", "theme", "upgrade", "usage", "vim",
    ]

    private static func commandName(_ text: String) -> Substring? {
        text.prefixMatch(of: /\s*(?:<command-message>[^<]{0,200}<\/command-message>\s*)?<command-name>\/?([^<\s]{1,80})/)?.output.1 ?? text.prefix(200).wholeMatch(of: /\s*\/([\w:\-]+)\s*/)?.output.1
    }
    private static func isOwnCommand(_ text: String) -> Bool { commandName(text).map { !builtIn.contains(String($0)) } ?? false }

    /// Whether somebody has asked for something in words, whatever they look like. That is not the same as having words for a title.
    ///
    /// Commands, also those with a `!`, and an interruption are no question. The last two leave nothing here. What stands behind
    /// somebody's own command is one.
    static func isAsked(_ text: String) -> Bool {
        if commandName(text) != nil { return isOwnCommand(text) && text.contains(/<command-args>\s*[^<\s]/) }
        return !words(text, unwraps: true).isEmpty || text.contains("<pasted_content") || text.contains("[Pasted text #") || text.contains("[Image #")
    }

    /// The first words somebody typed. What is inside of tags can be a key, or something a tool has put there, so it is never shown.
    static func title(of text: String) -> String? { words(text).isEmpty ? nil : words(text) }

    /// What the tool itself says in place of an answer comes from no model, and an answer to a helper is none to anybody.
    private static func answers(_ line: Line) -> Bool {
        line["type"] as? String == "assistant" && line["isSidechain"] as? Bool != true && (line["message"] as? Line)?["model"] as? String != "<synthetic>"
    }

    // MARK: Codex

    /// The ones that were put away. Only their names are looked at.
    private func archived() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: codex.appending(path: "archived_sessions").path)) ?? []
        return Set(names.compactMap { Self.id(ofRollout: $0) })
    }

    /// `rollout-2027-01-15T08-00-00-<id>.jsonl.zst`
    private static func id(ofRollout name: String) -> String? {
        guard let end = name.range(of: ".jsonl") else { return nil }
        return UUID(uuidString: String(name[..<end.lowerBound].suffix(36)))?.uuidString.lowercased()
    }

    /// Verso can't look into these. It takes the title that Codex has written down elsewhere. Helpers rarely have one, and nothing
    /// says so when one does. The folder stays unknown.
    private func readPacked(_ file: File, _ names: [String: Name], _ archived: Set<String>, now: Date) -> Reading {
        guard let id = Self.id(ofRollout: file.url.lastPathComponent), !archived.contains(id), let name = names[id] else { return .nobody }
        var title = Self.words(name.title)
        guard !title.isEmpty else { return .nobody }
        if Self.hidesSecret(title) { title = Self.untitled }
        // It was named when it began. The file has kept the date of its last use.
        return .session(AssistantSession(.chatgpt, id, title: title, folder: "", date: min(max(name.date ?? .distantPast, file.modified), now)))
    }

    private struct Name { let title: String, date: Date? }
    /// The titles that Codex has given its threads. A later line replaces an earlier one.
    private func titles() -> [String: Name] {
        let file = codex.appending(path: "session_index.jsonl"), limit = 1024 * 1024
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        var all: [String: Name] = [:]
        for part in Self.read(file, from: size - limit, count: limit).split(separator: 0x0A) {
            guard let line = Self.line(part), let id = line["id"] as? String, let name = line["thread_name"] as? String else { continue }
            all[id.lowercased()] = Name(title: name, date: Self.date(line["updated_at"]))
        }
        return all
    }

    private func readCodex(_ file: File, _ names: [String: Name], now: Date) -> Reading {
        var id: String?, folder = "", isThread = false, isPerson = true, isAsked = false, first: String?
        begin(of: file) { line in
            guard let what = line["payload"] as? Line else { return true }
            if id == nil {
                // It introduces itself in its first line. One that doesn't can't be opened either.
                guard line["type"] as? String == "session_meta", let own = (what["id"] as? String).flatMap(UUID.init) else { isPerson = false; return false }
                (id, folder) = (own.uuidString.lowercased(), what["cwd"] as? String ?? "")
                let source = what["source"], program = what["originator"] as? String ?? ""
                isThread = program.lowercased().hasPrefix("t3")
                let isHelper = what["thread_source"] as? String == "subagent" || (source as? Line)?["subagent"] != nil
                let isScript = ["exec", "mcp"].contains(source as? String) || program == "codex_exec"
                isPerson = !isHelper && !isScript && !isThread
                return isPerson
            }
            guard let text = Self.typed(line["type"] as? String, what) else { return true }
            // The other lines can also hold what a tool has put in front of the question.
            isAsked = isAsked || line["type"] as? String == "event_msg" && Self.isAsked(text)
            first = Self.title(of: text)
            return first == nil
        }
        if isThread { return .thread(folder) }
        guard isPerson, let id else { return .nobody }
        // It names a thread after the first question, so one with a name has had one.
        guard let name = [names[id].map { Self.words($0.title) }, first].compactMap({ $0 }).first(where: { !$0.isEmpty && !Self.hidesSecret($0) }) ?? (isAsked ? Self.untitled : nil) else { return .nobody }
        var date: Date?
        end(of: file) { line in
            date = Self.date(line["timestamp"])
            return (date != nil, date == nil)
        }
        return .session(AssistantSession(.chatgpt, id, title: name, folder: folder, date: min(date ?? file.modified, now)))
    }

    private static func typed(_ type: String?, _ what: Line) -> String? {
        if type == "event_msg", what["type"] as? String == "user_message" { return what["message"] as? String }
        guard type == "response_item", what["type"] as? String == "message", what["role"] as? String == "user", let parts = what["content"] as? [Line] else { return nil }
        // The rules of the project are handed over as if somebody had typed them.
        return parts.compactMap { $0["text"] as? String }.filter { !$0.hasPrefix("# AGENTS.md instructions") }.joined(separator: "\n")
    }

    // MARK: Words

    /// What the tools wrap in tags. Others with a `-` or `_` in the name can be somebody's own.
    private static let wrappers: Set = [
        "system-reminder", "local-command-caveat", "local-command-stdout", "local-command-stderr", "command-name", "command-message", "command-args", "command-contents", "task-notification", "user-prompt-submit-hook",
        "pasted_content", "ide_opened_file", "ide_selection", "ide_diagnostics", "bash-input", "bash-stdout", "bash-stderr", "environment_context", "user_instructions", "user_shell_command", "turn_aborted", "INSTRUCTIONS", "image",
    ]

    /// Only what somebody typed, on one line: without reminders of the system, commands and pasted blocks.
    static func words(_ text: String) -> String { words(text, unwraps: false) }

    /// A block in tags of somebody's own is left out as well, unless `unwraps` is set. Then only its tags are.
    private static func words(_ text: String, unwraps: Bool) -> String {
        var rest = text[...], words = ""
        // Codex puts what was attached above the question.
        if let request = rest.range(of: "## My request for Codex:") { rest = rest[request.upperBound...] }
        rest = rest.drop(while: \.isWhitespace)
        // Names of wrappers without an end. There are few, so each is looked for once at most.
        var endless: Set<Substring> = []
        // No title is longer, whatever comes after it.
        while words.count < 400, !Task.isCancelled, let start = rest.firstIndex(of: "<") {
            words += rest[..<start].prefix(400)
            rest = rest[start...]
            guard let tag = rest.prefixMatch(of: /<([A-Za-z][A-Za-z0-9]*(?:[\-_][A-Za-z0-9]+)+|INSTRUCTIONS|image)(?:\s[^<>]{0,300})?>/) else {
                words += "<"
                rest = rest.dropFirst()
                continue
            }
            let name = tag.output.1, isWrapper = wrappers.contains(String(name))
            var end: Range<Substring.Index>?
            if isWrapper ? !endless.contains(name) : !unwraps {
                // The end of somebody's own tag is near, or it is no block. A text can have a million of them.
                let near = isWrapper ? nil : rest.utf8.index(rest.startIndex, offsetBy: 100_000, limitedBy: rest.endIndex)
                end = rest.range(of: "</\(name)>", range: rest.startIndex..<(near ?? rest.endIndex))
                if isWrapper, end == nil { endless.insert(name) }
            }
            // Somebody's own words stay, but not a whole block of them.
            if let end, isWrapper || rest[..<end.lowerBound].utf8.contains(0x0A) {
                rest = rest[end.upperBound...]
                words += " "
            } else if isWrapper, words.allSatisfy(\.isWhitespace) {
                return ""
            } else {
                words += unwraps ? " " : tag.output.0
                rest = rest[tag.range.upperBound...]
            }
        }
        words += rest.prefix(400)
        if unwraps { words.replace(/<\/[A-Za-z][\w\-]*>/, with: " ") }
        let plain = words.replacing(/\[(?:(?:Image|Pasted text) #\d+|Request interrupted by user)[^\]]*\]/, with: " ")
        return WatchJudge.clip(plain.split(whereSeparator: \.isWhitespace).joined(separator: " "), to: 160)
    }

    /// `/review the login`, for when nothing else was ever typed.
    private static func command(_ text: String) -> String? {
        guard let name = text.firstMatch(of: /<command-name>([^<]{1,80})<\/command-name>/) else { return commandName(text).map { "/\($0)" } }
        let more = text.firstMatch(of: /<command-args>([^<]{1,200})/)
        return words("\(name.output.1) \(more?.output.1 ?? "")")
    }

    // MARK: Projects

    /// What T3 Code may know a folder as, the likeliest first. Nothing for one that is gone.
    ///
    /// It only knows the folder of a project, not the copy of it that a thread may work in. The repositories in there say where
    /// they are from, whether that is the copy itself or several of them further in.
    static func projects(of folder: String) -> [String] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return [] }
        // Anywhere else, macOS might ask the user whether Verso may look in there.
        guard folder.contains("/.t3/worktrees/") else { return [folder] }
        let found = repositories(in: folder)
        // `<copy>/work/pond` comes from `<project>/work/pond`.
        let above = found.compactMap { inside, origin in inside.isEmpty ? origin : origin.hasSuffix("/" + inside) ? String(origin.dropLast(inside.count + 1)) : nil }
        var seen: Set<String> = []
        let all = (above + found.map(\.origin)).filter { !$0.isEmpty && seen.insert($0).inserted }
        return all.isEmpty ? [folder] : Array(all.prefix(6))
    }

    /// The copies of repositories in this folder, by their path in it, and where each is from.
    private static func repositories(in folder: String) -> [(inside: String, origin: String)] {
        func origin(_ place: URL) -> String? {
            let note = String(decoding: read(place.appending(path: ".git"), from: 0, count: 4096), as: UTF8.self)
            return note.firstMatch(of: /gitdir: (\/.+)\/\.git\/worktrees\//).map { String($0.output.1) }
        }
        let top = URL(filePath: folder, directoryHint: .isDirectory)
        if let own = origin(top) { return [("", own)] }
        var all: [(inside: String, origin: String)] = [], looked = 0, path = ["", "", ""]
        guard let walk = FileManager.default.enumerator(at: top, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        for case let place as URL in walk {
            looked += 1
            guard looked < 2000, all.count < 40 else { break }
            guard (try? place.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            path[walk.level - 1] = place.lastPathComponent
            if let from = origin(place) { all.append((path.prefix(walk.level).joined(separator: "/"), from)); walk.skipDescendants() }
            else if walk.level == path.count { walk.skipDescendants() }
        }
        return all
    }
}
