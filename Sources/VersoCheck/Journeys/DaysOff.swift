import AppKit
@testable import VersoCore
@testable import VersoUI

@MainActor final class PretendPortal: DayOffSource {
    var reads = 0, expired = false
    func address(_ input: String) -> URL? { GreytHR().address(input) }
    func read(_ company: URL, session: [String: String]?) async throws -> DayOffReport {
        reads += 1
        if expired { throw PortalProblem.expired }
        let day = Due(.now, hasTime: false, calendar: .current).adding(days: 3, calendar: .current)
        return DayOffReport(days: [DayOff(day, through: day, title: "Founders Day", source: .greytHR)!], session: ["test": "simulation"])
    }
    func cancel() {}
}

extension Drive {
    static func daysOff() async throws {
        let controller = try await makeController(demo: false), model = controller.model, prefs = model.prefs, portal = PretendPortal()
        defer { finish(controller) }
        prefs.panelSize = Preferences.smallestPanel
        prefs.opacity = 1
        prefs.wrapsUp = false
        model.setFeature(.calendar, on: false)
        model.daysOff.source = portal
        controller.start()
        controller.showPanel(settings: true)
        guard let panel = controller.panel else { return expect(false, "the settings open") }
        let hands = Hands(window: panel)
        await eventually("at the smallest size") { panel.isOpen && !panel.isTravelling && panel.frame.size == Preferences.smallestPanel }
        func pictures(_ name: String) async {
            guard let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"],
                  let list = hands.lists.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
            let inset: CGFloat = ["empty", "connected", "expired"].contains(name) ? 118 : 8
            for _ in 0..<3 {
                if let title = await hands.waitFor("Days off", role: "AXStaticText") {
                    let y = list.contentView.bounds.minY + panel.convertToScreen(list.convert(list.bounds, to: nil)).maxY - title.frame.maxY - inset
                    list.contentView.scroll(to: CGPoint(x: 0, y: y)); list.reflectScrolledClipView(list.contentView)
                    await pause(120)
                }
            }
            for theme in ["light", "dark"] {
                prefs.appearance = theme == "dark" ? .dark : .light
                await pause(350)
                Shell2.shoot(panel, "\(folder)/\(name)-\(theme).png")
            }
        }
        expect(await hands.click("Add a day off"), "adding a day without connecting anything")
        expect(await hands.click("Name of the day off"), "there is a field for the name")
        _ = await hands.ready(with: "")
        await hands.press("\r", code: 36)
        expect(prefs.calendarChoices.daysOff.isEmpty && hands.find("Give it a name") != nil, "an empty name has an explanation")
        await hands.type("A long weekend")
        model.show(.ideas)
        await pause(300)
        model.showsSettings = true
        guard let field = await hands.waitFor("A long weekend") else { return expect(false, "the unfinished day survives a look at Ideas") }
        await hands.click(field.label.isEmpty ? "A long weekend" : field.label)
        await pictures("editor")
        await hands.press("\r", code: 36)
        await eventually("the day is there") { prefs.calendarChoices.daysOff.first?.title == "A long weekend" }
        expect(model.rest(.wispr) != nil && model.rest(.site(url: "https://example.invalid")) == nil, "meeting notes rest and sites carry on")
        let git = PretendGitLab(), desk = try git.connect(controller), pin = git.pin(0)
        prefs.savePins([pin])
        desk.look()
        expect(!desk.asking && desk.visible == [pin] && desk.restsUntil != nil, "pins stay put without asking on a day off")
        expect(controller.iconWindow.icon.makeMenu().items.contains { $0.title == "Profile" }, "a timed watch keeps the profile menu without Calendar")
        model.pickPipeline(git.server)
        expect(desk.picking == git.server, "opening the list still works")
        desk.picking = nil
        desk.look(manual: true)
        await eventually("a refresh by hand gets the state") { desk.state(pin) != nil && !desk.asking }
        let calls = git.calls
        controller.engine.checkedForge?()
        expect(git.calls == calls && !desk.asking && desk.state(pin) != nil, "a background check leaves the last state in place")
        expect(await hands.click("Connect greytHR"), "adding the office calendar")
        expect(await hands.click("Company address"), "only the address is asked for")
        _ = await hands.ready(with: "")
        await hands.type("example")
        await pictures("connect")
        await hands.press("\r", code: 36)
        await eventually("one complete look") { portal.reads == 1 && model.daysOff.connected && prefs.calendarChoices.daysOff.count == 2 }
        expect(await hands.sees("Connected, looked today"), "the time of the last visit")
        await eventually("the sign-in confirmation goes away") { model.toast == nil }
        await pictures("connected")
        // The two new rows can put Reconnect under the tabs at the smallest size.
        if let button = await hands.waitFor("Reconnect…", role: "AXButton") {
            hands.scroll(to: button.frame)
            await pause()
        }
        portal.expired = true
        expect(await hands.click("Reconnect…", role: "AXButton"), "a sign-in that expired")
        await eventually("expiry keeps both dates") { model.daysOff.expired && prefs.calendarChoices.daysOff.count == 2 }
        expect(await hands.sees("Sign in again"), "the way back into greytHR")
        await pictures("expired")
        expect(await hands.click("Disconnect", role: "AXButton"), "disconnecting")
        await eventually("the day by hand stays") { !model.daysOff.connected && prefs.calendarChoices.daysOff.map(\.source) == [.typed] }
        expect(await hands.click("Remove A long weekend"), "removing a day")
        await eventually("meeting notes start again") { prefs.calendarChoices.daysOff.isEmpty && model.rest(.wispr) == nil }
        await pictures("empty")
        expect(Preferences(store: controller.store).calendarChoices.daysOff.isEmpty, "nothing comes back after a restart")

        // A single first look can bring many pipelines. Their links still belong in the list.
        var state = WatchState()
        state.seenItems = []
        state.gitlab = GitLabMemory(account: "team")
        let store = controller.store
        guard let id = store.addWatch(name: "Build", source: .gitlab(server: "https://example.invalid"), rule: .everything, paused: true, state: state),
              let watch = store.watches.first(where: { $0.id == id }) else { return expect(false, "a paused watch for the simulation") }
        controller.engine.returning = { _ in true }
        controller.engine.longestWait = 0.1
        var finding = Finding(value: "Eight things")
        finding.gitlab = state.gitlab
        finding.news = (1...8).map { News(id: $0 <= 5 ? "\($0)" : "comments-\($0)", alert: AlertDraft(title: "News \($0)", body: "", link: "https://example.invalid/\($0)")) }
        controller.engine.apply(WatchEngine.compare(.found(finding), .init(watch: watch, previous: nil, opened: [:], calendar: store.calendar, isBack: true)), to: watch)
        await eventually("one sentence on return") { controller.notes.contains { $0.title == "While you were off" && $0.text == "5 pipelines, 3 comments" } }
        let summary = controller.notes.first { !$0.work.isEmpty }
        expect(summary?.choices.count == 1 && summary?.alerts.count == 8 && Set(store.alerts.compactMap(\.link)).count == 8, "each item is in the list")
        summary?.choices.first?.action()
        expect(model.tab == .watch && model.watchPage == .alerts, "one button leads there")
    }
}
