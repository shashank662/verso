import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("A task moves to another project")
final class ProjectMoveTests: HomeTest {
    @Test func itTakesEverythingAlongAndComesBack() throws {
        let store = try openStore()
        let home = try #require(store.projects.first), work = try #require(store.addProject(name: "Work", key: "WO"))
        let due = Due(.now.addingTimeInterval(86400), hasTime: true, calendar: store.calendar)
        let id = try #require(store.addIssue(title: "Pay rent", project: home.id, priority: .high, labels: ["flat"], due: due, details: "By transfer"))
        _ = store.addStep(to: id, title: "Find the number")
        _ = store.comment(on: id, "Last time it was late")
        let second = store.columns(of: home.id).filter { !$0.isDone }[1]
        store.moveIssue(id, to: second.id)
        let before = try #require(store.issue(id))
        let reminder = try #require(store.addReminder(title: "\(before.key) \(before.title)", due: due, issue: id))
        let own = try #require(store.addReminder(title: "Something else", due: due, issue: id))

        #expect(store.moveIssue(id, toProject: work))
        let there = try #require(store.issue(id))
        #expect(there.key == "WO-1" && there.projectID == work && store.columns(of: work).contains { $0.id == there.columnID && $0.name == second.name }, "the column of the same name: \(there)")
        #expect(there.title == before.title && there.details == before.details && there.priority == .high && there.labels == ["flat"] && there.due == due && store.steps(of: id).count == 1)
        #expect(store.reminders.first { $0.id == reminder }?.title == "WO-1 Pay rent" && store.reminders.first { $0.id == own }?.title == "Something else")
        #expect(store.activity(of: id, people: true, before: nil, limit: 20).contains { $0.body == "\(before.key) → WO-1" })
        #expect(!store.moveIssue(id, toProject: work) && !store.moveIssue(id, toProject: 9999) && !store.moveIssue(9999, toProject: work))

        #expect(store.returnIssue(before))
        let back = try #require(store.issue(id))
        #expect(back.key == before.key && back.columnID == before.columnID && back.position == before.position && store.reminders.first { $0.id == reminder }?.title == "\(before.key) Pay rent")
        // Numbers are never given out twice, neither here nor there.
        let next = try #require(store.addIssue(title: "Another", project: work)), here = try #require(store.addIssue(title: "One more", project: home.id))
        #expect(store.issue(next)?.key == "WO-2" && store.issue(here)?.key != before.key)
    }

    @Test func aColumnThatIsntThereAndOneThatIsDone() throws {
        let store = try openStore()
        let home = try #require(store.projects.first), work = try #require(store.addProject(name: "Work", key: "WO"))
        store.addColumn(to: home.id, name: "Waiting")
        let waiting = try #require(store.columns(of: home.id).first { $0.name == "Waiting" })
        let id = try #require(store.addIssue(title: "Ask", project: home.id, column: waiting.id))
        #expect(store.moveIssue(id, toProject: work) && store.issue(id)?.columnID == store.columns(of: work).first { !$0.isDone }?.id)
        store.finishIssue(id)
        #expect(!store.moveIssue(id, toProject: home.id), "what is done stays in the history of its project")
        // The way back, after its column has gone
        let other = try #require(store.addIssue(title: "Wait", project: home.id, column: waiting.id)), before = try #require(store.issue(other))
        #expect(store.moveIssue(other, toProject: work))
        store.deleteColumn(waiting.id)
        #expect(store.returnIssue(before) && store.issue(other)?.projectID == home.id && store.columns(of: home.id).contains { $0.id == store.issue(other)?.columnID })
    }
}
