import Darwin
import Foundation

/// The folder where everything lives. Readable only by the current user.
public struct Home: Sendable {
    public let root: URL
    public var database: URL { root.appending(path: "verso.sqlite") }
    public var clips: URL { root.appending(path: "Clipboard", directoryHint: .isDirectory) }
    public var notebook: URL { root.appending(path: "Notebook", directoryHint: .isDirectory) }
    public var voice: URL { root.appending(path: "Voice", directoryHint: .isDirectory) }
    public var icon: URL { root.appending(path: "Icon", directoryHint: .isDirectory) }
    public var characters: URL { root.appending(path: "Characters", directoryHint: .isDirectory) }
    public var ready: URL { (isUsual ? URL.cachesDirectory.appending(path: "local.verso", directoryHint: .isDirectory) : root).appending(path: "Ready", directoryHint: .isDirectory) }
    public var inbox: URL { root.appending(path: "Inbox", directoryHint: .isDirectory) }
    public var backups: URL { root.appending(path: "Backups", directoryHint: .isDirectory) }

    /// `VERSO_HOME` points tests and demos at a throwaway folder. An empty one counts as none.
    private static var custom: String? { ProcessInfo.processInfo.environment["VERSO_HOME"].flatMap { $0.isEmpty ? nil : $0 } }
    public static var isTrial: Bool { custom != nil }
    public static var standard: Home { custom.map { Home(root: URL(filePath: $0, directoryHint: .isDirectory)) } ?? usual }

    private static var usual: Home { Home(root: URL.applicationSupportDirectory.appending(path: "Verso", directoryHint: .isDirectory)) }
    /// The one the installed app uses.
    var isUsual: Bool { root.standardizedFileURL.path == Self.usual.root.standardizedFileURL.path }

    public init(root: URL) { self.root = root }

    public func prepare() throws {
        for folder in [root, voice, icon, inbox, backups] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // It may have been there already, made by someone less careful.
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        // A place for somebody’s own characters. It may be a link to a disk that isn’t there right now, and Verso opens without it.
        try? FileManager.default.createDirectory(at: characters, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    /// One Verso at a time works with this folder. The claim ends with the process, however it ends, and no helper inherits it.
    /// Nil if that can’t be told, for example on a disk that knows no locks.
    public func claim(within seconds: Double = 0) -> Bool? {
        // Without the right to read it, which a restored folder may lack, there would be no lock either.
        try? prepare()
        let end = ContinuousClock.now + .seconds(seconds)
        while open(root.path, O_RDONLY | O_NONBLOCK | O_EXLOCK | O_CLOEXEC) < 0 {
            guard errno == EWOULDBLOCK else { return nil }
            guard ContinuousClock.now < end else { return false }
            usleep(100_000)
        }
        return true
    }

    /// The writer holds the lock through the rename. A crash releases it, even if the clock has moved.
    func clearPartials(in folder: URL) {
        let directory = open(folder.path, O_RDONLY | O_NONBLOCK | O_EXLOCK | O_CLOEXEC)
        guard directory >= 0 else { return }
        defer { close(directory) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasSuffix(".partial") {
            if folder == backups {
                guard name.wholeMatch(of: /verso-\d{4}-\d\d-\d\d\.sqlite\.partial/) != nil else { continue }
            } else {
                guard name.wholeMatch(of: /\.\d{16}-[A-Fa-f0-9-]{36}\.partial/) != nil else { continue }
            }
            let path = folder.appending(path: name).path
            let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_EXLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var info = stat()
            if fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() { unlink(path) }
        }
    }

    // MARK: Backups

    static let backupsKept = 7

    /// One copy a day, newest seven kept. Returns true when it made one.
    @discardableResult
    public func backUp(now: Date = .now, calendar: Calendar = .autoupdatingCurrent, force: Bool = false) throws -> Bool {
        clearPartials(in: backups)
        let day = Self.backupDay(now, calendar)
        let target = backups.appending(path: "verso-\(day).sqlite")
        if !force, FileManager.default.fileExists(atPath: target.path) { return false }
        try Database.snapshot(of: database.path, to: target.path)
        for old in backupFiles(now: now, calendar: calendar).dropFirst(Self.backupsKept) { try? FileManager.default.removeItem(at: old) }
        return true
    }

    private static func backupDay(_ date: Date, _ calendar: Calendar) -> String {
        Due(date, hasTime: false, calendar: calendar.gregorian).text
    }

    /// Newest first. Only the ones made here, so a copy the user put in the folder is neither restored nor cleared away.
    public func backupFiles(now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> [URL] {
        let today = "verso-\(Self.backupDay(now, calendar)).sqlite"
        let files = (try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.wholeMatch(of: /verso-\d{4}-\d\d-\d\d\.sqlite/) != nil }.sorted {
            // A clock that was ahead once mustn't keep its copy at the front for years.
            let a = $0.lastPathComponent, b = $1.lastPathComponent
            return (a > today) == (b > today) ? a > b : a <= today
        }
    }
}
