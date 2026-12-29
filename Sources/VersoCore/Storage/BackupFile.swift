import CommonCrypto
import CryptoKit
import Foundation

/// What a backup is encrypted with. It comes from a recovery code or a password and lies in the Keychain, so that backups can be made
/// without anybody there. The code or the password itself is kept nowhere.
public struct BackupKey: Sendable, Equatable {
    let root: Data
    /// Only for a password: what else it takes to get the same key again. It is no secret, and stands at the beginning of every file.
    let stretch: Stretch?

    /// Trying a password costs whoever guesses as much as it costs here, over half a second on a Mac of 2026.
    struct Stretch: Sendable, Equatable {
        static let size = 20, usual: UInt32 = 2_000_000, allowed: ClosedRange<UInt32> = 100_000...20_000_000
        let salt: Data, rounds: UInt32

        init(rounds: UInt32 = usual) { (salt, self.rounds) = (SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }, rounds) }
        /// nil for a number of rounds that would weaken the key, or keep this Mac busy for minutes.
        init?(_ data: Data) {
            guard data.count == Self.size else { return nil }
            (salt, rounds) = (Data(data.prefix(16)), data.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard Self.allowed.contains(rounds) else { return nil }
        }
        var data: Data { salt + withUnsafeBytes(of: rounds.bigEndian) { Data($0) } }
    }

    /// Blocks for a moment. The same letters count as the same, however a keyboard puts them together.
    init(password: String, _ stretch: Stretch) {
        let letters = Array(password.precomposedStringWithCompatibilityMapping.utf8).map { CChar(bitPattern: $0) }, salt = Array(stretch.salt)
        var key = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), letters, letters.count, salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), stretch.rounds, &key, key.count)
        // Only for arguments that make no sense. A key of zeros must never be used.
        precondition(status == kCCSuccess)
        root = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), info: Data("Verso backup password 1".utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
        self.stretch = stretch
    }
    public static func new(password: String) -> BackupKey { BackupKey(password: password, Stretch()) }

    /// What anybody would try first: a famous one with some digits around it, or keys that lie side by side.
    private static func isCommon(_ password: String) -> Bool {
        let famous: Set = ["password", "passwort", "passw", "pass", "letmein", "welcome", "iloveyou", "admin", "administrator", "login", "secret", "changeme", "verso", "backup", "mybackup", "monkey", "dragon", "football", "cricket", "superman", "princess", "sunshine", "india"]
        let word = password.trimmingCharacters(in: .letters.inverted), plain = word.replacing("0", with: "o").replacing("@", with: "a").replacing("$", with: "s")
        if [plain, word.filter(\.isLetter)].contains(where: famous.contains) || Set(password).count < 5 { return true }
        let rows = ["01234567890", "abcdefghijklmnopqrstuvwxyz", "qwertyuiop", "asdfghjkl", "zxcvbnm"], sides = rows + rows.map { String($0.reversed()) }
        let letters = Array(password), near = zip(letters, letters.dropFirst()).filter { pair in pair.0 == pair.1 || sides.contains { $0.contains(String([pair.0, pair.1])) } }.count
        return near * 10 >= (letters.count - 1) * 7
    }

    public var hasPassword: Bool { stretch != nil }

    /// What is wrong with a new password, or nothing.
    public static func objection(to password: String, again: String) -> String? {
        if password.count < 10 { return "Use at least 10 characters. A few words in a row are easy to remember." }
        if isCommon(password.lowercased()) { return "That one is too easy to guess. A few words that don’t belong together are better." }
        return password == again ? nil : "The two passwords aren’t the same."
    }

    public init(_ code: RecoveryCode) {
        root = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: code.secret), info: Data("Verso backup 1".utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
        stretch = nil
    }
    /// As it was kept in the Keychain.
    init?(kept: [String: String]) {
        // Under another name, so that a Verso that knows no passwords doesn't take it for the key of a code.
        guard let data = (kept["key"] ?? kept["passwordKey"]).flatMap({ Data(base64Encoded: $0) }), data.count == 32 else { return nil }
        root = data
        stretch = kept["key"] == nil ? kept["password"].flatMap { Data(base64Encoded: $0) }.flatMap(Stretch.init) : nil
        // Without it nobody could open the files on another Mac.
        if kept["key"] == nil, stretch == nil { return nil }
    }
    var kept: [String: String] {
        let key = root.base64EncodedString()
        return stretch.map { ["passwordKey": key, "password": $0.data.base64EncodedString()] } ?? ["key": key]
    }

    /// Tells a wrong code from a damaged file, and gives nothing away.
    var id: Data { Data(HMAC<SHA256>.authenticationCode(for: Data("Verso backup id 1".utf8), using: SymmetricKey(data: root))).prefix(8) }

    /// Every file has a key of its own, so its pieces can simply be counted.
    func key(for salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: root), salt: salt, info: Data("Verso backup file 1".utf8), outputByteCount: 32)
    }
}

