import Foundation

/// Bringing a backup back.
///
/// First everything is unpacked and checked beside the data, while Verso runs. Only at the next start, before anything is opened, do the
/// two change places, one after the other. Whenever that is cut short, the next start goes on where it was, so there is never half of
/// each. What was there before is kept in a folder of its own.
public enum Restore {
    private struct Plan: Codable {
        var before: String
        /// The places the backup has something for.
        var brings: [String]
        /// Recordings that belong to an idea in the backup.
        var recordings: [String]
        var wasEncrypted: Bool, hadSignIns: Bool
        /// Watches with a token, before and in the backup, and how often each has got a new one there.
        var watches: [Int], versions: [Int: Int]
    }

    private static func room(_ home: Home) -> URL { home.root.appending(path: "Restoring", directoryHint: .isDirectory) }
    private static func planFile(_ home: Home) -> URL { home.root.appending(path: "restore.json") }
    private static let signIns = "sign-ins.versobackup", database = "verso.sqlite"
    private static let folders = ["Notebook", "Clipboard", "Voice", "Icon", "Characters"]

    /// Also a link that leads nowhere.
    static func isThere(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    // MARK: Preparing

    /// Everything but the change of places. After this Verso has to be started again.
    @discardableResult
    public static func prepare(_ file: URL, key: BackupKey, for home: Home, secrets: any Secrets, now: Date = .now) throws -> Backup.Manifest {
        guard !owesSignIns(home) else { throw CheckProblem("The last restore isn’t finished, because the Keychain is locked. Unlock it and try again.") }
        try forget(home, secrets)
        let room = room(home)
        do {
            let (manifest, all) = try Backup.unpack(file, key: key, into: room)
            let brings = folders.filter { isThere(room.appending(path: $0)) }
            // Kept encrypted until the Keychain has them.
            let writer = try BackupFile.Writer(room.appending(path: signIns), key), list = try JSONEncoder().encode(all)
            try writer.write(withUnsafeBytes(of: UInt64(list.count).bigEndian) { Data($0) } + list)
            try writer.finish()
            guard BackupKey.keep(key, SecretNumber.restored, in: secrets) else { throw CheckProblem("The Keychain is locked, so nothing was restored. Try again.") }
            let restored = room.appending(path: database).path
            let names = try { let new = try Database(looking: restored); defer { new.close() }; return try new.query("SELECT audio_file FROM ideas WHERE audio_file IS NOT NULL") { $0.text(0) } }()
            let day = Due(now, hasTime: false, calendar: .current).text
            var name = "Before restore \(day)", number = 1
            while isThere(home.root.appending(path: name)) { number += 1; name = "Before restore \(day) (\(number))" }
            // A database that can't be read has no watches either.
            let plan = try Plan(before: name, brings: brings, recordings: names,
                                wasEncrypted: isThere(Vault.file(home)) || Sealed.kind(ofDatabase: home.database.path) == .sealed,
                                hadSignIns: manifest.parts.contains(.signIns), watches: Array(((try? versions(home.database.path)) ?? [:]).keys), versions: versions(restored))
            // From here on it is going to happen.
            try Vault.replace(planFile(home), with: JSONEncoder().encode(plan))
            return manifest
        } catch {
            try? forget(home, secrets)
            throw error
        }
    }

    private static func versions(_ path: String) throws -> [Int: Int] {
        let database = try Database(looking: path)
        defer { database.close() }
        return try Dictionary(uniqueKeysWithValues: database.query("SELECT id, header_version FROM watches WHERE header_version > 0") { ($0.int(0), $0.int(1)) })
    }

    /// Between preparing and the next start there is still a way back.
    public static func forget(_ home: Home, _ secrets: any Secrets) throws {
        guard isThere(planFile(home)) || isThere(room(home)) else { return }
        for old in [planFile(home), room(home)] where isThere(old) { try FileManager.default.removeItem(at: old) }
        _ = BackupKey.keep(nil, SecretNumber.restored, in: secrets)
    }

    /// The next start changes everything.
    public static func isWaiting(_ home: Home) -> Bool { isThere(planFile(home)) && isThere(room(home).appending(path: database)) }
    /// The data is back, but the Keychain hasn't taken the passwords and tokens yet.
    public static func owesSignIns(_ home: Home) -> Bool { isThere(planFile(home)) && !isThere(room(home).appending(path: database)) }

    // MARK: Changing places

    public enum Change: Sendable { case none, restored, failed }

    /// Called at every start, before the data is opened.
    @discardableResult
    public static func finish(_ home: Home) throws -> Change {
        let files = FileManager.default, room = room(home)
        guard isThere(planFile(home)) else {
            // Cut short while it was still being unpacked.
            try? files.removeItem(at: room)
            return .none
        }
        // The database goes last. Once it is in its place the rest is too, and nothing of this may happen a second time.
        guard isWaiting(home) else { return .none }
        let data = try Data(contentsOf: planFile(home))
        guard let plan = try? JSONDecoder().decode(Plan.self, from: data) else {
            // Written by another version. The backup itself still has everything, so Verso goes on with what was here.
            guard isThere(home.database) else { throw CheckProblem("A restore was cut short and can’t be finished. Your data is safe in the folder “Before restore”, inside Verso’s folder.") }
            for old in [planFile(home), room] { try files.removeItem(at: old) }
            return .failed
        }
        let before = home.root.appending(path: plan.before, directoryHint: .isDirectory)
        try files.createDirectory(at: before, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        func setAside(_ name: String) throws {
            let now = home.root.appending(path: name)
            guard isThere(now) else { return }
            var old = before.appending(path: name), number = 1
            if isThere(old) {
                // Cut short, and an empty folder has been made here since. Only empty ones go this way.
                if rmdir(now.path) == 0 { return }
                while isThere(old) { number += 1; old = before.appending(path: "\(name) (\(number))") }
            }
            try files.moveItem(at: now, to: old)
        }
        // The key of an encrypted folder goes with it, and so does everything it opens.
        try setAside("lock.json")
        // The daily copies are of the other data. One of them must never step in for the new database.
        for name in ["Backups"] + (plan.wasEncrypted ? ["Inbox"] : []) { try setAside(name) }
        for name in folders {
            if isThere(room.appending(path: name)) {
                try setAside(name)
                try files.moveItem(at: room.appending(path: name), to: home.root.appending(path: name))
            } else if !plan.brings.contains(name), plan.wasEncrypted || name == "Notebook" {
                // Pictures the new database doesn't know would be cleared away in time.
                try setAside(name)
            }
        }
        // The others stay as they are, but a recording without an idea would come back as one.
        if !plan.brings.contains("Voice"), !plan.wasEncrypted {
            for name in (try? files.contentsOfDirectory(atPath: home.voice.path)) ?? [] where !plan.recordings.contains(name) {
                try files.createDirectory(at: before.appending(path: "Voice"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try setAside("Voice/" + name)
            }
        }
        // The log of a database means nothing to another one.
        for name in [database + "-wal", database + "-shm", database] { try setAside(name) }
        try files.moveItem(at: room.appending(path: database), to: home.database)
        return .restored
    }

    // MARK: Passwords and tokens

    public enum Outcome: Sendable, Equatable {
        /// `nothing` also when the backup was made without them.
        case nothing, done
        /// The Keychain can't take anything right now.
        case later(hasSignIns: Bool)
        /// Its key is gone, or they can't be read. The backup itself still has them.
        case lost
    }

    /// The last step, once the data is back. Blocks for a moment.
    public static func bringSignIns(_ home: Home, to secrets: any Secrets) -> Outcome {
        guard owesSignIns(home) else { return .nothing }
        guard let data = try? Data(contentsOf: planFile(home)) else { return .later(hasSignIns: true) }
        let plan = try? JSONDecoder().decode(Plan.self, from: data), hasSignIns = plan?.hadSignIns ?? true, later = Outcome.later(hasSignIns: hasSignIns)
        guard let kept = BackupKey.kept(SecretNumber.restored, in: secrets) else { return later }
        guard let plan, let key = kept?.key, let all = try? read(room(home).appending(path: signIns), key) else {
            // With another mark, so that the backups from before the restore stay all the same.
            guard let own = BackupKey.kept(in: secrets), BackupKey.keep(own?.key, in: secrets), (try? forget(home, secrets)) != nil else { return later }
            return hasSignIns ? .lost : .nothing
        }
        if hasSignIns {
            for id in Set(plan.watches).union(all.map(\.watch)) {
                // Read each time, because somebody may be entering one right now.
                guard let now = try? versions(home.database.path) else { return later }
                // A newer one stays.
                if let version = now[id], version != plan.versions[id] { continue }
                // A token of the watch that had this number before must not go to the one that has it now, and a watch that has been deleted
                // since needs none.
                let entry = id > 0 && now[id] == nil ? nil : all.first { $0.watch == id }?.entry
                guard secrets.set(entry?.headers ?? [:], for: id, at: entry?.server ?? "") else { return later }
            }
        }
        // The code somebody has on paper is the one that goes on being used.
        guard BackupKey.keep(key, in: secrets), (try? forget(home, secrets)) != nil else { return later }
        return hasSignIns ? .done : .nothing
    }

    private static func read(_ file: URL, _ key: BackupKey) throws -> [Backup.SignIn] {
        let reader = try BackupFile.Reader(file, key), count = try reader.read(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard count < 1 << 24 else { throw BackupProblem.damaged }
        return try JSONDecoder().decode([Backup.SignIn].self, from: reader.read(Int(count)))
    }
}
