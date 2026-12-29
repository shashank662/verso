import CryptoKit
import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Backups, and bringing them back")
final class BackupTests: HomeTest {
    private let code = RecoveryCode(secret: Data(repeating: 9, count: 32)), secrets = MemorySecrets()
    private var key: BackupKey { BackupKey(code) }
    private var file: URL { home.root.appending(path: "Verso.versobackup") }
    private let all: Backup.Parts = [.copies, .recordings, .characters, .signIns]

    private func put(_ text: String, _ path: String, in home: Home) throws {
        let url = home.root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func text(_ path: String, in home: Home) -> String? { (try? Data(contentsOf: home.root.appending(path: path))).map { String(decoding: $0, as: UTF8.self) } }

    /// A folder with a bit of everything.
    private func fill() async throws -> (watch: Int, store: Store) {
        let store = try openStore()
        store.addIdea("Buy seeds")
        store.addReminder(title: "Call Anna", due: Due(.now.addingTimeInterval(9000), hasTime: true, calendar: store.calendar))
        store.set("look.theme", "flexoki")
        let watch = try #require(store.addWatch(name: "Build", source: .gitlab(server: "https://gitlab.example.com"), rule: .everything, headerVersion: 1))
        secrets.set(["PRIVATE-TOKEN": "made-up-one"], for: watch, at: "https://gitlab.example.com")
        secrets.set(["user": "made-up-two"], for: 0, at: Pushover.address)
        let clips = try await Clips(home: home)
        try await clips.add(text: "A copy")
        for (path, words) in [("Notebook/11111111-1111-1111-1111-111111111111", "a picture"), ("Voice/note.m4a", "a voice"), ("Icon/idle.png", "a figure"), ("Characters/Robin/sheets/idle.png", "a sheet")] { try put(words, path, in: home) }
        return (watch, store)
    }
    /// In a function of its own, so the store is closed when it returns, as it is when Verso quits.
    private func fillOld(_ home: Home, _ secrets: MemorySecrets) throws {
        let store = try Store(home: home)
        store.addIdea("Older words")
        for n in 1...3 {
            let id = try #require(store.addWatch(name: "Old \(n)", source: .gitlab(server: "https://old.example.com"), rule: .everything, headerVersion: 1))
            secrets.set(["PRIVATE-TOKEN": "old-\(n)"], for: id, at: "https://old.example.com")
        }
    }
    private func newHome() throws -> Home { let new = Home(root: home.root.appending(path: "New Mac \(UUID())", directoryHint: .isDirectory)); try new.prepare(); return new }

    @Test func everythingComesBackOnANewMac() async throws {
        let (watch, store) = try await fill()
        let made = try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        #expect(made.ideas == 1 && made.reminders == 1 && store.problem == nil)
        #expect(try Backup.look(at: file, key: key).parts == all)
        let raw = try Data(contentsOf: file)
        for word in ["Buy seeds", "made-up-one", "a voice", "gitlab.example.com", "Robin"] { #expect(raw.range(of: Data(word.utf8)) == nil, "\(word) can’t be read") }

        let new = try newHome(), chain = MemorySecrets()
        try Restore.prepare(file, key: BackupKey(code), for: new, secrets: chain)
        #expect(Restore.isWaiting(new) && !FileManager.default.fileExists(atPath: new.database.path), "nothing changes before the next start")
        try Restore.finish(new)
        let back = try Store(home: new)
        #expect(back.ideas.map(\.body) == ["Buy seeds"] && back.reminders.map(\.title) == ["Call Anna"] && back.setting("look.theme") == "flexoki" && back.watches.map(\.name) == ["Build"])
        #expect(try await Clips(home: new).list().map(\.text) == ["A copy"])
        for (path, words) in [("Notebook/11111111-1111-1111-1111-111111111111", "a picture"), ("Voice/note.m4a", "a voice"), ("Icon/idle.png", "a figure"), ("Characters/Robin/sheets/idle.png", "a sheet")] { #expect(text(path, in: new) == words) }
        #expect(Restore.bringSignIns(new, to: chain) && !Restore.isWaiting(new))
        #expect(chain.headers(for: watch, at: "https://gitlab.example.com/api") == ["PRIVATE-TOKEN": "made-up-one"] && chain.headers(for: watch, at: "https://elsewhere.example.com") == [:])
        #expect(chain.headers(for: 0, at: Pushover.address) == ["user": "made-up-two"])
        #expect(!FileManager.default.fileExists(atPath: new.root.appending(path: "Restoring").path))
    }

    @Test func whatIsLeftOutIsNotInIt() async throws {
        _ = try await fill()
        try Backup.make(of: home, [], secrets: secrets, key: key, to: file)
        let room = home.root.appending(path: "Look", directoryHint: .isDirectory), found = try Backup.unpack(file, key: key, into: room)
        #expect(found.signIns.isEmpty && found.manifest.parts == [])
        let names = FileManager.default.enumerator(at: room, includingPropertiesForKeys: nil)?.compactMap { ($0 as? URL)?.lastPathComponent } ?? []
        #expect(Set(names) == ["verso.sqlite", "Notebook", "11111111-1111-1111-1111-111111111111"])
    }

    /// Over data that is there already. That is kept, and what the backup knows nothing of stays.
    @Test func whatWasThereIsKept() async throws {
        _ = try await fill()
        try Backup.make(of: home, [.signIns], secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets()
        try fillOld(other, chain)
        try put("my voice", "Voice/mine.m4a", in: other)
        try Restore.prepare(file, key: BackupKey(code), for: other, secrets: chain)
        try Restore.finish(other)
        #expect(try Store(home: other).ideas.map(\.body) == ["Buy seeds"] && text("Voice/mine.m4a", in: other) == "my voice")
        let folder = try #require(try FileManager.default.contentsOfDirectory(atPath: other.root.path).first { $0.hasPrefix("Before restore") })
        let kept = Home(root: other.root.appending(path: folder, directoryHint: .isDirectory))
        #expect(try Store(home: kept).ideas.map(\.body) == ["Older words"])
        #expect(Restore.bringSignIns(other, to: chain))
        // Watch 1 is another one now. Watches 2 and 3 are gone.
        #expect((1...3).allSatisfy { chain.headers(for: $0, at: "https://old.example.com") == [:] } && chain.headers(for: 1, at: "https://gitlab.example.com") == ["PRIVATE-TOKEN": "made-up-one"])
    }

    /// The power fails after any of the steps. Whatever the next start finds, it ends with the whole backup and the whole old data.
    @Test func cutShortAnywhereItGoesOn() async throws {
        _ = try await fill()
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let files = FileManager.default
        for step in 0..<13 {
            let other = try newHome(), chain = MemorySecrets()
            defer { try? files.removeItem(at: other.root) }
            try fillOld(other, MemorySecrets())
            try put("old voice", "Voice/old.m4a", in: other)
            try Restore.prepare(file, key: BackupKey(code), for: other, secrets: chain)
            // The same moves, but only so many of them.
            let data = try Data(contentsOf: other.root.appending(path: "restore.json")), name = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["before"] as? String)
            try files.createDirectory(at: other.root.appending(path: name), withIntermediateDirectories: true)
            var moves: [(String, String)] = []
            for place in ["Notebook", "Clipboard", "Voice", "Icon", "Characters", "verso.sqlite"] {
                if files.fileExists(atPath: other.root.appending(path: place).path) { moves.append((place, name + "/" + place)) }
                if files.fileExists(atPath: other.root.appending(path: "Restoring/" + place).path) { moves.append(("Restoring/" + place, place)) }
            }
            for (from, to) in moves.prefix(step) { try files.moveItem(at: other.root.appending(path: from), to: other.root.appending(path: to)) }
            try Restore.finish(other)
            try Restore.finish(other)
            #expect(try Store(home: other).ideas.map(\.body) == ["Buy seeds"] && text("Voice/note.m4a", in: other) == "a voice" && text("Voice/old.m4a", in: other) == nil, "after \(step) moves")
            #expect(text(name + "/Voice/old.m4a", in: other) == "old voice")
            #expect(try Store(home: Home(root: other.root.appending(path: name, directoryHint: .isDirectory))).ideas.map(\.body) == ["Older words"], "after \(step) moves")
        }
    }

    @Test func aBadBackupChangesNothing() async throws {
        _ = try await fill()
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets(), before = try Store(home: other)
        before.addIdea("Mine")
        #expect(throws: BackupProblem.wrongCode) { try Restore.prepare(self.file, key: BackupKey(.new()), for: other, secrets: chain) }
        var bytes = try Data(contentsOf: file); bytes[bytes.count / 2] ^= 1; try bytes.write(to: file)
        #expect(throws: BackupProblem.damaged) { try Restore.prepare(self.file, key: BackupKey(self.code), for: other, secrets: chain) }
        #expect(!Restore.isWaiting(other) && !FileManager.default.fileExists(atPath: other.root.appending(path: "Restoring").path))
        try Restore.finish(other)
        #expect(before.ideas.count == 1 && before.problem == nil)
    }

    /// Somebody who knows the code could still write a file that wants out of its folder.
    @Test func noPathLeadsOut() throws {
        for path in ["../evil", "Voice/../../evil", "/tmp/evil", "Voice//evil", "lock.json", "Voice/.hidden", "Backups/x", "verso.sqlite-wal", "restore.json"] {
            try? FileManager.default.removeItem(at: file)
            let writer = try BackupFile.Writer(file, key)
            func add(_ name: String, _ data: Data) throws {
                let head = try JSONSerialization.data(withJSONObject: ["path": name, "size": data.count])
                try writer.write(withUnsafeBytes(of: UInt32(head.count).bigEndian) { Data($0) } + head); try writer.write(data)
            }
            try add("manifest.json", JSONEncoder().encode(Backup.Manifest(made: .now, parts: [], database: 1, ideas: 0, tasks: 0, reminders: 0)))
            try add(path, Data("evil".utf8)); try writer.write(Data(count: 4)); try writer.finish()
            #expect(throws: BackupProblem.damaged, "\(path)") { _ = try Backup.unpack(self.file, key: self.key, into: self.home.root.appending(path: "Look-\(UUID())")) }
        }
    }

    @Test func aLockedKeychainMakesNoHalfBackup() async throws {
        final class Locked: Secrets, @unchecked Sendable {
            func headers(for watch: Int, at address: String) -> [String: String]? { nil }
            func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { false }
            func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
            func entry(for watch: Int) -> SecretEntry?? { nil }
        }
        _ = try await fill()
        #expect(throws: CheckProblem.self) { try Backup.make(of: self.home, self.all, secrets: Locked(), key: self.key, to: self.file) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets()
        try Restore.prepare(file, key: BackupKey(code), for: other, secrets: chain); try Restore.finish(other)
        #expect(!Restore.bringSignIns(other, to: Locked()) && Restore.isWaiting(other), "the next start tries again")
        // Whatever is written meanwhile stays, also the part that is only in the log of the database.
        let running = try Store(home: other)
        running.addIdea("New words")
        try put("{}", "lock.json", in: other)
        try Restore.finish(other)
        #expect(text("lock.json", in: other) == "{}")
        #expect(try Store(home: other).ideas.count == 2 && running.problem == nil && Restore.bringSignIns(other, to: chain))
    }

    /// An encrypted folder: its backup can be brought back anywhere, and over an encrypted one nothing stays that has lost its key.
    @Test func encryptedFoldersToo() async throws {
        _ = try await fill()
        let shared = SymmetricKey(size: .bits256)
        let chip = Vault.Chip(make: { (Data("chip".utf8), Data("capsule".utf8), shared) }, open: { _, _ in shared })
        try Vault.turnOn(.new(), home, chip: chip)
        if !Vault.isOpen(home) { try Vault.unlock(home, chip: chip) }
        try Vault.settle(home)
        #expect(text("Voice/note.m4a", in: home) != "a voice")
        #expect(Vault.isOpen(home))
        try Backup.make(of: home, [.signIns], secrets: secrets, key: key, to: file)
        try Restore.prepare(file, key: key, for: home, secrets: secrets)
        try Restore.finish(home)
        #expect(try Vault.state(home) == .off)
        #expect(try Store(home: home).ideas.map(\.body) == ["Buy seeds"] && text("Notebook/11111111-1111-1111-1111-111111111111", in: home) == "a picture")
        #expect(text("Voice/note.m4a", in: home) == nil, "it has lost its key, so it lies with it")
        let before = try #require(try FileManager.default.contentsOfDirectory(atPath: home.root.path).first { $0.hasPrefix("Before restore") })
        #expect(["lock.json", "Voice/note.m4a", "Clipboard/clips.sqlite", "verso.sqlite"].allSatisfy { text(before + "/" + $0, in: home) != nil })
    }

    @Test func threeAreKept() async throws {
        _ = try await fill()
        let folder = home.root.appending(path: "Safe", directoryHint: .isDirectory), other = BackupKey(.new()), calendar = Calendar.current
        #expect(throws: BackupFolder.Missing.self) { _ = try BackupFolder.save(self.home, [], secrets: self.secrets, key: self.key, to: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try put("mine", "Safe/Verso 2020-01-01.versobackup", in: home)
        let start = calendar.startOfDay(for: .now)
        func day(_ number: Int) -> Date { calendar.date(byAdding: .day, value: number, to: start)! }
        for number in 0..<5 { _ = try BackupFolder.save(home, [], secrets: secrets, key: key, to: folder, now: day(number)) }
        let last = try BackupFolder.save(home, all, secrets: secrets, key: key, to: folder, now: day(4)), theirs = try BackupFolder.save(home, [], secrets: secrets, key: other, to: folder, now: day(4))
        #expect(theirs.url.lastPathComponent.hasSuffix("(2).versobackup") && last.size > 1000)
        #expect(try Backup.look(at: last.url, key: key).parts == all, "the second one of a day replaces the first")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 5 && !names.contains { $0.hasSuffix(".partial") } && text("Safe/Verso 2020-01-01.versobackup", in: home) == "mine")
    }

    @Test func whenItIsDue() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        func at(_ text: String) throws -> Date { try Date(text + ":00+05:30", strategy: .iso8601) }
        let last = try at("2026-01-31T22:00")
        for (often, no, yes) in [(BackupFolder.Often.daily, "2026-01-31T23:59", "2026-02-01T00:01"), (.weekly, "2026-02-06T23:00", "2026-02-07T00:01"), (.monthly, "2026-02-27T23:00", "2026-02-28T00:01")] {
            #expect(try !often.isDue(after: last, at: at(no), calendar) && often.isDue(after: last, at: at(yes), calendar), "\(often)")
            #expect(try often.isDue(after: nil, at: last, calendar) && often.isDue(after: last, at: at("2025-01-01T00:00"), calendar))
        }
    }
}
