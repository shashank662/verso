import Darwin
import Foundation
import Testing
@testable import VersoCore

/// What the child process does: writes without a pause, notes down everything it was told is saved, and dies at some moment.
@MainActor
private func writeUntilKilled(_ home: Home, after microseconds: UInt32) throws {
    let notes = open(home.root.appending(path: "acknowledged").path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
    func acknowledge(_ line: String) { let bytes = Array((line + "\n").utf8); _ = write(notes, bytes, bytes.count) }
    Thread.detachNewThread { usleep(microseconds); dieNow() }
    let store = try Store(home: home)
    let project = store.projects[0].id, columns = store.columns(of: project).map(\.id)
    var n = 0
    while true {
        n += 1
        let text = "\(getpid())/\(n)" + String(repeating: "x", count: n * 37 % 900)
        if let id = store.addIdea(text) { acknowledge("idea \(id) \(text)") }
        if let id = store.addReminder(title: text) { acknowledge("reminder \(id) \(text)") }
        guard let task = store.addIssue(title: text, project: project, column: columns[n % 3]) else { continue }
        acknowledge("task \(task) \(text)")
        store.moveIssue(task, to: columns[(n + 1) % 3])
        if n % 2 == 0 { store.finishIssue(task); if store.problem == nil { acknowledge("finished \(task) \(text)") } }
        if n % 7 == 0 { _ = try? home.backUp(force: true) }
    }
}

@MainActor @Suite("Crashes, damage and backups")
final class CrashTests: HomeTest {
    @Test func oneVersoAtATimeHasTheFolder() async throws {
        await #expect(processExitsWith: .signal(SIGKILL)) { [root = home.root.path as String] in
            guard Home(root: URL(filePath: root, directoryHint: .isDirectory)).claim() == true else { exit(1) }
            dieNow()
        }
        // Nor does it matter if a restored folder can't be read.
        chmod(home.root.path, 0o300)
        #expect(home.claim() == true, "one that was killed doesn't keep the next one out")
        #expect(home.claim() == false, "each claim opens the folder anew, so this stands for a second Verso")
        #expect(Home(root: home.root.appending(path: "Other")).claim() == true, "one with a folder of its own")
        #expect(Home(root: URL(filePath: "/dev/null/none")).claim() == nil, "no lock, no answer")

        var folder = stat(), found = 0
        #expect(stat(home.root.path, &folder) == 0)
        for file in 0..<getdtablesize() {
            var info = stat()
            guard fstat(file, &info) == 0, info.st_ino == folder.st_ino, info.st_dev == folder.st_dev else { continue }
            found += 1
            #expect(fcntl(file, F_GETFD) & FD_CLOEXEC != 0, "a helper that outlives Verso would keep the next one out")
        }
        #expect(found > 0)
    }

    @Test func theNextVersoWaitsForOneThatIsQuitting() async throws {
        let first = open(home.root.path, O_RDONLY | O_EXLOCK | O_CLOEXEC)
        try #require(first >= 0)
        #expect(home.claim(within: 0.2) == false)
        Thread.detachNewThread { usleep(300_000); close(first) }
        #expect(home.claim(within: 30) == true)
    }

    @Test func cleanupWaitsForTheBackupWriter() throws {
        let partial = home.backups.appending(path: "verso-2026-01-01.sqlite.partial")
        let fd = open(home.backups.path, O_RDONLY | O_EXLOCK | O_NONBLOCK)
        try #require(fd >= 0)
        try Data([1]).write(to: partial)
        home.clearPartials(in: home.backups)
        #expect(FileManager.default.fileExists(atPath: partial.path))
        close(fd)
        home.clearPartials(in: home.backups)
        #expect(!FileManager.default.fileExists(atPath: partial.path))
    }

    @Test func anInterruptedBackupIsClearedAwayAnotherDay() throws {
        let store = try openStore(); store.addIdea("x")
        try Data(repeating: 1, count: 5000).write(to: home.backups.appending(path: "verso-2026-12-20.sqlite.partial"))
        try home.backUp()
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.backups.path).filter { $0.hasSuffix(".partial") } == [])
    }

    /// A program that is being started keeps whatever is open for a moment, the lock of the last backup included.
    @Test func aBackupWaitsForTheLastOneToLetGo() throws {
        let store = try openStore()
        store.addIdea("kept")
        let other = Darwin.open(home.backups.path, O_RDONLY)
        #expect(flock(other, LOCK_EX | LOCK_NB) == 0)
        // A thread of its own, because a busy Mac can keep a task waiting for longer than the backup does.
        Thread.detachNewThread { usleep(150_000); Darwin.close(other) }
        #expect(try home.backUp(force: true) && home.backupFiles().count == 1)
    }

    @Test func aBackupFromAWrongClockIsNotTheNewest() throws {
        let store = try openStore()
        store.addIdea("three months ago")
        try home.backUp(now: .now + days(3650))
        let future = try #require(home.backupFiles().first)
        store.addIdea("written since")
        for age in (1...8).reversed() { try home.backUp(now: .now - days(Double(age))) }
        #expect(!home.backupFiles().contains(future))
        store.db.close()
        try Data(repeating: 0xAB, count: 50_000).write(to: home.database)
        for s in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: home.database.path + s) }
        let again = try openStore()
        #expect(again.ideas.map(\.body).contains("written since"), "restored: \(again.recoveryNote ?? "")")
    }

    @Test func backupNamesUseTheLocalGregorianDay() throws {
        let store = try openStore()
        var calendar = Calendar(identifier: .buddhist)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let date = Date(timeIntervalSince1970: 1_767_211_200)
        try home.backUp(now: date, calendar: calendar)
        #expect(home.backupFiles().first?.lastPathComponent == "verso-2026-01-01.sqlite")
        #expect(store.problem == nil)
    }

    override var flushes: Bool { true }

    private func names(_ prefix: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: home.root.path)) ?? []).filter { $0.hasPrefix(prefix) }.sorted()
    }

    @Test func nothingAcknowledgedIsLostWhenKilled() async throws {
        var random = SeededRandom(UInt64(Date.now.timeIntervalSince1970))
        var total = 0
        for round in 0..<24 {
            // From before the database even exists to well into the writing.
            let delay = round < 4 ? UInt32(round) * 1500 : UInt32.random(in: 5_000...160_000, using: &random)
            await #expect(processExitsWith: .signal(SIGKILL)) { [root = home.root.path as String, delay = delay as UInt32] in
                try await writeUntilKilled(Home(root: URL(filePath: root, directoryHint: .isDirectory)), after: delay)
            }
            let store = try openStore()
            #expect(store.recoveryNote == nil, "round \(round)")
            try store.db.checkHealth()
            #expect(try store.db.query("PRAGMA foreign_key_check") { $0.text(0) } == [])

            let ideas = Dictionary(uniqueKeysWithValues: store.ideas.map { ($0.id, $0.body) }), reminders = Dictionary(uniqueKeysWithValues: store.reminders.map { ($0.id, $0.title) })
            let tasks = Dictionary(uniqueKeysWithValues: store.issues.map { ($0.id, $0) }), history = store.history(kind: .issue, limit: 100_000).map(\.itemID)
            let lines = ((try? String(contentsOf: file("acknowledged"), encoding: .utf8)) ?? "").split(separator: "\n")
            total = lines.count
            for line in lines {
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init), id = Int(parts[1])!
                switch parts[0] {
                case "idea": try #require(ideas[id] == parts[2], "round \(round)")
                case "reminder": try #require(reminders[id] == parts[2], "round \(round)")
                case "task": try #require(tasks[id]?.title == parts[2], "round \(round)")
                default: try #require(tasks[id]?.completedAt != nil && history.contains(id), "round \(round)")
                }
            }
            // Finished and listed go together. A crash must never leave one without the other.
            #expect(Set(tasks.values.filter { $0.completedAt != nil }.map(\.id)) == Set(history))
            #expect(Set(history).count == history.count)
            #expect(Set(tasks.values.map(\.key)).count == tasks.count)
            for backup in home.backupFiles() { try Database(path: backup.path).checkHealth() }
        }
        #expect(Double(total) > 100 / slowness, "the test itself has to have written something")
    }

    // MARK: Damage

    enum Damage: String, CaseIterable, Sendable { case middleOverwritten, headerOverwritten, cutInHalf, emptied, replacedByText, removed }

    private func damage(_ url: URL, _ kind: Damage) throws {
        let size = try #require(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        switch kind {
        case .middleOverwritten:
            try handle.seek(toOffset: UInt64(size / 2 / 4096 * 4096))
            try handle.write(contentsOf: Data((0..<4 * 4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }))
        case .headerOverwritten: try handle.write(contentsOf: Data(repeating: 0xAB, count: 200))
        case .cutInHalf: try handle.truncate(atOffset: UInt64(size / 2))
        case .emptied: try handle.truncate(atOffset: 0)
        case .replacedByText: try Data("Dear diary, ".utf8).write(to: url)
        case .removed: try FileManager.default.removeItem(at: url)
        }
    }

    /// Two backups, "early" before "late", and then one more idea that is in neither.
    private func fillWithBackups() throws {
        let store = try openStore()
        store.addIdea("early")
        for i in 0..<300 { store.addIdea("filler \(i) " + String(repeating: "z", count: 300)) }
        try home.backUp(now: .now - days(2))
        store.addIdea("late")
        try home.backUp(now: .now - days(1))
        store.addIdea("after the last backup")
        try store.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    @Test(arguments: Damage.allCases)
    func aDamagedDatabaseIsReplacedByTheNewestBackup(_ kind: Damage) throws {
        try fillWithBackups()
        try damage(home.database, kind)
        let broken = try? Data(contentsOf: home.database)

        let store = try openStore()
        #expect(store.ideas.count == 302)
        #expect(store.ideas.contains { $0.body == "early" } && store.ideas.contains { $0.body == "late" })
        let note = try #require(store.recoveryNote)
        let day = (Date.now - days(1)).formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        #expect(note.contains(day), "\(note)")
        try store.db.checkHealth()
        #expect(store.problem == nil)
        if kind != .removed {
            let kept = try #require(names("damaged-").first { $0.hasSuffix(".sqlite") }, "the damaged file has to be kept")
            #expect(try Data(contentsOf: file(kept)) == broken, "exactly as it was found")
        }
        #expect(store.addIdea("life goes on") != nil)
        #expect(try openStore().recoveryNote == nil, "it is only news once")
        try expectScreenMatchesDisk(store)
    }

    @Test func aDamagedBackupIsPassedOver() throws {
        try fillWithBackups()
        try damage(home.database, .cutInHalf)
        try damage(home.backupFiles()[0], .middleOverwritten)
        let store = try openStore()
        #expect(store.ideas.count == 301)
        #expect(store.ideas.contains { $0.body == "early" } && !store.ideas.contains { $0.body == "late" })
        #expect(home.backupFiles().count == 2, "the bad backup is not thrown away either")
    }

    @Test func damageWithoutAnyBackupStartsFreshAndKeepsTheFile() throws {
        try fillWithBackups()
        try FileManager.default.removeItem(at: home.backups)
        try damage(home.database, .cutInHalf)
        let store = try openStore()
        #expect(store.ideas == [])
        #expect(store.projects.count == 1)
        #expect(store.recoveryNote?.contains("no backup") == true)
        #expect(names("damaged-").contains { $0.hasSuffix(".sqlite") })
    }

    /// Everything was still in the log, and a clean-up tool took the log. What is left opens fine, but is blank.
    @Test func aBlankDatabaseWithBackupsAroundIsAnAccidentToo() throws {
        try fillWithBackups()
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: home.database.path + suffix) }
        _ = try Database(path: home.database.path)
        let store = try openStore()
        #expect(store.ideas.count == 302 && store.recoveryNote != nil)
    }

    @Test func aBackupThatCannotBeReadIsPassedOverOrWaitedFor() throws {
        try fillWithBackups()
        try damage(home.database, .cutInHalf)
        let backups = home.backupFiles()
        for backup in backups { chmod(backup.path, 0) }
        #expect(throws: (any Error).self, "starting afresh would look as if everything was gone") { try self.openStore() }
        #expect(!FileManager.default.fileExists(atPath: home.database.path) && names("damaged-").contains { $0.hasSuffix(".sqlite") })
        chmod(backups[1].path, 0o600)
        #expect(try openStore().ideas.count == 301)
    }

    @Test func damageTwiceInARowKeepsBothFiles() throws {
        try fillWithBackups()
        try damage(home.database, .cutInHalf)
        _ = try openStore()
        try damage(home.database, .headerOverwritten)
        #expect(try openStore().ideas.count == 302)
        #expect(names("damaged-").count { $0.hasSuffix(".sqlite") } == 2)
    }

    @Test func theLogOfADamagedDatabaseIsKeptToo() throws {
        let logFile = URL(filePath: home.database.path + "-wal")
        func writeAndCopyTheLog() throws -> Data { let store = try openStore(); store.addIdea("only in the log"); return try Data(contentsOf: logFile) }
        let log = try writeAndCopyTheLog()
        #expect(!log.isEmpty)
        // Closing emptied the log. Put it back the way a crash would have left it.
        try log.write(to: logFile)
        try damage(home.database, .emptied)
        _ = try openStore()
        let kept = try #require(names("damaged-").first { $0.hasSuffix("-wal") })
        #expect(try Data(contentsOf: file(kept)) == log)
    }

    // MARK: Trouble that is not damage

    @Test func aDatabaseThatCannotBeReadIsLeftAlone() throws {
        try fillWithBackups()
        chmod(home.database.path, 0)
        #expect(throws: (any Error).self) { try self.openStore() }
        chmod(home.database.path, 0o600)
        #expect(names("damaged-") == [])
        #expect(try openStore().ideas.count == 303)
    }

    @Test func aFolderThatCannotBeWrittenToIsLeftAlone() throws {
        try fillWithBackups()
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: home.database.path + suffix) }
        chmod(home.root.path, 0o500)
        _ = try? openStore()
        chmod(home.root.path, 0o700)
        #expect(names("damaged-") == [])
        let store = try openStore()
        #expect(store.recoveryNote == nil)
        #expect(store.ideas.count == 303)
    }

    @Test func aFullDiskAtStartIsNotMistakenForDamage() async throws {
        try fillWithBackups()
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: home.database.path + suffix) }
        await #expect(processExitsWith: .success) { [root = home.root.path as String] in
            // No file may grow any more, which is how a full disk feels.
            signal(SIGXFSZ, SIG_IGN)
            var limit = rlimit(rlim_cur: 0, rlim_max: 0)
            setrlimit(RLIMIT_FSIZE, &limit)
            await MainActor.run { _ = try? Store(home: Home(root: URL(filePath: root, directoryHint: .isDirectory))) }
        }
        #expect(names("damaged-") == [])
        let store = try openStore()
        #expect(store.recoveryNote == nil)
        #expect(store.ideas.count == 303)
    }

    @Test func aLockedDatabaseIsNotMistakenForDamage() async throws {
        try fillWithBackups()
        await #expect(processExitsWith: .success) { [root = home.root.path as String] in
            let home = Home(root: URL(filePath: root, directoryHint: .isDirectory))
            let other = try Database(path: home.database.path)
            try other.execute("PRAGMA locking_mode = EXCLUSIVE; BEGIN EXCLUSIVE; UPDATE projects SET name = 'locked'")
            await #expect(throws: DatabaseError.self) { try await Store(home: home) }
        }
        #expect(names("damaged-") == [])
        #expect(try openStore().ideas.count == 303)
    }

    @Test func aNewerDatabaseIsLeftAsItIs() throws {
        let store = try openStore()
        store.addIdea("from the future")
        store.db.version = 99
        let older = try openStore()
        #expect(older.recoveryNote == nil)
        #expect(older.ideas.count == 1)
        #expect(older.db.version == 99)
    }

    // MARK: Backups

    @Test(arguments: ["Asia/Kolkata", "America/Los_Angeles"])
    func backupsChangeAtLocalMidnight(_ zone: String) throws {
        let store = try openStore()
        store.calendar = Calendar(identifier: .gregorian)
        store.calendar.timeZone = try #require(TimeZone(identifier: zone))
        let midnight = try #require(store.calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        #expect(try home.backUp(now: midnight - 60, calendar: store.calendar))
        #expect(try home.backUp(now: midnight + 60, calendar: store.calendar))
        #expect(try !home.backUp(now: midnight + 12 * 3600, calendar: store.calendar))
        #expect(home.backupFiles().map(\.lastPathComponent) == ["verso-2027-01-01.sqlite", "verso-2026-12-31.sqlite"])
    }

    @Test func backupsHoldEverythingAndSevenAreKept() throws {
        let store = try openStore()
        for age in (0..<10).reversed() {
            store.addIdea("written \(age) days ago")    // still only in the write-ahead log when the backup is made
            #expect(try home.backUp(now: .now - days(Double(age))))
        }
        let files = home.backupFiles()
        #expect(files.count == 7)
        #expect(files.map(\.lastPathComponent) == files.map(\.lastPathComponent).sorted(by: >), "newest first")
        for (i, backup) in files.enumerated() {
            let db = try Database(path: backup.path)
            try db.checkHealth()
            #expect(try db.query("SELECT body FROM ideas ORDER BY id") { $0.text(0) } == (i..<10).reversed().map { "written \($0) days ago" })
        }
        #expect(try Database(path: files[0].path).first("SELECT seq FROM sqlite_sequence WHERE name = 'ideas'") { $0.int(0) } == 10, "ids stay used up after a restore")
        #expect(try home.backUp() == false, "one a day is enough")
        store.addIdea("late addition")
        #expect(try home.backUp(force: true))
        #expect(try Database(path: home.backupFiles()[0].path).first("SELECT COUNT(*) FROM ideas") { $0.int(0) } == 11)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.backups.path).allSatisfy { !$0.hasSuffix(".partial") })
    }

    @Test func otherFilesInTheBackupFolderAreNoneOfOurBusiness() throws {
        let store = try openStore()
        store.addIdea("x")
        let mine = home.backups.appending(path: "a copy I made myself.sqlite"), later = home.backups.appending(path: "zebra.sqlite")
        for url in [mine, later] { try Data("not a backup".utf8).write(to: url) }
        for age in 0..<9 { try home.backUp(now: .now - days(Double(age))) }
        #expect(FileManager.default.fileExists(atPath: mine.path) && FileManager.default.fileExists(atPath: later.path))
        #expect(home.backupFiles().count == 7)
        #expect(home.backupFiles().allSatisfy { $0.lastPathComponent.hasPrefix("verso-") })
    }

    @Test func aFailedBackupKeepsTheOnesBefore() throws {
        try fillWithBackups()
        let before = home.backupFiles()
        try damage(home.database, .replacedByText)
        #expect(throws: DatabaseError.self) { try self.home.backUp(force: true) }
        #expect(home.backupFiles() == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.backups.path).count == before.count, "and nothing half-made")
    }
}
