import Foundation
import Testing
@testable import VersoCore

@MainActor
final class IdeaConversionTests: HomeTest {
    /// Failing at the end of conversion must also roll back numbering, activity and scheduling.
    @Test(arguments: ["UPDATE OF done_at ON ideas", "INSERT ON history"])
    func failedConversionCanBeRetried(_ failing: String) throws {
        let store = try openStore(), project = store.projects[0].id
        let idea = try #require(store.addIdea("Call", labels: ["home"]))
        let before = store.ideas
        var calls = 0
        store.remindersChanged = { calls += 1 }
        try store.db.execute("CREATE TRIGGER full BEFORE \(failing) BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        #expect(store.addIssue(title: "Call", project: project, fromIdea: idea) == nil)
        #expect(store.addReminder(title: "Call", fromIdea: idea) == nil)
        #expect(store.problem != nil)
        #expect(store.ideas == before && store.history().isEmpty)
        #expect(store.issues.isEmpty && store.reminders.isEmpty && calls == 0)
        #expect(try store.db.first("SELECT COUNT(*) FROM activity") { $0.int(0) } == 0)
        try expectScreenMatchesDisk(store)

        try store.db.execute("DROP TRIGGER full")
        let task = try #require(store.addIssue(title: "Call", project: project, labels: ["home"], details: "Now", fromIdea: idea))
        #expect(store.issue(task)?.key == "ME-1" && store.issue(task)?.details == "Now")
        #expect(store.history().map(\.tag) == ["Became ME-1"] && store.ideas.isEmpty)
        #expect(store.history().first?.labels == ["home"])
        #expect(store.addIssue(title: "Again", project: project, fromIdea: idea) == nil)
        #expect(store.addReminder(title: "Again", fromIdea: idea) == nil)
        #expect(store.issues.map(\.id) == [task] && store.reminders.isEmpty && calls == 0)
        try expectScreenMatchesDisk(store)
    }

    @Test(arguments: ["UPDATE OF deleted_at ON issues", "UPDATE OF done_at ON ideas", "DELETE ON history"])
    func failedUndoRestoresTheTaskAndItsReminders(_ failing: String) throws {
        let store = try openStore(), idea = try #require(store.addIdea("Discuss"))
        let task = try #require(store.addIssue(title: "Discuss", project: store.projects[0].id, fromIdea: idea))
        let ring = try #require(store.addReminder(title: "Before lunch", issue: task))
        var calls = 0
        store.remindersChanged = { calls += 1 }
        try store.db.execute("CREATE TRIGGER full BEFORE \(failing) BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        #expect(!store.undoConversion(of: idea, into: .issue(task)))
        #expect(store.issues.map(\.id) == [task] && store.reminders.map(\.id) == [ring])
        #expect(store.ideas.isEmpty && store.history().count == 1 && calls == 0)
        try expectScreenMatchesDisk(store)
        try store.db.execute("DROP TRIGGER full")
        #expect(store.undoConversion(of: idea, into: .issue(task)))
        #expect(store.issues.isEmpty && store.reminders.isEmpty && calls == 1)
        #expect(store.history().isEmpty && store.ideas.map(\.id) == [idea])
        try expectScreenMatchesDisk(store)
    }

    @Test func onlyTheMatchingUndoCanReopenAnIdea() throws {
        let store = try openStore(), idea = try #require(store.addIdea("Daily"))
        let due = Due(thisSecond + days(1), hasTime: true, calendar: store.calendar)
        var visible: [[Int]] = []
        store.remindersChanged = { [unowned store] in visible.append(store.ideas.map(\.id)) }
        let first = try #require(store.addReminder(title: "Daily", due: due, repeats: .daily, notes: "Lunch", labels: ["work"], fromIdea: idea))
        #expect(store.reminders.first?.repeats == .daily && store.reminders.first?.notes == "Lunch")
        #expect(store.reminders.first?.labels == ["work"] && store.reminders.first?.due == due)
        #expect(store.history().map(\.tag) == ["Became a reminder"] && visible == [[]])
        try store.db.execute("CREATE TRIGGER full BEFORE DELETE ON history BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        #expect(!store.undoConversion(of: idea, into: .reminder(first)))
        #expect(store.ideas.isEmpty && store.reminders.map(\.id) == [first] && visible == [[]])
        try store.db.execute("DROP TRIGGER full")
        #expect(store.undoConversion(of: idea, into: .reminder(first)))
        #expect(!store.undoConversion(of: idea, into: .reminder(first)))
        let next = try #require(store.addReminder(title: "Later", fromIdea: idea))
        #expect(!store.undoConversion(of: idea, into: .reminder(first)))
        #expect(store.reminders.map(\.id) == [next] && store.ideas.isEmpty)
        #expect(store.undoConversion(of: idea, into: .reminder(next)))
        #expect(store.reminders.isEmpty && store.ideas.map(\.id) == [idea])
        #expect(visible == [[], [idea], [], [idea]])
        try expectScreenMatchesDisk(store)
    }
}
