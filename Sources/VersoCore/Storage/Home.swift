import Foundation

/// The folder where everything lives. Readable only by the current user.
public struct Home: Sendable {
    public let root: URL
    public var database: URL { root.appending(path: "verso.sqlite") }
    public var voice: URL { root.appending(path: "Voice", directoryHint: .isDirectory) }
    public var icon: URL { root.appending(path: "Icon", directoryHint: .isDirectory) }
    public var characters: URL { root.appending(path: "Characters", directoryHint: .isDirectory) }
    public var ready: URL { (isUsual ? URL.cachesDirectory.appending(path: "local.verso", directoryHint: .isDirectory) : root).appending(path: "Ready", directoryHint: .isDirectory) }
    public var inbox: URL { root.appending(path: "Inbox", directoryHint: .isDirectory) }
    public var backups: URL { root.appending(path: "Backups", directoryHint: .isDirectory) }

    /// `VERSO_HOME` points tests and demos at a throwaway folder.
    public static var standard: Home {
        if let custom = ProcessInfo.processInfo.environment["VERSO_HOME"], !custom.isEmpty {
            return Home(root: URL(filePath: custom, directoryHint: .isDirectory))
        }
        return usual
    }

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
    }

    // MARK: Backups

    static let backupsKept = 7

    /// One copy a day, newest seven kept. Returns true when it made one.
    @discardableResult
    public func backUp(now: Date = .now, calendar: Calendar = .autoupdatingCurrent, force: Bool = false) throws -> Bool {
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
