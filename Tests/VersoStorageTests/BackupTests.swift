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
    private func fillOld(_ home: Home, _ secrets: MemorySecrets) async throws {
        let store = try Store(home: home)
        // It looks after its folder of pictures a moment later, which would get in the way of what is moved here.
        try await store.pictureCleanup?.value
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
        #expect(made.manifest.ideas == 1 && made.manifest.reminders == 1 && made.leftOut.isEmpty && store.problem == nil)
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
        #expect(Restore.bringSignIns(new, to: chain) == .done && !Restore.owesSignIns(new))
        #expect(chain.headers(for: watch, at: "https://gitlab.example.com/api") == ["PRIVATE-TOKEN": "made-up-one"] && chain.headers(for: watch, at: "https://elsewhere.example.com") == [:])
        #expect(chain.headers(for: 0, at: Pushover.address) == ["user": "made-up-two"])
        #expect(!FileManager.default.fileExists(atPath: new.root.appending(path: "Restoring").path))
    }

    @Test func aPasswordOpensItOnAnotherMac() async throws {
        _ = try await fill()
        // Typed on another keyboard, the accent can be a letter of its own.
        let password = "caf\u{E9} on the corner", mine = BackupKey(password: password, .init(rounds: 100_000)), chain = MemorySecrets()
        #expect(BackupKey.keep(mine, in: chain) && (BackupKey.kept(in: chain) ?? nil)?.key == mine, "the Keychain keeps all it takes")
        try Backup.make(of: home, all, secrets: secrets, key: mine, to: file)
        #expect(try Backup.takesPassword(file))
        #expect(try Backup.look(at: file, key: #require(try Backup.key("cafe\u{301} on the corner", for: file))).ideas == 1)
        #expect(throws: BackupProblem.wrongCode) { try Backup.look(at: self.file, key: #require(try Backup.key("Caf\u{E9} on the corner", for: self.file))) }
        #expect(throws: BackupProblem.wrongCode) { try Backup.look(at: self.file, key: self.key) }
        let new = try newHome()
        try Restore.prepare(file, key: #require(try Backup.key(password, for: file)), for: new, secrets: chain)
        try Restore.finish(new)
        #expect(Restore.bringSignIns(new, to: chain) == .done && (BackupKey.kept(in: chain) ?? nil)?.key == mine)
        #expect(try Store(home: new).ideas.map(\.body) == ["Buy seeds"])
        // Two people with the same password don't have the same key.
        #expect(BackupKey(password: password, .init(rounds: 100_000)) != mine)
        // Whoever changes the rounds gets nowhere, and can't keep the Mac busy either.
        let good = try Data(contentsOf: file)
        for rounds in [UInt32(1), 0, 99_999, 20_000_001, .max] {
            try (good.prefix(32) + withUnsafeBytes(of: rounds.bigEndian) { Data($0) } + good.dropFirst(36)).write(to: file)
            #expect(throws: BackupProblem.damaged) { try Backup.key(password, for: self.file) }
        }
        try good.prefix(30).write(to: file)
        #expect(throws: BackupProblem.damaged) { try Backup.takesPassword(self.file) }
        // One with a code is still told apart.
        try FileManager.default.removeItem(at: file)
        try Backup.make(of: home, [], secrets: secrets, key: key, to: file)
        #expect(try !Backup.takesPassword(file) && Backup.key(password, for: file) == nil)
    }

    /// Computed with another program: Python's hashlib.pbkdf2_hmac, then HKDF by hand.
    @Test func thePasswordKeyIsWhatItSays() throws {
        let stretch = try #require(BackupKey.Stretch(Data(repeating: 7, count: 16) + [0, 1, 0x86, 0xA0]))
        #expect(stretch.rounds == 100_000)
        #expect(BackupKey(password: "a made up one", stretch).root.map { String(format: "%02x", $0) }.joined() == "b2ce451659ce76b53b6fb73ac67234438cc0ce39ac00c3645a01b04a61ffc00b")
    }

    @Test func passwordsWorthHaving() {
        #expect(BackupKey.objection(to: "short", again: "short") != nil && BackupKey.objection(to: "aaaaaaaaaaaaaa", again: "aaaaaaaaaaaaaa") != nil)
        for common in ["1234567890", "password12", "P@ssw0rd2026", "qwertyuiop", "abcdefghij", "Welcome12345", "9876543210", "asdfghjkl123"] { #expect(BackupKey.objection(to: common, again: common) != nil, "\(common)") }
        for good in ["correct horse battery", "मेरा बैकअप पासवर्ड", "tf7-Kq2!mxZp", "blue kettle on monday"] { #expect(BackupKey.objection(to: good, again: good) == nil, "\(good)") }
        #expect(BackupKey.objection(to: "three small words", again: "three smal words") != nil && BackupKey.objection(to: "three small words", again: "three small words") == nil)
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
        try await fillOld(other, chain)
        try put("my voice", "Voice/mine.m4a", in: other)
        try Restore.prepare(file, key: BackupKey(code), for: other, secrets: chain)
        try Restore.finish(other)
        #expect(try Store(home: other).ideas.map(\.body) == ["Buy seeds"])
        let folder = try #require(try FileManager.default.contentsOfDirectory(atPath: other.root.path).first { $0.hasPrefix("Before restore") })
        let kept = Home(root: other.root.appending(path: folder, directoryHint: .isDirectory))
        #expect(try Store(home: kept).ideas.map(\.body) == ["Older words"])
        #expect(Restore.bringSignIns(other, to: chain) == .done)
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
            try await fillOld(other, MemorySecrets())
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
            // The first thing a start does, before it looks for a restore.
            try other.prepare()
            #expect(try Restore.finish(other) == (step < moves.count ? .restored : .none), "after \(step) moves")
            #expect(try Restore.finish(other) == .none)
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
        #expect(Restore.bringSignIns(other, to: Locked()) == .later(hasSignIns: true) && Restore.owesSignIns(other) && !Restore.isWaiting(other), "it is tried again")
        // Whatever is written meanwhile stays, also the part that is only in the log of the database.
        let running = try Store(home: other)
        running.addIdea("New words")
        try put("{}", "lock.json", in: other)
        try Restore.finish(other)
        #expect(text("lock.json", in: other) == "{}")
        #expect(try Store(home: other).ideas.count == 2 && running.problem == nil && Restore.bringSignIns(other, to: chain) == .done)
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

    private func day(_ number: Int) -> Date { Calendar.current.date(byAdding: .day, value: number, to: Calendar.current.startOfDay(for: .now))! }
    private func safe() throws -> URL { let folder = home.root.appending(path: "Safe", directoryHint: .isDirectory); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); return folder }
    private func names(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    @Test func threeAreKept() async throws {
        _ = try await fill()
        let mine = BackupKey.Kept(key: key, mark: "AAAAAA")
        #expect(throws: BackupFolder.Missing.self) { _ = try BackupFolder.save(self.home, [], secrets: self.secrets, key: mine, to: self.home.root.appending(path: "Safe")) }
        let folder = try safe()
        try put("mine", "Safe/Verso 2020-01-01.versobackup", in: home)
        // Another Mac with the same code, and what was left of attempts that were cut short.
        let theirs = BackupKey.Kept(key: key, mark: "BBBBBB")
        for number in 0..<2 { _ = try BackupFolder.save(home, [], secrets: secrets, key: theirs, to: folder, now: day(number)) }
        // A clock that was ahead for a while.
        for number in 400..<403 { _ = try BackupFolder.save(home, [], secrets: secrets, key: mine, to: folder, now: day(number)) }
        for mark in ["AAAAAA", "BBBBBB", "CCCCCC"] { try put("half", "Safe/.Verso \(mark).partial", in: home) }
        try FileManager.default.setAttributes([.modificationDate: day(-20)], ofItemAtPath: folder.appending(path: ".Verso CCCCCC.partial").path)
        for number in 0..<5 { _ = try BackupFolder.save(home, [], secrets: secrets, key: mine, to: folder, now: day(number)) }
        let last = try BackupFolder.save(home, all, secrets: secrets, key: mine, to: folder, now: day(4))
        #expect(last.size > 1000)
        let found = try names(folder), text = { (number: Int) in Due(self.day(number), hasTime: false, calendar: .current).text }
        #expect(found.filter { $0.contains("AAAAAA") } == (2...4).map { "Verso \(text($0)) AAAAAA.versobackup" })
        #expect(found.filter { $0.contains("BBBBBB") && !$0.hasPrefix(".") }.count == 2, "nobody else’s are touched")
        #expect(found.filter { $0.hasPrefix(".") } == [".Verso BBBBBB.partial"], "it may be writing right now")
        #expect(found.contains("Verso 2020-01-01.versobackup"))
        #expect(try Backup.look(at: folder.appending(path: "Verso \(text(4)) AAAAAA.versobackup"), key: key).parts == all, "the second one of a day replaces the first")
    }

    /// Going back to an older one must not cost anybody the newest.
    @Test func anOlderBackupLeavesTheNewestAlone() async throws {
        let (_, store) = try await fill(), folder = try safe()
        #expect(BackupKey.keep(key, in: secrets))
        let first = try #require(BackupKey.kept(in: secrets) ?? nil)
        _ = try BackupFolder.save(home, all, secrets: secrets, key: first, to: folder, now: day(-1))
        let older = try #require(try names(folder).first)
        store.addIdea("The newest")
        _ = try BackupFolder.save(home, all, secrets: secrets, key: first, to: folder, now: day(0))
        let new = try newHome()
        try Restore.prepare(folder.appending(path: older), key: key, for: new, secrets: secrets)
        try Restore.finish(new)
        #expect(Restore.bringSignIns(new, to: secrets) == .done)
        let second = try #require(BackupKey.kept(in: secrets) ?? nil)
        #expect(second.key == first.key && second.mark != first.mark)
        _ = try BackupFolder.save(new, all, secrets: secrets, key: second, to: folder, now: day(0))
        #expect(try names(folder).count == 3)
        #expect(try names(folder).contains { try Backup.look(at: folder.appending(path: $0), key: key).ideas == 2 })
    }

    /// Damaged in the middle, where opening it doesn't show.
    private func damage(_ url: URL) throws {
        let file = try FileHandle(forUpdating: url), size = try file.seekToEnd()
        for page in stride(from: UInt64(4096), to: size, by: 4096) { try file.seek(toOffset: page); try file.write(contentsOf: Data(repeating: 0xEE, count: 4096)) }
        try file.close()
    }

    @Test func nothingDamagedCountsAsABackup() async throws {
        _ = try await fill()
        let folder = try safe(), kept = BackupKey.Kept(key: key, mark: "AAAAAA")
        try damage(home.clips.appending(path: "clips.sqlite"))
        try put("a copied picture", "Clipboard/Pictures/one", in: home)
        let made = try BackupFolder.save(home, all, secrets: secrets, key: kept, to: folder)
        #expect(made.leftOut == ["the clipboard"])
        let new = try newHome()
        try Restore.prepare(folder.appending(path: try #require(names(folder).first)), key: key, for: new, secrets: MemorySecrets())
        try Restore.finish(new)
        #expect(try Store(home: new).ideas.count == 1 && !FileManager.default.fileExists(atPath: new.clips.path), "the rest can be brought back")
        try damage(home.database)
        #expect(throws: DatabaseError.self) { _ = try BackupFolder.save(self.home, self.all, secrets: self.secrets, key: kept, to: folder, now: self.day(1)) }
        #expect(try names(folder).count == 1, "and the good one stays")
    }

    @Test func whatCantBeReadIsSaid() async throws {
        _ = try await fill()
        let files = FileManager.default, voice = home.voice
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: voice.appending(path: "note.m4a").path)
        try? files.removeItem(at: file)
        #expect(try Backup.make(of: home, all, secrets: secrets, key: key, to: file).leftOut == ["one file"])
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: voice.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: voice.path) }
        try files.removeItem(at: file)
        #expect(throws: CheckProblem.self) { try Backup.make(of: self.home, self.all, secrets: self.secrets, key: self.key, to: self.file) }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: voice.path)
        // Characters on another disk.
        let disk = home.root.appending(path: "Disk")
        try files.moveItem(at: home.characters, to: disk)
        try files.createSymbolicLink(at: home.characters, withDestinationURL: disk)
        try Backup.make(of: home, [.characters], secrets: secrets, key: key, to: file)
        let room = home.root.appending(path: "Look")
        _ = try Backup.unpack(file, key: key, into: room)
        #expect(files.fileExists(atPath: room.appending(path: "Characters/Robin/sheets/idle.png").path))
        try files.removeItem(at: disk); try files.removeItem(at: file)
        #expect(try Backup.make(of: home, [.characters], secrets: secrets, key: key, to: file).leftOut == ["the folder Characters"])
    }

    /// What the backup knows nothing of must neither be cleared away later nor come back as something new.
    @Test func leftoversGoWithTheOldData() async throws {
        let known = "known.m4a"
        do { let store = try openStore(); store.addIdea("Plain"); try store.db.run("UPDATE ideas SET audio_file = ?", known) }
        try Backup.make(of: home, [], secrets: secrets, key: key, to: file)
        let other = try newHome()
        try await fillOld(other, MemorySecrets())
        try put("old picture", "Notebook/22222222-2222-2222-2222-222222222222", in: other)
        try put("old daily copy", "Backups/verso-2026-12-01.sqlite", in: other)
        try put("no longer known", "Voice/old.m4a", in: other)
        try put("still known", "Voice/known.m4a", in: other)
        try Restore.prepare(file, key: key, for: other, secrets: MemorySecrets())
        try Restore.finish(other)
        let before = try #require(try FileManager.default.contentsOfDirectory(atPath: other.root.path).first { $0.hasPrefix("Before restore") })
        for path in ["Notebook/22222222-2222-2222-2222-222222222222", "Backups/verso-2026-12-01.sqlite", "Voice/old.m4a"] { #expect(text(path, in: other) == nil && text(before + "/" + path, in: other) != nil, "\(path)") }
        #expect(text("Voice/known.m4a", in: other) == "still known", "its idea is in the backup")
    }

    /// The Keychain stays locked for a while, and somebody goes on working meanwhile.
    @Test func newerTokensWin() async throws {
        let (watch, _) = try await fill()
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets()
        try await fillOld(other, chain)
        try Restore.prepare(file, key: key, for: other, secrets: chain)
        try Restore.finish(other)
        do {
            let store = try Store(home: other), id = try #require(store.addWatch(name: "New", source: .gitlab(server: "https://new.example.com"), rule: .everything, headerVersion: 1))
            #expect(id == 2, "a number the old data has used too")
            chain.set(["PRIVATE-TOKEN": "brand-new"], for: id, at: "https://new.example.com")
            var one = try #require(store.watches.first { $0.id == watch })
            one.headerVersion += 1
            #expect(store.updateWatch(one))
            chain.set(["PRIVATE-TOKEN": "entered-again"], for: watch, at: "https://gitlab.example.com")
        }
        #expect(throws: CheckProblem.self, "one after the other") { try Restore.prepare(self.file, key: self.key, for: other, secrets: chain) }
        #expect(Restore.bringSignIns(other, to: chain) == .done)
        #expect(chain.headers(for: 2, at: "https://new.example.com") == ["PRIVATE-TOKEN": "brand-new"] && chain.headers(for: watch, at: "https://gitlab.example.com") == ["PRIVATE-TOKEN": "entered-again"])
        #expect(chain.headers(for: 3, at: "https://old.example.com") == [:])
        #expect(Restore.bringSignIns(other, to: chain) == .nothing)
    }

    /// What a version to come might leave behind, or a key that has gone from the Keychain.
    @Test func nothingGetsStuck() async throws {
        let (_, first) = try await fill()
        _ = first
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets(), plan = other.root.appending(path: "restore.json")
        try await fillOld(other, chain)
        #expect(BackupKey.keep(key, in: chain))
        let mark = try #require(BackupKey.kept(in: chain) ?? nil).mark
        try Restore.prepare(file, key: key, for: other, secrets: chain)
        try Data("{}".utf8).write(to: plan)
        #expect(try Restore.finish(other) == .failed && !Restore.isWaiting(other) && !Restore.owesSignIns(other))
        #expect(try Store(home: other).ideas.map(\.body) == ["Older words"])
        #expect(!FileManager.default.fileExists(atPath: other.root.appending(path: "Restoring").path), "nothing readable is left")
        // The old database has been set aside already. Never start empty then.
        let bare = try newHome()
        try Restore.prepare(file, key: key, for: bare, secrets: MemorySecrets())
        try Data("{}".utf8).write(to: bare.root.appending(path: "restore.json"))
        #expect(throws: CheckProblem.self) { try Restore.finish(bare) }
        // And once the data is back.
        try Restore.prepare(file, key: key, for: other, secrets: chain); try Restore.finish(other)
        try Data("{}".utf8).write(to: plan)
        #expect(Restore.bringSignIns(other, to: chain) == .lost && !Restore.owesSignIns(other))
        #expect(try #require(BackupKey.kept(in: chain) ?? nil).mark != mark, "the backups from before stay")
    }

    @Test func aWatchDeletedMeanwhileNeedsNoToken() async throws {
        let (watch, _) = try await fill()
        try Backup.make(of: home, all, secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets()
        try Restore.prepare(file, key: key, for: other, secrets: chain); try Restore.finish(other)
        do { let store = try Store(home: other); store.deleteWatch(watch); store.removedWatchToken(watch) }
        #expect(Restore.bringSignIns(other, to: chain) == .done && chain.entry(for: watch) == .some(nil))
    }

    @Test func withoutSignInsNobodyIsSignedOut() async throws {
        _ = try await fill()
        try Backup.make(of: home, [], secrets: secrets, key: key, to: file)
        let other = try newHome(), chain = MemorySecrets()
        try await fillOld(other, chain)
        try Restore.prepare(file, key: key, for: other, secrets: chain); try Restore.finish(other)
        #expect(Restore.bringSignIns(other, to: chain) == .nothing && !Restore.owesSignIns(other) && chain.headers(for: 3, at: "https://old.example.com") != [:])
        // The key has gone from the Keychain meanwhile.
        try Restore.prepare(file, key: key, for: other, secrets: chain); try Restore.finish(other)
        #expect(Restore.bringSignIns(other, to: MemorySecrets()) == .nothing && !Restore.owesSignIns(other), "there were none")
        // Thought better of it.
        try Restore.prepare(file, key: key, for: other, secrets: chain)
        try Restore.forget(other, chain)
        #expect(chain.entry(for: SecretNumber.restored) == .some(nil) && !Restore.isWaiting(other))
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
