import Darwin
import Foundation
import Testing
@testable import VersoCore

/// How many times longer than on somebody's own Mac things may take. GitHub's are slow, and the workflow says so with VERSO_SLOW.
let slowness = ProcessInfo.processInfo.environment["VERSO_SLOW"].flatMap(Double.init) ?? 1

/// Gives every test a home folder of its own and removes it afterwards.
@MainActor
class HomeTest {
    let home: Home

    init() throws {
        home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-test-\(UUID().uuidString)", directoryHint: .isDirectory))
        try home.prepare()
    }

    deinit {
        // A test may have taken away the permission to write.
        chmod(home.root.path, 0o700)
        try? FileManager.default.removeItem(at: home.root)
    }

    /// Surviving a power cut is not the question in most tests, and thousands of real flushes would keep the disk busy.
    var flushes: Bool { false }

    func openStore() throws -> Store {
        let store = try Store(home: home)
        if !flushes { try store.db.execute("PRAGMA synchronous = OFF") }
        return store
    }
    func file(_ name: String) -> URL { home.root.appending(path: name) }
}

extension Store {
    /// Tests that set up one event directly don't need an inbox on disk.
    func receive(_ event: InboxEvent, now: Date = .now) -> (stored: Bool, alert: Alert?) {
        switch fileEvents([event], connected: [event.id], now: now)?.first {
        case .filed(let alert): (true, alert)
        case .duplicate: (true, nil)
        case .needsConnection, nil: (false, nil)
        }
    }
}

extension Inbox {
    /// For inspecting small fixtures, including what the command wrote, without starting the app.
    @discardableResult
    static func drain(_ folder: URL, handle: (InboxEvent) -> Bool) -> Bool {
        guard let names = waiting(in: folder) else { return false }
        let batch = read(names[...], in: folder)
        for file in batch.files where handle(file.event) { _ = file.remove() }
        return batch.complete
    }
}

/// The current time in whole seconds, which is what survives a trip through the database unchanged.
let thisSecond = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))

func days(_ count: Double) -> TimeInterval { count * 86400 }

/// What is on screen must be exactly what a fresh start would read from the disk.
@MainActor
func expectScreenMatchesDisk(_ store: Store, sourceLocation: SourceLocation = #_sourceLocation) throws {
    let fresh = try Store(home: store.home)
    #expect(fresh.recoveryNote == nil, sourceLocation: sourceLocation)
    #expect(store.ideas == fresh.ideas, sourceLocation: sourceLocation)
    #expect(store.projects == fresh.projects, sourceLocation: sourceLocation)
    #expect(store.columns == fresh.columns, sourceLocation: sourceLocation)
    #expect(store.issues == fresh.issues, sourceLocation: sourceLocation)
    #expect(store.people == fresh.people, sourceLocation: sourceLocation)
    #expect(store.reminders == fresh.reminders, sourceLocation: sourceLocation)
    #expect(store.watches == fresh.watches, sourceLocation: sourceLocation)
    #expect(store.alerts == fresh.alerts, sourceLocation: sourceLocation)
}

/// Waits for something to come true, instead of sleeping for a time that is either wasteful or too short.
/// `what` is only put together when it did not, so it can say how things stand by then.
@discardableResult
func eventually(_ what: @autoclosure () -> String, within seconds: Double = 20, isolation: isolated (any Actor)? = #isolation,
                sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async throws -> Bool) async rethrows -> Bool {
    // Only the time in which it could have looked counts. Other tests may keep the main thread busy for a while, and then the
    // first look after that is not the moment to give up.
    var waited = Duration.zero, last = ContinuousClock.now
    while try await !condition() {
        let now = ContinuousClock.now
        waited += min(now - last, .milliseconds(100))
        last = now
        if waited > .seconds(seconds * slowness) {
            Issue.record("Still waiting after \(Int(seconds * slowness)) s: \(what())", sourceLocation: sourceLocation)
            return false
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// Ends this process the hard way, for use in exit tests. `kill` returns before the signal lands, so wait for it.
func dieNow() -> Never {
    kill(getpid(), SIGKILL)
    while true { pause() }
}

/// Random numbers that are the same on every run, so a failure can be repeated.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Collects things from several threads.
final class Collector<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []
    func add(_ item: Element) { lock.withLock { items.append(item) } }
    func add(contentsOf more: [Element]) { lock.withLock { items += more } }
    var all: [Element] { lock.withLock { items } }
    var count: Int { lock.withLock { items.count } }
    func removeAll() { lock.withLock { items = [] } }
}

/// The command-line tool that was built along with these tests.
func versoCommand() throws -> URL {
    var info = Dl_info()
    try #require(dladdr(#dsohandle, &info) != 0)
    var folder = URL(filePath: String(cString: info.dli_fname))
    for _ in 0..<6 {
        folder.deleteLastPathComponent()
        let tool = folder.appending(path: "verso-cli")
        if FileManager.default.isExecutableFile(atPath: tool.path) { return tool }
    }
    throw CheckProblem("verso-cli was not built. Run: swift build --build-tests")
}

/// Runs a program to the end without a shell and returns what it said.
@discardableResult
func launch(_ program: URL, _ arguments: [String], environment: [String: String] = [:], input: String? = nil) throws -> (status: Int32, out: String, err: String) {
    let process = Process(), out = Pipe(), err = Pipe(), typed = Pipe()
    process.executableURL = program
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    process.standardOutput = out
    process.standardError = err
    process.standardInput = input == nil ? FileHandle.nullDevice : typed
    try process.run()
    if let input {
        try typed.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try typed.fileHandleForWriting.close()
    }
    let text = out.fileHandleForReading.readDataToEndOfFile(), problems = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: text, as: UTF8.self), String(decoding: problems, as: UTF8.self))
}
