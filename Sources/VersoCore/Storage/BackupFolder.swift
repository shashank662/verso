import Foundation

/// The backups in the folder somebody chose: the newest three of this Verso, and one is never replaced by half a one.
public enum BackupFolder {
    public enum Often: String, CaseIterable, Sendable {
        case daily, weekly, monthly
        /// Counted in days of the calendar, so that a backup doesn't come later every day.
        public func isDue(after last: Date?, at now: Date, _ calendar: Calendar) -> Bool {
            // From a clock that was wrong.
            guard let last, last <= now else { return true }
            let (unit, count): (Calendar.Component, Int) = switch self { case .daily: (.day, 1); case .weekly: (.day, 7); case .monthly: (.month, 1) }
            guard let next = calendar.date(byAdding: unit, value: count, to: calendar.startOfDay(for: last)) else { return true }
            return now >= next
        }
    }
    public struct Missing: Error {}
    public struct Made: Sendable, Equatable { public let url: URL, size: Int }
    static let kept = 3

    /// Blocks. Everything in it is read once more before it counts.
    public static func save(_ home: Home, _ parts: Backup.Parts, secrets: any Secrets, key: BackupKey, to folder: URL, now: Date = .now, calendar: Calendar = .current) throws -> Made {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        // Never made anew: where a disk isn't connected, that would put the backup on this Mac.
        guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw Missing() }
        let partial = folder.appending(path: ".Verso \(key.id.map { String(format: "%02x", $0) }.joined()).partial")
        try? files.removeItem(at: partial)
        defer { try? files.removeItem(at: partial) }
        try Backup.make(of: home, parts, secrets: secrets, key: key, to: partial, now: now)
        try Backup.check(partial, key: key)
        let day = Due(now, hasTime: false, calendar: calendar).text
        var name = "Verso \(day)", number = 1
        // Another Mac may use the same folder.
        while files.fileExists(atPath: path(name, folder).path), !isOurs(path(name, folder), key) { number += 1; name = "Verso \(day) (\(number))" }
        let target = path(name, folder)
        guard rename(partial.path, target.path) == 0 else { throw DatabaseError(file: "could not save \(target.path)") }
        let ours = all(in: folder).filter { isOurs($0, key) }
        for old in ours.dropFirst(kept) where old.lastPathComponent != target.lastPathComponent { try? files.removeItem(at: old) }
        return Made(url: target, size: (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private static func path(_ name: String, _ folder: URL) -> URL { folder.appending(path: "\(name).\(Backup.ending)") }
    private static func isOurs(_ url: URL, _ key: BackupKey) -> Bool { (try? Backup.look(at: url, key: key)) != nil }
    /// The newest first. Only names this makes.
    static func all(in folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.wholeMatch(of: /Verso \d{4}-\d\d-\d\d( \(\d+\))?\.versobackup/) != nil }.sorted(by: >).map { folder.appending(path: $0) }
    }
}
