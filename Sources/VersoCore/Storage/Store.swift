import Darwin
import Foundation
import Observation

/// Everything the app remembers. Reads and writes happen on the main actor: the database is small and local, so a read
/// takes microseconds and a write about a millisecond, and there is exactly one writer.
@MainActor @Observable
public final class Store {
    @ObservationIgnored public let home: Home
    @ObservationIgnored let db: Database
    @ObservationIgnored private var systemCalendar = Calendar.autoupdatingCurrent
    public var calendar: Calendar {
        get { systemCalendar.gregorian }
        set { systemCalendar = newValue }
    }
    /// Set when the database had to be restored from a backup, so the user can be told.
    @ObservationIgnored public let recoveryNote: String?
    /// A newer Verso made this database. Leave it and any work waiting for it untouched.
    @ObservationIgnored public let isReadOnly: Bool

    public internal(set) var ideas: [Idea] = []
    public internal(set) var projects: [Project] = []
    public internal(set) var columns: [BoardColumn] = []
    /// Open tasks, plus the ones finished in the last week. Older ones are in the history.
    public internal(set) var issues: [Issue] = []
    /// Everybody who has a task or had one, by name.
    public internal(set) var people: [String] = []
    /// Open reminders. Finished ones are in the history.
    public internal(set) var reminders: [Reminder] = []
    public internal(set) var watches: [Watch] = []
    public internal(set) var alerts: [Alert] = []
    /// The latest chats with assistants. What was said in them is read when one is opened.
    public internal(set) var chats: [Chat] = []
    /// Changes whenever the history does, so a view showing it knows to look again.
    public internal(set) var historyVersion = 0
    public internal(set) var notebookVersion = 0
    @ObservationIgnored var filingClips = Set<Int>()
    @ObservationIgnored var returningPins = Set<Int>()
    @ObservationIgnored var savingPictures = 0
    @ObservationIgnored var pictureCleanup: Task<Void, Error>?
    /// Checks whose outcome could not be saved. They still wait their turn, although the rows know nothing of it, or a full
    /// disk would turn into one request after another. Kept apart, because a failed write reads all rows again.
    @ObservationIgnored var postponed: [Int: (checked: Date?, next: Date)] = [:]
    /// A failed write, shown to the user instead of being swallowed.
    public var problem: String? { didSet { if problem != nil { problemVersion += 1 } } }
    /// Two different attempts can fail with exactly the same words.
    public private(set) var problemVersion = 0
    @ObservationIgnored var warnedAboutUnreadableWatch = false

    /// Called after anything that can change what should ring, and when.
    @ObservationIgnored public var remindersChanged: () -> Void = {}
    /// Called after a watch is added, edited, paused or removed.
    @ObservationIgnored public var watchesChanged: () -> Void = {}

    public init(home: Home = .standard) throws {
        self.home = home
        try home.prepare()
        let opened = try Self.open(home)
        db = opened.db
        recoveryNote = opened.note
        isReadOnly = try Schema.version(opened.db) > Schema.migrations.count
        if isReadOnly {
            problem = "A newer version of Verso saved this database. You can read it here. To make changes, update Verso."
        } else if try db.first("SELECT 1 FROM projects LIMIT 1", map: { $0.int(0) }) == nil {
            try insertProject(name: "Personal", key: "ME")
        }
        try reloadAll()
        if !isReadOnly {
            if recoveryNote == nil {
                pictureCleanup = Task.detached(priority: .utility) { try Pictures.cleanNotebook(home) }
            }
            Self.clearRepairs(home)
            home.clearPartials(in: home.inbox)
            home.clearPartials(in: home.backups)
        }
    }

