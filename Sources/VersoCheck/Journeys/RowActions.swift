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

    static func showingResults() async throws {
        let (controller, hands) = try await open(.ideas)
        defer { finish(controller) }
        controller.engine.stop()
        let store = controller.store, model = controller.model
        controller.prefs.panelSize = Preferences.smallestPanel
        for i in 0..<60 { store.addIdea("Garden note \(i)", now: .now.addingTimeInterval(Double(-i) * 86400)) }
        store.addIdea("Plant the walnut", now: .now.addingTimeInterval(-200 * 86400))
        model.isSearching = true
        model.searchText = "garden"
        expect(await hands.sees("Ideas  First 50 of 60"), "the heading counts all matches")
        model.searchText = "walnut"
        await hands.click("Plant the walnut", role: "AXButton")
        func visible(_ title: String) -> Bool {
            hands.things().contains { $0.role == "AXStaticText" && $0.value == title && hands.window.frame.intersects($0.frame) }
        }
        await eventually("an old idea scrolls into view") { !model.isSearching && visible("Plant the walnut") }
        let git = PretendGitLab()
        _ = try git.connect(controller)
        for i in 0..<16 { store.addWatch(name: "Price \(i)", source: .price(symbol: "ABC\(i)"), rule: .above(5), every: 300) }
        store.addWatch(name: "Walnut price", source: .price(symbol: "WAL"), rule: .above(5), every: 300)
        model.start(.json)
        model.editingWatch?.name = "Rainfall"
        model.pickPipeline(git.server)
        model.isSearching = true
        model.searchText = "walnut"
        await hands.click("Walnut price", role: "AXButton")
        await eventually("a watch opens in the list, leaving an unfinished form safe") {
            model.pins?.picking == nil && model.interruptedWatch?.name == "Rainfall" && visible("Walnut price")
        }
    }

    private static func pressingAfterAClick() async throws {
        let (controller, hands) = try await open(.reminders)
        defer { finish(controller) }
        let store = controller.store
        for name in ["One", "Two", "Three", "Four"] { store.addReminder(title: name, due: nil) }
        func tick(_ thing: Hands.Thing) -> Bool {
            thing.role == "AXButton" && thing.label == "Done" && thing.frame.width < 40 && thing.frame.minX < hands.window.frame.minX + 60
        }
        await eventually("the ticks are ready") { hands.things().contains(where: tick) }
        expect(hands.accessibilityPress(tick), "a tick answers an accessibility press")
        await eventually("the press completes one reminder") { store.reminders.count == 3 }
        await pause(500)
        guard let button = hands.things().first(where: tick) else { return expect(false, "another tick") }
        await hands.click(button.frame)
        await eventually("the mouse completes the next one") { store.reminders.count == 2 }
        await pause(1500)
        expect(hands.accessibilityPress(tick), "the next tick accepts a press without another click")
        await eventually("the old mouse event does not swallow the press") { store.reminders.count == 1 }
    }

    static func foldedReminder() async throws {
        try await pressingAfterAClick()
        let (controller, hands) = try await open(.reminders)
        defer { finish(controller) }
        let store = controller.store
        let due = Due(.now, hasTime: false, calendar: store.calendar).adding(days: 2, calendar: store.calendar)
        guard let id = store.addReminder(title: "Send the invoice", due: due) else { return expect(false, "a reminder") }
        await hands.click("Upcoming, 1")
        await eventually("the group has folded") { hands.find("Send the invoice") == nil }
        controller.respond(to: .openReminder(id))
        await eventually("opening the notification unfolds the group") { hands.find("Send the invoice") != nil }
    }

    static func labelHint() async throws {
        let controller = try await makeController(demo: false)
        defer { finish(controller) }
        controller.start()
        var saved: [String] = []
        let (window, hands) = await showEditor(LabelEditor(labels: [], known: []) { saved = $0; return true }, controller)
        defer { window.orderOut(nil) }
        _ = await hands.ready(with: "")
        await hands.type("Quarterly Review")
        expect(await hands.sees("Press Return to create #quarterly #review"), "the hint shows both labels")
        await hands.enter()
        expect(saved == ["quarterly", "review"], "Return makes exactly those labels")
    }

    static func restAndMute() async throws {
        let (controller, hands) = try await open(.watch)
        defer { finish(controller) }
        controller.engine.stop()
        let model = controller.model, store = controller.store, calendar = store.calendar
        let today = Due(model.now, hasTime: false, calendar: calendar)
        if let day = DayOff(today, through: today.adding(days: 13, calendar: calendar), title: "Winter") { _ = model.calendars.add(day) }
        store.addWatch(name: "Meetings", source: .wispr, rule: .everything, every: 300)
        guard let back = model.rest(.wispr) else { return expect(false, "a fortnight off") }
        let date = Due(back, hasTime: true, calendar: calendar).fixedLabel(now: model.now, calendar: calendar)
        expect(await hands.sees("Rests until " + date), "a long rest names the date")
        if let id = store.addWatch(name: "Status", source: .hook(key: "status"), rule: .everything, every: 300),
           var watch = store.watches.first(where: { $0.id == id }) {
            watch.mutedUntil = today.adding(days: 1, calendar: calendar).date(calendar: calendar)
            store.updateWatch(watch)
            expect(await hands.sees("Muted until tomorrow"), "a mute into tomorrow names the day")
        }
    }

    static func taskHistory() async throws {
        let (controller, hands) = try await open(.tasks)
        defer { finish(controller) }
        let store = controller.store
        guard let id = store.addIssue(title: "Long story", project: store.projects[0].id) else { return expect(false, "a task") }
        let now = Date.now
        try store.db.transaction {
            for i in 1...1000 { try store.log(id, .comment, "Note \(i)", now) }
        }
        controller.model.openIssue = id
        expect(await hands.click("Show earlier", role: "AXButton"), "a long history opens a page at a time")
        let notes = hands.things().map(\.value).filter { $0.hasPrefix("Note ") }
        expect(notes.count == 100 && notes.contains("Note 901") && notes.contains("Note 1000"), "one more page of notes", "\(notes.count)")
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

        let mac = PretendCalendars(), book = model.events
        mac.fill(model, count: 6)
        await model.calendars.look()
        book.day = model.calendar.date(byAdding: .day, value: 1, to: .now)
        model.show(.calendar)
        guard let bin = await hands.waitFor("Delete event", role: "AXButton") else { return expect(false, "an event bin") }
        await twice(hands, bin.frame)
        expect(mac.entries.count == 6 && mac.entries.count(where: { book.hidden($0) }) == 1, "a double click removes one event")
        model.undo()
        expect(mac.entries.count == 6 && !mac.entries.contains(where: { book.hidden($0) }), "Undo restores every event")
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
