import Foundation

/// Everything somebody would miss if this Mac were gone, in one encrypted file.
public enum Backup {
    /// What can be left out. The rest always comes along: what was written down, the settings, and the pictures in the notebook.
    public struct Parts: OptionSet, Codable, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let copies = Parts(rawValue: 1), recordings = Parts(rawValue: 2), characters = Parts(rawValue: 4), signIns = Parts(rawValue: 8)
    }

    public struct Manifest: Codable, Sendable, Equatable {
        var format = 1
        public var made: Date
        public var parts: Parts
        /// Whose tables they are. A newer Verso's can't be read by this one.
        var database: Int
        public var ideas, tasks, reminders: Int
    }

    public struct Made: Sendable, Equatable {
        public let manifest: Manifest
        public internal(set) var size = 0
        /// What couldn't be read, in words. The rest is in it.
        public internal(set) var leftOut: [String] = []
    }

    private struct Entry: Codable { var path: String, size: Int }
    struct SignIn: Codable, Equatable { var watch: Int, entry: SecretEntry }

    public static let ending = "versobackup"
    /// Names that come after the pieces of a backup, below the folder of the data.
    private static let folders: [(name: String, part: Parts?)] = [("Notebook", nil), ("Clipboard/Pictures", .copies), ("Voice", .recordings), ("Icon", .characters), ("Characters", .characters)]
    static let signIns = "sign-ins.json", manifestName = "manifest.json", clips = "Clipboard/clips.sqlite"
    private static let clipboard = "the clipboard"

    // MARK: Making one

    /// `url` must not exist. Nothing is left there when it fails.
    @discardableResult
    public static func make(of home: Home, _ parts: Parts, secrets: any Secrets, key: BackupKey, to url: URL, now: Date = .now) throws -> Made {
        let writer = try BackupFile.Writer(url, key)
        do {
            func add(_ path: String, _ data: Data) throws {
                let head = try JSONEncoder().encode(Entry(path: path, size: data.count))
                try writer.write(withUnsafeBytes(of: UInt32(head.count).bigEndian) { Data($0) } + head)
                try writer.write(data)
            }
            let database = try Database(looking: home.database.path)
            defer { database.close() }
            func count(_ sql: String) throws -> Int { try database.first(sql) { $0.int(0) } ?? 0 }
            let manifest = try Manifest(made: now, parts: parts, database: count("PRAGMA user_version"), ideas: count("SELECT count(*) FROM ideas WHERE deleted_at IS NULL"),
                                        tasks: count("SELECT count(*) FROM issues WHERE deleted_at IS NULL"), reminders: count("SELECT count(*) FROM reminders WHERE deleted_at IS NULL"))
            var made = Made(manifest: manifest)
            try add(manifestName, JSONEncoder().encode(manifest))
            if parts.contains(.signIns) {
                let ids = try database.query("SELECT id FROM watches WHERE header_version > 0 AND deleted_at IS NULL") { $0.int(0) } + [SecretNumber.phone, SecretNumber.daysOff]
                let all = try ids.compactMap { id -> SignIn? in
                    // Rather no backup than one that seems to have them.
                    guard let found = secrets.entry(for: id) else { throw CheckProblem("The Keychain is locked. Verso can’t read your sign-ins right now.") }
                    return found.map { SignIn(watch: id, entry: $0) }
                }
                try add(signIns, JSONEncoder().encode(all))
            }
            // What the rows talk about comes after them, so a picture that is added meanwhile is one too many, and not one too few.
            try add("verso.sqlite", Database.contents(of: home.database.path))
            if parts.contains(.copies), FileManager.default.fileExists(atPath: home.root.appending(path: clips).path) {
                // Nobody repairs it while the clipboard is off, and it mustn't hold up everything else.
                do { try add(clips, Database.contents(of: home.root.appending(path: clips).path)) } catch let error where error.isDamage { made.leftOut.append(clipboard) }
            }
            var unreadable = 0
            for (name, part) in folders where (part.map(parts.contains) ?? true) && !(part == .copies && made.leftOut.contains(clipboard)) {
                let folder = home.root.appending(path: name, directoryHint: .isDirectory)
                guard Restore.isThere(folder) else { continue }
                // It may be a link to a disk that isn't there right now.
                guard FileManager.default.fileExists(atPath: folder.path) else { made.leftOut.append("the folder \(name)"); continue }
                for file in try files(in: folder.resolvingSymlinksInPath()) {
                    // Deleted since the folder was read.
                    guard let data = try? Sealed.unpack(Data(contentsOf: file.url, options: .mappedIfSafe), from: file.url) else {
                        if FileManager.default.fileExists(atPath: file.url.path) { unreadable += 1 }
                        continue
                    }
                    try add(name + "/" + file.path, data)
                }
            }
            if unreadable > 0 { made.leftOut.append(unreadable == 1 ? "one file" : "\(unreadable) files") }
            try writer.write(Data(count: 4))    // no more
            try writer.finish()
            return made
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Ordinary files, also in folders below. Links stay out: they lead somewhere else.
    private static func files(in folder: URL) throws -> [(url: URL, path: String)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        var problem: (any Error)?
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .producesRelativePathURLs]) { url, error in
            // Deleted since its folder was read.
            if FileManager.default.fileExists(atPath: url.path) { problem = error }
            return problem == nil
        }
        let found = all?.compactMap { $0 as? URL } ?? []
        if let problem { throw CheckProblem("The folder “\(folder.lastPathComponent)” can’t be read. \(problem.localizedDescription)") }
        return found.filter { (try? $0.resourceValues(forKeys: Set(keys)))?.isRegularFile == true }.map { ($0.absoluteURL, $0.relativePath) }.sorted { $0.1 < $1.1 }
    }

    // MARK: Reading one

    public static func takesPassword(_ url: URL) throws -> Bool { try BackupFile.stretch(of: url) != nil }
    /// Blocks for a moment. nil when it takes a code.
    public static func key(_ password: String, for url: URL) throws -> BackupKey? { try BackupFile.stretch(of: url).map { BackupKey(password: password, $0) } }

    /// What is in it, without unpacking it.
    public static func look(at url: URL, key: BackupKey) throws -> Manifest {
        let reader = try BackupFile.Reader(url, key)
        guard let entry = try next(reader), entry.path == manifestName, entry.size < 1 << 16 else { throw BackupProblem.damaged }
        return try manifest(reader.read(entry.size))
    }

    private static func manifest(_ data: Data) throws -> Manifest {
        struct Format: Decodable { var format: Int }
        guard let format = try? JSONDecoder().decode(Format.self, from: data) else { throw BackupProblem.damaged }
        guard format.format == 1 else { throw BackupProblem.newer }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { throw BackupProblem.damaged }
        guard manifest.database <= Schema.migrations.count else { throw BackupProblem.newer }
        return manifest
    }

    private static func next(_ reader: BackupFile.Reader) throws -> Entry? {
        let count = Int(try reader.read(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard count > 0 else { return nil }
        guard count < 1 << 16, let entry = try? JSONDecoder().decode(Entry.self, from: reader.read(count)), entry.size >= 0 else { throw BackupProblem.damaged }
        return entry
    }

    /// Reads all of it, and says so if a single letter is wrong.
    static func check(_ url: URL, key: BackupKey) throws {
        let reader = try BackupFile.Reader(url, key)
        while let entry = try next(reader) {
            var left = entry.size
            while left > 0 { left -= try reader.read(min(left, BackupFile.piece)).count }
        }
        guard try reader.atEnd() else { throw BackupProblem.damaged }
    }

    /// Only where a backup has something to say. A path can't lead out of the folder, whoever wrote it.
    private static func isAllowed(_ path: String) -> Bool {
        if [manifestName, signIns, "verso.sqlite", clips].contains(path) { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") } && !path.contains("\0")
            && folders.contains { path.hasPrefix($0.name + "/") }
    }

    /// Unpacks and checks all of it into a folder of its own. Nothing of what is there now is touched.
    static func unpack(_ url: URL, key: BackupKey, into folder: URL) throws -> (manifest: Manifest, signIns: [SignIn]) {
        let reader = try BackupFile.Reader(url, key), files = FileManager.default
        guard let first = try next(reader), first.path == manifestName, first.size < 1 << 16 else { throw BackupProblem.damaged }
        let manifest = try manifest(reader.read(first.size))
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var signIns: [SignIn] = []
        while let entry = try next(reader) {
            guard isAllowed(entry.path), entry.path != manifestName else { throw BackupProblem.damaged }
            if entry.path == Self.signIns {
                // They go to the Keychain, and never onto the disk like this.
                guard entry.size < 1 << 24, let all = try? JSONDecoder().decode([SignIn].self, from: reader.read(entry.size)) else { throw BackupProblem.damaged }
                signIns = all
                continue
            }
            let target = folder.appending(path: entry.path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw errno == EEXIST ? BackupProblem.damaged : DatabaseError(file: "could not make \(target.path)") }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var left = entry.size
            while left > 0 {
                let part = min(left, BackupFile.piece)
                try file.write(contentsOf: reader.read(part))
                left -= part
            }
            guard fsync(fd) == 0 else { throw DatabaseError(file: "could not save \(target.path)") }
        }
        guard try reader.atEnd() else { throw BackupProblem.damaged }
        for name in ["verso.sqlite", clips] where files.fileExists(atPath: folder.appending(path: name).path) {
            let database = try Database(reading: folder.appending(path: name).path)
            defer { database.close() }
            do { try database.checkHealth() } catch let error where error.isDamage { throw BackupProblem.damaged }
        }
        guard files.fileExists(atPath: folder.appending(path: "verso.sqlite").path) else { throw BackupProblem.damaged }
        return (manifest, signIns)
    }
}
