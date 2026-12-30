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
            var clock = 1000.0, worked = 0.0, build = 0.0, browser = 0.0, isBusy = true, hasBuild = true, buildStart: UInt64 = 0, page = 0.0, sessions = 0, pressure = MacReading.Pressure.normal
            func set(busy: Bool) { isBusy = busy }
            func finishBuild() { hasBuild = false }
            func startAgain() { (hasBuild, isBusy, buildStart, build) = (true, false, buildStart + 1, 0) }
            func fill() { pressure = .full }
            func open(_ count: Int) { sessions = count }
            func look(seconds: Double) -> MacReading {
                clock += seconds; browser += 0.3 * seconds
                let work = isBusy && hasBuild ? 7.5 * seconds : 0
                build += work; worked += work + 0.6 * seconds
                if sessions > 0 { page += seconds; worked += seconds }
                let xcode = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/"
                var all = [MacProcess(pid: 500, path: "/System/Applications/TextEdit.app/Contents/MacOS/TextEdit", cpu: browser, memory: 6.2e9), MacProcess(pid: 501, parent: 500, path: "/System/Applications/TextEdit.app/Contents/Helper", responsible: 500, memory: 3e8),
                           MacProcess(pid: 510, path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", memory: 2e8), MacProcess(pid: 511, parent: 510, path: "/bin/zsh", responsible: 510, memory: 1e6),
                           MacProcess(pid: 1, path: "/sbin/launchd", isMine: false, memory: 4e8), MacProcess(pid: 2, path: "/System/Library/Metadata/mds_stores", isMine: false, memory: 9e8)]
                all += (0..<30).map { MacProcess(pid: 600 + $0, path: "/opt/tools/helper-with-a-rather-long-name-\($0)", memory: 1e6) }
                if hasBuild { all += [MacProcess(pid: 520, parent: 511, started: buildStart, path: xcode + "swift-build", responsible: 510, cpu: build, memory: 1.4e9, folder: "/Users/anna/a-project-with-quite-a-long-name")] }
                all += (0..<sessions).map { MacProcess(pid: 540 + Int32($0), parent: 511, path: "/opt/homebrew/bin/claude", responsible: 510, cpu: $0 == 0 ? page : 0, memory: 2e8, folder: "/Users/anna/shop") }
                var reading = MacReading(date: .now, clock: clock, worked: worked, cores: 10, processes: all)
                (reading.memory, reading.memoryUsed, reading.pressure) = (24 * 1_073_741_824, 17 * 1_073_741_824, pressure)
                return reading
            }
        }
        let pretend = Pretend()
        desk.read = { await pretend.look(seconds: 3) }
        desk.findRoom = { 113 * 1_073_741_824 }
        desk.findApps = { [500: true, 510: true] }
        var ended: [(asked: [Int32], told: [Int32], isForced: Bool)] = []
        desk.finish = { ended.append(($0.map(\.pid), $1.map(\.pid), $2)) }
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
        // The button is there without the pointer, and covers no number. Those are below each other, with a button or without one.
        let ends = hands.things().filter { $0.role == kAXStaticTextRole as String && [$0.label, $0.value].contains { $0.hasSuffix(" GB") || $0.hasSuffix(" MB") } && !$0.value.contains(" of ") && !$0.label.contains(" of ") }.map(\.frame.maxX)
        expect(ends.count >= 4 && ends.allSatisfy { abs($0 - ends[0]) < 1 }, "the numbers stand in one column", "\(ends)")
        for (name, number) in [("Stop \(build.group.name)", "75%"), ("Quit TextEdit", "3%")] {
            guard let button = hands.find(name, role: kAXButtonRole as String) else { expect(false, "“\(name)” is there"); continue }
            let numbers = hands.things().filter { ($0.label.hasSuffix("%") || $0.label.hasSuffix("GB") || $0.label.hasSuffix("MB") || $0.value.hasSuffix("%") || $0.value.hasSuffix("GB") || $0.value.hasSuffix("MB")) && abs($0.frame.midY - button.frame.midY) < 12 }
            expect(!numbers.isEmpty && numbers.allSatisfy { !$0.frame.intersects(button.frame) }, "“\(name)” has a place of its own beside \(number)")
        }
        expect(hands.find("Stop macOS") == nil && hands.find("Quit macOS") == nil && hands.find("Stop Spotlight, indexing files") == nil, "macOS has no such button")
        await hands.click("Stop \(build.group.name)")
        expect(await hands.sees("It ends in the middle of its work.") && ended.isEmpty, "it asks first")
        shoot("asking")
        await hands.click("Keep")
        await pause(200)
        expect(ended.isEmpty && hands.find("It ends in the middle of its work.") == nil, "Keep keeps it")
        // An app is asked, and only the app
        await hands.click("Quit TextEdit")
        expect(await hands.sees("It asks about unsaved work itself."), "an app asks by itself")
        await hands.click("Quit", role: kAXButtonRole as String)
        await eventually("asked") { ended.count == 1 && ended[0].asked == [500] && ended[0].told.isEmpty && !ended[0].isForced }
        expect(await hands.sees("Closing…"), "which the row says")
        expect(hands.find("Quit TextEdit") == nil, "and it isn’t asked twice")
        await eventually("it is still there after a while", seconds: 14) { desk.endings.state(of: ended.isEmpty ? "" : "/System/Applications/TextEdit.app") == .stuck }
        await eventually("the button offers it then") { hands.find("Force TextEdit to end") != nil }
        await hands.click("Force TextEdit to end")
        expect(await hands.sees("It didn’t close. Unsaved work is lost if you force it."), "so it can be forced")
        shoot("stuck")
        await hands.click("Force it", role: kAXButtonRole as String)
        await eventually("forced") { ended.count == 2 && ended[1].asked == [500] && ended[1].told == [501] && ended[1].isForced }
        // A build, with the pointer in the list
        desk.pointsForTests = true
        await pause(200)
        func names() -> [String] { hands.things().filter { $0.role == kAXStaticTextRole as String && $0.frame.minX < panel.frame.minX + 60 }.sorted { $0.frame.midY > $1.frame.midY }.map { $0.value.isEmpty ? $0.label : $0.value } }
        let order = names()
        await hands.click("Stop \(build.group.name)")
        await eventually("it asks here too") { hands.find("It ends in the middle of its work.") != nil }
        await hands.click("Stop", role: kAXButtonRole as String)
        await eventually("stopped") { ended.count == 3 && ended[2].told == [520] && ended[2].asked.isEmpty }
        await pretend.finishBuild()
        await eventually("and then it is gone", seconds: 15) { desk.now?.shares.contains { $0.id == build.id && $0.count > 0 } == false }
        await pause(12_000)
        let rows = Set(["TextEdit", "Terminal", build.group.name])
        expect(names().filter(rows.contains) == order.filter(rows.contains) && order.contains(build.group.name), "nothing moves or goes away under the pointer", "\(names().count) and \(order.count)")
        await pretend.open(2)
        await eventually("something new that matters comes after them", seconds: 8) { names().contains("Claude Code · shop") }
        expect(names().filter(rows.contains) == order.filter(rows.contains) && (hands.things().first { $0.label.hasPrefix("Show ") && $0.label.hasSuffix(" more") }?.frame.minY ?? 0) > (hands.find("Claude Code · shop")?.frame.maxY ?? .infinity), "below everything, so that nothing moves", "\(names().count)")
        await hands.click("Stop Claude Code · shop")
        expect(await hands.sees("There are 2 of them. Both end in the middle of their work."), "it says that there are two")
        shoot("two")
        await pretend.open(0)
        expect(await hands.sees("It has ended by itself."), "and that there is nothing left to stop")
        await hands.click("OK")
        desk.pointsForTests = false
        await eventually("until it leaves") { !names().contains(build.group.name) }
        await pretend.startAgain()
        await eventually("what comes back says so", seconds: 14) { hands.find("Started again") != nil }
        shoot("again")
        // Only its name counts: nothing here can end what belongs to macOS
        desk.end(system, .force, meant: Set(system.processes.map(\.process.id)))
        await pause(200)
        expect(ended.count == 3, "macOS isn’t ended by any way")
        await pretend.finishBuild()
        // Without a mouse: a row opens by its action
        expect(hands.find("TextEdit") != nil && hands.find("Helper") == nil, "(closed)")
        RowButtonsForTests.usesMenus = true
        MenuHand.wanted = "Show processes"
        await pause(3200)
        await hands.click("More for TextEdit")
        await eventually("its menu shows the processes") { hands.find("Helper") != nil }
        MenuHand.wanted = nil
        await hands.click("More for macOS")
        expect(MenuHand.titles == ["Show processes"], "and the one of macOS offers nothing that can’t be done", "\(MenuHand.titles)")
        RowButtonsForTests.usesMenus = nil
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
        // A time that has dropped out of the six hours isn't shown with the numbers of now
        desk.showForTests = Date.now.addingTimeInterval(-7 * 3600)
        await pause(300)
        expect(hands.find("Back to now") == nil && hands.find("Plenty to spare") != nil, "a time nobody knows any more leads back to now")
        await pretend.fill()
        await eventually("full memory comes first", seconds: 8) { desk.now?.pressure == .full }
        expect(await hands.sees("Memory is full"), "in plain words")
        // The smallest window
        panel.put(at: CGRect(origin: panel.frame.origin, size: Preferences.smallestPanel)); await pause(500)
        shoot("small")
        expect(hands.find("This Mac").map { panel.frame.contains($0.frame) } == true && hands.find("Alerts").map { panel.frame.contains($0.frame) } == true, "all three pages can be reached")
        // Large numbers, on all three pages
        for i in 0..<110 { controller.store.addWatch(name: "Watch \(i)", source: .hook(key: "watch-\(i)"), rule: .everything) }
        if let watch = controller.store.watches.first {
            _ = controller.store.record(watch.id, state: watch.state, drafts: (0..<120).map { AlertDraft(title: "Alert \($0)", body: "") }, sample: nil, text: nil, next: nil, now: .now)
        }
        for (page, buttons) in [(AppModel.WatchPage.list, ["Watching", "Alerts", "This Mac", "Watch something"]), (.alerts, ["Watching", "Alerts", "This Mac", "Clear"]), (.mac, ["Watching", "Alerts", "This Mac"])] {
            model.watchPage = page
            await pause(500)
            let frames = buttons.compactMap { name in hands.things().first { $0.label.hasPrefix(name) && $0.frame.minY > panel.frame.maxY - 110 && [kAXButtonRole as String, kAXMenuButtonRole as String, kAXPopUpButtonRole as String].contains($0.role) }?.frame }
            expect(frames.count == buttons.count && frames.allSatisfy { panel.frame.insetBy(dx: 12, dy: 0).contains($0) }, "all of the header fits: \(buttons.last ?? "")", "\(frames)")
            expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 1 }, "and nothing covers anything", "\(frames)")
            shoot("header-\(buttons.count)-\(buttons.last?.prefix(5) ?? "")")
        }
        // Behind a locked screen it does nothing at all, and afterwards it starts afresh
        controller.lockChanged(true)
        let locked = await pretend.clock
        await pause(3600)
        let still = await pretend.clock
        expect(still == locked && desk.now == nil, "nobody looks behind a locked screen")
        controller.lockChanged(false)
        await eventually("and then it goes on") { desk.now != nil }
        // Out of sight it looks once a minute, and switched off not at all
        controller.closePanel(); await pause(600)
        let clock = await pretend.clock
        await pause(4000)
        let later = await pretend.clock
        expect(later - clock <= 3, "nothing runs every few seconds behind a closed panel", "\(later - clock)")
        controller.showPanel(.watch); model.watchPage = .mac; await pause(300)
        desk.stop()
        await eventually("after a few crashes it says that nobody looks") { hands.find("Not looking") != nil && hands.find("One moment") == nil }
        desk.start()
        await eventually("and goes on with the page open") { desk.now != nil }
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
