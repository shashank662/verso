import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Everything about one item in the small window, from any app.
    static func cards() async throws {
        let controller = try await makeController(demo: false)
        controller.start()
        defer { finish(controller) }
        let model = controller.model, store = controller.store, calendar = store.calendar
        guard let home = store.projects.first?.id, let work = store.addProject(name: "Work", key: "WO"),
              let rent = store.addIssue(title: "Pay rent", project: home, details: "By transfer") else { return expect(false, "tasks to edit") }
        store.addReminder(title: "Call Anna", due: Due(.now.addingTimeInterval(7200), hasTime: true, calendar: calendar))
        store.addIdea("A garden with a pond")
        controller.toggleDoing(); await pause(500)
        guard let line = controller.doing else { return expect(false, "the window opens") }
        let hands = Hands(window: line)
        func shoot(_ name: String) { if let folder = ProcessInfo.processInfo.environment["VERSO_LOOK"], let window = controller.capture { Shell2.shoot(window, folder + "/\(name).png") } }
        /// Types a line and waits for the card.
        func open(_ text: String, details: Bool = false) async -> Hands? {
            if controller.doing?.isOpen != true { controller.toggleDoing(); await pause(450) }
            await hands.type(text)
            await pause(200)
            if details, let folder = ProcessInfo.processInfo.environment["VERSO_LOOK"] { Shell2.shoot(line, folder + "/line.png") }
            if details { await hands.click("Add with details ⌘⏎") } else { await hands.enter() }
            await eventually("everything about “\(text)”") { model.card != nil && controller.capture?.isOpen == true && controller.doing?.isOpen == false }
            guard let window = controller.capture else { return nil }
            await eventually("(it has opened)") { !window.isTravelling && window.firstResponder is NSTextView }
            await pause(200)
            return Hands(window: window)
        }
        func bubble(_ title: String) async -> SpeechNote? {
            await eventually("the bubble says “\(title)”") { controller.notes.contains { $0.title == title && $0.choices.map(\.title) == ["Undo"] } }
            return controller.notes.first { $0.title == title }
        }
        func closed() async { await eventually("it closes") { controller.capture?.isOpen == false && model.card == nil } }

        // A task
        guard let task = await open("edit rent") else { return expect(false, "a window for it") }
        let key = store.issue(rent)!.key
        shoot("task")
        for part in ["Type: Task", "Priority: Medium", "Due date", "Labels", "Checklist", "Project", "Column", "Open in Verso"] { expect(await task.sees(part), "“\(part)” can be changed") }
        await task.type(" and power")
        expect((controller.capture?.firstResponder as? NSTextView)?.string == "Pay rent and power", "the cursor is behind the title", (controller.capture?.firstResponder as? NSTextView)?.string ?? "none")
        await eventually("saved while typing") { store.issue(rent)?.title == "Pay rent and power" }
        await task.press("\t", code: 48)
        await pause(150)
        await task.type("X")
        await eventually("Tab goes on to the details") { store.issue(rent)?.details.contains("X") == true && store.issue(rent)?.details.contains("By transfer") == true }
        await task.press("\r", code: 36, modifiers: .shift)
        await task.type("By Friday")
        await eventually("⇧Return starts a new line in the details") { store.issue(rent)?.details.hasSuffix("\nBy Friday") == true }
        await task.type("!")
        await task.escape()
        await closed()
        expect(store.issue(rent)?.details.contains("!") == true, "the last letter is saved as well", store.issue(rent)?.details ?? "")
        expect(controller.notes.isEmpty, "nothing is said about an edit", controller.notes.map(\.title).joined(separator: ", "))
        var plain = store.issue(rent)!
        (plain.title, plain.details) = ("Pay rent", "By transfer")
        store.updateIssue(plain)

        // To another project
        if let task = await open("edit rent") {
            model.move(store.issue(rent)!, toProject: work)
            await pause(300)
            shoot("moved")
            expect(store.issue(rent)?.key == "WO-1", "it has a number of the other project")
            expect(await task.sees("\(key) is WO-1 now"), "which the card says")
            await task.click("Undo")
            await eventually("and takes back") { store.issue(rent)?.key == key }
            await task.escape()
            await closed()
        }
        // A remark is shown in it, and doesn't close it
        store.addIdea("Words")
        if let idea = await open("edit words") {
            let id = store.ideas.first { $0.body == "Words" }!.id
            try store.db.run("UPDATE ideas SET kind = 'voice', body = '' WHERE id = ?", id)
            try store.loadIdeas()
            await pause(200)
            await idea.click("Make it a task")
            expect(await idea.sees("There are no words in this one yet") && model.card != nil, "a remark stays in the card")
            await idea.escape()
            await closed()
            store.delete(.idea(id))
        }

        // Left open for another app, and something due comes
        if let task = await open("edit rent") {
            controller.hasKeyboard = { _ in false }
            controller.capture?.onResignKey?()
            await pause(200)
            expect(controller.capture?.isOpen == true, "it stays open while somebody looks something up")
            controller.hasKeyboard = { $0.isKeyWindow }
            await task.type(" soon")
            controller.showPanel(.ideas); await pause(400)
            expect(model.card == nil && store.issue(rent)?.title == "Pay rent soon", "the main window takes its place, and nothing typed is lost", store.issue(rent)?.title ?? "")
            // The main window kept its cursor in the title while it was closed.
            model.show(.tasks); model.openIssue = rent; await pause(500)
            if let panel = controller.panel {
                let main = Hands(window: panel)
                await main.click("Title")
                await pause(200)
                await main.press("\u{F703}", code: 124, modifiers: .command)
                await main.type(" ")
                await pause(800)
                controller.closePanel(); await pause(400)
                if let task = await open("edit rent") { await task.type(" again"); await task.escape(); await closed() }
                controller.showPanel(.tasks); model.openIssue = rent; await pause(500)
                await main.click("Title"); await pause(150)
                await main.type("!")
                await pause(800)
                expect(store.issue(rent)?.title.contains("again") == true, "words from the small window are not written over", store.issue(rent)?.title ?? "")
            }
            controller.closePanel(); await pause(300)
        }

        // Done and deleted from there
        if let task = await open("edit rent") {
            await task.click("Mark as done")
            await closed()
            expect(store.issue(rent)?.completedAt != nil, "ticked off")
            (await bubble("\(key) moved to Done"))?.choices.first?.action()
            expect(store.issue(rent)?.completedAt == nil, "and back")
        }

        // A reminder
        if let reminder = await open("edit anna") {
            shoot("reminder")
            await reminder.type(" and Ben")
            await reminder.press("\t", code: 48)
            await pause(150)
            await reminder.type("Bring the keys")
            await eventually("title and notes") { store.reminders.first { $0.title == "Call Anna and Ben" }?.notes == "Bring the keys" }
            expect(reminder.find(Repeat.never.label) != nil, "how often can be changed", reminder.things().map(\.label).joined(separator: " | "))
            await reminder.escape()
            await closed()
        }

        // An idea, over several lines
        if let idea = await open("edit garden") {
            shoot("idea")
            await idea.type(" and fish")
            await eventually("saved") { store.ideas.contains { $0.body == "A garden with a pond and fish" } }
            await idea.click("Make it a task")
            await closed()
            expect(store.issues.contains { $0.title == "A garden with a pond and fish" } && store.ideas.isEmpty, "it can become a task")
        }

        // Added, with more to say about it
        controller.dismissAll()
        if let new = await open("add buy oats tomorrow", details: true) {
            shoot("new")
            let id = store.issues.first { $0.title == "Buy oats" }?.id
            expect(id != nil && model.card?.isNew == true, "it is added first")
            await new.type("The large ones")
            await eventually("the cursor is in the details") { id.flatMap(store.issue)?.details == "The large ones" }
            await new.click("Close")
            await closed()
            let key = id.flatMap(store.issue)?.key ?? ""
            (await bubble("\(key) added to Personal"))?.choices.first?.action()
            expect(!store.issues.contains { $0.id == id }, "Undo takes it away again")
            controller.toggleDoing(); await pause(500)
            expect(model.doing == Doing(), "its words aren’t offered once more", model.doing.text)
            controller.toggleDoing(); await pause(400)
        }

        // The same from quick capture
        controller.toggleCapture(.reminder); await pause(500)
        if let window = controller.capture {
            let capture = Hands(window: window)
            await capture.type("water plants")
            await pause(200)
            shoot("capture")
            await capture.click("Add with details")
            await eventually("everything about the new reminder") { if case .reminder? = model.card?.target { true } else { false } }
            await pause(300)
            await capture.type("Only the small one")
            await capture.escape()
            await closed()
            expect(store.reminders.contains { $0.title == "water plants" && $0.notes == "Only the small one" } && model.captureDraft.isEmpty, "with its notes")
            controller.toggleCapture(); await pause(500)
            await Hands(window: window).type("next")
            expect(model.captureDraft == "next", "and the next time it is quick capture again", model.captureDraft)
            model.captureDraft = ""
            await capture.press("\t", code: 48)
            controller.toggleCapture(); await pause(300)
        }

        // Saving fails
        if let task = await open("edit rent") {
            try store.db.run("PRAGMA query_only = ON")
            await task.type(" now")
            await task.escape()
            await pause(300)
            expect(controller.capture?.isOpen == true && model.card != nil && store.problem != nil, "it stays and says why")
            try store.db.run("PRAGMA query_only = OFF")
            store.problem = nil
            // Works again, and then once more it doesn't: that is said again.
            await task.type("!"); await pause(800)
            try store.db.run("PRAGMA query_only = ON")
            await task.type("?")
            await task.escape(); await pause(300)
            expect(controller.capture?.isOpen == true && model.card != nil, "it stays the second time as well")
            try store.db.run("PRAGMA query_only = OFF")
            store.problem = nil
            await task.escape()
            await closed()
            expect(store.issue(rent)?.title.hasSuffix(" now!?") == true, "then it is saved after all", store.issue(rent)?.title ?? "")
        }
        // Gone meanwhile
        if await open("edit rent") != nil {
            store.delete(.issue(rent))
            await pause(200)
            expect(await Hands(window: controller.capture!).sees("That one is gone."), "somebody else has deleted it")
            controller.toggleCapture()
            await closed()
        }
    }
}
