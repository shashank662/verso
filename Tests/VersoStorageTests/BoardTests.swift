import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Store: projects, columns and tasks")
final class BoardTests: HomeTest {
    @Test func aFailedReadIsNotASavedEdit() throws {
        let store = try openStore()
        let id = try #require(store.addIssue(title: "old", project: store.projects[0].id))
        store.finishIssue(id, now: .now - days(20)); try store.reloadAll()
        var issue = try #require(store.issue(id))
        issue.title = "typed just now"
        try store.db.execute("ALTER TABLE steps RENAME TO elsewhere")
        #expect(!store.updateIssue(issue) && store.problem != nil)
    }

    private func titles(_ store: Store, _ column: Int) -> [String] { store.issues.filter { $0.columnID == column }.map(\.title) }

    // MARK: Projects

    @Test func projects() throws {
        let store = try openStore()
        #expect(store.addProject(name: "  ", key: "A") == nil)
        #expect(store.addProject(name: "A", key: "-- ") == nil)
        #expect(store.addProject(name: "Me too", key: "me") == nil, "the key is taken")
        let quiz = try #require(store.addProject(name: " Quiz platform ", key: "q-p!"))
        #expect(store.projects.map(\.key) == ["ME", "QP"])
        #expect(store.projects.map(\.name) == ["Personal", "Quiz platform"])
        #expect(store.columns(of: quiz).count == 4)
        store.renameProject(quiz, name: " Quizzes "); store.renameProject(quiz, name: " ")
        #expect(store.projects[1].name == "Quizzes")
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func keysAreSuggestedFromNames() {
        #expect(Store.suggestedKey(for: "Quiz platform") == "QP")
        #expect(Store.suggestedKey(for: "Garden") == "GAR")
        #expect(Store.suggestedKey(for: "a b c d e f") == "ABCD")
        #expect(Store.suggestedKey(for: "नमस्ते") == "", "nothing to go on, so the user has to choose")
        #expect(Store.suggestedKey(for: "") == "")
        #expect(Store.cleanKey("way too long") == "WAYTOO")
    }

    @Test func deletingAProjectTakesItsTasksButNotTheHistory() throws {
        let store = try openStore()
        let project = try #require(store.addProject(name: "Doomed", key: "DO"))
        let open = try #require(store.addIssue(title: "open", project: project)), done = try #require(store.addIssue(title: "done", project: project))
        store.addReminder(title: "tied to it", issue: open)
        store.addReminder(title: "unrelated")
        store.addStep(to: open, title: "step"); store.comment(on: open, "words")
        store.finishIssue(done)
        store.deleteProject(project)
        #expect(store.problem == nil)
        #expect(store.projects.map(\.key) == ["ME"])
        #expect(store.columns.count == 4)
        #expect(store.issues == [])
        #expect(store.reminders.map(\.title) == ["unrelated"])
        #expect(store.history().map(\.title) == ["done"])
        #expect(store.history().map(\.tag) == ["DO-2"])
        #expect(!store.putBack(try #require(store.history().first)), "there is nothing left to reopen")
        #expect(store.history().count == 1, "and trying must not cost the entry")
        store.deleteProject(store.projects[0].id)
        #expect(store.projects.count == 1, "the last one stays")
        try expectScreenMatchesDisk(store)
    }

    // MARK: Columns

    @Test func columns() throws {
        let store = try openStore()
        let project = store.projects[0].id
        var ids: [Int] { store.columns(of: project).map(\.id) }
        var names: [String] { store.columns(of: project).map(\.name) }
        store.addColumn(to: project, name: " Blocked "); store.addColumn(to: project, name: "  ")
        #expect(names == ["To do", "In progress", "In review", "Blocked", "Done"])
        store.moveColumn(ids[3], by: -1)
        #expect(names == ["To do", "In progress", "Blocked", "In review", "Done"])
        store.moveColumn(ids[0], by: -1); store.moveColumn(ids[4], by: 1)
        #expect(names == ["To do", "In progress", "Blocked", "In review", "Done"], "nowhere to go")
        store.renameColumn(ids[0], name: "Later"); store.renameColumn(ids[0], name: "")
        #expect(names[0] == "Later")
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func manyColumnsKeepTheirOrder() throws {
        let store = try openStore()
        let project = store.projects[0].id
        let added = (0..<80).map { "Column \($0)" }
        for name in added { store.addColumn(to: project, name: name) }
        #expect(store.columns(of: project).map(\.name) == ["To do", "In progress", "In review"] + added + ["Done"])
        try expectScreenMatchesDisk(store)
    }

    @Test func deletingAColumnMovesItsTasksToTheFirstOneLeft() throws {
        let store = try openStore()
        let project = store.projects[0].id, columns = store.columns(of: project).map(\.id)
        for name in ["b", "a"] { store.addIssue(title: name, project: project, column: columns[0]) }
        for name in ["d", "c"] { store.addIssue(title: name, project: project, column: columns[1]) }
        let hidden = try #require(store.addIssue(title: "deleted", project: project, column: columns[1]))
        store.delete(.issue(hidden))
        store.deleteColumn(columns[1])
        #expect(titles(store, columns[0]) == ["a", "b", "c", "d"])
        store.restore(.issue(hidden))
        #expect(store.issue(hidden)?.columnID == columns[0], "one that is brought back needs a column too")
        store.deleteColumn(columns[0])
        #expect(titles(store, columns[2]).count == 5)
        store.deleteColumn(columns[2]); store.deleteColumn(columns[3])
        #expect(store.columns(of: project).map(\.name) == ["In review", "Done"], "one open and one finished column always stay")
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func aReminderWaitsWhileItsTaskIsFinished() throws {
        let store = try openStore(), project = store.projects[0].id, done = try #require(store.columns.last)
        let id = try #require(store.addIssue(title: "Pack", project: project))
        let open = try #require(store.issue(id))
        let ring = try #require(store.addReminder(title: "Pack", issue: id))
        var calls: [[Int]] = []
        store.remindersChanged = { [unowned store] in calls.append(store.reminders.map(\.id)) }
        store.finishIssue(id)
        #expect(store.reminders.isEmpty && calls == [[]])
        try expectScreenMatchesDisk(store)
        store.unfinishIssue(open)
        store.moveIssue(id, to: done.id)
        store.moveIssue(id, to: open.columnID)
        store.finishIssue(id)
        #expect(store.putBack(try #require(store.history().first)))
        #expect(calls == [[], [ring], [], [ring], [], [ring]])
        store.addIssue(title: "Packed", project: project, column: done.id)
        #expect(calls.count == 7 && store.reminders.map(\.id) == [ring])
        try expectScreenMatchesDisk(store)
    }

    @Test func aReminderPutBackAfterItsTaskIsFinishedIsOnTheList() throws {
        let store = try openStore(), id = try #require(store.addIssue(title: "Pack", project: store.projects[0].id))
        for isFinished in [false, true] {
            let ring = try #require(store.addReminder(title: "Bags \(isFinished)", issue: id))
            store.completeReminder(ring)
            if isFinished { store.finishIssue(id) }
            #expect(store.putBack(try #require(store.history(kind: .reminder).first)))
            #expect(store.reminders.first { $0.id == ring }.map { $0.issueID == (isFinished ? nil : id) } == true)
        }
        try expectScreenMatchesDisk(store)
    }

    @Test func aLateTaskCanStillRemind() throws {
        let store = try openStore(), now = thisSecond
        for late in [Due(now - days(1), hasTime: false, calendar: store.calendar), Due(now - 120, hasTime: true, calendar: store.calendar)] {
            let task = try #require(store.addIssue(title: "Pack", project: store.projects[0].id, due: late))
            let id = try #require(store.addReminder(title: "Pack", due: late, issue: task, now: now))
            let saved = try #require(try openStore().reminders.first { $0.id == id })
            #expect(saved.due == late)
            #expect(ReminderPlan.rings(for: [saved], now: now, calendar: store.calendar).map(\.date) == [now + 10])
            #expect(ReminderPlan.rings(for: [saved], now: now + 11, calendar: store.calendar).isEmpty)
        }
    }

    @Test func aTaskTakesItsReminderAlongUnlessEditedByHand() throws {
        let store = try openStore()
        let now = try #require(store.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: thisSecond))
        let due = Due(now + days(1), hasTime: true, calendar: store.calendar)
        let id = try #require(store.addIssue(title: "Pack", project: store.projects[0].id, due: due))
        var task = try #require(store.issue(id))
        let ring = try #require(store.addReminder(title: "ME-1 Pack", due: due, issue: id))
        store.snooze(ring, until: now + 600)
        store.addReminder(title: "By hand", due: Due(now + days(2), hasTime: true, calendar: store.calendar), issue: id)
        store.addReminder(title: "Every day", due: due, repeats: .daily, issue: id)
        let others = store.reminders.filter { $0.id != ring }
        var calls = 0
        store.remindersChanged = { calls += 1 }
        task.title = " Unpack "
        task.due = Due(now, hasTime: false, calendar: store.calendar)
        #expect(store.updateIssue(task, now: now))
        let moved = try #require(store.reminders.first { $0.id == ring })
        #expect(moved.title == "ME-1 Unpack" && moved.due == task.due && moved.snoozedUntil == now + 6 * 3600)
        #expect(calls == 1)
        store.finishIssue(id)
        task.due = nil
        store.updateIssue(task)
        store.unfinishIssue(task)
        #expect(others.count == 2 && store.reminders == others)
        try expectScreenMatchesDisk(store)
    }

    @Test func newTasksAreNeverBornFinished() throws {
        let store = try openStore()
        let project = store.projects[0].id, done = try #require(store.columns(of: project).last)
        for _ in 0..<3 { store.moveColumn(done.id, by: -1) }
        #expect(store.columns(of: project).first?.isDone == true)
        let id = try #require(store.addIssue(title: "fresh", project: project))
        #expect(store.issue(id)?.completedAt == nil, "even with the finished column moved to the front")
        #expect(store.receive(InboxEvent(type: .task, title: "from a script")).stored)
        #expect(store.issues.allSatisfy { $0.completedAt == nil })
        #expect(store.history() == [])
    }

    // MARK: Tasks

    @Test func historyPagesKeepTiesAndSkipHiddenPeople() throws {
        let store = try openStore(), time = Date.now
        let id = try #require(store.addIssue(title: "Pack", project: store.projects[0].id, now: time))
        for i in 1...100 { try store.log(id, .comment, "Note \(i)", time) }
        try store.log(id, .person, "Person changed", time)
        #expect(store.activity(of: id).first?.kind == .person)
        let latest = store.activity(of: id, people: false)
        #expect(latest.count == 50 && latest.first?.body == "Note 100" && latest.last?.body == "Note 51")
        let last = try #require(latest.last)
        #expect(store.hasActivity(of: id, people: false, before: last))
        let next = store.activity(of: id, people: false, before: last)
        #expect(next.count == 50 && next.first?.body == "Note 50" && next.last?.body == "Note 1")
        #expect(store.activity(of: id, people: false, before: next.last).map(\.body) == ["Created"])
        #expect(store.activity(of: -1).isEmpty)
    }

    @Test func tasks() throws {
        let store = try openStore()
        let project = store.projects[0].id, columns = store.columns(of: project)
        #expect(store.addIssue(title: " \n", project: project) == nil)
        #expect(store.addIssue(title: "x", project: 999) == nil)
        let id = try #require(store.addIssue(title: " Fix \u{0} \"login\" 🕷️ ", project: project, kind: .bug, priority: .high, labels: ["Auth"], due: Due(year: 2027, month: 1, day: 2, minutes: 600),
                                             details: "line\nline", now: thisSecond))
        let issue = try #require(store.issue(id))
        #expect(Array(issue.title.utf8) == Array("Fix \u{0} \"login\" 🕷️".utf8))
        #expect(issue.key == "ME-1")
        #expect((issue.kind, issue.priority, issue.labels, issue.details) == (.bug, .high, ["auth"], "line\nline"))
        #expect(issue.due == Due(year: 2027, month: 1, day: 2, minutes: 600))
        #expect(issue.columnID == columns[0].id)
        #expect(store.issues.map(\.id) == [id])
        #expect(store.openCount(inProject: project) == 1)

        var edited = issue
        (edited.title, edited.details, edited.kind, edited.priority, edited.due, edited.labels) = ("  ", "", .story, .low, nil, [])
        store.updateIssue(edited)
        let after = try #require(store.issue(id))
        #expect(Array(after.title.utf8) == Array(issue.title.utf8), "an empty title is a slip, not a wish")
        #expect((after.details, after.kind, after.priority, after.due, after.labels) == ("", .story, .low, nil, []))
        #expect(store.activity(of: id).map(\.body).sorted() == ["Created", "Due date removed", "Priority: High → Low"])
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func newestTaskGoesOnTop() throws {
        let store = try openStore()
        let project = store.projects[0].id, first = store.columns(of: project)[0].id
        for name in ["c", "b", "a"] { store.addIssue(title: name, project: project) }
        #expect(titles(store, first) == ["a", "b", "c"])
    }

    @Test func stepsAndComments() throws {
        let store = try openStore()
        let id = try #require(store.addIssue(title: "x", project: store.projects[0].id))
        store.addStep(to: id, title: " one "); store.addStep(to: id, title: ""); store.addStep(to: id, title: "two")
        let steps = store.steps(of: id)
        #expect(steps.map(\.title) == ["one", "two"])
        store.setStep(steps[0].id, done: true)
        #expect(store.issue(id).map { [$0.stepsDone, $0.stepsTotal] } == [1, 2])
        store.deleteStep(steps[1].id)
        #expect(store.issue(id).map { [$0.stepsDone, $0.stepsTotal] } == [1, 1])
        store.comment(on: id, " hi 🕷️ "); store.comment(on: id, " ")
        #expect(store.activity(of: id).filter { $0.kind == .comment }.map(\.body) == ["hi 🕷️"])
        #expect(store.problem == nil)
        store.comment(on: 999, "to nobody")
        #expect(store.problem != nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func numbersAreNeverUsedTwice() throws {
        let store = try openStore()
        let project = store.projects[0].id
        var keys: [String] = []
        func add() throws { keys.append(try #require(store.addIssue(title: "x", project: project).flatMap(store.issue)).key) }
        for _ in 0..<3 { try add() }
        store.delete(.issue(store.issues[0].id), now: thisSecond - days(40)); store.tidy()
        try add()
        store.delete(.issue(store.issues[0].id)); try add()
        try store.db.execute("PRAGMA query_only = ON"); store.addIssue(title: "fails", project: project); try store.db.execute("PRAGMA query_only = OFF")
        try add()
        let reopened = try openStore()
        keys.append(try #require(reopened.addIssue(title: "x", project: project).flatMap(reopened.issue)).key)
        #expect(keys == (1...7).map { "ME-\($0)" })
    }

    @Test func aTaskCannotLandInAnotherProjectsColumn() throws {
        let store = try openStore()
        let other = try #require(store.addProject(name: "Other", key: "OT")), id = try #require(store.addIssue(title: "x", project: store.projects[0].id))
        let home = try #require(store.issue(id)).columnID
        store.moveIssue(id, to: store.columns(of: other)[1].id)
        #expect(store.issue(id)?.columnID == home, "it would be on neither board")
    }

    @Test func finishedTasksLeaveTheBoardAfterAWeekButStayReachable() throws {
        let store = try openStore()
        let project = store.projects[0].id
        let old = try #require(store.addIssue(title: "old", project: project)), recent = try #require(store.addIssue(title: "recent", project: project))
        store.finishIssue(old, now: .now - days(8)); store.finishIssue(recent, now: .now - days(6))
        #expect(try openStore().issues.map(\.id) == [recent])
        #expect(try openStore().issue(old)?.title == "old")
        #expect(store.history().count == 2)
    }

    // MARK: Moving cards

    /// A plain list per column, to compare the board with after every step.
    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func movingCardsMatchesAPlainList(seed: UInt64) async throws {
        var random = SeededRandom(seed)
        let store = try openStore()
        let project = store.projects[0].id, columns = store.columns(of: project).map(\.id), done = columns[3]
        var model = Dictionary(uniqueKeysWithValues: columns.map { ($0, [Int]()) })
        var log: [String] = []

        for step in 0..<350 {
            let all = columns.flatMap { model[$0]! }
            switch Int.random(in: 0..<10, using: &random) {
            case 0, 1:
                guard all.count < 30 else { continue }
                let column = columns[Int.random(in: 0..<3, using: &random)]
                let id = try #require(store.addIssue(title: "card \(step)", project: project, column: column))
                model[column]!.insert(id, at: 0)
                log.append("add \(id) to \(column)")
            case 2:
                guard let id = all.randomElement(using: &random), !model[done]!.contains(id) else { continue }
                let before = try #require(store.issue(id)), index = columns.first { model[$0]!.contains(id) }.map { ($0, model[$0]!.firstIndex(of: id)!) }!
                store.finishIssue(id)
                model[index.0]!.remove(at: index.1); model[done]!.insert(id, at: 0)
                log.append("finish \(id)")
                if Bool.random(using: &random) {
                    store.unfinishIssue(before)
                    model[done]!.removeFirst(); model[index.0]!.insert(id, at: index.1)
                    log.append("undo \(id)")
                }
            case 3:
                guard let id = all.randomElement(using: &random) else { continue }
                store.delete(.issue(id))
                if Bool.random(using: &random) { store.restore(.issue(id)) } else { for column in columns { model[column]!.removeAll { $0 == id } } }
                log.append("delete \(id)")
            default:
                guard let id = all.randomElement(using: &random) else { continue }
                let target = columns.randomElement(using: &random)!
                let others = model[target]!.filter { $0 != id }
                let before = Int.random(in: 0..<4, using: &random) == 0 ? nil : others.randomElement(using: &random)
                store.moveIssue(id, to: target, before: before)
                for column in columns { model[column]!.removeAll { $0 == id } }
                model[target]!.insert(id, at: before.flatMap { model[target]!.firstIndex(of: $0) } ?? model[target]!.count)
                log.append("move \(id) to \(target) before \(before.map(String.init) ?? "nothing")")
            }
            for column in columns {
                try #require(store.issues.filter { $0.columnID == column }.map(\.id) == model[column]!, "after step \(step): \(log.suffix(5))")
            }
            // Finished means: in the last column, dated, and in the history exactly once. Never just some of these.
            let finished = Set(store.issues.filter { $0.completedAt != nil }.map(\.id))
            try #require(finished == Set(model[done]!), "after step \(step): \(log.suffix(5))")
            if step % 25 == 0 { await Task.yield() }
        }
        let history = store.history(kind: .issue, limit: 10_000).map(\.itemID)
        #expect(Set(history).count == history.count)
        #expect(Set(history).isSuperset(of: model[done]!))
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test(arguments: ["just before", "just after", "at the top", "at the end"])
    func aThousandInsertsAtTheSameSpot(_ spot: String) async throws {
        let store = try openStore()
        let project = store.projects[0].id, column = store.columns(of: project)[0].id
        for i in 0..<30 { store.addIssue(title: "\(i)", project: project) }
        var model = store.issues.map(\.id)
        let anchor = model[15]
        for i in 0..<1000 {
            // Always the card furthest from the spot, so the gap there is halved every single time.
            let id = spot == "just after" || spot == "at the top" ? model.last! : model.first!
            model.removeAll { $0 == id }
            let index = switch spot { case "just before": model.firstIndex(of: anchor)!; case "just after": model.firstIndex(of: anchor)! + 1; case "at the top": 0; default: model.count }
            store.moveIssue(id, to: column, before: index < model.count ? model[index] : nil)
            model.insert(id, at: index)
            try #require(store.issues.map(\.id) == model, "after insert \(i)")
            if i % 50 == 0 { await Task.yield() }
        }
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func undoPutsACardBackEvenWhenItsColumnIsGone() throws {
        let store = try openStore()
        let project = store.projects[0].id, columns = store.columns(of: project)
        let id = try #require(store.addIssue(title: "x", project: project, column: columns[1].id)), before = try #require(store.issue(id))
        store.finishIssue(id)
        store.deleteColumn(columns[1].id)
        store.unfinishIssue(before)
        #expect(store.problem == nil)
        #expect(store.issue(id)?.completedAt == nil)
        #expect(store.issue(id)?.columnID == columns[0].id)
        #expect(store.history() == [])
        try expectScreenMatchesDisk(store)
    }
}
