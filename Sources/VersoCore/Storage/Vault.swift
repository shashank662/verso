import CryptoKit
import Foundation
import LocalAuthentication
import SQLite3

/// The key of an encrypted folder, written down for a person: 52 letters and digits in groups of four. Without I, L, O and U, so nothing
/// can be mistaken for something else.
public struct RecoveryCode: Sendable, Equatable {
    let secret: Data
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    init(secret: Data) { self.secret = secret }
    public static func new() -> RecoveryCode { RecoveryCode(secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }

    /// 256 bits need four more to fill the last letter. They notice a typing mistake.
    private static func bits(_ secret: Data) -> [Bool] {
        var bytes = [UInt8](secret)
        bytes += Data(SHA256.hash(data: secret)).prefix(1)
        let all: [Bool] = bytes.flatMap { byte in (0..<8).map { byte & (0x80 >> $0) != 0 } }
        return Array(all.dropLast(4))
    }

    public var text: String {
        let bits = Self.bits(secret)
        let letters = stride(from: 0, to: bits.count, by: 5).map { at in
            Self.letters[bits[at..<(at + 5)].reduce(0) { $0 << 1 | ($1 ? 1 : 0) }]
        }
        return stride(from: 0, to: letters.count, by: 4).map { String(letters[$0..<($0 + 4)]) }.joined(separator: "-")
    }

    /// Forgives spaces, dashes, small letters and the usual mix-ups.
    public init?(_ text: String) {
        var bits: [Bool] = []
        for letter in text.uppercased() where !letter.isWhitespace && !"-–—".contains(letter) {
            let clear: Character = letter == "O" ? "0" : letter == "I" || letter == "L" ? "1" : letter
            guard bits.count < 260, let value = Self.letters.firstIndex(of: clear) else { return nil }
            bits += (0..<5).map { value & (16 >> $0) != 0 }
        }
        guard bits.count == 260 else { return nil }
        let bytes = stride(from: 0, to: 256, by: 8).map { at in bits[at..<(at + 8)].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) } }
        secret = Data(bytes)
        guard Self.bits(secret) == bits else { return nil }
    }
}

/// Encrypting everything Verso keeps, for those who want it.
///
/// The data is encrypted with AES-256. Its key can only be opened by the security chip of this Mac, with ML-KEM-1024, after Touch ID or
/// the password. The recovery code is the same key on paper, for the day this Mac is gone.
public enum Vault {
    /// Lies open in the folder. Useless to anybody without this Mac’s chip and its owner.
    struct Lock: Codable, Equatable {
        var version = 1
        /// Set while it is being switched off.
        var isLeaving = false
        var chip, capsule, secret, check: Data
    }

    public enum State: Equatable, Sendable {
        case off, on
        /// The file that belongs to this Mac’s chip is gone. Only the code can help.
        case needsCode
    }

    public enum Problem: Error, Equatable { case cancelled, wrongCode, needsCode, unavailable, newer }

    /// The security chip. Tests bring their own, because the real one asks for a finger.
    public struct Chip: Sendable {
        /// A new key in the chip: how to find it again, a secret packed for it, and that secret.
        var make: @Sendable () throws -> (chip: Data, capsule: Data, shared: SymmetricKey)
        /// Asks for Touch ID or the password.
        var open: @Sendable (_ chip: Data, _ capsule: Data) throws -> SymmetricKey

