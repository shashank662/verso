import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Doing something with what is there")
final class DoingTests: HomeTest {
    private var store: Store!
    private var now = Date.now

    /// Two projects, tasks with words in common, a reminder that belongs to a task, and ideas.
    private func stock() throws -> Doing.Stock {
        if store == nil {
            store = try openStore()
            let project = try #require(store.projects.first)
            for title in ["Fix login page", "Write to the bank", "Login tests", "Café menu"] { _ = store.addIssue(title: title, project: project.id) }
            now = store.calendar.date(bySettingHour: 10, minute: 0, second: 0, of: .now)!
            store.addReminder(title: "Call Anna", due: Due(now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar))
            store.addReminder(title: "Milk")
            store.addIdea("A garden\nwith a pond")
        }
        let calendar = store.calendar, now = now
        return Doing.Stock(issues: store.issues, columns: store.columns, reminders: store.reminders, ideas: store.ideas, now: now, calendar: calendar) { _ in [("1 hour", now.addingTimeInterval(7200))] }
    }
    /// Letter by letter, as somebody would.
    private func typed(_ text: String, _ doing: Doing = Doing()) throws -> (Doing, [Doing.Suggestion]) {
        var doing = doing
        for letter in text { doing.text.append(letter); doing.settle(try stock()) }
        return (doing, doing.suggestions(try stock()))
    }
    private func issue(_ title: String) throws -> VersoCore.Issue { try #require(store.issues.first { $0.title == title }) }
    private func column(_ part: (BoardColumn) -> Bool) throws -> BoardColumn { let found = store.columns.first(where: part); return try #require(found) }

    @Test func aVerbNarrowsTheListAndAnItemFinishesIt() throws {
        var (doing, found) = try typed("")
        #expect(found.prefix(4).map(\.effect) == Doing.Verb.allCases.map { .verb($0) })
        (doing, found) = try typed("done login")
        #expect(doing.verb == .done && doing.text == "login" && found.map(\.title) == ["Login tests", "Fix login page"])
        let page = try issue("Fix login page")
        #expect(found.last?.effect == .act(.finish(.issue(page.id))) && found.last?.detail.contains(page.key) == true)
        #expect(try typed("finish anna").1.map(\.title) == ["Call Anna"] && typed("done CAFE").1.map(\.title) == ["Café menu"])
        #expect(try typed("done \(page.key.lowercased())").1.map(\.title) == ["Fix login page"], "by its number")
        #expect(try typed("done garden").1.map(\.title) == ["A garden"] && typed("done nothing here").1.isEmpty)
    }

    @Test func theSentenceWithTwoBlanks() throws {
        var (doing, found) = try typed("move bank")
        let none = doing.choose(try #require(found.first))
        #expect(none == nil && doing.blank == .goal && doing.text.isEmpty)
        let bank = try issue("Write to the bank"), others = store.columns.filter { $0.projectID == bank.projectID && $0.id != bank.columnID }
        found = doing.suggestions(try stock())
        #expect(found.count == others.count && found.last?.title == "Done" && found.last?.effect == .act(.finish(.issue(bank.id))))
        let progress = try #require(others.first { !$0.isDone })
        (doing, found) = try typed(progress.name.prefix(4).lowercased(), doing)
        #expect(found.map(\.effect) == [.act(.move(issue: bank.id, column: progress.id))])
        let action = doing.choose(found[0])
        #expect(action == .move(issue: bank.id, column: progress.id))
        // Backwards, one blank at a time.
        var went = [doing.goBack()], blanks: [Doing.Blank] = []
        doing.text = ""
        for _ in 0..<3 { went.append(doing.goBack()); blanks.append(doing.blank) }
        #expect(went == [false, true, true, false] && blanks == [.target, .start, .start], "not while there are letters")
    }

    @Test func allOfItInOneGo() throws {
        _ = try stock()
        let page = try issue("Fix login page"), progress = try column { !$0.isDone && $0.id != page.columnID && $0.projectID == page.projectID }
        // One task has both words: the rest goes straight into the next blank.
        var (doing, found) = try typed("move login page to \(progress.name.lowercased())")
        #expect(doing.target == .issue(page.id) && found.first?.effect == .act(.move(issue: page.id, column: progress.id)))
        // Two have it: both are offered, with where they would go.
        (doing, found) = try typed("move login to done")
        #expect(doing.target == nil && Set(found.map(\.title)) == ["Login tests", "Fix login page"] && found.allSatisfy { $0.detail == "→ Done" })
        // A "to" of its own.
        (_, found) = try typed("move write to the bank to done")
        #expect(found.first?.effect == .act(.finish(.issue(try issue("Write to the bank").id))))
        #expect(try typed("move write to the").1.map(\.title) == ["Write to the bank"])
        (_, found) = try typed("mark cafe as done")
        #expect(found.first?.effect == .act(.finish(.issue(try issue("Café menu").id))))
    }

    @Test func remindersGoToAnotherTime() throws {
        _ = try stock()
        let anna = try #require(store.reminders.first { $0.title == "Call Anna" }), calendar = store.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!)!
        var (doing, found) = try typed("snooze anna to tomorrow 9am")
        #expect(doing.target == .reminder(anna.id) && found.first?.effect == .act(.snooze(reminder: anna.id, until: tomorrow)))
        (doing, found) = try typed("snooze ")
        #expect(found.map(\.title) == ["Call Anna"], "one without a time never rings")
        _ = doing.choose(found[0])
        #expect(doing.suggestions(try stock()).map(\.title) == ["1 hour"])
        #expect(try typed("yesterday", doing).1.isEmpty && typed("blue", doing).1.isEmpty)
        // It has no columns.
        #expect(try typed("move milk to ").1.map(\.effect) == [.act(.finish(.reminder(try #require(store.reminders.first { $0.title == "Milk" }).id)))])
    }

    @Test func anItemFirstThenWhatToDo() throws {
        var (doing, found) = try typed("login page")
        let page = try issue("Fix login page")
        #expect(found.map(\.effect) == [.target(.issue(page.id))])
        _ = doing.choose(found[0])
        found = doing.suggestions(try stock())
        #expect(found.first?.title == "Mark as done" && found.last?.effect == .act(.open(.issue(page.id))) && found.contains { $0.title.hasPrefix("Move to ") })
        #expect(try typed("ope", doing).1.map(\.effect) == [.act(.open(.issue(page.id)))])
    }

    @Test func whatIsOverIsOnlyThereToBringBack() throws {
        _ = try stock()
        let page = try issue("Fix login page")
        store.finishIssue(page.id)
        #expect(try typed("done login page").1.isEmpty)
        let (doing, _) = try typed("move login page to ")
        let found = doing.suggestions(try stock())
        #expect(doing.target == .issue(page.id) && !found.isEmpty && !found.contains { $0.effect == .act(.finish(.issue(page.id))) })
    }

    @Test func aReminderOfATaskIsNotListedTwice() throws {
        _ = try stock()
        let page = try issue("Fix login page")
        store.addReminder(title: page.title, due: Due(now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar), issue: page.id)
        #expect(try typed("done fix login").1.count == 1 && typed("snooze fix login").1.count == 1)
    }

    /// Letters whose small form is longer, joined emoji, only spaces.
    @Test func oddTextIsNoTrouble() throws {
        for text in ["move İİİ to done", "move 👩‍👩‍👧 to ", "    ", "move  to  to ", "done", "snooze to to to", "move \u{0}to\n"] { _ = try typed(text) }
        #expect(try typed("move  to done").1.count <= Doing.most)
    }
}
