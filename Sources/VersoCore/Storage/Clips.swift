import CryptoKit
import Foundation
import Observation
import SQLite3

/// Its own file, never attached to a connection that writes backups, history or settings.
@MainActor @Observable
public final class Clips {
    public struct Limits: Equatable, Sendable {
        public let days: Int?
        public let count, pictureBytes: Int

        /// nil keeps copies until a size limit is reached.
        public init(days: Int? = 7, count: Int = 200, pictureBytes: Int = 500_000_000) {
            self.days = days.map { max(1, $0) }
            self.count = max(1, min(1000, count))
            self.pictureBytes = max(0, min(500_000_000, pictureBytes))
        }
    }

    public nonisolated static let textLimit = Copied.textLimit
    public let home: Home
    public let recovered: Bool
    public private(set) var version = 0
    public private(set) var limits: Limits
    let archive: ClipArchive
    @ObservationIgnored private var writing = 0
    public nonisolated static let undoSeconds = 5
    @ObservationIgnored var waitForUndo: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(Clips.undoSeconds)) }

    public init(home: Home, limits: Limits = .init(), now: Date = .now) async throws {
        self.home = home
        self.limits = limits
        archive = try await ClipArchive.open(home, limits, now)
        recovered = archive.recovered
    }

    public func list(after last: Clip? = nil, limit: Int = 50) async throws -> [Clip] {
        try await archive.list(last, limit)
    }

    /// Keep large pieces of code out of the scrolling list. Fetch the full row by id for every action.
    public func previews(after last: Clip? = nil, limit: Int) async throws -> [Clip] {
        try await archive.list(last, limit, previews: true)
    }

    public func clip(_ id: Int) async throws -> Clip? { try await archive.clip(id) }
    public func picture(_ id: Int) async throws -> Data { try await archive.picture(id) }

    @discardableResult
    public func add(kind: Clip.Kind = .text, text: String = "", language: String = "", app: String = "", bundleID: String = "",
                    picture: Data? = nil, width: Int = 0, height: Int = 0, words: String = "", needsWords: Bool = false, formats: CopyFormats = .init(), now: Date = .now) async throws -> Clip {
        guard writing < 4 else { throw CheckProblem("Let the last copies finish saving and try again.") }
        writing += 1
        defer { writing -= 1 }
        let entry = Clip(id: 0, kind: kind, text: text, language: language, app: app, bundleID: bundleID, file: nil,
                         width: width, height: height, bytes: picture?.count ?? text.utf8.count, createdAt: now, words: words, needsWords: needsWords && picture != nil && words.isEmpty,
                         formats: formats, fileCount: formats.files.count)
        let stored = try await archive.add(entry, picture)
        version += 1
        return stored
    }

    package enum Imported: Sendable {
        case alreadyHere, outsideLimits
        case widen(count: Int, oldest: Date)
        case added(displaced: Int)
    }

    @ObservationIgnored private var imported = false

    package func bringOver(_ copy: Copied, date: Date, isGuess: Bool = false, readPictures: Bool, now: Date) async throws -> Imported {
        let (result, changed) = try await archive.bringOver(copy, date, isGuess, readPictures, now)
        if changed { imported = true }
        return result
    }

    package func publishImport() {
        guard imported else { return }
        imported = false
        version += 1
    }

    /// A copy made here keeps the original app, language and recognised words.
    @discardableResult
    public func recopy(_ id: Int, now: Date = .now) async throws -> Clip {
        let copy = try await archive.recopy(id, now)
        version += 1
        return copy
    }

    public func setLanguage(_ language: CodeKind.Language?, for id: Int) async throws {
        try await archive.setLanguage(language, id)
        version += 1
    }

    public func unreadPictures() async throws -> [Int] { try await archive.unreadPictures() }

    public func setWords(_ words: String, for id: Int) async throws {
        if try await archive.setWords(words, id) { version += 1 }
    }

    public func delete(_ id: Int, now: Date = .now) async throws {
        try await remove(id, undoAt: now)
    }

    func remove(_ id: Int, undoAt now: Date?) async throws {
        try await archive.remove(id, undoAt: now, wait: waitForUndo)
        version += 1
    }

    @discardableResult
    public func undoDelete(_ id: Int, now: Date = .now) async throws -> Bool {
        guard try await archive.undo(id, now) else { return false }
        version += 1
        return true
    }

    public func clear() async throws {
        defer { version += 1 }
        try await archive.clear()
    }

    public func prune(_ limits: Limits? = nil, now: Date = .now) async throws {
        let chosen = limits ?? self.limits
        try await archive.prune(chosen, now)
        self.limits = chosen
        version += 1
    }
}

