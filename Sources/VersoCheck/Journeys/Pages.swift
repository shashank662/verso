import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Even with every kind of filter, leave room to read the first row.
    static func pages() async throws {
        let controller = try await makeController(demo: false, line: PretendLine())
        defer { finish(controller) }
        let store = controller.store, model = controller.model, project = store.projects[0].id
        RowButtonsForTests.areAlwaysMade = false
        defer { RowButtonsForTests.areAlwaysMade = true }
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.prefs.hasPeople = true
        controller.prefs.asks = false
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
            controller.prefs.asks = true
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
