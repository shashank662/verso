import Foundation
import SQLite3
import Testing
@testable import VersoCore

@MainActor @Suite("Database")
final class DatabaseTests: HomeTest {
    private struct Stop: Error {}

    private func table() throws -> Database {
        let db = try Database(path: file("test.sqlite").path)
        try db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, a, b)")
        return db
    }
    private func rows(_ db: Database) throws -> [String] { try db.query("SELECT a FROM t ORDER BY id") { $0.text(0) } }

    @Test(arguments: [
        "", " ", "plain", "👩‍👩‍👧‍👦🇮🇳🕷️", "it's \"quoted\" `and` [so on]; DROP TABLE t; --", "%_\\?1 :name @x $y", "one\ntwo\r\nthree\ttab",
        "before\u{0}after", "\u{0}", "\u{0}\u{0}end", "e\u{301}", "\u{e9}", "नमस्ते", "\u{FEFF}mark", "\u{202E}backwards", "\u{10FFFF}",
    ])
    func textComesBackByteForByte(_ text: String) throws {
        let db = try table()
        let id = try db.insert("INSERT INTO t (a) VALUES (?)", text)
        let back = try #require(try db.first("SELECT a, typeof(a) FROM t WHERE id = ?", id) { ($0.text(0), $0.optionalText(0), $0.text(1)) })
        #expect(Array(back.0.utf8) == Array(text.utf8))
        #expect(back.1.map { Array($0.utf8) } == Array(text.utf8), "empty text must not turn into nothing")
        #expect(back.2 == "text")
        #expect(try db.first("SELECT COUNT(*) FROM t WHERE a = ?", text) { $0.int(0) } == 1)
    }

    @Test func hugeText() throws {
        let db = try table()
        let text = String(repeating: "नमस्ते 🕷️ ", count: 200_000)
        try db.insert("INSERT INTO t (a) VALUES (?)", text)
        #expect(try db.first("SELECT a FROM t") { $0.text(0) } == text)
    }

    @Test func numbersDatesAndBytes() throws {
        let db = try table()
        for value in [Int.max, .min, 0, -1] {
            #expect(try db.first("SELECT ?", value) { $0.int(0) } == value)
        }
        for value in [0.1, -0.0, .greatestFiniteMagnitude, .leastNonzeroMagnitude, .infinity, 1_766_500_000.123456] {
            #expect(try db.first("SELECT ?", value) { $0.double(0) } == value)
        }
        #expect(try db.first("SELECT ?", true) { $0.bool(0) } == true)
        #expect(try db.first("SELECT ?", false) { $0.bool(0) } == false)
        #expect(try db.first("SELECT ?", thisSecond) { $0.date(0) } == thisSecond)
        let bytes = Data((0...255).map(UInt8.init))
        #expect(try db.first("SELECT ?", bytes) { $0.data(0) } == bytes)
        #expect(try db.first("SELECT ? IS NULL", Data()) { $0.bool(0) } == false, "no bytes is not the same as nothing")
    }

    @Test func nothingStaysNothing() throws {
        let db = try table()
        #expect(try db.first("SELECT ?", Int?.none) { $0.optionalInt(0) } == .some(nil))
        #expect(try db.first("SELECT ?", Date?.none) { $0.optionalDate(0) } == .some(nil))
        #expect(try db.first("SELECT ?", String?.none) { $0.optionalText(0) } == .some(nil))
        #expect(try db.first("SELECT ?, ?, ?", Int?.some(0), Date?.some(Date(timeIntervalSince1970: 0)), String?.some("")) { row in
            row.optionalInt(0) == 0 && row.optionalDate(1) == Date(timeIntervalSince1970: 0) && row.optionalText(2) == ""
        } == true)
    }

    @Test func aStatementCannotBeReusedWithLeftovers() throws {
        let db = try table()
        try db.run("INSERT INTO t (a, b) VALUES (?, ?)", "first", "note")
        #expect(throws: DatabaseError.self) { try db.run("INSERT INTO t (a, b) VALUES (?, ?)", "second") }
        #expect(throws: DatabaseError.self) { try db.query("SELECT a FROM t WHERE id = ?", 1, 2) { $0.text(0) } }
        #expect(try rows(db) == ["first"])
    }

    @Test func aFailingReaderLeavesTheDatabaseUsable() throws {
        let db = try table()
        for i in 0..<10 { try db.run("INSERT INTO t (a) VALUES (?)", "\(i)") }
        #expect(throws: Stop.self) { try db.query("SELECT a FROM t") { row in if row.text(0) == "4" { throw Stop() } } }
        // A statement left half-read would block this.
        try db.execute("DROP TABLE t")
        #expect(throws: DatabaseError.self) { try rows(db) }
    }

    @Test func insertReturnsItsOwnIdDespiteTriggers() throws {
        let db = try table()
        try db.execute("""
            CREATE VIRTUAL TABLE words USING fts5(a);
            CREATE TRIGGER added AFTER INSERT ON t BEGIN INSERT INTO words (rowid, a) VALUES (new.id * 100, new.a); END;
            """)
        #expect(try db.insert("INSERT INTO t (a) VALUES (?)", "x") == 1)
        #expect(try db.insert("INSERT INTO t (a) VALUES (?)", "y") == 2)
        #expect(try db.run("UPDATE t SET b = 1") == 2)
        #expect(try db.run("DELETE FROM t WHERE id = 99") == 0)
    }

    // MARK: All or nothing

    @Test func aFailedTransactionLeavesNothingBehind() throws {
        let db = try table()
        #expect(throws: Stop.self) {
            try db.transaction {
                try db.run("INSERT INTO t (a) VALUES ('lost')")
                throw Stop()
            }
        }
        #expect(try rows(db) == [])
        _ = try db.transaction { try db.run("INSERT INTO t (a) VALUES ('kept')") }
        #expect(try rows(db) == ["kept"])
    }

    @Test func aFailedInnerTransactionTakesOnlyItselfDown() throws {
        let db = try table()
        try db.transaction {
            try db.run("INSERT INTO t (a) VALUES ('before')")
            #expect(throws: Stop.self) {
                try db.transaction {
                    try db.run("INSERT INTO t (a) VALUES ('half')")
                    _ = try db.transaction { try db.run("INSERT INTO t (a) VALUES ('deeper')") }
                    throw Stop()
                }
            }
            try db.run("INSERT INTO t (a) VALUES ('after')")
        }
        #expect(try rows(db) == ["before", "after"])
    }

    @Test func aFailedOuterTransactionTakesTheInnerOneWithIt() throws {
        let db = try table()
        #expect(throws: Stop.self) {
            try db.transaction {
                _ = try db.transaction { try db.run("INSERT INTO t (a) VALUES ('inner')") }
                throw Stop()
            }
        }
        #expect(try rows(db) == [])
    }

    @Test func aRefusedCommitIsUndone() throws {
        let db = try table()
        try db.execute("CREATE TABLE child (parent INTEGER REFERENCES t (id) DEFERRABLE INITIALLY DEFERRED)")
        #expect(throws: DatabaseError.self) {
            _ = try db.transaction { try db.run("INSERT INTO child VALUES (42)") }
        }
        #expect(try db.first("SELECT COUNT(*) FROM child") { $0.int(0) } == 0)
        _ = try db.transaction { try db.run("INSERT INTO t (a) VALUES ('fine')") }
        #expect(try rows(db) == ["fine"])
    }

    @Test func anotherConnectionNeverSeesHalfATransaction() throws {
        let db = try table(), other = try Database(path: db.path)
        try db.transaction {
            try db.run("INSERT INTO t (a) VALUES ('one')")
            #expect(try rows(other) == [])
            try db.run("INSERT INTO t (a) VALUES ('two')")
        }
        #expect(try rows(other) == ["one", "two"])
    }

    // MARK: Files

    @Test func openingSomethingElseFailsCleanly() throws {
        #expect(throws: DatabaseError.self) { try Database(path: self.home.root.path) }
        #expect(throws: DatabaseError.self) { try Database(path: self.file("no/such/folder/x.sqlite").path) }
        try Data("this is a letter, not a database. ".utf8 + Data(repeating: 65, count: 8000)).write(to: file("letter.txt"))
        let error = #expect(throws: DatabaseError.self) { try Database(path: self.file("letter.txt").path) }
        #expect(error?.isCorruption == true)
    }

    @Test func aClosedDatabaseSaysSoInsteadOfCrashing() throws {
        let db = try table()
        db.close()
        db.close()
        #expect(throws: DatabaseError.self) { try db.run("INSERT INTO t (a) VALUES ('x')") }
        #expect(throws: DatabaseError.self) { try db.execute("SELECT 1") }
        #expect(throws: DatabaseError.self) { try db.transaction { } }
        #expect(throws: DatabaseError.self) { try db.checkHealth() }
    }

    @Test func aSnapshotIncludesWhatIsStillInTheLog() throws {
        let db = try table()
        for i in 0..<500 { try db.run("INSERT INTO t (a) VALUES (?)", "row \(i)") }
        #expect(try #require(file("test.sqlite-wal").resourceValues(forKeys: [.fileSizeKey]).fileSize) > 0)
        let target = file("it's a copy 🕷️.sqlite").path
        try Database.snapshot(of: db.path, to: target)
        try Database.snapshot(of: db.path, to: target)    // replaces the earlier one
        #expect(try rows(Database(path: target)).count == 500)
        #expect(!FileManager.default.fileExists(atPath: target + ".partial"))
    }

    @Test func aFailedSnapshotLeavesNoDebris() throws {
        #expect(throws: DatabaseError.self) { try Database.snapshot(of: self.file("missing.sqlite").path, to: self.file("copy.sqlite").path) }
        try Data(repeating: 7, count: 50_000).write(to: file("junk.sqlite"))
        #expect(throws: DatabaseError.self) { try Database.snapshot(of: self.file("junk.sqlite").path, to: self.file("copy.sqlite").path) }
        let left = try FileManager.default.contentsOfDirectory(atPath: home.root.path).filter { $0.contains("copy") }
        #expect(left == [])
    }

    /// The promise in `Database.init`: a power cut must not lose a commit. On macOS that takes more than an ordinary sync.
    @Test func commitsAreFlushedAllTheWayToTheDisk() throws {
        let db = try table()
        #expect(try db.first("PRAGMA journal_mode") { $0.text(0) } == "wal")
        #expect(try db.first("PRAGMA synchronous") { $0.int(0) } == 2)
        #expect(try db.first("PRAGMA fullfsync") { $0.int(0) } == 1)
        #expect(try db.first("PRAGMA foreign_keys") { $0.int(0) } == 1)
    }

    /// Nobody can do anything with “SQLite error 13: database or disk is full”.
    @Test func aFailedSaveSaysWhatHelps() throws {
        let store = try openStore()
        try store.db.execute("PRAGMA query_only = ON")
        #expect(store.addIdea("Milk") == nil)
        #expect(store.problem == "That couldn’t be saved. Verso can’t write to its folder.")
        for code in [1, 5, 6, 8, 10, 11, 13, 14, 19, 26, 266, 1811] as [Int32] {
            let error = DatabaseError(code: code, message: "database disk image is malformed"), reason = error.plainReason
            #expect(!reason.contains("SQL") && !reason.contains("malformed") && reason.contains("(Code") == (error.knownReason == nil), "\(code): \(reason)")
        }
        // What Verso has to say itself is never replaced by a code.
        #expect(DatabaseError(code: 1, message: "It was left in place.", isPlain: true).plainReason == "It was left in place.")
        for (number, words) in [(ENOSPC, "full"), (EACCES, "can’t write"), (ENOENT, "can’t write"), (EIO, "didn’t answer")] {
            errno = number
            #expect(DatabaseError(file: "could not start the backup").plainReason.contains(words))
            #expect(POSIXError(.init(rawValue: number)!).plainReason.contains(words))
        }
        #expect(CheckProblem("Too long.").plainReason == "Too long." && CocoaError(.fileWriteOutOfSpace).plainReason.contains("full"))
    }
}
