import Foundation

/// Bringing a backup back.
///
/// First everything is unpacked and checked beside the data, while Verso runs. Only at the next start, before anything is opened, do the
/// two change places, one after the other. Whenever that is cut short, the next start goes on where it was, so there is never half of
/// each. What was there before is kept in a folder of its own.
public enum Restore {
    private struct Plan: Codable { var before: String, watches: [Int] }

    private static func room(_ home: Home) -> URL { home.root.appending(path: "Restoring", directoryHint: .isDirectory) }
    private static func plan(_ home: Home) -> URL { home.root.appending(path: "restore.json") }
    private static let signIns = "sign-ins.versobackup"
    /// In this order. The log of a database goes before it, because it means nothing to another one.
    private static let places = ["verso.sqlite-wal", "verso.sqlite-shm", "verso.sqlite", "lock.json", "Notebook", "Clipboard", "Voice", "Icon", "Characters"]

    /// Everything but the change of places. After this Verso has to be started again.
    @discardableResult
    public static func prepare(_ file: URL, code: RecoveryCode, for home: Home, now: Date = .now) throws -> Backup.Manifest {
        let files = FileManager.default, room = room(home), key = BackupKey(code)
        try? files.removeItem(at: plan(home))
        try? files.removeItem(at: room)
        do {
            let (manifest, all) = try Backup.unpack(file, key: key, into: room)
            // Kept encrypted until the Keychain has them.
            let writer = try BackupFile.Writer(room.appending(path: signIns), key)
            try writer.write(JSONEncoder().encode(all))
            try writer.finish()
            let known: [Int]
            do { let now = try Database(looking: home.database.path); defer { now.close() }; known = try now.query("SELECT id FROM watches WHERE header_version > 0") { $0.int(0) } } catch { known = [] }
            var name = "Before restore \(Due(now, hasTime: false, calendar: .current).text)", number = 1
            while files.fileExists(atPath: home.root.appending(path: name).path) { number += 1; name = "Before restore \(Due(now, hasTime: false, calendar: .current).text) (\(number))" }
            // From here on it is going to happen.
            try Vault.replace(plan(home), with: JSONEncoder().encode(Plan(before: name, watches: known)))
            return manifest
        } catch {
            try? files.removeItem(at: room)
            throw error
        }
    }

    public static func isWaiting(_ home: Home) -> Bool { FileManager.default.fileExists(atPath: plan(home).path) }

    /// Called at every start, before the data is opened. Does nothing unless something is waiting.
    public static func finish(_ home: Home) throws {
        let files = FileManager.default, room = room(home)
        guard let data = try? Data(contentsOf: plan(home)), let plan = try? JSONDecoder().decode(Plan.self, from: data) else {
            // Cut short while it was still being unpacked.
            if files.fileExists(atPath: room.path) { try? files.removeItem(at: room) }
            return
        }
        let before = home.root.appending(path: plan.before, directoryHint: .isDirectory)
        try files.createDirectory(at: before, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in places {
            let new = room.appending(path: name).path, now = home.root.appending(path: name).path, old = before.appending(path: name).path
            // What the backup has nothing of stays as it is. The database’s companions and the lock belong to what was there before.
            let isCompanion = ["verso.sqlite-wal", "verso.sqlite-shm", "lock.json"].contains(name)
            guard files.fileExists(atPath: new) || isCompanion else { continue }
            if files.fileExists(atPath: now), !files.fileExists(atPath: old) { try files.moveItem(atPath: now, toPath: old) }
            if files.fileExists(atPath: new) { try files.moveItem(atPath: new, toPath: now) }
        }
        // The sign-ins are still to come. They need the Keychain, and the rest is safe already.
    }

    /// The last step, once Verso runs. False when the Keychain can’t take them right now: then the next start tries again.
    public static func bringSignIns(_ home: Home, key: BackupKey?, to secrets: any Secrets) -> Bool {
        guard let data = try? Data(contentsOf: plan(home)), let plan = try? JSONDecoder().decode(Plan.self, from: data) else { return true }
        let file = room(home).appending(path: signIns)
        if let key, let reader = try? BackupFile.Reader(file, key) {
            var text = Data()
            do { while try !reader.atEnd() { text += try reader.read(1) } } catch { text = Data() }
            let all = (try? JSONDecoder().decode([Backup.SignIn].self, from: text)) ?? []
            // A token of the watch that had this number before must not go to the one that has it now.
            for id in Set(plan.watches).subtracting(all.map(\.watch)) { guard secrets.set([:], for: id, at: "") else { return false } }
            for one in all { guard secrets.set(one.entry.headers, for: one.watch, at: one.entry.server) else { return false } }
        }
        try? FileManager.default.removeItem(at: room(home))
        try? FileManager.default.removeItem(at: self.plan(home))
        return true
    }
}
