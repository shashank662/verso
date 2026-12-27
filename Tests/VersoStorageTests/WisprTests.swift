import Foundation
import Testing
@testable import VersoCore

/// Stands in for Wispr Flow: the same kind of database, held open by an app that writes to it whenever it likes.
private final class PretendWispr {
    let folder: URL
    var db: Database?
    static let columns = """
        id VARCHAR(36) PRIMARY KEY, title VARCHAR(255), createdAt DATETIME, isDeleted TINYINT(1) DEFAULT 0, summary TEXT, summaryReady TINYINT(1) DEFAULT 0,
        recordedMs INTEGER, shareSlug TEXT, speakerMap TEXT, identityContacts TEXT, isTourDemo TINYINT(1)
        """

    init(_ folder: URL, columns: String = PretendWispr.columns) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        db = try Database(path: folder.appending(path: "flow.sqlite").path)
        try db!.execute("CREATE TABLE Meetings (\(columns))")
    }

    static func stamp(_ date: Date) -> String {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), .gmt, "yyyy-MM-dd HH:mm:ss.SSS '+00:00'")
        return format.string(from: date)
    }

    func meet(_ id: String, _ title: String = "Weekly", ago: Double, notes: String = "It went well.", isReady: Bool = true, speakers: String? = nil, contacts: String? = nil, slug: String? = "abcDEF_123-xyz") throws {
        try db!.run("INSERT INTO Meetings (id, title, createdAt, summary, summaryReady, recordedMs, shareSlug, speakerMap, identityContacts) VALUES (?, ?, ?, ?, ?, 2100000, ?, ?, ?)",
                    id, title, Self.stamp(.now.addingTimeInterval(-ago)), notes, isReady, slug, speakers, contacts)
    }
    var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }

    /// The SQLite in Wispr Flow removes its two helper files when it closes. The one that comes with macOS keeps them.
    func quit() throws {
        _ = try db!.first("PRAGMA wal_checkpoint(TRUNCATE)") { $0.int(0) }
        db!.close()
        for name in files where name != "flow.sqlite" { try FileManager.default.removeItem(at: folder.appending(path: name)) }
    }
}

private let hour = 3600.0

@MainActor @Suite("Wispr Flow")
final class WisprTests: HomeTest {
    private var folder: URL { home.root.appending(path: "Wispr Flow", directoryHint: .isDirectory) }

    /// Checks the way the watchlist does, and keeps what the watch remembers.
    @MainActor private struct Watcher {
        let folder: URL
        var watch = Watch(id: 1, name: "Wispr Flow", source: .wispr, rule: .everything, every: 120)
        var last: CheckResult = .offline
        var delay = 0.0
        init(_ folder: URL) { self.folder = folder }

        mutating func look(at now: Date = .now) async -> AlertDraft? {
            last = await Checker(wispr: folder).check(.wispr, etag: watch.state.value == nil ? nil : watch.state.etag, known: watch.state)
            let (state, alert) = WatchJudge.judge(watch, last, now: now)
            watch.state = state
            delay = WatchJudge.delay(after: last, for: watch, state: state)
            return alert
        }
    }

    // MARK: When

    @Test func everyMeetingIsToldOnceWhenItsNotesAreReady() async throws {
        let wispr = try PretendWispr(folder)
        for (i, days) in [6.0, 5, 4].enumerated() { try wispr.meet("old\(i)", "Old \(i)", ago: days * 24 * hour) }
        try wispr.meet("latest", "Planning", ago: 3 * hour)
        try wispr.meet("running", "Retro", ago: 0.2 * hour, isReady: false)
        var watcher = Watcher(folder)
        #expect(await watcher.look() == nil && watcher.delay == 2, "the first look learns what is there, and is followed by another one right away")
        #expect(await watcher.look()?.title == "Notes are ready: Planning", "which tells the latest, so it is plain to see that it works")
        #expect(watcher.delay == 120 && watcher.watch.state.value == "4 this week")
        #expect(await watcher.look() == nil)
        #expect(watcher.last == .same, "nothing was written, so nothing is read")
        // The notes of the last one take a while
        try wispr.db!.run("UPDATE Meetings SET summaryReady = 1 WHERE id = 'running'")
        #expect(await watcher.look()?.title == "Notes are ready: Retro")
        // Written anew, renamed, deleted and back: still the same meeting
        try wispr.db!.run("UPDATE Meetings SET summary = 'Better notes', title = 'Retrospective' WHERE id = 'running'")
        #expect(await watcher.look() == nil)
        try wispr.db!.run("UPDATE Meetings SET isDeleted = 1 WHERE id = 'running'")
        #expect(await watcher.look() == nil && watcher.watch.state.value == "4 this week")
        try wispr.db!.run("UPDATE Meetings SET isDeleted = 0 WHERE id = 'running'")
        #expect(await watcher.look() == nil)
        #expect(watcher.watch.state.failures == 0 && watcher.watch.state.problem == nil)
    }

