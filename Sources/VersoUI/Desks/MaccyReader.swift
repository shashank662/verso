import AppKit
import Darwin
import VersoCore

/// Only this reader sees Maccy's database or the unfiltered representations of a copy.
actor MaccyReader {
    enum Item: Sendable {
        /// `isGuess` if the app doesn’t say when.
        case copy(Copied, date: Date, isGuess: Bool, pin: String, name: String)
        case excluded, unreadable
    }

    // macOS 26 asks. macOS 27 refuses without a question, and doesn’t always list Verso under Files & Folders.
    static func refused(_ app: String = "Maccy") -> CheckProblem {
        CheckProblem("macOS didn’t let me read \(app)’s copies. \(permission)")
    }
    static let permission = "In System Settings → Privacy & Security, allow Verso under Files & Folders, or under Full Disk Access until this is done. Then try again."
    /// A part that was out of reach.
    let refusal: String?
    static func damaged(_ app: String = "Maccy") -> CheckProblem {
        CheckProblem("I couldn’t read this \(app) database. Check it in \(app) and try again.")
    }

    @concurrent static func folders(in library: URL) async -> [URL] {
        ["Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy", "Application Support/Maccy"]
            .filter { ClipSource.isThere($0, in: library) }
            .map { library.appending(path: $0, directoryHint: .isDirectory) }
    }

    static let root = FileManager.default.temporaryDirectory.appending(path: "Verso-Maccy", directoryHint: .isDirectory)

    /// A second running Verso can be using the same temporary directory.
    @concurrent static func clean(_ root: URL = root) async {
        let manager = FileManager.default
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              let folders = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders {
            let parts = folder.lastPathComponent.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil,
                  let pid = pid_t(parts[0]), pid > 0, lstat(folder.path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { continue }
            let owner = Darwin.open(folder.appending(path: "owner").path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard owner >= 0 else { continue }
            defer { Darwin.close(owner) }
            guard flock(owner, LOCK_EX | LOCK_NB) == 0 else { continue }
            try? manager.removeItem(at: folder)
        }
    }

    // Apple SQLite checks that a file is still linked on a cache miss. Close it before removing the directory.
    private final class Snapshot {
        let folder: URL
        private let owner: Int32
        var database: Database?
        private var closed = false

        init(_ root: URL) throws {
            if mkdir(root.path, 0o700) != 0, errno != EEXIST { throw MaccyReader.failure() }
            var info = stat()
            guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { throw MaccyReader.damaged() }
            folder = root.appending(path: "\(getpid())-\(UUID())", directoryHint: .isDirectory)
            guard mkdir(folder.path, 0o700) == 0 else { throw MaccyReader.failure() }
            // Publish the marker only once the lock is held. Another cleanup may race open().
            let pending = folder.appending(path: "starting").path
            owner = Darwin.open(pending, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard owner >= 0, flock(owner, LOCK_EX | LOCK_NB) == 0,
                  rename(pending, folder.appending(path: "owner").path) == 0 else {
                throw MaccyReader.failure()  // deinit closes and removes what is there.
            }
        }

        func close() {
            guard !closed else { return }
            closed = true
            database?.close()
            database = nil
            try? FileManager.default.removeItem(at: folder)
            Darwin.close(owner)
        }

        deinit { close() }
    }

    private let snapshot: Snapshot
    private let db: Database
    private let nextID: () throws -> Int?

    typealias Copy = @Sendable (String, String, UInt32) -> Int32

    @concurrent static func open(_ folders: [URL], root: URL = root,
                                 copy: Copy = { copyfile($0, $1, nil, $2) }) async throws -> MaccyReader {
        await clean(root)
        for folder in folders {
            try Task.checkCancellation()
            let path = folder.appending(path: "Storage.sqlite", directoryHint: .notDirectory).path
            var info = stat()
            if lstat(path, &info) != 0 {
                if errno == ENOENT { continue }
                throw failure()
            }
            guard info.st_mode & S_IFMT == S_IFREG else { throw damaged() }
            do { return try MaccyReader(path, root, copy) }
            catch is DatabaseError { throw damaged() }
        }
        throw CheckProblem("I couldn’t find Maccy’s copies. Open Maccy and try again.")
    }

    static func failure(_ app: String = "Maccy") -> CheckProblem {
        switch errno {
        case EACCES, EPERM: refused(app)
        case ENOSPC, EDQUOT: CheckProblem("Free some space on your Mac and try again.")
        default: damaged(app)
        }
    }

    // Even a read-only SQLite handle can create a -shm or update Maccy's read marks.
    // Give SQLite private copy-on-write files. A checkpoint between the two clones needs a retry.
    private init(_ path: String, _ root: URL, _ copy: Copy) throws {
        let snapshot = try Snapshot(root)
        let db = try Self.copy(URL(filePath: path), to: snapshot.folder.appending(path: "Storage.sqlite", directoryHint: .notDirectory), copy: copy)
        try self.init(snapshot, db)
    }

    /// Copies of another app, put into the same tables.
    private init(_ source: ClipSource, _ place: URL, _ root: URL) throws {
        let snapshot = try Snapshot(root), path = snapshot.folder.appending(path: "Storage.sqlite", directoryHint: .notDirectory).path
        let copies = try ClipSource.Copies(path)
        defer { copies.db.close() }
        try copies.db.transaction { try source.fill(copies, from: place, in: snapshot.folder) }
        copies.db.close()
        try self.init(snapshot, Database(reading: path), refusal: copies.refused)
    }

    @concurrent static func open(_ source: ClipSource, _ places: [URL], root: URL = root) async throws -> MaccyReader {
        await clean(root)
        for place in places {
            // What an app that was replaced has left behind can be empty.
            if access(place.path, F_OK) != 0, errno == ENOENT { continue }
            do { return try MaccyReader(source, place, root) }
            catch let error as DatabaseError { throw error.isFull ? CheckProblem("Free some space on your Mac and try again.") : damaged(source.title) }
        }
        throw CheckProblem("I couldn’t find \(source.title)’s copies. Open \(source.title) and try again.")
    }

    /// A private copy that is only read.
    static func copy(_ original: URL, to file: URL, _ app: String = "Maccy", copy: Copy = { copyfile($0, $1, nil, $2) }) throws -> Database {
        let path = original.path, local = file.path
        let flags = UInt32(COPYFILE_DATA | COPYFILE_CLONE | COPYFILE_NOFOLLOW | COPYFILE_EXCL)
        for attempt in 0..<3 {
            try Task.checkCancellation()
            var before = stat(), after = stat(), copied = stat()
            guard lstat(path, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
                  copy(path, local, flags) == 0 else { throw failure(app) }
            try Task.checkCancellation()
            guard lstat(local, &copied) == 0, copied.st_mode & S_IFMT == S_IFREG else { throw damaged(app) }
            if copy(path + "-wal", local + "-wal", flags) == 0 {
                var wal = stat()
                guard lstat(local + "-wal", &wal) == 0, wal.st_mode & S_IFMT == S_IFREG else { throw damaged(app) }
                if wal.st_size == 0 { unlink(local + "-wal") }
            } else if errno != ENOENT { throw failure(app) }
            guard lstat(path, &after) == 0 else { throw failure(app) }
            if before.st_ino == after.st_ino, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
               before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec { break }
            guard attempt < 2 else { throw CheckProblem("\(app) is busy. Try again in a moment.") }
            unlink(local)
            unlink(local + "-wal")
        }

        return try FileManager.default.fileExists(atPath: local + "-wal") ? Database(reading: local) : Database(immutable: file)
    }

    private init(_ snapshot: Snapshot, _ db: Database, refusal: String? = nil) throws {
        self.refusal = refusal
        self.snapshot = snapshot
        snapshot.database = db
        try db.execute("PRAGMA trusted_schema = OFF; PRAGMA temp_store = MEMORY; BEGIN")
        try Task.checkCancellation()
        guard try db.first("PRAGMA integrity_check(1)", map: { $0.text(0) }) == "ok",
              try db.first("""
                SELECT count(*) FROM sqlite_schema WHERE type = 'table'
                AND upper(name) IN ('ZHISTORYITEM', 'ZHISTORYITEMCONTENT')
                """, map: { $0.int(0) }) == 2 else { throw Self.damaged() }
        try db.execute("""
            SELECT Z_PK, ZAPPLICATION, ZFIRSTCOPIEDAT, ZLASTCOPIEDAT, ZPIN, ZTITLE FROM ZHISTORYITEM LIMIT 0;
            SELECT rowid, ZITEM, ZTYPE, ZVALUE FROM ZHISTORYITEMCONTENT LIMIT 0;
            """)
        self.db = db
        // Sort only ids and dates, never pictures. Pins get first choice over duplicate ordinary copies.
        nextID = try db.cursor("""
            SELECT Z_PK FROM ZHISTORYITEM ORDER BY coalesce(length(ZPIN), 0) > 0 DESC, ZLASTCOPIEDAT DESC, Z_PK DESC
            """) { $0.int(0) }
    }

    func close() { snapshot.close() }

    func next(_ options: NotebookDesk.Options) throws -> Item? {
        do {
            try Task.checkCancellation()
            guard let id = try nextID() else { snapshot.close(); return nil }
            return try autoreleasepool { try read(id, options) }
        } catch {
            snapshot.close()
            if error is DatabaseError { throw Self.damaged() }
            throw error
        }
    }

    static func limit(_ type: NSPasteboard.PasteboardType) -> Int {
        type == .tiff ? Copied.tiffLimit : PasteReader.pictures.contains(type) ? Copied.pictureLimit :
            type == .fileURL ? CopyFormats.addressLimit : type == PasteReader.source ? 512 : Copied.textLimit
    }

    private func read(_ id: Int, _ options: NotebookDesk.Options) throws -> Item {
        guard let (app, seconds, pin, title, isGuess) = try db.first("""
            SELECT ZAPPLICATION, ZLASTCOPIEDAT, substr(ZPIN, 1, 2),
                   CASE WHEN length(CAST(ZTITLE AS BLOB)) <= 256 THEN ZTITLE END, ZFIRSTCOPIEDAT IS NULL
            FROM ZHISTORYITEM WHERE Z_PK = ? AND coalesce(length(CAST(ZAPPLICATION AS BLOB)), 0) <= 4096
            AND typeof(ZLASTCOPIEDAT) IN ('real','integer')
            """, id, map: { ($0.text(0), $0.double(1), $0.text(2).lowercased(), $0.text(3), $0.bool(4)) }),
              seconds.isFinite, abs(seconds) <= Date.distantFuture.timeIntervalSinceReferenceDate else { return .unreadable }
        var bundle = app
        let excluded = options.ids
        guard !bundle.utf8.contains(0) else { return .unreadable }
        guard !excluded.contains(bundle.lowercased()) else { return .excluded }
        // An app that is gone can’t tell its identifier any more. Then its name has to do, and rather once too often.
        if bundle.hasPrefix(ClipSource.Copies.gone) {
            let name = Self.letters(String(bundle.dropFirst(ClipSource.Copies.gone.count)))
            guard !name.isEmpty, !options.excluded.values.map(Self.letters).contains(where: { !$0.isEmpty && (name.contains($0) || $0.contains(name)) }) else { return .excluded }
            bundle = ""
        }
        let types = try db.query("""
            SELECT rowid, CASE WHEN length(CAST(ZTYPE AS BLOB)) <= 512 THEN ZTYPE END, CASE WHEN typeof(ZVALUE) = 'blob' THEN length(ZVALUE) ELSE -1 END
            FROM ZHISTORYITEMCONTENT WHERE ZITEM = ? ORDER BY rowid LIMIT 1025
            """, id) { ($0.int(0), NSPasteboard.PasteboardType($0.text(1)), $0.int(2)) }
        guard !types.isEmpty, types.count <= 1024, !types.contains(where: { $0.1.rawValue.isEmpty }) else { return .unreadable }
        let names = Set(types.map { $0.1 })
        guard names.count <= 256 else { return .unreadable }
        guard PasteReader.safe(names.filter { $0 != PasteReader.marker }, remote: options.keepsPhoneCopies) else { return .excluded }
        var values: [NSPasteboard.PasteboardType: [Data]] = [:]
        var remaining = Copied.tiffLimit + Copied.pictureLimit + 2 * Copied.textLimit
        var declared: String?
        for (row, type, size) in types {
            try Task.checkCancellation()
            guard [.string, .URL, .rtf, .html, .fileURL, PasteReader.source].contains(type) || PasteReader.pictures.contains(type) else { continue }
            let limit = Self.limit(type)
            guard size >= 0, size <= min(remaining, limit) else {
                if type == PasteReader.source { return .excluded }
                if type == .rtf || type == .html || PasteReader.pictures.contains(type) { continue }
                return .unreadable
            }
            guard let data = try db.first("SELECT ZVALUE FROM ZHISTORYITEMCONTENT WHERE rowid = ?", row, map: { $0.data(0) })
            else { return .unreadable }
            remaining -= size
            if type == PasteReader.source {
                guard let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.utf8.contains(0), declared == nil || value == declared, !excluded.contains(value.lowercased()) else { return .excluded }
                declared = value
                if !value.isEmpty { bundle = value }
            } else {
                values[type, default: []].append(data)
            }
        }

        let patterns = options.patterns ?? []
        // SwiftData shuffles Maccy's set. File URLs stand alone. Otherwise pair the nth
        // representation of each type and keep the items that have the preferred type.
        var items: [NSPasteboardItem] = []
        for (type, parts) in values where type == .fileURL || values[.fileURL] == nil {
            // With a different number of parts nobody can say which text a format belongs to.
            if type == .html || type == .rtf, let texts = values[.string], texts.count != parts.count { continue }
            for (index, data) in parts.enumerated() {
                if index == items.count { items.append(NSPasteboardItem()) }
                guard items[index].setData(data, forType: type) else { return .unreadable }
            }
        }
        guard let first = items.first, let main = PasteReader.preferred(first) else { return .unreadable }
        items.removeAll { !$0.types.contains(main) }
        guard let contents = PasteReader.contents(items, explicit: false) else { return .unreadable }
        // The copy decoder normally sees just the preferred representation. Check text
        // beside files, pictures and incomplete groups before discarding it.
        for (type, parts) in values {
            if type == main {
                guard case .picture = contents else { continue }
            }
            guard [.string, .URL, .html, .rtf].contains(type) else { continue }
            guard parts.reduce(parts.count - 1, { $0 + $1.count }) <= Copied.textLimit else { return .unreadable }
            // A malformed first part mustn't hide a private second part.
            var words: [String] = []
            for data in parts {
                try Task.checkCancellation()
                let extra: PasteReader.Contents = type == .html || type == .rtf
                    ? .rich([data], html: type == .html, extra: .init()) : .text([data], .init())
                var hidden = false
                if let text = extra.decode((nil, nil), patterns: patterns, excluded: { hidden = true }, tooLarge: {})?.text {
                    words.append(text)
                }
                if hidden { return .excluded }
            }
            if words.count > 1, Copied.isPrivate(words.joined(separator: "\n"), patterns: patterns) { return .excluded }
        }
        let appURL = bundle.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        let origin: ClipWatch.App = (appURL?.deletingPathExtension().lastPathComponent, bundle)
        var privateCopy = false
        guard let copy = contents.decode(origin, patterns: patterns, excluded: { privateCopy = true }, tooLarge: {}) else {
            return privateCopy ? .excluded : .unreadable
        }
        // Rich-only titles can include list markers and layout whitespace added by Maccy.
        let hasOriginal = names.isDisjoint(with: PasteReader.pictures) && !names.isDisjoint(with: [.string, .fileURL, .URL])
        let severalTexts = values[.fileURL] == nil && (values[.string]?.count ?? 0) > 1
        let name = pin.isEmpty || !hasOriginal || severalTexts ? "" : Self.name(title, for: copy, patterns: patterns)
        return .copy(copy, date: Date(timeIntervalSinceReferenceDate: seconds), isGuess: isGuess, pin: pin, name: name)
    }

    private static func letters(_ name: String) -> String { String(name.lowercased().filter { $0.isLetter }) }

    private static func name(_ title: String, for copy: Copied, patterns: [String]) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // An image title may be Maccy's OCR, even if Verso isn't reading pictures.
        guard !name.isEmpty, copy.picture == nil, !Copied.isPrivate(name, patterns: patterns) else { return "" }
        func plain(_ value: String) -> String {
            value.replacingOccurrences(of: "⏎", with: "\n").replacingOccurrences(of: "⇥", with: "\t")
                .replacingOccurrences(of: "·", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let key = plain(name)
        guard !key.isEmpty, key != plain(String(copy.text.prefix(1000))) else { return "" }
        let files = copy.formats.files
        if !files.isEmpty {
            let lines = Set(key.components(separatedBy: .newlines).map(plain))
            let addresses = files.map(\.absoluteString)
            for labels in [addresses, addresses.map { $0.removingPercentEncoding ?? $0 }, files.map(\.path), files.map(\.lastPathComponent)] {
                if Set(labels.map(plain)) == lines { return "" }
            }
        }
        return name
    }
}
