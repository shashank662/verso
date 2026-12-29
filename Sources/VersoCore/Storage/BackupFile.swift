import CryptoKit
import Foundation

/// What a backup is encrypted with. It comes from a recovery code and lies in the Keychain, so that backups can be made without anybody
/// there. The code itself is on paper only.
public struct BackupKey: Sendable, Equatable {
    let root: Data

    public init(_ code: RecoveryCode) {
        root = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: code.secret), info: Data("Verso backup 1".utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
    }
    /// As it was kept in the Keychain.
    init?(kept text: String) {
        guard let data = Data(base64Encoded: text), data.count == 32 else { return nil }
        root = data
    }
    var kept: String { root.base64EncodedString() }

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
        guard let key = found["key"].flatMap(BackupKey.init(kept:)), let mark = found["mark"], mark.wholeMatch(of: /[0-9A-F]{6}/) != nil else { return .some(nil) }
        // A new Mac set up from the old one has the same Keychain, and then both would use the same names.
        var mac = [UInt8](repeating: 0, count: 16), wait = timespec(tv_sec: 1, tv_nsec: 0)
        guard gethostuuid(&mac, &wait) == 0 else { return nil }
        return .some(Kept(key: key, mark: SHA256.hash(data: Data(mark.utf8) + mac).prefix(3).map { String(format: "%02X", $0) }.joined()))
    }
    /// It gets a mark nobody has used.
    public static func keep(_ key: BackupKey?, in secrets: any Secrets) -> Bool { keep(key, SecretNumber.backup, in: secrets) }
    static func keep(_ key: BackupKey?, _ number: Int, in secrets: any Secrets) -> Bool {
        secrets.set(key.map { ["key": $0.kept, "mark": String(UUID().uuidString.prefix(6))] } ?? [:], for: number, at: address)
    }
}

public enum BackupProblem: Error, Equatable {
    case wrongCode, damaged, notABackup
    /// Made by a Verso that knows more than this one.
    case newer
}

/// A file of any size, encrypted with AES-256-GCM in pieces of one megabyte, so that it never has to be in memory as a whole.
///
/// First the beginning: 16 letters, the id of the key and a salt. Then the pieces. Each one is sealed together with the beginning, its
/// number and whether it is the last, so none can be changed, left out, moved, or taken from another file without being noticed.
enum BackupFile {
    static let magic = Data("Verso backup 1\0\0".utf8), piece = 1 << 20, tag = 16
    static let start = magic.count + 8 + 32

    private static func nonce(_ number: UInt64) throws -> AES.GCM.Nonce { try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: number.bigEndian) { Data($0) }) }
    private static func label(_ beginning: Data, _ number: UInt64, _ isLast: Bool) -> Data { beginning + withUnsafeBytes(of: number.bigEndian) { Data($0) } + [isLast ? 1 : 0] }

    final class Writer {
        private let file: FileHandle, key: SymmetricKey, beginning: Data
        private var waiting = Data(), number: UInt64 = 0

        init(_ url: URL, _ key: BackupKey) throws {
            let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw DatabaseError(file: "could not make \(url.path)") }
            file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            (self.key, beginning) = (key.key(for: salt), BackupFile.magic + key.id + salt)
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
            let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw DatabaseError(file: "could not open \(url.path)") }
            file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            beginning = try file.read(upToCount: BackupFile.start) ?? Data()
            guard beginning.prefix(12) == BackupFile.magic.prefix(12) else { throw BackupProblem.notABackup }
            guard beginning.prefix(BackupFile.magic.count) == BackupFile.magic else { throw BackupProblem.newer }
            guard beginning.count == BackupFile.start else { throw BackupProblem.damaged }
            guard beginning.dropFirst(BackupFile.magic.count).prefix(8) == key.id else { throw BackupProblem.wrongCode }
            self.key = key.key(for: Data(beginning.suffix(32)))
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
