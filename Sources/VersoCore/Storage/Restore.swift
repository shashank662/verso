import Foundation

/// Bringing a backup back.
///
/// First everything is unpacked and checked beside the data, while Verso runs. Only at the next start, before anything is opened, do the
/// two change places, one after the other. Whenever that is cut short, the next start goes on where it was, so there is never half of
/// each. What was there before is kept in a folder of its own.
public enum Restore {
    /// `brings` are the places the backup has something for.
    private struct Plan: Codable { var before: String, watches: [Int], brings: [String] }

    private static func room(_ home: Home) -> URL { home.root.appending(path: "Restoring", directoryHint: .isDirectory) }
    private static func plan(_ home: Home) -> URL { home.root.appending(path: "restore.json") }
    private static let signIns = "sign-ins.versobackup"
    private static let folders = ["Notebook", "Clipboard", "Voice", "Icon", "Characters"]
    /// The numbers of the watches start at one. These two lie next to them in the Keychain.
    static let keyNumber = -2, usedKeyNumber = -3, keyAddress = "local.verso.backup"

    // MARK: The key

    /// What backups are made with. `.some(nil)` when there is none, nil when the Keychain can't say right now.
    public static func key(in secrets: any Secrets) -> BackupKey?? { key(keyNumber, in: secrets) }
    private static func key(_ number: Int, in secrets: any Secrets) -> BackupKey?? {
        guard let found = secrets.headers(for: number, at: keyAddress) else { return nil }
        return .some(found["key"].flatMap(BackupKey.init(kept:)))
    }
    public static func keep(_ key: BackupKey?, in secrets: any Secrets) -> Bool { keep(key, keyNumber, secrets) }
    private static func keep(_ key: BackupKey?, _ number: Int, _ secrets: any Secrets) -> Bool { secrets.set(key.map { ["key": $0.kept] } ?? [:], for: number, at: keyAddress) }

    // MARK: The steps

    /// Everything but the change of places. After this Verso has to be started again.
    @discardableResult
    public static func prepare(_ file: URL, key: BackupKey, for home: Home, secrets: any Secrets, now: Date = .now) throws -> Backup.Manifest {
        let files = FileManager.default, room = room(home)
        try forget(home)
        do {
            let (manifest, all) = try Backup.unpack(file, key: key, into: room)
            let brings = folders.filter { isThere(room.appending(path: $0)) }
            // Kept encrypted until the Keychain has them.
            let writer = try BackupFile.Writer(room.appending(path: signIns), key)
            try writer.write(JSONEncoder().encode(all))
            try writer.finish()
            guard keep(key, usedKeyNumber, secrets) else { throw CheckProblem("The Keychain is locked, so nothing was restored. Try again.") }
            // A database that can't be read has no watches either.
            let known = (try? watches(home)) ?? []
            let day = Due(now, hasTime: false, calendar: .current).text
            var name = "Before restore \(day)", number = 1
            while isThere(home.root.appending(path: name)) { number += 1; name = "Before restore \(day) (\(number))" }
            // From here on it is going to happen.
            try Vault.replace(plan(home), with: JSONEncoder().encode(Plan(before: name, watches: known, brings: brings)))
            return manifest
        } catch {
            try? files.removeItem(at: room)
            throw error
        }
    }

    private static func watches(_ home: Home) throws -> [Int] {
        let database = try Database(looking: home.database.path)
        defer { database.close() }
        return try database.query("SELECT id FROM watches WHERE header_version > 0") { $0.int(0) }
    }

    /// Between preparing and the next start there is still a way back.
    public static func forget(_ home: Home) throws {
        for old in [plan(home), room(home)] where isThere(old) { try FileManager.default.removeItem(at: old) }
    }

    public static func isWaiting(_ home: Home) -> Bool { isThere(plan(home)) }

    /// Also a link that leads nowhere.
    private static func isThere(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    /// Called at every start, before the data is opened. Does nothing unless something is waiting.
    public static func finish(_ home: Home) throws {
        let files = FileManager.default, room = room(home)
        guard isWaiting(home) else {
            // Cut short while it was still being unpacked.
            try? files.removeItem(at: room)
            return
        }
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: plan(home)))
        // The database goes last. Once it is in its place the rest is too, and nothing of this may happen a second time.
        guard isThere(room.appending(path: "verso.sqlite")) else { return }
        let before = home.root.appending(path: plan.before, directoryHint: .isDirectory)
        try files.createDirectory(at: before, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        func setAside(_ name: String) throws {
            let now = home.root.appending(path: name), old = before.appending(path: name)
            if isThere(now), !isThere(old) { try files.moveItem(at: now, to: old) }
        }
        // The key of an encrypted folder goes with it, and so does everything it opens.
        try setAside("lock.json")
        let wasEncrypted = isThere(before.appending(path: "lock.json"))
        for name in folders + (wasEncrypted ? ["Backups", "Inbox"] : []) {
            if !plan.brings.contains(name) {
                // What the backup has nothing of stays as it is.
                if wasEncrypted { try setAside(name) }
            } else if isThere(room.appending(path: name)) {
                try setAside(name)
                try files.moveItem(at: room.appending(path: name), to: home.root.appending(path: name))
            }
        }
        // The log of a database means nothing to another one.
        for name in ["verso.sqlite-wal", "verso.sqlite-shm", "verso.sqlite"] { try setAside(name) }
        try files.moveItem(at: room.appending(path: "verso.sqlite"), to: home.database)
    }

    /// The last step, once Verso runs. False when the Keychain can't take them right now: then the next start tries again.
    public static func bringSignIns(_ home: Home, to secrets: any Secrets) -> Bool {
        guard isWaiting(home) else { return true }
        guard let data = try? Data(contentsOf: plan(home)), let plan = try? JSONDecoder().decode(Plan.self, from: data), let key = key(usedKeyNumber, in: secrets) else { return false }
        let file = room(home).appending(path: signIns)
        if let key, let reader = try? BackupFile.Reader(file, key) {
            var text = Data()
            do { while try !reader.atEnd() { text += try reader.read(1) } } catch { text = Data() }
            let all = (try? JSONDecoder().decode([Backup.SignIn].self, from: text)) ?? []
            // A token of the watch that had this number before must not go to the one that has it now.
            for id in Set(plan.watches).subtracting(all.map(\.watch)) { guard secrets.set([:], for: id, at: "") else { return false } }
            for one in all { guard secrets.set(one.entry.headers, for: one.watch, at: one.entry.server) else { return false } }
            // The code somebody has on paper is the one that goes on being used.
            guard keep(key, in: secrets) else { return false }
        }
        guard (try? forget(home)) != nil else { return false }
        _ = keep(nil, usedKeyNumber, secrets)
        return true
    }
}
