import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Ticking off, moving and snoozing by typing a few letters, from any app.
    static func doing() async throws {
        let controller = try await makeController(demo: false)
        controller.start()
        defer { finish(controller) }
        let model = controller.model, store = controller.store
        let project = store.projects[0].id
        for title in ["Fix login page", "Write to the bank", "Login tests"] { _ = store.addIssue(title: title, project: project) }
        store.addReminder(title: "Call Anna", due: Due(.now.addingTimeInterval(7200), hasTime: true, calendar: store.calendar))
        store.addIdea("A garden with a pond")
        func issue(_ title: String) -> VersoCore.Issue { store.issues.first { $0.title == title }! }
        func column(_ id: Int) -> String { store.columns.first { $0.id == id }?.name ?? "" }
        let progress = store.columns.filter { $0.projectID == project && !$0.isDone }.sorted { $0.position < $1.position }[1]

        expect(model.prefs.shortcuts["doing"]?.label == "⌥Space", "it has a shortcut of its own", model.prefs.shortcuts["doing"]?.label ?? "none")
        controller.toggleDoing()
        await pause(400)
        guard let window = controller.doing else { return expect(false, "the window opens") }
        let hands = Hands(window: window)
        // Nothing moves while somebody types: a list that gets shorter took the whole window along, and it looked as if it had closed.
        await eventually("it has opened") { !window.isTravelling }
        let still = window.frame
        for text in ["mo", "hello", "move login ", "zz"] {
            for letter in text {
                await hands.type(String(letter))
                await pause(350)
                if window.frame != still { expect(false, "the window keeps its place and its size", "\(still.size) became \(window.frame.size) at “\(letter)” of “\(text)”"); break }
            }
            controller.toggleDoing(); await pause(450)
            controller.toggleDoing(); await pause(450)
            await eventually("open again") { window.isOpen && !window.isTravelling }
        }
        expect(window.frame == still, "the window keeps its place and its size", "\(still) and \(window.frame)")
        expect(window.isOpen && !window.frame.intersects(controller.iconWindow.pictureFrame), "next to the figure, not over it")
        expect(await hands.sees("Mark as done") && hands.find("Snooze") != nil, "it says what it can do")
        await hands.enter()
        expect(model.doing == Doing() && window.isOpen, "a Return before anything is chosen does nothing")
        await hands.type("move login")
        expect(model.doing.verb == .move && model.doing.text == "login", "the verb becomes part of the sentence", model.doing.text)
        expect(hands.find("Fix login page") != nil && hands.find("Login tests") != nil && hands.find("Write to the bank") == nil, "the list has what fits")
        func place() -> Int? { model.doingChoices.firstIndex { $0.effect == model.doingChoice } }
        await eventually("the first one is chosen") { place() == 0 }
        await hands.press("\u{F701}", code: 125)
        expect(place() == 1, "the arrow keys go through it", "\(place() ?? -1)")
        await hands.press("\u{F701}", code: 125)
        expect(place() == 0, "and around its end")
        let shown = model.doingChoice
        _ = store.addIssue(title: "Login just arrived", project: project)
        expect(model.doingChoice == shown && place() == 1, "what comes in meanwhile isn’t chosen in its place")
        let fix = issue("Fix login page")
        model.doingChoice = .target(.issue(fix.id))
        await hands.enter()
        await eventually("Return fills the blank") { model.doing.target == .issue(fix.id) && model.doing.text.isEmpty }
        expect(await hands.sees(progress.name), "then come the columns")
        await hands.press("\u{7F}", code: 51)
        await eventually("Backspace goes back") { model.doing.target == nil && model.doing.verb == .move }
        await hands.type("login page to \(progress.name.lowercased())")
        await eventually("typed in one go it is the same") { model.doingChoices.first?.effect == .act(.move(issue: fix.id, column: progress.id)) }
        await hands.enter()
        await eventually("moved") { store.issue(fix.id)?.columnID == progress.id }
        await eventually("and it closes itself") { controller.doing?.isOpen == false }
        await eventually("the bubble says so, with a way back") { controller.notes.contains { $0.title == "\(fix.key) moved to \(progress.name)" && $0.choices.map(\.title) == ["Undo"] } }
        controller.notes.first { $0.title.hasPrefix(fix.key) }?.choices.first?.action()
        expect(model.toast == nil, "once, and not in the main window as well")
        expect(store.issue(fix.id)?.columnID == fix.columnID, "which works", column(store.issue(fix.id)?.columnID ?? 0))

        controller.toggleDoing()
        await pause(350)
        expect(model.doing == Doing(), "every time from the start")
        await hands.type("done garden")
        model.doing.text += "x"
        expect(!model.takeChoice() && !store.ideas.isEmpty, "letters that came with Return haven’t been looked at yet")
        model.doing.text.removeLast()
        model.settleDoing()
        await pause(150)
        try store.db.run("PRAGMA query_only = ON")
        await hands.enter()
        expect(window.isOpen && !store.ideas.isEmpty, "when saving fails it stays open")
        expect(await hands.sees("That couldn’t be saved"), "and says why")
        try store.db.run("PRAGMA query_only = OFF")
        store.problem = nil
        await hands.enter()
        await eventually("an idea is ticked off") { store.ideas.isEmpty && controller.doing?.isOpen == false }

        controller.toggleDoing()
        await pause(350)
        await hands.type("snooze anna to tomorrow 9am")
        await hands.enter()
        await eventually("a reminder is put off") { store.reminders.first?.snoozedUntil.map { store.calendar.isDateInTomorrow($0) && store.calendar.component(.hour, from: $0) == 9 } == true }

        // Adding. Nothing of it may move the window either.
        func open(_ text: String) async {
            controller.toggleDoing()
            await pause(450)
            await eventually("open for “\(text)”") { window.isOpen && !window.isTravelling }
            let before = window.frame
            await hands.type(text)
            await pause(200)
            expect(window.frame == before && before.size == still.size, "the window stays as it is at “\(text)”", "\(before) became \(window.frame)")
        }
        func undo(_ title: String) async {
            await eventually("the bubble says “\(title)”") { controller.notes.contains { $0.title == title && $0.choices.map(\.title) == ["Undo"] } }
            controller.notes.first { $0.title == title }?.choices.first?.action()
        }
        await open("add buy oats #food")
        expect(model.doingChoices.count == 3 && model.doingChoices.first?.detail == "Task · \(store.projects[0].name) · #food", "it says what it would become", model.doingChoices.map(\.detail).joined(separator: " | "))
        await hands.enter()
        await eventually("a task is there") { store.issues.contains { $0.title == "Buy oats" && $0.labels == ["food"] } && !window.isOpen }
        await undo("\(issue("Buy oats").key) added")
        expect(!store.issues.contains { $0.title == "Buy oats" }, "and can be taken back")
        await open("add ")
        await hands.enter()
        expect(window.isOpen && model.doing.kind == nil, "a Return before anything is chosen does nothing here either")
        await hands.press("\u{F701}", code: 125)
        await hands.press("\u{F701}", code: 125)
        await hands.enter()
        await eventually("then it is a reminder") { model.doing.kind == .reminder }
        expect(window.frame == still, "still the same window", "\(window.frame.size)")
        await hands.enter()
        expect(window.isOpen, "an empty one isn’t added")
        await hands.type("call mom tomorrow at 5pm")
        expect(window.frame == still, "and with a time in it", "\(window.frame.size)")
        try store.db.run("PRAGMA query_only = ON")
        await hands.enter()
        expect(window.isOpen && !store.reminders.contains { $0.title == "Call mom" } && model.doing.text.hasPrefix("call mom"), "when saving fails the words stay")
        try store.db.run("PRAGMA query_only = OFF")
        store.problem = nil
        await hands.enter()
        await eventually("it is added") { store.reminders.first { $0.title == "Call mom" }?.due.map { $0.minutes == 17 * 60 && store.calendar.isDateInTomorrow($0.date(calendar: store.calendar)) } == true && !window.isOpen }
        await open("new idea a boat with a roof")
        await hands.enter()
        await eventually("and an idea") { store.ideas.contains { $0.body == "a boat with a roof" } }
        let boat = store.ideas.first { $0.body == "a boat with a roof" }!.id
        // With a second project
        let here = model.project?.id
        guard let work = store.addProject(name: "Work", key: "WO") else { return expect(false, "a second project") }
        await open("add pay rent")
        expect(model.doingPlaces?.here == here && model.doingChoices.count == 3, "a new task goes to the project on the page")
        if let folder = ProcessInfo.processInfo.environment["VERSO_LOOK"] { Shell2.shoot(window, folder + "/places.png") }
        await hands.click("Work")
        await eventually("until another one is clicked") { model.doingPlaces?.here == work && model.doingChoices.first?.detail == "Task · Work" }
        await eventually("(the cursor is back)") { window.firstResponder is NSTextView }
        await hands.type("al")
        expect(model.doing.text == "pay rental" && model.doingPlaces?.here == work, "and one can go on typing", model.doing.text)
        await hands.enter()
        await eventually("added there") { store.issues.contains { $0.title == "pay rental" && $0.projectID == work } && !window.isOpen }
        expect(model.project?.id == here, "the page stays where it was")
        await undo("WO-1 added to Work")
        await open("add pay rent in work")
        expect(model.doingPlaces?.here == work, "naming it does the same")
        await hands.enter()
        await eventually("(added)") { store.issues.contains { $0.title == "pay rent" && $0.projectID == work } }
        await open("add call dad tomorrow at 5pm")
        expect(model.doingChoices.first?.detail.hasPrefix("Reminder") == true, "with a time it is a reminder first")
        await hands.click("Work")
        await eventually("with a project it is a task") { model.doingChoice == .act(.add(.task, "call dad tomorrow at 5pm", project: work)) }
        await hands.escape(); await pause(300)
        await open("add pay tax")
        expect(model.doingPlaces?.here == here, "the next one starts with the page again")
        await hands.escape(); await pause(300)
        await open("delete pay")
        expect(model.doingPlaces == nil && model.doingChoices.contains { $0.title == "pay rent" && $0.detail.contains("Work") }, "deleting looks in all of them, and says where", model.doingChoices.map(\.detail).joined(separator: " | "))
        await hands.escape(); await pause(300)
        // Words for something new outlast whatever comes in between, until they are saved or given up.
        await open("add idea a tower")
        func again(_ how: String) async {
            await eventually("closed by \(how)") { !window.isOpen }
            await pause(300)
            controller.toggleDoing()
            await eventually("open again") { window.isOpen && !window.isTravelling }
            await pause(300)
            expect(model.doing.text == "idea a tower", "the words are still there after \(how)", model.doing.text)
        }
        controller.toggleCapture(); await pause(400); controller.toggleCapture()
        await again("quick capture")
        await hands.enter()
        expect(window.isOpen && !store.ideas.contains { $0.body == "a tower" }, "a Return meant for something else doesn’t add them")
        controller.showPanel(.ideas); await pause(400)
        expect(!window.isOpen, "(the main window is in front)")
        controller.closePanel()
        await again("the main window")
        let icon = controller.iconWindow.icon, at = CGPoint(x: controller.iconWindow.frame.midX, y: controller.iconWindow.frame.midY), now = ProcessInfo.processInfo.systemUptime
        icon.press(at: at, time: now)
        icon.drag(to: CGPoint(x: at.x - 20, y: at.y), at: now + 0.1)
        icon.drag(to: at, at: now + 0.5)
        icon.release(clicks: 1, at: now + 1.5)
        await eventually("(down)") { !icon.isHeld }
        await again("a drag")
        await hands.type(" by the sea")
        expect(model.doing.text == "idea a tower by the sea", "the words are still there, and one can go on", model.doing.text)
        await hands.enter()
        await eventually("(added)") { store.ideas.contains { $0.body == "a tower by the sea" } }
        await open("add nonsense")
        await hands.escape(); await pause(300)
        await open("")
        expect(model.doing == Doing(), "given up, or done, it starts afresh", model.doing.text)
        await hands.escape(); await pause(300)
        // Deleting, with the way back.
        await open("delete boat")
        await hands.enter()
        await eventually("an idea is deleted") { !store.ideas.contains { $0.id == boat } && !window.isOpen }
        await undo("“a boat with a roof” deleted")
        expect(store.ideas.contains { $0.id == boat }, "and back again")
        await open("remove call mom")
        await hands.enter()
        await eventually("a reminder is deleted") { !store.reminders.contains { $0.title == "Call mom" } }
        await undo("“Call mom” deleted")
        expect(store.reminders.contains { $0.title == "Call mom" }, "and back again")
        await open("login tests")
        await hands.enter()
        await eventually("an item first") { model.doing.target != nil }
        await hands.type("delete")
        await hands.enter()
        let tests = store.issues.first { $0.title == "Login tests" }
        expect(tests == nil, "a task is deleted")
        await eventually("which the bubble says") { controller.notes.contains { $0.title.hasSuffix(" deleted") && !$0.title.hasPrefix("“") } }
        controller.notes.first { $0.title.hasSuffix(" deleted") && !$0.title.hasPrefix("“") }?.choices.first?.action()
        expect(store.issues.contains { $0.title == "Login tests" }, "and back again")

        controller.toggleDoing()
        await pause(350)
        await hands.type("open bank")
        await hands.enter()
        await eventually("and anything can be opened") { controller.panel?.isOpen == true && model.tab == .tasks && model.openIssue == issue("Write to the bank").id && controller.doing?.isOpen == false }

        controller.toggleDoing()
        await pause(350)
        expect(controller.panel?.isOpen == false && window.isOpen, "one window at a time")
        await eventually("ready to type") { window.firstResponder is NSTextView }
        await hands.type("zz")
        window.makeFirstResponder(nil)
        await eventually("a lost cursor comes back") { window.firstResponder is NSTextView }
        await pause(150)
        await hands.type("z")
        expect(model.doing.text == "zzz", "behind what was typed", model.doing.text)
        expect(await hands.sees("Nothing open fits that."), "nothing found is said")
        await hands.enter()
        expect(window.isOpen, "and Return does nothing then")
        await hands.escape()
        await eventually("Escape closes it") { controller.doing?.isOpen == false }
        controller.toggleDoing(); await pause(300)
        controller.hasKeyboard = { _ in false }
        controller.doingSettles = 60
        window.onResignKey?()
        await pause(150)
        expect(window.isOpen, "a keyboard lost while it opens is taken back")
        controller.doingSettles = 0
        window.onResignKey?()
        await eventually("going on in another app closes it too") { controller.doing?.isOpen == false }
        controller.toggleDoing(); await pause(300)
        controller.toggleCapture(); await pause(400)
        expect(controller.doing?.isOpen == false && controller.capture?.isOpen == true, "writing something down takes its place")
        controller.toggleCapture(); await pause(300)
        // Left with a key, and straight into something else: once at once, once when it is long gone.
        for wait in [60, 1500] {
            controller.toggleDoing(); await pause(500)
            await hands.type("mo")
            await hands.escape(); await pause(wait)
            controller.toggleCapture(); await pause(700)
            if let capture = controller.capture { await Hands(window: capture).type("still here") }
            expect(model.captureDraft == "still here", "the next window has the cursor, after \(wait) ms", model.captureDraft)
            model.captureDraft = ""
            controller.toggleCapture(); await pause(300)
            controller.showPanel(.ideas); await pause(700)
            if let panel = controller.panel { await Hands(window: panel).type("here too") }
            expect(model.ideaDraft == "here too", "and so has the main one", model.ideaDraft)
            model.ideaDraft = ""
            controller.closePanel(); await pause(500)
        }
        expect(controller.doing?.contentView == nil, "nothing of it stays behind")
        controller.toggleDoing(); await pause(500)
        await hands.type("done\nbank\n")
        expect(model.doing.verb == .done && !model.doing.text.contains { $0.isNewline } && model.doingChoices.first?.title.contains("bank") == true, "a pasted line break is a space", model.doing.text)
        await hands.escape(); await pause(400)
        store.addReminder(title: "Remember Wednesday's management meeting", due: Due(.now.addingTimeInterval(7200), hasTime: true, calendar: store.calendar))
        controller.toggleDoing(); await pause(600)
        await hands.type("snooze management")
        await hands.enter(); await pause(400)
        expect(model.doing.target != nil && window.frame.height == still.height, "a long name fits into the line", "\(window.frame.height)")
        controller.sleep()
        expect(controller.doing?.isOpen == false, "it goes when the Mac sleeps")
        controller.wake(); await pause(300)
        for feature in [Feature.tasks, .reminders, .ideas] { model.setFeature(feature, on: false) }
        controller.toggleDoing(); await pause(300)
        expect(controller.doing?.isOpen == false, "with nothing to do it on, it isn’t there")
    }
}