    /// Opens the database. A damaged file is set aside, never deleted, and the newest good backup takes its place.
    private static func open(_ home: Home) throws -> (db: Database, note: String?) {
        let finished = repaired(home)
        let resuming = !FileManager.default.fileExists(atPath: home.database.path) && FileManager.default.fileExists(atPath: finished.path)
        let rebuilt = "Verso rebuilt the indexes from your saved data. The damaged file is kept next to the new one."
        if resuming {
            // A stop just after moving the main file can leave its old log in the way.
            try setAside(home)
            try FileManager.default.moveItem(at: finished, to: home.database)
        }
        let isMissing = !FileManager.default.fileExists(atPath: home.database.path)
        let isFirstStart = try !resuming && home.backupFiles().isEmpty && size(home.database.path + "-wal") == 0
            && !FileManager.default.contentsOfDirectory(atPath: home.root.path).contains { $0.hasPrefix("damaged-") && $0.hasSuffix(".sqlite") }
        // SQLite takes an empty or missing file for a new database, and deletes the log that is next to it. Unless this
        // is the first start, that would finish off what an accident such as a full disk began.
        if try size(home.database.path) > 0 || isFirstStart {
            do { return (try openHealthy(home, isNew: isFirstStart), resuming ? rebuilt : nil) } catch let error as DatabaseError where error.isCorruption {}
        }
        let what = isMissing ? "missing" : "damaged", kept = isMissing ? "" : " The damaged file is kept next to it."
        if !isMissing, try size(home.database.path) > 0, let repaired = try repair(home) {
            return (repaired, rebuilt)
        }
        try setAside(home)
        var trouble: (any Error)?
        for backup in home.backupFiles() {
            do {
                try FileManager.default.copyItem(at: backup, to: home.database)
                let db = try openHealthy(home), day = backup.deletingPathExtension().lastPathComponent.replacing("verso-", with: "")
                return (db, "The database was \(what), so the backup from \(day) was restored." + kept)
            } catch {
                for file in files(home.database) { try? FileManager.default.removeItem(at: file) }
                if (error as? DatabaseError)?.isCorruption != true { trouble = error }
            }
        }
        // There are backups, but something like a full disk is in the way. Starting afresh would look as if everything
        // was gone, and a week later the good backups really would be.
        if let trouble { throw trouble }
        return (try openHealthy(home, isNew: true), "The database was \(what) and there was no backup to go back to, so this is a fresh start." + kept)
    }

