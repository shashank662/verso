import Foundation
import Testing
@testable import VersoCore

@Suite("What the Mac is busy with")
struct MacTests {
    private let home = "/Users/anna"
    private func names(_ processes: [MacProcess]) -> [Int32: String] {
        let groups = MacGroup.groups(processes, home: home)
        return Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, groups[$0.id]!.name) })
    }
    private let terminal = MacProcess(pid: 10, path: "/Applications/iTerm.app/Contents/MacOS/iTerm2")
    private func command(_ pid: Int32, _ path: String, under parent: Int32, in folder: String = "/Users/anna/code/shop", cpu: Double = 0, started: UInt64 = 1) -> MacProcess {
        MacProcess(pid: pid, parent: parent, started: started, path: path, responsible: 10, cpu: cpu, folder: folder)
    }
    private func reading(_ clock: Double, _ worked: Double, _ processes: [MacProcess]) -> MacReading {
        MacReading(date: Date(timeIntervalSince1970: 1000 + clock), clock: clock, worked: worked, cores: 10, processes: processes)
    }

    @Test func helpersBelongToTheirApp() {
        let found = names([
            MacProcess(pid: 1, path: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"),
            MacProcess(pid: 2, parent: 1, path: "/Applications/Brave Browser.app/Contents/Frameworks/X.framework/Helpers/Brave Browser Helper (Renderer).app/Contents/MacOS/Brave Browser Helper (Renderer)", responsible: 1),
            MacProcess(pid: 3, path: "/System/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari"),
            MacProcess(pid: 4, path: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent", responsible: 3),
            MacProcess(pid: 5, path: "/System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Support/mds_stores", isMine: false),
            MacProcess(pid: 6, path: "/usr/libexec/something"), MacProcess(pid: 7, path: "kernel_task", isMine: false),
            MacProcess(pid: 8, path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"),
            MacProcess(pid: 9, path: "/opt/homebrew/bin/postgres", folder: "/opt/homebrew/var/postgres"),
        ])
        #expect(found == [1: "Brave Browser", 2: "Brave Browser", 3: "Safari", 4: "Safari", 5: "Spotlight, indexing files", 6: "macOS", 7: "macOS", 8: "Finder", 9: "postgres · postgres"])
    }

    @Test func aBuildIsCalledAfterItsProject() {
        let xcode = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/"
        let processes = [terminal, command(11, "/bin/zsh", under: 10), command(12, xcode + "swift-build", under: 11), command(13, xcode + "swift-frontend", under: 12), command(14, "/bin/bash", under: 11),
                         command(15, "/opt/homebrew/bin/node", under: 14, in: "/Users/anna/code/web"), command(16, "/opt/homebrew/bin/node", under: 15, in: "/Users/anna/code/web/deeper"),
                         command(17, "/Users/anna/.local/share/claude/versions/2.1.3", under: 11, in: "/Users/anna"), command(18, "/opt/homebrew/Cellar/python@3.14/bin/python3.14", under: 11, in: "/")]
        #expect(names(processes) == [10: "iTerm", 11: "iTerm", 12: "Swift build · shop", 13: "Swift build · shop", 14: "iTerm", 15: "Node · web", 16: "Node · web", 17: "Claude Code", 18: "Python"])
        #expect(MacGroup.groups(processes, home: home)[processes[2].id]?.kind == .job(in: "iTerm"))
        // Parents that go round in a circle, or are gone
        #expect(names([command(20, "/opt/a", under: 21), command(21, "/opt/b", under: 20), command(22, "/opt/c", under: 99)]).count == 3)
    }

    @Test func workIsCountedOnce() throws {
        // Ten seconds on ten cores. The build has started two helpers since. One of them is over already, and its time is the build's now.
        let old = reading(100, 1000, [terminal, command(12, "/opt/swift-build", under: 10, cpu: 5), command(13, "/opt/swift-frontend", under: 12, cpu: 20)])
        let new = reading(110, 1060, [terminal, command(12, "/opt/swift-build", under: 10, cpu: 45), command(14, "/opt/swift-frontend", under: 12, cpu: 20, started: 9)])
        let moment = try #require(MacMoment(old, new, home: home))
        #expect(abs(moment.busy - 0.6) < 0.001 && moment.shares.first?.group.name == "Swift build · shop")
        #expect(abs((moment.shares.first?.cpu ?? 0) - 0.4) < 0.001, "45 − 5 − 20 and 20 of a hundred")
        #expect(abs((moment.shares.first { $0.group == MacGroup.rest }?.cpu ?? 0) - 0.2) < 0.001, "the rest is macOS")
        #expect(moment.shares.first?.count == 2 && moment.shares.first?.processes.count == 2)
        // The same number for somebody else is somebody else.
        let reused = try #require(MacMoment(old, reading(110, 1010, [command(13, "/opt/other", under: 10, cpu: 3, started: 77)]), home: home))
        #expect(abs((reused.shares.first { $0.group.name.hasPrefix("other") }?.cpu ?? 0) - 0.03) < 0.001)
        #expect(MacMoment(new, new, home: home) == nil && MacMoment(new, old, home: home) == nil)
        // Others are listed for the first time: what they did in all these days is not what they did just now.
        let first = try #require(MacMoment(old, reading(110, 1010, old.processes + [MacProcess(pid: 88, path: "/usr/libexec/x", isMine: false, cpu: 90_000)]), home: home))
        #expect(first.busy <= 0.101 && first.shares.allSatisfy { $0.cpu <= 0.101 })
    }

    @Test func theListOfPs() {
        let list = "  1     0   3:33.33  12345 /sbin/launchd\n  0     0 1-02:03:04  100 kernel_task\n 77   501   0:01.00   10 /mine\nnonsense\n 78 88 x 5 /a\n 79    88   0:00.50   2048 /Library/A Thing/with spaces"
        let found = MacReader.others(in: list, but: 501)
        #expect(found.map(\.pid) == [1, 0, 79] && found.map { ($0.cpu * 100).rounded() } == [21333, 9_378_400, 50] && found[2].path == "/Library/A Thing/with spaces" && found[2].memory == 2_097_152 && found.allSatisfy { !$0.isMine })
        #expect(MacReader.seconds("") == nil && MacReader.seconds("1-") == nil && MacReader.seconds("a:b") == nil)
    }

    private func moment(_ minute: Double, busy: Double, _ name: String, _ cpu: Double, memory: Double = 0) -> MacMoment {
        let start = Date(timeIntervalSince1970: 1_000_000 + minute * 60)
        return MacMoment(from: start, to: start.addingTimeInterval(60), busy: busy, memory: 36 * 1_073_741_824, shares: [.init(group: MacGroup(id: name, name: name, kind: .system), cpu: cpu, memory: memory)])
    }

    @Test func theLastHoursAndNoMore() throws {
        var history = MacHistory()
        for minute in 0..<500 { history.add(moment(Double(minute), busy: minute == 450 ? 1 : 0.1, minute == 450 ? "Build" : "Mail", minute == 450 ? 0.9 : 0.05)) }
        #expect(history.moments.count <= 361 && history.moments.last?.busy == 0.1)
        let start = Date(timeIntervalSince1970: 1_000_000 + 448 * 60), five = try #require(history.summary(from: start, to: start.addingTimeInterval(300)))
        #expect(abs(five.busy - 0.28) < 0.001 && five.shares.first?.group.name == "Build" && abs(five.shares[0].cpu - 0.18) < 0.001)
        #expect(history.summary(from: .distantPast, to: Date(timeIntervalSince1970: 5)) == nil)
        // A clock that was set back leaves nothing from the future.
        history.add(moment(10, busy: 0.1, "Mail", 0.1))
        #expect(history.moments.count == 1)
    }

    @Test func whyIsItSlow() {
        var history = MacHistory()
        for minute in 0..<5 { history.add(moment(Double(minute), busy: minute < 2 ? 0.1 : 0.9, "Swift build · shop", minute < 2 ? 0 : 0.8)) }
        let now = moment(5, busy: 0.9, "Swift build · shop", 0.8)
        #expect(now.headline(since: history.since(now)).title == "Mostly Swift build · shop" && now.headline(since: history.since(now)).text == "It uses 80% of the processor, for 4 minutes now.")
        #expect(now.headline(isPast: true).text == "It used 80% of the processor.")
        let calm = moment(6, busy: 0.2, "Mail", 0.1)
        #expect(calm.headline().title == "Plenty to spare" && history.since(calm) == nil)
        #expect(moment(6, busy: 0.8, "Mail", 0.2).headline().title == "Several things at once")
        var full = moment(7, busy: 0.9, "Browser", 0.8, memory: 9.5 * 1_073_741_824)
        full.pressure = .full
        #expect(full.headline().title == "Memory is full" && full.headline().text == "Browser uses the most, 9.5 GB.")
        #expect([0, 0.004, 0.126, 1].map(MacMoment.percent) == ["0%", "<1%", "13%", "100%"])
        #expect([0, 300, 1100, 20_000].map { MacMoment.size($0 * 1_048_576) } == ["0 MB", "300 MB", "1.1 GB", "20 GB"])
    }

    @Test func thisMacCanBeRead() async throws {
        let reader = MacReader()
        let first = try #require(await reader.read(all: false))
        #expect(first.processes.contains { $0.pid == getpid() && $0.memory > 0 && !$0.path.isEmpty } && first.processes.allSatisfy(\.isMine) && first.memory > 0 && first.memoryUsed > 0 && first.worked > 0)
    }
}
