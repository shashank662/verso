import Foundation
import Synchronization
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
    private func command(_ pid: Int32, _ path: String, under parent: Int32, in folder: String = "/Users/anna/code/shop", cpu: Double = 0, inherited: Double = 0, started: UInt64 = 1, by app: Int32 = 10, isOver: Bool = false) -> MacProcess {
        MacProcess(pid: pid, parent: parent, started: started, path: path, responsible: app, cpu: cpu, inherited: inherited, folder: folder, isOver: isOver)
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
        let new = reading(110, 1060, [terminal, command(12, "/opt/swift-build", under: 10, cpu: 25, inherited: 20), command(14, "/opt/swift-frontend", under: 12, cpu: 20, started: 9)])
        let moment = try #require(MacMoment(old, new, home: home))
        #expect(abs(moment.busy - 0.6) < 0.001 && moment.shares.first?.group.name == "Swift build · shop")
        #expect(abs((moment.shares.first?.cpu ?? 0) - 0.4) < 0.001, "25 − 5, nothing new of what it collected, and 20, of a hundred")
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
        let reader = MacReader(list: { nil }, patience: 1)
        let first = try #require(await reader.read())
        #expect(first.processes.contains { $0.pid == getpid() && $0.memory > 0 && !$0.path.isEmpty } && first.processes.allSatisfy(\.isMine) && first.memory > 0 && first.memoryUsed > 0 && first.worked > 0)
    }

    // MARK: Whose work it was

    private func cpu(_ moment: MacMoment?, _ name: String) -> Double { moment?.shares.filter { $0.group.name == name }.reduce(0) { $0 + $1.cpu } ?? 0 }
    private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.002 }

    @Test func aFinishedBuildIsNotCountedAgain() throws {
        // Three generations end between two looks, and the shell inherits all of it.
        let shell = command(11, "/bin/zsh", under: 10)
        let old = reading(0, 0, [terminal, shell, command(12, "/opt/npm", under: 11, cpu: 5), command(13, "/opt/node", under: 12, cpu: 600, inherited: 40)])
        let together = try #require(MacMoment(old, reading(10, 8, [terminal, command(11, "/bin/zsh", under: 10, inherited: 650)]), home: home))
        #expect(near(cpu(together, "node · shop") + cpu(together, "Node · shop") + cpu(together, "npm · shop"), 0.05), "its last five seconds are still its own: \(together.shares.map { ($0.group.name, $0.cpu) })")
        #expect(near(together.busy, 0.08) && cpu(together, "iTerm") == 0)
        // Collected one look after it has finished
        let python = command(20, "/opt/python3", under: 11), child = command(21, "/opt/work", under: 20, cpu: 900)
        let over = command(21, "/opt/work", under: 20, cpu: 903, isOver: true)
        let ending = try #require(MacMoment(reading(0, 0, [terminal, shell, python, child]), reading(10, 4, [terminal, shell, python, over]), home: home))
        #expect(near(ending.busy, 0.04) && near(cpu(ending, "Python · shop"), 0.03) && ending.shares.first { $0.group.name == "Python · shop" }?.count == 1, "it does no more work, and is nobody to end")
        let collected = try #require(MacMoment(reading(10, 4, [terminal, shell, python, over]), reading(20, 5, [terminal, shell, command(20, "/opt/python3", under: 11, inherited: 903)]), home: home))
        #expect(near(collected.busy, 0.01) && cpu(collected, "Python · shop") == 0)
        // Nobody has seen it, but the Mac can't have done more than it has.
        let late = try #require(MacMoment(reading(0, 0, [terminal, python]), reading(10, 6, [terminal, command(20, "/opt/python3", under: 11, inherited: 900)]), home: home))
        #expect(near(late.busy, 0.06) && late.shares.allSatisfy { $0.cpu <= 0.061 })
    }

    @Test func nothingIsEverOverAHundred() throws {
        let moment = try #require(MacMoment(reading(0, 0, [terminal]), reading(10, 20, [terminal, command(12, "/opt/a", under: 10, cpu: 900), command(13, "/opt/b", under: 10, cpu: 300, inherited: 700)]), home: home))
        #expect(moment.busy <= 1 && near(moment.shares.reduce(0) { $0 + $1.cpu }, 1) && moment.shares.flatMap(\.processes).allSatisfy { $0.cpu <= 1 })
    }

    @Test func shortCommandsAreNotTheTerminals() throws {
        let shell = command(11, "/bin/zsh", under: 10)
        let moment = try #require(MacMoment(reading(0, 0, [terminal, shell]), reading(60, 400, [terminal, command(11, "/bin/zsh", under: 10, inherited: 390)]), home: home))
        let row = try #require(moment.shares.first)
        #expect(row.group.name == "Short commands · shop" && row.group.kind == .terminal(in: "iTerm") && near(row.cpu, 0.65) && cpu(moment, "iTerm") == 0 && !row.canEnd())
        // Something that only waited isn't to blame for what came after it.
        let waited = try #require(MacMoment(reading(0, 0, [terminal, shell, command(12, "/opt/wait", under: 11)]), reading(60, 400, [terminal, command(11, "/bin/zsh", under: 10, inherited: 390)]), home: home))
        #expect(cpu(waited, "wait · shop") == 0 && near(cpu(waited, "Short commands · shop"), 0.65))
        // A build does nearly all of its work in the compilers it starts, also in its last seconds.
        let build = command(12, "/opt/make", under: 11, cpu: 2, inherited: 300)
        let built = try #require(MacMoment(reading(0, 0, [terminal, shell, build]), reading(60, 250, [terminal, command(11, "/bin/zsh", under: 10, inherited: 302 + 246)]), home: home))
        #expect(near(cpu(built, "make · shop"), 0.41) && cpu(built, "Short commands · shop") == 0)
        // One that has come and gone, and still waits to be collected
        let unseen = try #require(MacMoment(reading(0, 0, [terminal, shell]), reading(10, 50, [terminal, shell, MacProcess(pid: 40, parent: 11, started: 3, path: "", cpu: 50, isOver: true)]), home: home))
        #expect(near(cpu(unseen, "Short commands · shop"), 0.5))
    }

    @Test func aNightIsNoWork() throws {
        let night = MacReading(date: Date(timeIntervalSince1970: 1000 + 8 * 3600), clock: 160, worked: 400, cores: 10, processes: [terminal])
        #expect(MacMoment(reading(100, 0, [terminal]), night, home: home) == nil && night.isApart(from: reading(100, 0, [])))
        #expect(!reading(160, 0, []).isApart(from: reading(100, 0, [])))
        var history = MacHistory()
        for minute in 0..<5 { history.add(moment(Double(minute), busy: 0.9, "Build", 0.8)) }
        // Eight hours later it is still at it.
        #expect(history.since(moment(485, busy: 0.9, "Build", 0.8)) == Date(timeIntervalSince1970: 1_000_000 + 485 * 60))
    }

    @Test func partsOfMacOSAreOnlyNamedWhenBothLooksKnowThem() throws {
        let spotlight = { (cpu: Double) in MacProcess(pid: 5, path: "/System/Library/x/mds_stores", isMine: false, cpu: cpu) }
        let first = try #require(MacMoment(reading(0, 0, [terminal]), reading(10, 70, [terminal, spotlight(900)]), home: home))
        #expect(first.shares.first?.group == MacGroup.rest && !first.shares.contains { $0.group.name.hasPrefix("Spotlight") })
        let second = try #require(MacMoment(reading(10, 70, [terminal, spotlight(900)]), reading(20, 140, [terminal, spotlight(970)]), home: home))
        #expect(second.shares.first?.group.name == "Spotlight, indexing files" && near(second.shares[0].cpu, 0.7))
    }

    @Test func severalLooksAsOne() throws {
        func at(_ second: Double, _ long: Double, _ busy: Double, _ name: String, _ count: Int) -> MacMoment {
            let from = Date(timeIntervalSince1970: second), process = MacProcess(pid: 1, path: name)
            return MacMoment(from: from, to: from.addingTimeInterval(long), busy: busy, shares: [.init(group: MacGroup(id: name, name: name, kind: .job(in: "")), cpu: busy, memory: second, processes: count > 0 ? [.init(process: process, cpu: busy)] : [], count: count)])
        }
        let whole = try #require(MacMoment.joined([at(0, 1, 0.8, "a", 1), at(1, 3, 0.4, "a", 1)], isNow: true))
        #expect(near(whole.busy, 0.5) && near(whole.shares[0].cpu, 0.5) && near(whole.shares[0].processes[0].cpu, 0.5) && whole.shares[0].memory == 1)
        let ended = try #require(MacMoment.joined([at(0, 1, 0.8, "a", 1), at(1, 1, 0.2, "b", 1)], isNow: true))
        #expect(ended.shares.map(\.group.name) == ["a", "b"] && ended.shares[0].count == 0 && ended.shares[0].processes.isEmpty && !ended.shares[0].canEnd())
        #expect(MacMoment.joined([]) == nil)
    }

    // MARK: Whose row it is

    private func group(_ process: MacProcess, among others: [MacProcess] = []) -> MacGroup { MacGroup.groups(others + [process], home: home)[process.id]! }

    @Test func workInTwoAppsIsTwoRows() {
        let editor = MacProcess(pid: 20, path: "/Applications/Code.app/Contents/MacOS/Code")
        let here = command(12, "/opt/claude", under: 10), there = command(22, "/opt/claude", under: 20, by: 20)
        let groups = MacGroup.groups([terminal, editor, here, there], home: home)
        #expect(groups[here.id]?.id != groups[there.id]?.id && groups[here.id]?.name == groups[there.id]?.name)
        #expect(groups[here.id]?.kind == .job(in: "iTerm") && groups[there.id]?.kind == .job(in: "Code"))
    }

    @Test func theQuestionKnowsHowManyThereAre() throws {
        func starts(_ processes: [MacProcess]) throws -> Int? {
            let all = [terminal, command(11, "/bin/zsh", under: 10), command(12, "/opt/claude", under: 11)] + processes
            return try #require(MacMoment(reading(0, 0, all), reading(3, 1, all), home: home)).shares.first { $0.group.name == "Claude Code · shop" }?.starts
        }
        #expect(try starts([command(13, "/opt/node", under: 12)]) == 1, "its helpers are its own")
        #expect(try starts([command(13, "/bin/zsh", under: 12), command(14, "/opt/claude", under: 13)]) == 1, "and what it has started through a shell")
        #expect(try starts([command(21, "/bin/zsh", under: 10), command(22, "/opt/claude", under: 21)]) == 2, "another tab isn't")
        #expect(try starts([command(22, "/opt/claude", under: 1)]) == 2, "one that goes on without its tab ends as well, so it counts")
    }

    @Test func onlyWhatWasMeant() throws {
        let app = "/Applications/Notes.app/Contents/"
        func ids(_ all: [MacProcess], _ meant: [MacProcess], in name: String = "Notes") throws -> [Int32] {
            let moment = try #require(MacMoment(reading(0, 0, all), reading(3, 1, all), home: home))
            // As the page has it, after a few looks.
            return try #require(MacMoment.joined([moment, moment], isNow: true)?.shares.first { $0.group.name == name }).only(Set(meant.map(\.id))).processes.map(\.process.pid).sorted()
        }
        let old = MacProcess(pid: 500, path: app + "MacOS/Notes"), helper = MacProcess(pid: 501, parent: 1, path: app + "Helper", responsible: 500), new = MacProcess(pid: 700, started: 9, path: app + "MacOS/Notes")
        #expect(try ids([old, helper], [old]) == [500, 501], "its helper has come since, started by macOS")
        #expect(try ids([old, MacProcess(pid: 502, parent: 500, path: app + "Helper"), MacProcess(pid: 503, parent: 502, path: app + "Helper")], [old]) == [500, 502, 503])
        #expect(try ids([helper, new, MacProcess(pid: 701, parent: 700, path: app + "Helper", responsible: 700)], [old, helper]) == [501], "opened again, with an old helper left behind")
        #expect(try ids([new], [old]) == [])
        #expect(try ids([MacProcess(pid: 500, started: 9, path: app + "MacOS/Notes")], [old]) == [], "its number was given out again")
        // `npm run dev` starts the real work through a shell, which belongs to the terminal.
        let tab = command(11, "/bin/zsh", under: 10), npm = command(12, "/opt/node", under: 11), sh = command(13, "/bin/sh", under: 12), inner = command(44, "/opt/node", under: 13, started: 9)
        let other = command(21, "/bin/zsh", under: 10), theirs = command(22, "/opt/node", under: 21, started: 9)
        #expect(try ids([terminal, tab, npm, sh, inner, other, theirs], [npm], in: "Node · shop") == [12, 44], "started again since, but not the one in another tab")
    }

    @Test func whatHoldsSessionsCannotBeEnded() {
        for name in ["/opt/homebrew/bin/tmux", "/usr/bin/screen", "/opt/homebrew/bin/zellij", "/Users/anna/Library/Application Support/iTerm2/iTermServer-3.5.1"] {
            let keeper = MacProcess(pid: 30, path: name), shell = command(31, "/bin/zsh", under: 30, by: 30), work = command(32, "/opt/claude", under: 31, by: 30)
            let groups = MacGroup.groups([keeper, shell, work], home: home)
            #expect(groups[keeper.id]?.kind == .terminal(in: "") && groups[shell.id] == groups[keeper.id], "\(name)")
            #expect(!MacMoment.Share(group: groups[keeper.id]!, cpu: 0, memory: 0, processes: [.init(process: keeper, cpu: 0)]).canEnd())
            if case .job = groups[work.id]?.kind {} else { Issue.record("work in \(name) is still work") }
        }
        #expect(group(command(33, "/opt/homebrew/bin/tmux", under: 10), among: [terminal]).name == "iTerm")
    }

    @Test func onlyRealBundlesAreApps() {
        #expect(group(command(12, "/Users/anna/todo.app/node_modules/bin/esbuild", under: 10), among: [terminal]).kind == .job(in: "iTerm"))
        #expect(group(MacProcess(pid: 12, path: "/Users/anna/todo.app/build/Real.app/Contents/MacOS/Real")).name == "Real")
        #expect(group(MacProcess(pid: 12, path: "/Users/anna/Library/Developer/CoreSimulator/Devices/A/data/Shop.app/Shop")).name == "Shop")
        #expect(group(command(12, "/opt/homebrew/Cellar/python@3.14/3.14.0/Frameworks/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python", under: 10), among: [terminal]).name == "Python · shop")
    }

    @Test func backgroundToolsOfMacOSStay() {
        let launchd = MacProcess(pid: 1, path: "/sbin/launchd", isMine: false), shell = command(11, "/bin/zsh", under: 10)
        #expect(group(MacProcess(pid: 12, path: "/usr/bin/ssh-agent", folder: "/"), among: [launchd]).kind == .system)
        for mine in [command(12, "/usr/bin/rsync", under: 11), command(12, "/usr/bin/caffeinate", under: 1), MacProcess(pid: 12, path: "/usr/bin/rsync", responsible: 77), MacProcess(pid: 12, parent: 11, path: "/usr/bin/yes")] {
            if case .job = group(mine, among: [launchd, terminal, shell]).kind {} else { Issue.record("somebody has started \(mine.path)") }
        }
    }

    // MARK: Ending

    private func share(_ kind: MacGroup.Kind, _ processes: [MacProcess], id: String = "x") -> MacMoment.Share {
        .init(group: MacGroup(id: id, name: id, kind: kind), cpu: 0, memory: 0, processes: processes.map { .init(process: $0, cpu: 0) }, count: processes.count)
    }

    @Test func anAppIsOnlyEverAsked() {
        let main = MacProcess(pid: 500, path: "/link/Notes.app/Contents/MacOS/Notes"), page = MacProcess(pid: 501, path: "/link/Notes.app/Contents/Helper"), shell = command(502, "/bin/zsh", under: 500)
        let notes = share(.app("/Applications/Notes.app"), [main, page, shell])
        #expect(notes.way(apps: [500: true]) == .ask)
        for apps in [[500: true], [500: true, 501: false]] as [[Int32: Bool]] {
            let (asked, told) = notes.whom(.ask, apps: apps, me: 1)
            #expect(asked.map(\.pid) == [500] && told.isEmpty)
        }
        // It has gone in the meantime: still no signal, since asking was promised.
        #expect(notes.whom(.ask, apps: [:], me: 1).told.isEmpty)
        // Only helpers: that is said, and done, as it is.
        #expect(notes.way(apps: [:]) == .stop && notes.whom(.stop, apps: [:], me: 1).told.map(\.pid) == [500, 501])
        let forced = notes.whom(.force, apps: [500: true], me: 1)
        #expect(forced.asked.map(\.pid) == [500] && forced.told.map(\.pid) == [501], "the shell ends with its terminal")
        let build = share(.job(in: "iTerm"), [command(12, "/opt/a", under: 10), command(13, "/opt/b", under: 12), MacProcess(pid: 88, path: "/opt/c", isMine: false)])
        #expect(build.way(apps: [12: true]) == .stop && build.whom(.stop, apps: [:], me: 1).told.map(\.pid) == [12, 13])
        // This app, whatever it is called there
        #expect(!share(.app("/other/Verso.app"), [main]).canEnd(me: 500) && share(.app("/other/Verso.app"), [main]).whom(.force, apps: [:], me: 500).told.isEmpty)
        #expect(!share(.system, [main]).canEnd() && !share(.app("/a.app"), []).canEnd())
    }

    @Test func closingDoesNotGoOnForEver() {
        let start = Date(timeIntervalSince1970: 1000), old = share(.app("a"), [MacProcess(pid: 1, started: 1, path: "/a"), MacProcess(pid: 2, started: 1, path: "/a")])
        var endings = MacEndings()
        endings.begin(old, at: start)
        func state(_ seconds: Double) -> MacEndings.State? { endings.state(of: "x", at: start.addingTimeInterval(seconds)) }
        #expect(state(1) == .closing && state(9) == .stuck && state(61) == nil, "after Cancel it can be asked again")
        endings.look(at: [share(.app("a"), [MacProcess(pid: 2, started: 1, path: "/a")])], now: start.addingTimeInterval(9))
        #expect(state(10) == .stuck, "a part of it is still there")
        endings.look(at: [old], now: start.addingTimeInterval(61))
        #expect(state(1) == nil)
    }

    @Test func whatComesBackSaysSo() {
        let start = Date(timeIntervalSince1970: 1000), old = share(.job(in: ""), [MacProcess(pid: 1, started: 1, path: "/a")]), new = share(.job(in: ""), [MacProcess(pid: 1, started: 7, path: "/a")])
        func after(_ looks: [(Double, [MacMoment.Share])], at time: Double) -> MacEndings.State? {
            var endings = MacEndings()
            endings.begin(old, at: start)
            for (second, shares) in looks { endings.look(at: shares, now: start.addingTimeInterval(second)) }
            return endings.state(of: "x", at: start.addingTimeInterval(time))
        }
        #expect(after([(3, [new])], at: 4) == nil, "the same number is another process, and it may only be on its way out")
        #expect(after([(3, [new]), (6, [new])], at: 7) == .back && after([(3, []), (100, [new])], at: 101) == .back)
        #expect(after([(3, []), (130, [new])], at: 131) == nil && after([(3, []), (6, [new])], at: 130) == nil)
    }

    // MARK: The list

    @Test func nothingMovesUnderThePointer() {
        func row(_ id: String, _ cpu: Double, _ memory: Double = 0, _ pids: [Int32] = [1]) -> MacMoment.Share { .init(group: MacGroup(id: id, name: id, kind: .system), cpu: cpu, memory: memory, processes: pids.map { .init(process: MacProcess(pid: $0, path: "/x", memory: 5), cpu: cpu) }, count: pids.count) }
        func now(_ rows: [MacMoment.Share]) -> MacMoment { MacMoment(from: .now, to: .now, busy: 0, shares: rows.sorted { $0.cpu > $1.cpu }) }
        let before = now([row("a", 0.5), row("b", 0.4), row("c", 0.3), row("d", 0.2), row("e", 0), row("f", 0, 1e9)])
        let held = before.rows(byMemory: false)
        #expect(held.map(\.id) == ["a", "b", "c", "d", "f"] && before.rows(byMemory: false, all: true).count == 6 && before.rows(byMemory: false, keeping: ["e"]).count == 6)
        #expect(before.rows(byMemory: true).first?.id == "f")
        let after = now([row("new", 0.9), row("f", 0.6, 1e9), row("a", 0.1), row("c", 0, 0), row("d", 0.3)]).updated(held)
        #expect(after.map(\.id) == held.map(\.id) && after[0].cpu == 0.1 && after[1].cpu == 0 && after[1].processes.isEmpty)
        #expect(MacMoment(from: .now, to: .now, busy: 0.9, shares: [row("new", 0.8), row("quiet", 0.01), row("a", 0.01)]).newcomers(to: held).map(\.id) == ["new", "quiet"] && now([row("quiet", 0.01), row("large", 0, 5e8), row("a", 0.1)]).newcomers(to: held).map(\.id) == ["large"], "but the one the headline names is there")
        // The processes of an opened row as well
        let opened = row("a", 0.5, 0, [1, 2, 3]), later = row("a", 0.1, 0, [4, 3, 1])
        #expect(later.parts(2, as: opened).map(\.process.pid) == [1, 2] && later.parts(2, as: opened).map(\.cpu) == [0.1, 0] && later.parts(2).map(\.process.pid) == [4, 3])
    }

    // MARK: Asking macOS

    @Test func countersStartAgain() {
        #expect(MacReader.seconds(from: [.max - 9, 0, 5], to: [90, 100, 5]) == 200 / Double(sysconf(_SC_CLK_TCK)))
    }

    /// `ps` can hang where nothing can end it. The looks go on without it.
    @Test func aPsThatHangsHoldsUpNothing() async throws {
        let gate = DispatchSemaphore(value: 0), started = Mutex(0)
        let reader = MacReader(list: { started.withLock { $0 += 1 }; gate.wait(); return " 1 0 0:01.00 10 /sbin/launchd" }, patience: 0.1)
        for _ in 0..<2 {
            let reading = try #require(await reader.read())
            let isAllMine = reading.processes.allSatisfy(\.isMine)
            #expect(isAllMine)
        }
        #expect(started.withLock { $0 } == 1, "and no second one joins it")
        gate.signal(); gate.signal(); gate.signal()
        var isBack = false
        for _ in 0..<200 where !isBack { isBack = await reader.read()?.processes.contains { !$0.isMine } == true; try await Task.sleep(for: .milliseconds(5)); gate.signal() }
        #expect(isBack)
    }

    private final class Here {}
    private static let ownTool = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appending(path: "verso-cli")

    /// With processes of its own only, which do nothing but wait.
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: ownTool.path))) func whatMacOSSaysAboutAProcess() async throws {
        func start(_ path: String, _ arguments: [String], isHeld: Bool = false) throws -> pid_t {
            var pid: pid_t = 0, attributes: posix_spawnattr_t?
            posix_spawnattr_init(&attributes)
            defer { posix_spawnattr_destroy(&attributes) }
            if isHeld { posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_START_SUSPENDED)) }
            let words = ([path] + arguments).map { strdup($0) } + [nil]
            defer { words.forEach { free($0) } }
            try #require(posix_spawn(&pid, path, nil, &attributes, words, nil) == 0)
            return pid
        }
        func end(_ pid: pid_t) { kill(pid, SIGKILL); var status: Int32 = 0; waitpid(pid, &status, 0) }
        let reader = MacReader(list: { nil }, patience: 1)
        func see(_ pid: pid_t, until isRight: (MacProcess) -> Bool) async throws -> MacProcess? {
            var last: MacProcess?
            for _ in 0..<300 {
                last = await reader.read()?.processes.first { $0.pid == pid }
                if let last, isRight(last) { return last }
                try await Task.sleep(for: .milliseconds(20))
            }
            return last
        }
        // One that turns into another program keeps its number and its start.
        let script = try start("/bin/bash", ["-c", "/bin/sleep 0.4; exec /bin/sleep 30"])
        defer { end(script) }
        let first = try await see(script) { $0.name == "bash" }, second = try await see(script) { $0.name == "sleep" }
        #expect(first?.name == "bash" && second?.name == "sleep" && first?.id == second?.id)
        // Finished, and not collected yet
        let over = try start("/usr/bin/true", [])
        let finished = try await see(over) { $0.isOver }
        #expect(finished?.isOver == true)
        end(over)
        // Updated or deleted while it runs, before anybody has looked
        let folder = FileManager.default.temporaryDirectory.appending(path: "verso-mac-\(UUID().uuidString)", directoryHint: .isDirectory), file = folder.appending(path: "tool")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // macOS ends copies of its own programs. This one was built with the tests, and is held before its first line. Now and then
        // macOS ends it as well because its file is gone, and then there is nothing to ask about.
        var deleted: MacProcess?
        for _ in 0..<6 where deleted?.isOver != false {
            try FileManager.default.copyItem(at: Self.ownTool, to: file)
            let gone = try start(file.path, [], isHeld: true)
            defer { end(gone) }
            try await Task.sleep(for: .milliseconds(200))
            try FileManager.default.removeItem(at: file)
            deleted = await MacReader(list: { nil }, patience: 1).read()?.processes.first { $0.pid == gone }
        }
        #expect(deleted?.path.hasSuffix("/tool") == true)
    }
}
