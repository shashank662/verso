import AppKit
import Darwin
import VersoCore

/// Only this reader sees Maccy's database or the unfiltered representations of a copy.
actor MaccyReader {
    enum Item: Sendable {
        case copy(Copied, date: Date, pin: String, name: String)
        case excluded, unreadable
    }

    static let refused = CheckProblem("macOS didn't let me read Maccy's copies. Try again and choose Allow.")
    static let damaged = CheckProblem("I couldn’t read this Maccy database. Check it in Maccy and try again.")

    @concurrent static func folders(in library: URL) async -> [URL] {
        ["Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy", "Application Support/Maccy"]
            .map { library.appending(path: $0, directoryHint: .isDirectory) }
            .filter {
                var info = stat()
                if stat($0.path, &info) == 0 { return info.st_mode & S_IFMT == S_IFDIR }
                return errno == EACCES || errno == EPERM
            }
    }

    private let db: Database
    private let nextID: () throws -> Int?

    @concurrent static func open(_ folders: [URL]) async throws -> MaccyReader {
        for folder in folders {
            try Task.checkCancellation()
            let path = folder.appending(path: "Storage.sqlite", directoryHint: .notDirectory).path
            var info = stat()
            if lstat(path, &info) != 0 {
                if errno == ENOENT { continue }
                throw failure()
            }
            guard info.st_mode & S_IFMT == S_IFREG else { throw damaged }
            do { return try MaccyReader(path) }
            catch is DatabaseError { throw damaged }
        }
        throw CheckProblem("I couldn’t find Maccy’s copies. Open Maccy and try again.")
    }

    private static func failure() -> CheckProblem {
        errno == EACCES || errno == EPERM ? refused : damaged
    }

    // Even a read-only SQLite handle can create a -shm or update Maccy's read marks.
    // Give SQLite private copy-on-write files. A checkpoint between the two clones needs a retry.
    private init(_ path: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let local = folder.appending(path: "Storage.sqlite", directoryHint: .notDirectory).path
        for attempt in 0..<3 {
            var before = stat(), after = stat()
            guard lstat(path, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
                  clonefile(path, local, UInt32(CLONE_NOFOLLOW)) == 0 else { throw Self.failure() }
            if clonefile(path + "-wal", local + "-wal", UInt32(CLONE_NOFOLLOW)) == 0 {
                var wal = stat()
                guard lstat(local + "-wal", &wal) == 0, wal.st_mode & S_IFMT == S_IFREG else { throw Self.damaged }
                if wal.st_size == 0 { unlink(local + "-wal") }
            } else if errno != ENOENT { throw Self.failure() }
            guard lstat(path, &after) == 0 else { throw Self.failure() }
            if before.st_ino == after.st_ino, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
               before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec { break }
            guard attempt < 2 else { throw CheckProblem("Maccy is busy. Try again in a moment.") }
            unlink(local)
            unlink(local + "-wal")
        }

        // The transaction keeps both files open after their temporary names are gone.
        let db = try FileManager.default.fileExists(atPath: local + "-wal")
            ? Database(reading: local) : Database(immutable: URL(filePath: local))
        try db.execute("PRAGMA trusted_schema = OFF; PRAGMA temp_store = MEMORY; BEGIN")
        try Task.checkCancellation()
        guard try db.first("PRAGMA integrity_check(1)", map: { $0.text(0) }) == "ok",
              try db.first("""
                SELECT count(*) FROM sqlite_schema WHERE type = 'table'
                AND upper(name) IN ('ZHISTORYITEM', 'ZHISTORYITEMCONTENT')
                """, map: { $0.int(0) }) == 2 else { throw Self.damaged }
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

    func next(_ options: NotebookDesk.Options) throws -> Item? {
        try Task.checkCancellation()
        do {
            guard let id = try nextID() else { return nil }
            return try autoreleasepool { try read(id, options) }
        } catch is DatabaseError { throw Self.damaged }
    }

    private func read(_ id: Int, _ options: NotebookDesk.Options) throws -> Item {
        guard let (app, seconds, pin, title) = try db.first("""
            SELECT ZAPPLICATION, ZLASTCOPIEDAT, substr(ZPIN, 1, 2),
                   CASE WHEN length(CAST(ZTITLE AS BLOB)) <= 256 THEN ZTITLE END
            FROM ZHISTORYITEM WHERE Z_PK = ? AND coalesce(length(CAST(ZAPPLICATION AS BLOB)), 0) <= 4096
            AND typeof(ZLASTCOPIEDAT) IN ('real','integer')
            """, id, map: { ($0.text(0), $0.double(1), $0.text(2).lowercased(), $0.text(3)) }),
              seconds.isFinite, abs(seconds) <= Date.distantFuture.timeIntervalSinceReferenceDate else { return .unreadable }
        var bundle = app
        let excluded = options.ids
        guard !bundle.utf8.contains(0) else { return .unreadable }
        guard !excluded.contains(bundle.lowercased()) else { return .excluded }
        let types = try db.query("""
            SELECT rowid, CASE WHEN length(CAST(ZTYPE AS BLOB)) <= 512 THEN ZTYPE END, CASE WHEN typeof(ZVALUE) = 'blob' THEN length(ZVALUE) ELSE -1 END
            FROM ZHISTORYITEMCONTENT WHERE ZITEM = ? ORDER BY rowid LIMIT 1025
            """, id) { ($0.int(0), NSPasteboard.PasteboardType($0.text(1)), $0.int(2)) }
        guard !types.isEmpty, types.count <= 1024, !types.contains(where: { $0.1.rawValue.isEmpty }) else { return .unreadable }
        let names = Set(types.map { $0.1 })
        guard names.count <= 256 else { return .unreadable }
        guard PasteReader.safe(Array(names), remote: options.remote == true) else { return .excluded }
        var items = [NSPasteboardItem()], files = 0, remaining = Copied.tiffLimit + Copied.pictureLimit + 2 * Copied.textLimit
        var declared: String?
        for (row, type, size) in types {
            try Task.checkCancellation()
            guard [.string, .URL, .rtf, .html, .fileURL, PasteReader.source].contains(type) || PasteReader.pictures.contains(type) else { continue }
            let limit = type == .tiff ? Copied.tiffLimit : PasteReader.pictures.contains(type) ? Copied.pictureLimit :
                type == .fileURL ? CopyFormats.addressLimit : type == PasteReader.source ? 512 : Copied.textLimit
            guard size >= 0, size <= min(remaining, limit),
                  let data = try db.first("SELECT ZVALUE FROM ZHISTORYITEMCONTENT WHERE rowid = ?", row, map: { $0.data(0) })
            else { return .unreadable }
            remaining -= size
            if type == PasteReader.source {
                guard let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.utf8.contains(0), declared == nil || value == declared, !excluded.contains(value.lowercased()) else { return .excluded }
                declared = value
                if !value.isEmpty { bundle = value }
            } else if type == .fileURL {
                if files > 0 { items.append(NSPasteboardItem()) }
                guard items[files].setData(data, forType: type) else { return .unreadable }
                files += 1
            } else {
                guard !items[0].types.contains(type), items[0].setData(data, forType: type) else { return .unreadable }
            }
        }
        let patterns = options.patterns ?? []
        guard let contents = PasteReader.contents(items, explicit: false) else { return .unreadable }
        let appURL = bundle.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        let origin: ClipWatch.App = (appURL?.deletingPathExtension().lastPathComponent, bundle)
        var privateCopy = false
        guard let copy = contents.decode(origin, patterns: patterns, excluded: { privateCopy = true }, tooLarge: {}) else {
            return privateCopy ? .excluded : .unreadable
        }
        let name = pin.isEmpty ? "" : Self.name(title, for: copy, patterns: patterns)
        return .copy(copy, date: Date(timeIntervalSinceReferenceDate: seconds), pin: pin, name: name)
    }

    private static func name(_ title: String, for copy: Copied, patterns: [String]) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // An image title may be Maccy's OCR, even if Verso isn't reading pictures.
        guard !name.isEmpty, copy.picture == nil, !Copied.isPrivate(name, patterns: patterns) else { return "" }
        func plain(_ value: String) -> String {
            value.replacingOccurrences(of: "⏎", with: "\n").replacingOccurrences(of: "⇥", with: "\t")
                .replacingOccurrences(of: "·", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let files = copy.formats.files.map(\.absoluteString).joined(separator: "\n")
        let key = plain(name)
        guard !key.isEmpty, key != plain(String(copy.text.prefix(1000))),
              key != plain(String(files.prefix(1000))), key != plain(String((files.removingPercentEncoding ?? files).prefix(1000)))
        else { return "" }
        return name
    }
}
