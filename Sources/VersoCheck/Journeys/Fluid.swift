import AppKit
@testable import VersoCore
@testable import VersoUI

/// Where does it stutter? Looks at the main thread every couple of milliseconds while something happens on screen. Whatever
/// keeps it busy for longer than a frame is a hitch that can be seen.
@MainActor
final class Stutter {
    private var timer: (any DispatchSourceTimer)?
    private var last = ContinuousClock.now
    private(set) var longest = 0.0, late = 0.0

    func start() {
        (longest, late, last) = (0, 0, .now)
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .microseconds(100))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
        timer.resume()
        self.timer = timer
    }
    private func tick() {
        let now = ContinuousClock.now, gap = Double((now - last) / .microseconds(1)) / 1000
        last = now
        longest = max(longest, gap)
        // One frame at 120 a second.
        if gap > 8.33 { late += gap - 8.33 }
    }
    func stop() { tick(); timer?.cancel(); timer = nil }
}

extension Drive {
    /// Does one thing over and over, for a profiler to look at.
    static func again() async throws {
        let what = ProcessInfo.processInfo.environment["VERSO_AGAIN"] ?? "tabs", controller = try await makeController()
        RowButtonsForTests.areAlwaysMade = false
        for i in 0..<60 { controller.store.addIdea("Idea number \(i) with a sentence of ordinary length to lay out", labels: ["label\(i % 7)"]) }
        controller.start(); controller.showPanel(.ideas); await pause(400)
        let model = controller.model, end = Date.now.addingTimeInterval(9), id = controller.store.issues.first { $0.completedAt == nil }?.id
        var rounds = 0, busy = Duration.zero
        while Date.now < end {
            rounds += 1
            let before = ContinuousClock.now
            switch what {
            case "settings": model.showsSettings.toggle()
            case "detail": model.show(.tasks); model.openIssue = model.openIssue == nil ? id : nil
            case "open": controller.togglePanel()
            case "ideas": model.show(model.tab == .ideas ? .done : .ideas)
            case "slider": model.prefs.opacity = 0.3 + Double(Int.random(in: 0..<60)) / 100
            default: model.show(AppModel.Tab.allCases[rounds % 5])
            }
            // Two turns of the main loop, and everything that was waiting for them is done.
            for _ in 0..<2 { await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } }; try? await Task.sleep(for: .microseconds(300)) }
            busy += ContinuousClock.now - before
            await pause(8)
        }
        print("    \(what): \(rounds) times, \(String(format: "%.1f", Double(busy / .microseconds(1)) / 1000 / Double(rounds))) ms each")
        finish(controller)
    }

    /// Prints, for each action, the longest time nothing could move and how much was lost in all.
    static func fluid() async throws {
        let controller = try await makeController()
        RowButtonsForTests.areAlwaysMade = false
        for i in 0..<60 { controller.store.addIdea("Idea number \(i) with a sentence of ordinary length to lay out", labels: ["label\(i % 7)"]) }
        controller.start()
        // A picture of one's own, if there is one to try.
        if let own = ProcessInfo.processInfo.environment["VERSO_ICON"] { controller.wardrobe.useIcon(URL(filePath: own)); await pause(2500) }
        await pause(500)
        let model = controller.model, meter = Stutter()
        var worst: [(String, Double)] = []
        func measure(_ name: String, _ milliseconds: Int = 450, _ action: () async -> Void) async {
            await pause(150)
            meter.start()
            await action()
            await pause(milliseconds)
            meter.stop()
            worst.append((name, meter.longest))
            print("    \(name.padding(toLength: 34, withPad: " ", startingAt: 0)) longest \(String(format: "%6.1f", meter.longest)) ms   lost \(String(format: "%6.1f", meter.late)) ms")
        }
        await measure("(nothing)") {}
        await measure("open for the first time", 600) { controller.showPanel(.ideas) }
        controller.closePanel(); controller.releasePanel()
        await measure("point at the icon") { controller.preparePanel() }
        await measure("and click", 600) { controller.showPanel() }
        await measure("close", 300) { controller.closePanel() }
        expect(controller.panel?.isVisible == false, "the panel is gone")
        await measure("open again", 600) { controller.showPanel(.ideas) }
        for tab in [AppModel.Tab.tasks, .reminders, .watch, .done, .ideas] { await measure("switch to \(tab.title)") { model.show(tab) } }
        for tab in [AppModel.Tab.tasks, .reminders, .ideas] { await measure("and once more to \(tab.title)") { model.show(tab) } }
        await measure("open settings") { model.showsSettings = true }
        func lists(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
        func scroll(_ name: String) async {
            guard let list = controller.panel?.contentView.map(lists)?.max(by: { $0.frame.height < $1.frame.height }) else { return }
            await measure(name, 100) {
                for i in 0..<60 { list.contentView.scroll(to: CGPoint(x: 0, y: Double(i) * 14)); list.reflectScrolledClipView(list.contentView); await pause(8) }
            }
        }
        await scroll("scroll through settings")
        await measure("drag the window opacity slider", 100) { for i in 0..<60 { model.prefs.opacity = 0.3 + Double(i) / 100; await pause(8) } }
        await measure("drag the icon opacity slider", 100) { for i in 0..<60 { model.prefs.iconOpacity = 0.3 + Double(i) / 100; await pause(8) } }
        await measure("drag the icon size slider", 300) { for i in 0..<60 { model.prefs.iconSize = 60 + Double(i); await pause(8) } }
        await measure("change the theme") { model.prefs.theme = .kanagawa }
        model.showsSettings = false
        await scroll("scroll through ideas")
        model.show(.tasks); await pause(400)
        await measure("open a task") { model.openIssue = controller.store.issues.first { $0.completedAt == nil }?.id }
        await measure("close it") { model.openIssue = nil }
        await measure("tick off a task") { if let issue = controller.store.issues.first(where: { $0.completedAt == nil }) { model.finish(issue) } }
        await measure("add an idea") { model.addIdea("Another one") }
        controller.closePanel()
        await measure("quick capture", 600) { controller.showCapture() }
        controller.toggleCapture()
        await measure("speech bubble") { controller.say(SpeechNote(title: "Hello", text: "There", lasts: 9)) }
        await measure("speech bubble with a lot to say", 2600) { controller.say(SpeechNote(title: "The nightly export is late", text: "It usually takes twenty minutes and has been running for an hour. The last line it wrote was about the second batch of customers.", details: [Detail("Started", "02:00"), Detail("Usually", "20 min")], choices: [.init(title: "Open", isMain: true) {}])) }
        let icon = controller.iconWindow.icon
        await measure("drag the icon", 400) {
            let start = CGPoint(x: controller.iconWindow.frame.midX, y: controller.iconWindow.frame.midY)
            icon.press(at: start)
            for i in 1...60 { icon.drag(to: CGPoint(x: start.x - Double(i) * 6, y: start.y + Double(i) * 3), at: ProcessInfo.processInfo.systemUptime); await pause(8) }
            icon.release(clicks: 1)
        }
        await measure("throw the icon", 1500) {
            let start = CGPoint(x: controller.iconWindow.frame.midX, y: controller.iconWindow.frame.midY)
            icon.press(at: start)
            for i in 1...10 { icon.drag(to: CGPoint(x: start.x - Double(i) * 16, y: start.y + Double(i) * 4), at: ProcessInfo.processInfo.systemUptime); await pause(8) }
            icon.release(clicks: 1)
        }
        finish(controller)
        checks += 1
    }
}
