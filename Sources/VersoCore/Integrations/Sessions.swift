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
        // The Claude app shows a session it knows, and takes over one from the command line.
        if assistant == .claude { return [URL(string: "claude://resume?session=\(session)")].compactMap { $0 } }
        return assistant.links(session: session, link: link, question: "")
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
    public init(_ all: [AssistantSession] = [], problem: String? = nil) { (self.all, self.problem) = (all, problem) }

    /// More than anybody looks through, and no older than anybody remembers.
    static let most = 200, age: TimeInterval = 60 * 86_400

    /// Each one once, the latest first.
    static func sorted(_ all: [AssistantSession], now: Date) -> [AssistantSession] {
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

    struct Found { var sessions: [AssistantSession] = [], threadFolders: [String] = [] }

    /// How many files of one tool are opened at most, and how much is read of one that hides its first question behind a picture.
    private static let files = 600, listed = 20_000, ends = [16 * 1024, 256 * 1024, 4 * 1024 * 1024], tail = 64 * 1024

    func look(now: Date = .now) -> Found {
        var found = Found()
        let rooms = Set([room.path, room.resolvingSymlinksInPath().path].map(Self.plain))
        let names = titles()
        let places: [(Assistant, URL, Int)] = [(.claude, claude.appending(path: "projects"), 2), (.chatgpt, codex.appending(path: "sessions"), 4)]
        for (assistant, folder, depth) in places {
            var kept: [String: AssistantSession] = [:]
            for file in list(folder, depth: depth, now: now).prefix(Self.files) {
                guard !Task.isCancelled else { return found }
                // Nothing in a file is newer than the file. So once there are enough, the rest can't be among them.
                if kept.count >= AssistantSessions.most, kept.values.map(\.date).sorted(by: >)[AssistantSessions.most - 1] >= file.modified { break }
                let one = autoreleasepool { assistant == .claude ? readClaude(file, now: now) : readCodex(file, names, now: now) }
                switch one {
                case .session(let session):
                    let folder = Self.plain(session.folder)
                    let isOwn = rooms.contains { folder == $0 || folder.hasPrefix($0 + "/") }
                    guard !isOwn, now.timeIntervalSince(session.date) < AssistantSessions.age, session.date > kept[session.id]?.date ?? .distantPast else { continue }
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

    private struct File { let url: URL, modified: Date, size: Int }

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
            guard walk.level == depth, facts.isRegularFile == true, url.pathExtension == "jsonl", let modified = facts.contentModificationDate else { continue }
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

    /// The last lines, the very last one first. What the first one of them has lost at its beginning is no JSON any more.
    private func end(of file: File) -> [Data] {
        Self.read(file.url, from: file.size - Self.tail, count: Self.tail).split(separator: 0x0A).reversed()
    }

    /// Goes through the first lines, and further in only as long as something is missing.
    private func begin(of file: File, _ take: (Line) -> Bool) {
        var done = 0
        for size in Self.ends {
            let data = Self.read(file.url, from: done, count: size - done)
            guard let last = data.lastIndex(of: 0x0A) else {
                if file.size <= size { if let line = Self.line(data) { _ = take(line) }; return }
                continue
            }
            for part in data[...last].split(separator: 0x0A) { if let line = Self.line(part), !take(line) { return } }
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
        var origin: String?, date: Date?, folder: String?, moved: String?, isPerson = false

        for part in end(of: file) {
            guard let line = Self.line(part) else { continue }
            switch line["type"] as? String {
            case "custom-title": title = title ?? line["customTitle"] as? String
            case "ai-title": written = written ?? line["aiTitle"] as? String
            case "last-prompt": asked = asked ?? line["lastPrompt"] as? String
            case "relocated": moved = moved ?? line["relocatedCwd"] as? String
            case "user", "assistant":
                (origin, folder) = (origin ?? line["entrypoint"] as? String, folder ?? line["cwd"] as? String)
                date = date ?? Self.date(line["timestamp"])
                if Self.said(line) != nil { isPerson = true }
            default: break
            }
            if title != nil, asked != nil, origin != nil, date != nil { break }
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
            guard let text = Self.said(line) else { return true }
            isPerson = true
            date = date ?? Self.date(line["timestamp"])
            let words = Self.words(text)
            if !words.isEmpty { first = words; return false }
            command = command ?? Self.command(text)
            return true
        }
        if origin == "t3-code" { return .thread(begun ?? folder ?? "") }
        guard origin?.hasPrefix("sdk") != true else { return .nobody }
        let last = asked.map(Self.words) ?? ""
        guard isPerson || !last.isEmpty else { return .nobody }
        // It looks for a session in the folder that this one is filed under.
        let folders = [begun, moved, folder].compactMap { $0 }
        guard let home = folders.first(where: { Self.filed($0) == place }) ?? moved ?? folders.last else { return .nobody }
        let names = [title.map(Self.words), written.map(Self.words), first, command, last]
        let name = names.compactMap { $0 }.first { !$0.isEmpty } ?? Self.untitled
        return .session(AssistantSession(.claude, id, title: name, folder: home, date: min(date ?? file.modified, now)))
    }

    static let untitled = "Without a title"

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

    // MARK: Codex

    /// The titles that Codex has given its threads. A later line replaces an earlier one.
    private func titles() -> [String: String] {
        let file = codex.appending(path: "session_index.jsonl"), limit = 1024 * 1024
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        var all: [String: String] = [:]
        for part in Self.read(file, from: size - limit, count: limit).split(separator: 0x0A) {
            guard let line = Self.line(part), let id = line["id"] as? String, let name = line["thread_name"] as? String else { continue }
            all[id.lowercased()] = name
        }
        return all
    }

    private func readCodex(_ file: File, _ names: [String: String], now: Date) -> Reading {
        var id: String?, folder = "", isThread = false, isPerson = true, first: String?
        begin(of: file) { line in
            guard let what = line["payload"] as? Line else { return true }
            if id == nil {
                // It introduces itself in its first line. One that doesn't can't be opened either.
                guard line["type"] as? String == "session_meta", let own = what["id"] as? String, UUID(uuidString: own) != nil else { isPerson = false; return false }
                (id, folder) = (own.lowercased(), what["cwd"] as? String ?? "")
                let source = what["source"], program = what["originator"] as? String ?? ""
                isThread = program.hasPrefix("t3")
                let isHelper = what["thread_source"] as? String == "subagent" || (source as? Line)?["subagent"] != nil
                let isScript = ["exec", "mcp"].contains(source as? String) || program == "codex_exec"
                isPerson = !isHelper && !isScript && !isThread
                return isPerson
            }
            guard let text = Self.typed(line["type"] as? String, what) else { return true }
            let words = Self.words(text)
            if !words.isEmpty { first = words }
            return first == nil
        }
        if isThread { return .thread(folder) }
        guard isPerson, let id else { return .nobody }
        // It names a thread after the first question, so one with a name has had one.
        guard let name = [names[id].map(Self.words), first].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return .nobody }
        let date = end(of: file).lazy.compactMap { Self.date(Self.line($0)?["timestamp"]) }.first
        return .session(AssistantSession(.chatgpt, id, title: name, folder: folder, date: min(date ?? file.modified, now)))
    }

    private static func typed(_ type: String?, _ what: Line) -> String? {
        if type == "event_msg", what["type"] as? String == "user_message" { return what["message"] as? String }
        guard type == "response_item", what["type"] as? String == "message", what["role"] as? String == "user", let parts = what["content"] as? [Line] else { return nil }
        // The rules of the project are handed over as if somebody had typed them.
        return parts.compactMap { $0["text"] as? String }.filter { !$0.hasPrefix("# AGENTS.md instructions") }.joined(separator: "\n")
    }

    // MARK: Words

    /// Only what somebody typed, on one line: without reminders of the system, commands and pasted blocks. The tools wrap all of
    /// those in tags with a `-` or `_` in the name.
    static func words(_ text: String) -> String {
        var rest = text[...], words = ""
        // Codex puts what was attached above the question.
        if let request = rest.range(of: "## My request for Codex:") { rest = rest[request.upperBound...] }
        rest = rest.drop(while: \.isWhitespace)
        // No title is longer, whatever comes after it.
        while words.count < 400, let start = rest.firstIndex(of: "<") {
            words += rest[..<start].prefix(400)
            rest = rest[start...]
            guard let tag = rest.prefixMatch(of: /<([A-Za-z][A-Za-z0-9]*(?:[\-_][A-Za-z0-9]+)+|INSTRUCTIONS|image)(?:\s[^<>]{0,300})?>/) else {
                words += "<"
                rest = rest.dropFirst()
                continue
            }
            if let end = rest.range(of: "</\(tag.output.1)>") { rest = rest[end.upperBound...]; words += " " }
            // One without an end is somebody's own word, unless everything begins with it.
            else if words.allSatisfy(\.isWhitespace) { return "" }
            else { words += tag.output.0; rest = rest[tag.range.upperBound...] }
        }
        words += rest.prefix(400)
        let plain = words.replacing(/\[(?:Image|Pasted text) #\d+[^\]]*\]/, with: " ")
        return WatchJudge.clip(plain.split(whereSeparator: \.isWhitespace).joined(separator: " "), to: 160)
    }

    /// `/review the login`, for when nothing else was ever typed.
    private static func command(_ text: String) -> String? {
        guard let name = text.firstMatch(of: /<command-name>([^<]{1,80})<\/command-name>/) else { return nil }
        let more = text.firstMatch(of: /<command-args>([^<]{1,200})/)
        return words("\(name.output.1) \(more?.output.1 ?? "")")
    }

    /// T3 Code only knows the folder of a project, not the copy of it that a thread may work in. That one says where it is from.
    static func project(of folder: String) -> String {
        guard folder.contains("/.t3/worktrees/") else { return folder }
        let note = String(decoding: read(URL(filePath: folder).appending(path: ".git"), from: 0, count: 4096), as: UTF8.self)
        guard let found = note.firstMatch(of: /gitdir: (\/.+)\/\.git\/worktrees\//) else { return folder }
        return String(found.output.1)
    }
}
