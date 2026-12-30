import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Store: ideas, labels, settings, search")
final class StoreTests: HomeTest {
    @Test func aFreshStartHasOneProjectWithItsColumns() throws {
        let store = try openStore()
        #expect(store.recoveryNote == nil)
        #expect(store.projects.map(\.key) == ["ME"])
        #expect(store.columns.map(\.name) == ["To do", "In progress", "In review", "Done"])
        #expect(store.columns.map(\.isDone) == [false, false, false, true])
        #expect(try openStore().projects.count == 1, "opening again must not add another")
    }

    @Test func onlyTheOwnerCanReadTheFolder() throws {
        for folder in [home.root, home.voice, home.icon, home.inbox, home.backups] {
            let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
            #expect(mode == 0o700)
        }
    }

    /// Somebody keeps their characters on another disk, and the disk isn’t there.
    @Test func opensWithoutThePlaceForCharacters() throws {
        let files = FileManager.default, link = home.root.appending(path: "Characters", directoryHint: .notDirectory).path, disk = home.root.appending(path: "disk")
        _ = try openStore()
        try files.removeItem(atPath: link)
        try files.createSymbolicLink(atPath: link, withDestinationPath: disk.path)
        #expect(try openStore().problem == nil)
        // Back again, it is theirs, with whatever rights it has.
        try files.createDirectory(at: disk, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        #expect(try openStore().problem == nil)
        #expect(try files.attributesOfItem(atPath: disk.path)[.posixPermissions] as? Int == 0o755)
    }

    // MARK: Ideas

    @Test func ideas() throws {
        let store = try openStore()
        #expect(store.addIdea("") == nil)
        #expect(store.addIdea(" \n\t ") == nil)
        let plain = try #require(store.addIdea("  buy 🌱 \"seeds\"\n", labels: ["Garden", "garden", "To Do"], now: thisSecond))
        let odd = try #require(store.addIdea("nul\u{0}inside", now: thisSecond + 1))
        #expect(store.ideas.map(\.id) == [odd, plain], "newest first")
        #expect(store.ideas[1].body == "buy 🌱 \"seeds\"")
        #expect(store.ideas[1].labels == ["garden", "to-do"])
        #expect(store.ideas[1].createdAt == thisSecond)
        #expect(Array(store.ideas[0].body.utf8) == Array("nul\u{0}inside".utf8))

        store.setPinned(plain, true)
        #expect(store.ideas.map(\.id) == [plain, odd], "pinned ones first")
        store.editIdea(plain, body: " changed ")
        store.setIdeaLabels(plain, ["New"])
        #expect(store.ideas[0].body == "changed")
        #expect(store.ideas[0].labels == ["new"])

        store.delete(.idea(plain))
        #expect(store.ideas.map(\.id) == [odd])
        store.restore(.idea(plain))
        #expect(store.ideas.map(\.id) == [plain, odd])
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func longTextStaysOutOfIdeasButARecordingKeepsEveryWord() throws {
        let store = try openStore(), text = String(repeating: "字", count: 50_000)
        let id = try #require(store.addIdea(text))
        let long = text + "!"
        #expect(store.addIdea(long) == nil)
        #expect(store.problem?.contains("too long") == true)
        #expect(!store.editIdea(id, body: long))
        #expect(store.ideas.map(\.body) == [text])
        #expect(store.addIssue(title: long, project: store.projects[0].id) == nil)
        #expect(store.addReminder(title: long) == nil)
        #expect(!Store.fits("a" + String(repeating: "\u{301}", count: 50_000)))
        let voice = try #require(store.addVoice(file: "a.m4a", duration: 5, peaks: []))
        store.setTranscript(voice, .done, text: long)
        #expect(store.ideas.first { $0.id == voice }?.body == long)
        try expectScreenMatchesDisk(store)
    }

    @Test func voiceNotes() throws {
        let store = try openStore()
        let id = try #require(store.addVoice(file: "a.m4a", duration: 3.5, peaks: [0, 128, 255], labels: ["x"], now: thisSecond))
        #expect(store.ideas[0].kind == .voice)
        #expect(store.ideas[0].audioFile == "a.m4a")
        #expect(store.ideas[0].duration == 3.5)
        #expect(store.ideas[0].peaks == [0, 128, 255])
        #expect(store.ideas[0].transcript == .pending)
        store.setTranscript(id, .failed)
        #expect(store.ideas[0].transcript == .failed)
        store.setTranscript(id, .done, text: "hello there")
        #expect(store.ideas[0].body == "hello there")
        #expect(store.addVoice(file: "b.m4a", duration: 1, peaks: []) != nil)
        #expect(store.ideas.contains { $0.audioFile == "b.m4a" && $0.peaks == [] })

        store.delete(.idea(id))
        #expect(store.knownRecordings() == ["a.m4a", "b.m4a"], "a deleted one can still be brought back")
        try expectScreenMatchesDisk(store)
    }

    @Test func aTranscriptThatArrivesAfterTheTickStillReachesTheHistory() throws {
        let store = try openStore()
        let id = try #require(store.addVoice(file: "a.m4a", duration: 2, peaks: []))
        store.finishIdea(id)
        #expect(store.history().map(\.title) == ["Voice note without words"])
        store.setTranscript(id, .done, text: "call the plumber")
        #expect(store.history().map(\.title) == ["call the plumber"])
        #expect(store.history(search: "plumber").count == 1)
    }

    // MARK: Settings and labels

    @Test func settings() throws {
        let store = try openStore()
        #expect(store.setting("x") == nil)
        store.set("x", "1"); store.set("x", "two 🕷️"); store.set("empty", "")
        #expect(store.setting("x") == "two 🕷️")
        #expect(store.setting("empty") == "")
        #expect(try openStore().setting("x") == "two 🕷️")
        store.set("x", nil)
        #expect(store.setting("x") == nil)
    }

    @Test func labelsAreCleaned() {
        #expect(Store.cleanLabels(["Quiz Platform", "quiz-platform", "#Tag", " a , b ", "", "#", "---", "ÉCOLE"]) == ["quiz-platform", "tag", "a-b", "école"])
        #expect(Store.unpacked(Store.packed(["Two Words", "b\nc", "नमस्ते", "🕷️", "tab\there"])) == ["two-words", "b-c", "नमस्ते", "🕷️", "tab-here"])
        #expect(Store.unpacked("") == [])
    }

    @Test func allLabelsMostUsedFirst() throws {
        let store = try openStore()
        let project = store.projects[0].id
        store.addIdea("a", labels: ["zeta", "alpha"])
        store.addIssue(title: "b", project: project, labels: ["zeta"])
        store.addReminder(title: "c", labels: ["beta"])
        store.addWatch(name: "d", source: .hook(key: "d"), rule: .everything, labels: ["zeta", "beta"])
        #expect(store.allLabels == ["zeta", "beta", "alpha"])
    }

    // MARK: Search

    /// The ideas a search finds, by what they say.
    private func find(_ text: String, in store: Store) -> Set<String>? {
        store.search(text).map { hits in Set(store.ideas.filter { hits.ideas.contains($0.id) }.map(\.body)) }
    }

    @Test func searchMatchesTheStartOfEveryWord() throws {
        let store = try openStore()
        for text in ["preload the quiz", "Café in Zürich", "NOT an operator", "either quiz OR garden", "C++ and 100% \"sure\"", "well-known title: foo", "नमस्ते दुनिया", "Ελλάδα", "room 101"] { store.addIdea(text) }
        #expect(find("quiz pre", in: store) == ["preload the quiz"])
        #expect(find("QUI", in: store) == ["preload the quiz", "either quiz OR garden"])
        #expect(find("load", in: store) == [], "only the start of a word counts")
        #expect(find("cafe zur", in: store) == ["Café in Zürich"])
        #expect(find("CAFÉ", in: store) == ["Café in Zürich"])
        #expect(find("cafe\u{301}", in: store) == ["Café in Zürich"])
        #expect(find("ελλά", in: store) == ["Ελλάδα"])
        #expect(find("नम", in: store) == ["नमस्ते दुनिया"])
        #expect(find("दुनि", in: store) == ["नमस्ते दुनिया"])
        #expect(find("101", in: store) == ["room 101"])
        #expect(find("sure 10", in: store) == ["C++ and 100% \"sure\""])
    }

    @Test func searchReadsPunctuationAsText() throws {
        let store = try openStore()
        for text in ["NOT an operator", "either quiz OR garden", "just a quiz", "say \"hello\" to them", "well-known title: foo"] { store.addIdea(text) }
        #expect(find("NOT", in: store) == ["NOT an operator"])
        #expect(find("quiz OR garden", in: store) == ["either quiz OR garden"])
        #expect(find("\"hello\"", in: store) == ["say \"hello\" to them"])
        #expect(find("\"hel", in: store) == ["say \"hello\" to them"])
        #expect(find("well-known", in: store) == ["well-known title: foo"])
        #expect(find("title:foo", in: store) == ["well-known title: foo"])
        #expect(find("body:foo", in: store) == [])
        #expect(find("garden*", in: store) == ["either quiz OR garden"])
        for odd in ["quiz AND", "NEAR(quiz", "(quiz", "quiz)", "^quiz", "{title}: quiz", "quiz + ", "'; DROP TABLE ideas; --", "a\u{0}b", "\\", "ⓐ ½ ²", "🕷️ quiz"] { _ = store.search(odd) }
        #expect(find("🕷️ quiz", in: store) == ["either quiz OR garden", "just a quiz"])
        #expect(store.ideas.count == 5)
        #expect(store.problem == nil)
    }

    @Test(arguments: ["", "   ", "\"", "***", "-", "🕷️", "#", "\u{0}"])
    func nothingToSearchForIsNotTheSameAsNothingFound(_ text: String) throws {
        let store = try openStore()
        store.addIdea("something")
        #expect(store.search(text) == nil)
    }

    @Test func aWholePastedPageCanBeSearchedFor() throws {
        let store = try openStore()
        let page = (0..<2000).map { "word\($0)" }.joined(separator: " ")
        let id = try #require(store.addIdea(page))
        #expect(store.search(page)?.ideas == [id])
        #expect(store.search(page + " missing")?.ideas == [])
    }

    @Test func searchKeepsUpWithEdits() throws {
        let store = try openStore()
        let project = store.projects[0].id
        let idea = try #require(store.addIdea("walrus", labels: ["sea"])), task = try #require(store.addIssue(title: "walrus task", project: project, details: "tusks"))
        let reminder = try #require(store.addReminder(title: "walrus reminder", notes: "feed it", labels: ["zoo"]))
        #expect(store.search("walrus") == .init(ideas: [idea], issues: [task], reminders: [reminder]))
        #expect(store.search("tusk")?.issues == [task])
        #expect(store.search("feed")?.reminders == [reminder])
        #expect(store.search("zoo")?.reminders == [reminder])
        #expect(store.search("sea")?.ideas == [idea])

        store.editIdea(idea, body: "otter")
        #expect(store.search("walrus")?.ideas == [])
        #expect(store.search("otter")?.ideas == [idea])
        var issue = try #require(store.issue(task))
        issue.title = "seal"
        store.updateIssue(issue)
        #expect(store.search("walrus")?.issues == [])

        store.delete(.reminder(reminder))
        #expect(store.search("walrus")?.reminders == [])
        store.restore(.reminder(reminder))
        #expect(store.search("walrus")?.reminders == [reminder])
    }

    @Test func tasksAreFoundByTheirKey() throws {
        let store = try openStore()
        let project = store.projects[0].id
        let ids = try (0..<12).map { try #require(store.addIssue(title: $0 == 0 ? "meeting notes" : "job", project: project)) }
        #expect(store.search("ME-12")?.issues == [ids[11]])
        #expect(store.search(" me-12 ")?.issues == [ids[11]])
        #expect(store.search("me-1")?.issues == [ids[0], ids[9], ids[10], ids[11]], "still typing")
        #expect(store.search("12")?.issues == [ids[11]])
        #expect(store.search("me-12 job")?.issues == [ids[11]])
        // Typing the first letters of "meeting" must not list every task just because its key starts with ME.
        #expect(store.search("me")?.issues == [ids[0]])
        #expect(store.search("e")?.issues == [])
    }

    // MARK: Deleting and tidying

    @Test func aTaskTakesItsRemindersAlongAndBringsBackOnlyThose() throws {
        let store = try openStore()
        let task = try #require(store.addIssue(title: "task", project: store.projects[0].id))
        let kept = try #require(store.addReminder(title: "kept", issue: task)), dropped = try #require(store.addReminder(title: "dropped earlier", issue: task))
        store.delete(.reminder(dropped), now: thisSecond - 100)
        store.delete(.issue(task), now: thisSecond)
        #expect(store.issues == [])
        #expect(store.reminders == [])
        store.restore(.issue(task))
        #expect(store.issues.map(\.id) == [task])
        #expect(store.reminders.map(\.id) == [kept], "one that was deleted on its own has to stay deleted")
        try expectScreenMatchesDisk(store)
    }

    @Test func deletingAndRestoringTellsTheAppToPlanItsRingsAgain() throws {
        let store = try openStore()
        var calls = 0
        store.remindersChanged = { calls += 1 }
        let id = try #require(store.addReminder(title: "x"))
        store.delete(.reminder(id)); store.restore(.reminder(id)); store.snooze(id, until: .now + 60); store.completeReminder(id)
        #expect(calls == 5)
    }

    @Test func tidyRemovesOnlyWhatWasDeletedLongAgo() throws {
        let store = try openStore()
        let project = store.projects[0].id
        for name in ["old.m4a", "recent.m4a", "finished.m4a"] { try Data([1]).write(to: home.voice.appending(path: name)) }
        let old = try #require(store.addVoice(file: "old.m4a", duration: 1, peaks: [])), recent = try #require(store.addVoice(file: "recent.m4a", duration: 1, peaks: []))
        let finished = try #require(store.addVoice(file: "finished.m4a", duration: 1, peaks: []))
        store.finishIdea(finished, now: thisSecond - days(400))
        store.delete(.idea(old), now: thisSecond - days(31))
        store.delete(.idea(recent), now: thisSecond - days(29))

        let doneTask = try #require(store.addIssue(title: "finished long ago", project: project, now: thisSecond - days(500)))
        store.finishIssue(doneTask, now: thisSecond - days(400))
        let doneReminder = try #require(store.addReminder(title: "rang long ago", now: thisSecond - days(500)))
        store.completeReminder(doneReminder, now: thisSecond - days(400))
        let gone = try #require(store.addIssue(title: "deleted long ago", project: project))
        store.delete(.issue(gone), now: thisSecond - days(31))

        store.tidy(now: thisSecond)
        #expect(store.problem == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.voice.path).sorted() == ["finished.m4a", "recent.m4a"])
        store.restore(.idea(old)); store.restore(.idea(recent)); store.restore(.issue(gone))
        #expect(store.ideas.map(\.id) == [recent])
        #expect(store.issue(gone) == nil)
        #expect(store.issue(doneTask)?.title == "finished long ago")
        #expect(Set(store.history().map(\.title)) == ["Voice note without words", "finished long ago", "rang long ago"])
        #expect(store.history().allSatisfy { store.putBack($0) }, "what was finished can always be reopened")
        try expectScreenMatchesDisk(store)
    }

    @Test func tidyNeverTakesALiveReminderWithADeletedTask() throws {
        let store = try openStore()
        let task = try #require(store.addIssue(title: "task", project: store.projects[0].id))
        let reminder = try #require(store.addReminder(title: "still wanted", issue: task))
        store.delete(.issue(task), now: thisSecond - days(40))
        store.restore(.reminder(reminder))
        store.tidy(now: thisSecond)
        #expect(store.reminders.map(\.title) == ["still wanted"])
        try expectScreenMatchesDisk(store)
    }

    @Test func tidyLeavesAReminderItsOwnThirtyDays() throws {
        let store = try openStore()
        let task = try #require(store.addIssue(title: "task", project: store.projects[0].id)), reminder = try #require(store.addReminder(title: "deleted last week", issue: task))
        store.delete(.issue(task), now: thisSecond - days(40))
        store.restore(.reminder(reminder)); store.delete(.reminder(reminder), now: thisSecond - days(7))
        store.tidy(now: thisSecond)
        store.restore(.reminder(reminder))
        #expect(store.reminders.map(\.title) == ["deleted last week"])
        store.delete(.reminder(reminder), now: thisSecond - days(31)); store.tidy(now: thisSecond); store.restore(.reminder(reminder))
        #expect(store.reminders == [])
    }

    @Test func aFailedTidyKeepsTheRecordings() throws {
        let store = try openStore()
        try Data([1]).write(to: home.voice.appending(path: "a.m4a"))
        let id = try #require(store.addVoice(file: "a.m4a", duration: 1, peaks: []))
        store.delete(.idea(id), now: thisSecond - days(31))
        try store.db.execute("PRAGMA query_only = ON")
        store.tidy(now: thisSecond)
        #expect(store.problem != nil)
        #expect(FileManager.default.fileExists(atPath: home.voice.appending(path: "a.m4a").path))
    }

    /// An id that is used twice would tie a new item to the history, notifications and access tokens of an old one.
    @Test func idsAreNeverUsedTwice() throws {
        let store = try openStore()
        let project = store.projects[0].id, long = thisSecond - days(40)
        func newest() throws -> [Int] {
            [try #require(store.addIdea("i")), try #require(store.addIssue(title: "t", project: project)), try #require(store.addReminder(title: "r")),
             try #require(store.addWatch(name: "w", source: .hook(key: UUID().uuidString), rule: .everything))]
        }
        let first = try newest()
        store.delete(.idea(first[0]), now: long); store.delete(.issue(first[1]), now: long); store.delete(.reminder(first[2]), now: long); store.deleteWatch(first[3])
        store.tidy()
        let second = try newest()
        #expect(zip(first, second).allSatisfy { $0 < $1 }, "\(first) then \(second)")
    }

    // MARK: When saving fails

    @Test func everyFailedWriteIsReportedAndLeavesTheScreenAsItIsOnDisk() throws {
        let store = try openStore()
        let project = store.projects[0].id, other = try #require(store.addProject(name: "Other", key: "OT"))
        let idea = try #require(store.addIdea("idea")), task = try #require(store.addIssue(title: "task", project: project)), reminder = try #require(store.addReminder(title: "reminder"))
        let watch = try #require(store.addWatch(name: "watch", source: .hook(key: "k"), rule: .everything))
        store.addStep(to: task, title: "step")
        store.finishIdea(try #require(store.addIdea("done")))
        _ = store.receive(InboxEvent(type: .notify, title: "alert"))
        let step = store.steps(of: task)[0].id, entry = store.history()[0], columns = store.columns(of: project)
        try store.db.execute("PRAGMA query_only = ON")    // every write now fails, as on a full or read-only disk

        let actions: [(String, () -> Void)] = [
            ("addIdea", { store.addIdea("x") }), ("addVoice", { store.addVoice(file: "f", duration: 1, peaks: []) }), ("editIdea", { store.editIdea(idea, body: "x") }),
            ("setIdeaLabels", { store.setIdeaLabels(idea, ["x"]) }), ("setTranscript", { store.setTranscript(idea, .done, text: "x") }), ("setPinned", { store.setPinned(idea, true) }),
            ("delete", { store.delete(.idea(idea)) }), ("restore", { store.restore(.issue(task)) }), ("tidy", { store.tidy() }), ("set", { store.set("k", "v") }),
            ("addProject", { _ = store.addProject(name: "N", key: "N") }), ("renameProject", { store.renameProject(project, name: "x") }), ("deleteProject", { store.deleteProject(other) }),
            ("addColumn", { store.addColumn(to: project, name: "x") }), ("renameColumn", { store.renameColumn(columns[0].id, name: "x") }),
            ("moveColumn", { store.moveColumn(columns[0].id, by: 1) }), ("deleteColumn", { store.deleteColumn(columns[1].id) }),
            ("addIssue", { store.addIssue(title: "x", project: project) }), ("moveIssue", { store.moveIssue(task, to: columns[1].id) }), ("finishIssue", { store.finishIssue(task) }),
            ("updateIssue", { var issue = store.issues[0]; issue.title = "x"; store.updateIssue(issue) }), ("unfinishIssue", { store.unfinishIssue(store.issues[0]) }),
            ("addStep", { store.addStep(to: task, title: "x") }), ("setStep", { store.setStep(step, done: true) }), ("deleteStep", { store.deleteStep(step) }), ("comment", { store.comment(on: task, "x") }),
            ("addReminder", { store.addReminder(title: "x") }), ("updateReminder", { var r = store.reminders[0]; r.title = "x"; store.updateReminder(r) }),
            ("completeReminder", { store.completeReminder(reminder) }), ("uncompleteReminder", { store.uncompleteReminder(store.reminders[0]) }), ("snooze", { store.snooze(reminder, until: .now) }),
            ("finishIdea", { store.finishIdea(idea) }), ("unfinishIdea", { store.unfinishIdea(idea) }), ("putBack", { #expect(!store.putBack(entry)) }), ("removeFromHistory", { store.removeFromHistory(entry.id) }),
            ("addWatch", { store.addWatch(name: "x", source: .hook(key: "x"), rule: .everything) }), ("updateWatch", { var w = store.watches[0]; w.name = "x"; store.updateWatch(w) }),
            ("deleteWatch", { store.deleteWatch(watch) }), ("record", { #expect(store.record(watch, state: WatchState(), draft: AlertDraft(title: "x", body: "")) == nil) }),
            ("markAlertsSeen", { store.markAlertsSeen() }), ("clearAlerts", { store.clearAlerts() }),
            ("receive", { let (stored, alert) = store.receive(InboxEvent(type: .notify, title: "x")); #expect(!stored && alert == nil) }),
        ]
        for (name, action) in actions {
            store.problem = nil
            action()
            #expect(store.problem != nil, "\(name) failed silently")
        }
        try expectScreenMatchesDisk(store)
        #expect(store.ideas.map(\.body) == ["idea"])
        #expect(store.history().map(\.title) == ["done"])

        try store.db.execute("PRAGMA query_only = OFF")    // and once there is room again, everything works
        store.problem = nil
        #expect(store.addIdea("again") != nil)
        #expect(store.problem == nil)
    }

    /// An old copy of the app may still be quitting while the new one starts.
    @Test func twoAtTheSameTime() throws {
        let one = try openStore(), two = try openStore()
        let project = one.projects[0].id
        for i in 0..<20 {
            #expect(one.addIssue(title: "one \(i)", project: project) != nil && two.addIssue(title: "two \(i)", project: project) != nil)
            let event = InboxEvent(type: .idea, title: "event \(i)")
            #expect(one.receive(event).stored && two.receive(event).stored)
        }
        let after = try openStore()
        #expect(Set(after.issues.map(\.key)) == Set((1...40).map { "ME-\($0)" }))
        #expect(after.ideas.count == 20, "each event once, whoever gets it")
        #expect(one.problem == nil && two.problem == nil)
        try after.db.checkHealth()
    }

    @Test func theFolderIsLockedOrDeletedWhileRunning() async throws {
        let store = try openStore()
        try await store.pictureCleanup?.value
        store.addIdea("before")
        chmod(home.root.path, 0o500)
        store.addIdea("locked")
        #expect(throws: (any Error).self) { chmod(self.home.backups.path, 0o500); try self.home.backUp(force: true) }
        chmod(home.backups.path, 0o700); chmod(home.root.path, 0o700)
        try expectScreenMatchesDisk(store)
        try FileManager.default.removeItem(at: home.root)
        store.addIdea("into the void")
        store.finishIdea(store.ideas[0].id)
        store.tidy()
        #expect(throws: (any Error).self) { try self.home.backUp(force: true) }
        // Nothing to compare with any more. Still being here is the point.
        #expect(store.ideas.count >= 1)
    }

    @Test func aFullDiskLosesNothingThatWasSaved() throws {
        let store = try openStore()
        let saved = (0..<50).compactMap { store.addIdea("idea \($0) " + String(repeating: "x", count: 300)) }
        let pages = try #require(try store.db.first("PRAGMA page_count") { $0.int(0) })
        try store.db.execute("PRAGMA max_page_count = \(pages)")
        var refused = 0
        for i in 0..<200 where store.addIdea("more \(i) " + String(repeating: "y", count: 2000)) == nil { refused += 1 }
        #expect(refused > 100)
        #expect(store.problem?.contains("full") == true)
        #expect(Set(saved).isSubset(of: store.ideas.map(\.id)))
        try expectScreenMatchesDisk(store)
    }
}
