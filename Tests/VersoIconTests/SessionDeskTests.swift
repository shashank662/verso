import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

/// Answers when a test says so.
private final class SlowLine: AssistantLine {
    let here: Set<Assistant>
    private let mouths = Mutex<[AsyncStream<AssistantSessions>.Continuation]>([])
    init(_ here: Set<Assistant> = [.claude]) { self.here = here }
    var looks: Int { mouths.withLock { $0.count } }
    func say(_ found: AssistantSessions) {
        let mouth = mouths.withLock { $0.last }
        mouth?.yield(found)
        if found.isComplete { mouth?.finish() }
    }

    func sessions(in places: [String]) -> AsyncStream<AssistantSessions> {
        let (words, mouth) = AsyncStream.makeStream(of: AssistantSessions.self)
        mouths.withLock { $0.append(mouth) }
        return words
    }
    func isHere(_ assistant: Assistant) -> Bool { here.contains(assistant) }
    func isSignedIn(_ assistant: Assistant) async -> Bool? { nil }
    func threads(in place: String) async -> Result<[AssistantThread], CheckProblem> { .success([]) }
    func said(in session: String) async -> [AssistantThread.Said]? { nil }
    func find(_ question: AssistantQuestion, since: Date, known: Set<String>) async -> AssistantFind { .nowhere }
    func ask(_ question: AssistantQuestion, heard: @escaping Heard) async {}
    func follow(_ session: String, run: String, heard: @escaping Heard) async {}
}

