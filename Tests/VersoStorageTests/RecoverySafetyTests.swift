import Darwin
import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Recovery safety")
final class RecoverySafetyTests: HomeTest {
    @Test(arguments: ["null", "duplicate", "invalid text", "text instead of a number"])
    func aRowThatCannotBeCopiedUsesTheBackup(_ damage: String) throws {
        let store = try openStore()
        try store.db.transaction {
            for i in 0..<200 { _ = try store.insertIdea("before the backup \(i)", labels: [], now: thisSecond) }
        }
        try home.backUp()
        store.addIdea("later")
        let pages = try store.db.query("SELECT pageno, pgsize FROM dbstat WHERE name = 'ideas' AND pagetype = 'leaf' ORDER BY pageno") { ($0.int(0), $0.int(1)) }
        try store.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        store.db.close()

        func change(_ sql: String) throws {
            let result = try launch(URL(filePath: "/usr/bin/sqlite3"), ["-init", "/dev/null", home.database.path, ".dbconfig defensive off", sql])
            try #require(result.status == 0, "\(result.err)")
        }
        switch damage {
        case "null":
            try change("PRAGMA writable_schema=ON; UPDATE sqlite_schema SET sql=replace(sql,'kind TEXT NOT NULL','kind TEXT') WHERE name='ideas'")
            try change("UPDATE ideas SET kind=NULL WHERE id=7")
            try change("PRAGMA writable_schema=ON; UPDATE sqlite_schema SET sql=replace(sql,'kind TEXT,','kind TEXT NOT NULL,') WHERE name='ideas'")
        case "duplicate":
            // Two leaves now have the same row ids.
            try #require(pages.count > 1)
            let handle = try FileHandle(forUpdating: home.database)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64((pages[0].0 - 1) * pages[0].1))
            let copy = try #require(try handle.read(upToCount: pages[0].1))
            try handle.seek(toOffset: UInt64((pages[1].0 - 1) * pages[1].1))
            try handle.write(contentsOf: copy)
        default:
            // SQLite accepts both values. A broken search index makes it try a repair.
            try change(damage == "invalid text" ? "UPDATE ideas SET body=CAST(x'FF' AS TEXT) WHERE id=7" : "UPDATE ideas SET duration='unknown' WHERE id=7")
            try change("DELETE FROM search_docsize")
        }
        let again = try openStore()
        #expect(again.recoveryNote?.contains("was restored") == true)
        #expect(Set(again.ideas.map(\.body)) == Set((0..<200).map { "before the backup \($0)" }))
        try again.db.checkHealth()
    }

    /// Damages one page that only belongs to the search index, which can be built again from the words themselves.
    @Test(arguments: ["search_data", "search_idx", "ideas_by_date"])
    func aDamagedIndexCostsNoData(_ table: String) throws {
        let store = try openStore()
        for i in 0..<400 { store.addIdea("before the backup \(i) walrus otter seal penguin") }
        try home.backUp()
        store.addIdea("written after the backup")
        try store.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        let pages = try store.db.query("SELECT pageno, pgsize FROM dbstat WHERE name = ? AND pagetype = 'leaf' ORDER BY pageno", table) { ($0.int(0), $0.int(1)) }
        let page = try #require(pages.last, "no page of \(table)")
        store.db.close()
        let handle = try FileHandle(forUpdating: home.database)
        // In the middle of the cells, so the tree itself stays in one piece.
        try handle.seek(toOffset: UInt64((page.0 - 1) * page.1 + page.1 - 300))
        try handle.write(contentsOf: Data((0..<120).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 5) }))
        try handle.close()
        let again = try openStore()
        #expect(again.ideas.count == 401 && again.ideas.contains { $0.body == "written after the backup" })
        #expect(again.search("written")?.ideas.count == 1)
        try again.db.checkHealth()
    }

    @Test(arguments: ["DELETE FROM search_data WHERE id > 100", "UPDATE search_content SET c0 = 'other words' WHERE id = (SELECT MAX(id) FROM search_content)", "DELETE FROM search_docsize"])
    func brokenSearchKeepsEveryWord(_ damage: String) throws {
        let store = try openStore()
        for i in 0..<50 { store.addIdea("before the backup \(i)") }
        try home.backUp()
        let issue = try #require(store.addIssue(title: "Trip", project: store.projects[0].id))
        store.addStep(to: issue, title: "hotel")
        store.comment(on: issue, "visa")
        let id = try #require(store.addIdea("written after the backup"))
        let gone = try #require(store.addIdea("gone"))
        store.delete(.idea(gone))
        store.db.close()
        // App connections refuse direct writes to the search tables. Damage only the closed test file.
        let result = try launch(URL(filePath: "/usr/bin/sqlite3"), ["-init", "/dev/null", home.database.path, damage])
        try #require(result.status == 0, "\(result.err)")
        let again = try openStore()
        #expect(again.ideas.count == 51 && again.search("written")?.ideas == [id])
        #expect(again.search("gone")?.ideas.isEmpty == true)
        #expect(again.search("hotel visa")?.issues == [issue])
        #expect(again.recoveryNote?.contains("rebuilt") == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.root.path).contains { $0.hasPrefix("damaged-") })
        #expect(try #require(again.addIdea("next")) > gone)
        #expect(try openStore().recoveryNote == nil)
    }

    @Test(arguments: [false, true])
    func aFinishedRepairSurvivesAStopBetweenMoves(_ backup: Bool) throws {
        let store = try openStore()
        if backup { try home.backUp() }
        store.addIdea("only here")
        store.db.close()
        try FileManager.default.moveItem(at: home.database, to: file("repaired.sqlite"))
        try Data([1]).write(to: file("damaged-1.sqlite"))
        try Data([2]).write(to: file("verso.sqlite-wal"))
        let again = try openStore()
        #expect(again.ideas.map(\.body) == ["only here"])
        #expect(again.recoveryNote?.contains("rebuilt") == true)
        #expect(!FileManager.default.fileExists(atPath: file("repaired.sqlite").path))
        #expect(try openStore().recoveryNote == nil)
    }

    @Test func anUnfinishedRepairIsClearedOnlyWhenTheDatabaseIsSafe() throws {
        let store = try openStore()
        store.addIdea("here")
        store.db.close()
        let copy = ".repair-\(UUID()).sqlite"
        for name in [copy, copy + "-wal", copy + "-shm", copy + "-journal", "repaired.sqlite", ".repair-keep.sqlite"] {
            try Data([1]).write(to: file(name))
        }
        let again = try openStore()
        #expect(again.ideas.map(\.body) == ["here"] && again.recoveryNote == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: home.root.path)
        #expect(!names.contains { $0.hasPrefix(copy) || $0 == "repaired.sqlite" })
        #expect(names.contains(".repair-keep.sqlite"))
    }

    @Test func aDamagedFileMeansThisIsNotTheFirstStart() throws {
        try Data([1]).write(to: file("damaged-1.sqlite"))
        #expect(try openStore().recoveryNote?.contains("fresh start") == true)
        #expect(try openStore().recoveryNote == nil)
    }

    @Test func aBrokenRepairDoesNotHideTheBackup() throws {
        let store = try openStore()
        store.addIdea("backed up")
        try home.backUp()
        store.db.close()
        try FileManager.default.moveItem(at: home.database, to: file("damaged-1.sqlite"))
        try Data(repeating: 7, count: 4096).write(to: file("repaired.sqlite"))
        let again = try openStore()
        #expect(again.ideas.map(\.body) == ["backed up"] && again.recoveryNote?.contains("was restored") == true)
    }

    @Test(arguments: [-1, 0])
    func unknownVersionLeavesTheOriginalInPlace(_ version: Int) throws {
        let store = try openStore()
        try home.backUp()
        store.addIdea("after the backup")
        store.db.version = version
        store.db.close()
        #expect(throws: DatabaseError.self) { try self.openStore() }
        try checkOriginal(version)
    }

    @Test func migrationFailureDoesNotTriggerRecovery() throws {
        let store = try openStore()
        store.addIdea("after the backup")
        // Repeating the last migration must fail because the column already exists.
        let version = Schema.migrations.count - 1
        store.db.version = version
        store.db.close()
        #expect(throws: DatabaseError.self) { try self.openStore() }
        try checkOriginal(version)
    }

    private func checkOriginal(_ version: Int) throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: home.root.path)
        #expect(!files.contains { $0.hasPrefix("damaged-") })
        let db = try Database(reading: home.database.path)
        #expect(db.version == version)
        #expect(try db.first("SELECT body FROM ideas") { $0.text(0) } == "after the backup")
    }

    @Test func newerVersionCanBeReadButNeverChanged() throws {
        let store = try openStore()
        store.addIdea("after the backup")
        let version = Schema.migrations.count + 1
        store.db.version = version
        store.db.close()
        let older = try openStore()
        #expect(older.isReadOnly && older.recoveryNote == nil && older.problem != nil)
        #expect(older.ideas.first?.body == "after the backup")
        #expect(older.addIdea("unwanted") == nil)
        #expect(older.knownRecordings() == nil)
        #expect(throws: DatabaseError.self) { try older.db.execute("DELETE FROM ideas") }
        try checkOriginal(version)
    }

    @Test func failedUnlinkIsRetriedAndNeverRecoveredAsANewRecording() throws {
        let store = try openStore()
        let file = "note.m4a"
        let old = try #require(store.addVoice(file: file, duration: 2, peaks: []))
        #expect(store.delete(.idea(old), now: thisSecond - days(31)))
        for name in [file, "recording-note.aac"] { try Data([1]).write(to: home.voice.appending(path: name)) }
        try #require(chmod(home.voice.path, 0o500) == 0)
        defer { chmod(home.voice.path, 0o700) }
        store.tidy(now: thisSecond)
        #expect(store.problem != nil)
        #expect(try store.db.first("SELECT count(*) FROM ideas") { $0.int(0) } == 0)
        let again = try openStore()
        let known = try #require(again.knownRecordings())
        #expect(known == [file])
        #expect(VoiceFiles.orphans(in: home.voice, known: known).isEmpty)
        again.tidy()
        #expect(again.knownRecordings() == [])
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.voice.path).isEmpty)
    }

    @Test func failedSaveDoesNotRemoveAudioOrMakeItAnOrphan() throws {
        let store = try openStore()
        let file = "keep.m4a"
        let old = try #require(store.addVoice(file: file, duration: 2, peaks: []))
        store.delete(.idea(old), now: thisSecond - days(31))
        try Data([1]).write(to: home.voice.appending(path: file))
        try store.db.execute("PRAGMA query_only = ON")
        store.tidy()
        #expect(store.problem != nil)
        #expect(store.knownRecordings() == [file])
        #expect(try Data(contentsOf: home.voice.appending(path: file)) == Data([1]))
        try store.db.execute("PRAGMA query_only = OFF; DROP TABLE discarded_recordings")
        #expect(store.knownRecordings() == nil)
    }

    @Test func cancelledRecordingSurvivesAFailedUnlinkOnlyUntilCleanup() throws {
        let store = try openStore()
        let file = VoiceFiles.newURL(in: home.voice)
        try Data([1]).write(to: file)
        try #require(chmod(home.voice.path, 0o500) == 0)
        defer { chmod(home.voice.path, 0o700) }
        store.discardRecording(file.lastPathComponent)
        let again = try openStore()
        #expect(again.knownRecordings() == [file.lastPathComponent])
        again.tidy()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func undoingMeetingTasksAlsoTakesBackTheirReminders() throws {
        let store = try openStore()
        let project = try #require(store.projects.first?.id)
        let task = try #require(store.addIssue(title: "work", project: project))
        let reminder = try #require(store.addReminder(title: "check", issue: task))
        var changes = 0
        store.remindersChanged = { changes += 1 }
        store.takeBack([task], from: 1, now: thisSecond)
        #expect(store.issues.isEmpty && store.reminders.isEmpty && changes == 1)
        try expectScreenMatchesDisk(store)
        #expect(store.restore(.issue(task)))
        #expect(store.reminders.first?.id == reminder)
    }
}