    @Test func severalAtOnceComeOneAfterTheOther() async throws {
        let wispr = try PretendWispr(folder)
        var watcher = Watcher(folder)
        #expect(await watcher.look() == nil && watcher.watch.state.value == "No meetings lately")
        for (i, title) in ["One", "Two", "Three"].enumerated() { try wispr.meet("m\(i)", title, ago: Double(9 - i) * hour) }
        try wispr.meet("ancient", "From another Mac", ago: 30 * 24 * hour)
        try wispr.db!.execute("INSERT INTO Meetings (id, title, createdAt, summary, summaryReady, isTourDemo) SELECT 'tour', 'Tour', createdAt, 'x', 1, 1 FROM Meetings WHERE id = 'm2'")
        var told: [String] = []
        for _ in 0..<5 { if let alert = await watcher.look() { told.append(alert.title) }; if told.count < 3 { #expect(watcher.delay == 2) } }
        #expect(told == ["Notes are ready: One", "Notes are ready: Two", "Notes are ready: Three"], "in the order they took place, and nothing from long ago")
        #expect(watcher.last == .same)
    }

    @Test func anOldLatestMeetingIsNoNews() async throws {
        let wispr = try PretendWispr(folder)
        try wispr.meet("a", ago: 3 * 24 * hour)
        var watcher = Watcher(folder)
        for _ in 0..<3 { #expect(await watcher.look() == nil) }
        #expect(watcher.watch.state.value == "1 this week")
    }

    // MARK: Another app's database

    @Test func nothingIsEverWrittenThere() async throws {
        let wispr = try PretendWispr(folder)
        try wispr.meet("a", ago: hour)
        let path = folder.appending(path: "flow.sqlite").path, reader = try Database(reading: path)
        #expect(throws: DatabaseError.self) { try reader.run("DELETE FROM Meetings") }
        #expect(throws: DatabaseError.self) { try reader.execute("CREATE TABLE x (y)") }
        reader.close()
        #expect(throws: DatabaseError.self) { _ = try Database(reading: path + "-not-there") }
        #expect(!FileManager.default.fileExists(atPath: path + "-not-there"), "one that is missing is not created")
        // Closed: its helper files are gone, and they must not come back because of somebody who only reads
        var watcher = Watcher(folder)
        _ = await watcher.look(); _ = await watcher.look()
        try wispr.quit()
        #expect(wispr.files == ["flow.sqlite"])
        let before = try Data(contentsOf: URL(filePath: path))
        #expect(await watcher.look() == nil && watcher.last == .same && watcher.watch.state.problem == nil, "while it is closed there is nothing new, and that is no problem")
        var stranger = Watcher(folder)
        _ = await stranger.look()
        #expect(stranger.last == .unreadable("Wispr Flow has to be open for its notes to be read"))
        #expect(try wispr.files == ["flow.sqlite"] && Data(contentsOf: URL(filePath: path)) == before)
    }

    /// Wispr Flow writes while Verso reads, and the other way round. Neither waits for the other or sees half of anything.
    @Test func bothAtTheSameTime() async throws {
        let wispr = try PretendWispr(folder)
        try wispr.meet("a", "First", ago: hour)
        var watcher = Watcher(folder)
        _ = await watcher.look(); _ = await watcher.look()
        // In the middle of a change
        try wispr.db!.execute("BEGIN IMMEDIATE")
        try wispr.meet("b", "Second", ago: 0.5 * hour)
        #expect(await watcher.look() == nil && watcher.watch.state.problem == nil, "what isn’t finished isn’t seen")
        try wispr.db!.execute("COMMIT")
        #expect(await watcher.look()?.title == "Notes are ready: Second")
        // Verso is in the middle of reading
        let reader = try Database(reading: folder.appending(path: "flow.sqlite").path)
        try reader.execute("BEGIN"); _ = try reader.first("SELECT COUNT(*) FROM Meetings") { $0.int(0) }
        let start = ContinuousClock.now
        try wispr.meet("c", "Third", ago: 0.2 * hour)
        #expect(ContinuousClock.now - start < .milliseconds(400 * slowness), "writing doesn’t wait for a reader")
        try reader.execute("COMMIT"); reader.close()
        #expect(try wispr.db!.first("PRAGMA wal_checkpoint(TRUNCATE)") { $0.int(0) } == 0, "and nothing is held on to afterwards")
        #expect(await watcher.look()?.title == "Notes are ready: Third")
        // Many of each at once
        let file = folder.appending(path: "flow.sqlite").path
        let writer = Task.detached { let db = try Database(path: file); for i in 0..<150 { try db.run("INSERT INTO Meetings (id, title, createdAt, summary, summaryReady) VALUES (?, 'x', ?, 'y', 1)", "n\(i)", PretendWispr.stamp(.now)) } }
        for _ in 0..<60 { _ = await watcher.look(); #expect(watcher.watch.state.problem == nil) }
        try await writer.value
        #expect(try wispr.db!.first("SELECT COUNT(*) FROM Meetings") { $0.int(0) } == 153)
        #expect(try wispr.db!.first("PRAGMA integrity_check") { $0.text(0) } == "ok")
    }

    /// With any update it may look different. Then it says so, once, and never guesses.
    @Test func whenWisprChangesItsDatabase() async throws {
        let changed = CheckResult.unreadable("Wispr Flow keeps its notes differently since an update, so they can’t be read any more")
        func result(_ name: String, _ columns: String, _ fill: (PretendWispr) throws -> Void = { try $0.db!.run("INSERT INTO Meetings (id) VALUES ('a')") }) async throws -> CheckResult {
            let folder = home.root.appending(path: name), wispr = try PretendWispr(folder, columns: columns)
            try fill(wispr)
            var watcher = Watcher(folder)
            _ = await watcher.look()
            wispr.db!.close()
            return watcher.last
        }
        for gone in ["title", "createdAt", "isDeleted", "summary", "summaryReady"] {
            let columns = PretendWispr.columns.replacing("\(gone) ", with: "\(gone)New ")
            #expect(try await result("without-\(gone)", columns) == changed, "\(gone)")
        }
        #expect(try await result("dates", PretendWispr.columns) { try $0.db!.run("INSERT INTO Meetings (id, title, createdAt, summary, summaryReady) VALUES ('a', 'x', 1766473823782, 'y', 1)") } == changed, "another way to write dates")
        #expect(try await result("table", PretendWispr.columns) { try $0.db!.execute("ALTER TABLE Meetings RENAME TO Notes") } == changed)
        // What is only nice to have may be missing
        let spare = try PretendWispr(folder, columns: "id TEXT, title TEXT, createdAt DATETIME, isDeleted INT DEFAULT 0, summary TEXT, summaryReady INT")
        try spare.db!.run("INSERT INTO Meetings (id, title, createdAt, summary, summaryReady) VALUES ('a', 'Plain', ?, 'Text', 1)", PretendWispr.stamp(.now))
        var watcher = Watcher(folder)
        _ = await watcher.look()
        let alert = await watcher.look()
        #expect(alert?.title == "Notes are ready: Plain" && alert?.body == "Text" && alert?.link == "wispr-flow://open/notetaker")
        // Then an update comes
        try spare.db!.execute("ALTER TABLE Meetings RENAME COLUMN summary TO document")
        var said: [String] = []
        for _ in 0..<8 { if let alert = await watcher.look() { said.append(alert.title) }; #expect(watcher.last == changed) }
        #expect(said == ["Can’t check Wispr Flow"] && watcher.delay > 3000, "it says so once, and looks less and less often")
        try spare.db!.execute("ALTER TABLE Meetings RENAME COLUMN document TO summary")
        #expect(await watcher.look() == nil && watcher.watch.state.problem == nil, "and goes on if that changes back")
    }

    @Test func whenItCannotBeOpened() async throws {
        var watcher = Watcher(folder)
        #expect(await watcher.look() == nil && watcher.last == .unreadable("Wispr Flow isn’t on this Mac"))
        #expect(!Wispr.isInstalled(in: folder) && !FileManager.default.fileExists(atPath: folder.path))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "flow.sqlite")
        try Data("not a database, but long enough to look at".utf8).write(to: file)
        _ = await watcher.look()
        #expect(watcher.last == .unreadable("Wispr Flow’s notes can’t be read right now"))
        chmod(file.path, 0)
        _ = await watcher.look()
        chmod(file.path, 0o600)
        #expect(watcher.last == .unreadable("macOS doesn’t let Verso open Wispr Flow’s notes"))
        // Kept to itself by its owner, in the older way of working
        try FileManager.default.removeItem(at: file)
        let wispr = try PretendWispr(folder)
        try wispr.db!.execute("PRAGMA journal_mode = DELETE")
        try wispr.meet("a", "Locked", ago: hour)
        try wispr.db!.execute("BEGIN EXCLUSIVE")
        let files = wispr.files, start = ContinuousClock.now
        _ = await watcher.look()
        #expect(watcher.last == .unreadable("Wispr Flow’s notes can’t be read right now") && ContinuousClock.now - start < .seconds(20), "it gives up soon")
        try wispr.db!.execute("COMMIT")
        _ = await watcher.look()
        #expect(await watcher.look()?.title == "Notes are ready: Locked", "and has another go the next time")
        #expect(wispr.files.isSubset(of: files))
    }

    // MARK: What

    private static let speakers = #"{"people":{"voice-0-mic":{"name":"Sam Lee","contactId":"me-1","origin":"self","room":null},"voice-1-dom":{"name":"Ada Lovelace","contactId":null,"origin":"platform"},"voice-2-llm":{"name":"Speaker 2","contactId":null,"origin":"llm"},"contact-9":{"name":"Grace Hopper","contactId":"g-9","origin":"mention"}},"assignments":{"0":{"room":null,"user":null,"dom":null,"mic":"voice-0-mic","llm":null},"1":{"user":null,"dom":"voice-1-dom","mic":null,"llm":"voice-2-llm"},"2":{"user":null,"dom":null,"mic":null,"llm":"voice-2-llm"},"3":{"user":null,"dom":null,"mic":null,"llm":null}},"rooms":[]}"#
    private static let contacts = #"{"x":{"contact":{"id":"me-1","displayName":"Sam Lee","photoUrl":null,"isSelf":true},"requestedAt":1}}"#

    private func alert(_ notes: String, title: String = "Weekly", slug: String? = "abcDEF_123-xyz", speakers: String? = WisprTests.speakers) async throws -> AlertDraft {
        try? FileManager.default.removeItem(at: folder)
        let wispr = try PretendWispr(folder)
        // Who the user is, is only written into some meetings.
        try wispr.meet("other", "Other", ago: 40 * hour, contacts: Self.contacts)
        try wispr.meet("a", title, ago: hour, notes: notes, speakers: speakers, slug: slug)
        var watcher = Watcher(folder)
        _ = await watcher.look()
        return try #require(await watcher.look())
    }

    @Test func theNotesBecomeAnAlert() async throws {
        let notes = """
            The team agreed to ship on **Friday** with <@speaker:1> in charge.
            Everything else waits.

            ### Release
            - A point that is nobody's task
            - (<@speaker:0>) Not a task either, in this section

            ### Next steps
            - (<@speaker:0>) Send the `numbers` to <@speaker:1>
            - (<@person0:n=Ada%20Lovelace>) Ask <@speaker:0> and <@person1:c=g-9> about the [plan](https://example.com/plan)
            - (<@speaker:2>) Book a room
            - (<@speaker:3>) Write it up
            - (<@speaker:7>) Never heard of
            - (<@person0:n=Sam%20Lee>) By the full name
            - (<@person0:c=me-1>) By the contact
            - (Sam) By the first name
            - (Priya) Somebody else
            - Clean the fridge
              - with soap
            - (<@speaker:1>, <@speaker:0>) Together
            - [x] Done already
            - [ ] (<@speaker:0>) With a box
            -

            ### Afterwards
            - (<@speaker:0>) Not a task any more
            """
        let alert = try await alert(notes)
        #expect(alert.title == "Notes are ready: Weekly" && alert.level == .info)
        #expect(alert.body == "The team agreed to ship on Friday with Ada Lovelace in charge. Everything else waits.")
        #expect(alert.link == "wispr-flow://open/notetaker/shared/abcDEF_123-xyz")
        #expect(alert.details.count == 1 && alert.details[0].label == "Meeting" && alert.details[0].value.hasSuffix(", 35 min"))
        #expect(alert.todos == [
            Todo("Send the numbers to Ada Lovelace", whose: .mine, who: "You"),
            Todo("Ask you and Grace Hopper about the plan", whose: .others, who: "Ada Lovelace"),
            Todo("Book a room", whose: .unclear, who: "Speaker 2"),
            Todo("Write it up", whose: .unclear, who: "Speaker 3"),
            Todo("Never heard of", whose: .unclear, who: "Speaker 7"),
            Todo("By the full name", whose: .mine, who: "You"),
            Todo("By the contact", whose: .mine, who: "You"),
            Todo("By the first name", whose: .mine, who: "You"),
            Todo("Somebody else", whose: .others, who: "Priya"),
            Todo("Clean the fridge", whose: .unclear),
            Todo("Together", whose: .mine, who: "Ada Lovelace and You"),
            Todo("With a box", whose: .mine, who: "You"),
        ])
    }

    @Test func otherShapesOfNotes() async throws {
        #expect(try await alert("Just a sentence.").level == .good, "nothing to do, so it leaves by itself")
        #expect(try await alert("### Next steps\n- (<@speaker:1>) For somebody else").level == .good)
        #expect(try await alert("### Next steps\n- (<@speaker:3>) For whom?").level == .info)
        #expect(try await alert("### Topic\n- The first point\n- The second").body == "The first point", "without an introduction the first point has to do")
        #expect(try await alert("# Only\n## Headings").body == "")
        #expect(try await alert("x", title: "").title == "Your meeting notes are ready")
        #expect(try await alert("x", title: "Call with <@person0:n=Ada%20Lovelace>").title == "Notes are ready: Call with Ada Lovelace")
        for heading in ["## Action Items", "### Decisions and next steps", "# TO-DOS:", "### Follow-ups", "### Next step"] {
            #expect(try await alert("\(heading)\n* (Ada) One\n2. Two").todos.map(\.text) == ["One", "Two"], "\(heading)")
        }
        #expect(try await alert("### Nextsteps\n- One").todos.isEmpty)
        #expect(try await alert("### Next steps\r\n- (<@speaker:0>) With Windows line ends\r\n").todos == [Todo("With Windows line ends", whose: .mine, who: "You")])
        // Whatever is in there, it has to be taken as it is
        for odd in ["<@>", "<@speaker>", "<@speaker:>", "<@person0:n=%ZZ>", "<@person0:>", "((((", "(<@speaker:0>)", String(repeating: "(", count: 5000), "- ( ) x", "**"] {
            _ = try await alert("\(odd)\n### Next steps\n- \(odd) text\n- (\(odd)) text")
        }
        let long = try await alert(String(repeating: "word ", count: 3000) + "\n### Next steps\n" + (0..<90).map { "- (<@speaker:0>) \($0) " + String(repeating: "x", count: 900) }.joined(separator: "\n"))
        #expect(long.body.count <= 300 && long.todos.count == 40 && long.todos.allSatisfy { $0.text.count <= 400 })
        // A name for the link that could lead somewhere else
        for slug in [nil, "", "short", "../../settings/connectors", "a b c d e f g h", "abcdefgh?x=1", "abcdefgh/../../x"] { #expect(try await alert("x", slug: slug).link == "wispr-flow://open/notetaker", "\(slug ?? "none")") }
        for broken in [nil, "", "[]", "{", #"{"people":[],"assignments":3}"#, #"{"people":{"a":1},"assignments":{"0":{"user":"a"}}}"#] {
            #expect(try await alert("### Next steps\n- (<@speaker:0>) x", speakers: broken).todos == [Todo("x", whose: .unclear, who: "Speaker 0")], "\(broken ?? "none")")
        }
    }

    // MARK: On the board

    @Test func todosBecomeTasksOnce() throws {
        let store = try openStore(), project = store.projects[0].id
        let id = try #require(store.addWatch(name: "Wispr Flow", source: .wispr, rule: .everything, every: 120))
        let long = String(repeating: "word ", count: 60).trimmingCharacters(in: .whitespaces)
        let todos = [Todo("One", whose: .mine, who: "You"), Todo("Two", whose: .others, who: "Ada"), Todo(long, whose: .unclear), Todo("Four", whose: .mine, who: "You")]
        let alert = try #require(store.record(id, state: WatchState(), draft: AlertDraft(title: "Notes are ready: Weekly", body: "", todos: todos), now: thisSecond))
        #expect(alert.todos == todos)
        let first = try #require(store.addTasks(from: alert.id, [3, 0], project: project, labels: ["meeting"]))
        #expect(first.count == 2 && store.issues.prefix(2).map(\.title) == ["One", "Four"], "in the order of the notes")
        #expect(store.issues[0].labels == ["meeting"] && store.issues[0].details.hasPrefix("From “Weekly”, ") && store.issues[0].details.hasSuffix("."))
        #expect(store.alerts[0].todos.map(\.task) == [first[0], nil, nil, first[1]])
        #expect(store.addTasks(from: alert.id, [0, 3, 3, 9, -1], project: project) == [], "never twice, and never one that isn’t there")
        let rest = try #require(store.addTasks(from: alert.id, [0, 1, 2, 3], project: project))
        #expect(rest.count == 2 && store.issues.count == 4)
        #expect(store.issues.first { $0.title == "Two" }?.details.hasPrefix("For Ada.\n\nFrom “Weekly”") == true)
        #expect(store.issues.first { $0.title.hasSuffix("…") }.map { $0.title.count <= 160 && $0.details.hasPrefix(long) } == true, "a long one is kept in full")
        try expectScreenMatchesDisk(store)
        store.takeBack(first, from: alert.id)
        #expect(store.issues.count == 2 && store.alerts[0].todos.map { $0.task != nil } == [false, true, true, false])
        #expect(store.addTasks(from: alert.id, [0], project: project)?.count == 1, "after Undo it can be added again")
        try expectScreenMatchesDisk(store)
        // All or nothing
        try store.db.execute("PRAGMA query_only = ON")
        #expect(store.addTasks(from: alert.id, [3], project: project) == nil && store.problem != nil)
        try store.db.execute("PRAGMA query_only = OFF")
        #expect(store.alerts[0].todos[3].task == nil && store.issues.count == 3)
        store.clearAlerts()
        #expect(store.addTasks(from: alert.id, [3], project: project) == nil, "an alert that is gone has nothing to add")
        store.takeBack(rest, from: alert.id)
        #expect(store.issues.count == 1, "but Undo still works")
        try expectScreenMatchesDisk(store)
    }

    /// The whole way: from a meeting to the alert, with nothing but the watchlist running.
    @Test func theWatchlistNotices() async throws {
        let wispr = try PretendWispr(folder), store = try openStore(), said = Collector<[String]>()
        try wispr.meet("a", "Planning", ago: hour, notes: "x\n### Next steps\n- (<@speaker:0>) Do it", speakers: Self.speakers)
        let engine = WatchEngine(store: store, checker: Checker(wispr: folder), secrets: MemorySecrets())
        engine.announce = { said.add($0.map(\.title)) }
        defer { engine.stop() }
        #expect(store.addWatch(name: "Wispr Flow", source: .wispr, rule: .everything, every: 120) != nil)
        engine.start()
        await eventually("the latest meeting: \(said.all)") { said.all == [["Notes are ready: Planning"]] }
        #expect(store.alerts.count == 1 && store.alerts[0].todos == [Todo("Do it", whose: .mine, who: "You")] && store.watches[0].state.problem == nil)
        #expect(try Database(path: home.database.path).first("SELECT source FROM watches") { $0.text(0) } == #"{"wispr":{}}"#)
    }
}