@Suite("The desk with the sessions that are there already")
@MainActor
final class SessionDeskTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-sessiondesk-\(UUID())", directoryHint: .isDirectory))
    private let store: Store, prefs: Preferences

    init() throws {
        store = try Store(home: home)
        prefs = Preferences(store: store)
    }
    deinit { try? FileManager.default.removeItem(at: home.root) }

    private func desk(_ line: SlowLine) -> SessionDesk {
        let desk = SessionDesk(prefs: prefs, line: line)
        desk.patience = .milliseconds(1)
        return desk
    }
    private func waitFor(_ ready: () -> Bool) async throws {
        // Other tests can keep the main actor busy for many seconds.
        let deadline = ContinuousClock.now + .seconds(60)
        while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        try #require(ready())
    }
    private func one(_ who: Assistant, _ id: String, ago: TimeInterval = 60) -> AssistantSession { AssistantSession(who, id, title: id, folder: "/x", date: .now.addingTimeInterval(-ago)) }
    private func idle() async throws { try await Task.sleep(for: .milliseconds(60)) }

    @Test func threadsOfYesterdayStayWhenT3CodeDoesNotAnswer() async throws {
        let line = SlowLine(), desk = desk(line)
        desk.look()
        try await waitFor { line.looks == 1 }
        line.say(.init([one(.claude, "c-1", ago: 10), one(.t3code, "t-1", ago: 20), one(.t3code, "t-2", ago: 30)]))
        try await waitFor { !desk.isLooking && desk.all.count == 3 }
        desk.look()
        try await waitFor { line.looks == 2 }
        line.say(.init([one(.claude, "c-2", ago: 5)], isComplete: false))
        try await waitFor { desk.all.contains { $0.session == "c-2" } }
        #expect(desk.all.map(\.session) == ["c-2", "t-1", "t-2"], "they don’t come and go while T3 Code is being asked: \(desk.all.map(\.session))")
        // It broke off after the first project.
        line.say(.init([one(.claude, "c-2", ago: 5), one(.t3code, "t-1", ago: 1)], problem: "T3 Code isn’t running."))
        try await waitFor { !desk.isLooking }
        #expect(desk.all.map(\.session) == ["t-1", "c-2", "t-2"] && desk.problem != nil, "\(desk.all.map(\.session))")
        desk.look()
        try await waitFor { line.looks == 3 }
        line.say(.init([one(.t3code, "t-2")]))
        try await waitFor { !desk.isLooking }
        #expect(desk.all.map(\.session) == ["t-2"], "once it answers, only what it says counts")
    }

    @Test func openingThePageDoesNotStartOver() async throws {
        let line = SlowLine(), desk = desk(line)
        desk.look()
        try await waitFor { line.looks == 1 }
        desk.isShown = true
        desk.look()
        try await idle()
        #expect(line.looks == 1, "it goes on with the look that is under way")
        line.say(.init([one(.claude, "c-1")], problem: "T3 Code isn’t running.", isComplete: false))
        try await waitFor { desk.all.count == 1 }
        #expect(desk.isLooking, "Claude Code and Codex are there while T3 Code is still being asked")
        desk.isShown = false
        desk.isShown = true
        try await idle()
        #expect(line.looks == 1)
        line.say(.init([one(.claude, "c-1")]))
        try await waitFor { !desk.isLooking }
    }

    @Test func nobodyLooksForSomebodyWithoutTheseTools() async throws {
        let line = SlowLine([.antigravity]), desk = desk(line)
        desk.lookDaily(); desk.look(); desk.isShown = true; desk.turn(on: true)
        try await idle()
        #expect(line.looks == 0 && !desk.isLooking)
    }

    @Test func onceADayAndNotAsleep() async throws {
        let line = SlowLine(), desk = desk(line), monday = Date(timeIntervalSince1970: 1_800_000_000), tuesday = monday.addingTimeInterval(86_400)
        desk.lookDaily(now: monday); desk.lookDaily(now: monday)
        try await waitFor { line.looks == 1 }
        line.say(.init([one(.claude, "c-1")]))
        try await waitFor { !desk.isLooking && !desk.all.isEmpty }
        desk.lookDaily(now: monday)
        try await idle()
        #expect(line.looks == 1, "once a day")
        // Midnight comes while the lid is closed.
        desk.sleep()
        desk.lookDaily(now: tuesday)
        try await idle()
        #expect(line.looks == 1, "nobody looks while the Mac sleeps")
        desk.wake(); desk.lookDaily(now: tuesday)
        try await waitFor { line.looks == 2 }
        // The lid is closed in the middle of it.
        desk.sleep()
        #expect(!desk.isLooking && desk.all.map(\.session) == ["c-1"])
        desk.wake(); desk.lookDaily(now: tuesday)
        try await waitFor { line.looks == 3 }
        line.say(.init([one(.claude, "c-2")]))
        try await waitFor { desk.all.map(\.session) == ["c-2"] }
        desk.forget()
    }

    /// The press of the round arrow is not lost when the lid closes right after it.
    @Test func aLookByHandIsRepeatedAfterSleep() async throws {
        let line = SlowLine(), desk = desk(line), today = Date.now
        desk.lookDaily(now: today)
        try await waitFor { line.looks == 1 }
        line.say(.init([one(.claude, "c-1")]))
        try await waitFor { !desk.isLooking && !desk.all.isEmpty }
        desk.look(now: today)
        try await waitFor { line.looks == 2 }
        desk.sleep(); desk.wake(); desk.lookDaily(now: today)
        try await waitFor { line.looks == 3 }
        line.say(.init([one(.claude, "c-2")]))
        try await waitFor { desk.all.map(\.session) == ["c-2"] && !desk.isLooking }
        // With nothing under way there is nothing to repeat.
        desk.sleep(); desk.wake(); desk.lookDaily(now: today)
        try await idle()
        #expect(line.looks == 3)
    }

    @Test func nothingMovesUnderThePointer() async throws {
        let line = SlowLine(), desk = desk(line)
        desk.isAimedAt = true
        desk.look()
        try await waitFor { line.looks == 1 }
        line.say(.init([one(.claude, "c-1", ago: 50)], isComplete: false))
        try await waitFor { desk.all.count == 1 }    // nobody can aim at an empty list
        line.say(.init([one(.claude, "c-1", ago: 50), one(.t3code, "t-1", ago: 5)], problem: "T3 Code isn’t running.", leftOut: 2, beyond: 1))
        try await waitFor { !desk.isLooking }
        #expect(desk.all.map(\.session) == ["c-1"] && desk.problem == nil && desk.leftOut == 0 && desk.beyond == 0, "a line above or below would move them as well")
        #expect(desk.isWaiting, "which the page says")
        desk.isAimedAt = false
        #expect(desk.all.map(\.session) == ["t-1", "c-1"] && desk.problem != nil && desk.leftOut == 2 && desk.beyond == 1, "all of it, once the pointer is somewhere else")
        // Only the newest that waited counts, and none after it was switched off.
        desk.isAimedAt = true
        desk.look()
        try await waitFor { line.looks == 2 }
        line.say(.init([one(.claude, "c-2")], isComplete: false))
        line.say(.init([one(.claude, "c-3")]))
        try await waitFor { !desk.isLooking }
        #expect(desk.all.map(\.session) == ["t-1", "c-1"])
        desk.isAimedAt = false
        #expect(desk.all.map(\.session) == ["c-3"] && !desk.isWaiting, "\(desk.all.map(\.session))")
        // Nothing would move, so there is nothing to wait for.
        desk.isAimedAt = true
        desk.look()
        try await waitFor { line.looks == 3 }
        line.say(.init([one(.claude, "c-3", ago: 1)]))
        try await waitFor { !desk.isLooking }
        #expect(!desk.isWaiting)
        desk.isAimedAt = true
        desk.look()
        try await waitFor { line.looks == 4 }
        line.say(.init([one(.claude, "c-4")]))
        try await waitFor { !desk.isLooking }
        desk.forget()
        desk.isAimedAt = false
        #expect(desk.all.isEmpty)
    }

    @Test func onlyASilentFolderKeepsItsThreads() async throws {
        let line = SlowLine(), desk = desk(line)
        var here = one(.t3code, "here", ago: 5), there = one(.t3code, "there", ago: 9)
        (here.folder, there.folder) = ("/a/here", "/Volumes/there")
        desk.look()
        try await waitFor { line.looks == 1 }
        line.say(.init([here, there]))
        try await waitFor { !desk.isLooking }
        desk.look()
        try await waitFor { line.looks == 2 }
        line.say(.init([], silent: ["/Volumes/there"]))
        try await waitFor { !desk.isLooking }
        #expect(desk.all.map(\.session) == ["there"] && desk.warning?.contains("“there” doesn’t answer") == true, "the other one was put away")
    }

    @Test func leftoversForTheTerminalGo() async throws {
        let line = SlowLine(), desk = desk(line), files = FileManager.default
        desk.scripts = home.root.appending(path: "Terminal", directoryHint: .isDirectory)
        try files.createDirectory(at: desk.scripts, withIntermediateDirectories: true)
        let old = desk.scripts.appending(path: "old.command"), new = desk.scripts.appending(path: "new.command")
        for file in [old, new] { try Data().write(to: file) }
        try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-61)], ofItemAtPath: old.path)
        await desk.tidy()
        #expect(!files.fileExists(atPath: old.path) && files.fileExists(atPath: new.path), "a terminal may still be starting for the new one")
    }
}

/// Whatever a test forgets to replace, nothing comes up on somebody's screen.
@Suite("The door to other apps")
@MainActor
struct OutsideTests {
    @Test func isShutUntilTheAppOpensIt() async throws {
        #expect(!Outside.isOpen)
        // Nothing below asks macOS while that holds.
        try #require(!Outside.isOpen)
        let link = try #require(URL(string: "https://example.com/verso"))
        #expect(!Outside.open(link))
        #expect(await !Outside.open(link, in: nil))
        #expect(await !Outside.start(link))
    }

    @Test func nobodyGoesAroundIt() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/VersoUI").standardizedFileURL
        var around: Set<String> = []
        for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil) ?? .init() where file.pathExtension == "swift" && file.lastPathComponent != "Outside.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains(/NSWorkspace\.shared\.(open|activateFileViewer|selectFile)/) { around.insert(file.lastPathComponent) }
        }
        #expect(around.isEmpty, "\(around)")
    }
}
