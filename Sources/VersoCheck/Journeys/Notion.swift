import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func notion() async throws {
        let line = PretendNotion(), controller = try await makeController(demo: false, notion: line.client)
        defer { finish(controller) }
        let model = controller.model, store = controller.store
        controller.prefs.usesBubble = true
        controller.prefs.wrapsUp = false
        controller.prefs.panelSize = Preferences.smallestPanel
        var links = [String]()
        model.browse = { links.append($0.absoluteString) }
        controller.start()
        controller.showPanel(.watch)
        await pause(450)
        guard let panel = controller.panel else { return expect(false, "the watch window opens") }
        let hands = Hands(window: panel)
        await hands.click("Notion", role: "AXButton")
        await eventually("the editor asks for a token") { model.editingWatch?.kind == .notion }
        await hands.click("Get one…", role: "AXButton")
        expect(links == [Notion.tokens], "the link leads to New token")
        await hands.click("Notion token", role: "AXTextField")
        _ = await hands.ready(with: "")
        await hands.type(PretendNotion.token)
        await hands.click("Test", role: "AXButton")
        await eventually("a choice is needed") { model.editingWatch?.missing == "Choose a database" }
        if let row = await hands.waitFor("Launch checklist") { hands.scroll(to: row.frame); await pause() }
        await hands.click("Launch checklist")
        await eventually("one database is enough") { model.editingWatch?.databases == ["tasks"] && model.editingWatch?.missing == nil }
        expect(model.editingWatch?.time == nil, "any time is the default")
        model.calendars.chosen = .personal
        if let after = await hands.waitFor("After work") { hands.scroll(to: after.frame); await pause() }
        await hands.click("After work", role: "AXButton")
        await eventually("the watch follows the chosen hours") { model.editingWatch?.time == .personal }
        await hands.click("Start watching", role: "AXButton")
        await eventually("a quiet first look") { store.watches.first?.state.notion?.pages.count == 2 }
        guard let watch = store.watches.first else { return }
        expect(store.alerts.isEmpty && watch.every == 300 && watch.hasHeaders, "five minutes, with a saved token")
        controller.closePanel()
        line.assign()
        controller.engine.checkNow(watch.id)
        await eventually("the assignment reaches the bubble") { controller.notes.first?.title == "New for you: Fix login" && controller.bubble?.isVisible == true }
        if let bubble = controller.bubble { await Hands(window: bubble).click("Add my to-do") }
        await eventually("one task with the date and the page") {
            store.issues.count == 1 && store.issues.first?.title == "Fix login" && store.issues.first?.due?.text == PretendNotion.due &&
                store.issues.first?.details == PretendNotion.page && store.issues.first?.labels == ["notion"]
        }
        controller.notes.forEach(controller.dismiss)
        controller.showPanel(.watch)
        model.watchPage = .list
        await pause(450)
        guard let window = controller.panel else { return expect(false, "the list opens") }
        let list = Hands(window: window)
        await list.click("Notion")
        await eventually("the watch opens its pages") { model.notionList == watch.id }
        expect(await list.sees("Update the help page"), "today’s page is there")
        await list.click("Fix login")
        expect(links.last == PretendNotion.page, "a click opens just that page")
        model.calendars.chosen = .work
        await eventually("work hides the list, its count and the alert") {
            list.find("Fix login") == nil && model.alerts.isEmpty && model.value(of: store.watches[0]) == nil && controller.engine.waits(store.watches[0]) != nil
        }
        model.calendars.chosen = .personal
        await eventually("it all comes back after work") { list.find("Fix login") != nil && model.alerts.count == 1 }
        line.expire()
        controller.engine.checkNow(watch.id)
        await eventually("an expired token says what to do") { store.watches.first?.state.problem == Notion.expired }
        await list.click("Get a new token…")
        expect(links.last == Notion.tokens, "one click to replace it")
        await list.click("Connection…")
        await list.click("Replace…")
        expect(model.editingWatch?.source == nil, "another token needs its own test and choices")
    }
}