/// One writer. A large screenshot, its digest and its index never wait on the main actor.
actor ClipArchive {
    private(set) var db: Database
    let recovered: Bool
    private let folder: URL
    private var limits: Clips.Limits
    private var pruning = 0
    // Independent five-second windows. Never persist the bytes of a deleted copy.
    private var deleted: [Int: (clip: Clip, data: Data?, until: Date, expiry: Task<Void, Never>)] = [:]

    @concurrent static func open(_ home: Home, _ limits: Clips.Limits, _ now: Date) async throws -> ClipArchive {
        try Pictures.prepare(home.clips)
        var directory = home.clips, attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        let folder = home.clips.appending(path: "Pictures", directoryHint: .isDirectory)
        try Pictures.prepare(folder)
        let path = home.clips.appending(path: "clips.sqlite").path
        let archive: ClipArchive
        do {
            archive = try ClipArchive(path, folder, limits, recovered: false)
        } catch let error as DatabaseError where error.isCorruption {
            try removeDamaged(in: home.clips, before: .distantFuture)
            let saved = home.clips.appending(path: "damaged-\(UUID()).sqlite").path
            for suffix in ["", "-journal", "-wal", "-shm"] where FileManager.default.fileExists(atPath: path + suffix) {
                try FileManager.default.moveItem(atPath: path + suffix, toPath: saved + suffix)
            }
            archive = try ClipArchive(path, folder, limits, recovered: true)
        }
        try await archive.heal(now)
        return archive
    }

    private init(_ path: String, _ folder: URL, _ limits: Clips.Limits, recovered: Bool) throws {
        self.folder = folder
        self.limits = limits
        self.recovered = recovered
        db = try Self.database(path)
    }

    private static func database(_ path: String) throws -> Database {
        let db = try Database(opening: path)
        let version = try Schema.version(db)
        guard version <= 2 else { throw CheckProblem("Update Verso to read the clipboard.") }
        // A WAL could still hold the old text after a deletion. FTS also keeps old terms unless told otherwise.
        // Encrypted, the old text is safe there, and an ordinary journal would not be encrypted.
        try db.execute("""
            PRAGMA journal_mode = \(db.isSealed ? "WAL" : "DELETE");
            PRAGMA synchronous = FULL;
            PRAGMA fullfsync = ON;
            PRAGMA secure_delete = ON;
            PRAGMA temp_store = MEMORY;
            PRAGMA cache_size = -1024;
            """)
        try db.checkHealth()
        if version == 0 {
            try db.transaction { try db.execute(Self.schema) }
        }
        guard try db.first("""
            SELECT COUNT(*) FROM sqlite_schema WHERE name IN
            ('clips', 'clip_index', 'clip_words', 'clip_added', 'clip_read', 'clip_removed')
            """, map: { $0.int(0) }) == 6 else { throw DatabaseError(code: SQLITE_CORRUPT, message: "The clipboard is incomplete.") }
        if try db.first("SELECT 1 FROM pragma_table_info('clips') WHERE name = 'needs_words'", map: { $0.int(0) }) == nil {
            try db.execute("ALTER TABLE clips ADD COLUMN needs_words INTEGER NOT NULL DEFAULT 0")
        }
        if version < 2 {
            try db.transaction {
                try db.execute(CopyFormats.migration("clips"))
                try db.execute("PRAGMA user_version = 2")
            }
        }
        try db.execute("INSERT INTO clip_index(clip_index) VALUES('integrity-check')")
        return db
    }

    deinit { for entry in deleted.values { entry.expiry.cancel() } }

    static let schema = """
        CREATE TABLE clips (
            id INTEGER PRIMARY KEY AUTOINCREMENT, digest BLOB NOT NULL UNIQUE, kind TEXT NOT NULL,
            text TEXT NOT NULL, language TEXT NOT NULL, app TEXT NOT NULL, bundle_id TEXT NOT NULL,
            file TEXT UNIQUE, width INTEGER NOT NULL, height INTEGER NOT NULL, bytes INTEGER NOT NULL,
            created_at REAL NOT NULL, words TEXT NOT NULL, needs_words INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX clips_by_date ON clips (created_at DESC, id DESC);
        CREATE VIRTUAL TABLE clip_index USING fts5(text, parts, info, pinned UNINDEXED, stamp UNINDEXED,
            tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3');
        INSERT INTO clip_index(clip_index, rank) VALUES('secure-delete', 1);
        CREATE VIRTUAL TABLE clip_words USING fts5vocab(clip_index, 'row');
        CREATE TRIGGER clip_added AFTER INSERT ON clips BEGIN
            INSERT INTO clip_index(rowid, text, parts, info, pinned, stamp)
            VALUES (new.id, new.text || new.words, code_parts(new.text || new.words), new.language || ' ' || new.app, 0, new.created_at);
        END;
        CREATE TRIGGER clip_read AFTER UPDATE OF words ON clips BEGIN
            UPDATE clip_index SET text = new.words, parts = code_parts(new.words) WHERE rowid = new.id;
        END;
        CREATE TRIGGER clip_removed AFTER DELETE ON clips BEGIN DELETE FROM clip_index WHERE rowid = old.id; END;
        PRAGMA user_version = 1;
        """

    private static let fields = "id, kind, text, language, app, bundle_id, file, width, height, bytes, created_at, words, needs_words, rtf, html, addresses, file_count"

    private static func row(_ r: Row) -> Clip {
        Clip(id: r.int(0), kind: Clip.Kind(rawValue: r.text(1)) ?? .text, text: r.text(2), language: r.text(3), app: r.text(4),
             bundleID: r.text(5), file: r.optionalText(6), width: r.int(7), height: r.int(8), bytes: r.int(9), createdAt: r.date(10), words: r.text(11), needsWords: r.bool(12),
             formats: CopyFormats.read(r, at: 13), fileCount: r.int(16))
    }

    func list(_ last: Clip?, _ limit: Int, previews: Bool = false) throws -> [Clip] {
        let fields = previews ? "id, kind, substr(text, 1, 220), language, app, bundle_id, file, width, height, bytes, created_at, substr(words, 1, 100), needs_words, NULL, NULL, NULL, file_count" : Self.fields
        return try db.query("""
            SELECT \(fields) FROM clips WHERE ? IS NULL OR (created_at, id) < (?, ?)
            ORDER BY created_at DESC, id DESC LIMIT ?
            """, last?.id, last?.createdAt, last?.id, min(previews ? 1000 : 100, max(0, limit)), map: Self.row)
    }

    func clip(_ id: Int) throws -> Clip? {
        try db.first("SELECT \(Self.fields) FROM clips WHERE id = ?", id, map: Self.row)
    }

    func picture(_ id: Int) throws -> Data {
        guard let clip = try clip(id), let file = clip.file else { throw CheckProblem("That picture is no longer here.") }
        let data = try Pictures.read(file, in: folder)
        guard data.count == clip.bytes else { throw CheckProblem("The picture is incomplete.") }
        return data
    }

    private func heal(_ now: Date) async throws {
        let pictures = try db.query("SELECT id, file, bytes FROM clips WHERE file IS NOT NULL") { ($0.int(0), $0.text(1), $0.int(2)) }
        var kept = Set<String>()
        try db.transaction {
            for (id, name, bytes) in pictures {
                if bytes > 0, bytes <= Pictures.limit, Pictures.size(name, in: folder) == bytes {
                    kept.insert(name)
                } else {
                    try db.run("DELETE FROM clips WHERE id = ?", id)
                }
            }
        }
        try await prune(limits, now)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !kept.contains(name) {
            Pictures.remove(name, in: folder)
        }
    }

    private static func digest(_ addresses: Data, _ picture: Data?, _ text: String) -> Data {
        var hash = SHA256()
        hash.update(data: Data([!addresses.isEmpty ? 2 : picture == nil ? 0 : 1]))
        hash.update(data: !addresses.isEmpty ? addresses : picture ?? Data(text.utf8))
        return Data(hash.finalize())
    }

    /// Reusing a historical copy must neither reset the clock nor replace a person's edits.
    func bringOver(_ copy: Copied, _ date: Date, _ isGuess: Bool, _ read: Bool, _ now: Date) throws -> (Clips.Imported, Bool) {
        try Task.checkCancellation()
        let old: (Int, Date)?
        if copy.formats.files.isEmpty {
            let digest = Self.digest(Data(), copy.picture, copy.text)
            old = try db.first("SELECT id, created_at FROM clips WHERE digest = ?", digest) { ($0.int(0), $0.date(1)) }
        } else if let id = try copy.formats.matchFiles(in: db, pins: false), let clip = try clip(id) {
            old = (id, clip.createdAt)
        } else { old = nil }
        if let old {
            // Converting between the 2001 and Unix epochs can lose a fraction of a microsecond.
            let newer = !isGuess && date.timeIntervalSince(old.1) > 0.000001
            if newer { try db.run("UPDATE clips SET created_at = ? WHERE id = ?", date, old.0) }
            return (.alreadyHere, newer)
        }
        let count = try db.first("SELECT count(*) FROM clips") { $0.int(0) } ?? 0
        let oldest = try db.first("SELECT created_at FROM clips ORDER BY created_at LIMIT 1") { $0.date(0) }
        if count >= 1000, let oldest, date <= oldest { return (.outsideLimits, false) }
        if let picture = copy.picture {
            let newer = try db.first("SELECT sum(bytes) FROM clips WHERE file IS NOT NULL AND created_at >= ?", date) { $0.int(0) } ?? 0
            if picture.count > limits.pictureBytes - newer { return (.outsideLimits, false) }
        }
        let first = min(oldest ?? date, date)
        if count >= limits.count && limits.count < 1000 || limits.days.map({ first <= now - Double($0) * 86400 }) == true {
            return (.widen(count: count + 1, oldest: first), false)
        }
        let entry = Clip(id: 0, kind: Clip.Kind(rawValue: copy.kind.rawValue) ?? .text, text: copy.text,
                         language: copy.language ?? "", app: copy.app ?? "", bundleID: copy.bundleID ?? "", file: nil,
                         width: copy.width ?? 0, height: copy.height ?? 0, bytes: copy.picture?.count ?? copy.text.utf8.count,
                         createdAt: date, words: "", needsWords: read && copy.picture != nil, formats: copy.formats,
                         fileCount: copy.formats.files.count)
        _ = try add(entry, copy.picture, restoringAt: now)
        let after = try db.first("SELECT count(*) FROM clips") { $0.int(0) } ?? count + 1
        return (.added(displaced: count + 1 - after), true)
    }

    func add(_ entry: Clip, _ picture: Data?, restoringAt now: Date? = nil) throws -> Clip {
        guard entry.text.utf8.count <= Clips.textLimit, entry.words.utf8.count <= Clips.textLimit,
              entry.language.utf8.count <= 256, entry.app.utf8.count <= 4096, entry.bundleID.utf8.count <= 4096,
              (entry.kind == .image) == (picture != nil), entry.width >= 0, entry.height >= 0,
              entry.height <= Copied.pixelLimit / max(1, entry.width), entry.width <= Copied.pixelLimit,
              entry.kind == .image ? entry.text.isEmpty : entry.words.isEmpty && !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CheckProblem("Choose a smaller picture or a piece of text.")
        }
        if let picture, picture.count > min(limits.pictureBytes, Pictures.limit) { throw CheckProblem("Choose a smaller picture.") }
        let addresses = try entry.formats.addresses()
        guard entry.fileCount == entry.formats.files.count else { throw CheckProblem("The file list is incomplete.") }
        let digest = Self.digest(addresses, picture, entry.text)
        let old = try db.first("SELECT \(Self.fields) FROM clips WHERE digest = ?", digest, map: Self.row)
        if old != nil && entry.id != 0 { throw CheckProblem("That copy is here already.") }
        var file = old?.file
        if let picture, old.flatMap({ try? self.picture($0.id) }) != picture {
            file = try Pictures.save(picture, in: folder)
        }
        do {
            let (stored, removed) = try db.transaction {
                if let old { try db.run("DELETE FROM clips WHERE id = ?", old.id) }
                if now == nil { try correctClock(entry.createdAt) }
                let words = entry.words.isEmpty ? old?.words ?? "" : entry.words
                let id = try db.insert("""
                    INSERT INTO clips (id, digest, kind, text, language, app, bundle_id, file, width, height, bytes, created_at, words, needs_words, rtf, html, addresses, file_count)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, entry.id == 0 ? nil : entry.id, digest, entry.kind.rawValue, entry.text, entry.language, entry.app, entry.bundleID, file,
                    entry.width, entry.height, entry.bytes, entry.createdAt, words, words.isEmpty && entry.needsWords,
                    entry.formats.rtf, entry.formats.html, addresses, entry.fileCount)
                let removed = try trim(limits, now ?? entry.createdAt, batch: pruning > 0 ? 8 : -1)
                guard let saved = try clip(id) else { throw CheckProblem("That copy is outside the clipboard limits.") }
                return (saved, removed)
            }
            discard(removed.compactMap { $0 })
            if let prior = old?.file, prior != file { Pictures.remove(prior, in: folder) }
            return stored
        } catch {
            if let file, file != old?.file { Pictures.remove(file, in: folder) }
            throw error
        }
    }

    // An earlier clock must not leave the clipboard full of future entries.
    private func correctClock(_ now: Date) throws {
        guard let newest = try db.first("SELECT created_at FROM clips ORDER BY created_at DESC LIMIT 1", map: { $0.date(0) }),
              newest > now else { return }
        try db.run("UPDATE clips SET created_at = created_at - ? WHERE created_at > ?", newest.timeIntervalSince(now) + 1, now)
    }

    func recopy(_ id: Int, _ now: Date) throws -> Clip {
        let (copy, removed) = try db.transaction {
            try correctClock(now)
            // Preserve a strict order even if two copies share the same tick.
            try db.run("""
                UPDATE clips SET created_at = max(?, (SELECT max(created_at) FROM clips) + 0.000001) WHERE id = ?
                """, now, id)
            guard let copy = try clip(id) else { throw CheckProblem("That copy is no longer here.") }
            return (copy, try trim(limits, now, batch: pruning > 0 ? 8 : -1))
        }
        discard(removed.compactMap { $0 })
        return copy
    }

    func setLanguage(_ language: CodeKind.Language?, _ id: Int) throws {
        let name = language?.rawValue ?? ""
        try db.transaction {
            guard try db.run("UPDATE clips SET language = ?, kind = ? WHERE id = ? AND file IS NULL",
                             name, language == nil ? "text" : "code", id) == 1 else { throw CheckProblem("That copy is no longer here.") }
            try db.run("UPDATE clip_index SET info = ? || ' ' || (SELECT app FROM clips WHERE id = ?) WHERE rowid = ?", name, id, id)
        }
    }

    func unreadPictures() throws -> [Int] {
        try db.query("SELECT id FROM clips WHERE needs_words = 1 ORDER BY id LIMIT 1000") { $0.int(0) }
    }

    func setWords(_ words: String, _ id: Int) throws -> Bool {
        guard words.utf8.count <= Clips.textLimit else { throw CheckProblem("The words are too long.") }
        return try db.run("UPDATE clips SET words = ?, needs_words = 0 WHERE id = ? AND file IS NOT NULL", words, id) == 1
    }

    func remove(_ id: Int, undoAt now: Date?, wait: @escaping @Sendable () async -> Void) throws {
        guard let original = try clip(id) else { throw CheckProblem("That copy is no longer here.") }
        let data = now != nil && original.file != nil ? try? picture(id) : nil
        try db.run("DELETE FROM clips WHERE id = ?", id)
        if let name = original.file { Pictures.remove(name, in: folder) }
        if let now {
            guard original.file == nil || data != nil else { return }
            let expiry = Task { [weak self] in
                await wait()
                await self?.expire(id)
            }
            deleted[id] = (original, data, now + Double(Clips.undoSeconds), expiry)
        }
    }

    private func expire(_ id: Int) {
        guard !Task.isCancelled else { return }
        deleted.removeValue(forKey: id)?.expiry.cancel()
    }

    func undo(_ id: Int, _ now: Date) throws -> Bool {
        guard let entry = deleted[id], now < entry.until else { return false }
        _ = try add(entry.clip, entry.data, restoringAt: now)
        deleted.removeValue(forKey: id)?.expiry.cancel()
        return true
    }

    private static func removeDamaged(in directory: URL, before cutoff: Date) throws {
        let manager = FileManager.default
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        for file in files {
            let name = file.lastPathComponent
            guard name.hasPrefix("damaged-"), name.count >= 44, UUID(uuidString: String(name.dropFirst(8).prefix(36))) != nil,
                  [".sqlite", ".sqlite-journal", ".sqlite-shm", ".sqlite-wal"].contains(String(name.dropFirst(44))),
                  let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified <= cutoff else { continue }
            try manager.removeItem(at: file)
        }
    }

    func clear() throws {
        let directory = folder.deletingLastPathComponent()
        let path = db.path, fresh = directory.appending(path: "empty-\(UUID()).sqlite").path
        defer { for end in ["", "-journal", "-wal", "-shm"] { unlink(fresh + end) } }
        // Never reuse the id of a pending OCR result, undo or copy action.
        let last = try db.first("SELECT seq FROM sqlite_sequence WHERE name = 'clips'") { $0.int(0) } ?? 0
        let replacement = try Self.database(fresh)
        try replacement.run("INSERT INTO sqlite_sequence(name, seq) VALUES ('clips', ?)", last)
        replacement.close()
        // This actor owns the only connection, and what is in its log is going anyway.
        for suffix in ["-journal", "-wal", "-shm"] {
            if unlink(path + suffix) != 0 && errno != ENOENT { throw CheckProblem("The clipboard journal couldn’t be removed.") }
        }
        guard rename(fresh, path) == 0 else { throw CheckProblem("The clipboard couldn’t be cleared.") }
        db.close()
        for entry in deleted.values { entry.expiry.cancel() }
        deleted.removeAll()
        db = try Self.database(path)
        try Self.removeDamaged(in: directory, before: .distantFuture)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where Pictures.valid(name) {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    func prune(_ limits: Clips.Limits, _ now: Date) async throws {
        self.limits = limits
        pruning += 1
        defer { pruning -= 1 }
        if let days = limits.days {
            try Self.removeDamaged(in: folder.deletingLastPathComponent(), before: now - Double(days) * 86400)
        }
        // FTS secure deletion is expensive. Give readers a turn between short transactions.
        while self.limits == limits {
            let rows = try db.transaction { try trim(limits, now, batch: 8) }
            discard(rows.compactMap { $0 })
            if rows.count < 8 { break }
            await Task.yield()
        }
    }

    private func trim(_ limits: Clips.Limits, _ now: Date, batch: Int = -1) throws -> [String?] {
        let cutoff = limits.days.map { now - Double($0) * 86400 }
        return try db.query("""
            DELETE FROM clips WHERE id IN (
                SELECT id FROM (
                    SELECT id, created_at, file, row_number() OVER newest AS n,
                           sum(CASE WHEN file IS NULL THEN 0 ELSE bytes END) OVER newest AS size
                    FROM clips WINDOW newest AS (ORDER BY created_at DESC, id DESC)
                ) WHERE created_at <= ? OR n > ? OR (file IS NOT NULL AND size > ?) LIMIT ?
            ) RETURNING file
            """, cutoff, limits.count, limits.pictureBytes, batch) { $0.optionalText(0) }
    }

    private func discard(_ names: [String]) {
        for name in names { Pictures.remove(name, in: folder) }
    }
}
