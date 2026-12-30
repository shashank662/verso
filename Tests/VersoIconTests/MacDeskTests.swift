import AppKit
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

/// The looks at a made-up Mac, and nothing is ever ended.
@Suite("This Mac") @MainActor
struct MacDeskTests {
    private final class Fake: Sendable {
        struct State { var clock = 0.0, date = 1e9, worked = 0.0, step = 60.0, processes: [MacProcess] = [], looks = 0 }
        let state = Mutex(State())
        func read() -> MacReading {
            state.withLock { now in
                now.looks += 1; now.clock += now.step; now.date += now.step; now.worked += now.step
                return MacReading(date: Date(timeIntervalSince1970: now.date), clock: now.clock, worked: now.worked, cores: 10, processes: now.processes)
            }
        }
        var looks: Int { state.withLock { $0.looks } }
        func set(_ processes: [MacProcess]) { state.withLock { $0.processes = processes } }
        func sleep(_ seconds: Double) { state.withLock { $0.date += seconds } }
        func pace(_ seconds: Double) { state.withLock { $0.step = seconds } }
    }
    private final class Ended { var calls: [(asked: [Int32], told: [Int32], isForced: Bool)] = [] }

    private func until(_ test: () -> Bool) async { for _ in 0..<600 where !test() { try? await Task.sleep(for: .milliseconds(5)) } }
    private let notes = MacProcess(pid: 500, path: "/Applications/Notes.app/Contents/MacOS/Notes")

    private func makeDesk(_ fake: Fake, _ ended: Ended = Ended()) async -> MacDesk {
        let desk = MacDesk()
        desk.read = { fake.read() }
        desk.findRoom = { 5 }
        desk.findApps = { [500: true] }
        desk.finish = { ended.calls.append(($0.map(\.pid), $1.map(\.pid), $2)) }
        desk.start()
        await until { desk.disk != nil }
        return desk
    }
    private func row(_ desk: MacDesk, _ name: String = "Notes") -> MacMoment.Share? { desk.now?.shares.first { $0.group.name == name } }

    @Test func aNightLeavesNothingBehind() async {
        let fake = Fake(), desk = await makeDesk(fake)
        await desk.look()
        #expect(desk.now != nil && desk.history.moments.count == 1)
        fake.sleep(8 * 3600)
        await desk.look()
        #expect(desk.now == nil && desk.history.moments.count == 1, "nobody has said that it slept")
        await desk.look()
        #expect(desk.now.map { $0.to.timeIntervalSince($0.from) } == 60 && desk.history.moments.count == 1, "and the minute from before the night is too old by now")
    }

    @Test func itRestsWhileNobodyCanSeeIt() async {
        let fake = Fake(), desk = await makeDesk(fake)
        await desk.look()
        desk.rest(true)
        let looks = fake.looks
        await desk.look()
        await desk.watch()
        #expect(fake.looks == looks && desk.now == nil && desk.history.moments.count == 1 && desk.isOn, "the hours before stay")
        desk.rest(false)
        await until { fake.looks > looks }
        #expect(fake.looks == looks + 1 && desk.now == nil)
        desk.stop()
        desk.rest(true); desk.rest(false)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(fake.looks == looks + 1 && !desk.isOn)
    }

    @Test func offAndOnDuringALook() async {
        let fake = Fake(), desk = MacDesk(), gate = AsyncStream<Void>.makeStream()
        desk.findRoom = { nil }
        desk.findApps = { [:] }
        // The first look never comes back while the second one is under way.
        desk.read = {
            let reading = fake.read()
            if fake.looks == 1 { for await _ in gate.stream { break } }
            return reading
        }
        desk.start()
        await until { fake.looks == 1 }
        desk.stop(); desk.start()
        await until { fake.looks == 2 }
        #expect(fake.looks == 2)
        gate.continuation.yield()
        // The second one may still be under way, and then a third doesn't join it.
        for _ in 0..<600 where desk.now == nil { await desk.look(); try? await Task.sleep(for: .milliseconds(5)) }
        #expect(desk.now != nil)
    }

    @Test func theFirstSecondsAreRight() async {
        func spotlight(_ cpu: Double) -> MacProcess { MacProcess(pid: 5, path: "/System/x/mds_stores", isMine: false, cpu: cpu) }
        let fake = Fake()
        fake.set([spotlight(0)])
        let desk = await makeDesk(fake)
        fake.set([spotlight(50)])
        await desk.look()
        #expect(desk.now?.shares.first?.group.name == "Spotlight, indexing files", "also in the minutes when nobody watched")
        // Somebody opens it. What it says is about right now after the second look, and not about the last minute.
        fake.pace(3)
        await desk.look()
        #expect(desk.now.map { $0.to.timeIntervalSince($0.from) } == 3 && row(desk, "Spotlight, indexing files")?.cpu == 0)
    }

