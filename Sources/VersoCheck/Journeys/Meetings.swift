import AppKit
@testable import VersoCore
@testable import VersoUI

/// Stands in for Wispr Flow, with a database like the one it keeps.
@MainActor
final class PretendWispr {
    private let db: Database
    init(for controller: Controller) throws {
        let folder = controller.engine.checker.wispr
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        db = try Database(path: folder.appending(path: "flow.sqlite").path)
        try db.execute("CREATE TABLE IF NOT EXISTS Meetings (id TEXT, title TEXT, createdAt DATETIME, isDeleted INT DEFAULT 0, summary TEXT, summaryReady INT DEFAULT 1, recordedMs INT, shareSlug TEXT, speakerMap TEXT)")
    }

    func meet(_ id: String, _ title: String, ago minutes: Double, _ notes: String) throws {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), .gmt, "yyyy-MM-dd HH:mm:ss.SSS '+00:00'")
        let speakers = #"{"people":{"a":{"name":"You","origin":"self"},"b":{"name":"Ada Lovelace","origin":"platform"}},"assignments":{"0":{"mic":"a"},"1":{"dom":"b"}}}"#
        try db.run("INSERT INTO Meetings (id, title, createdAt, summary, recordedMs, shareSlug, speakerMap) VALUES (?, ?, ?, ?, 1680000, 'abcdefgh123', ?)",
                   id, title, format.string(from: .now.addingTimeInterval(-minutes * 60)), notes, speakers)
    }

    static let steps = ["Test the quiz page on a slow phone", "Send the numbers to Ada Lovelace", "Prepare the rollout list", "Book a room for Monday"]
    static let planning = """
        The release moves to Monday, so the quiz page gets one more round of testing. Ada takes over the rollout list.

        ### Release
        - Monday at ten, behind a flag

        ### Next steps
        - (<@speaker:0>) Test the quiz page on a slow phone
        - (<@speaker:0>) Send the numbers to <@speaker:1>
        - (<@speaker:1>) Prepare the rollout list
        - (<@speaker:2>) Book a room for Monday
        """
}

