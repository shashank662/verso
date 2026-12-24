import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Demo {
    /// A small team for the made-up tasks. Nobody of them exists.
    static func staff(_ store: Store) {
        for (key, person) in [("ME-1", "Anna Berg"), ("ME-3", "Ben Okafor"), ("ME-4", "Priya Raman"), ("ME-5", "Anna Berg"), ("ME-6", "Ben Okafor"), ("ME-7", "Anna Berg")] {
            guard var issue = store.issues.first(where: { $0.key == key }) else { continue }
            issue.person = person
            store.updateIssue(issue)
        }
    }
}

private extension Hands.Thing {
    /// What VoiceOver says. Text has it as its value, and everything else as its label.
    var words: String { value.isEmpty ? label : value }
}

extension Drive {
    /// Tasks that have a person, for those who lead a team.
    static func people() async throws {
        let (controller, hands) = try await open(.tasks)
        let store = controller.store, model = controller.model, project = store.projects[0].id, columns = store.columns(of: project)
        controller.prefs.wrapsUp = false
        /// Whatever on this page has to do with somebody being on a task.
        func traces() -> [String] { hands.things().map(\.words).filter { text in ["Anna Berg", "Ben Okafor", "@Anna", "Person:"].contains { text.contains($0) } } }
        func task(_ title: String) -> VersoCore.Issue? { store.issues.first { $0.title == title } }
        /// Into the field above the board, once it is ready.
        func write(_ text: String) async { _ = await hands.ready(with: ""); await hands.type(text) }
        func flip() async {
            model.showsSettings = true
            await pause(250)
            await hands.click("Tasks have a person", role: "AXCheckBox")
            await pause(150)
        }

        // Off to begin with, whatever is stored
        expect(!model.hasPeople && !store.hasPeople, "it is off until somebody asks for it")
        await write("Fix the login @anna !high")
        await pause(200)
        let seesPriority = await hands.sees("High")
        expect(seesPriority && traces().isEmpty, "an @ is only an @", "\(traces())")
        await hands.enter()
        await eventually("and stays in the title") { store.issues.first.map { $0.title == "Fix the login @anna" && $0.person.isEmpty && $0.priority == .high } ?? false }
        guard let docs = store.addIssue(title: "Write the docs", project: project, person: "Anna Berg"), let old = store.addIssue(title: "Write the old docs", project: project, person: "Anna Berg"),
              var edited = store.issue(docs) else { return expect(false, "tasks are added") }
        edited.person = "Ben Okafor"; store.updateIssue(edited); edited.person = "Anna Berg"; store.updateIssue(edited)
        store.finishIssue(old)
        await pause(250)
        expect(traces().isEmpty, "nothing shows on the board", "\(traces())")
        model.openIssue = docs
        await pause(450)
        let isOpen = await hands.sees("Notes and history")
        expect(isOpen && traces().isEmpty, "nor on a task", "\(traces())")
        model.openIssue = nil
        model.show(.done)
        await pause(300)
        let listsDone = await hands.sees("Write the old docs")
        expect(listsDone && traces().isEmpty, "nor in Done", "\(traces())")
        model.searchText = "berg"; model.isSearching = true
        await pause(250)
        expect(await hands.sees("Nothing found"), "and a search finds nobody")
        model.isSearching = false

        // On
        await flip()
        expect(model.hasPeople && store.hasPeople && Preferences(store: store).hasPeople, "a switch in Settings turns it on, for good")
        model.show(.tasks)
        await pause(300)
        expect(await hands.sees("Anna Berg"), "what was stored before is back")
        expect(!store.issues.contains { $0.title == "Fix the login @anna" && !$0.person.isEmpty }, "and nothing is read into what was typed before")

        // Typing
        await write("Fix the export @anna !high by friday")
        await pause(200)
        expect(await hands.sees("@Anna Berg"), "who was understood shows while typing")
        await hands.enter()
        await eventually("and is on it") { task("Fix the export").map { $0.person == "Anna Berg" && $0.priority == .high && $0.due != nil } ?? false }
        await write("Ask @\"Ben Okafor\" about the numbers")
        await hands.enter()
        await eventually("somebody new needs quotes once") { task("Ask Ben Okafor about the numbers")?.person == "Ben Okafor" }
        expect(await hands.click("Add a task to In progress"), "(a new card)")
        await pause(250)
        await write("Check the numbers @ben")
        await hands.enter()
        await eventually("in a column as well") { task("Check the numbers").map { $0.person == "Ben Okafor" && $0.columnID == columns[1].id } ?? false }
        await hands.escape()

        // The card: a chip in a place that was empty anyway
        for (title, labels, due) in [("A", [], nil), ("A card that has a title over quite a few lines, and then some more", ["work", "web"], Due(year: 2020, month: 1, day: 1)), ("Full line", [], Due(year: 2027, month: 11, day: 23, minutes: 1010))] as [(String, [String], Due?)] {
            store.addIssue(title: title, project: project, column: columns[2].id, kind: .bug, priority: .urgent, labels: labels, due: due, person: "Wilhelmina Montgomery")
        }
        func cards() -> [String: CGSize] { Dictionary(hands.things().filter { $0.label.hasPrefix("ME-") && $0.label.contains(", ") }.map { ($0.label, $0.frame.size) }) { a, _ in a } }
        await pause(350)
        let with = cards(), chips = hands.things().filter { $0.words == "Wilhelmina Montgomery" }, ticks = hands.things().filter { $0.label.hasPrefix("Mark ME-") }
        expect(chips.count == 3 && chips.allSatisfy { $0.frame.width <= 18.5 && $0.frame.height <= 18.5 }, "a small chip, with the whole name for VoiceOver", "\(chips.map(\.frame))")
        expect(!chips.contains { chip in ticks.contains { $0.frame.insetBy(dx: 4, dy: 4).intersects(chip.frame) } }, "that does not cover the tick")
        controller.prefs.hasPeople = false
        await pause(350)
        expect(cards() == with && with.count >= 6, "a card is as large as without it", "\(with)\n        \(cards())")
        controller.prefs.hasPeople = true
        for issue in store.issues where issue.person == "Wilhelmina Montgomery" { store.delete(.issue(issue.id)) }
        await pause(250)

        // The task itself
        let mine = Set(store.issues.filter { $0.person == "Anna Berg" && $0.completedAt == nil }.map(\.id))
        await hands.click("Anna Berg", role: "AXStaticText")
        await eventually("a click on the chip opens the task") { model.openIssue.map(mine.contains) ?? false }
        model.openIssue = docs
        await pause(450)
        expect(await hands.sees("Person: Anna Berg"), "a task says who is on it")
        expect(hands.things().contains { $0.words == "Person: Ben Okafor → Anna Berg" }, "and who was")
        model.assign("Ben Okafor", to: docs)
        expect(await hands.sees("Person: Ben Okafor"), "somebody else can take over")
        await hands.click("Undo")
        await eventually("which can be undone") { store.issue(docs)?.person == "Anna Berg" }
        model.assign("", to: docs)
        expect(await hands.sees("Person: nobody"), "and nobody has to be on it")
        model.undo()
        expect(store.issue(docs)?.person == "Anna Berg", "(undone)")
        // A menu or a popover would be seen on this screen, so the field is tried in a window of its own.
        let window = FloatingPanel(size: CGSize(width: 220, height: 54)), field = Hands(window: window)
        window.fill(with: NSHostingView(rootView: NewPerson { if model.assign(named: $0, to: docs) { window.orderOut(nil) } }), corner: 8)
        window.setFrameOrigin(CGPoint(x: 200, y: 200)); window.orderFrontRegardless()
        expect(await field.ready(with: ""), "somebody new has a field that takes the keyboard")
        await field.type("  ")
        await field.enter()
        expect(window.isVisible && store.issue(docs)?.person == "Anna Berg", "no name is nobody new")
        try store.db.run("PRAGMA query_only = 1")
        await field.type("priya raman")
        await field.enter()
        expect(window.isVisible && (window.firstResponder as? NSTextView)?.string == "priya raman" && store.issue(docs)?.person == "Anna Berg" && store.problem != nil, "what could not be saved stays there")
        try store.db.run("PRAGMA query_only = 0")
        store.problem = nil
        await field.enter()
        await eventually("and is saved as soon as that works") { store.issue(docs)?.person == "Priya Raman" && !window.isVisible }
        expect(model.assign(named: "ANNA BERG", to: docs) && store.issue(docs)?.person == "Anna Berg", "somebody known does not become two people")
        expect(model.assign(named: "Anna Bèrg", to: docs) && task("Fix the export")?.person == "Anna Bèrg" && store.history().first?.person == "Anna Bèrg", "correcting a name corrects it everywhere")
        model.undo()
        expect(task("Fix the export")?.person == "Anna Berg" && store.people == ["Anna Berg", "Ben Okafor"], "and back again", "\(store.people)")
        model.openIssue = nil
        await pause(400)

        // Narrowing the board
        expect(await hands.click("Anna Berg, 2", role: "AXButton"), "whoever has something to do is offered above the board")
        await eventually("and narrows it to that") { model.issueFilter.person == "Anna Berg" && hands.find("Ask Ben Okafor") == nil }
        model.focusRequest += 1
        await write("Water the plants")
        await hands.enter()
        await eventually("what is added there is for the same person") { task("Water the plants")?.person == "Anna Berg" && model.issueFilter.person == "Anna Berg" }
        await write("Feed the cat @ben")
        await hands.enter()
        await eventually("unless it says somebody else, and then it is not hidden") { task("Feed the cat")?.person == "Ben Okafor" && !model.issueFilter.isActive }
        model.issueFilter.person = "Anna Berg"
        controller.closePanel()
        await pause(200)
        controller.toggleCapture()
        await pause(350)
        guard let capture = controller.capture.map(Hands.init) else { return expect(false, "capture opens") }
        model.captureKind = .task
        await capture.type("Buy stamps")
        await capture.enter()
        await eventually("from anywhere else, nobody gets something without being told") { task("Buy stamps").map(\.person.isEmpty) ?? false }
        controller.toggleCapture()
        await pause(350)
        model.captureKind = .task
        await capture.type("Send the letter @ben")
        await pause(150)
        expect(await capture.sees("@Ben Okafor"), "it is understood there too")
        await capture.enter()
        await eventually("and saved") { task("Send the letter")?.person == "Ben Okafor" }
        controller.showPanel(.tasks)
        await pause(350)

        // Ticking off
        guard let export = task("Fix the export") else { return expect(false, "(the task is there)") }
        await hands.click("Mark \(export.key) as done")
        await eventually("a finished task still knows who had it") { store.history().first.map { $0.title == "Fix the export" && $0.person == "Anna Berg" } ?? false }
        model.show(.done)
        await pause(300)
        expect(await hands.sees("@Anna Berg"), "and Done says so")
        model.undo()
        expect(store.issue(export.id) == export && store.history().count == 1, "undo brings back both")

        // Searching
        await hands.key("f", code: 3, .command)
        await pause(250)
        await hands.type("anna")
        await pause(350)
        let found = hands.things().map(\.words)
        // The last one is finished. It is number 1 in the history, as the first task is on the board, and one of the two once left an empty row.
        let missing = ["Fix the login @anna", "Write the docs", "Fix the export", "Water the plants", "Write the old docs"].filter { title in !found.contains { $0.hasPrefix(title) } }
        expect(missing.isEmpty && store.history().first?.id == store.issues.first { $0.title == "Fix the login @anna" }?.id, "a search for somebody lists all they have and had", "\(missing) is missing")
        await hands.click("Water the plants")
        await eventually("and leads there") { model.tab == .tasks && model.openIssue == task("Water the plants")?.id }
        model.openIssue = nil

        // From a script and from a meeting
        try Inbox.drop(InboxEvent(type: .task, title: "@ben bug: the page is blank"), into: store.home.inbox)
        await eventually("a script can name somebody") { task("The page is blank").map { $0.person == "Ben Okafor" && $0.kind == .bug } ?? false }
        let todos = [Todo("Tidy up", whose: .mine, who: "You"), Todo("Lock the door", whose: .others, who: "Ben"), Todo("Switch off the light", whose: .unclear, who: "Speaker 2")]
        if let watch = store.addWatch(name: "Meetings", source: .hook(key: "m"), rule: .everything), let alert = store.record(watch, state: WatchState(), draft: AlertDraft(title: "Notes are ready: Weekly", body: "", todos: todos)) {
            model.addTasks(from: alert, [0, 1, 2])
            expect(["Tidy up", "Lock the door", "Switch off the light"].map { task($0)?.person } == ["", "Ben Okafor", ""], "of what a meeting leaves to do, only what is for somebody else has a person")
            model.undo()
            expect(task("Lock the door") == nil, "(undone)")
        }

        // In the smallest window, a line that needs two rows, and so does what was understood of it
        func height(_ size: CGSize) async -> CGFloat {
            controller.closePanel()
            controller.prefs.panelSizes[AppModel.Tab.tasks.rawValue] = size
            controller.showPanel(.tasks)
            _ = await hands.ready()
            await pause(500)
            return hands.things().first { $0.value.hasPrefix("Look at the export") }?.frame.height ?? 0
        }
        model.show(.tasks)
        for label in ["one", "two", "three", "four"] { store.addIssue(title: "Some task", project: project, labels: [label]) }
        model.issueDraft = "Look at the export once more @ben !high #numbers by friday"
        let roomy = await height(CGSize(width: 440, height: 700)), tight = await height(CGSize(width: 440, height: 380))
        expect(roomy > 30 && tight == roomy, "what is being typed is never cut off", "\(tight) instead of \(roomy)")
        model.issueDraft = ""

        // Off again
        model.issueFilter.person = "Ben Okafor"
        await flip()
        expect(!model.hasPeople && model.issueFilter == Filter(), "switched off, the board is not narrowed by what nobody can see")
        model.show(.tasks)
        await pause(300)
        let mentions = traces().filter { !$0.contains("Ask Ben Okafor") }
        expect(mentions.isEmpty, "and nothing shows any more", "\(mentions)")
        model.addIssue(model.parser.issue("Paint the shed @anna"))
        expect(task("Paint the shed @anna")?.person == "", "an @ is only an @ again")
        expect(store.issue(docs)?.person == "Anna Berg", "what was stored stays")
        model.hasPeople = true
        await pause(300)
        expect(await hands.sees("Anna Berg"), "and comes back with the switch")
        expect(store.problem == nil, "nothing went wrong on the way", store.problem ?? "")
        finish(controller)
    }
}
