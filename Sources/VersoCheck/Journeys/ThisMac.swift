import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// What the Mac is busy with, on a Mac that is made up.
    static func mac() async throws {
        let controller = try await makeController(demo: false)
        defer { finish(controller) }
        let model = controller.model, desk = model.mac
        actor Pretend {
            var clock = 1000.0, worked = 0.0, build = 0.0, browser = 0.0, isBusy = true, hasBuild = true, pressure = MacReading.Pressure.normal
            func set(busy: Bool) { isBusy = busy }
            func finishBuild() { hasBuild = false }
            func fill() { pressure = .full }
            func look(_ all: Bool, seconds: Double) -> MacReading {
                clock += seconds; browser += 0.3 * seconds
                let work = isBusy && hasBuild ? 7.5 * seconds : 0
                build += work; worked += work + 0.6 * seconds
                let xcode = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/"
                var all = [MacProcess(pid: 500, path: "/System/Applications/TextEdit.app/Contents/MacOS/TextEdit", cpu: browser, memory: 6.2e9), MacProcess(pid: 501, parent: 500, path: "/System/Applications/TextEdit.app/Contents/Helper", responsible: 500, memory: 3e8),
                           MacProcess(pid: 510, path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", memory: 2e8), MacProcess(pid: 511, parent: 510, path: "/bin/zsh", responsible: 510, memory: 1e6),
                           MacProcess(pid: 1, path: "/sbin/launchd", isMine: false, memory: 4e8), MacProcess(pid: 2, path: "/System/Library/Metadata/mds_stores", isMine: false, memory: 9e8)]
                all += (0..<30).map { MacProcess(pid: 600 + $0, path: "/opt/tools/helper-with-a-rather-long-name-\($0)", memory: 1e6) }
                if hasBuild { all += [MacProcess(pid: 520, parent: 511, path: xcode + "swift-build", responsible: 510, cpu: build, memory: 1.4e9, folder: "/Users/anna/a-project-with-quite-a-long-name")] }
                var reading = MacReading(date: .now, clock: clock, worked: worked, cores: 10, processes: all)
                (reading.memory, reading.memoryUsed, reading.pressure) = (24 * 1_073_741_824, 17 * 1_073_741_824, pressure)
                return reading
            }
        }
        let pretend = Pretend()
        desk.read = { await pretend.look($0, seconds: 3) }
        desk.findRoom = { 113 * 1_073_741_824 }
        var ended: [(String, Bool)] = []
        desk.end = { ended.append(($0.group.name, $1)) }
        controller.start()
        await eventually("it looks from the start") { desk.isOn && desk.disk != nil }
        // Hours in a moment
        desk.pretendHistory((0..<350).map { minute in
            let end = Date.now.addingTimeInterval(Double(minute - 350) * 60), isBuild = (200..<230).contains(minute)
            let group = isBuild ? MacGroup(id: "old build", name: "Node · web", kind: .job(in: "Terminal")) : MacGroup.rest
            return MacMoment(from: end.addingTimeInterval(-60), to: end, busy: isBuild ? 0.95 : 0.08 + 0.05 * Double(minute % 5), memoryUsed: 12e9, memory: 24 * 1_073_741_824, shares: [.init(group: group, cpu: isBuild ? 0.9 : 0.05, memory: 1e9)])
        })
        func shoot(_ name: String) { if let folder = ProcessInfo.processInfo.environment["VERSO_LOOK"], let panel = controller.panel { Shell2.shoot(panel, folder + "/mac-\(name).png") } }
        controller.showPanel(.watch); model.watchPage = .mac
        await pause(900)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel)
        await eventually("the culprit is named", seconds: 8) { desk.now?.culprit?.group.name.hasPrefix("Swift build") == true }
        expect(await hands.sees("Mostly Swift build · a-project-with-quite-a-long-name"), "and said first")
        let words = hands.things().map { $0.label + " " + $0.value }.joined(separator: " | ")
        expect(["75%", "113 GB free", "17 GB of 24 GB", "81%"].allSatisfy(words.contains), "with the numbers", words)
        shoot("now")
        expect(hands.find("Watch something") == nil, "there is nothing to add here")
        // The names of apps are theirs, and their helpers are in them
        let text = desk.now?.shares.first { $0.group.name == "TextEdit" }
        expect(text?.count == 2 && desk.now?.shares.contains { $0.group.name == "Terminal" && $0.count == 2 } == true, "an app is one line, with its helpers")
        expect(hands.find("Spotlight, indexing files") != nil, "and macOS says what it does")
        // Ending something
        guard let build = desk.now?.shares.first, let system = desk.now?.shares.first(where: { $0.group.kind == .system }) else { return expect(false, "rows") }
        expect(desk.canEnd(build) && !desk.canEnd(system), "macOS can’t be stopped from here")
        RowButtonsForTests.areAlwaysMade = true
        await pause(3200)
        await hands.click("Stop \(build.group.name)")
        expect(await hands.sees("It ends in the middle of its work.") && ended.isEmpty, "it asks first")
        shoot("asking")
        await hands.click("Keep")
        await pause(200)
        expect(ended.isEmpty && hands.find("It ends in the middle of its work.") == nil, "Keep keeps it")
        await hands.click("Stop \(build.group.name)")
        _ = await hands.waitFor("Stop")
        await hands.click("Stop", role: kAXButtonRole as String)
        await eventually("stopped") { ended.map(\.0) == [build.group.name] && ended.first?.1 == false }
        expect(await hands.sees("Closing…"), "which the row says")
        await pretend.finishBuild()
        await eventually("and then it is gone", seconds: 15) { desk.ending.isEmpty && desk.now?.shares.contains { $0.id == build.id && $0.count > 0 } == false }
        desk.quit(system)
        expect(ended.count == 1, "macOS isn’t ended by any way")
        await eventually("all is well again", seconds: 20) { desk.now?.headline().title == "Plenty to spare" }
        // Earlier
        await pause(300)
        let before = desk.history.moments.first { $0.busy > 0.9 }!.from
        desk.showForTests = Date(timeIntervalSince1970: (before.timeIntervalSince1970 / 300).rounded(.up) * 300)
        await pause(400)
        expect(await hands.sees("Mostly Node · web") && hands.find("Back to now") != nil, "what it was busy with then")
        shoot("past")
        await hands.click("Back to now")
        expect(await hands.sees("Plenty to spare"), "and now again")
        await pretend.fill()
        await eventually("full memory comes first", seconds: 8) { desk.now?.pressure == .full }
        expect(await hands.sees("Memory is full"), "in plain words")
        // The smallest window
        panel.put(at: CGRect(origin: panel.frame.origin, size: Preferences.smallestPanel)); await pause(500)
        shoot("small")
        expect(hands.find("This Mac").map { panel.frame.contains($0.frame) } == true && hands.find("Alerts").map { panel.frame.contains($0.frame) } == true, "all three pages can be reached")
        // Out of sight it looks once a minute, and switched off not at all
        controller.closePanel(); await pause(600)
        let clock = await pretend.clock
        await pause(4000)
        let later = await pretend.clock
        expect(later - clock <= 3, "nothing runs every few seconds behind a closed panel", "\(later - clock)")
        controller.prefs.watchesMac = false
        await eventually("switched off, it forgets") { !desk.isOn && desk.now == nil && desk.history.moments.isEmpty }
        controller.showPanel(.watch); await pause(500)
        expect(hands.find("This Mac") == nil && hands.find("Watch something") != nil || model.store.watches.isEmpty && hands.find("This Mac") == nil, "and its page is gone")
        controller.prefs.watchesMac = true
        await eventually("and on again") { desk.isOn }
        model.setFeature(.watch, on: false)
        await eventually("without Watch it doesn’t run either") { !desk.isOn }
    }
}
