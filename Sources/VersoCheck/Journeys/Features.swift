import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func features() async throws {
        let folder = ProcessInfo.processInfo.environment["VERSO_PAGES"]
        for width in folder == nil ? [440] : [440, 509] {
            let controller = try await makeController(demo: false, line: PretendLine())
            let model = controller.model, prefs = model.prefs, store = model.store
            let mac = PretendCalendars()
            model.calendars.source = mac
            mac.allowed = .full
            prefs.theme = .flexoki
            prefs.opacity = 1
            prefs.panelSize = CGSize(width: width, height: 380)
            model.notebook.permission = { .alwaysAllow }
            defer { finish(controller); model.notebook.board.releaseGlobally() }
            controller.start()
            controller.showPanel(.ideas)
            guard let panel = controller.panel else { throw CheckProblem("The panel didn’t open.") }
            let hands = Hands(window: panel)
            await eventually("the panel opens with eight tabs") { panel.isOpen && !panel.isTravelling && model.tabs.count == 8 && mac.looks > 0 }
            func look(_ name: String, in window: NSWindow) async {
                guard let folder else { return }
                for side in ["dark", "light"] {
                    prefs.appearance = side == "dark" ? .dark : .light
                    await pause(350)
                    Shell2.shoot(window, "\(folder)/\(name)-\(width)-\(side).png")
                }
            }
            store.addIdea("Garden plans for spring")
            store.addIssue(title: "Garden supplies", project: store.projects[0].id)
            for title in ["Garden lights", "Water the garden"] {
                store.addReminder(title: title, due: Due(Date.now + 3600, hasTime: true, calendar: model.calendar))
            }
            store.addWatch(name: "Garden news", source: .hook(key: "garden"), rule: .everything)
            await model.notebook.ready()
            expect(!model.notebook.options.enabled, "copy history starts off")
            model.notebook.change { $0.enabled = true }
            await look("eight", in: panel)
            await hands.key(",", code: 43, .command)
            await eventually("one Features section") { hands.find("Features") != nil && hands.find("Ask", role: "AXCheckBox") != nil }
            await look("features", in: panel)
            let keys = prefs.shortcuts, order = model.tabs
            if let row = hands.find("Ideas", role: "AXCheckBox")?.frame {
                let grip = row.offsetBy(dx: -180, dy: 0)
                await hands.drag(grip, to: CGPoint(x: grip.midX, y: grip.midY - 35))
                expect(model.tabs.prefix(2) == [.tasks, .ideas], "dragging a row also moves its tab")
                model.arrange(order)
                await pause(150)
            }
            func flip(_ feature: Feature) async {
                expect(await hands.click(feature.title, role: "AXCheckBox"), "a switch for \(feature.title)")
            }
            for feature in order {
                await flip(feature)
                if feature == .reminders {
                    expect(model.confirming == .reminders && model.tabs.contains(.reminders), "open reminders get a choice first")
                    await look("confirmation", in: panel)
                    await hands.click("Keep", role: "AXButton")
                    expect(model.tabs.contains(.reminders) && model.confirming == nil, "Keep changes nothing")
                    await flip(feature)
                }
                if feature == .watch || feature == .reminders { await hands.click("Turn off", role: "AXButton") }
                await eventually("\(feature.title) leaves the panel") { !model.tabs.contains(feature) }
                let titles = controller.iconWindow.icon.makeMenu().items.map(\.title)
                expect(!titles.contains(feature.title) && !model.captureKinds.contains { $0.feature == feature }, "no menu or capture for \(feature.title)")
                expect(model.count(of: feature) == 0 && !controller.notes.contains { $0.feature == feature }, "no count or bubble")
                expect(Preferences(store: store).disabled == [feature], "the switch is saved")
                switch feature {
                case .notebook:
                    expect(!model.notebook.running && model.notebook.watch.timer == nil && model.notebook.options.enabled, "the clipboard sleeps without losing the choice")
                case .calendar:
                    let before = mac.looks
                    await model.calendars.look()
                    expect(mac.looks == before, "not even a forced read")
                case .ideas: expect(controller.activeShortcuts["voice"] == nil && !titles.contains("Record a voice note"), "recording goes away")
                case .ask: expect(controller.activeShortcuts["ask"] == nil && !titles.contains("Ask an assistant"), "asking goes away")
                case .reminders:
                    store.addReminder(title: "Missed", due: Due(Date.now - 7200, hasTime: true, calendar: model.calendar))
                    controller.lookAtClock()
                    expect((controller.notifier as? FakeNotifier)?.planned.isEmpty == true, "macOS has no rings")
                case .tasks: expect(model.openToday(at: .now).allSatisfy { !$0.id.hasPrefix("issue-") }, "no tasks in the evening")
                case .watch: expect(model.alerts.isEmpty, "no alerts")
                case .done: break
                }
                await flip(feature)
                await eventually("it returns in its place") { model.tabs == order && controller.activeShortcuts == keys }
            }
            controller.lookAtClock()
            expect(model.count(of: .reminders) == 3 && !controller.notes.contains { !$0.reminders.isEmpty }, "missed reminders come back quietly")
            model.arrange([.watch] + order.filter { $0 != .watch })
            expect(model.notebook.watch.timer != nil, "the clipboard wakes again")
            for feature in order where feature != .ideas && feature != .tasks { model.setFeature(feature, on: false) }
            await hands.key("2", code: 19, .command)
            await eventually("⌘2 means the second remaining page") { model.tab == .tasks && !model.showsSettings }
            await look("two", in: panel)
            model.setFeature(.tasks, on: false)
            model.setFeature(.ideas, on: false)
            expect(model.tabs == [.ideas], "one page stays")
            try Inbox.drop(.init(type: .task, title: "Garden fence"), into: store.home.inbox)
            await eventually("an incoming task is safe") { store.issues.count == 2 && controller.notes.contains { $0.offersFeature == .tasks } }
            if let note = controller.notes.first(where: { $0.offersFeature == .tasks }) { controller.dismiss(note) }
            model.saved(.tasks)
            expect(!Preferences(store: store).offerOnce(.tasks), "the same offer stays dismissed after restart")
            expect(!controller.notes.contains { $0.offersFeature == .tasks }, "a dismissed offer stays dismissed")
            model.setFeature(.tasks, on: true)
            model.setFeature(.tasks, on: false)
            model.saved(.tasks)
            expect(controller.notes.contains { $0.offersFeature == .tasks }, "a new off period offers once again")
            model.searchText = "garden"
            model.isSearching = true
            expect(await hands.sees("Garden plans") && hands.find("Garden fence") == nil && hands.find("Garden lights") == nil && hands.find("Garden news") == nil, "search leaves the other pages alone")
            controller.notes.first { $0.offersFeature == .tasks }?.choices.first?.action()
            expect(model.tabs == [.ideas, .tasks] && controller.notes.isEmpty, "Turn on restores the destination")
            for (response, feature) in [(NotificationResponse.openAlerts, Feature.watch), (.openReminder(1), .reminders)] {
                controller.respond(to: response)
                let note = controller.notes.first { $0.offersFeature == feature }
                expect(note?.choices.first?.title == "Turn on" && !model.tabs.contains(feature), "old notifications offer a way back")
                if let note { controller.dismiss(note) }
            }
            model.setFeature(.done, on: true)
            model.setFeature(.ideas, on: false)
            model.setFeature(.tasks, on: false)
            controller.showCapture()
            expect(controller.capture == nil && controller.activeShortcuts["capture"] == nil, "no empty capture window or shortcut")
            model.arrange(order)
            for feature in order { model.setFeature(feature, on: true) }
            controller.setUp()
            guard let window = controller.welcome else { throw CheckProblem("Setup didn’t open.") }
            let setup = Hands(window: window)
            await eventually("setup settles") { window.isOpen && !window.isTravelling }
            for _ in 0..<2 { await setup.click("Next", role: "AXButton") }
            expect(await setup.sees("What do you want Verso for?"), "the setup step is there")
            if folder != nil {
                let original = window.frame
                window.setContentSize(CGSize(width: width, height: 380))
                await look("setup", in: window)
                window.setFrame(original, display: true)
                await pause(180)
            }
            await setup.click("Calendar", role: "AXCheckBox")
            await setup.click("Watch", role: "AXCheckBox")
            await setup.click("Turn off", role: "AXButton")
            await setup.click("Next", role: "AXButton")
            expect(await setup.sees("Anything else?"), "the two setup pages are skipped")
        }
    }
}
