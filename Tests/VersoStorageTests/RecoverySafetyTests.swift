import Darwin
import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Recovery safety")
final class RecoverySafetyTests: HomeTest {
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
        // Repeating the last migration must fail because the table already exists.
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