    /// VACUUM would also copy damaged pages from the search tables. Instead let a clean schema
    /// rebuild every index from the originals. Leave the old file in place until the copy checks out.
    private static func repair(_ home: Home) throws -> Database? {
        let copy = home.root.appending(path: ".repair-\(UUID()).sqlite")
        defer { for file in files(copy) { try? FileManager.default.removeItem(at: file) } }
        do {
            let original = try Database(reading: home.database.path)
            let version = try Schema.version(original)
            original.close()
            guard version > 0, version <= Schema.migrations.count else { return nil }
            do { try Schema.rebuild(version, from: home.database.path, to: copy.path) }
            catch let error as DatabaseError where error.isStorageFailure { throw error }
            catch { return nil }
        } catch let error as DatabaseError where error.isCorruption {
            return nil
        }
        // Only the checked, closed database gets this name. Either side of the next move is safe to restart.
        let finished = repaired(home)
        guard Darwin.rename(copy.path, finished.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try setAside(home)
        try FileManager.default.moveItem(at: finished, to: home.database)
        return try openHealthy(home)
    }

    private static func repaired(_ home: Home) -> URL { home.root.appending(path: "repaired.sqlite") }

    private static func clearRepairs(_ home: Home) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.root.path)) ?? []
        for name in names where name == repaired(home).lastPathComponent || name.wholeMatch(of: /\.repair-[A-Fa-f0-9-]{36}\.sqlite(?:-wal|-shm|-journal)?/) != nil {
            unlink(home.root.appending(path: name).path)
        }
    }

    private static func openHealthy(_ home: Home, isNew: Bool = false) throws -> Database {
        let db = try Database(opening: home.database.path)
        let version = try Schema.version(db)
        // A newer Verso may have changed the layout. Don't even change its journal mode.
        if version > Schema.migrations.count { try db.execute("PRAGMA query_only = ON"); return db }
        try db.prepareForWriting()
        try db.checkHealth()
        // Blank, although this is not the first start: what was in it has been lost.
        if version == 0, !isNew { throw DatabaseError(code: 11, message: "the database is blank") }
        do {
            if version > 0, version < Schema.migrations.count { try home.backUp(force: true) }
            try Schema.migrate(db)
        } catch let error as DatabaseError where error.isCorruption {
            // A failed backup or migration is no reason to replace a file which passed the health check.
            throw DatabaseError(code: 1, message: "The database couldn’t be updated. It was left in place.", isPlain: true)
        }
        return db
    }

    /// A database and the two files SQLite keeps next to it.
    private static func files(_ database: URL) -> [URL] { ["", "-wal", "-shm"].map { URL(filePath: database.path + $0) } }
    private static func size(_ path: String) throws -> Int {
        var info = stat()
        if stat(path, &info) == 0 { return Int(info.st_size) }
        if errno == ENOENT { return 0 }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static func setAside(_ home: Home) throws {
        func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
        var stamp = Int(Date.now.timeIntervalSince1970)
        func target() -> [URL] { files(home.root.appending(path: "damaged-\(stamp).sqlite")) }
        // Twice within a second is possible, and neither may replace the other.
        while target().contains(where: isThere) { stamp += 1 }
        for (from, to) in zip(files(home.database), target()) where isThere(from) { try FileManager.default.moveItem(at: from, to: to) }
    }

    public func reloadAll() throws {
        try loadProjects()
        try loadIdeas()
        try loadIssues()
        try loadReminders()
        try loadWatches()
        try loadAlerts()
        try loadChats()
        historyVersion += 1
        notebookVersion += 1
    }

    /// Runs a write, all or nothing. A failure is kept for the interface to show, and what is on screen goes back
    /// to what is really saved.
    @discardableResult
    func write<T>(_ body: () throws -> T) -> T? {
        guard !isReadOnly else { return nil }
        do { return try db.transaction(body) } catch {
            problem = "That couldn’t be saved. \(error.plainReason)" + (error.isPassing ? " Try again." : "")
            try? reloadAll()
            return nil
        }
    }

    // MARK: Settings

    public func setting(_ key: String) -> String? {
        try? db.first("SELECT value FROM settings WHERE key = ?", key) { $0.text(0) }
    }

    public func set(_ key: String, _ value: String?) {
        _ = setTogether([(key, value)])
    }

    /// The settings describe one choice. A failure leaves all of them as they were.
    public func setTogether(_ settings: [(String, String?)]) -> Bool {
        write {
            for (key, value) in settings {
                if let value { try db.run("INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value", key, value) }
                else { try db.run("DELETE FROM settings WHERE key = ?", key) }
            }
            return true
        } ?? false
    }

    // MARK: Labels

    /// "Quiz Platform" → "quiz-platform". Lower case, no spaces, no repeats.
    nonisolated public static func cleanLabels(_ labels: [String]) -> [String] {
        var seen = Set<String>()
        return labels.map { $0.lowercased().replacing(/[\s#,]+/, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    nonisolated static func packed(_ labels: [String]) -> String { cleanLabels(labels).joined(separator: " ") }
    nonisolated static func unpacked(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

    /// Every label in use, most used first.
    public var allLabels: [String] {
        mostUsed([ideas.map(\.labels), issues.map(\.labels), reminders.map(\.labels), watches.map(\.labels)].joined().joined()).map(\.0)
    }

    /// Check the raw text before looking for labels or dates. Even one written character can contain
    /// arbitrarily many combining marks, so count Unicode scalars, with a quick exit for very large drops.
    nonisolated public static func fits(_ text: String) -> Bool {
        let limit = 50_000
        if text.utf8.count <= limit { return true }
        return text.utf8.count <= 4 * limit && text.unicodeScalars.count <= limit
    }

    /// The caller can distinguish a refusal from a failed write before doing any parsing.
    public func accepts(_ text: String, as kind: String = "idea") -> Bool {
        guard !Self.fits(text) else { return true }
        problem = "That’s too long for one \(kind). Save it as a file and use a link instead."
        return false
    }

    // MARK: Ideas

    func loadIdeas() throws {
        ideas = try db.query("""
            SELECT id, kind, body, audio_file, duration, peaks, transcript, pinned, labels, created_at FROM ideas
            WHERE deleted_at IS NULL AND done_at IS NULL ORDER BY pinned DESC, created_at DESC, id DESC
            """) {
            Idea(id: $0.int(0), kind: Idea.Kind(rawValue: $0.text(1)) ?? .text, body: $0.text(2), audioFile: $0.optionalText(3), duration: $0.double(4),
                 peaks: Array($0.data(5)), transcript: Idea.Transcript(rawValue: $0.text(6)) ?? .none, pinned: $0.bool(7),
                 labels: Self.unpacked($0.text(8)), createdAt: $0.date(9))
        }
    }

    func insertIdea(_ body: String, labels: [String], now: Date) throws -> Int {
        try db.insert("INSERT INTO ideas (kind, body, labels, created_at) VALUES ('text', ?, ?, ?)", body, Self.packed(labels), now)
    }

    @discardableResult
    public func addIdea(_ text: String, labels: [String] = [], now: Date = .now) -> Int? {
        guard accepts(text) else { return nil }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        return write {
            let id = try insertIdea(body, labels: labels, now: now)
            try loadIdeas()
            return id
        }
    }

    @discardableResult
    public func addVoice(file: String, duration: Double, peaks: [UInt8], labels: [String] = [], now: Date = .now) -> Int? {
        write {
            let id = try db.insert("INSERT INTO ideas (kind, audio_file, duration, peaks, transcript, labels, created_at) VALUES ('voice', ?, ?, ?, 'pending', ?, ?)",
                                   file, duration, Data(peaks), Self.packed(labels), now)
            try loadIdeas()
            return id
        }
    }

    /// Returns false when it could not be saved.
    @discardableResult
    public func editIdea(_ id: Int, body: String) -> Bool {
        guard accepts(body) else { return false }
        return write {
            try db.run("UPDATE ideas SET body = ? WHERE id = ?", body.trimmingCharacters(in: .whitespacesAndNewlines), id)
            try loadIdeas()
            return true
        } ?? false
    }

    @discardableResult
    public func setIdeaLabels(_ id: Int, _ labels: [String]) -> Bool {
        write { try db.run("UPDATE ideas SET labels = ? WHERE id = ?", Self.packed(labels), id); try loadIdeas(); return true } ?? false
    }

    /// `text` is what was heard. Words typed in the meantime are worth more, even when the idea is already finished or deleted.
    public func setTranscript(_ id: Int, _ state: Idea.Transcript, text: String? = nil) {
        write {
            if let text {
                try db.run("UPDATE ideas SET transcript = ?, body = CASE WHEN body = '' THEN ? ELSE body END WHERE id = ?", state.rawValue, text, id)
                try nameHistory(ofVoice: id, text)
            } else { try db.run("UPDATE ideas SET transcript = ? WHERE id = ?", state.rawValue, id) }
            try loadIdeas()
        }
    }

    public func setPinned(_ id: Int, _ pinned: Bool) {
        write { try db.run("UPDATE ideas SET pinned = ? WHERE id = ?", pinned, id); try loadIdeas() }
    }

    /// Done has recordings too. Walk forward by id so that a failed save never retries the same file in a loop.
    public func nextPendingRecording(after id: Int) -> (id: Int, file: String)? {
        guard !isReadOnly else { return nil }
        do {
            return try db.first("""
                SELECT id, audio_file FROM ideas WHERE id > ? AND transcript = 'pending'
                AND deleted_at IS NULL AND audio_file IS NOT NULL ORDER BY id LIMIT 1
                """, id) { ($0.int(0), $0.text(1)) }
        } catch {
            problem = "Unfinished voice notes couldn’t be checked. Verso will try again next time."
            return nil
        }
    }

    /// A failed read must not make every recording look like an orphan.
    public func knownRecordings() -> Set<String>? {
        guard !isReadOnly else { return nil }
        do {
            return Set(try db.query("SELECT audio_file FROM ideas WHERE audio_file IS NOT NULL UNION SELECT file FROM discarded_recordings") { $0.text(0) })
        } catch {
            problem = "Recordings couldn’t be checked. They were left in place."
            return nil
        }
    }

    /// A cancelled recording was never filed. Remember it only if it couldn't be removed.
    public func discardRecording(_ file: String) {
        guard !isReadOnly, file.hasPrefix("recording-"), file.hasSuffix(".aac") else { return }
        guard !VoiceFiles.remove(file, in: home.voice, keeping: []) else { return }
        write { try db.run("INSERT OR IGNORE INTO discarded_recordings (file) VALUES (?)", file) }
        problem = "A cancelled recording couldn’t be removed."
    }

    private func removeDiscardedRecordings() {
        write {
            let pending = try db.query("SELECT file FROM discarded_recordings") { $0.text(0) }
            guard !pending.isEmpty else { return }
            let needed = Set(try db.query("SELECT audio_file FROM ideas WHERE audio_file IS NOT NULL") { $0.text(0) })
            for file in pending {
                guard VoiceFiles.remove(file, in: home.voice, keeping: needed) else {
                    problem = "A deleted recording couldn’t be removed. Verso will try again later."
                    continue
                }
                try db.run("DELETE FROM discarded_recordings WHERE file = ?", file)
            }
        }
    }

    // MARK: Deleting, with undo

    public enum Item: Hashable, Sendable {
        case idea(Int), issue(Int), reminder(Int)
        var table: String { switch self { case .idea: "ideas"; case .issue: "issues"; case .reminder: "reminders" } }
        var kind: HistoryEntry.Kind { switch self { case .idea: .idea; case .issue: .issue; case .reminder: .reminder } }
        var id: Int { switch self { case .idea(let id), .issue(let id), .reminder(let id): id } }
    }

    /// Hides an item. It can be brought back for 30 days. Returns false when that could not be saved.
    @discardableResult
    public func delete(_ item: Item, now: Date = .now) -> Bool { setDeleted(item, now) }
    @discardableResult
    public func restore(_ item: Item) -> Bool { setDeleted(item, nil) }

    private func setDeleted(_ item: Item, _ when: Date?) -> Bool {
        guard write({ try applyDeletion(item, at: when) }) != nil else { return false }
        remindersChanged()
        return true
    }

    /// The caller owns the transaction and tells the scheduler after it commits.
    func applyDeletion(_ item: Item, at when: Date?) throws {
        try markDeletion(item, at: when)
        switch item {
        case .idea: try loadIdeas()
        case .issue: try loadIssues(); try loadReminders()
        case .reminder: try loadReminders()
        }
    }

    /// A batch of tasks shares a single reload.
    func markDeletion(_ item: Item, at when: Date?) throws {
        if case .issue(let id) = item {
            // A reminder attached to a task leaves and returns with it. One that was deleted on its own stays deleted.
            if let when { try db.run("UPDATE reminders SET deleted_at = ? WHERE issue_id = ? AND deleted_at IS NULL", when, id) }
            else { try db.run("UPDATE reminders SET deleted_at = NULL WHERE issue_id = ? AND deleted_at = (SELECT deleted_at FROM issues WHERE id = ?)", id, id) }
        }
        // The first deletion counts, so that the reminders above still match it.
        try db.run("UPDATE \(item.table) SET deleted_at = ? WHERE id = ? AND (deleted_at IS NULL OR ? IS NULL)", when, item.id, when)
    }

    /// Clears out what was deleted over 30 days ago, along with old alerts and measurements. Finished items stay for as long as they are in Done.
    public func tidy(now: Date = .now) {
        let cutoff = now.addingTimeInterval(-30 * 86400)
        var expiredPictures: [String] = []
        let done: Void? = write {
            try retireOrphans(now: now)
            // Retire the recording with the row, even if the app exits before it can remove the file.
            try db.run("INSERT OR IGNORE INTO discarded_recordings (file) SELECT audio_file FROM ideas WHERE deleted_at < ? AND audio_file IS NOT NULL", cutoff)
            // A reminder that was brought back on its own, or deleted later on, outlives the task it came with.
            try db.run("UPDATE reminders SET issue_id = NULL WHERE (deleted_at IS NULL OR deleted_at >= ?) AND issue_id IN (SELECT id FROM issues WHERE deleted_at < ?)", cutoff, cutoff)
            // A locked Keychain can outlast the month. Keep the id until its token is gone.
            try db.run("DELETE FROM watches WHERE deleted_at < ? AND header_version = 0", cutoff)
            expiredPictures = try db.query("""
                SELECT t.file FROM blocks t LEFT JOIN pages p ON p.id = t.page_id
                LEFT JOIN chapters c ON c.id = p.chapter_id LEFT JOIN books b ON b.id = c.book_id
                WHERE t.file IS NOT NULL AND (t.deleted_at < ? OR p.deleted_at < ? OR c.deleted_at < ? OR b.deleted_at < ?)
                """, cutoff, cutoff, cutoff, cutoff) { $0.text(0) }
            for table in ["ideas", "reminders", "issues", "chats", "books", "chapters", "pages", "blocks"] { try db.run("DELETE FROM \(table) WHERE deleted_at < ?", cutoff) }
            try db.run("DELETE FROM alerts WHERE (seen = 1 OR silent = 1) AND id NOT IN (SELECT id FROM alerts ORDER BY created_at DESC, id DESC LIMIT ?)", Self.unreadLimit)
            try db.run("DELETE FROM samples WHERE at < ?", now.addingTimeInterval(-90 * 86400))
            try db.run("DELETE FROM received WHERE at < ?", cutoff)
            try loadIssues()
            try loadReminders()
            try loadAlerts()
            try loadChats()
        }
        // Only once the rows are really gone, so a failed write never orphans a recording.
        if done != nil {
            removeDiscardedRecordings()
            for name in expiredPictures { Pictures.remove(name, in: home.notebook) }
        }
    }

    // MARK: Search

    public struct Hits: Hashable, Sendable {
        public var ideas: Set<Int> = [], issues: Set<Int> = [], reminders: Set<Int> = []
        public var corrections: [String: [String]] = [:]
    }

    nonisolated static func words(_ text: String) -> [String] { text.split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// Finds items containing every word, matching the start of words: "quiz pre" finds "preload the quiz".
    /// nil means there was nothing to search for.
    public func search(_ text: String, corrections supplied: [String: [String]]? = nil) -> Hits? {
        let words = Self.words(text)
        guard !words.isEmpty else { return nil }
        let changes = supplied ?? corrections(words)
        var hits = found(words, changes)
        hits.corrections = changes
        // Task keys such as "ME-12" are built from two columns, so the index does not know them. The number is what
        // counts: all keys in a project start with the same letters, so those alone would list every task.
        for i in words.indices.filter({ words[$0].allSatisfy(\.isNumber) }).prefix(3) {
            var rest = words
            rest.remove(at: i)
            let withRest = rest.isEmpty ? nil : found(rest, changes).issues
            // In "me-12 login" the "me" belongs to the key, in "meeting 12" it is a word like any other.
            let letters = i > 0 ? rest.remove(at: i - 1).uppercased() : nil
            let withoutLetters = rest.isEmpty ? nil : found(rest, changes).issues
            for issue in issues {
                let key = issue.key.split(separator: "-")
                guard key.count == 2, key[1].hasPrefix(words[i]) else { continue }
                // nil means there is nothing else to match.
                let others = letters.map { $0 == key[0] } == true ? withoutLetters : withRest
                if others?.contains(issue.id) ?? true { hits.issues.insert(issue.id) }
            }
        }
        return hits
    }

    /// Everything with these words in it, each matching the start of a word. Somebody's name counts like a word of their tasks.
    private func found(_ words: [String], _ changes: [String: [String]]) -> Hits {
        var hits = indexed(words, changes)
        for (person, rest) in people(in: words) {
            let others = rest.isEmpty ? nil : indexed(rest, changes).issues
            hits.issues.formUnion(issues.filter { $0.person == person && others?.contains($0.id) ?? true }.map(\.id))
        }
        return hits
    }

    /// What the full-text index finds for these words, each matching the start of a word.
    private func indexed(_ words: [String], _ changes: [String: [String]]) -> Hits {
        var hits = Hits()
        guard let query = SearchIndex.query(words, changes) else { return hits }
        for row in (try? db.query("SELECT rowid FROM search WHERE search MATCH ? AND rowid % 4 < 3", query, map: { $0.int(0) })) ?? [] {
            switch row % 4 {
            case 0: hits.ideas.insert(row / 4)
            case 1: hits.issues.insert(row / 4)
            default: hits.reminders.insert(row / 4)
            }
        }
        return hits
    }
}
