import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Bold, lists, code and the rest, while writing and afterwards.
    static func marks() async throws {
        let controller = try await makeController(demo: false), model = controller.model, store = controller.store
        defer { finish(controller) }
        model.setFeature(.notebook, on: true)
        controller.start()
        controller.showPanel(.notebook); await pause(500)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), look = ProcessInfo.processInfo.environment["VERSO_LOOK"]
        func shoot(_ name: String, _ window: NSWindow? = nil) { if let look { Shell2.shoot(window ?? panel, look + "/marks-\(name).png") } }
        func text() -> String { (panel.firstResponder as? NSTextView)?.string ?? "nil" }
        func select(_ words: String) { if let field = panel.firstResponder as? NSTextView { field.setSelectedRange((field.string as NSString).range(of: words)) } }
        func end() { if let field = panel.firstResponder as? NSTextView { field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0)) } }
        func newLine() async { await hands.press("\r", code: 36, modifiers: .shift) }
        // In a book
        let page = try model.notebook.newPage(in: nil, book: nil)
        model.notebook.finishEditing(); await pause(300)
        model.notebook.add(to: page, code: false); await pause(400)
        await hands.type("Ship the release today")
        select("release"); await hands.key("b", code: 11, .command)
        expect(text() == "Ship the **release** today", "⌘B marks what is selected", text())
        await hands.key("b", code: 11, .command)
        expect(text() == "Ship the release today", "and once more takes it away", text())
        await hands.key("b", code: 11, .command)
        select("today"); await hands.key("u", code: 32, .command)
        select("Ship"); await hands.key("i", code: 34, .command)
        expect(text() == "*Ship* the **release** __today__", "italic and underlined", text())
        end(); await newLine()
        await hands.key("8", code: 28, [.command, .shift])
        await hands.type("build"); await newLine(); await hands.type("test")
        expect(text().hasSuffix("\n- build\n- test"), "a list goes on by itself", text())
        await newLine(); await newLine()
        expect(text().hasSuffix("- test\n"), "until a point stays empty", text())
        await hands.type("Run `make` first:"); await newLine()
        await hands.key("e", code: 14, [.command, .shift])
        await hands.type("make release")
        expect(text().hasSuffix("```\nmake release\n```"), "a block of code within the text", text())
        end(); await newLine()
        await hands.key("l", code: 37, [.command, .shift])
        await hands.type("tell Anna"); await newLine(); await hands.type("sleep")
        shoot("writing")
        await hands.enter()
        await eventually("Return saves all of it, with its marks") { (try? store.blocks(of: page).first?.body.contains("__today__")) == true && model.notebook.editing == nil }
        await pause(400)
        shoot("shown")
        let words = hands.things().map { $0.label + " " + $0.value }.joined(separator: " | ")
        expect(words.contains("Ship the release today") && !words.contains("**") && !words.contains("```"), "afterwards the marks are gone", words)
        expect(hands.find("Copy this code") != nil, "the code can be copied by itself")
        await hands.click("tell Anna", role: kAXButtonRole as String)
        await eventually("a box can be ticked right there") { (try? store.blocks(of: page).first?.body.contains("- [x] tell Anna")) == true && model.notebook.editing == nil }
        if let id = try store.blocks(of: page).first?.id {
            model.notebook.edit(.block(id)); await pause(400)
            expect(text().contains("**release**"), "and are there again to go on writing", text())
            model.notebook.finishEditing(); await pause(200)
        }
        // The details of a task: shown until somebody clicks into them
        let task = store.addIssue(title: "Pay rent", project: store.projects[0].id, details: "**By Friday**\n- [ ] ask Ravi")
        model.show(.tasks); model.openIssue = task; await pause(600)
        shoot("task")
        await eventually("the details of a task show it as well") { hands.find("By Friday") != nil }
        await hands.click("ask Ravi", role: kAXButtonRole as String)
        await eventually("with boxes to tick") { task.flatMap { store.issue($0)?.details } == "**By Friday**\n- [x] ask Ravi" }
        await hands.click("By Friday")
        await eventually("a click goes on writing") { text() == "**By Friday**\n- [x] ask Ravi" }
        await hands.type("!")
        await eventually("which is saved") { task.flatMap { store.issue($0)?.details.contains("!") } == true }
        shoot("task-writing")
        // Ideas
        model.openIssue = nil; model.show(.ideas); await pause(500)
        await hands.type("Read "); await hands.key("b", code: 11, .command); await hands.type("one"); await hands.key("b", code: 11, .command); await hands.type(" book")
        await hands.enter()
        await eventually("the same works for a new idea") { store.ideas.first?.body == "Read **one** book" }
        store.addIdea("Plain * as ever, 2 * 3 * 4\n\n\nand its empty lines")
        await pause(300)
        await eventually("and it is shown") { hands.find("Read one book") != nil }
        expect(hands.find("Plain * as ever, 2 * 3 * 4\n\n\nand its empty lines") != nil, "what has no marks stays as it was typed")
        shoot("ideas")
        // Where there is only room for words
        store.addReminder(title: "Call", due: Due(.now.addingTimeInterval(7200), hasTime: true, calendar: store.calendar), notes: "ask for **Anna**")
        model.show(.reminders); await pause(500)
        await eventually("a row shows only the words") { hands.find("ask for Anna") != nil }
    }
}