        public static let real = Chip(make: {
            guard SecureEnclave.isAvailable,
                  let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil)
            else { throw Problem.unavailable }
            let key = try SecureEnclave.MLKEM1024.PrivateKey(accessControl: access)
            let packed = try key.publicKey.encapsulate()
            return (key.dataRepresentation, packed.encapsulated, packed.sharedSecret)
        }, open: { chip, capsule in
            guard SecureEnclave.isAvailable else { throw Problem.needsCode }
            let context = LAContext()
            context.localizedReason = "open your notes, tasks and copies"
            // A key of another Mac’s chip fails right here, before anybody is asked.
            guard let key = try? SecureEnclave.MLKEM1024.PrivateKey(dataRepresentation: chip, authenticationContext: context) else { throw Problem.needsCode }
            return try key.decapsulate(capsule)
        })
    }

    static func file(_ home: Home) -> URL { home.root.appending(path: "lock.json") }

    private static func lock(_ home: Home) throws -> Lock? {
        guard FileManager.default.fileExists(atPath: file(home).path) else { return nil }
        guard let lock = try? JSONDecoder().decode(Lock.self, from: Data(contentsOf: file(home))) else { return nil }
        guard lock.version == 1 else { throw Problem.newer }
        return lock
    }

    private static func save(_ lock: Lock, _ home: Home) throws {
        try JSONEncoder().encode(lock).write(to: file(home), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(home).path)
    }

    public static func state(_ home: Home = .standard) throws -> State {
        if try lock(home) != nil { return .on }
        return try Sealed.kind(ofDatabase: home.database.path) == .sealed ? .needsCode : .off
    }

    /// Whether this folder is open with a key right now.
    public static func isOpen(_ home: Home) -> Bool { Sealed.key(for: home.database.path) != nil }

    // MARK: On and off

    /// Only prepares it. What is there gets encrypted at the next start, once the chip has proven that it opens the lock.
    public static func turnOn(_ code: RecoveryCode, _ home: Home, chip: Chip = .real) throws {
        let made = try chip.make()
        guard let secret = try AES.GCM.seal(code.secret, using: made.shared).combined else { throw Problem.unavailable }
        try save(Lock(chip: made.chip, capsule: made.capsule, secret: secret, check: VaultKey(code.secret).check), home)
    }

    /// Also only prepares it.
    public static func turnOff(_ home: Home) throws {
        guard var lock = try lock(home) else { return }
        lock.isLeaving = true
        try save(lock, home)
    }

    /// Nothing has been encrypted yet, so it can simply be left alone.
    public static func canForget(_ home: Home) -> Bool { (try? Sealed.kind(ofDatabase: home.database.path)) == .plain }
    public static func forget(_ home: Home) throws {
        guard canForget(home) else { return }
        try FileManager.default.removeItem(at: file(home))
    }

    // MARK: Opening

    /// Blocks until somebody has answered.
    public static func unlock(_ home: Home, chip: Chip = .real) throws {
        guard let lock = try lock(home) else { throw Problem.needsCode }
        let shared: SymmetricKey
        do { shared = try chip.open(lock.chip, lock.capsule) }
        catch let problem as Problem { throw problem }
        catch let error as LAError where error.code == .passcodeNotSet { throw Problem.needsCode }
        catch { throw Problem.cancelled }
        guard let secret = try? AES.GCM.open(AES.GCM.SealedBox(combined: lock.secret), using: shared) else { throw Problem.needsCode }
        let key = VaultKey(secret)
        guard key.check == lock.check else { throw Problem.needsCode }
        Sealed.use(key, for: home)
    }

    /// On another Mac, or after the chip has lost its key. Makes a new lock for this Mac, so the code is only needed once.
    public static func unlock(_ home: Home, with code: RecoveryCode, chip: Chip = .real) throws {
        let key = VaultKey(code.secret), lock = try lock(home)
        if let lock { guard key.check == lock.check else { throw Problem.wrongCode } }
        Sealed.use(key, for: home)
        do {
            // Without the lock file only the database can tell whether this is the right code.
            if lock == nil, try Sealed.kind(ofDatabase: home.database.path) == .sealed { _ = try Database(reading: home.database.path).first("PRAGMA user_version") { $0.int(0) } }
        } catch let error as DatabaseError where error.isCorruption {
            Sealed.use(nil, for: home)
            throw Problem.wrongCode
        }
        // Should this Mac have no such chip, the code is asked for again next time.
        try? turnOn(code, home, chip: chip)
        if lock?.isLeaving == true { try? turnOff(home) }
    }

    // MARK: Converting

    /// Brings the folder to where it should be. It may be stopped at any moment and goes on at the next start: every file says itself
    /// whether it is encrypted, and each is replaced in one step.
    public static func settle(_ home: Home) throws {
        guard isOpen(home), let lock = try lock(home) else { return }
        let sealing = !lock.isLeaving
        clean(home)
        do { try convert(home.database, sealing) } catch {
            // Without its key a readable folder stays what it is, and an ordinary start can repair it.
            if sealing, canForget(home) { Sealed.use(nil, for: home) }
            throw error
        }
        for backup in home.backupFiles() {
            do { try convert(backup, sealing) } catch let error as DatabaseError where error.isCorruption { try convert(file: backup, sealing) }
        }
        let clips = home.clips.appending(path: "clips.sqlite")
        do { try convert(clips, sealing) } catch let error as DatabaseError where error.isCorruption { /* It is replaced when it is opened. */ }
        for folder in [home.root, home.voice, home.notebook, home.clips, home.clips.appending(path: "Pictures", directoryHint: .isDirectory)] {
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? [] where isPrivate(file, in: folder, home) {
                try convert(file: file, sealing)
            }
        }
        guard sealing else {
            Sealed.use(nil, for: home)
            try FileManager.default.removeItem(at: self.file(home))
            return
        }
    }

    /// What an interrupted start or a crash while a recording was open has left.
    private static func clean(_ home: Home) {
        for folder in [home.root, home.voice, home.notebook, home.clips, home.clips.appending(path: "Pictures", directoryHint: .isDirectory), home.backups] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            where name.wholeMatch(of: /\.[A-Fa-f0-9-]{36}\.(converting(-wal|-shm|-journal)?|opened\.(m4a|aac))/) != nil {
                unlink(folder.appending(path: name).path)
            }
        }
    }

    /// Damaged databases that were set aside, recordings and pictures. A recording that never got finished is dealt with later, in the open.
    private static func isPrivate(_ file: URL, in folder: URL, _ home: Home) -> Bool {
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return false }
        let name = file.lastPathComponent
        if folder == home.root || folder == home.clips { return name.hasPrefix("damaged-") }
        if folder == home.voice { return !name.hasPrefix(".") && !name.hasPrefix(VoiceFiles.unfinished) }
        return Pictures.valid(name)
    }

    private static func convert(file: URL, _ sealing: Bool) throws {
        guard Sealed.isSealedFile(file) != sealing else { return }
        let data = try Data(contentsOf: file)
        try replace(file, with: sealing ? Sealed.pack(data, for: file) : Sealed.unpack(data, from: file))
    }

    /// In one step, and only once the new one has reached the disk.
    static func replace(_ file: URL, with data: Data) throws {
        let partial = file.deletingLastPathComponent().appending(path: ".\(UUID()).converting")
        defer { unlink(partial.path) }
        let fd = open(partial.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        if fcntl(fd, F_FULLFSYNC) != 0 { try handle.synchronize() }
        try handle.close()
        guard rename(partial.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    private static func convert(_ database: URL, _ sealing: Bool) throws {
        let kind = try Sealed.kind(ofDatabase: database.path)
        // One whose contents were packed as a file, because it couldn’t be read.
        if Sealed.isSealedFile(database) { return try convert(file: database, sealing) }
        // A damaged one is left to whoever opens it. That sets it aside and brings back a backup.
        guard kind == (sealing ? .plain : .sealed) else { return }
        let version: Int
        do {
            let db = try Database(opening: database.path)
            defer { db.close() }
            version = db.version
            try db.checkHealth()
            // Takes in what is still in the log and removes it. A log left behind would belong to another file afterwards.
            if !db.isSealed { try db.execute("PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode = DELETE") }
            else { try db.execute("PRAGMA wal_checkpoint(TRUNCATE)") }
        }
        var log = stat()
        guard stat(database.path + "-wal", &log) != 0 || log.st_size == 0 else { throw DatabaseError(code: SQLITE_BUSY, message: "Something else is using the data.") }
        let target = database.deletingLastPathComponent().appending(path: ".\(UUID()).converting")
        defer { for end in ["", "-wal", "-shm", "-journal"] { unlink(target.path + end) } }
        try Database.snapshot(of: database.path, to: target.path, sealing: sealing)
        do {
            let copy = try Database(opening: target.path)
            defer { copy.close() }
            try copy.checkHealth()
            guard copy.version == version, copy.isSealed == sealing else { throw DatabaseError(code: SQLITE_ERROR, message: "The copy isn’t complete.") }
        }
        for end in ["-wal", "-shm", "-journal"] { unlink(database.path + end) }
        guard rename(target.path, database.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
