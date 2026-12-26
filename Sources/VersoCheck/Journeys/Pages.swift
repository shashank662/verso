import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// The same menus as a right click, without needing to point at the row first.
    private static func rowMenus() async throws {
        let controller = try await makeController(demo: false, line: PretendLine())
        let previous = RowButtonsForTests.usesMenus
        RowButtonsForTests.usesMenus = true
        defer { RowButtonsForTests.usesMenus = previous; finish(controller) }
        let model = controller.model, store = controller.store, prefs = controller.prefs
        prefs.panelSize = Preferences.smallestPanel
        model.setFeature(.ask, on: true)
        prefs.asksWhom = .claude
        prefs.celebrates = true
        controller.start()
        controller.engine.stop()
        let title = "Send the invoice for the garden and the terrace to the new address of the owner before Friday"
        guard let issue = store.addIssue(title: "Check the export", project: store.projects[0].id),
              let reminder = store.addReminder(title: title, due: nil) else { return expect(false, "sample rows") }
        store.addIdea("Paint the door in the green that the neighbours have, and ask them which one that was exactly")
        store.addWatch(name: "Garden", source: .hook(key: "garden"), rule: .everything, every: 300)
        controller.showPanel(.tasks)
        guard let panel = controller.panel else { return expect(false, "a panel") }
        let hands = Hands(window: panel)
        await eventually("the small panel settles") { panel.isOpen && !panel.isTravelling }
        func menu(_ button: String, beside text: String, first: String, also: String) async {
            guard let more = await hands.waitFor(button), let row = hands.find(text, role: "AXStaticText") else { return expect(false, "a menu beside " + text) }
            expect(!row.frame.intersects(more.frame), "the menu leaves room for " + text)
            await choose(first, in: button, hands)
            expect(MenuHand.titles.first == first && MenuHand.titles.contains(also), "the menu opens or edits first", "\(MenuHand.titles)")
        }
        await menu("More for ME-1", beside: "Check the export", first: "Open", also: "Delete")
        expect(model.openIssue == issue, "open a task from its menu")
        model.openIssue = nil
        model.show(.reminders)
        await menu("More for this reminder", beside: title, first: "Edit", also: "Labels…")
        expect(model.openReminder == reminder, "edit a reminder from its menu")
        model.show(.ideas)
        await menu("More for this idea", beside: "Paint the door", first: "Edit", also: "Make it a task")
        model.show(.watch)
        await menu("More for Garden", beside: "Garden", first: "Edit", also: "Pause")
        model.cancelWatch()
        store.finishIssue(issue)
        model.show(.done)
        await menu("More for this entry", beside: "Check the export", first: "Open", also: "Remove for good")
        model.openIssue = nil
        if let entry = store.ask(String(repeating: "Where can we plant a tree? ", count: 30), in: nil, begins: (.claude, "")) {
            store.setAnswer(entry.answer, in: entry.chat, "In the garden", .done, isUnread: false)
            model.show(.ask)
            await choose("Open", in: "More for this chat", hands)
            expect(MenuHand.titles.contains("Delete") && model.ask.open == entry.chat, "the chat menu can open or delete it")
            expect(await hands.click("Show full question"), "a button opens a long question")
        }
        model.showsSettings = true
        await choose("Rename…", in: "More for Spider", hands)
        expect(await hands.sees("Name"), "rename a character from the keyboard")
        await hands.click("Cancel")
        if let festival = Festival.allCases.first {
            await choose("I don’t celebrate this", in: "More for " + festival.title, hands)
            expect(prefs.skippedDays.contains(festival.rawValue), "a special day can be skipped without a right click")
        }
    }

    /// Even with every kind of filter, leave room to read the first row.
    static func pages() async throws {
        try await rowMenus()
        let controller = try await makeController(demo: false, line: PretendLine())
        defer { finish(controller) }
        let store = controller.store, model = controller.model, project = store.projects[0].id
        RowButtonsForTests.areAlwaysMade = false
        defer { RowButtonsForTests.areAlwaysMade = true }
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.prefs.hasPeople = true
        controller.model.setFeature(.ask, on: false)
        controller.prefs.opacity = 1
        let mac = PretendCalendars()
        mac.fill(model, count: 0)
        controller.start()
        controller.engine.stop()
        let folder = ProcessInfo.processInfo.environment["VERSO_PAGES"]
        func look(_ name: String, _ tab: AppModel.Tab, row: String? = nil) async {
            controller.showPanel(tab)
            if name == "Watch" { model.watchPage = .list }
            if name.hasSuffix("Search") { model.isSearching = true }
            guard let panel = controller.panel else { return expect(false, "a panel") }
            await eventually("the panel is ready") { panel.isOpen && !panel.isTravelling }
            await pause(300)
            let things = Hands(window: panel).things()
            if let row {
                expect(things.contains { ($0.value == row || $0.label == row) && $0.frame.minY >= panel.frame.minY && $0.frame.height > 0 }, "room for a row in \(name)")
                let chips = things.filter { $0.label.hasPrefix("#") && $0.role == "AXButton" }
                expect(Set(chips.map { $0.frame.midY.rounded() }).count <= 1, "one line of filters in \(name)")
            }
            if let folder {
                for theme in ["dark", "light"] {
                    controller.prefs.appearance = theme == "dark" ? .dark : .light
                    await pause(350)
                    Shell2.shoot(panel, "\(folder)/\(name)-\(theme).png")
                }
            }
        }
        if folder != nil {
            for tab in model.tabs { await look("empty-" + tab.title, tab) }
            await look("empty-Search", .ideas)
        }
        let labels = ["customer-interviews", "quarterly-planning", "onboarding-revamp", "design-system", "infrastructure", "documentation", "accessibility"]
        let people = ["Alexandra Papadopoulos", "Maximilian Oberhauser", "Priyadarshini Raman", "Christopher Blackwood"]
        let tomorrow = Due(.now, hasTime: false, calendar: store.calendar).adding(days: 1, calendar: store.calendar)
        for i in 0..<21 {
            let label = [labels[i % labels.count]]
            store.addIdea("Sketch a new welcome screen", labels: label)
            store.addIssue(title: "Check the export", project: project, kind: IssueKind.allCases[i % 3], priority: Priority.allCases[i % 4], labels: label, due: tomorrow.adding(days: i % 5, calendar: store.calendar), person: people[i % people.count])
            store.addReminder(title: "Review the sketches", due: tomorrow.adding(days: i % 5, calendar: store.calendar), labels: label)
            if let id = store.addIssue(title: "Update the handbook", project: project, labels: label) { store.finishIssue(id) }
            if i < labels.count, let id = store.addWatch(name: "Preview \(i + 1)", source: .hook(key: "preview-\(i)"), rule: .everything, every: 300, labels: label) {
                var state = WatchState()
                state.value = "Ready"
                store.record(id, state: state, draft: AlertDraft(title: "Build \(i + 1)", body: "Preview updated", level: i.isMultiple(of: 2) ? .warning : .good))
            }
        }
        await look("Ideas", .ideas, row: "Sketch a new welcome screen")
        await look("Tasks", .tasks, row: "Check the export")
        model.issueFilter.labels = [labels[1]]
        model.issueFilter.person = people[1]
        await look("Selected", .tasks, row: "Check the export")
        if let panel = controller.panel {
            let hands = Hands(window: panel)
            expect(hands.find("#quarterly-planning", role: "AXButton") != nil && hands.find(people[1], role: "AXButton") != nil, "both selections stay on the bar")
        }
        model.issueFilter = Filter()
        model.issueDraft = "Fix the export alert for the customers @priya !high #quarterly-planning by friday"
        await look("Typing", .tasks, row: "Check the export")
        model.issueDraft = ""
        await look("Reminders", .reminders, row: "Review the sketches")
        mac.fill(model, count: 12)
        await model.calendars.look()
        await look("Calendar", .calendar, row: "Planning day")
        await look("Done", .done, row: "Update the handbook")
        await look("Watch", .watch, row: "Preview 1")
        model.watchPage = .alerts
        await look("Alerts", .watch)
        if let panel = controller.panel {
            let hands = Hands(window: panel)
            expect(hands.find("New, Warning") != nil && hands.find("New, Good news") != nil, "new alerts say their level")
        }
        if folder != nil {
            controller.model.setFeature(.ask, on: true)
            await look("empty-Ask", .ask)
            model.searchText = "the"
            await look("Search", .ideas)
            if let task = store.issues.first(where: { $0.completedAt == nil }) {
                model.openIssue = task.id
                await look("TaskDetail", .tasks)
                model.openIssue = nil
            }
            if let reminder = store.reminders.first {
                model.openReminder = reminder.id
                await look("ReminderDetail", .reminders)
                model.openReminder = nil
            }
            if let entry = store.ask("What should we check?", in: nil, begins: (.claude, "")) {
                store.setAnswer(entry.answer, in: entry.chat, String(repeating: "Check the export before sending the report. ", count: 60), .done, isUnread: false)
                model.ask.show(entry.chat)
                await look("Answer", .ask)
            }
        }
    }
}
