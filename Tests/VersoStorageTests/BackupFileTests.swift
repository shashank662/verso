import CryptoKit
import Foundation
import Testing
@testable import VersoCore

@Suite("The file of a backup")
final class BackupFileTests: HomeTest {
    private let key = BackupKey(RecoveryCode(secret: Data(repeating: 7, count: 32)))
    private var file: URL { home.root.appending(path: "test.versobackup") }

    private func bytes(_ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) }) }

    private func write(_ data: Data, in parts: Int = 300_000) throws {
        try? FileManager.default.removeItem(at: file)
        let writer = try BackupFile.Writer(file, key)
        var rest = data[...]
        while !rest.isEmpty { try writer.write(Data(rest.prefix(parts))); rest = rest.dropFirst(parts) }
        try writer.finish()
    }
    private func read(_ key: BackupKey? = nil) throws -> Data {
        let reader = try BackupFile.Reader(file, key ?? self.key)
        var all = Data()
        while try !reader.atEnd() { all += try reader.read(1) }
        return all
    }
    private func whole(_ count: Int) throws -> Data { let reader = try BackupFile.Reader(file, key), all = try reader.read(count); #expect(try reader.atEnd()); return all }

    @Test(arguments: [0, 1, BackupFile.piece - 1, BackupFile.piece, BackupFile.piece + 1, 3 * BackupFile.piece, 3 * BackupFile.piece + 77]) func comesBackAsItWas(_ count: Int) throws {
        let data = bytes(count)
        try write(data)
        #expect(try whole(count) == data)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func nothingReadableAndNeverTheSameTwice() throws {
        let words = Data(String(repeating: "a secret token ", count: 100).utf8)
        try write(words)
        let first = try Data(contentsOf: file)
        try write(words)
        let second = try Data(contentsOf: file)
        #expect(first.range(of: Data("secret".utf8)) == nil && first.dropFirst(24) != second.dropFirst(24))
        #expect(first.range(of: key.root) == nil)
    }

    /// Whatever somebody does to it on the way, it is noticed.
    @Test func anyChangeIsNoticed() throws {
        let size = BackupFile.piece + BackupFile.tag
        try write(bytes(2 * BackupFile.piece + 500))
        let good = try Data(contentsOf: file), start = (BackupFile.magic.count + 40)
        func fails(_ data: Data, _ what: String) throws {
            try data.write(to: file)
            #expect(throws: BackupProblem.damaged, "\(what)") { _ = try self.whole(2 * BackupFile.piece + 500) }
        }
        for at in [start - 1, start, start + 5000, start + size - 1, start + size, good.count - 1] { var bad = good; bad[at] ^= 1; try fails(bad, "one bit at \(at)") }
        try fails(good.dropLast(1), "a byte short")
        try fails(good.prefix(start + 2 * size), "the last piece is missing")
        try fails(good.prefix(start + size), "only the first piece")
        try fails(good.prefix(start), "only the beginning")
        try fails(good.prefix(start - 3), "not even that")
        try fails(good + [0], "something added")
        let one = good[start..<(start + size)], two = good[(start + size)..<(start + 2 * size)], three = good[(start + 2 * size)...]
        try fails(good.prefix(start) + two + one + three, "pieces changed places")
        try fails(good.prefix(start) + one + three, "one left out")
        // A piece of another backup with the same code.
        try write(bytes(2 * BackupFile.piece + 500))
        let other = try Data(contentsOf: file)
        try fails(good.prefix(start) + other[start..<(start + size)] + two + three, "a piece of another backup")
    }

    @Test func aWrongCodeIsNoDamage() throws {
        try write(bytes(10))
        #expect(throws: BackupProblem.wrongCode) { _ = try self.read(BackupKey(.new())) }
        try Data("Something else entirely, and long enough for a beginning of its own.".utf8).write(to: file)
        #expect(throws: BackupProblem.notABackup) { _ = try self.read() }
        try (Data("Verso backup 2\0\0".utf8) + bytes(100)).write(to: file)
        #expect(throws: BackupProblem.newer) { _ = try self.read() }
        try Data().write(to: file)
        #expect(throws: BackupProblem.notABackup) { _ = try self.read() }
    }

    @Test func theKeyComesFromTheCodeAlone() throws {
        let code = RecoveryCode.new(), key = BackupKey(code)
        #expect(try BackupKey(#require(RecoveryCode(code.text.lowercased()))) == key && BackupKey(kept: key.kept) == key)
        #expect(BackupKey(kept: ["key": "nonsense"]) == nil && BackupKey(kept: ["key": ""]) == nil && !key.kept.description.contains(code.text))
        #expect(key.root != code.secret, "the Keychain never has the code")
    }

    @Test func neverOverSomethingElse() throws {
        try Data("mine".utf8).write(to: file)
        #expect(throws: (any Error).self) { _ = try BackupFile.Writer(self.file, self.key) }
        #expect(try Data(contentsOf: file) == Data("mine".utf8))
    }
}
