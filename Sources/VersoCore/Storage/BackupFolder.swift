import Foundation

/// The backups in the folder somebody chose: the newest three of this Verso, and one is never replaced by half a one.
///
/// Each name ends with a mark. Several Macs can share a folder, and none touches what another one made. After a restore, or with a new
/// code, the mark is another one too, so the backups from before stay until somebody throws them away.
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
    static let kept = 3

    /// Blocks. Everything in it is read once more before it counts.
    public static func save(_ home: Home, _ parts: Backup.Parts, secrets: any Secrets, key: BackupKey.Kept, to folder: URL, now: Date = .now, calendar: Calendar = .current) throws -> Backup.Made {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        // Never made anew: where a disk isn't connected, that would put the backup on this Mac.
        guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw Missing() }
        clearPartials(in: folder, key.mark, now)
        let partial = folder.appending(path: ".Verso \(key.mark).partial")
        try tryOut(partial, folder)
        defer { try? files.removeItem(at: partial) }
        var made = try Backup.make(of: home, parts, secrets: secrets, key: key.key, to: partial, now: now)
        try Backup.check(partial, key: key.key)
        made.size = (try? files.attributesOfItem(atPath: partial.path)[.size] as? Int) ?? 0
        let today = Due(now, hasTime: false, calendar: calendar.gregorian).text, target = folder.appending(path: "Verso \(today) \(key.mark).\(Backup.ending)")
        guard rename(partial.path, target.path) == 0 else { throw DatabaseError(file: "could not save \(target.path)") }
        for old in all(in: folder, key.mark, today: today).dropFirst(kept) where old.lastPathComponent != target.lastPathComponent { try? files.removeItem(at: old) }
        return made
    }

    /// macOS may keep Verso out of a folder, whatever its permissions say. The only way to find out is to write there.
    private static func tryOut(_ file: URL, _ folder: URL) throws {
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600), number = errno
        guard fd < 0 else { close(fd); unlink(file.path); return }
        if number == ENOSPC || number == EDQUOT { throw DatabaseError(file: "could not make \(file.path)", number) }
        throw CheckProblem("Verso can’t write in “\(folder.lastPathComponent)”. Choose another folder, or allow it in System Settings, Privacy & Security, Files and Folders.")
    }

    /// Left behind when Verso ended in the middle. Another Mac may be writing its own right now.
    private static func clearPartials(in folder: URL, _ mark: String, _ now: Date) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.wholeMatch(of: /\.Verso [0-9A-F]{6}\.partial/) != nil {
            let file = folder.appending(path: name), changed = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
            if name.contains(mark) || changed.map({ now.timeIntervalSince($0) > 7 * 86_400 }) == true { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// The newest first. Told by the names alone, because opening one could mean fetching all of it from a cloud.
    static func all(in folder: URL, _ mark: String, today: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.wholeMatch(of: /Verso \d{4}-\d\d-\d\d [0-9A-F]{6}\.versobackup/) != nil && $0.contains(" \(mark).") }.sorted {
            // A clock that was ahead once mustn't keep its backup at the front for years.
            let last = "Verso \(today) \(mark).\(Backup.ending)"
            return ($0 > last) == ($1 > last) ? $0 > $1 : $0 <= last
        }.map { folder.appending(path: $0) }
    }
}
