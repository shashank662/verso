import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    private static func showEditor(_ view: some View, _ controller: Controller) async -> (FloatingPanel, Hands) {
        let size = Preferences.smallestPanel, window = FloatingPanel(size: size)
        window.fill(with: ClickThroughHost(rootView: view.environment(\.accent, controller.model.accent)), corner: 12)
        window.put(at: CGRect(origin: CGPoint(x: 300, y: 300), size: size))
        window.orderFrontRegardless()
        await pause(500)
        return (window, Hands(window: window))
    }

    private static func twice(_ hands: Hands, _ frame: CGRect) async {
        let middle = hands.window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
        for _ in 0..<2 {
            hands.mouse(.leftMouseDown, middle)
            await pause(50)
            hands.mouse(.leftMouseUp, middle)
            await pause(110)
        }
        await pause(500)
    }

    static func removingRows() async throws {
        let (controller, hands) = try await open(.tasks)
        defer { finish(controller) }
        let store = controller.store, model = controller.model, project = store.projects[0].id
        guard let id = store.addIssue(title: "Pack", project: project) else { return }
        for name in ["socks", "tent", "stove", "lamp"] { store.addStep(to: id, title: name) }
        model.openIssue = id; await pause(600)
        if let cross = await hands.waitFor("Remove socks", role: "AXButton") {
            hands.scroll(to: cross.frame)
            await pause(300)
            if let now = hands.find("Remove socks", role: "AXButton") { await twice(hands, now.frame) }
        }
        expect(store.steps(of: id).count == 3, "a double click removes one step", "\(store.steps(of: id).map(\.title)), toast \(model.toast?.text ?? "none")")
        store.addColumn(to: project, name: "Waiting")
        let before = store.columns(of: project).map(\.name)
        let (window, board) = await showEditor(BoardEditor(project: store.projects[0], model: model), controller)
        if let minus = board.things().first(where: { $0.label.hasPrefix("Remove. Its") }) { await twice(board, minus.frame) }
        expect(store.columns(of: project).count == before.count - 1, "a double click removes one column", "\(before) → \(store.columns(of: project).map(\.name))")
        window.orderOut(nil)
        for i in 0..<5 { if let issue = store.addIssue(title: "Done \(i)", project: project) { store.finishIssue(issue) } }
        model.openIssue = nil; model.show(.done); await pause(600)
        let count = store.historyCounts().values.reduce(0, +)
        if let trash = hands.find("Remove from this list for good", role: "AXButton") { await twice(hands, trash.frame) }
        expect(store.historyCounts().values.reduce(0, +) == count - 1, "a double click removes one entry", "\(count) → \(store.historyCounts().values.reduce(0, +))")
    }

    private struct ProjectEditor: View {
        let model: AppModel
        var body: some View {
            if let project = model.project { BoardEditor(project: project, model: model).id(project.id) }
        }
    }

    static func removingProjects() async throws {
        let controller = try await makeController(demo: false), store = controller.store
        defer { finish(controller) }
        controller.start()
        for name in ["Garden", "House"] { _ = store.addProject(name: name, key: String(name.prefix(3)).uppercased()) }
        for project in store.projects { store.addIssue(title: "In \(project.name)", project: project.id) }
        guard let garden = store.projects.first(where: { $0.name == "Garden" }) else { return expect(false, "a garden") }
        controller.model.openProject(garden.id)
        let (window, hands) = await showEditor(ProjectEditor(model: controller.model), controller)
        defer { window.orderOut(nil) }
        await hands.click("Delete project…")
        expect(await hands.sees("Deletes 1 open task for good."), "the warning counts one open task")
        guard let button = hands.find("Delete Garden", role: "AXButton") else { return expect(false, "the button names the project") }
        await twice(hands, button.frame)
        expect(store.projects.map(\.name) == ["Personal", "House"] && store.issues.count == 2, "a double click deletes only Garden")
        expect(hands.find("Delete Personal") == nil, "the next project is never armed")
    }
}