    @Test func endingAnApp() async throws {
        let fake = Fake(), ended = Ended()
        fake.set([notes, MacProcess(pid: 501, parent: 500, path: "/Applications/Notes.app/Contents/Helper", responsible: 500)])
        let desk = await makeDesk(fake, ended)
        await desk.look()
        let share = try #require(row(desk))
        #expect(desk.way(share) == .ask)
        // A helper has come since the last look.
        fake.set([notes, MacProcess(pid: 502, parent: 500, path: "/Applications/Notes.app/Contents/Helper", responsible: 500)])
        desk.end(share, .ask, meant: ids(share))
        #expect(desk.way(share) == nil, "one click is enough")
        await until { !ended.calls.isEmpty }
        #expect(ended.calls.count == 1 && ended.calls.first?.asked == [500] && ended.calls.first?.told == [] && ended.calls.first?.isForced == false)
        fake.set([])
        await desk.look()
        #expect(row(desk) == nil && desk.endings.state(of: share.id) == nil)
    }

    @Test func aBuildIsStoppedWithWhatItHasStartedSince() async throws {
        let fake = Fake(), ended = Ended(), first = MacProcess(pid: 12, path: "/opt/build", folder: "/a/shop")
        fake.set([first])
        let desk = await makeDesk(fake, ended)
        await desk.look()
        let share = try #require(row(desk, "build · shop"))
        fake.set([first, MacProcess(pid: 13, parent: 12, path: "/opt/part", folder: "/a/shop")])
        desk.end(share, try #require(desk.way(share)), meant: ids(share))
        await until { !ended.calls.isEmpty }
        #expect(ended.calls.first?.told.sorted() == [12, 13] && ended.calls.first?.asked == [])
    }

    private func ids(_ share: MacMoment.Share) -> Set<MacProcess.ID> { Set(share.processes.map(\.process.id)) }

    @Test func anAnswerIsOnlyForWhatWasAskedAbout() async throws {
        let fake = Fake(), ended = Ended()
        fake.set([notes])
        let desk = await makeDesk(fake, ended)
        await desk.look()
        let old = try #require(row(desk)), meant = ids(old)
        // Closed and opened again, while the question was still open.
        fake.set([MacProcess(pid: 700, started: 9, path: notes.path)])
        desk.end(old, .force, meant: meant)
        for _ in 0..<20 { await Task.yield() }
        await desk.look()
        try await Task.sleep(for: .milliseconds(100))
        desk.end(try #require(row(desk)), .force, meant: meant)
        try await Task.sleep(for: .milliseconds(100))
        #expect(ended.calls.isEmpty, "the new one goes on")
    }

    @Test func forceIsOnlyForWhatWasTold() async throws {
        let fake = Fake(), ended = Ended(), first = MacProcess(pid: 12, path: "/opt/claude", folder: "/a/shop")
        fake.set([first])
        let desk = await makeDesk(fake, ended)
        await desk.look()
        let share = try #require(row(desk, "Claude Code · shop"))
        desk.end(share, .stop, meant: desk.meant(share, .stop))
        await until { !ended.calls.isEmpty }
        // It doesn't listen, and somebody opens another one in the meantime.
        fake.set([first, MacProcess(pid: 20, path: "/opt/claude", folder: "/a/shop")])
        await desk.look()
        let both = try #require(row(desk, "Claude Code · shop"))
        #expect(both.count == 2)
        desk.end(both, .force, meant: desk.meant(both, .force))
        await until { ended.calls.count > 1 }
        #expect(ended.calls.last?.told == [12] && ended.calls.last?.isForced == true)
    }

    @Test func theTimelineByKeyboard() {
        let bars: [Double?] = [nil, 0.1, nil, 0.3, 0.2]
        #expect(MacTimeline.next(from: nil, by: -1, bars) == 4 && MacTimeline.next(from: 3, by: -1, bars) == 1 && MacTimeline.next(from: 1, by: -1, bars) == 1)
        #expect(MacTimeline.next(from: 1, by: 1, bars) == 3 && MacTimeline.next(from: 4, by: 1, bars) == nil && MacTimeline.next(from: nil, by: -1, [nil]) == nil)
    }
}
