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
    /// How many folders T3 Code couldn't place, and where Verso has looked.
    private(set) var leftOut = 0
    /// How many folders were more than Verso asks about.
    private(set) var beyond = 0
    /// The folders that didn't answer.
    private(set) var silent: [String] = []
    private(set) var places: [String] = []
    private(set) var isLooking = false
    /// Whether the page shows them instead of Verso's own chats.
    ///
    /// Right after somebody has signed in, T3 Code may not be running yet. Then a click on the page asks it again.
    var isShown = false { didSet { if isShown, !oldValue, !hasLooked || problem != nil { look() } } }
    /// Whether the pointer is over the list. Somebody may be about to click, so nothing moves until it has left.
    @ObservationIgnored var isAimedAt = false {
        didSet {
            guard !isAimedAt, let found = waiting else { return }
            (waiting, isWaiting) = (nil, false)
            take(found)
        }
    }
    @ObservationIgnored private var waiting: AssistantSessions?
    /// Something new is ready for when the pointer leaves the list.
    private(set) var isWaiting = false
    var text = ""
    /// Only those of one app. nil is all of them.
    var app: Assistant?
    /// The first seconds after the start belong to what somebody is waiting for.
    @ObservationIgnored var patience = Duration.seconds(20)
    /// Where the files for the terminal are, for the moment that they are needed.
    @ObservationIgnored var scripts = FileManager.default.temporaryDirectory.appending(path: "Verso Terminal", directoryHint: .isDirectory)
    /// How long one waits for a terminal that is slow to start.
    @ObservationIgnored var scriptAge = Duration.seconds(60)
    @ObservationIgnored private var hasLooked = false
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var lookedOn: Date?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var opened: (id: String, at: Date)?

    init(prefs: Preferences, line: any AssistantLine) { (self.prefs, self.line) = (prefs, line) }

    static let sources: [Assistant] = [.claude, .chatgpt, .t3code]
    var isOn: Bool { prefs.isOn(.ask) && prefs.findsSessions }

    /// What to say above the list.
    var warning: String? {
        if let problem { return problem }
        guard let first = silent.first else { return nil }
        return silent.count == 1 ? "The folder “\(URL(filePath: first).lastPathComponent)” doesn’t answer, so its threads may be missing." : "\(silent.count) folders don’t answer, so their threads may be missing."
    }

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
    func lookDaily(now: Date = .now) {
        guard isOn, !isAsleep, looking == nil, lookedOn != Self.day(now) else { return }
        look(after: patience, now: now)
    }
    private static func day(_ now: Date) -> Date { Calendar.autoupdatingCurrent.startOfDay(for: now) }

    /// Midnight also comes with the lid closed, and macOS wakes up by itself now and then. That is no time to read anything. What
    /// was being looked up is looked up again after waking.
    func sleep() {
        isAsleep = true
        // Also one that somebody has asked for, on a day that already had its own.
        if looking != nil { lookedOn = nil }
        looking?.cancel()
        (isLooking, looking) = (false, nil)
    }
    func wake() { isAsleep = false }

    /// One look at a time: what is under way is as good as a new one. One that only waits for its time begins now.
    func look(after wait: Duration = .zero, now: Date = .now) {
        guard isOn, !isLooking, Self.sources.contains(where: line.isHere) else { return }
        looking?.cancel()
        isLooking = wait == .zero
        looking = Task(priority: .utility) { [weak self, line, prefs] in
            if wait > .zero { try? await Task.sleep(for: wait, tolerance: wait / 5) }
            guard !Task.isCancelled else { return }
            self?.isLooking = true
            for await found in line.sessions(in: prefs.askFolders) {
                guard let self, !Task.isCancelled else { return }
                take(found)
            }
            guard let self, !Task.isCancelled else { return }
            (isLooking, hasLooked, lookedOn, looking) = (false, true, Self.day(now), nil)
        }
    }

    private func take(_ found: AssistantSessions) {
        var new = found.all
        // Until T3 Code has answered for all of them, the threads from before are still the best there is.
        let here = Set(new.map(\.id)), isPart = !found.isComplete || found.problem != nil
        new += all.filter { $0.assistant == .t3code && !here.contains($0.id) && (isPart || found.silent.contains($0.folder)) }
        new = AssistantSessions.sorted(new, now: .now)
        // The newest one holds everything that came before it.
        if isAimedAt, !all.isEmpty, new.map(\.id) != all.map(\.id) || found.isComplete && (found.problem != problem || found.silent != silent) {
            (waiting, isWaiting) = (found, true)
            return
        }
        (waiting, isWaiting) = (nil, false)
        all = new
        if !found.places.isEmpty { places = found.places }
        if found.isComplete { (problem, leftOut, beyond, silent) = (found.problem, found.leftOut, found.beyond, found.silent) }
        if let app, !apps.contains(app) { self.app = nil }
    }

    /// Takes away what a terminal never opened, or what was left when Verso ended.
    func tidy() async {
        let age = TimeInterval(scriptAge.components.seconds)
        await Task.detached(priority: .background) { [scripts] in
            let files = FileManager.default, key = URLResourceKey.contentModificationDateKey
            for file in (try? files.contentsOfDirectory(at: scripts, includingPropertiesForKeys: [key])) ?? [] {
                guard let made = try? file.resourceValues(forKeys: [key]).contentModificationDate, Date.now.timeIntervalSince(made) >= age else { continue }
                try? files.removeItem(at: file)
            }
        }.value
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
        (all, problem, leftOut, beyond, silent, isLooking, hasLooked, lookedOn, looking) = ([], nil, 0, 0, [], false, false, nil, nil)
        (text, app, isShown, waiting, isWaiting) = ("", nil, false, nil, false)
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
            let links = session.links
            guard !links.isEmpty else { return say("\(session.app) didn’t say where this is. Look for it there.") }
            for link in links {
                guard let found = app(link) else { continue }
                // A page in the browser, or the app itself. Not `visit`, which writes down where it went.
                let isPage = link.scheme?.lowercased().hasPrefix("http") == true
                guard isPage || found.id.hasPrefix(session.assistant.maker) else { continue }
                // One that failed may still come up late, so nothing else is tried after it.
                if await !launch(link, isPage ? nil : found.place) { say("\(session.app) didn’t open. Try again in a moment.") }
                return
            }
            guard session.command != nil else { return say("\(session.assistant.title) can’t be opened. Is its app still there?") }
            guard let tool = tool(session.assistant) else { return say("Claude Code can’t be opened. Is it still on this Mac?") }
            let file = await Self.write(session.script(tool), in: ask.sessions.scripts)
            if let file, await launch(file, nil) {
                // It removes itself when it runs. What a terminal hasn't opened by then, it won't.
                try? await Task.sleep(for: ask.sessions.scriptAge)
                try? FileManager.default.removeItem(at: file)
                return
            }
            if let file { try? FileManager.default.removeItem(at: file) }
            say("The terminal didn’t open. Right-click to copy the command instead.")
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
    @concurrent private static func write(_ script: String, in folder: URL) async -> URL? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(path: "Claude Code \(UUID().uuidString.prefix(8)).command")
        let isThere = FileManager.default.createFile(atPath: file.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700])
        return isThere ? file : nil
    }
}
