import AppKit
import AVFoundation
@testable import VersoCore
@testable import VersoUI

/// Walks through what a person does all day and checks what was really saved.
@MainActor
enum Drive {
    static var failures = 0, checks = 0
    static var part = ""

    static func expect(_ holds: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
        checks += 1
        guard !holds else { return }
        failures += 1
        print("  ✗ [\(part)] \(what)\(detail().isEmpty ? "" : ": \(detail())")")
        for window in NSApp.windows where window is FloatingPanel && !(window is IconWindow) {
            print("      window \(Int(window.frame.width))×\(Int(window.frame.height)) visible: \(window.isVisible), keyboard in: \((window.firstResponder as? NSTextView).map { "field “\($0.string)”" } ?? "no field")")
        }
        // A picture of the moment it went wrong
        if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] {
            for (i, window) in NSApp.windows.enumerated() where window.isVisible && window.frame.width > 200 { Shell2.shoot(window, "\(folder)/\(part)-\(failures)-\(i).png") }
        }
    }

    /// Waits for something to become true instead of guessing how long it takes.
    static func eventually(_ what: String, seconds: Double = 7, _ test: () -> Bool) async {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end { if test() { checks += 1; return }; try? await Task.sleep(for: .milliseconds(30)) }
        expect(false, what)
    }

    /// What would have been opened outside of Verso, had the net not caught it.
    static var wentOut: [String] = []

    /// Asks the system, not the windows, who has the keyboard.
    static var tookKeyboard = false
    static func watchKeyboard() {
        Task { @MainActor in
            while true {
                if !tookKeyboard, NSApp.keyWindow != nil || NSApp.isActive {
                    tookKeyboard = true
                    print("  ! [\(part)] key window: \(NSApp.keyWindow.map { "\(type(of: $0)) \($0.title)" } ?? "none"), app active: \(NSApp.isActive)")
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    static func pause(_ milliseconds: Int = 250) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    static func run(only arguments: [String]) async throws {
        let all: [(String, () async throws -> Void)] = [
            ("features", features),
            ("pages", pages),
            ("notebook", notebook),
            ("clipwindow", clipwindow),
            ("icon", icon),
            ("locked", locked),
            ("placement", placement),
            ("ideas", ideas),
            ("tasks", tasks),
            ("people", people),
            ("reminders", reminders),
            ("watch", watch),
            ("notion", notion),
            ("pins", pins),
            ("scripts", scripts),
            ("meetings", meetings),
            ("mail", mail),
            ("capture", capture),
            ("doing", doing),
            ("due", due),
            ("cards", cards),
            ("mac", mac),
            ("small", small),
            ("keys", keys),
            ("both", both),
            ("marks", marks),
            ("updating", updating),
            ("search", search),
            ("settings", settings),
            ("finding", finding),
            ("encryption", encryption),
            ("backups", backups),
            ("sliders", sliders),
            ("done", done),
            ("keeping", keeping),
            ("careful", careful),
            ("leaving", leaving),
            ("looks", looks),
            ("heavy", heavy),
            ("sheets", sheets),
            ("mending", mending),
            ("slips", slips),
            ("unheard", unheard),
            ("acts", acts),
            ("smooth", smooth),
            ("endurance", endurance),
            ("flight", flight),
            ("facing", facing),
            ("sliding", sliding),
            ("talking", talking),
            ("steady", steady),
            ("crossing", crossing),
            ("interrupted", interrupted),
            ("flicking", flicking),
            ("lasting", lasting),
            ("days", days),
            ("parties", parties),
            ("characters", characters),
            ("welcome", welcome),
            ("calendars", calendars),
            ("events", events),
            ("daysoff", daysOff),
            ("phone", phone),
            ("asking", asking),
            ("prompts", prompts),
            ("threads", threads),
            ("sessions", sessions),
            ("shut", shut),
            ("arranging", arranging),
            ("fluid", fluid),
            ("again", again),
        ]
        let names = arguments.flatMap { $0.components(separatedBy: ",") }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let known = Set(all.map(\.0))
        for name in names where !known.contains(name) {
            let problem = name.isEmpty ? "An empty journey name." : "Unknown journey “\(name)”."
            throw CheckProblem("\(problem) Choose from \(all.map(\.0).joined(separator: ", ")).")
        }
        // Validate the entire selection before opening a single window.
        watchKeyboard()
        for (name, journey) in all where names.isEmpty || names.contains(name) {
            part = name
            try await journey()
            expect(!tookKeyboard, "the test never takes the real keyboard")
            expect(wentOut.isEmpty, "the test opens nothing outside of Verso", "\(wentOut)")
            wentOut = []
        }
        print("\(names.isEmpty ? "all" : names.joined(separator: ",")): \(checks) checks, \(failures) failed")
    }

    /// Opens a fresh Verso on the given tab, ready to use.
    static func open(_ tab: AppModel.Tab, demo: Bool = false) async throws -> (Controller, Hands) {
        let controller = try await makeController(demo: demo)
        controller.start()
        controller.showPanel(tab)
        guard let panel = controller.panel else { throw CheckProblem("The panel didn’t open") }
        await eventually("the panel reaches its size") { panel.isOpen && !panel.isTravelling }
        return (controller, Hands(window: panel))
    }

    static func finish(_ controller: Controller) {
        controller.stop()
        controller.closePanel(); controller.releasePanel()
        for window in [controller.iconWindow, controller.bubble, controller.capture, controller.doing, controller.pill, controller.welcome].compactMap({ $0 }) { window.orderOut(nil) }
        try? FileManager.default.removeItem(at: controller.store.home.root)
    }

    // MARK: The icon

    static func icon() async throws {
        let controller = try await makeController(demo: false)
        controller.start()
        let icon = controller.iconWindow.icon, window = controller.iconWindow
        let screen = NSScreen.screens[0]
        var answer: ((NSApplication.ModalResponse) -> Void)?, gaveBack = false
        controller.model.presentPicker = { _, completion in answer = completion }
        controller.model.returnKeyboard = { gaveBack = true }
        let choiceMenu = icon.makeMenu()
        choiceMenu.items.firstIndex { $0.title == "Change icon…" }.map(choiceMenu.performActionForItem)
        expect(controller.model.isChoosing && !gaveBack, "the icon chooser has the keyboard")
        answer?(.cancel)
        await eventually("cancelling gives typing back to the previous app") { gaveBack && !controller.model.isChoosing }
        expect(window.isVisible, "the icon is on screen")
        expect(window.pictureFrame.maxX > screen.visibleFrame.maxX - 40 && window.pictureFrame.minY < screen.visibleFrame.minY + 40, "it starts at the bottom right", "\(window.pictureFrame)")
        expect(window.level.rawValue > NSWindow.Level.floating.rawValue && window.collectionBehavior.contains(.fullScreenAuxiliary) && window.collectionBehavior.contains(.canJoinAllSpaces), "it stays above other windows and follows to every space")

        icon.press(at: CGPoint(x: 500, y: 500)); icon.release(clicks: 1)
        expect(controller.panel?.isOpen == true, "a click opens the panel")
        icon.press(at: CGPoint(x: 500, y: 500)); icon.release(clicks: 1)
        expect(controller.panel?.isOpen == false, "another click closes it")
        icon.press(at: CGPoint(x: 500, y: 500)); icon.release(clicks: 1); icon.press(at: CGPoint(x: 500, y: 500)); icon.release(clicks: 2)
        expect(controller.panel?.isOpen == true, "a double-click opens it and leaves it open")

        // Escape, while no field has the keyboard
        if let panel = controller.panel {
            let hands = Hands(window: panel)
            controller.model.show(.done)
            await pause(200)
            panel.makeFirstResponder(nil)
            await hands.escapeKey()
            await eventually("Escape closes the panel, whatever is on it", seconds: 3) { !panel.isOpen }
            controller.showPanel(.ideas)
        }

        let before = window.frame.origin
        icon.press(at: CGPoint(x: 900, y: 300)); icon.drag(to: CGPoint(x: 902, y: 301), at: 1); icon.release(clicks: 1)
        expect(window.frame.origin == before, "a shaky click is still a click")
        controller.showPanel()
        icon.press(at: CGPoint(x: 900, y: 300))
        for i in 1...10 { icon.drag(to: CGPoint(x: 900 - Double(i) * 40, y: 300 + Double(i) * 25), at: Double(i) * 0.016) }
        expect(controller.panel?.isVisible == false, "dragging puts the panel away at once")
        icon.release(clicks: 1)
        expect(hypot(window.frame.origin.x - (before.x - 400), window.frame.origin.y - (before.y + 250)) < 4.5, "it moves with the pointer", "\(before) → \(window.frame.origin)")
        expect(controller.panel?.isOpen == false, "letting go after a drag is not a click")

        let place = controller.prefs.place
        expect(place != nil, "the place is remembered")
        icon.press(at: .zero); icon.drag(to: CGPoint(x: 9000, y: -9000), at: 1); icon.drag(to: CGPoint(x: 9000, y: -9000), at: 1.1); icon.release(clicks: 1)
        await eventually("(it comes back)") { !icon.isHeld }
        expect(screen.frame.contains(window.pictureFrame), "it can’t be lost off the edge", "\(window.pictureFrame)")
        icon.press(at: .zero); icon.drag(to: CGPoint(x: -500, y: 400), at: 1); icon.release(clicks: 1)
        await eventually("(it comes to rest)") { !icon.isHeld }
        let resting = window.frame
        controller.prefs.flush()

        let again = try await makeController(demo: false, at: controller.store.home)
        again.start()
        expect(again.iconWindow.frame == resting, "it is in the same place after a restart", "\(resting) → \(again.iconWindow.frame)")
        again.prefs.iconSize = 120
        await eventually("a new size is applied") { again.iconWindow.pictureFrame.width == 120 }
        expect(abs(again.iconWindow.frame.midX - resting.midX) < 1.5 && abs(again.iconWindow.frame.midY - resting.midY) < 1.5, "it grows around its middle")
        again.iconWindow.orderOut(nil); again.stop()

        controller.store.addReminder(title: "Late", due: Due(year: 2020, month: 1, day: 1))
        await pause()
        expect(controller.model.waiting == 1, "late reminders count on the badge")
        let menu = icon.makeMenu()
        expect(menu.items.contains { $0.title == "Quit Verso" } && menu.items.contains { $0.title.hasPrefix("Write something down") }, "right-click has the essentials")
        for item in menu.items where !item.isSeparatorItem { expect(item.target != nil && item.action != nil, "“\(item.title)” does something") }
        finish(controller)
    }

    static func placement() async throws {
        // Every corner, edge and the middle, on a normal and a tiny screen, for every window size.
        for screen in [CGRect(x: 0, y: 0, width: 1728, height: 1084), CGRect(x: -1280, y: 200, width: 1280, height: 720), CGRect(x: 0, y: 25, width: 1024, height: 640)] {
            for size in [CGSize(width: 470, height: 640), CGSize(width: 920, height: 640), CGSize(width: 440, height: 130), CGSize(width: 300, height: 90), CGSize(width: 3000, height: 3000)] {
                for x in stride(from: 0.0, through: 1.0, by: 0.125) {
                    for y in stride(from: 0.0, through: 1.0, by: 0.125) {
                        let icon = CGRect(x: screen.minX + x * (screen.width - 76), y: screen.minY + y * (screen.height - 76), width: 76, height: 76)
                        let frame = Placement.frame(size: size, beside: icon, in: screen)
                        expect(screen.contains(frame), "windows stay on screen", "\(size) near \(icon) in \(screen) → \(frame)")
                        if size.width < 500, size.height < 200 { expect(!frame.intersects(icon), "small windows never cover the icon", "\(size) near \(icon) → \(frame)") }
                    }
                }
            }
        }
        // Plugging displays in and out
        let laptop = (id: "A", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visible: CGRect(x: 0, y: 0, width: 1728, height: 1084))
        let monitor = (id: "B", frame: CGRect(x: 1728, y: 0, width: 2560, height: 1440), visible: CGRect(x: 1728, y: 0, width: 2560, height: 1415))
        let size = CGSize(width: 76, height: 76), spot = CGRect(x: 4000, y: 1200, width: 76, height: 76)
        let place = Placement.place(of: spot, on: (monitor.id, monitor.frame))
        expect(Placement.origin(for: place, size: size, screens: [laptop, monitor]) == spot.origin, "a place on another display is kept exactly")
        expect(laptop.visible.contains(CGRect(origin: Placement.origin(for: place, size: size, screens: [laptop]), size: size)), "it comes home when that display is unplugged")
        let smaller = (id: "B", frame: CGRect(x: 1728, y: 0, width: 1280, height: 800), visible: CGRect(x: 1728, y: 0, width: 1280, height: 775))
        expect(smaller.frame.contains(CGRect(origin: Placement.origin(for: place, size: size, screens: [laptop, smaller]), size: size)), "it stays visible when the resolution changes")
    }

    // MARK: Ideas

    static func ideas() async throws {
        try await labelHint()
        let (controller, hands) = try await open(.ideas)
        let store = controller.store, model = controller.model
        await hands.type("Paint the shed #home")
        await hands.enter()
        await eventually("typing and Return saves an idea") { store.ideas.first?.body == "Paint the shed" && store.ideas.first?.labels == ["home"] }
        expect(model.ideaDraft.isEmpty, "the field empties after saving")
        await eventually("row actions are accessible without hovering") {
            hands.find("Pin to the top", role: "AXButton") != nil && hands.find("Labels", role: "AXButton") != nil
        }
        await hands.enter()
        await pause(100)
        expect(store.ideas.count == 1, "Return on an empty field does nothing")
        await hands.type("line one")
        await hands.enter(.option)
        await hands.type("line two")
        await hands.enter()
        await eventually("Option-Return starts a new line") { store.ideas.first?.body == "Line one\nline two" || store.ideas.first?.body == "line one\nline two" }

        await hands.type("half a thou")
        expect(store.setting("drafts") == nil, "typing doesn’t write on every key")
        await eventually("a pause saves the words even with the panel still open", seconds: 3) { store.setting("drafts")?.contains("half a thou") == true }
        controller.closePanel()
        await pause(100)
        controller.showPanel()
        await pause(300)
        expect(model.ideaDraft == "half a thou", "unfinished text survives closing the panel", model.ideaDraft)
        await hands.type("ght")
        await hands.enter()
        await eventually("and typing carries on where it stopped") { store.ideas.first?.body.lowercased() == "half a thought" }

        expect(store.setting("drafts") == nil, "sending the idea clears its saved draft")

        // Ticking off and undo
        await hands.click("Done with this idea")
        await eventually("the tick moves an idea to Done") { store.ideas.count == 2 && store.history().count == 1 }
        expect(await hands.click("Undo"), "undo is offered")
        await eventually("undo brings it back and clears Done") { store.ideas.count == 3 && store.history().isEmpty }

        // Editing in place
        await hands.click("Paint the shed", role: "AXStaticText")
        expect(await hands.ready(with: "Paint the shed"), "a click on the text starts editing, with the text in place")
        await hands.key("a", code: 0, .command)
        expect((hands.window.firstResponder as? NSTextView)?.selectedRange().length == "Paint the shed".utf16.count, "the field respects Select All")
        await hands.type("Paint the fence")
        await hands.enter()
        await eventually("clicking the text edits it") { store.ideas.contains { $0.body == "Paint the fence" } }
        await hands.click("Paint the fence", role: "AXStaticText")
        expect(await hands.ready(with: "Paint the fence"), "and again later")
        await hands.type("zzz")
        await hands.escape()
        await pause(200)
        expect(store.ideas.contains { $0.body == "Paint the fence" }, "Escape leaves the text as it was", store.ideas.map(\.body).joined(separator: " / "))
        expect(controller.panel?.isOpen == true, "and does not close the panel")

        // Filters
        await hands.click("#home, 1")
        await pause(200)
        expect(model.ideaFilter.labels == ["home"], "a label chip narrows the list")
        model.focusRequest += 1
        await pause(150)
        await hands.type("Oil the hinges")
        await hands.enter()
        await eventually("something added while filtering gets that label") { store.ideas.first?.labels == ["home"] }
        model.ideaFilter = Filter(group: .voice)
        model.addIdea("Not a voice note")
        expect(!model.ideaFilter.isActive, "a new item is never hidden by the filter it was typed under")

        // Into something else
        if let idea = store.ideas.first(where: { $0.body == "Oil the hinges" }) {
            model.turn(idea, into: .tasks)
            expect(store.issues.first?.title == "Oil the hinges" && store.issues.first?.labels == ["home"], "an idea becomes a task with its labels")
            expect(!store.ideas.contains { $0.id == idea.id } && store.history().first?.tag == "Became ME-1", "and is ticked off")
            model.undo()
            expect(store.issues.isEmpty && store.ideas.contains { $0.id == idea.id } && store.history().isEmpty, "undo reverses both")
        }
        let long = "remind me to renew the car insurance tomorrow at 10 because the old one ends this month and the agent said that the price goes up after that"
        if let id = store.addIdea(long), let idea = store.ideas.first(where: { $0.id == id }) {
            model.turn(idea, into: .reminders)
            let reminder = store.reminders.first
            expect((reminder?.title.count ?? 999) <= 81 && reminder?.notes == long && reminder?.due?.minutes == 600, "a long spoken idea becomes a short reminder with everything kept", "\(String(describing: reminder))")
        }

        if let id = store.ideas.first?.id {
            model.delete(.idea(id), name: "Idea")
            let count = store.ideas.count
            model.undo()
            expect(store.ideas.count == count + 1, "deleting can be undone")
        }
        finish(controller)
    }

    // MARK: Tasks

    static func tasks() async throws {
        try await removingProjects()
        try await removingRows()
        let (controller, hands) = try await open(.tasks)
        let store = controller.store, model = controller.model
        let columns = store.columns(of: store.projects[0].id)
        await hands.type("Fix login !high #auth by friday")
        await pause(200)
        let seesPriority = await hands.sees("High"), seesLabel = await hands.sees("#auth")
        expect(seesPriority && seesLabel, "what was understood shows while typing")
        model.saveDrafts()
        await hands.enter()
        await eventually("a task is added with everything in it") {
            store.issues.first.map { $0.title == "Fix login" && $0.priority == .high && $0.labels == ["auth"] && $0.due != nil && $0.key == "ME-1" } ?? false
        }
        expect(store.setting("drafts") == nil, "sending the task clears its saved draft")
        expect(await hands.click("Add a task to In progress"), "each column can take a new task")
        expect(await hands.ready(with: ""), "its field takes the keyboard")
        await pause(200)
        await hands.type("Second")
        await hands.enter()
        await eventually("it lands in that column") { store.issues.contains { $0.title == "Second" && $0.columnID == columns[1].id } }
        await hands.escape()
        await pause(150)
        expect(controller.panel?.isOpen == true, "Escape in the new-task field only cancels it")

        // The detail pane
        await hands.click("Fix login", role: "AXStaticText")
        await eventually("a click opens a task") { model.openIssue != nil && model.openIssue == store.issues.first { $0.title == "Fix login" }?.id }
        await pause(400)
        await hands.type("stray")
        await pause(150)
        expect(model.issueDraft.isEmpty, "typing never lands in the board behind an open task", model.issueDraft)
        if let title = hands.things().first(where: { ($0.role == "AXTextArea" || $0.role == "AXTextField") && $0.value.hasPrefix("Fix login") }) {
            await hands.click(title.frame)
            await hands.key("a", code: 0, .command)
            await hands.type("Fix sign-in")
        } else { expect(false, "the title can be edited") }
        await hands.escape()    // straight away, before the autosave timer
        await eventually("closing saves what was just typed") { store.issues.contains { $0.title == "Fix sign-in" } }
        await eventually("Escape closes the task, not the panel") { model.openIssue == nil && controller.panel?.isOpen == true }

        // Steps, notes, column
        guard let issue = store.issues.first(where: { $0.title == "Fix sign-in" }) else { return finish(controller) }
        model.openIssue = issue.id
        await pause(400)
        await eventually("opening a task leaves the keyboard alone") { !(controller.panel?.firstResponder is NSTextView) }
        expect(await hands.click("Add a step"), "there is a place to add a step")
        await hands.type("Write a test")
        model.saveDrafts()
        await hands.enter()
        expect(store.setting("drafts") == nil, "sending the step clears its saved draft")
        await eventually("a step is added") { store.steps(of: issue.id).map(\.title) == ["Write a test"] }
        await hands.click("Write a test")
        await eventually("and can be ticked") { store.steps(of: issue.id).first?.done == true }
        expect(await hands.click("Write a note…"), "and one for notes")
        await hands.type("Seen on Safari")
        model.saveDrafts()
        await hands.enter()
        expect(store.setting("drafts") == nil, "sending the note clears its saved draft")
        await eventually("a note is kept") { store.activity(of: issue.id).contains { $0.kind == .comment && $0.body == "Seen on Safari" } }
        await hands.click("Remind me")
        await eventually("a task can have a reminder") { store.reminders.contains { $0.issueID == issue.id } }
        model.openIssue = nil
        await pause(300)

        // Dragging a card is a drop with the card's name on it
        expect(IssueCard.drop([IssueCard.payload(issue)], column: columns[2].id, before: nil, model: model), "a card can be dropped on another column")
        expect(store.issue(issue.id)?.columnID == columns[2].id, "and moves there")
        expect(!IssueCard.drop(["some text from another app"], column: columns[0].id, before: nil, model: model), "other text is refused")

        await hands.click("Mark ME-1 as done")
        await eventually("the tick finishes a task") { store.issue(issue.id)?.completedAt != nil && store.history(kind: .issue).count == 1 }
        expect(!store.reminders.contains { $0.issueID == issue.id }, "the finished task is quiet")
        await hands.click("Undo")
        await eventually("undo puts it back in the same column") { store.issue(issue.id)?.columnID == columns[2].id && store.history().isEmpty }
        model.finish(issue)

        // Projects
        if let other = store.addProject(name: "Side project", key: "SP") {
            model.openProject(other)
            model.addIssue(QuickParse().issue("First here"))
            expect(store.issues.contains { $0.key == "SP-1" }, "each project numbers its own tasks")
            model.issueFilter.labels = ["hidden"]
            model.openProject(other)
            expect(model.issueFilter.labels == ["hidden"], "the same board keeps its filter")
            model.show(.done)
            if let entry = store.history(kind: .issue).first {
                HistoryRow(entry: entry, model: model).open()
                expect(model.openIssue == issue.id && model.project?.id == issue.projectID, "Done opens the finished task on its board")
                await eventually("the finished task is on screen") { hands.find("Finished") != nil }
                expect(hands.find("Remind me") == nil && hands.find("Reminder on") == nil, "a finished task offers no reminder")
                let added = model.addIssue(model.parser.issue("New here"))
                expect(model.issueFilter.labels.isEmpty && added?.labels == [], "changing boards from Done leaves the old labels behind")
            } else { expect(false, "the finished task is in Done") }
            model.openIssue = nil
            model.openProject(other)
            store.deleteProject(other)
            expect(model.project?.key == "ME", "the board falls back when a project is deleted")
            await pause(200)
        }
        model.issueFilter = Filter()
        model.addIdea("Turn this into a task")
        if let idea = store.ideas.first {
            model.turn(idea, into: .tasks)
            model.openIssue = store.issues.first { $0.title == idea.body }?.id
            await pause(350)
            expect(model.openIssue != nil, "the new task is open")
            model.undo()
            await pause(350)
            await hands.click("Second", role: "AXStaticText")
            await eventually("Undo leaves the board ready to open another card") { store.issue(model.openIssue ?? -1)?.title == "Second" }
            model.openIssue = nil
        }
        let size = controller.panel?.frame.size
        model.show(.ideas)
        await pause(100)
        expect(size == Preferences.usualPanel && controller.panel?.frame.size == size, "the board is in the same window as the lists")
        finish(controller)
    }

    // MARK: Reminders

    static func reminders() async throws {
        try await foldedReminder()
        let (controller, hands) = try await open(.reminders)
        let store = controller.store, model = controller.model, notifier = controller.notifier as! FakeNotifier
        controller.prefs.wrapsUp = false    // around seven it would join in
        await hands.type("call mom tomorrow at 6")
        await pause(200)
        let by12 = await hands.sees("Tomorrow, 6:00"), by24 = await hands.sees("Tomorrow, 18:00")    // as the clock of this Mac is set
        expect(by12 || by24, "the date shows while typing")
        model.saveDrafts()
        await hands.enter()
        await eventually("a reminder is saved with its time") { store.reminders.first.map { $0.title == "Call mom" && $0.due?.minutes == 18 * 60 } ?? false }
        expect(store.setting("drafts") == nil, "sending the reminder clears its saved draft")
        await eventually("and handed to macOS") { notifier.planned.contains { $0.title == "Call mom" } }
        await hands.type("buy a lamp")
        await hands.enter()
        await eventually("a date is optional") { store.reminders.contains { $0.title == "Buy a lamp" && $0.due == nil } || store.reminders.contains { $0.title == "buy a lamp" && $0.due == nil } }

        await hands.click("Call mom", role: "AXStaticText")
        await eventually("a click opens a reminder") { model.openReminder != nil }
        await hands.click("Close")
        await eventually("and Close closes it") { model.openReminder == nil }

        store.addReminder(title: "Stretch", due: Due(.now, hasTime: false, calendar: store.calendar), repeats: .daily)
        await pause(200)
        if let stretch = store.reminders.first(where: { $0.title == "Stretch" }) {
            model.finish(stretch)
            let next = store.reminders.first { $0.id == stretch.id }
            expect(next?.due?.daysAway(from: .now, calendar: store.calendar) == 1 && store.history(kind: .reminder).count == 1, "a daily reminder is logged and comes back tomorrow")
            model.undo()
            expect(store.reminders.first { $0.id == stretch.id }?.due == stretch.due && store.history(kind: .reminder).isEmpty, "undo restores today’s")
            // Near midnight the late start can ring within 90 seconds, along with the bread.
            expect(store.delete(.reminder(stretch.id)), "the next check has just one alarm")
        }

        // Without permission, the icon speaks instead
        controller.closePanel()
        notifier.allowed = false
        await controller.refreshPermission()
        let soon = Date.now.addingTimeInterval(90)
        if let id = store.addReminder(title: "Take the bread out", due: Due(soon, hasTime: true, calendar: store.calendar)) {
            await pause(100)
            expect(notifier.planned.isEmpty, "nothing is handed to macOS when it would be thrown away")
            controller.lookAtClock(now: soon.addingTimeInterval(1))
            await pause(300)
            guard let bubble = controller.bubble, bubble.isVisible else { expect(false, "a speech bubble rings instead"); return finish(controller) }
            let bubbleHands = Hands(window: bubble)
            expect((await bubbleHands.sees("Take the bread out")), "it says what is due")
            await bubbleHands.click("Done")
            await eventually("Done in the bubble finishes it") { !store.reminders.contains { $0.id == id } && store.history().first?.title == "Take the bread out" }
            await eventually("and the bubble goes away") { controller.bubble?.isVisible != true }
            controller.lookAtClock(now: soon.addingTimeInterval(5))
            expect(controller.notes.isEmpty, "it never rings twice")
        }

        let later = soon.addingTimeInterval(180), due = Due(later, hasTime: true, calendar: store.calendar)
        if let task = store.addIssue(title: "Pack", project: store.projects[0].id, due: due) {
            store.addReminder(title: "Pack", due: due, issue: task)
            controller.lookAtClock(now: later.addingTimeInterval(1))
            expect(controller.notes.contains { $0.title == "Pack" }, "the task reminder rings")
            store.finishIssue(task)
            expect(controller.notes.isEmpty && controller.bubble?.isVisible != true, "finishing the task takes its dialog away")
        }

        // Answers from a notification
        if let id = store.reminders.first(where: { $0.title == "Call mom" })?.id {
            let calendar = store.calendar
            func rang() -> String { Due(store.reminders.first { $0.id == id }?.due?.date(calendar: calendar) ?? .now, hasTime: true, calendar: calendar).text }
            controller.respond(to: .snoozeReminder(id, rang: rang(), minutes: 10))
            expect(store.reminders.first { $0.id == id }?.snoozedUntil != nil, "snooze works from a notification")
            controller.respond(to: .openReminder(id))
            expect(controller.panel?.isOpen == true && model.tab == .reminders && model.openReminder == id, "clicking one opens it")
            store.snooze(id, until: nil)
            controller.respond(to: .finishReminder(id, rang: rang()))
            expect(!store.reminders.contains { $0.id == id }, "Done works from a notification")
            controller.respond(to: .finishReminder(999_999, rang: ""))    // long gone
        }
        finish(controller)
    }

    // MARK: Watching

    static func watch() async throws {
        try await restAndMute()
        try await sleepThatNeverCame()
        try await detailsOfAlert()
        try await clickingWithNews()
        let (controller, hands) = try await open(.watch)
        let store = controller.store, model = controller.model, notifier = controller.notifier as! FakeNotifier
        expect((await hands.sees("What should Verso keep an eye on?")), "an empty watchlist offers a start")
        await hands.click("Command")
        await eventually("a template opens the form") { model.editingWatch?.kind == .command }
        let number = store.home.root.appending(path: "number.txt")
        try "5".write(to: number, atomically: true, encoding: .utf8)
        await pause(200)
        if let field = hands.things().first(where: { $0.role == "AXTextField" || $0.role == "AXTextArea" }) { await hands.click(field.frame) }
        await hands.type("cat '\(number.path)'")
        await pause(100)
        await hands.click("Test", role: "AXButton")
        _ = await hands.waitFor("5", role: "AXStaticText", seconds: 6)
        expect((await hands.sees("5")), "Test shows the real value")
        model.editingWatch?.ruleKind = .above
        model.editingWatch?.amount = "10"
        model.editingWatch?.name = "Number"
        await pause(150)
        await hands.click("Start watching")
        await eventually("it is saved") { store.watches.count == 1 && model.editingWatch == nil }
        await eventually("and checked right away", seconds: 8) { store.watches.first?.state.value == "5" }
        expect(notifier.posted.isEmpty, "nothing is announced while all is well")
        try "12".write(to: number, atomically: true, encoding: .utf8)
        if let id = store.watches.first?.id { controller.engine.checkNow(id) }
        await eventually("crossing the line sends one alert with the details", seconds: 8) {
            notifier.posted.count == 1 && notifier.posted[0].title == "Number is above 10" && notifier.posted[0].body.contains("12, was 5")
        }
        if let id = store.watches.first?.id { controller.engine.checkNow(id) }
        await pause(1500)
        expect(notifier.posted.count == 1, "and only one", "\(notifier.posted.map(\.title))")
        await eventually("the badge shows it") { model.waiting == 1 }
        model.watchPage = .alerts
        await eventually("reading alerts clears the badge") { model.waiting == 0 }
        expect((await hands.sees("Number is above 10")), "the alert is listed with its text")

        // Picking a value out of JSON, from a small server on this Mac
        let site = store.home.root.appending(path: "site", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try #"{"build":{"status":"passing","coverage":91.5},"items":[1,2,3]}"#.write(to: site.appending(path: "a.json"), atomically: true, encoding: .utf8)
        let server = Process(), port = Int.random(in: 20000...40000)
        server.executableURL = URL(filePath: "/usr/bin/env")
        server.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", site.path]
        server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try server.run()
        defer { server.terminate() }
        await pause(900)
        var draft = WatchDraft(kind: .json)
        draft.target = "http://127.0.0.1:\(port)/a.json"
        model.editingWatch = draft
        await pause(300)
        await hands.click("Test", role: "AXButton")
        expect(await hands.waitFor("build.coverage", seconds: 6) != nil, "Test lists the values in the response")
        await hands.click("build.coverage")
        await eventually("clicking one picks it") { model.editingWatch?.path == "build.coverage" }
        await pause(150)
        await hands.click("Start watching")
        await eventually("its value arrives", seconds: 8) { store.watches.last?.state.number == 91.5 }

        // Burst
        controller.closePanel()
        controller.announce((0..<5).map { Alert(id: 1000 + $0, title: "T\($0)", body: "", details: [], level: .info, createdAt: .now, seen: false) })
        expect(notifier.summaries == ["5 things happened"], "many at once become one notification")
        if let watch = store.watches.first { model.delete(watch) }
        expect(store.watches.count == 1, "a watch can be removed")
        let blank = WatchDraft(kind: .site)
        model.edit(blank)
        model.editingWatch?.name = "First"
        model.cancelWatch()
        model.undo()
        expect(model.editingWatch?.name == "First", "Undo brings back a discarded draft")
        model.editingWatch?.name = blank.name
        model.cancelWatch()
        expect(model.toast == nil, "putting the original name back leaves no changes to discard")
        model.edit(blank)
        model.editingWatch?.name = "First"
        model.cancelWatch()
        expect(model.toast?.undo != nil, "it still knows what changed")
        model.edit(WatchDraft(kind: .price))
        model.editingWatch?.name = "Second"
        expect(model.toast == nil, "another watch puts the discard offer away")
        model.undo()
        expect(model.editingWatch?.name == "Second", "Undo cannot replace a new watch")

        // Older alerts also kept the reason as a separate detail.
        let reason = Detail("Reason", "Timed out"), last = Detail("Last good value", "12")
        for old in [true, false] {
            for down in [true, false] {
                let details = down ? [] : [last]
                let alert = Alert(id: 1, title: down ? "Site is down" : "Can’t check Site", body: down ? "Timed out" : "Timed out. You’ll hear from this watch again once it works.",
                                  details: (old ? [reason] : []) + details, level: .warning, createdAt: .now, seen: false)
                let row = AlertRow(alert: alert, isNew: true, model: model)
                expect(row.details == details, "only the body gives the reason")
                expect(row.spoken == "New, Warning", "new warnings are announced as such")
                expect(row.tint == (down ? Theme.late : Theme.warn), "only an outage is red")
                expect(controller.note(for: alert).mood == (down ? .late : .warn), "the bubble agrees with the row")
            }
        }
        finish(controller)
        try await comments()
    }

    static func scripts() async throws {
        let controller = try await makeController(demo: false)
        controller.start()
        let store = controller.store, notifier = controller.notifier as! FakeNotifier
        let tool = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent().appending(path: "verso-cli")
        func verso(_ arguments: String..., piping text: String? = nil) throws -> Int32 {
            let process = Process()
            if let text {
                let pipe = Pipe()
                pipe.fileHandleForWriting.write(Data(text.utf8)); try pipe.fileHandleForWriting.close()
                process.standardInput = pipe
            } else { process.standardInput = FileHandle.nullDevice }
            process.executableURL = tool
            process.arguments = arguments
            process.environment = ["VERSO_HOME": store.home.root.path]
            process.standardError = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice
            try process.run(); process.waitUntilExit()
            return process.terminationStatus
        }
        expect(try verso("notify", "Deploy finished", "v2.3 is live", "--hook", "deploys", "--detail", "env=prod", "--link", "https://example.com", "--good") == 0, "the command accepts an alert")
        await eventually("it is announced") { notifier.posted.first.map { $0.title == "Deploy finished" && $0.details == [Detail("env", "prod")] && $0.level == .good } ?? false }
        expect(store.watches.first?.name == "deploys", "its hook appears in the watchlist")
        _ = try verso("task", "Rotate the keys !urgent #ops by tomorrow")
        await eventually("a script can add a task") { store.issues.first.map { $0.title == "Rotate the keys" && $0.priority == .urgent && $0.due != nil } ?? false }
        _ = try verso("remind", "water the plants every day at 8am")
        await eventually("a script can add a reminder") { store.reminders.first?.repeats == .daily }
        _ = try verso("idea", "from the terminal")
        await eventually("a script can add an idea") { store.ideas.count == 1 }
        _ = try verso("notify", piping: "Build failed\n\nerror: no such module\nerror: two more\n")
        await eventually("piped text becomes a title and what is below it") { notifier.posted.contains { $0.title == "Build failed" && $0.body == "error: no such module\nerror: two more" } }
        _ = try verso("notify", "Build done", "-", piping: "in 41 seconds\n")
        await eventually("a dash stands for piped text") { notifier.posted.contains { $0.title == "Build done" && $0.body == "in 41 seconds" } }
        expect(try verso("idea", piping: "") == 2, "nothing at all is a mistake")
        expect(try verso("notify", "x", "--link", "not a link") == 2, "mistakes are reported")
        expect(try verso("explode") == 2, "unknown commands are reported")

        expect(try verso("connect", "github") == 0, "the command accepts GitHub")
        await eventually("it asks gh for the sign-in") { controller.notes.contains { $0.title == "I can’t find your GitHub sign-in" } }

        // Verso is closed; things keep arriving
        if var watch = store.watches.first { watch.mutedUntil = .now.addingTimeInterval(100); store.updateWatch(watch) }
        _ = try verso("notify", "Quiet one", "--hook", "deploys")
        await eventually("a muted hook is listed") { store.alerts.contains { $0.title == "Quiet one" } }
        expect(!notifier.posted.contains { $0.title == "Quiet one" }, "but not announced")
        let home = store.home
        controller.stop(); controller.iconWindow.orderOut(nil)
        _ = try verso("notify", "While you were away")
        let later = try await makeController(demo: false, at: home)
        later.start()
        await eventually("events sent while closed arrive on the next start") { (later.notifier as! FakeNotifier).posted.contains { $0.title == "While you were away" } }
        finish(later)
    }

    // MARK: Quick capture and search

    static func capture() async throws {
        let controller = try await makeController(demo: false)
        controller.start()
        let store = controller.store, model = controller.model
        controller.toggleCapture()
        await pause(400)
        guard let window = controller.capture else { return expect(false, "capture opens") }
        expect(window.isOpen && window.frame.width > 300 && window.frame.height > 60, "capture opens at a usable size", "\(window.frame)")
        expect(!window.frame.intersects(controller.iconWindow.pictureFrame), "next to the icon, not over it")
        let hands = Hands(window: window)
        try store.db.run("PRAGMA query_only = ON")
        await hands.type("A thought")
        await hands.enter()
        expect(window.isOpen && model.captureDraft == "A thought", "when saving fails the words stay")
        expect(await hands.sees("That couldn’t be saved"), "the reason is right there in quick capture")
        try store.db.run("PRAGMA query_only = OFF")
        await hands.click("Dismiss", role: "AXButton")
        await hands.enter()
        await eventually("type, Return, saved") { store.ideas.first?.body == "A thought" }
        await eventually("and it closes itself") { controller.capture?.isOpen == false }

        controller.toggleCapture()
        await pause(350)
        await hands.tab()
        await hands.type("Fix it !urgent")
        let height = window.frame.height
        await pause(200)
        expect(window.frame.height == height, "the preview has its place already", "\(height) → \(window.frame.height)")
        model.captureDraft = "Fix it\nand the other one\nand this !urgent"
        await eventually("it grows with every line, and stays on screen") { window.home.height > height + 25 && NSScreen.screens[0].visibleFrame.contains(window.frame) }
        model.captureDraft = "Fix it !urgent"
        await pause(300)
        await hands.enter()
        await eventually("Tab switches to a task") { store.issues.first.map { $0.title == "Fix it" && $0.priority == .urgent } ?? false }

        controller.toggleCapture()
        await pause(350)
        await hands.tab(); await hands.tab()
        await hands.type("water plants tomorrow")
        await hands.escape()
        await eventually("Escape closes it") { controller.capture?.isOpen == false }
        expect(model.captureDraft == "water plants tomorrow", "and keeps the words", model.captureDraft)
        model.voice.state = .recording(since: .now)
        model.voice.onChange(true)
        expect(controller.pill?.isOpen == true, "recording has its own controls")
        controller.toggleCapture()
        await pause(350)
        expect(model.captureKind == .reminder, "and what they were going to be")
        expect(controller.pill?.isOpen != true, "capture has the space to itself while recording")
        await hands.enter()
        await eventually("the recorder returns after capture") { controller.pill?.isOpen == true && !window.isOpen }
        controller.showCapture()
        model.voice.cancel()
        model.voice.state = .recording(since: .now)
        model.voice.onChange(true)
        expect(controller.pill?.isOpen != true, "starting to record leaves capture clear too")
        model.voice.cancel()
        controller.toggleCapture()
        expect(controller.pill?.isOpen != true, "a stopped recorder stays away")
        await eventually("ready to finish later") { store.reminders.first?.title.lowercased() == "water plants" && store.reminders.first?.due != nil }

        let menu = controller.iconWindow.icon.makeMenu()
        menu.items.firstIndex { $0.title == "Hide for an hour" }.map(menu.performActionForItem)
        model.voice.state = .recording(since: .now)
        model.voice.onChange(true)
        expect(controller.pill?.isOpen == true && !controller.iconWindow.isVisible, "a recording still has controls while the figure is hidden")
        model.voice.state = .blocked
        if let pill = controller.pill { expect(await Hands(window: pill).sees("Verso isn’t allowed"), "the microphone warning stays visible too") }
        model.voice.dismissProblem()
        await eventually("only the recorder goes away") { controller.pill?.isOpen != true && !controller.iconWindow.isVisible }
        controller.showCapture(.idea)
        let long = String(repeating: "word ", count: 10_001)
        model.captureDraft = long
        await pause(400)
        await hands.enter()
        await eventually("a refused capture keeps the original words") { store.problem?.contains("too long") == true && window.isOpen && model.captureDraft == long }
        model.ideaDraft = "A short thought"
        model.saveDrafts()
        let saved = store.setting("drafts") ?? ""
        expect(saved.contains("A short thought") && !saved.contains(long), "a long paste stays in the field while other drafts are saved")
        finish(controller)
    }

    static func search() async throws {
        try await showingResults()
        let (controller, hands) = try await open(.ideas, demo: true)
        let model = controller.model
        await hands.key("f", code: 3, .command)
        await eventually("⌘F opens search") { model.isSearching }
        await pause(250)
        await hands.type("quiz tim")
        expect(await hands.sees("Quiz timer keeps running"), "words are matched from their beginnings")
        await hands.click("Quiz timer keeps running")
        await eventually("a result opens the thing itself") { model.tab == .tasks && model.openIssue != nil && !model.isSearching }
        await hands.escape()
        await pause(200)
        await hands.key("3", code: 20, .command)
        await eventually("⌘3 goes to the third tab") { model.tab == .reminders }
        await hands.key("f", code: 3, .command)
        await pause(200)
        await hands.escape()
        await eventually("Escape leaves search first") { !model.isSearching && controller.panel?.isOpen == true }
        await hands.escape()
        await eventually("then closes the panel") { controller.panel?.isOpen == false }
        model.searchText = "\"* OR NEAR( -- '; DROP TABLE ideas"
        expect(controller.store.search(model.searchText) != nil && !controller.store.ideas.isEmpty, "odd characters are harmless")
        finish(controller)
    }

    // MARK: Settings, Done, and staying safe

    /// A slider follows the pointer from end to end, and nothing around it moves or jumps meanwhile.
    static func sliders() async throws {
        let (controller, hands) = try await open(.ideas)
        let prefs = controller.prefs
        prefs.opacity = 0.5
        controller.showPanel(settings: true)
        await eventually("settings are open") { Motion.running == 0 && controller.model.showsSettings }
        let all: [(String, () -> Double, ClosedRange<Double>)] = [("Icon size", { prefs.iconSize }, Preferences.sizes), ("Icon opacity", { prefs.iconOpacity }, Preferences.opacities), ("Opacity", { prefs.opacity ?? -1 }, 0...1)]
        for (name, value, range) in all {
            guard let first = await hands.waitFor(name, role: "AXSlider") else { expect(false, "\(name): the slider is there"); continue }
            // On a busy Mac the list is only there a moment after the slider, and until then nothing scrolls.
            await eventually("\(name): it can be scrolled to") {
                hands.scroll(to: hands.find(name, role: "AXSlider")?.frame ?? first.frame)
                return hands.find(name, role: "AXSlider").map { hands.window.frame.insetBy(dx: 0, dy: 8).contains($0.frame) } == true
            }
            await pause(300)
            guard let frame = hands.find(name, role: "AXSlider")?.frame else { expect(false, "\(name): it can be reached"); continue }
            let window = hands.window, place = window.frame, scrolled = hands.lists.map(\.contentView.bounds.minY)
            func isStill() -> Bool { window.frame == place && zip(hands.lists, scrolled).allSatisfy { abs($0.contentView.bounds.minY - $1) < 0.6 } }
            func point(_ share: Double) -> CGPoint { window.convertPoint(fromScreen: CGPoint(x: frame.minX + frame.width * share, y: frame.midY)) }
            hands.mouse(.leftMouseDown, point(0.5))
            await pause(60)
            var legs: [[Double]] = [], still = true
            for (from, to) in [(0.5, 1.05), (1.05, -0.05), (-0.05, 1.05), (1.05, 0.5)] {
                var leg: [Double] = []
                for step in 0...30 {
                    hands.mouse(.leftMouseDragged, point(from + (to - from) * Double(step) / 30))
                    await pause(14)
                    leg.append(value())
                    still = still && isStill()
                }
                legs.append(leg)
            }
            hands.mouse(.leftMouseUp, point(0.5))
            await pause(80)
            func climbs(_ leg: [Double]) -> Bool { zip(leg, leg.dropFirst()).allSatisfy { $0 <= $1 + 0.0001 } }
            expect(climbs(legs[0]) && climbs(legs[1].reversed()) && climbs(legs[2]) && climbs(legs[3].reversed()), "\(name): goes where the pointer goes", "\(legs.map { $0.map { ($0 * 100).rounded() / 100 } })")
            expect(legs[0].last == range.upperBound && legs[1].last == range.lowerBound && legs[2].last == range.upperBound, "\(name): from end to end and back", "\(legs.compactMap(\.last))")
            expect(still, "\(name): the window and its page stay where they are", "\(place) \(window.frame) \(scrolled) \(hands.lists.map(\.contentView.bounds.minY))")
            expect((hands.find(name, role: "AXSlider")?.frame).map { hypot($0.minX - frame.minX, $0.minY - frame.minY) < 0.6 } == true, "\(name): and so does the slider itself")
        }
        // What can be undone says so without lying on top of a field or a button.
        let model = controller.model
        model.showsSettings = false
        for (page, thing) in [("a page without", nil), ("the watch editor", "Start watching")] as [(String, String?)] {
            model.show(.watch)
            model.editingWatch = thing == nil ? nil : WatchDraft(kind: .site)
            model.say("Something was removed") {}
            await eventually("\(page): it can be undone") { hands.find("Undo") != nil }
            await pause(450)
            guard let undo = hands.find("Undo")?.frame else { continue }
            expect(undo.minY > hands.window.frame.minY + 8 && hands.window.frame.contains(undo), "\(page): it is in the window")
            if let thing, let other = hands.find(thing)?.frame { expect(undo.minY >= other.maxY, "\(page): it stands above the buttons", "\(undo) \(other)") }
        }
        finish(controller)
    }

    static func settings() async throws {
        let (controller, hands) = try await open(.ideas)
        let model = controller.model, prefs = controller.prefs
        await hands.key(",", code: 43, .command)
        await eventually("⌘, opens settings") { model.showsSettings }
        let chosen = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleShowScrollBars"] as? String
        expect(chosen == "Always" || NSScroller.preferredScrollerStyle == .overlay, "connecting a mouse doesn’t make the window any narrower")
        await pause(250)
        await hands.click("Never")
        await eventually("movement can be turned off") { prefs.motion == .never }
        await hands.click("Verso", role: "AXButton")
        await eventually("Verso can say the alerts itself") { prefs.usesBubble }
        expect(hands.find("macOS", role: "AXButton")?.label == "macOS", "the same choice as in First steps")
        if let field = hands.things().first(where: { $0.role == "AXButton" && $0.label.hasSuffix("⌘N") }) {
            await hands.click(field.label, role: "AXButton")    // scrolls there first
            await pause(150)
            await hands.key("k", code: 40)    // no modifier: must be refused
            expect(prefs.shortcuts["capture"]?.keyCode == 45, "a plain letter can’t become a shortcut")
            await hands.key("k", code: 40, .option)
            expect(await hands.sees("Include Control") && prefs.shortcuts["capture"]?.keyCode == 45, "Option alone is for typing")
            await hands.key("k", code: 40, [.control, .option])
            await eventually("a new combination is saved") { prefs.shortcuts["capture"]?.keyCode == 40 }
            expect(prefs.shortcuts["capture"]?.label == "⌃⌥K", "and shown properly", prefs.shortcuts["capture"]?.label ?? "nil")
        } else { expect(false, "shortcuts are listed", hands.things().map(\.label).filter { !$0.isEmpty }.joined(separator: ", ")) }

        var listening = false
        model.actions.recordShortcut = { listening = $0 }
        await hands.click("⌃⌥K", role: "AXButton")
        await hands.click("⌃⌥⌘V", role: "AXButton")
        expect(listening && hands.things().count { $0.label == "Press keys…" } == 1, "only the last field listens")
        await hands.key("k", code: 40, [.control, .option])
        expect(await hands.sees("Already used for “Write something down”") && prefs.shortcuts["voice"]?.keyCode == 9, "a clash names the action and leaves both choices alone")
        await hands.key("j", code: 38, .control)
        expect(!listening && prefs.shortcuts["voice"]?.keyCode == 38 && prefs.shortcuts["capture"]?.keyCode == 40, "the last field gets the keys")
        model.refusedShortcuts = [.capture]
        let menu = controller.iconWindow.icon.makeMenu()
        let item = menu.items.first { $0.title == Shortcut.Action.capture.title }
        expect(item != nil && item?.attributedTitle == nil, "the menu leaves refused keys out")
        await hands.click("⌃⌥K", role: "AXButton")
        expect(listening, "clicking again starts listening")
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: controller.panel)
        expect(!listening, "leaving the window gives the shortcuts back")
        await pause()
        await hands.click("⌃⌥K", role: "AXButton")
        expect(listening, "a new recording starts")
        controller.closePanel()
        expect(!listening, "closing the panel frees the keyboard at once")
        controller.showPanel(settings: true)

        var outside = OutsideClick()
        expect(!outside.closesPanel(.leftMouseDown, drags: 7) && !outside.closesPanel(.leftMouseUp, drags: 8), "a drag from Finder keeps the drop targets open")
        expect(!outside.closesPanel(.leftMouseDown, drags: 8) && outside.closesPanel(.leftMouseUp, drags: 8), "a click away closes on release")
        expect(!outside.closesPanel(.rightMouseDown, drags: 8) && outside.closesPanel(.rightMouseUp, drags: 8), "a right click closes as well")
        expect(!outside.closesPanel(.leftMouseUp, drags: 8), "a press before the panel opened doesn’t close it")

        expect(await hands.sees("From your next login"), "Settings says when crash recovery starts")

        // A picture of the user's own
        let gif = controller.store.home.root.appending(path: "mine.gif")
        try Pictures.gif(at: gif)
        prefs.theme = .verso
        prefs.accentFromIcon = true
        let settings = SettingsView(model: model), folder = controller.store.home.root.appending(path: "Moves", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: gif, to: folder.appending(path: "done.gif"))
        expect(settings.dropIcon([folder]), "Settings accepts a folder")
        await eventually("a folder dropped in Settings teaches a move") { prefs.poses["done"] != nil }
        expect(settings.dropIcon([gif]), "Settings still accepts a picture")
        await eventually("a GIF becomes the icon", seconds: 6) { prefs.iconFile != nil }
        await eventually("and colours the interface", seconds: 6) { model.accent != Accent() }
        try FileManager.default.removeItem(at: gif)
        expect(prefs.iconFile.map { FileManager.default.fileExists(atPath: controller.store.home.icon.appending(path: $0).path) } == true, "the original can be deleted")
        let kept = prefs.iconFile
        let broken = controller.store.home.root.appending(path: "broken.gif")
        try Data("GIF89a this is not a picture".utf8).write(to: broken)
        controller.wardrobe.useIcon(broken)
        await eventually("a broken file is refused with a message", seconds: 6) { controller.notes.contains { $0.title == "I can’t wear that" } }
        expect(prefs.iconFile == kept, "and the old icon stays")
        controller.wardrobe.useIcon(nil)
        await eventually("the spider comes back") { prefs.iconFile == nil && model.accent == Accent() }

        let again = Preferences(store: controller.store)
        expect(again.motion == .never && again.usesBubble && again.shortcuts["capture"]?.keyCode == 40, "settings are remembered")
        let legacy = Shortcut(keyCode: 45, modifiers: NSEvent.ModifierFlags.option.rawValue)
        prefs.shortcuts["capture"] = legacy
        expect(Preferences(store: controller.store).shortcuts["capture"] == legacy && controller.activeShortcuts["capture"] == legacy, "an old Option shortcut still works")
        model.setFeature(.ideas, on: false)
        model.listen(for: .panel)
        await hands.key("j", code: 38, .control)
        model.setFeature(.ideas, on: true)
        let restored = Preferences(store: controller.store).shortcuts
        expect(restored["panel"]?.keyCode == 38 && restored["voice"] == nil, "reassigned keys stay with the new action")
        finish(controller)
    }

    static func done() async throws {
        let (controller, hands) = try await open(.done, demo: true)
        let store = controller.store
        let total = store.history(limit: 500).count
        let seesTotal = await hands.sees("All, \(total)")
        expect(total >= 7 && seesTotal, "Done lists everything with a count")
        await hands.click("Tasks")
        await pause(250)
        guard let first = store.history(kind: .issue).first else { return finish(controller) }
        controller.model.now = .now
        expect(store.putBack(first), "a finished task can be put back")
        expect(store.issue(first.itemID)?.completedAt == nil && !store.history(limit: 500).contains { $0.id == first.id }, "it is open again and off the list")
        for i in 0..<450 { if let id = store.addReminder(title: "Bulk \(i)") { store.completeReminder(id, now: Date(timeIntervalSince1970: 1_600_000_000 + Double(i / 3))) } }
        var seen: [Int] = [], last: HistoryEntry?
        while true { let page = store.history(after: last, limit: 100); if page.isEmpty { break }; seen += page.map(\.id); last = page.last }
        expect(seen.count == Set(seen).count && seen.count == total - 1 + 450, "a long list pages without gaps or repeats", "\(seen.count)")
        store.tidy(now: .now.addingTimeInterval(400 * 86400))
        expect(store.history(limit: 1000).count == total - 1 + 450, "nothing is ever cleaned out of it")
        await pause(300)
        finish(controller)
    }

    /// What must survive quitting and crashing.
    static func keeping() async throws {
        try await failedIdeaEdit()
        try await failedSmallFields()
        try await clearedTitle()
        try await askedAgain()
        let (controller, hands) = try await open(.tasks)
        let store = controller.store, home = store.home
        let model = controller.model
        model.ideaDraft = "A thought"
        controller.closePanel()
        expect(store.setting("drafts")?.contains("A thought") == true, "closing the panel keeps drafts on disk")
        controller.showCapture(.reminder)
        model.captureDraft = "Tomorrow"
        controller.toggleCapture()
        expect(store.setting("drafts")?.contains("Tomorrow") == true, "closing capture keeps its words too")
        controller.showPanel(.tasks)
        guard let id = store.addIssue(title: "Original", project: store.projects[0].id) else { return expect(false, "a task is added") }
        controller.model.openIssue = id
        await pause(400)
        if let title = hands.things().first(where: { ($0.role == "AXTextArea" || $0.role == "AXTextField") && $0.value == "Original" }) {
            await hands.click(title.frame)
            await hands.key("a", code: 0, .command)
            await hands.type("Typed just before quitting")
        }
        model.issueDraft = "Task"
        model.reminderDraft = "Ring"
        model.noteDrafts[id] = "Note"
        model.stepDrafts[id] = "Step"
        model.ask.drafts = [0: "New?", 1: "Again?"]
        model.edit(WatchDraft(kind: .site))
        model.editingWatch?.headerText = "Never write this"
        await eventually("a pause saves all the composers", seconds: 3) { store.setting("drafts")?.contains("Again?") == true }
        let afterCrash = try await makeController(demo: false, at: home)
        expect(afterCrash.model.issueDraft == "Task" && afterCrash.model.reminderDraft == "Ring" && afterCrash.model.ask.drafts == model.ask.drafts, "unfinished work is on disk before closing")
        afterCrash.stop()
        model.ask.draft().wrappedValue = "Sleeping?"
        controller.sleep()
        expect(store.setting("drafts")?.contains("Sleeping?") == true, "closing the lid saves the last key at once")
        controller.stop()
        let back = try await makeController(demo: false, at: home), drafts = back.model
        let reopened = back.store
        expect(drafts.ideaDraft == "A thought" && drafts.issueDraft == "Task" && drafts.reminderDraft == "Ring", "all three composers survive quitting")
        expect(drafts.captureDraft == "Tomorrow" && drafts.captureKind == .reminder, "capture remembers the kind as well")
        expect(drafts.noteDrafts[id] == "Note" && drafts.stepDrafts[id] == "Step" && drafts.ask.drafts == model.ask.drafts, "each task and chat keeps its own words")
        expect(drafts.editingWatch == nil && reopened.setting("drafts")?.contains("Never write this") == false, "watch credentials stay out of drafts")
        drafts.ideaDraft = ""; drafts.issueDraft = ""; drafts.reminderDraft = ""; drafts.captureDraft = ""
        drafts.noteDrafts = [id: ""]; drafts.stepDrafts = [:]; drafts.ask.drafts = [:]
        back.stop()
        expect(reopened.setting("drafts") == nil, "the last empty field leaves nothing on disk")
        reopened.set("drafts", "{")
        let damaged = try await makeController(demo: false, at: home)
        expect(damaged.model.ideaDraft.isEmpty && damaged.model.ask.drafts.isEmpty, "a damaged draft is ignored")
        damaged.stop()
        expect(reopened.issue(id)?.title == "Typed just before quitting", "quitting saves what was being typed", reopened.issue(id)?.title ?? "nil")
        expect(!home.backupFiles().isEmpty || (try? home.backUp()) == true, "there is a backup")

        // Memory is given back after closing
        controller.closePanel()
        controller.releasePanel()
        expect(controller.panel == nil, "a closed panel is released")
        controller.showPanel(.ideas)
        await pause(300)
        expect(controller.panel?.isOpen == true, "and can be opened again")

        let voice = controller.voice
        var answer: CheckedContinuation<Bool, Never>?
        voice.askForAccess = { await withCheckedContinuation { answer = $0 } }
        voice.start()
        await eventually("the microphone question is waiting") { answer != nil }
        voice.cancel()
        answer?.resume(returning: false)
        await pause()
        expect(voice.state == .idle, "Don’t Allow after Cancel leaves the recorder closed")

        var saved = 0
        voice.onSaved = { _ in saved += 1 }
        for reason in [VoiceDesk.Interruption.microphone, .disk, .hour] {
            voice.state = .recording(since: .now)
            voice.file = VoiceFiles.newURL(in: home.voice)
            voice.interrupted(reason)
            await eventually("an empty recording explains why it stopped", seconds: 1) {
                voice.state == .failed(reason.rawValue + " Nothing of it could be saved.")
            }
        }

        // A recording that a crash cut short
        if let speech = Shell2.say("This was cut off by a crash") {
            final class SilentPlayer: AVAudioPlayer { override func play() -> Bool { true } }
            let player = model.player
            var latest: SilentPlayer?
            player.open = { file in
                let audio = try SilentPlayer(contentsOf: file)
                latest = audio
                return audio
            }
            expect(player.toggle(1, speech), "the first voice note opens")
            if let first = latest { player.audioPlayerDidFinishPlaying(first, successfully: true) }
            expect(player.toggle(2, speech), "a second starts before the first finish is handled")
            await pause()
            expect(player.playing == 2, "the end of the first leaves the second alone")
            if let second = latest { player.audioPlayerDidFinishPlaying(second, successfully: true) }
            await eventually("the end of the second stops playback") { player.playing == nil }

            try FileManager.default.copyItem(at: speech, to: home.voice.appending(path: "recording-2026-01-01 10.00.00-abcd.aac"))
            await controller.voice.pickUp()
            expect(store.ideas.contains { $0.kind == .voice && $0.labels == ["recovered"] }, "a cut-off recording is recovered as a voice note")
            let raw = VoiceFiles.newURL(in: home.voice)
            try FileManager.default.copyItem(at: speech, to: raw)
            voice.file = raw
            voice.state = .recording(since: .now)
            controller.prefs.transcribes = true
            voice.read = { _, _ in
                expect(voice.state == .failed("The microphone went away. Everything up to then is saved."), "the warning is there before transcription")
                return "Kept"
            }
            voice.interrupted(.microphone)
            await eventually("what was heard is kept") { store.ideas.contains { $0.body == "Kept" } }
            expect(saved == 0, "an interruption never announces an ordinary save")

            let another = VoiceFiles.newURL(in: home.voice)
            try FileManager.default.copyItem(at: speech, to: another)
            voice.file = another
            voice.state = .recording(since: .now)
            voice.read = { _, _ in "Also kept" }
            voice.interrupted(.disk)
            voice.state = .recording(since: .now)
            await eventually("an interrupted recording survives starting another") { store.ideas.contains { $0.body == "Also kept" } }
            expect(voice.isRecording && saved == 0, "the earlier warning leaves the new recording alone")
            voice.cancel()
        }
        finish(controller)
    }

    /// Sprite sheets as image generators really make them: not quite even, sometimes stamped, sometimes not sheets at all.
    static func sheets() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "verso-sheets-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func save(_ image: CGImage, _ name: String) throws -> URL { try Sheets.save(image, folder.appending(path: name)) }
        let frames = Sheets.frames

        let grids = [(4, 2, 7, CGSize(width: 1493, height: 640)), (4, 2, 8, CGSize(width: 2048, height: 1024)), (4, 4, 15, CGSize(width: 1024, height: 1024)), (5, 3, 13, CGSize(width: 1500, height: 900)), (6, 1, 6, CGSize(width: 1200, height: 260)), (3, 2, 6, CGSize(width: 900, height: 640))]
        // Some draw lines between the cells or around everything, although nobody asked for them.
        for ((columns, rows, count, size), style) in grids.map({ ($0, "plain") }) + grids.prefix(3).flatMap({ [($0, "with lines"), ($0, "with lines and a border")] }) {
            let name = "\(columns)×\(rows) with \(count), \(style)"
            let file = try save(Sheets.draw(columns, rows, count: count, size: size, stamp: count < columns * rows, lines: style != "plain", border: style.contains("border")), "sheet.png")
            guard let result = try SpriteSheet.convert(file, into: folder, pose: .news) else { expect(false, "a sheet is recognised", name); continue }
            let cut = frames(result)
            expect(cut.count == count, "every frame is found, and an empty or stamped cell is not one", "\(name): \(cut.count)")
            expect(Set(cut.map { "\($0.width)x\($0.height)" }).count == 1, "all frames are the same size", name)
            if let pixels = cut.first.flatMap(SpriteSheet.Pixels.init), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height)) {
                let bytes = pixels.bytes
                let greenish = stride(from: 0, to: bytes.count, by: 4).count { (i: Int) -> Bool in
                    let red = Int(bytes[i]), green = Int(bytes[i + 1]), blue = Int(bytes[i + 2])
                    return bytes[i + 3] > 20 && green > max(red, blue) + 16
                }
                expect(greenish == 0, "no green is left at the edges", "\(name): \(greenish) pixels")
                expect(CGFloat(area.y.count) < size.height / CGFloat(rows) * 0.76, "and nothing of the lines", "\(name): \(area.y.count) high")
            }
        }

        // Wobbles are drawing errors, jumps are not
        func stands(_ move: @escaping (Int) -> CGPoint) throws -> [Double] {
            guard let result = try SpriteSheet.convert(try save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 1600, height: 800), move: move), "moves.png"), into: folder, pose: .news) else { return [] }
            return frames(result).compactMap(SpriteSheet.Pixels.init).compactMap { pixels in pixels.content(in: (0..<pixels.width, 0..<pixels.height)).map { Double($0.y.upperBound) } }
        }
        let wobbly = try stands { CGPoint(x: Double($0 % 3) * 3 - 3, y: Double($0 % 2) * 6) }
        expect((wobbly.max() ?? 99) - (wobbly.min() ?? 0) <= 1, "small wobbles are evened out", "\(wobbly)")
        let jumping = try stands { CGPoint(x: 0, y: $0 == 3 ? 60 : 0) }
        expect((jumping.max() ?? 0) - (jumping.min() ?? 0) > 40, "a jump stays a jump", "\(jumping)")

        // Not sheets
        let single = try save(Sheets.draw(1, 1, count: 1, size: CGSize(width: 800, height: 800)), "single.png")
        try await checkWear(single, in: folder)
        try checkPreviews(single, in: folder)
        let blink = try save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 1600, height: 800), resting: true), "idle.png")
        expect(try SheetTool.problems(blink, .idle).isEmpty, "an idle sheet only needs the eyes to move")
        if let result = try SpriteSheet.convert(single, into: folder, pose: .idle) { expect(frames(result).count == 1, "one figure on green becomes one cut-out") } else { expect(false, "one figure on green is cut out") }
        expect(try SpriteSheet.convert(try save(Sheets.draw(4, 2, count: 8, size: CGSize(width: 800, height: 400), backdrop: CGColor(gray: 1, alpha: 1)), "white.png"), into: folder, pose: .idle) == nil, "a white backdrop is left alone, since the figure may be white too")
        expect(try SpriteSheet.convert(try save(Sheets.draw(1, 1, count: 0, size: CGSize(width: 400, height: 400)), "empty.png"), into: folder, pose: .idle) == nil, "plain green with nothing on it is not an icon")
        let gif = folder.appending(path: "moving.gif"); try Pictures.gif(at: gif)
        expect(try SpriteSheet.convert(gif, into: folder, pose: .idle) == nil, "a real animation is used as it is")
        try Data("not a picture".utf8).write(to: folder.appending(path: "text.png"))
        expect(try SpriteSheet.convert(folder.appending(path: "text.png"), into: folder, pose: .idle) == nil, "something else entirely does no harm")

        // Occasions
        expect(Pose.allCases.allSatisfy { !$0.prompt.contains("  ") && $0.prompt.contains("7. ") }, "every occasion has a complete prompt")
        let alert = Alert(id: 1, title: "", body: "", details: [], level: .warning, createdAt: .now, seen: false)
        expect(Pose.candidates(for: alert, source: .site(url: "")) == [.trouble, .site, .news], "trouble goes before the kind of watch")
        var calm = alert
        calm.level = .good
        expect(Pose.candidates(for: calm, source: .gitlab(server: "")) == [.gitlab, .good, .news], "and anything else after it")

        // Resting: on all day, so it has to be cheap, and it must not freeze
        for (columns, rows, count, size) in [(4, 2, 7, 44.0), (4, 2, 8, 76), (4, 4, 15, 76), (4, 4, 15, 160), (1, 1, 1, 76)] {
            let name = "\(count) frames at \(Int(size)) points"
            guard let file = try SpriteSheet.convert(try save(Sheets.draw(columns, rows, count: count, size: CGSize(width: 1024, height: 1024), resting: true), "rest.png"), into: folder, pose: .idle), Resting.applies(to: file) else { expect(false, "an idle sheet becomes a resting figure", name); continue }
            let rest = try Resting.load(file, size: size, scale: 2, cartoon: false)
            let pictures = Set(rest.images.map(ObjectIdentifier.init)).count, bytes = pictures * rest.images[0].bytesPerRow * rest.images[0].height
            expect(rest.frameRate <= 20 && abs(rest.length - Resting.length) < 0.001, "it needs few redraws", "\(name): \(rest.frameRate) a second, \(rest.length) s")
            expect(pictures <= 26 && bytes < 6 << 20, "and little memory", "\(name): \(pictures) pictures, \(bytes / 1024) KB")
            guard let low = SpriteSheet.Pixels(rest.images[0]), let still = Stance(of: rest), let first = low.content(in: (0..<low.width, 0..<low.height)) else { expect(false, "there is a figure", name); continue }
            let height = Double(first.y.count), middle = Int(still.middle * rest.scale)
            let chest = first.y.upperBound - Int(0.40 * height)
            // The measured feet are rounded to whole pixels. Leave out the row that can straddle the belt.
            let belt = (first.y.upperBound - Int(0.24 * height) + 1) * low.width * 4
            // Count the partly covered pixels too. The head rises by less than a pixel at the usual size.
            func change(_ now: SpriteSheet.Pixels, _ indices: [Int]) -> Double {
                Double(indices.reduce(0) { $0 + Int(now.bytes[$1]) - Int(low.bytes[$1]) }) / 255
            }
            let crown = (0..<(first.y.lowerBound + Int(height * 0.2))).map { ($0 * low.width + middle) * 4 + 3 }
            let leftSide = (0..<middle).map { (chest * low.width + $0) * 4 + 3 }
            let rightSide = (middle..<low.width).map { (chest * low.width + $0) * 4 + 3 }
            var highest = 0.0, left = 0.0, right = 0.0, feet = 0, fixed = true
            for image in rest.images {
                guard let now = SpriteSheet.Pixels(image), let area = now.content(in: (0..<now.width, 0..<now.height)) else { expect(false, "the figure stays in sight", name); continue }
                highest = max(highest, change(now, crown))
                left = max(left, change(now, leftSide))
                right = max(right, change(now, rightSide))
                fixed = fixed && now.bytes[belt...] == low.bytes[belt...]
                feet = max(feet, abs(area.y.upperBound - first.y.upperBound))
                expect(area.y.lowerBound >= 0 && (0..<now.width).allSatisfy { now.bytes[$0 * 4 + 3] < 250 } || area.y.lowerBound > 0, "the head is never cut off", name)
            }
            expect(highest > 0 && highest <= 0.007 * height, "the head barely rises", "\(name): \(highest) of \(height) pixels")
            expect([left, right].allSatisfy { (0.008...0.018).contains($0 / height) }, "the chest fills on both sides", "\(name): \(left), \(right) of \(height) pixels")
            expect(fixed, "nothing below the belt moves", name)
            expect(feet <= 1, "with both feet on the ground", "\(name): \(feet) pixels")
            expect(abs(still.height - size / 1.036) < size * 0.05 || size == 160, "and is as tall as the icon", "\(name): \(still.height)")
        }
        var dice = SystemRandomNumberGenerator()
        let moments = Resting.moments(using: &dice)
        expect(Set(moments.map(\.eyes)) == [0, 1, 2], "it blinks")
        expect(moments.first?.air == 0 && moments.last?.air == 0 && zip(moments, moments.dropFirst()).allSatisfy { abs($0.air - $1.air) <= 2 }, "the breath has no jumps, also where it starts over")
        expect(SpriteSheet.restingPoses(Array(repeating: Sheets.draw(1, 1, count: 1, size: CGSize(width: 20, height: 20)), count: 5)) == nil, "a sheet with a script of its own is played as it is")
    }

    /// If the copy succeeds and saving its name fails, the previous picture must still be there after a restart.
    private static func checkWear(_ file: URL, in folder: URL) async throws {
        let store = try Store(home: Home(root: folder.appending(path: "wear", directoryHint: .isDirectory)))
        let original = try await SheetTool.wear(file, for: .idle, in: store)
        try store.db.execute("PRAGMA query_only = ON")
        do {
            _ = try await SheetTool.wear(file, for: .idle, in: store)
            expect(false, "wear reports a failed save")
        } catch let failure as CheckProblem {
            expect(failure.message == store.problem, "wear explains why the save failed")
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: store.home.icon.path)
        expect(contents == [original], "wear keeps the old picture and discards the staged one")
        expect(Preferences(store: store).iconFile == original, "wear leaves the original setting intact")
    }

    /// Exercise the paths without taking any screenshots or making a movie.
    private static func checkPreviews(_ file: URL, in folder: URL) throws {
        let fm = FileManager.default
        func protects(_ name: String, _ check: () throws -> Void) throws {
            let target = folder.appending(path: name)
            try fm.linkItem(at: file, to: target)
            defer { try? fm.removeItem(at: target) }
            do {
                try check()
                expect(false, "\(name) cannot replace the source")
            } catch let failure as CheckProblem {
                expect(failure.message.contains(name), "the colliding preview is named")
            }
        }
        let shots = { _ = try GlassTest.speechShots(in: folder, icon: file.path) }
        let scenes = { _ = try SceneFilm.outputs(in: folder, figure: file.path, only: "christmas") }
        try protects("5.png", shots)
        try protects("christmas-01.0.png", scenes)
        try protects("christmas.mp4", scenes)
        try fm.copyItem(at: file, to: folder.appending(path: "5.png"))
        try fm.copyItem(at: file, to: folder.appending(path: "christmas.mp4"))
        try shots()
        try scenes()
    }

    /// Years of use: does it still open and react at once?
    static func heavy() async throws {
        try await taskHistory()
        try await longIdea()
        let controller = try await makeController(demo: false)
        let store = controller.store, me = store.projects[0].id, columns = store.columns(of: me)
        try store.db.transaction {
            for i in 0..<5000 { try store.db.run("INSERT INTO ideas (kind, body, labels, created_at) VALUES ('text', ?, ?, ?)", "Idea number \(i) about something worth remembering for later", "label-\(i % 30)", Date.now.addingTimeInterval(Double(-i) * 9000)) }
            for i in 0..<1500 { try store.db.run("INSERT INTO issues (project_id, number, title, column_id, position, created_at) VALUES (?, ?, ?, ?, ?, ?)", me, i + 1, "Task number \(i) with a title of ordinary length", columns[i % 3].id, Double(i), Date.now) }
            for i in 0..<600 { try store.db.run("INSERT INTO reminders (title, due, created_at) VALUES (?, ?, ?)", "Reminder \(i)", Due(.now, hasTime: false, calendar: store.calendar).adding(days: i - 100, calendar: store.calendar).text, Date.now) }
            for i in 0..<20000 { try store.db.run("INSERT INTO history (kind, item_id, title, created_at, done_at) VALUES ('issue', ?, ?, ?, ?)", 100_000 + i, "Finished thing \(i)", Date.now, Date.now.addingTimeInterval(Double(-i) * 3000)) }
        }
        func time(_ what: String, limit: Double, _ work: () throws -> Void) rethrows {
            let start = ContinuousClock.now
            try work()
            let took = Double((ContinuousClock.now - start).components.attoseconds) / 1e15 + Double((ContinuousClock.now - start).components.seconds) * 1000
            print("    \(what): \(Int(took)) ms")
            expect(took < limit, "\(what) stays quick", "\(Int(took)) ms")
        }
        try time("reading everything", limit: 400) { try store.reloadAll() }
        controller.start()
        for tab in AppModel.Tab.allCases {
            time("opening \(tab.title)", limit: 900) { controller.showPanel(tab); controller.panel?.contentView?.layoutSubtreeIfNeeded(); controller.panel?.displayIfNeeded() }
            await pause(150)
        }
        controller.showPanel(.tasks); await pause(200)
        time("a keystroke on a full board", limit: 250) { controller.model.issueDraft += "a"; controller.panel?.contentView?.layoutSubtreeIfNeeded(); controller.panel?.displayIfNeeded() }
        time("searching", limit: 150) { _ = store.search("number 12"); _ = store.history(search: "thing 12", limit: 50) }
        expect(store.historyCount(search: "Finished thing") == 20_000 && store.historyCount(search: "") == nil, "Done counts all matches without loading their rows")
        time("adding an idea", limit: 250) { controller.model.addIdea("One more") }
        time("planning reminders", limit: 150) { controller.planReminders() }
        finish(controller)
    }

    /// "Logging out? Check and close out your tasks before leaving."
    static func leaving() async throws {
        try await quittingDuringAnUpdate()
        try await typingAtSeven()
        let controller = try await makeController(demo: false)
        controller.start()
        let store = controller.store, prefs = controller.prefs, calendar = store.calendar
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
        var asks: Bool { controller.notes.contains(where: \.isWrapUp) }
        func reset() { controller.sleep(); prefs.wrappedUpDay = ""; }
        let project = store.projects[0].id, columns = store.columns(of: project)

        // 23 Dec 2026 is a Wednesday, 26 a Saturday, 27 a Sunday
        controller.lookAtClock(now: at(23, 19))
        expect(!asks && prefs.wrappedUpDay == "2026-12-23", "with nothing open it says nothing, and leaves it at that for the day")
        store.addIssue(title: "Backlog, some day", project: project)
        prefs.wrappedUpDay = ""
        controller.lookAtClock(now: at(23, 19))
        expect(!asks, "a full backlog alone is no reason to ask")

        guard let started = store.addIssue(title: "Half done", project: project, column: columns[1].id), let due = store.addIssue(title: "Due today", project: project, due: Due(year: 2026, month: 12, day: 23)) else { return expect(false, "tasks are added") }
        store.addReminder(title: "Send the report", due: Due(year: 2026, month: 12, day: 23, minutes: 18 * 60))
        expect(controller.model.openToday(at: at(23, 19)).map(\.title) == ["Due today", "Half done", "Send the report"], "it lists what was started, is due or is late", "\(controller.model.openToday(at: at(23, 19)).map(\.title))")
        prefs.wrappedUpDay = ""
        controller.lookAtClock(now: at(23, 18, 59)); expect(!asks, "not before seven")
        controller.lookAtClock(now: at(23, 19, 0)); expect(asks, "it asks at seven")
        expect(controller.notes.first?.title == "Logging out?" && controller.notes.first?.text == "Check and close out your tasks before leaving.", "in the words that were asked for")
        controller.lookAtClock(now: at(23, 19, 10)); expect(controller.notes.count(where: \.isWrapUp) == 1, "once, not twice")

        reset(); controller.lookAtClock(now: at(26, 19)); expect(!asks, "never on Saturday")
        reset(); controller.lookAtClock(now: at(27, 19)); expect(!asks, "never on Sunday")
        reset(); controller.lookAtClock(now: at(28, 19)); expect(asks, "again on Monday")

        // The lid
        reset(); controller.isHere = { false }
        controller.lookAtClock(now: at(24, 19)); expect(!asks, "not while the Mac is locked or asleep")
        controller.isHere = { true }
        controller.lookAtClock(now: at(24, 19, 20)); expect(asks, "but on coming back a little later")
        reset(); controller.lookAtClock(now: at(24, 20, 30)); expect(!asks, "and not when the lid opens again late in the evening")
        controller.lookAtClock(now: at(25, 9)); expect(!asks, "nor the next morning")
        reset(); controller.lookAtClock(now: at(24, 19)); expect(asks, "(asking)")
        controller.sleep(); expect(!asks, "closing the lid puts the question away")

        // In fifteen minutes
        reset(); controller.wrapUp()
        controller.notes.first?.choices.first { $0.title == "In 15 minutes" }?.action()
        controller.notes.first.map { note in controller.dismiss(note) }
        expect(!asks, "it can wait")
        let next = WrapUp.next(after: .now, minutes: prefs.wrapUpMinutes, handled: prefs.wrappedUpDay, snoozedUntil: controller.wrapUpSnooze, calendar: calendar)
        expect(abs(next.timeIntervalSinceNow - 900) < 2, "for fifteen minutes")

        controller.wrapUp()
        controller.showPanel(settings: true)
        prefs.wrapsUp = false
        await pause()
        controller.closePanel()
        expect(!asks && controller.wrapUpSnooze == nil, "turning off the evening question takes it and its snooze away")
        controller.wrapUp()
        expect(asks, "asking by hand still works")
        func waitForQuestion(_ why: String) {
            guard let note = controller.notes.first(where: \.isWrapUp) else { return expect(false, why) }
            note.choices.first { $0.title == "In 15 minutes" }?.press { controller.dismiss(note) }
            guard let until = controller.wrapUpSnooze else { return expect(false, why) }
            expect(!asks && (controller.ringTimer?.fireDate ?? .distantFuture) <= until.addingTimeInterval(1), "the timer waits at most fifteen minutes")
            controller.lookAtClock(now: until.addingTimeInterval(1))
            expect(asks == calendar.isDate(until, inSameDayAs: .now), why)
        }
        waitForQuestion("a question asked by hand comes back with the switch off, until midnight")
        prefs.wrapsUp = true
        let today = Due(.now, hasTime: false, calendar: calendar)
        prefs.calendarChoices.daysOff = [DayOff(today, through: today, title: "Afternoon", part: .second)!]
        await pause()
        controller.wrapUp()
        controller.lookAtClock()
        expect(asks, "an afternoon off leaves the list opened by hand in place")
        waitForQuestion("it comes back on an afternoon off too")
        controller.lookAtClock()
        expect(asks == calendar.isDate(Date.now.addingTimeInterval(900), inSameDayAs: .now), "it stays open after coming back")
        let saturday = at(26, 12)
        expect(WrapUp.isTime(now: saturday, minutes: 1140, handled: "2026-12-26", snoozedUntil: saturday, calendar: calendar), "a snooze can end on Saturday")
        prefs.calendarChoices.daysOff = []
        controller.notes.forEach(controller.dismiss)
        await pause()

        // Closing out
        store.finishIssue(started); store.finishIssue(due)
        if let reminder = store.reminders.first(where: { $0.title == "Send the report" }) { store.completeReminder(reminder.id) }
        reset(); controller.lookAtClock(now: at(28, 19)); expect(!asks, "once everything is ticked off it stays quiet")
        prefs.wrapsUp = false
        store.addIssue(title: "Open again", project: project, column: columns[1].id)
        reset(); controller.lookAtClock(now: at(28, 19)); expect(!asks, "it can be switched off")

        // When it looks next: always ahead, always a workday
        var moment = at(21, 3)
        for _ in 0..<400 {
            let next = WrapUp.next(after: moment, minutes: 19 * 60, handled: "", snoozedUntil: nil, calendar: calendar)
            expect(next > moment && next.timeIntervalSince(moment) < 4 * 86400 && calendar.isWorkday(next), "the next look is ahead and on a workday", "\(moment) → \(next)")
            moment = next
        }
        finish(controller)
    }

    /// Every theme can be read, and its colours are its own however see-through the windows are.
    static func looks() async throws {
        let palettes = Palette.all + characterExamples.map(\.palette)
        for palette in palettes {
            let tones = Tones(palette)
            for (side, name, published, worst) in [(tones.light, "light", palette.light, Tones.glassOverBlack), (tones.dark, "dark", palette.dark, Tones.glassOverWhite)] {
                let place = "\(palette.title) \(name)", glass = Contrast.mix(side.ground, worst, 1 - Tones.usualOpacity)
                for surface in [side.ground, side.raised, side.hover] {
                    expect(Contrast.ratio(side.ink, surface) >= 7, "main text is very clear", place)
                    for (part, color) in [("secondary text", side.ink2), ("small text", side.ink3), ("accent", side.accent), ("late", side.late), ("good", side.good), ("warning", side.warn)] {
                        expect(Contrast.ratio(color, surface) >= 4.5, "\(part) reads on every surface", "\(place): \(Contrast.ratio(color, surface))")
                    }
                    for hue in side.hues { expect(Contrast.ratio(hue, Contrast.mix(surface, hue, Contrast.labelTint)) >= 4.5, "labels read", place) }
                }
                for (part, color, least) in [("main text", side.ink, 4.4), ("secondary text", side.ink2, 4.4), ("small text", side.ink3, 3.35)] {
                    expect(Contrast.ratio(color, glass) >= least, "\(part) reads on macOS’s usual glass over the worst backdrop", "\(place): \(Contrast.ratio(color, glass))")
                }
                for color in [side.accent, side.late, side.good, side.warn] {
                    for surface in [side.ground, side.raised] {
                        expect(Contrast.ratio(color, Contrast.mix(surface, color, Contrast.labelTint)) >= 4.5, "coloured text reads on its wash", place)
                    }
                    expect(Contrast.ratio(color, side.hover) >= 4.5, "coloured text reads on hover", place)
                }
                expect(Contrast.ratio(side.ink3, side.hover) >= 4.5, "counts read on hover", place)
                let look = Look.shared
                look.use(palette, opacity: 1)
                look.use(isDark: name == "dark")
                let ink = Theme.rgb(Theme.ink(on: Theme.hex(side.accent)))
                expect(Contrast.ratio(side.accent, ink) >= 4.5, "text on buttons reads", place)
                expect(Contrast.ratio(side.accent, Contrast.mix(side.accent, ink, look.accent.countOpacity)) >= 4.5, "chosen counts read", place)
                for accent in [look.accent] + [UInt32(0xFFFAEE), 0x0B0820, 0xFF0055].map({ Accent(light: Theme.hex($0), dark: Theme.hex($0)) }) {
                    expect(Contrast.ratio(Theme.rgb(NSColor(accent.opposite)), side.ink) >= 4.5, "Undo reads on a toast", place)
                }
                expect(side.ground == published.ground && side.raised == published.raised && side.hover == published.hover, "the backgrounds are the published ones", place)
            }
        }
        // What the slider may change, and what it may not.
        let look = Look.shared
        func colors() -> [UInt32] { [look.tones.light, look.tones.dark].flatMap { [$0.ground, $0.raised, $0.hover, $0.ink, $0.ink2, $0.ink3, $0.accent, $0.late, $0.good, $0.warn] + $0.hues } }
        for palette in palettes {
            look.use(palette, opacity: 1)
            let solid = colors(), accent = look.accent
            for opacity in [0, 0.1, 0.2, 0.25, 0.31708204049330485, 0.5, Glass.clearest, 0.71, 0.9, 1] {
                look.use(palette, opacity: opacity)
                expect(look.opacity == opacity && colors() == solid && look.accent == accent, "opacity changes no colour", "\(palette.title) at \(opacity)")
            }
        }
        let night = Tones(.named(.tokyoNight)).dark
        expect([night.ink, night.ink2, night.accent, night.late, night.good, night.warn] == [0xC0CAF5, 0xA9B1D6, 0x7AA2F7, 0xF7768E, 0x9ECE6A, 0xFF9E64], "Tokyo Night has its published colours")
        expect(Glass.opacity(systemTint: 0) == Glass.clearest && Glass.opacity(systemTint: 1) == 1, "the slider covers clear to solid")
        expect((0...1).contains(Glass.systemTint()), "the system setting is read", "\(Glass.systemTint())")

        try await characterPages()

        // And on the way through a real window
        let controller = try await makeController(demo: false)
        controller.prefs.theme = .tokyoNight
        controller.prefs.opacity = 1
        controller.start(); controller.showPanel(.ideas); await pause(300)
        let accent = controller.model.accent
        var glass: NSView?
        for opacity in [0.9, 0.62, 0.317, 0.21, 0.2, 0.19, 0.1, 0] {
            controller.prefs.opacity = opacity
            await eventually("the window follows the slider") { Look.shared.opacity == opacity }
            let pane = controller.panel?.contentView as? Pane
            expect(glass == nil || pane?.glass === glass, "it is the same glass at every step, so nothing jumps on the way", "\(opacity)")
            glass = pane?.glass
            await eventually("words get a soft edge once much shines through") { (controller.panel?.surface?.pages.shadow != nil) == (opacity < 0.55) }
            await pause(60)
            guard let layer = controller.panel?.surface?.layer, let ground = layer.backgroundColor.flatMap({ NSColor(cgColor: $0) })?.usingColorSpace(.sRGB) else { expect(false, "the window has a ground"); continue }
            let isDark = controller.panel?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, palette = Palette.named(.tokyoNight), wanted = Theme.hex(isDark ? palette.dark.ground : palette.light.ground)
            expect(abs(ground.alphaComponent - opacity) < 0.01, "only the ground lets more through", "\(ground.alphaComponent) at \(opacity)")
            expect(abs(ground.redComponent - wanted.redComponent) < 0.01 && abs(ground.greenComponent - wanted.greenComponent) < 0.01 && abs(ground.blueComponent - wanted.blueComponent) < 0.01, "and keeps its colour")
            expect(controller.model.accent == accent, "the highlight colour stays")
        }
        let news = SpeechNote(title: "Still here", mood: .warn)
        controller.say(news)
        for theme in [Palette.ID.catppuccin, .character, .flexoki, .tokyoNight] {
            controller.prefs.theme = theme
            await eventually("the number on the icon goes with the theme") { Look.shared.palette.id == theme && controller.iconWindow.icon.accent == Theme.hex(Look.shared.side.accent) }
            expect(controller.bubble?.balloon.accent == controller.model.accent && controller.bubble?.balloon.tint == news.tint.map { NSColor($0) }, "the same open balloon wears the new colours")
        }
        // macOS draws a black line along with its shadow, square around the round corners.
        controller.closePanel()
        controller.showCapture()
        controller.setUp()
        let windows = NSApp.windows.filter { $0 is FloatingPanel }
        expect(windows.count >= 4 && windows.allSatisfy { !$0.hasShadow }, "no window has a black line around it", "\(windows.filter(\.hasShadow).map(\.title))")
        finish(controller)
    }

    static func careful() async throws {
        try await watchingAgain()
        let file = FileManager.default.temporaryDirectory.appending(path: "verso-starts-\(UUID().uuidString)")
        let guardian = LaunchGuard(file: file), start = Date.now
        expect(!guardian.isCrashLooping(now: start) && !guardian.isCrashLooping(now: start.addingTimeInterval(31)) && !guardian.isCrashLooping(now: start.addingTimeInterval(62)), "a few quick restarts are fine")
        expect(guardian.isCrashLooping(now: start.addingTimeInterval(93)), "the fourth in a row starts carefully")
        guardian.isFine()
        expect(!guardian.isCrashLooping(now: start.addingTimeInterval(100)), "a good run resets it")
        guardian.isFine()

        // Permission is asked for once, when something needs it
        let controller = try await makeController(demo: false)
        let notifier = controller.notifier as! FakeNotifier
        notifier.allowed = nil
        controller.start()
        await pause(200)
        expect(notifier.asked == 0, "nothing is asked at the start")
        controller.model.addReminder(QuickParse().reminder("stretch tomorrow at 9"))
        controller.model.addReminder(QuickParse().reminder("stretch again tomorrow at 10"))
        await eventually("the first dated reminder asks") { notifier.asked == 1 }
        await pause(200)
        expect(notifier.asked == 1 && notifier.planned.count == 2, "only once", "\(notifier.asked) \(notifier.planned.count)")
        finish(controller)
    }

    private static func typingAtSeven() async throws {
        let (controller, hands) = try await open(.ideas), store = controller.store, calendar = store.calendar, project = store.projects[0].id
        store.addIssue(title: "Half done", project: project, column: store.columns(of: project)[1].id)
        (controller.prefs.usesBubble, controller.prefs.wrapsUp, controller.prefs.wrappedUpDay) = (true, true, "")
        await hands.type("I am in the middle of")
        controller.model.isPinned = true
        controller.lookAtClock(now: calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 19))!)
        expect(controller.notes.contains(where: \.isWrapUp), "(it asks)")
        expect(controller.panel?.isOpen == true, "the panel stays, or the rest of the sentence goes to another app", "draft: “\(controller.model.ideaDraft)”, pinned: \(controller.model.isPinned)")
        expect(controller.model.ideaDraft == "I am in the middle of", "what was being typed stays")
        let menu = controller.iconWindow.icon.makeMenu()
        if let i = menu.items.firstIndex(where: { $0.title == "Wrap up the day" }) { menu.performActionForItem(at: i) }
        expect(controller.panel?.isOpen == false, "asking by hand makes room for the question")
        finish(controller)
    }

    private static func detailsOfAlert() async throws {
        for (name, leave) in [("the list of pipelines", { (c: Controller) in c.model.pickPipeline("https://git.example") }), ("a form", { c in c.model.edit(WatchDraft(kind: .price)); c.model.editingWatch?.target = "AAPL" })] {
            let (controller, _) = try await open(.watch), model = controller.model
            (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
            leave(controller); await pause(300)
            controller.closePanel()
            controller.announce([try await alert(controller, "The export failed", level: .warning)])
            await pause(400)
            guard let bubble = controller.bubble, bubble.isVisible else { expect(false, "(it is said)"); continue }
            expect(await Hands(window: bubble).click("Details"), "(there is a button)")
            await eventually("(the panel opens)") { controller.panel?.isOpen == true && controller.panel?.isTravelling == false }
            await pause(400)
            let hands = Hands(window: controller.panel!)
            expect(hands.find("The export failed") != nil, "\(name) was left open: “Details” shows the alert", "page \(model.watchPage), still waiting to be said: \(controller.notes.count), read: \(controller.store.alerts.first?.seen == true)")
            if name == "a form" {
                expect(await hands.click("Continue editing"), "the unfinished form can be reopened")
                expect(model.editingWatch?.target == "AAPL", "the address is still there")
            }
            finish(controller)
        }
    }

    private static func clickingWithNews() async throws {
        for (name, leave) in [("Settings", { (c: Controller) in c.model.showsSettings = true }), ("a search", { c in c.model.isSearching = true }), ("nothing", { _ in })] {
            let (controller, _) = try await open(.ideas), model = controller.model
            (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
            leave(controller); await pause(300)
            controller.closePanel()
            _ = try await alert(controller, "The export failed", level: .warning)
            await pause(300)
            expect(model.waiting == 1, "(the number on him says so)")
            controller.iconWindow.icon.onClick()
            await eventually("(the panel opens)") { controller.panel?.isOpen == true && controller.panel?.isTravelling == false }
            await pause(400)
            expect(Hands(window: controller.panel!).find("The export failed") != nil, "\(name) was left open: a click opens it where something is waiting to be read", "page \(model.watchPage), tab \(model.tab), settings \(model.showsSettings), search \(model.isSearching)")
            finish(controller)
        }
    }

    private static func watchingAgain() async throws {
        setenv("VERSO_CAREFUL", "1", 1); defer { unsetenv("VERSO_CAREFUL") }
        let controller = try await makeController(demo: false), store = controller.store
        defer { finish(controller) }
        (controller.prefs.usesBubble, controller.prefs.wrapsUp, controller.prefs.panelSize) = (true, false, Preferences.smallestPanel)
        guard let id = store.addWatch(name: "Status page", source: .command(line: "echo 5", pick: ""), rule: .above(10)) else { return expect(false, "a watch is saved") }
        let before = Date.now.addingTimeInterval(-9 * 3600)
        store.record(id, state: WatchState(), draft: nil, next: .now, now: before)
        _ = store.ask("Still there?", in: nil, begins: (.claude, ""))
        let raw = store.home.voice.appending(path: "unfinished.aac")
        try Data().write(to: raw)
        controller.start()
        expect(controller.notes.map(\.title) == ["Starting carefully"], "it starts carefully")
        controller.dismissAll()
        controller.engine.checkNow(id)
        controller.showPanel(.watch)
        guard let panel = controller.panel else { return expect(false, "Watch opens") }
        let hands = Hands(window: panel)
        await eventually("Watch still offers a way back after Clear all") { hands.find("Turn them back on") != nil && !panel.isTravelling }
        expect(hands.find("Checked") == nil && hands.find("Check now") == nil && store.watches.first?.state.value == nil, "no check or green status while off")
        expect(store.unfinishedAnswers().count == 1 && FileManager.default.fileExists(atPath: raw.path), "questions and recordings are left alone")
        await hands.click("Turn them back on")
        await eventually("one click resumes checks and unfinished work") {
            store.watches.first?.state.value == "5" && store.unfinishedAnswers().isEmpty && !FileManager.default.fileExists(atPath: raw.path)
        }
        expect(hands.find("Turn them back on") == nil, "the offer goes away once watching")
    }

    private static func sleepThatNeverCame() async throws {
        let controller = try await makeController(demo: false), store = controller.store
        defer { finish(controller) }
        (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
        controller.start()
        let id = store.addWatch(name: "Number", source: .command(line: "echo 5", pick: ""), rule: .above(10)) ?? 0
        await eventually("watching") { store.watches.first?.state.value == "5" }
        let soon = Date.now.addingTimeInterval(2)
        if let reminder = store.addReminder(title: "Turn off the stove", due: nil) { store.snooze(reminder, until: soon) }
        controller.sleep()
        controller.iconWindow.icon.point(at: true); controller.iconWindow.icon.point(at: false)
        expect(controller.ringTimer != nil, "hovering brings back the timer after a cancelled sleep")
        await eventually("the reminder still rings") { controller.notes.contains { $0.title == "Turn off the stove" } }
        controller.sleep()
        controller.showPanel(.watch)
        let before = store.watches.first?.checkedAt
        controller.engine.checkNow(id)
        await eventually("opening Watch wakes the engine") { store.watches.first?.checkedAt != before }
        controller.sleep()
        let last = store.watches.first?.checkedAt
        controller.model.checkNow(id)
        await eventually("Check now wakes it even if Watch stayed open") { store.watches.first?.checkedAt != last }

        controller.closePanel()
        controller.sleep()
        controller.iconWindow.icon.point(at: true)
        controller.iconWindow.icon.point(at: false)
        guard let due = store.addReminder(title: "Call back") else { return expect(false, "added a reminder") }
        store.snooze(due, until: .now.addingTimeInterval(0.5))
        controller.ringTimer?.invalidate()    // The run loop timer does not count time asleep.
        controller.engine.sleep()
        await pause(1100)
        let checked = store.watches.first?.checkedAt
        controller.wake()
        expect(controller.notes.contains { $0.title == "Call back" }, "a real wake checks the clock even after an early hover")
        controller.engine.checkNow(id)
        await eventually("the engine woke too") { store.watches.first?.checkedAt != checked }
    }

}

enum Pictures {
    static func gif(at url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 12, nil) else { throw CheckProblem("No GIF writer") }
        for i in 0..<12 {
            let context = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 0.9, green: 0.25, blue: 0.1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 40 + i * 4, y: 40, width: 100, height: 100))
            CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]] as CFDictionary)
        }
        if !CGImageDestinationFinalize(destination) { throw CheckProblem("Could not write a GIF") }
    }
}
