import AVFoundation
import CryptoKit
import Darwin
import Foundation
import Testing
@testable import VersoCore

/// A folder with a key. What is in it must never be readable on disk.
@MainActor
final class SealedTests: HomeTest {
    private let key = VaultKey(Data(repeating: 7, count: 32))
    private static let word = "SECRETWORD"

    override init() throws { try super.init() }
    deinit { Sealed.use(nil, for: home) }

    /// Every file below the folder that contains the word.
    private func readable(_ word: String = SealedTests.word) -> [String] {
        let files = FileManager.default.enumerator(at: home.root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { (try? Data(contentsOf: $0))?.range(of: Data(word.utf8)) != nil }.map(\.lastPathComponent)
    }

    @Test func aStoreWorksAndLeavesNothingReadable() throws {
        Sealed.use(key, for: home)
        do {
            let store = try openStore()
            for i in 0..<200 { store.addIdea("\(Self.word) \(i)") }
            #expect(store.ideas.count == 200 && store.problem == nil)
            #expect(readable().isEmpty)
            #expect(try home.backUp())
            try expectScreenMatchesDisk(store)
        }
        #expect(readable().isEmpty)
        #expect(try Sealed.kind(ofDatabase: home.database.path) == .sealed)
        #expect(try Sealed.kind(ofDatabase: try #require(home.backupFiles().first).path) == .sealed)
        #expect(try openStore().ideas.count == 200)
    }

    /// The dangerous one: without its key the database must not look damaged, or it would be set aside for an old backup.
    @Test func withoutTheKeyNothingIsTouched() throws {
        Sealed.use(key, for: home)
        do { let store = try openStore(); store.addIdea(Self.word); try home.backUp() }
        Sealed.use(nil, for: home)
        let before = try Data(contentsOf: home.database), names = try FileManager.default.contentsOfDirectory(atPath: home.root.path).sorted()
        #expect(throws: DatabaseError.self) { try Store(home: self.home) }
        do { _ = try Store(home: home) } catch let error as DatabaseError { #expect(!error.isCorruption) }
        #expect(try Data(contentsOf: home.database) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.root.path).sorted() == names)
        Sealed.use(key, for: home)
        #expect(try openStore().ideas.map(\.body) == [Self.word])
    }

    @Test func aChangedPageIsNoticedAndTheBackupComesBack() throws {
        Sealed.use(key, for: home)
        do { let store = try openStore(); for i in 0..<50 { store.addIdea("\(Self.word) \(i)") }; try home.backUp() }
        var bytes = try Data(contentsOf: home.database)
        for page in 0..<(bytes.count / 4096) { bytes[page * 4096 + 2000] ^= 1 }
        try bytes.write(to: home.database)
        let store = try openStore()
        #expect(store.recoveryNote != nil && store.ideas.count == 50)
        #expect(readable().isEmpty)
    }

    @Test func aPageOfAnotherPlaceDoesNotOpen() throws {
        Sealed.use(key, for: home)
        let path = file("own.sqlite").path
        do {
            let db = try Database(path: path)
            try db.execute("CREATE TABLE t (x TEXT)")
            for i in 0..<400 { try db.run("INSERT INTO t VALUES (?)", "\(i) " + String(repeating: "x", count: 100)) }
        }
        var bytes = try Data(contentsOf: URL(filePath: path))
        let a = bytes.subdata(in: 4096 * 3..<4096 * 4), b = bytes.subdata(in: 4096 * 4..<4096 * 5)
        bytes.replaceSubrange(4096 * 3..<4096 * 5, with: b + a)
        try bytes.write(to: URL(filePath: path))
        #expect(throws: DatabaseError.self) { try Database(path: path).checkHealth() }
    }

    @Test func picturesAreEncryptedAndKeepTheirSize() throws {
        try Pictures.prepare(home.notebook)
        let old = try Pictures.save(Data((Self.word + " old").utf8), in: home.notebook)
        Sealed.use(key, for: home)
        let picture = Data((Self.word + " new").utf8), name = try Pictures.save(picture, in: home.notebook)
        #expect(readable() == [old])
        #expect(try Pictures.read(name, in: home.notebook) == picture)
        #expect(Pictures.size(name, in: home.notebook) == picture.count)
        // From before the key
        #expect(try Pictures.read(old, in: home.notebook) == Data((Self.word + " old").utf8))
        let largest = Data(count: Pictures.limit), big = try Pictures.save(largest, in: home.notebook)
        #expect(try Pictures.read(big, in: home.notebook) == largest)
        Sealed.use(nil, for: home)
        #expect(throws: CheckProblem.self) { try Pictures.read(name, in: self.home.notebook) }
    }

    @Test func theClipboardKeepsWorkingAndItsPicturesStay() async throws {
        Sealed.use(key, for: home)
        let picture = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="))
        let id: Int
        do {
            let clips = try await Clips(home: home)
            try await clips.add(text: Self.word)
            id = try await clips.add(kind: .image, picture: picture, width: 1, height: 1).id
            #expect(readable().isEmpty)
        }
        // Opening looks at the size of each file, and an encrypted one is larger.
        let clips = try await Clips(home: home)
        #expect(try await clips.picture(id) == picture)
        try await clips.clear()
        #expect(readable().isEmpty)
        try await clips.add(text: "after")
    }

    // MARK: The lock

    /// A chip that opens whatever it made, unless told not to.
    private func chip(_ problem: Vault.Problem? = nil) -> Vault.Chip {
        let shared = SymmetricKey(data: Data(repeating: 3, count: 32))
        return Vault.Chip(make: { (Data("chip".utf8), Data("capsule".utf8), shared) }, open: { _, _ in
            if let problem { throw problem }
            return shared
        })
    }

    /// Everything that can be lying in a folder, readable.
    private func fill() async throws -> Int {
        let store = try openStore()
        for i in 0..<100 { store.addIdea("\(Self.word) \(i)") }
        try home.backUp()
        let clips = try await Clips(home: home)
        try await clips.add(text: Self.word)
        try Pictures.prepare(home.notebook)
        _ = try Pictures.save(Data(Self.word.utf8), in: home.notebook)
        try Data(Self.word.utf8).write(to: home.voice.appending(path: "2026 note.m4a"))
        try Data(Self.word.utf8).write(to: file("damaged-1.sqlite"))
        try Data(Self.word.utf8).write(to: home.voice.appending(path: ".\(UUID()).opened.m4a"))
        return store.ideas.count
    }

    @Test func turningItOnEncryptsEverythingAndTurningItOffBringsItBack() async throws {
        let count = try await fill(), code = RecoveryCode.new()
        #expect(readable().count >= 6)
        #expect(try Vault.state(home) == .off)
        try Vault.turnOn(code, home, chip: chip())
        // Nothing happens before the chip has proven itself.
        #expect(try Vault.state(home) == .on && Vault.canForget(home) && readable().count >= 6)
        try Vault.unlock(home, chip: chip())
        try Vault.settle(home)
        #expect(readable().isEmpty)
        #expect(!Vault.canForget(home))
        #expect(try openStore().ideas.count == count)
        #expect(try await Clips(home: home).list().map(\.text) == [Self.word])
        #expect(try VoiceFiles.contents(home.voice.appending(path: "2026 note.m4a")) == Data(Self.word.utf8))
        // The next start
        Sealed.use(nil, for: home)
        try Vault.unlock(home, chip: chip())
        try Vault.settle(home)
        #expect(try openStore().recoveryNote == nil)
        // And off again
        try Vault.turnOff(home)
        #expect(readable().isEmpty)
        try Vault.settle(home)
        #expect(try Vault.state(home) == .off && !Vault.isOpen(home))
        #expect(try openStore().ideas.count == count)
        #expect(try Sealed.kind(ofDatabase: #require(home.backupFiles().first).path) == .plain)
        #expect(try Data(contentsOf: home.voice.appending(path: "2026 note.m4a")) == Data(Self.word.utf8))
        #expect(try Data(contentsOf: file("damaged-1.sqlite")) == Data(Self.word.utf8))
    }

    @Test func theCodeOpensItWithoutThisMac() async throws {
        let count = try await fill(), code = RecoveryCode.new()
        try Vault.turnOn(code, home, chip: chip())
        try Vault.unlock(home, chip: chip())
        try Vault.settle(home)
        Sealed.use(nil, for: home)
        #expect(throws: Vault.Problem.needsCode) { try Vault.unlock(self.home, chip: self.chip(.needsCode)) }
        #expect(throws: Vault.Problem.wrongCode) { try Vault.unlock(self.home, with: .new(), chip: self.chip()) }
        #expect(!Vault.isOpen(home))
        // Even without the file that belongs to the chip
        try FileManager.default.removeItem(at: Vault.file(home))
        #expect(try Vault.state(home) == .needsCode)
        #expect(throws: Vault.Problem.wrongCode) { try Vault.unlock(self.home, with: .new(), chip: self.chip()) }
        #expect(!Vault.isOpen(home))
        try Vault.unlock(home, with: #require(RecoveryCode(code.text.lowercased().replacing("-", with: " "))), chip: chip())
        #expect(try openStore().ideas.count == count)
        // From now on this Mac does it alone.
        Sealed.use(nil, for: home)
        try Vault.unlock(home, chip: chip())
        #expect(try openStore().recoveryNote == nil)
    }

    @Test func aStartThatWasInterruptedGoesOn() async throws {
        let count = try await fill()
        try Vault.turnOn(.new(), home, chip: chip())
        try Vault.unlock(home, chip: chip())
        // Only the database is done, and something half made lies around.
        let half = file(".\(UUID()).converting")
        try Data(Self.word.utf8).write(to: half)
        try Vault.settle(home)
        let backup = try #require(home.backupFiles().first)
        try Database.snapshot(of: home.database.path, to: backup.path, sealing: false)
        #expect(!readable().isEmpty)
        try Vault.settle(home)
        #expect(readable().isEmpty && !FileManager.default.fileExists(atPath: half.path))
        #expect(try openStore().ideas.count == count)
    }

    /// A damaged folder isn't encrypted on top. An ordinary start repairs it first.
    @Test func aDamagedDatabaseIsRepairedBeforeItIsEncrypted() async throws {
        let count = try await fill()
        var bytes = try Data(contentsOf: home.database)
        for page in 1..<(bytes.count / 4096) { bytes.replaceSubrange(page * 4096..<(page * 4096 + 64), with: Data(repeating: 0xAA, count: 64)) }
        try bytes.write(to: home.database)
        try Vault.turnOn(.new(), home, chip: chip())
        try Vault.unlock(home, chip: chip())
        #expect(throws: DatabaseError.self) { try Vault.settle(self.home) }
        #expect(!Vault.isOpen(home))
        #expect(try openStore().ideas.count == count)
        try Vault.unlock(home, chip: chip())
        try Vault.settle(home)
        #expect(readable().isEmpty)
        #expect(try openStore().ideas.count == count)
    }

    @Test func aHeaderThatIsGoneStillLeadsToTheEncryptedBackup() async throws {
        let count = try await fill()
        try Vault.turnOn(.new(), home, chip: chip())
        try Vault.unlock(home, chip: chip())
        try Vault.settle(home)
        var bytes = try Data(contentsOf: home.database)
        bytes.replaceSubrange(0..<4096, with: Data(repeating: 1, count: 4096))
        try bytes.write(to: home.database)
        try Vault.settle(home)
        let store = try openStore()
        #expect(store.recoveryNote != nil && store.ideas.count == count)
    }

    @Test func aRecordingIsEncryptedOnceItIsDone() async throws {
        Sealed.use(key, for: home)
        let raw = VoiceFiles.newURL(in: home.voice), writer = try VoiceWriter(url: raw)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)), buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        for i in 0..<48_000 { buffer.floatChannelData![0][i] = sinf(Float(i) / 20) / 2 }
        writer.write(buffer)
        writer.close()
        let done = try #require(await VoiceFiles.finish(raw)), file = home.voice.appending(path: done.file)
        #expect(VoiceFiles.isSealed(file) && abs(done.duration - 2) < 0.2)
        #expect(try AVAudioPlayer(data: VoiceFiles.contents(file)).duration > 1.8)
        // Stopped before it was filed: found again, and still readable.
        let orphan = try #require(VoiceFiles.orphans(in: home.voice, known: []).first)
        #expect(await VoiceFiles.finish(orphan)?.file == done.file)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.voice.path) == [done.file])
    }

    @Test func codes() throws {
        for _ in 0..<200 {
            let code = RecoveryCode.new()
            #expect(code.text.count == 64 && RecoveryCode(code.text) == code)
        }
        let text = RecoveryCode.new().text
        #expect(RecoveryCode(String(text.dropLast())) == nil)
        #expect(RecoveryCode(text + "0") == nil)
        #expect(RecoveryCode("") == nil)
        #expect(RecoveryCode(text.replacing("0", with: "o").replacing("1", with: "l"))?.text == text)
    }

    // MARK: Nothing is lost with the lock

    private func seal() throws {
        try Vault.turnOn(.new(), home, chip: chip())
        try Vault.unlock(home, chip: chip())
        try Vault.settle(home)
    }

    @Test func theLockStaysWhileAnythingNeedsIt() async throws {
        _ = try await fill()
        try seal()
        // Turning off is interrupted after the database.
        try Vault.turnOff(home)
        let copy = file("plain.sqlite")
        try Database.snapshot(of: home.database.path, to: copy.path, sealing: false)
        for end in ["-wal", "-shm"] { unlink(home.database.path + end) }
        #expect(rename(copy.path, home.database.path) == 0)
        #expect(!Vault.canForget(home))
        #expect(throws: Vault.Problem.inUse) { try Vault.forget(self.home) }
        // Nor by changing one's mind, or by setting it up again
        try Vault.turnOff(home, false)
        #expect(!Vault.canForget(home))
        #expect(throws: Vault.Problem.inUse) { try Vault.turnOn(.new(), self.home, chip: self.chip()) }
        try Vault.turnOff(home)
        try Vault.settle(home)
        #expect(try Vault.state(home) == .off && readable().count >= 6)
    }

    @Test func aDamagedRecordingDoesNotHoldUpTheRest() async throws {
        _ = try await fill()
        for i in 0..<4 { try Data("\(Self.word) \(i)".utf8).write(to: home.voice.appending(path: "note \(i).m4a")) }
        try seal()
        let bad = home.voice.appending(path: "note 1.m4a")
        var bytes = try Data(contentsOf: bad)
        bytes[40] ^= 1
        try bytes.write(to: bad)
        try Vault.turnOff(home)
        do { try Vault.settle(home); Issue.record("it has to say so") }
        catch let problem as Vault.Unfinished { #expect(problem.damaged == ["note 1.m4a"] && problem.waiting.isEmpty) }
        for i in [0, 2, 3] { #expect(try Data(contentsOf: home.voice.appending(path: "note \(i).m4a")) == Data("\(Self.word) \(i)".utf8)) }
        // Nobody can open that one any more, so the lock has nothing left to do.
        #expect(try Vault.state(home) == .off && Data(contentsOf: bad) == bytes)
    }

    @Test func whatCannotBeWrittenIsTriedAgain() async throws {
        _ = try await fill()
        try seal()
        try Vault.turnOff(home)
        chmod(home.voice.path, 0o500)
        do { try Vault.settle(home); Issue.record("it has to say so") }
        catch let problem as Vault.Unfinished { #expect(problem.waiting == ["2026 note.m4a"] && problem.damaged.isEmpty) }
        #expect(try Vault.state(home) == .on && Vault.isOpen(home) && Vault.next(home) == false)
        chmod(home.voice.path, 0o700)
        try Vault.settle(home)
        #expect(try Vault.state(home) == .off)
        #expect(try Data(contentsOf: home.voice.appending(path: "2026 note.m4a")) == Data(Self.word.utf8))
    }

    /// The damaged file is kept for somebody who wants to save something from it, so it must not stay encrypted without a lock.
    @Test func aDamagedDatabaseThatWasSetAsideBecomesReadableToo() async throws {
        let count = try await fill()
        try seal()
        var bytes = try Data(contentsOf: home.database)
        for page in 0..<(bytes.count / 4096) where page % 3 == 1 { bytes[page * 4096 + 2000] ^= 1 }
        try bytes.write(to: home.database)
        do { let store = try openStore(); #expect(store.recoveryNote != nil && store.ideas.count == count) }
        let aside = try #require(FileManager.default.contentsOfDirectory(atPath: home.root.path).first { $0.hasPrefix("damaged-") && $0.hasSuffix(".sqlite") && $0 != "damaged-1.sqlite" })
        #expect(readable().isEmpty)
        // A start in between leaves it alone.
        try Vault.settle(home)
        #expect(try Sealed.kind(ofDatabase: file(aside).path) == .sealed)
        try Vault.turnOff(home)
        try Vault.settle(home)
        #expect(try Vault.state(home) == .off && Sealed.kind(ofDatabase: file(aside).path) == .plain)
        #expect(readable().contains(aside))
    }

    /// While it is being turned off, a damaged database is repaired first. The start after that goes on.
    @Test func turningOffWaitsForARepair() async throws {
        let count = try await fill()
        try seal()
        try Vault.turnOff(home)
        var bytes = try Data(contentsOf: home.database)
        for page in 1..<(bytes.count / 4096) { bytes[page * 4096 + 2000] ^= 1 }
        try bytes.write(to: home.database)
        #expect(throws: Vault.Unfinished.self) { try Vault.settle(self.home) }
        #expect(Vault.isOpen(home))
        #expect(try openStore().ideas.count == count)
        try Vault.settle(home)
        #expect(try Vault.state(home) == .off)
        #expect(try openStore().ideas.count == count)
    }

    @Test func aLockOfANewerVersionIsLeftAlone() throws {
        do { _ = try openStore() }
        let newer = Data(#"{"version": 2, "somethingElse": true}"#.utf8)
        try newer.write(to: Vault.file(home))
        #expect(throws: Vault.Problem.newer) { try Vault.state(self.home) }
        #expect(throws: Vault.Problem.newer) { try Vault.unlock(self.home, with: .new(), chip: self.chip()) }
        #expect(throws: Vault.Problem.newer) { try Vault.turnOn(.new(), self.home, chip: self.chip()) }
        #expect(!Vault.canForget(home))
        #expect(try Data(contentsOf: Vault.file(home)) == newer)
    }

    @Test func itCanBeCalledOffBeforeTheRestart() async throws {
        _ = try await fill()
        try Vault.turnOn(.new(), home, chip: chip())
        #expect(Vault.next(home) == true)
        try Vault.forget(home)
        #expect(try Vault.next(home) == nil && Vault.state(home) == .off)
    }
}