extension BackupKey {
    /// As it lies in the Keychain. The mark is in the names of the files made with it.
    public struct Kept: Sendable, Equatable { public let key: BackupKey; let mark: String }
    private static let address = "local.verso.backup"

    /// `.some(nil)` when there is none, nil when the Keychain can't say right now.
    public static func kept(in secrets: any Secrets) -> Kept?? { kept(SecretNumber.backup, in: secrets) }
    static func kept(_ number: Int, in secrets: any Secrets) -> Kept?? {
        guard let found = secrets.headers(for: number, at: address) else { return nil }
        guard let key = BackupKey(kept: found), let mark = found["mark"], mark.wholeMatch(of: /[0-9A-F]{6}/) != nil else { return .some(nil) }
        // A new Mac set up from the old one has the same Keychain, and then both would use the same names.
        var mac = [UInt8](repeating: 0, count: 16), wait = timespec(tv_sec: 1, tv_nsec: 0)
        guard gethostuuid(&mac, &wait) == 0 else { return nil }
        return .some(Kept(key: key, mark: SHA256.hash(data: Data(mark.utf8) + mac).prefix(3).map { String(format: "%02X", $0) }.joined()))
    }
    /// It gets a mark nobody has used.
    public static func keep(_ key: BackupKey?, in secrets: any Secrets) -> Bool { keep(key, SecretNumber.backup, in: secrets) }
    static func keep(_ key: BackupKey?, _ number: Int, in secrets: any Secrets) -> Bool {
        secrets.set(key.map { $0.kept.merging(["mark": String(UUID().uuidString.prefix(6))]) { $1 } } ?? [:], for: number, at: address)
    }
}

public enum BackupProblem: Error, Equatable {
    case wrongCode, damaged, notABackup
    /// Made by a Verso that knows more than this one.
    case newer
}

/// A file of any size, encrypted with AES-256-GCM in pieces of one megabyte, so that it never has to be in memory as a whole.
///
/// First the beginning: 16 letters, with a password also its salt and rounds, then the id of the key and a salt.
/// Then the pieces. Each one is sealed together with the beginning, its
/// number and whether it is the last, so none can be changed, left out, moved, or taken from another file without being noticed.
enum BackupFile {
    static let magic = Data("Verso backup 1\0\0".utf8), piece = 1 << 20, tag = 16
    /// Followed by `BackupKey.Stretch`.
    static let passwordMagic = Data("Verso backup 1\0\u{1}".utf8)

    /// Whether it takes a password, which one can only tell from the file. nil for a code.
    static func stretch(of url: URL) throws -> BackupKey.Stretch? { try start(open(url)).stretch }

    private static func open(_ url: URL) throws -> FileHandle {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw DatabaseError(file: "could not open \(url.path)") }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Everything before the pieces.
    private static func start(_ file: FileHandle) throws -> (all: Data, stretch: BackupKey.Stretch?, id: Data, salt: Data) {
        func read(_ count: Int) throws -> Data {
            let data = try file.read(upToCount: count) ?? Data()
            guard data.count == count else { throw BackupProblem.damaged }
            return data
        }
        let kind = try file.read(upToCount: magic.count) ?? Data()
        guard kind.prefix(12) == magic.prefix(12) else { throw BackupProblem.notABackup }
        guard kind == magic || kind == passwordMagic else { throw kind.count == magic.count ? BackupProblem.newer : .damaged }
        let more = kind == passwordMagic ? try read(BackupKey.Stretch.size) : Data(), stretch = BackupKey.Stretch(more)
        guard stretch != nil || more.isEmpty else { throw BackupProblem.damaged }
        let id = try read(8), salt = try read(32)
        return (kind + more + id + salt, stretch, id, salt)
    }

