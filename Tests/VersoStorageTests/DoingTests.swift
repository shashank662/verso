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
        #expect(found.prefix(7).map(\.effect) == Doing.Verb.allCases.map { .verb($0) })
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
        #expect(doing.target == .reminder(anna.id) && found.first?.effect == .act(.snooze(reminder: anna.id, .typed("tomorrow 9am"))))
        #expect(Doing.date("tomorrow 9am", now: now, calendar) == tomorrow && Doing.date("2 hours", now: now, calendar) == now.addingTimeInterval(7200))
        #expect(Doing.date("yesterday", now: now, calendar) == nil && Doing.date("blue", now: now, calendar) == nil && Doing.date("every day", now: now, calendar) == nil)
        for words in ["snooze anna tomorrow 9am", "snooze anna until tomorrow 9am"] { #expect(try typed(words).1.first?.effect == .act(.snooze(reminder: anna.id, .typed("tomorrow 9am"))), "\(words)") }
        #expect(try typed("snooze anna for 2 hours").1.first?.effect == .act(.snooze(reminder: anna.id, .typed("2 hours"))) && typed("snooze anna 30 min").1.first?.effect == .act(.snooze(reminder: anna.id, .typed("30 min"))))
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
        #expect(found.first?.title == "Mark as done" && found.suffix(3).map(\.effect) == [.act(.edit(.issue(page.id))), .act(.open(.issue(page.id))), .act(.delete(.issue(page.id)))] && found.contains { $0.title.hasPrefix("Move to ") })
        #expect(try typed("d", doing).1.first?.title == "Mark as done" && typed("del", doing).1.map(\.effect) == [.act(.delete(.issue(page.id)))], "a D is for done")
        #expect(try typed("ope", doing).1.map(\.effect) == [.act(.open(.issue(page.id)))])
    }

    @Test func whatIsNewIsOfferedAsEachKind() throws {
        var (doing, found) = try typed("add ")
        #expect(doing.verb == .add && !doing.picksFirst && found.map(\.effect) == [.kind(.task), .kind(.reminder), .kind(.idea)])
        found = try typed("buy oats", doing).1
        #expect(found.map(\.title) == Array(repeating: "buy oats", count: 3) && found.map(\.effect) == [.act(.add(.task, "buy oats", project: nil)), .act(.add(.reminder, "buy oats", project: nil)), .act(.add(.idea, "buy oats", project: nil))])
        #expect(found[1].detail == "Reminder · no date")
        // Chosen from the list, then only that. Backwards the same way.
        let action = doing.choose(try typed("", doing).1[2])
        let rest = doing.suggestions(try stock())
        #expect(action == nil && doing.kind == .idea && rest.isEmpty)
        #expect(try typed("a pond to swim in", doing).1.map(\.effect) == [.act(.add(.idea, "a pond to swim in", project: nil))])
        let went = [doing.goBack(), doing.goBack(), doing.goBack()]
        #expect(went == [true, true, false] && doing == Doing())
    }

    @Test func sayingWhatItIsPutsItFirst() throws {
        for (words, kind, title) in [("add task buy oats", Doing.Kind.task, "buy oats"), ("new task: buy oats", .task, "buy oats"), ("create a task to buy oats", .task, "buy oats"), ("add an idea a boat", .idea, "a boat"),
                                     ("add reminder to call mom tomorrow at 5pm", .reminder, "Call mom"), ("add call mom tomorrow at 5pm", .reminder, "Call mom"), ("add remind me to call mom", .reminder, "Call mom"),
                                     ("add buy oats by friday", .task, "Buy oats")] {
            let first = try #require(typed(words).1.first)
            guard case .act(.add(let found, _, _)) = first.effect else { Issue.record("\(words): \(first)"); continue }
            #expect(found == kind && first.title == title, "\(words): \(first)")
        }
        #expect(try typed("add task").1.first?.effect == .kind(.task))
        #expect(try typed("add task to do list").1.first?.title == "to do list" && typed("add task to do the dishes").1.first?.title == "do the dishes")
        // "Task" can be a word of the title as well, and nothing is there twice.
        #expect(try typed("add task force meeting").1.map(\.title) == ["force meeting", "task force meeting", "task force meeting", "task force meeting"])
        #expect(try typed("add reminder call mom").1.filter { $0.detail.hasPrefix("Reminder") }.count == 1)
        let detail = try typed("add task fix menu !high #web tomorrow").1.first?.detail
        #expect(detail?.contains("High") == true && detail?.contains("#web") == true && detail?.contains("Tomorrow") == true, "\(detail ?? "")")
    }

    @Test func aNewTaskGoesToOneProject() throws {
        var stock = try stock()
        let home = try #require(store.projects.first), work = Project(id: 900, key: "WO", name: "Work"), side = Project(id: 901, key: "WE", name: "Network")
        stock.projects = [home, work, side]
        func line(_ text: String, _ doing: Doing = Doing()) -> (Doing, [Doing.Suggestion]) {
            var doing = doing
            for letter in text { doing.text.append(letter); doing.settle(stock) }
            return (doing, doing.suggestions(stock))
        }
        var (doing, found) = line("add buy oats")
        #expect(found.map(\.effect) == [.act(.add(.task, "buy oats", project: home.id)), .act(.add(.reminder, "buy oats", project: nil)), .act(.add(.idea, "buy oats", project: nil))], "one line for a task, in the project on the page")
        #expect(found[0].detail == "Task · \(home.name)" && doing.places(stock, line: found[0].effect)?.here == home.id && doing.places(stock, line: nil)?.all.count == 3)
        var next = doing.choose(place: work.id, stock, line: found[0].effect)
        #expect(next == .act(.add(.task, "buy oats", project: work.id)))
        #expect(doing.suggestions(stock)[0].effect == .act(.add(.task, "buy oats", project: work.id)) && doing.text == "buy oats")
        // Named in the words. The title can also be all of them.
        for words in ["add buy oats in work", "add task buy oats in WORK", "add a task to buy oats in work "] {
            (doing, found) = line(words)
            #expect(found[0].effect == .act(.add(.task, "buy oats", project: work.id)) && doing.places(stock, line: found[0].effect)?.here == work.id, "\(words)")
            #expect(found.contains { $0.detail == "Task · \(home.name)" && $0.title.lowercased().contains("in work") }, "\(words)")
        }
        next = doing.choose(place: side.id, stock, line: found[0].effect)
        #expect(next == .act(.add(.task, "buy oats", project: side.id)))
        #expect(doing.text == "a task to buy oats" && doing.suggestions(stock)[0].effect == .act(.add(.task, "buy oats", project: side.id)), "\(doing.text)")
        (_, found) = line("add buy oats in wor")
        #expect(found[0].effect == .act(.add(.task, "buy oats in wor", project: home.id)), "not before the name is complete")
        #expect(line("add in work").1[0].effect == .act(.add(.task, "in work", project: home.id)))
        // A click makes it a task there, whatever came first before.
        (doing, found) = line("add call mom tomorrow at 5pm")
        #expect(doing.choose(place: work.id, stock, line: found[0].effect) == .act(.add(.task, "call mom tomorrow at 5pm", project: work.id)))
        // It leaves a title alone that was chosen as it is, and counts more than any name in the words.
        (doing, found) = line("add oats in work")
        #expect(doing.choose(place: side.id, stock, line: .act(.add(.task, "oats in work", project: home.id))) == .act(.add(.task, "oats in work", project: side.id)) && doing.text == "oats in work")
        (doing, found) = line("add check in work in network")
        #expect(doing.choose(place: home.id, stock, line: found[0].effect) == .act(.add(.task, "check in work", project: home.id)) && doing.suggestions(stock)[0].detail == "Task · \(home.name)")
        // It goes on counting, whatever is typed next or was there already.
        for words in ["add remind me to call mom", "add reminder call mom", "add login tests", "add login tests in work"] {
            (doing, found) = line(words)
            let after = doing.choose(place: side.id, stock, line: found[0].effect)
            (_, found) = line(" now", doing)
            for effect in [after, found[0].effect] {
                guard case .act(.add(.task, _, side.id)) = effect else { Issue.record("\(words): \(String(describing: effect))"); continue }
            }
        }
        // Back at words that were kept, with no line chosen yet
        (doing, _) = line("add oats in work")
        #expect(doing.choose(place: work.id, stock, line: nil) == .act(.add(.task, "oats", project: work.id)))
        // A project is a reason for a task, but not when somebody wants to be reminded.
        #expect(line("add call mom tomorrow at 5pm in work").1[0].effect == .act(.add(.task, "call mom tomorrow at 5pm", project: work.id)))
        found = line("add remind me to call mom in work").1
        #expect(found[0].detail.hasPrefix("Reminder") && found.contains { $0.effect == .act(.add(.task, "remind me to call mom", project: work.id)) }, "\(found)")
        // Nothing to ask with one project, or for an idea.
        (doing, _) = line("add ")
        _ = doing.choose(.init(title: "", detail: "", effect: .kind(.idea)))
        #expect(doing.places(stock, line: nil) == nil)
        stock.projects = [home]
        #expect(line("add buy oats").0.places(stock, line: nil) == nil)
        #expect(line("delete login").0.places(stock, line: nil) == nil)
    }

    @Test func deletingLooksInEveryProject() throws {
        _ = try stock()
        let home = try #require(store.projects.first)
        let id = try #require(store.addProject(name: "Work", key: "WO")), other = try #require(store.addIssue(title: "Login tests", project: id))
        var stock = try stock()
        let work = try #require(store.projects.first { $0.id == id })
        func found(_ text: String) -> [Doing.Suggestion] {
            var doing = Doing()
            for letter in text { doing.text.append(letter); doing.settle(stock) }
            return doing.suggestions(stock)
        }
        for (projects, isFirst) in [([home, work], false), ([work, home], true)] {
            stock.projects = projects
            let both = found("delete login tests")
            #expect(both.count == 2 && (both[0].effect == .act(.delete(.issue(other)))) == isFirst && both.allSatisfy { line in projects.contains { line.detail.contains($0.name) } }, "the one on the page first, and each says where it is")
        }
        store.addIdea("login in workshop")
        _ = store.addIssue(title: "Login page workflow", project: home.id)
        let named = Doing.Stock(issues: store.issues, columns: store.columns, reminders: store.reminders, ideas: store.ideas, now: now, calendar: store.calendar) { _ in [] }
        (stock, stock.projects) = (named, [home, work])
        let there = found("delete login in work").map(\.title)
        #expect(there == ["Login tests", "login in workshop"] && found("delete login in workshop").map(\.title) == ["login in workshop"], "\(there)")
        #expect(found("move login tests to done").map(\.detail).sorted() == ["→ Done · \(home.name)", "→ Done · Work"].sorted())
        #expect(found("delete login tests in work").map(\.effect) == [.act(.delete(.issue(other)))] && found("done login in work").first?.effect == .act(.finish(.issue(other))))
    }

    @Test func onlyWhatThereIsAPageFor() throws {
        var stock = try stock()
        stock.kinds = [.idea]
        var doing = Doing()
        doing.text = "add task buy oats"
        doing.settle(stock)
        #expect(doing.suggestions(stock).map(\.effect) == [.act(.add(.idea, "task buy oats", project: nil))])
        // The very first thing somebody writes down.
        var empty = Doing.Stock(issues: [], columns: [], reminders: [], ideas: [], now: now, calendar: store.calendar) { _ in [] }
        #expect(Doing().suggestions(empty).map(\.effect) == [.verb(.add)])
        doing = Doing()
        doing.text = "buy oats"
        #expect(doing.hint(empty).contains("“add”"))
        doing.text = String(repeating: "word ", count: 20_000)
        #expect(doing.suggestions(empty).isEmpty && doing.hint(empty).contains("too long"))
        empty.kinds = []
        #expect(Doing().suggestions(empty).isEmpty)
    }

    @Test func anythingCanBeEdited() throws {
        _ = try stock()
        let page = try issue("Fix login page"), anna = try #require(store.reminders.first { $0.title == "Call Anna" }), garden = try #require(store.ideas.first)
        for (words, target) in [("edit login page", Doing.Target.issue(page.id)), ("change anna", .reminder(anna.id)), ("rename garden", .idea(garden.id))] {
            #expect(try typed(words).1.map(\.effect) == [.act(.edit(target))], "\(words)")
        }
        store.finishIssue(page.id)
        #expect(try typed("edit login page").1.map(\.effect) == [.act(.edit(.issue(page.id)))], "also when it is done")
    }

    @Test func deletingNamesOneThing() throws {
        _ = try stock()
        let page = try issue("Fix login page"), anna = try #require(store.reminders.first { $0.title == "Call Anna" })
        #expect(try typed("delete login page").1.map(\.effect) == [.act(.delete(.issue(page.id)))] && typed("remove anna").1.map(\.effect) == [.act(.delete(.reminder(anna.id)))])
        #expect(try !typed("delete ").0.picksFirst && typed("delete nothing here").1.isEmpty)
        store.finishIssue(page.id)
        #expect(try typed("delete login page").1.map(\.effect) == [.act(.delete(.issue(page.id)))], "also when it is done")
    }

    /// Somebody looking for "Delete old branches" must not lose "Old branches", nor get a new task.
    @Test func aTitleThatBeginsWithTheVerb() throws {
        _ = try stock()
        let project = try #require(store.projects.first).id
        for title in ["Delete old branches", "Old branches", "New laptop"] { _ = store.addIssue(title: title, project: project) }
        let old = try issue("Delete old branches"), laptop = try issue("New laptop")
        var (doing, found) = try typed("delete old bra")
        let shorter = try issue("Old branches")
        #expect(found.map(\.effect) == [.target(.issue(old.id)), .act(.delete(.issue(shorter.id))), .act(.delete(.issue(old.id)))])
        _ = doing.choose(found[0])
        let next = doing.suggestions(try stock()).first
        #expect(doing.verb == nil && doing.target == .issue(old.id) && next?.effect == .act(.finish(.issue(old.id))))
        #expect(try typed("new laptop").1.first?.effect == .target(.issue(laptop.id)))
        #expect(try typed("new  laptop").1.first?.effect == .target(.issue(laptop.id)))
        found = try typed("new lap").1
        #expect(found.first?.effect == .act(.add(.task, "lap", project: nil)) && found.last?.effect == .target(.issue(laptop.id)))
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

    private func add(_ title: String) throws -> VersoCore.Issue {
        let made = store.addIssue(title: title, project: store.projects[0].id)
        return try issue(title, made)
    }
    private func issue(_ title: String, _ id: Int?) throws -> VersoCore.Issue { try #require(store.issues.first { $0.id == id }) }

    /// Return must never take something else than what was meant.
    @Test func theFullTitleWins() throws {
        _ = try stock()
        let page = try add("Login page"), shop = try add("Login page of the shop")
        #expect(try typed("done login page").1.first?.effect == .act(.finish(.issue(page.id))))
        #expect(try typed("done login page of").1.first?.effect == .act(.finish(.issue(shop.id))))
    }

    @Test func toDoIsNotDone() throws {
        _ = try stock()
        let task = try add("Fix login for customer"), first = try column { $0.id == task.columnID }
        #expect(first.name == "To do")
        for words in ["move fix login for customer to to do", "move customer to do", "mark customer as to do"] {
            let (doing, found) = try typed(words)
            #expect(!found.contains { $0.effect == .act(.finish(.issue(task.id))) }, "\(words)")
            #expect(doing.hint(try stock()) == "It’s there already.", "\(words)")
        }
        var (free, list) = try typed("fix login for customer")
        _ = free.choose(list[0])
        list = try typed("to do", free).1
        #expect(!list.contains { $0.effect == .act(.finish(.issue(task.id))) }, "the item first")
        let progress = try column { $0.projectID == task.projectID && !$0.isDone && $0.id != first.id }
        store.moveIssue(task.id, to: progress.id)
        for words in ["move fix login for customer to to do", "move customer to do"] { #expect(try typed(words).1.map(\.effect) == [.act(.move(issue: task.id, column: first.id))], "\(words)") }
    }

    @Test func otherWaysToSayIt() throws {
        _ = try stock()
        let cafe = Doing.Effect.act(.finish(.issue(try issue("Café menu").id)))
        for words in ["mark as done cafe", "mark done cafe", "mark cafe as done", " done cafe", "Done: cafe", "done\u{A0}cafe", "DONE cafe"] { #expect(try typed(words).1.first?.effect == cafe, "\(words)") }
    }

    @Test func returnTakesNothingUnasked() throws {
        _ = try stock()
        #expect(try [typed(""), typed("done "), typed("done l")].map(\.0.picksFirst) == [false, false, true])
        var (doing, found) = try typed("cafe")
        _ = doing.choose(found[0])
        #expect(!doing.picksFirst, "ticking off comes first in that list")
        (doing, found) = try typed("move cafe")
        _ = doing.choose(found[0])
        #expect(try doing.picksFirst && doing.suggestions(stock()).last?.title == "Done")
    }

    @Test func aRepeatingReminderOfATaskHasItsOwnLine() throws {
        _ = try stock()
        let page = try issue("Fix login page")
        store.addReminder(title: "Check the server", due: Due(now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar), repeats: .daily, issue: page.id)
        #expect(try typed("done check server").1.map(\.title) == ["Check the server"])
    }

    @Test func whatIsGoneOffersNothing() throws {
        var (doing, found) = try typed("cafe")
        _ = doing.choose(found[0])
        let cafe = try issue("Café menu")
        store.delete(.issue(cafe.id))
        found = doing.suggestions(try stock())
        #expect(try found.isEmpty && doing.hint(stock()).contains("gone"))
        let calendar = store.calendar, none = Doing.Stock(issues: store.issues, columns: store.columns, reminders: [], ideas: [], now: now, calendar: calendar) { _ in [] }
        #expect(!Doing().suggestions(none).contains { $0.effect == .verb(.snooze) }, "without reminders there is nothing to snooze")
    }

    /// A voice note is one long line.
    @Test func longLinesDontHoldUpTheKeys() throws {
        store = try openStore()
        for number in 0..<200 { store.addIdea("\(number) " + String(repeating: "word to word ", count: 800)) }
        let stock = try stock(), clock = ContinuousClock()
        var doing = Doing()
        doing.text = "move word to word to word to done"
        doing.settle(stock)
        let time = clock.measure { for _ in 0..<5 { _ = doing.suggestions(stock) } } / 5
        #expect(time < .milliseconds(150), "\(time), and a tenth of that when optimised")
    }

    private func remind(_ title: String) throws -> Int { try #require(store.addReminder(title: title, due: Due(now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar))) }

    /// While somebody types, a few letters must not be taken for a time or a column.
    @Test func lettersOnTheWayAreNoTime() throws {
        _ = try stock()
        let mom = try remind("Call mom"), bank = try remind("Call the bank"), lunch = try remind("Team lunch friday")
        for (words, id) in [("snooze call m", mom), ("snooze call mo", mom), ("snooze call mom", mom), ("snooze call t", bank), ("snooze call th", bank), ("snooze team lunch friday", lunch)] {
            #expect(try typed(words).1.first?.effect == .target(.reminder(id)), "\(words)")
        }
        for words in ["snooze call s", "snooze call e"] { #expect(try !typed(words).1.contains { if case .act = $0.effect { true } else { false } }, "\(words)") }
        #expect(try typed("snooze team lunch friday to tomorrow 9am").1.first?.effect == .act(.snooze(reminder: lunch, .typed("tomorrow 9am"))))
    }

    @Test func aTitleInFullIsWhatIsMeant() throws {
        _ = try stock()
        let taxes = try add("Get taxes done"), project = store.projects[0].id
        #expect(try typed("move get taxes done").1.first?.effect == .target(.issue(taxes.id)))
        #expect(store.addColumn(to: project, name: "Review"))
        let review = try add("Code review"); _ = try add("Code cleanup")
        #expect(try typed("move code review").1.first?.effect == .target(.issue(review.id)))
        let column = try column { $0.name == "Review" }
        #expect(try typed("move code review to review").1.first?.effect == .act(.move(issue: review.id, column: column.id)))
        // There already, and not somebody else’s turn.
        let page = try add("Login page"), shop = try add("Login page of the shop"), progress = try self.column { $0.projectID == project && !$0.isDone && $0.id != page.columnID && $0.name != "Review" }
        store.moveIssue(shop.id, to: progress.id)
        let (doing, found) = try typed("move login page to to do")
        #expect(!found.contains { if case .act = $0.effect { true } else { false } } && doing.verb == .move)
        // One without columns.
        _ = try add("Buy milk for the office")
        let milk = try #require(store.reminders.first { $0.title == "Milk" }).id
        #expect(try typed("move milk to done").1.first?.effect == .act(.finish(.reminder(milk))))
    }

    @Test func onTheWayToMarkAsDone() throws {
        _ = try stock()
        _ = try add("Release notes")
        for words in ["mark as", "mark as d", "mark as done", "mark done"] { #expect(try typed(words).1.map(\.effect) == [.verb(.done)], "\(words)") }
    }

    @Test func theLittleWordMayComeTwice() throws {
        _ = try stock()
        var (doing, found) = try typed("snooze anna")
        _ = doing.choose(found[0])
        for words in ["to 2 hours", "for 2 hours", "2 hours"] { #expect(try !typed(words, doing).1.isEmpty, "\(words)") }
        (doing, found) = try typed("cafe")
        _ = doing.choose(found[0])
        #expect(try typed("move to done", doing).1.first?.title == "Mark as done")
        #expect(try typed("m", doing).1.first?.title.hasPrefix("Move to") == true)
    }

    private func acts(_ line: Doing.Suggestion?) -> Bool { if case .act = line?.effect { true } else { false } }

    @Test func halfATitleChangesNothing() throws {
        _ = try stock()
        for title in ["Reply to David", "Plan as discussed", "Release notes"] { _ = try add(title) }
        for title in ["Write to Mom", "Wait for Tom", "Plan", "Write"] { _ = try remind(title) }
        for words in ["move reply to d", "move plan as d", "snooze write to m", "snooze wait for t", "snooze anna until 10"] { #expect(try !acts(typed(words).1.first), "\(words)") }
    }

    @Test func theLongerColumnAndTheFullTitle() throws {
        _ = try stock()
        let project = store.projects[0].id
        #expect(store.addColumn(to: project, name: "Review") && store.addColumn(to: project, name: "In review now"))
        let review = try column { $0.name == "Review" }, now = try column { $0.name == "In review now" }
        let notes = try add("Release notes"), code = try add("Code"), more = try add("Code review")
        store.moveIssue(notes.id, to: review.id)
        let todo = try column { $0.id == more.columnID }
        for words in ["mark release notes as to do", "move release notes to to do"] { #expect(try typed(words).1.first?.effect == .act(.move(issue: notes.id, column: todo.id)), "\(words)") }
        #expect(try typed("move release notes to in review now").1.first?.effect == .act(.move(issue: notes.id, column: now.id)))
        var (doing, found) = try typed("release notes")
        _ = doing.choose(found[0])
        for words in ["to review", "move to review", "review"] { #expect(try typed(words, doing).1.isEmpty && typed(words, doing).0.hint(stock()) == "It’s there already.", "\(words)") }
        // It is done already, and the longer one isn’t meant.
        store.finishIssue(code.id)
        #expect(try !typed("mark code as done").1.contains { $0.effect == .act(.finish(.issue(more.id))) })
        (doing, found) = try typed("login page")
        _ = doing.choose(found[0])
        for words in ["move to to do", "move to do", "to do"] { #expect(try typed(words, doing).1.isEmpty, "\(words)") }
    }

    @Test func oneToIsEnoughForToDo() throws {
        _ = try stock()
        let page = try add("Login page"), first = try column { $0.id == page.columnID }, progress = try column { $0.projectID == page.projectID && !$0.isDone && $0.id != first.id }
        #expect(try typed("move login page to do").1.isEmpty && typed("move login page to do").0.hint(stock()) == "It’s there already.")
        store.moveIssue(page.id, to: progress.id)
        #expect(try typed("move login page to do").1.first?.effect == .act(.move(issue: page.id, column: first.id)))
        #expect(try typed("move login page to don").1.first?.effect == .act(.finish(.issue(page.id))))
        #expect(try typed("mark milk to do").1.isEmpty)
    }

    @Test func aFinishedOneIsFoundAmongMany() throws {
        _ = try stock()
        let code = try add("Code")
        store.finishIssue(code.id)
        for number in 0..<8 { _ = try add("Code part \(number)") }
        #expect(try !acts(typed("mark code as done").1.first))
    }

    @Test func columnsWithOddNames() throws {
        _ = try stock()
        let project = store.projects[0].id, anna = try #require(store.reminders.first { $0.title == "Call Anna" }).id, milk = try #require(store.reminders.first { $0.title == "Milk" }).id
        #expect(store.addColumn(to: project, name: "Tomorrow"))
        #expect(try typed("snooze anna until tomorrow").1.first?.effect == .act(.snooze(reminder: anna, .typed("tomorrow"))))
        let done = try column { $0.projectID == project && $0.isDone }
        #expect(store.renameColumn(done.id, name: "Shipped"))
        #expect(try typed("move milk to shipped").1.first?.effect == .act(.finish(.reminder(milk))))
        var (doing, found) = try typed("milk")
        _ = doing.choose(found[0])
        found = try typed("shipped", doing).1
        #expect(found.first?.effect == .act(.finish(.reminder(milk))))
    }

    /// Thousands of sentences over small boards with words in common, letter by letter. The same ones every time.
    @Test func whateverIsTypedNothingUnmeantHappens() throws {
        struct Dice: RandomNumberGenerator { var state: UInt64; mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) } }
        var dice = Dice(state: ProcessInfo.processInfo.environment["VERSO_SEED"].flatMap(UInt64.init) ?? 7)
        let titles = ["Login", "Login page", "Login page of the shop", "Write to Mom", "Write", "Plan", "Plan as discussed", "Code", "Code review", "Get taxes done", "Things to do", "Fix login for customer",
                      "Release notes", "Reply to David", "Wait for Tom", "Call mom", "Call the bank", "Team lunch friday", "Do", "Review", "Mark the map", "To"]
        let names = ["To do", "Doing", "Review", "In review", "Done"], calendar = Calendar.current, now = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: .now)!
        let columns = names.enumerated().map { BoardColumn(id: $0 + 1, projectID: 1, name: $1, position: Double($0), isDone: $1 == "Done") }
        let times: [(title: String, date: Date)] = [("10 minutes", now + 600), ("1 hour", now + 3600), ("This evening", now + 28_800), ("Tomorrow morning", now + 82_800)]
        store = try openStore()
        let model = try #require(store.addIssue(title: "Model", project: store.projects[0].id).flatMap { id in store.issues.first { $0.id == id } })
        var looks = 0
        for _ in 0..<400 {
            let mine = titles.shuffled(using: &dice).prefix(7)
            let issues = mine.prefix(5).enumerated().map { number, title in
                var issue = VersoCore.Issue(copying: model, id: number + 1, title: title, column: Int.random(in: 1...5, using: &dice))
                issue.completedAt = issue.columnID == 5 ? now : nil
                return issue
            }
            let reminders = mine.suffix(3).enumerated().map { Reminder(id: $0 + 1, title: $1, due: Due(now + 7200, hasTime: true, calendar: calendar)) }
            let stock = Doing.Stock(issues: issues, columns: columns, reminders: reminders, ideas: [], now: now, calendar: calendar) { _ in times }
            let title = mine.randomElement(using: &dice)!.lowercased(), verb = ["move", "mark", "snooze", "done", "delete"].randomElement(using: &dice)!, link = ["to", "as", "until", ""].randomElement(using: &dice)!
            let goal = (verb == "snooze" ? ["tomorrow 9am", "2 hours", "friday", "1 hour"] : names).randomElement(using: &dice)!.lowercased()
            let sentence = verb == "done" || verb == "delete" ? "\(verb) \(title)" : "\(verb) \(title) \(link.isEmpty ? "" : link + " ")\(goal)"
            var doing = Doing()
            for (count, letter) in sentence.enumerated() {
                doing.text.append(letter)
                doing.settle(stock)
                guard doing.picksFirst, case .act(let action) = doing.suggestions(stock).first?.effect else { continue }
                looks += 1
                let sofar = String(sentence.prefix(count + 1)), what: Doing.Target = switch action { case .finish(let target), .open(let target), .edit(let target), .delete(let target): target; case .add: .idea(0); case .move(let id, _): .issue(id); case .snooze(let id, _): .reminder(id) }
                let called = switch what { case .issue(let id): issues[id - 1].title; case .reminder(let id): reminders[id - 1].title; case .idea: "" }
                let name = called.lowercased()
                if case .delete = action { #expect(verb == "delete") } else { #expect(verb != "delete", "\(sofar) → \(action)") }
                if case .add = action { Issue.record("\(sofar) adds something") }
                if verb == "delete" {
                    if sofar == sentence { #expect(name == title, "\(sofar) → \(name)") }
                    continue
                }
                if verb == "done" {
                    if sofar == sentence { #expect(name == title || !issues.contains { $0.title.lowercased() == title && $0.completedAt == nil } && !reminders.contains { $0.title.lowercased() == title }, "\(sofar) → \(name)") }
                    continue
                }
                // Only reminders can be put off, so then another one may be all there is.
                let isElsewhere = verb == "snooze" && !reminders.contains { $0.title.lowercased() == title }
                #expect(isElsewhere || sofar.count >= verb.count + 1 + title.count, "before the title is complete: \(sofar) → \(name)")
                guard sofar == sentence else { continue }
                #expect(isElsewhere || name == title, "\(sofar) → \(name)")
                switch action {
                case .move(_, let column): #expect(names[column - 1].lowercased() == goal, "\(sofar) → \(names[column - 1])")
                case .finish: #expect(goal == "done", "\(sofar) → done")
                default: break
                }
            }
        }
        #expect(looks > 1000, "\(looks)")
    }
}

private extension VersoCore.Issue {
    /// There is no other way to make one without a database.
    init(copying other: VersoCore.Issue, id: Int, title: String, column: Int) {
        self.init(id: id, projectID: 1, key: "ME-\(id)", title: title, details: "", kind: other.kind, priority: other.priority, columnID: column, position: Double(id), labels: [], due: nil,
                  createdAt: other.createdAt, completedAt: nil, stepsDone: 0, stepsTotal: 0)
    }
}
