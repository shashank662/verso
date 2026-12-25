import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// An idea is edited, and it can't be saved. The panel is closed and let go. Are the words still there?
    static func failedIdeaEdit() async throws {
        let (controller, hands) = try await open(.ideas)
        defer { finish(controller) }
        let store = controller.store, model = controller.model
        guard let id = store.addIdea("Old words") else { return expect(false, "an idea") }
        await pause(300)
        await hands.click("Old words", role: "AXStaticText")
        guard await hands.ready(with: "Old words") else { return expect(false, "it can be edited") }
        await hands.key("a", code: 0, .command)
        await hands.type("New and important words")
        try store.db.run("PRAGMA query_only = 1")
        await hands.enter()
        await pause(200)
        expect(store.problem != nil, "(the failure is said)")
        expect(model.unsaved["idea-\(id)"]?.text == "New and important words", "after Return, words that could not be saved still wait to be saved", "\(model.unsaved.mapValues(\.text))")
        controller.closePanel(); controller.releasePanel()
        try store.db.run("PRAGMA query_only = 0")
        controller.showPanel(.ideas)
        await pause(500)
        model.flush()
        let kept = store.ideas.first { $0.id == id }?.body ?? ""
        expect(kept == "New and important words", "and are saved once there is room again", kept)
    }

    /// The shortcut for a page that is open already gives the field the keyboard anew. macOS then selects everything in it.
    static func askedAgain() async throws {
        let (controller, hands) = try await open(.ideas)
        defer { finish(controller) }
        await pause(300)
        await hands.type("Half a thought")
        var selected = 0
        for _ in 0..<14 {
            controller.showPanel(.ideas)
            await pause(200)
            if (hands.window.firstResponder as? NSTextView)?.selectedRange() != NSRange(location: 14, length: 0) { selected += 1 }
        }
        expect(selected == 0, "asked for again, an unfinished text goes on where it ended", "\(selected) of 14 times it didn’t")
    }

    /// Small fields, while nothing can be saved. In an invisible panel of the harness: a real popover would take the keyboard.
    static func failedSmallFields() async throws {
        let controller = try await makeController(demo: false), store = controller.store
        defer { finish(controller) }
        controller.start()
        guard let id = store.addIssue(title: "Something", project: store.projects[0].id) else { return expect(false, "a task") }
        func show(_ view: some View) async -> (FloatingPanel, Hands) {
            let window = FloatingPanel(size: CGSize(width: 340, height: 420))
            window.fill(with: ClickThroughHost(rootView: view.environment(\.accent, controller.model.accent)), corner: 12)
            window.put(at: CGRect(x: 300, y: 300, width: 340, height: 420))
            window.orderFrontRegardless()
            await pause(500)
            return (window, Hands(window: window))
        }
        // A label
        let (first, small) = await show(LabelEditor(labels: [], known: []) { labels in guard var issue = store.issue(id) else { return false }; issue.labels = labels; return store.updateIssue(issue) })
        await eventually("(the field has the keyboard)", seconds: 3) { first.firstResponder is NSTextView }
        await small.type("quarterly-review")
        try store.db.run("PRAGMA query_only = 1")
        await small.enter()
        await pause(200)
        let left = (first.firstResponder as? NSTextView)?.string ?? "(no field)"
        expect(left == "quarterly-review", "a label that could not be saved stays where it was typed", "the field holds “\(left)”, labels: \(store.issue(id)?.labels ?? [])")
        try store.db.run("PRAGMA query_only = 0")
        await small.enter()
        await eventually("the label can be saved on the next try") { store.issue(id)?.labels == ["quarterly-review"] }
        first.orderOut(nil)
        // A column
        let (second, board) = await show(BoardEditor(project: store.projects[0], model: controller.model))
        await board.click("Add a column")
        await eventually("(the field has the keyboard)", seconds: 3) { second.firstResponder is NSTextView }
        await board.type("Waiting for others")
        try store.db.run("PRAGMA query_only = 1")
        await board.enter()
        await pause(200)
        let column = (second.firstResponder as? NSTextView)?.string ?? "(no field)"
        expect(column == "Waiting for others", "the name of a column that could not be saved stays", "the field holds “\(column)”, columns: \(store.columns.map(\.name))")
        try store.db.run("PRAGMA query_only = 0")
        await board.enter()
        await eventually("a second try adds the column once") { store.columns.count { $0.name == "Waiting for others" } == 1 }
        second.orderOut(nil)
        // A project
        store.problem = nil
        let (third, project) = await show(NewProject(model: controller.model) {})
        await project.click("Name")
        await eventually("(the field has the keyboard)", seconds: 3) { third.firstResponder is NSTextView }
        await project.type("Garden")
        try store.db.run("PRAGMA query_only = 1")
        await project.enter()
        await pause(300)
        let says = project.things().map { $0.label.isEmpty ? $0.value : $0.label }.filter { $0.contains("already") }
        expect(says.isEmpty, "a project that could not be saved isn’t blamed on its key", "\(says), problem: \(store.problem ?? "none")")
        try store.db.run("PRAGMA query_only = 0")
        await project.enter()
        await eventually("the project can be saved without retyping") { store.projects.contains { $0.key == "GAR" } }
        third.orderOut(nil)
    }

    /// A title is cleared, and the field is left.
    static func clearedTitle() async throws {
        let (controller, hands) = try await open(.tasks)
        defer { finish(controller) }
        guard let id = controller.store.addIssue(title: "Renew the passport", project: controller.store.projects[0].id) else { return expect(false, "a task") }
        controller.model.openIssue = id
        await pause(500)
        guard let field = hands.things().last(where: { ($0.role == "AXTextArea" || $0.role == "AXTextField") && $0.value == "Renew the passport" }) else { return expect(false, "the title") }
        await hands.click(field.frame)
        await hands.key("a", code: 0, .command)
        (hands.window.firstResponder as? NSTextView)?.deleteBackward(nil)
        await pause(900)
        await hands.click("Write a note…")
        await pause(400)
        let shown = hands.things().contains { $0.value == "Renew the passport" && ($0.role == "AXTextArea" || $0.role == "AXTextField") }
        expect(controller.store.issue(id)?.title == "Renew the passport" && shown, "a title that may not be empty comes back on the screen as well", "stored “\(controller.store.issue(id)?.title ?? "")”, shown \(shown)")
    }
}