    private static func nonce(_ number: UInt64) throws -> AES.GCM.Nonce { try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: number.bigEndian) { Data($0) }) }
    private static func label(_ beginning: Data, _ number: UInt64, _ isLast: Bool) -> Data { beginning + withUnsafeBytes(of: number.bigEndian) { Data($0) } + [isLast ? 1 : 0] }

    final class Writer {
        private let file: FileHandle, key: SymmetricKey, beginning: Data
        private var waiting = Data(), number: UInt64 = 0

        init(_ url: URL, _ key: BackupKey) throws {
            let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw DatabaseError(file: "could not make \(url.path)") }
            file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            (self.key, beginning) = (key.key(for: salt), (key.stretch.map { BackupFile.passwordMagic + $0.data } ?? BackupFile.magic) + key.id + salt)
            try file.write(contentsOf: beginning)
        }

        func write(_ data: Data) throws {
            var rest = data[...]
            while !rest.isEmpty {
                // The last piece is only known at the end, so a full one is kept back until more comes.
                if waiting.count == BackupFile.piece { try seal(waiting, isLast: false); waiting = Data() }
                let part = rest.prefix(BackupFile.piece - waiting.count)
                waiting += part
                rest = rest.dropFirst(part.count)
            }
        }

        /// Not before this is it a backup. The contents have to reach the disk before anybody relies on them.
        func finish() throws {
            try seal(waiting, isLast: true)
            waiting = Data()
            guard fcntl(file.fileDescriptor, F_FULLFSYNC) == 0 || fsync(file.fileDescriptor) == 0 else { throw DatabaseError(file: "could not finish the backup") }
            try file.close()
        }

        private func seal(_ part: Data, isLast: Bool) throws {
            let box = try AES.GCM.seal(part, using: key, nonce: nonce(number), authenticating: label(beginning, number, isLast))
            try file.write(contentsOf: box.ciphertext + box.tag)
            number += 1
        }
    }

    final class Reader {
        private let file: FileHandle, key: SymmetricKey, beginning: Data
        private var number: UInt64 = 0, next: Data, open = Data()
        private(set) var isDone = false

        init(_ url: URL, _ key: BackupKey) throws {
            file = try BackupFile.open(url)
            let start = try BackupFile.start(file)
            beginning = start.all
            guard start.id == key.id else { throw BackupProblem.wrongCode }
            self.key = key.key(for: start.salt)
            next = try file.read(upToCount: BackupFile.piece + BackupFile.tag) ?? Data()
        }

        /// Exactly this many bytes. Nothing is handed out before it has been checked.
        func read(_ count: Int) throws -> Data {
            while open.count < count { guard !isDone else { throw BackupProblem.damaged }; try more() }
            defer { open = Data(open.dropFirst(count)) }
            return Data(open.prefix(count))
        }

        /// True when nothing is left. A file that has been cut off never gets this far.
        func atEnd() throws -> Bool {
            while open.isEmpty, !isDone { try more() }
            return open.isEmpty
        }

        private func more() throws {
            let piece = next
            guard piece.count >= BackupFile.tag else { throw BackupProblem.damaged }
            next = piece.count < BackupFile.piece + BackupFile.tag ? Data() : try file.read(upToCount: BackupFile.piece + BackupFile.tag) ?? Data()
            isDone = next.isEmpty
            do {
                let box = try AES.GCM.SealedBox(nonce: nonce(number), ciphertext: piece.dropLast(BackupFile.tag), tag: piece.suffix(BackupFile.tag))
                open += try AES.GCM.open(box, using: key, authenticating: label(beginning, number, isDone))
            } catch { throw BackupProblem.damaged }
            number += 1
        }
    }
}
