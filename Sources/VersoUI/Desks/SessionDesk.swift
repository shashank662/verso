import AppKit
import Observation
import VersoCore

/// The sessions that Claude Code, Codex and T3 Code have on this Mac already.
///
/// They are looked up once after the start and then once a day, and stay in memory: titles are what somebody typed. Nothing in
/// here is handed to the `Store`, so it can't get into the database, a backup, the search or a sync, nor to the iPhone.
@MainActor @Observable
final class SessionDesk {
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private let line: any AssistantLine

    private(set) var all: [AssistantSession] = []
    /// Why some of them are missing.
    private(set) var problem: String?
    private(set) var isLooking = false
    /// Whether the page shows them instead of Verso's own chats.
    ///
    /// Right after somebody has signed in, T3 Code may not be running yet. Then a click on the page asks it again.
    var isShown = false { didSet { if isShown, !oldValue, !hasLooked || problem != nil { look() } } }
    var text = ""
    /// Only those of one app. nil is all of them.
    var app: Assistant?
    /// The first seconds after the start belong to what somebody is waiting for.
    @ObservationIgnored var patience = Duration.seconds(20)
    @ObservationIgnored private var hasLooked = false
    @ObservationIgnored private var looking: Task<Void, Never>?

    @ObservationIgnored private var opened: (id: String, at: Date)?

    init(prefs: Preferences, line: any AssistantLine) { (self.prefs, self.line) = (prefs, line) }

    static let sources: [Assistant] = [.claude, .chatgpt, .t3code]
    var isOn: Bool { prefs.isOn(.ask) && prefs.findsSessions }

    /// The apps there is something from.
    var apps: [Assistant] { Self.sources.filter { who in all.contains { $0.assistant == who } } }
    var shown: [AssistantSession] {
        let words = text.split(whereSeparator: \.isWhitespace)
        return all.filter { one in
            (app == nil || one.assistant == app) && words.allSatisfy { one.title.localizedStandardContains($0) || one.folderName.localizedStandardContains($0) }
        }
    }

    func turn(on: Bool) {
        prefs.findsSessions = on
        if on { look() } else { forget() }
    }

    /// A while after the start, and once on every new day.
    func lookLater() {
        guard isOn, looking == nil else { return }
        look(after: patience)
    }

    func look(after wait: Duration = .zero) {
        guard isOn else { return }
        looking?.cancel()
        isLooking = wait == .zero
        looking = Task(priority: .utility) { [weak self, line, prefs] in
            if wait > .zero { try? await Task.sleep(for: wait, tolerance: wait / 5) }
            guard !Task.isCancelled else { return }
            self?.isLooking = true
            let found = await line.sessions(in: prefs.askFolders)
            guard let self, !Task.isCancelled else { return }
            (all, problem, isLooking, hasLooked, looking) = (found.all, found.problem, false, true, nil)
            if let app, !apps.contains(app) { self.app = nil }
        }
    }

    /// The second half of a double click would open another terminal.
    func isNews(_ session: AssistantSession, now: Date = .now) -> Bool {
        if let opened, opened.id == session.id, abs(now.timeIntervalSince(opened.at)) < NSEvent.doubleClickInterval { return false }
        opened = (session.id, now)
        return true
    }

    /// Switched off, or Verso is about to end.
    func forget() {
        looking?.cancel()
        (all, problem, isLooking, hasLooked, looking) = ([], nil, false, false, nil)
        (text, app, isShown) = ("", nil, false)
    }
}

extension AssistantSession {
    /// These are about the app that somebody worked in, and not about whom Verso asks.
    static func app(_ assistant: Assistant) -> String { switch assistant { case .claude: "Claude Code"; case .chatgpt: "Codex"; default: assistant.title } }
    var app: String { Self.app(assistant) }
}

extension AppModel {
    /// Opens a session where it lives. Verso doesn't go on with it by itself: what it asks Claude and Codex runs without their tools.
    func open(_ session: AssistantSession) {
        guard ask.sessions.isNews(session) else { return }
        Task {
            // A folder on a server that is gone can take a while to say so.
            if session.assistant == .claude, await !Self.isFolder(session.folder) {
                return say("The folder “\(session.folderName)” isn’t there any more, so Claude Code can’t go on with this.")
            }
            for link in session.links {
                guard let found = app(link) else { continue }
                // Not `visit`, which writes down where it went.
                if link.scheme == "https" { return browse(link) }
                if found.id.hasPrefix(session.assistant.maker) { return visitIn(link, found.place) }
            }
            guard session.command != nil else { return say("\(session.assistant.title) can’t be opened. Is its app still there?") }
            guard let tool = tool(session.assistant) else { return say("Claude Code can’t be opened. Is it still on this Mac?") }
            guard let file = await Self.write(session.script(tool)) else { return say("I couldn’t open a terminal. Right-click it to copy the command instead.") }
            browse(file)
        }
    }

    /// Marked as private, so that neither Verso's own list of copies nor another one keeps it.
    func copyCommand(_ session: AssistantSession) {
        guard let command = session.command else { return }
        _ = notebook.board.putPrivately(command)
        say("Command copied. Paste it into a terminal.")
    }

    @concurrent private static func isFolder(_ path: String) async -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Whichever terminal somebody uses opens such a file by itself. No permission is needed for that. It holds a folder and a
    /// number, never a title, and removes itself when it runs.
    @concurrent private static func write(_ script: String) async -> URL? {
        let file = FileManager.default.temporaryDirectory.appending(path: "Claude Code \(UUID().uuidString.prefix(8)).command")
        let isThere = FileManager.default.createFile(atPath: file.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700])
        return isThere ? file : nil
    }
}