extension Drive {
    static func meetings() async throws {
        let controller = try await makeController(demo: false), store = controller.store, model = controller.model, home = store.home
        controller.prefs.usesBubble = true
        controller.prefs.wrapsUp = false
        controller.start()
        await pause(300)
        controller.notes.forEach(controller.dismiss)

        // Without Wispr Flow
        expect(!model.watchKinds.contains(.wispr) && model.watchKinds.count == WatchDraft.Kind.allCases.count - 1, "what isn’t on this Mac isn’t offered")
        await controller.connectWispr()
        expect(controller.notes.first?.title == "I can’t find Wispr Flow" && store.watches.isEmpty, "and can’t be connected")
        controller.notes.forEach(controller.dismiss)

        // Connected the way a script does it
        let wispr = try PretendWispr(for: controller)
        try wispr.meet("old", "Retro", ago: 5000, "Nothing to do.")
        try wispr.meet("a", "Planning", ago: 40, PretendWispr.planning)
        expect(model.watchKinds.contains(.wispr), "with it, it is")
        try Inbox.drop(InboxEvent(type: .connect, title: "wispr"), into: home.inbox)
        await eventually("a script can connect it") { store.watches.first?.source == .wispr }
        expect(store.watches.first.map { $0.every == 120 && !$0.paused && $0.name == "Wispr Flow" } == true && controller.notes.first?.title == "Wispr Flow is connected", "it is on the watchlist, and Verso says so", "\(controller.notes.map(\.title))")
        await controller.connectWispr()
        expect(store.watches.count == 1, "and never there twice")
        await eventually("the latest meeting comes right after that") { store.alerts.count == 1 }
        await pause(3000)
        expect(store.alerts.count == 1 && store.alerts[0].title == "Notes are ready: Planning", "and only that one", "\(store.alerts.map(\.title))")
        guard let alert = store.alerts.first else { return }
        controller.notes.filter { $0.alerts.isEmpty }.forEach(controller.dismiss)
        await pause()

        // Said out loud
        guard let bubble = controller.bubble, bubble.isVisible, let note = controller.notes.first else { return expect(false, "Verso says it", "\(controller.notes.map(\.title))") }
        let hands = Hands(window: bubble)
        expect(note.alerts == [alert.id] && note.lasts == nil && note.choices.map(\.title) == ["Add my 2 to-dos", "Open", "Details"], "with what there is to do", "\(note.choices.map(\.title))")
        expect(note.details.prefix(2).map(\.value) == ["Test the quiz page on a slow phone", "Send the numbers to Ada Lovelace"], "and one’s own to-dos", "\(note.details)")
        let buttons = note.choices.compactMap { hands.find($0.title, role: "AXButton")?.frame }
        expect(buttons.count == 3 && Set(buttons.map { $0.midY.rounded() }).count == 1, "all three choices fit on one line", "\(buttons)")
        let cross = hands.find("Dismiss", role: "AXButton")?.frame ?? .zero
        expect(cross.size == CGSize(width: 24, height: 24), "the little cross is easy to hit", "\(cross)")
        // A full disk
        try store.db.run("PRAGMA query_only = 1")
        await hands.click("Add my 2 to-dos")
        await pause()
        expect(store.issues.isEmpty && controller.notes.contains { $0.id == note.id }, "what could not be saved stays on offer")
        try store.db.run("PRAGMA query_only = 0")
        store.problem = nil
        controller.notes.filter { $0.alerts.isEmpty }.forEach(controller.dismiss)
        await pause()
        await hands.click("Add my 2 to-dos")
        await eventually("both are on the board") { store.issues.map(\.title) == ["Test the quiz page on a slow phone", "Send the numbers to Ada Lovelace"] }
        expect(store.issues.allSatisfy { $0.labels == ["meeting"] && $0.details.contains("“Planning”") } && !controller.notes.contains { $0.id == note.id } && store.alerts[0].seen, "with where they come from, and that is settled")
        expect(controller.notes.first?.title == "They’re on your board", "it says so", "\(controller.notes.map(\.title))")
        await pause()
        await hands.click("Undo")
        await eventually("Undo takes them back") { store.issues.isEmpty && store.alerts[0].todos.allSatisfy { $0.task == nil } }
        await pause()

        // On the list
        controller.showPanel(.watch)
        model.watchPage = .alerts
        await pause(500)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let list = Hands(window: panel)
        await eventually("everybody’s to-dos are listed") { PretendWispr.steps.allSatisfy { step in list.things().contains { ($0.label + $0.value).contains(step) } } }
        expect(await list.sees("Open in Wispr Flow"), "with a way to the notes")
        await list.click("Add “Book a room for Monday” to your tasks", role: "AXButton")
        await eventually("a single one can be picked") { store.issues.map(\.title) == ["Book a room for Monday"] }
        expect(await list.sees("On your board"), "and is ticked off there")
        await list.click("Add my 2 to-dos", role: "AXButton")
        await eventually("and one’s own together") { store.issues.count == 3 && alertTasks(store) == 3 }
        expect(model.addTasks(from: store.alerts[0], [0, 1, 3]) == [], "nothing is ever added twice")
        expect(model.toast?.text == "2 tasks added to \(model.project?.name ?? "")", "what was added is said", model.toast?.text ?? "nothing")
        model.show(.tasks)
        store.problem = "Couldn’t save"
        await pause(100)
        expect(model.toast?.undo != nil, "Undo lasts through errors and page changes")
        store.problem = nil
        model.show(.watch)
        model.undo()
        expect(store.issues.map(\.title) == ["Book a room for Monday"] && alertTasks(store) == 1, "Undo only takes back the last")
        controller.closePanel()
        await pause(400)

        // Still in a bubble, but dealt with in the list in the meantime
        try wispr.meet("b", "Handover", ago: 20, "Short.\n### Next steps\n- (<@speaker:0>) Water the plants")
        controller.engine.checkNow(store.watches[0].id)
        await eventually("the next meeting") { store.alerts.first?.title == "Notes are ready: Handover" && controller.notes.contains { $0.title.contains("Handover") } }
        await pause()
        expect(controller.notes.first?.choices.first?.title == "Add my to-do", "one is one", "\(controller.notes.first?.choices.map(\.title) ?? [])")
        model.addTasks(from: store.alerts[0], [0])
        let count = store.issues.count
        await hands.click("Add my to-do")
        await eventually("the bubble goes") { controller.notes.allSatisfy { !$0.title.contains("Handover") } }
        expect(store.issues.count == count, "and nothing is there twice")

        // Nothing for the user, or not clear for whom
        try wispr.meet("c", "Standup", ago: 10, "All good.")
        controller.engine.checkNow(store.watches[0].id)
        await eventually("a meeting without to-dos") { controller.notes.contains { $0.title.contains("Standup") } }
        expect(controller.notes.first { $0.title.contains("Standup") }.map { $0.lasts != nil && $0.choices.map(\.title) == ["Open", "Details"] } == true, "leaves by itself")
        controller.notes.forEach(controller.dismiss)
        try wispr.meet("d", "Workshop", ago: 5, "Long.\n### Next steps\n- (<@speaker:5>) Tidy up\n- (<@speaker:1>) Lock the door")
        controller.engine.checkNow(store.watches[0].id)
        await eventually("one with an unknown voice") { controller.notes.contains { $0.title.contains("Workshop") } }
        await pause()
        expect(controller.notes.first.map { $0.choices.map(\.title) == ["Pick to-dos", "Open"] && $0.details.first?.value == "1, but it isn’t clear for whom" } == true, "asks to have a look", "\(controller.notes.first?.details ?? [])")
        await hands.click("Pick to-dos")
        await eventually("which opens the list") { controller.panel?.isOpen == true && model.tab == .watch && model.watchPage == .alerts }

        // In the form
        model.edit(WatchDraft(kind: .wispr))
        await pause()
        expect(model.editingWatch?.missing == nil, "there is nothing to fill in")
        await list.click("Test", role: "AXButton")
        expect(await list.sees("5 this week"), "and Test shows what it finds")
        model.editingWatch = nil
        expect(Filter<WatchGroup>.groups(in: store.watches + [Watch(id: 99, name: "x", source: .site(url: "x"), rule: .outage)], now: .now, calendar: .current).contains { $0.group == .meetings }, "meetings are a classification of their own")

        // Where links may lead
        let good = ["wispr-flow://open/notetaker/shared/abc", "https://example.com/x", "file:///tmp/x"], bad = ["wispr-flow://actions/recording/notetaker/start", "wispr-flow://start-hands-free", "javascript://x", "x-apple.systempreferences://x", "ssh://host", ""]
        expect(good.allSatisfy { AppModel.destination($0)?.absoluteString == $0 } && bad.allSatisfy { AppModel.destination($0) == nil }, "a link leads to a page, a file or a meeting, and nowhere else", "\(bad.compactMap(AppModel.destination))")
        expect(good.compactMap(AppModel.destination).map(AppModel.invitation) == ["Open in Wispr Flow", "Open example.com", "Show in Finder"], "and says where")
        finish(controller)
    }

    private static func alertTasks(_ store: Store) -> Int { store.alerts.last?.todos.count { $0.task != nil } ?? 0 }
}
