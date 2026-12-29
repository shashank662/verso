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
    private func newHome() throws -> Home { let new = Home(root: home.root.appending(path: "New Mac", directoryHint: .isDirectory)); try new.prepare(); return new }

    @Test func everythingComesBackOnANewMac() async throws {
        let (watch, store) = try await fill()
        let made = try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        #expect(made.ideas == 1 && made.reminders == 1 && store.problem == nil)
        #expect(try Backup.look(at: file, key: key).parts == all)
        let raw = try Data(contentsOf: file)
        for word in ["Buy seeds", "made-up-one", "a voice", "gitlab.example.com", "Robin"] { #expect(raw.range(of: Data(word.utf8)) == nil, "\(word) can’t be read") }

        let new = try newHome(), chain = MemorySecrets()
        try Restore.prepare(file, code: code, for: new)
        #expect(Restore.isWaiting(new) && !FileManager.default.fileExists(atPath: new.database.path), "nothing changes before the next start")
        try Restore.finish(new)
        let back = try Store(home: new)
        #expect(back.ideas.map(\.body) == ["Buy seeds"] && back.reminders.map(\.title) == ["Call Anna"] && back.setting("look.theme") == "flexoki" && back.watches.map(\.name) == ["Build"])
        #expect(try await Clips(home: new).list().map(\.text) == ["A copy"])
        for (path, words) in [("Notebook/11111111-1111-1111-1111-111111111111", "a picture"), ("Voice/note.m4a", "a voice"), ("Icon/idle.png", "a figure"), ("Characters/Robin/sheets/idle.png", "a sheet")] { #expect(text(path, in: new) == words) }
        #expect(Restore.bringSignIns(new, key: key, to: chain) && !Restore.isWaiting(new))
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
        try Restore.prepare(file, code: code, for: other)
        try Restore.finish(other)
        #expect(try Store(home: other).ideas.map(\.body) == ["Buy seeds"] && text("Voice/mine.m4a", in: other) == "my voice")
        let folder = try #require(try FileManager.default.contentsOfDirectory(atPath: other.root.path).first { $0.hasPrefix("Before restore") })
        let kept = Home(root: other.root.appending(path: folder, directoryHint: .isDirectory))
        #expect(try Store(home: kept).ideas.map(\.body) == ["Older words"])
        #expect(Restore.bringSignIns(other, key: key, to: chain))
        // Watch 1 is another one now. Watches 2 and 3 are gone.
        #expect((1...3).allSatisfy { chain.headers(for: $0, at: "https://old.example.com") == [:] } && chain.headers(for: 1, at: "https://gitlab.example.com") == ["PRIVATE-TOKEN": "made-up-one"])
    }

    /// The power fails after any of the steps. Whatever the next start finds, it ends with the whole backup and the whole old data.
    @Test func cutShortAnywhereItGoesOn() async throws {
        _ = try await fill()
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let files = FileManager.default
        for step in 0..<12 {
            let other = try newHome()
            defer { try? files.removeItem(at: other.root) }
            try fillOld(other, MemorySecrets())
            try put("old voice", "Voice/old.m4a", in: other)
            try Restore.prepare(file, code: code, for: other)
            // The same moves, but only so many of them.
            let data = try Data(contentsOf: other.root.appending(path: "restore.json")), name = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["before"] as? String)
            try files.createDirectory(at: other.root.appending(path: name), withIntermediateDirectories: true)
            var moves: [(String, String)] = []
            for place in ["verso.sqlite", "Voice", "Icon", "Notebook", "Clipboard", "Characters"] {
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
        let other = try newHome(), before = try Store(home: other)
        before.addIdea("Mine")
        #expect(throws: BackupProblem.wrongCode) { try Restore.prepare(self.file, code: .new(), for: other) }
        var bytes = try Data(contentsOf: file); bytes[bytes.count / 2] ^= 1; try bytes.write(to: file)
        #expect(throws: BackupProblem.damaged) { try Restore.prepare(self.file, code: self.code, for: other) }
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
        let other = try newHome()
        try Restore.prepare(file, code: code, for: other); try Restore.finish(other)
        #expect(!Restore.bringSignIns(other, key: key, to: Locked()) && Restore.isWaiting(other), "the next start tries again")
        _ = try Store(home: other)
        try Restore.finish(other)
        #expect(try Store(home: other).ideas.count == 1 && Restore.bringSignIns(other, key: key, to: MemorySecrets()))
    }
}
