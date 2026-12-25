import Foundation
import Testing
@testable import VersoCore

/// The list of finished things. The one promise that matters: what was ticked off stays there for good.
@MainActor @Suite("History and reminders")
final class HistoryTests: HomeTest {
    @Test func searchFindsEverythingWrittenDown() throws {
        let store = try openStore(), project = store.projects[0].id
        let trip = try #require(store.addIssue(title: "Trip", project: project))
        store.addStep(to: trip, title: "book hotel"); store.comment(on: trip, "visa takes ten days")
        #expect(store.search("hotel")?.issues == [trip], "a step")
        #expect(store.search("visa")?.issues == [trip], "a note on a task")
        store.finishIssue(trip, now: .now - days(30))
        #expect(store.history(search: "trip hotel visa").map(\.itemID) == [trip])
        store.deleteStep(try #require(store.steps(of: trip).first).id)
        #expect(store.history(search: "hotel").isEmpty)
        #expect(store.history(search: "visa").map(\.itemID) == [trip])
        let done = try #require(store.addIssue(title: "Router", project: project, details: "password is on the fridge"))
        store.finishIssue(done)
        #expect(store.history(search: "fridge").count == 1, "the details of a finished task")
    }

    @Test func removedForGoodIsGoneForGood() throws {
        let store = try openStore()
        try Data([1]).write(to: home.voice.appending(path: "secret.m4a"))
        let id = try #require(store.addVoice(file: "secret.m4a", duration: 3, peaks: []))
        store.setTranscript(id, .done, text: "something private")
        store.finishIdea(id)
        store.removeFromHistory(try #require(store.history().first).id)
        store.tidy(now: .now + days(4000))
        #expect(!FileManager.default.fileExists(atPath: home.voice.appending(path: "secret.m4a").path), "the recording")
        #expect(try store.db.first("SELECT COUNT(*) FROM ideas") { $0.int(0) } == 0, "its words")
        #expect(try store.db.first("SELECT COUNT(*) FROM search WHERE search MATCH 'private'") { $0.int(0) } == 0, "its place in the index")
    }

    @Test func removingAFinishedReminderRetiresItsNotes() throws {
        let store = try openStore()
        let r = try #require(store.addReminder(title: "doctor", notes: "about the test results"))
        store.completeReminder(r)
        store.removeFromHistory(try #require(store.history().first).id)
        store.tidy(now: .now + days(4000))
        #expect(try store.db.first("SELECT COUNT(*) FROM reminders") { $0.int(0) } == 0)
    }

    @Test func removingOneDayLeavesTheNextReminderAlone() throws {
        let store = try openStore()
        let id = try #require(store.addReminder(title: "daily", due: Due(.now, hasTime: false, calendar: store.calendar), repeats: .daily))
        store.completeReminder(id)
        store.removeFromHistory(try #require(store.history().first).id)
        #expect(store.reminders.map(\.id) == [id])
    }

    @Test func removalLeavesACardUntilItFallsOffTheBoard() throws {
        let store = try openStore()
        let id = try #require(store.addIssue(title: "task", project: store.projects[0].id))
        store.finishIssue(id)
        store.removeFromHistory(try #require(store.history().first).id)
        store.tidy()
        #expect(store.issues.map(\.id) == [id])
        store.tidy(now: .now + days(40))
        #expect(store.issue(id) == nil)
    }

    @Test func tidyFindsOriginalsLeftBehindByOlderVersions() throws {
        let store = try openStore()
        store.finishIdea(try #require(store.addIdea("removed")))
        store.completeReminder(try #require(store.addReminder(title: "removed")))
        try store.db.run("DELETE FROM history")
        store.tidy(now: .now + days(40))
        #expect(store.search("removed") == Store.Hits())
    }

    @Test func failedRemovalKeepsBothCopies() throws {
        let store = try openStore()
        let id = try #require(store.addIdea("still here"))
        store.finishIdea(id)
        try store.db.execute("CREATE TRIGGER fail BEFORE UPDATE OF deleted_at ON ideas BEGIN SELECT RAISE(ABORT, 'busy'); END")
        store.removeFromHistory(try #require(store.history().first).id)
        #expect(store.problem != nil && store.history().first?.itemID == id)
        #expect(store.search("here")?.ideas == [id])
    }

    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ offset: Int, minutes: Int? = 9 * 60) -> Due { Due(.now + days(Double(offset)), hasTime: false, calendar: calendar).at(minutes) }
    private func text(_ store: Store) -> [String] { store.history(limit: 10_000).map(\.title) }

    // MARK: Ticking

    @Test func tickingEachKindOfThing() throws {
        let store = try openStore()
        let idea = try #require(store.addIdea("an idea", labels: ["a"], now: thisSecond - 90)), task = try #require(store.addIssue(title: "a task", project: store.projects[0].id, labels: ["b"]))
        let reminder = try #require(store.addReminder(title: "a reminder", labels: ["c"]))
        store.finishIdea(idea, now: thisSecond - 3); store.finishIssue(task, now: thisSecond - 2); store.completeReminder(reminder, now: thisSecond - 1)
        let entries = store.history()
        #expect(entries.map(\.title) == ["a reminder", "a task", "an idea"], "newest first")
        #expect(entries.map(\.kind) == [.reminder, .issue, .idea])
        #expect(entries.map(\.tag) == ["", "ME-1", ""])
        #expect(entries.map(\.labels) == [["c"], ["b"], ["a"]])
        #expect(entries.map(\.doneAt) == [thisSecond - 1, thisSecond - 2, thisSecond - 3])
        #expect(entries[2].createdAt == thisSecond - 90)
        #expect(store.ideas == [] && store.reminders == [])
        #expect(store.issue(task)?.completedAt == thisSecond - 2)
        #expect(store.historyCounts() == [.idea: 1, .issue: 1, .reminder: 1])
        #expect(store.historyLabels().map(\.label) == ["a", "b", "c"])
        #expect(try openStore().history() == entries)
        try expectScreenMatchesDisk(store)
    }

    @Test func ideasSayWhatTheyBecame() throws {
        let store = try openStore()
        let idea = try #require(store.addIdea("one"))
        store.addIssue(title: "one", project: store.projects[0].id, fromIdea: idea, now: thisSecond)
        store.finishIdea(try #require(store.addVoice(file: "a.m4a", duration: 1, peaks: [])), now: thisSecond + 1)
        #expect(store.history().map(\.tag) == ["Voice note", "Became ME-1"])
        #expect(store.history().map(\.title) == ["Voice note without words", "one"])
    }

    @Test func tickingTwiceCountsOnce() throws {
        let store = try openStore()
        let idea = try #require(store.addIdea("i")), task = try #require(store.addIssue(title: "t", project: store.projects[0].id)), reminder = try #require(store.addReminder(title: "r"))
        for _ in 0..<2 { store.finishIdea(idea); store.finishIssue(task); store.completeReminder(reminder) }
        #expect(text(store).sorted() == ["i", "r", "t"])
    }

    @Test func aRepeatingReminderIsListedOncePerTick() throws {
        let store = try openStore()
        let id = try #require(store.addReminder(title: "water plants", due: day(-3), repeats: .daily))
        var due: [Due?] = []
        for i in 0..<4 { store.completeReminder(id, now: .now + Double(i)); due.append(store.reminders.first?.due) }
        #expect(store.history().map(\.title) == Array(repeating: "water plants", count: 4))
        #expect(store.history().allSatisfy { $0.tag == "Every day" })
        #expect(store.reminders.count == 1, "it comes back on its own")
        #expect(Set(due.compactMap { $0 }).count == 4 && due.compactMap { $0 } == due.compactMap { $0 }.sorted(), "each tick moves it on")
        #expect(!store.putBack(try #require(store.history().first)), "it is already back")
        #expect(store.history().count == 4, "and trying must not cost the entry")
        try expectScreenMatchesDisk(store)
    }

    @Test func anEarlierRepeatCannotUndoTheLastTick() throws {
        let store = try openStore()
        let id = try #require(store.addReminder(title: "Water plants", due: day(0), repeats: .daily))
        store.completeReminder(id)
        let earlier = try #require(store.history().first)
        var last = try #require(store.reminders.first)
        last.repeats = .never
        store.updateReminder(last)
        store.completeReminder(id)
        let entries = store.history()
        #expect(!store.putBack(earlier))
        #expect(store.reminders.isEmpty && store.history() == entries)
        #expect(store.putBack(try #require(entries.first)))
        #expect(store.reminders == [last] && store.history() == [earlier])
    }

    @Test func finishingLateSkipsWhatWasMissed() throws {
        let store = try openStore()
        let id = try #require(store.addReminder(title: "x", due: day(-1000), repeats: .daily))
        store.snooze(id, until: .now - 5)
        store.completeReminder(id)
        let next = try #require(store.reminders.first)
        #expect(!next.isLate(at: .now, calendar: store.calendar))
        #expect(next.snoozedUntil == nil)
        #expect(store.history().count == 1)
    }

    // MARK: Undo

    @Test func undoRightAfterATick() throws {
        let store = try openStore()
        let project = store.projects[0].id
        let idea = try #require(store.addIdea("i")), task = try #require(store.addIssue(title: "t", project: project, column: store.columns(of: project)[1].id))
        store.addIssue(title: "above", project: project, column: store.columns(of: project)[1].id)
        let once = try #require(store.addReminder(title: "once", due: day(1))), daily = try #require(store.addReminder(title: "daily", due: day(-1), repeats: .daily))
        store.snooze(daily, until: thisSecond + 600)
        let before = (store.ideas, store.issues, store.reminders)
        let oldTask = try #require(store.issue(task)), oldOnce = try #require(store.reminders.first { $0.id == once }), oldDaily = try #require(store.reminders.first { $0.id == daily })
        store.finishIdea(idea); store.finishIssue(task); store.completeReminder(once); store.completeReminder(daily)
        #expect(store.history().count == 4)
        store.unfinishIdea(idea); store.unfinishIssue(oldTask); store.uncompleteReminder(oldOnce); store.uncompleteReminder(oldDaily)
        #expect(store.history() == [])
        #expect(before == (store.ideas, store.issues, store.reminders), "everything is exactly where it was")
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func undoingADailyTickKeepsTheEarlierDays() throws {
        let store = try openStore()
        let id = try #require(store.addReminder(title: "daily", due: day(-1), repeats: .daily))
        store.completeReminder(id, now: thisSecond - days(1))
        let old = try #require(store.reminders.first)
        store.completeReminder(id, now: thisSecond)
        store.uncompleteReminder(old)
        #expect(store.history().map(\.doneAt) == [thisSecond - days(1)])
        store.uncompleteReminder(old)
        #expect(store.history().map(\.doneAt) == [thisSecond - days(1)], "a second Undo has nothing to undo and must not eat into yesterday")
        #expect(store.reminders == [old])
    }

    @Test func undoingAMoveOutOfTheFinishedColumnRestoresTheEntry() throws {
        let store = try openStore()
        let project = store.projects[0].id, id = try #require(store.addIssue(title: "t", project: project))
        store.finishIssue(id, now: thisSecond - 100)
        let finished = try #require(store.issue(id))
        store.moveIssue(id, to: store.columns(of: project)[0].id)
        #expect(store.history() == [], "it is open again")
        store.unfinishIssue(finished)
        #expect(store.issue(id)?.completedAt == thisSecond - 100)
        #expect(store.history().map(\.title) == ["t"])
        #expect(store.history().map(\.doneAt) == [thisSecond - 100])
    }

    // MARK: Put back

    @Test func puttingBackLater() throws {
        let store = try openStore()
        let project = store.projects[0].id, review = store.columns(of: project)[2].id
        store.addIssue(title: "already there", project: project, column: review)
        let task = try #require(store.addIssue(title: "t", project: project, column: review)), idea = try #require(store.addIdea("i")), reminder = try #require(store.addReminder(title: "r"))
        store.finishIssue(task, now: thisSecond - days(200)); store.finishIdea(idea, now: thisSecond - days(200)); store.completeReminder(reminder, now: thisSecond - days(200))
        store.finishIdea(try #require(store.addIdea("stays")))
        let later = try openStore()
        #expect(later.issues.map(\.title) == ["already there"])
        for entry in later.history() where entry.title != "stays" { #expect(later.putBack(entry)) }
        #expect(later.ideas.map(\.title) == ["i"] && later.reminders.map(\.title) == ["r"])
        #expect(later.issues.map(\.title) == ["t", "already there"], "back in the column it was finished from")
        #expect(later.issue(task)?.columnID == review && later.issue(task)?.completedAt == nil)
        #expect(text(later) == ["stays"])
        #expect(later.problem == nil)
        try expectScreenMatchesDisk(later)
    }

    @Test func puttingBackATaskWhoseColumnIsGone() throws {
        let store = try openStore()
        let project = store.projects[0].id, review = store.columns(of: project)[2].id
        let task = try #require(store.addIssue(title: "t", project: project, column: review))
        store.finishIssue(task)
        store.deleteColumn(review)
        #expect(store.putBack(try #require(store.history().first)))
        #expect(store.issue(task)?.columnID == store.columns(of: project)[0].id)
    }

    @Test func whatNoLongerExistsCannotBePutBackAndKeepsItsEntry() throws {
        let store = try openStore()
        let idea = try #require(store.addIdea("i")), task = try #require(store.addIssue(title: "t", project: store.projects[0].id)), reminder = try #require(store.addReminder(title: "r"))
        store.finishIdea(idea); store.finishIssue(task); store.completeReminder(reminder)
        store.delete(.idea(idea)); store.delete(.issue(task)); store.delete(.reminder(reminder))
        for entry in store.history() { #expect(!store.putBack(entry)) }
        #expect(store.history().count == 3)
    }

    /// Half of a "Put back" would leave a card finished but gone from the list of finished things.
    @Test(arguments: ["UPDATE OF column_id ON issues", "UPDATE OF completed_at ON issues", "INSERT ON activity", "DELETE ON history"])
    func aFailedPutBackChangesNothing(_ failing: String) throws {
        let store = try openStore()
        let task = try #require(store.addIssue(title: "t", project: store.projects[0].id))
        store.finishIssue(task, now: thisSecond)
        let entry = try #require(store.history().first), before = store.issues
        try store.db.execute("CREATE TRIGGER broken BEFORE \(failing) BEGIN SELECT RAISE(ABORT, 'broken on purpose'); END")
        #expect(!store.putBack(entry))
        #expect(store.problem != nil)
        #expect(store.history() == [entry])
        #expect(store.issues == before)
        try expectScreenMatchesDisk(store)
    }

    // MARK: Forever

    @Test func aNewTaskNeverTouchesTheEntryOfADeletedOne() throws {
        let store = try openStore()
        let personal = store.projects[0].id, doomed = try #require(store.addProject(name: "Doomed", key: "DO"))
        store.finishIssue(try #require(store.addIssue(title: "finished and kept", project: doomed)))
        store.deleteProject(doomed)
        let new = try #require(store.addIssue(title: "something new", project: personal))
        store.finishIssue(new)
        #expect(Set(text(store)) == ["finished and kept", "something new"])
        var renamed = try #require(store.issue(new))
        renamed.title = "renamed"
        store.updateIssue(renamed)
        #expect(Set(text(store)) == ["finished and kept", "renamed"])
        store.unfinishIssue(renamed)
        #expect(text(store).contains("finished and kept"))
    }

    @Test func aNewIdeaNeverTouchesTheEntryOfADeletedOne() throws {
        let store = try openStore()
        let old = try #require(store.addIdea("old and kept"))
        store.finishIdea(old)
        store.delete(.idea(old), now: thisSecond - days(40)); store.tidy()
        let new = try #require(store.addIdea("new"))
        store.finishIdea(new); store.unfinishIdea(new)
        #expect(text(store) == ["old and kept"])
        #expect(!store.putBack(try #require(store.history().first)), "it must not reopen something else instead")
        #expect(text(store) == ["old and kept"])
    }

    @Test func renamingAFinishedTaskRenamesItsEntry() throws {
        let store = try openStore()
        let id = try #require(store.addIssue(title: "before", project: store.projects[0].id))
        store.finishIssue(id)
        var issue = try #require(store.issue(id))
        (issue.title, issue.labels) = ("after", ["new"])
        let version = store.historyVersion
        store.updateIssue(issue)
        #expect(text(store) == ["after"])
        #expect(store.history(labels: ["new"]).count == 1)
        #expect(store.history(search: "after").count == 1 && store.history(search: "before").count == 0)
        #expect(store.historyVersion > version)
    }

    @Test func onlyTheUserRemovesAnEntry() throws {
        let store = try openStore()
        for title in ["a", "b", "c"] { store.finishIdea(try #require(store.addIdea(title))) }
        store.removeFromHistory(try #require(store.history(search: "b").first).id)
        #expect(Set(text(store)) == ["a", "c"])
        #expect(store.ideas == [], "removing the entry does not reopen the idea")
        #expect(store.history(search: "b") == [])
    }

    // MARK: Reading

    @Test(arguments: [1, 7, 50, 1000])
    func pagesShowEveryEntryExactlyOnce(size: Int) throws {
        let store = try openStore()
        // Many at the same instant, some a hair apart, and not in order.
        let times = [0, 0, 0, 0.000001, 5, 0, -3, 5, 5, 0.5]
        for i in 0..<150 {
            let id = try #require(store.addIdea("entry \(i)", labels: i % 3 == 0 ? ["third"] : []))
            store.finishIdea(id, now: Date(timeIntervalSinceReferenceDate: 788_000_000.123456 + times[i % times.count]))
        }
        for labels in [[], ["third"]] as [Set<String>] {
            var seen: [HistoryEntry] = [], last: HistoryEntry?
            while true {
                let page = store.history(labels: labels, after: last, limit: size)
                guard let end = page.last else { break }
                try #require(page.count <= size && seen.count <= 150)
                seen += page; last = end
            }
            #expect(seen.count == (labels.isEmpty ? 150 : 50))
            #expect(Set(seen.map(\.id)).count == seen.count)
            #expect(seen == seen.sorted { ($0.doneAt, $0.id) > ($1.doneAt, $1.id) })
        }
    }

    @Test func narrowingTheList() throws {
        let store = try openStore()
        let project = store.projects[0].id
        store.finishIdea(try #require(store.addIdea("Café visit", labels: ["food", "fun"])), now: thisSecond)
        store.finishIssue(try #require(store.addIssue(title: "Book café", project: project, labels: ["food"])), now: thisSecond + 1)
        store.finishIdea(try #require(store.addIdea("foo", labels: ["foodie"])), now: thisSecond + 2)
        #expect(store.history(kind: .idea).map(\.title) == ["foo", "Café visit"])
        #expect(store.history(labels: ["food"]).map(\.title) == ["Book café", "Café visit"], "a label is matched whole")
        #expect(store.history(labels: ["food", "fun"]).map(\.title) == ["Café visit"])
        #expect(store.history(search: "cafe").count == 2)
        #expect(store.history(search: "ME-1").map(\.title) == ["Book café"])
        #expect(store.history(kind: .issue, labels: ["food"], search: "boo").map(\.title) == ["Book café"])
        #expect(store.history(search: "\"").count == 3, "nothing to search for shows everything")
        #expect(store.history(labels: ["'; DROP TABLE history; --"]) == [])
        #expect(store.historyLabels().map(\.label) == ["food", "foodie", "fun"])
        #expect(store.historyLabels().map(\.count) == [2, 1, 1])
    }

    // MARK: Reminders

    @Test(arguments: [
        (Repeat.monthly(day: 5), "2027-01-05", "2027-01-10", Repeat.monthly(day: 10), "2027-02-10"),
        (.yearly(month: 1, day: 5), "2027-01-05", "2027-03-10", .yearly(month: 3, day: 10), "2028-03-10"),
        (.monthly(day: 31), "2027-04-30", "2027-04-30T11:00", .monthly(day: 31), "2027-05-31T11:00"),
        (.yearly(month: 2, day: 29), "2027-02-28", "2027-02-28T11:00", .yearly(month: 2, day: 29), "2028-02-29T11:00"),
    ])
    func movingARepeat(_ repeats: Repeat, _ from: String, _ to: String, _ expected: Repeat, _ next: String) throws {
        let store = try openStore(), first = try #require(Due(text: from)), moved = try #require(Due(text: to))
        let now = first.startOfDay(calendar: store.calendar)
        let id = try #require(store.addReminder(title: "Rent", due: first, repeats: repeats, now: now))
        var edited = try #require(store.reminders.first)
        edited.due = moved
        try #require(store.updateReminder(edited, now: now))
        #expect(try openStore().reminders.first?.repeats == expected)
        store.completeReminder(id, now: moved.date(calendar: store.calendar))
        #expect(store.reminders.first?.due?.text == next)
    }

    @Test(arguments: [Calendar.Identifier.gregorian, .buddhist, .persian, .islamicUmmAlQura, .indian, .hebrew])
    func remindersSurviveEveryCalendar(_ id: Calendar.Identifier) throws {
        let store = try openStore()
        var system = Calendar(identifier: id)
        system.locale = Locale(identifier: "en_GB")
        system.firstWeekday = 3
        system.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        store.calendar = system
        let local = store.calendar
        #expect(local.identifier == .gregorian && local.timeZone == system.timeZone)
        #expect(local.firstWeekday == system.firstWeekday && local.locale == system.locale)
        let start = try #require(Due(text: "2026-12-23T10:00")).date(calendar: local)
        for offset in 1...400 {
            let due = Due(start + days(Double(offset)), hasTime: false, calendar: local)
            try #require(Due(text: due.text) == due)
        }
        let typed = QuickParse(now: start, calendar: system, locale: Locale(identifier: "en_GB")).reminder("dentist 25/12/2027 at 5pm")
        #expect(typed.due?.text == "2027-12-25T17:00")
        #expect(try home.backUp(now: start, calendar: system, force: true))
        #expect(home.backupFiles().contains { $0.lastPathComponent == "verso-2026-12-23.sqlite" })
    }

    @Test(arguments: [(Calendar.Identifier.persian, 1406, 2, 31), (.islamicUmmAlQura, 1449, 2, 29), (.buddhist, 2571, 2, 29)])
    func aSavedDateIsStillThere(_ id: Calendar.Identifier, _ year: Int, _ month: Int, _ day: Int) throws {
        let store = try openStore(), system = Calendar(identifier: id)
        let date = try #require(system.date(from: DateComponents(year: year, month: month, day: day, hour: 17)))
        store.calendar = system
        let due = Due(date, hasTime: true, calendar: store.calendar), now = date - days(1)
        store.addReminder(title: "Pay", due: due, now: now)
        let saved = try openStore()
        #expect(saved.reminders.first?.due == due)
        let ring = try #require(ReminderPlan.rings(for: saved.reminders, now: now, calendar: saved.calendar).first)
        #expect(ring.date == date)
        #expect(ring.parts.calendar?.identifier == .gregorian)
    }

    @Test func reminders() throws {
        let store = try openStore()
        #expect(store.addReminder(title: " ") == nil)
        let later = try #require(store.addReminder(title: "later", due: day(5))), soon = try #require(store.addReminder(title: "soon", due: day(1), repeats: .weekly, notes: "n", labels: ["L"]))
        let someday = try #require(store.addReminder(title: "someday", repeats: .daily))
        #expect(store.reminders.map(\.id) == [soon, later, someday])
        #expect(store.reminders[2].repeats == .never, "without a date there is nothing to repeat")
        store.snooze(soon, until: thisSecond + 60)
        #expect(store.reminders[0].snoozedUntil == thisSecond + 60)

        var edited = store.reminders[0]
        edited.title = " renamed "
        store.updateReminder(edited)
        #expect(store.reminders[0].title == "renamed" && store.reminders[0].snoozedUntil == thisSecond + 60)
        edited = store.reminders[0]
        edited.due = day(2)
        store.updateReminder(edited)
        #expect(store.reminders[0].snoozedUntil == nil, "a new date replaces the snooze")
        edited = store.reminders[0]
        (edited.due, edited.title) = (nil, " ")
        store.updateReminder(edited)
        let changed = try #require(store.reminders.first { $0.id == soon })
        #expect((changed.title, changed.due, changed.repeats) == ("renamed", nil, .never))
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test(arguments: [Repeat.never, .daily, .weekdays, .weekly, .monthly(day: 31), .yearly(month: 2, day: 29)])
    func everyKindOfRepeatIsSaved(_ repeats: Repeat) throws {
        let store = try openStore()
        store.addReminder(title: "x", due: Due(year: 2028, month: 2, day: 29, minutes: 0), repeats: repeats)
        #expect(try openStore().reminders.map(\.repeats) == [repeats])
        #expect(try openStore().reminders.map(\.due) == [Due(year: 2028, month: 2, day: 29, minutes: 0)])
    }
}

private extension Due {
    func at(_ minutes: Int?) -> Due { var copy = self; copy.minutes = minutes; return copy }
}

private extension Idea { var title: String { body } }
