import AppKit
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor final class MaccyTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "letters-\(UUID())", directoryHint: .isDirectory))
    private let board = NSPasteboard(name: .init("letters-\(UUID())"))
    private let desk: NotebookDesk, clips: Clips, store: Store, folder: URL, db: Database
    private let today = Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down) - 60)

    init() async throws {
        store = try Store(home: home)
        desk = NotebookDesk(store, board: board)
        desk.permission = { .alwaysDeny }
        desk.change { $0.readsPictures = false }
        desk.start()
        await desk.ready()
        clips = try #require(desk.clips)
        await desk.maccy.find(in: desk.library)
        #expect(desk.maccy.folders.isEmpty)
        folder = desk.library.appending(path: "Application Support/Maccy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await desk.maccy.find(in: desk.library)
        #expect(desk.maccy.folders == [folder])
        db = try Database(path: folder.appending(path: "Storage.sqlite").path)
        try db.execute("""
            CREATE TABLE ZHISTORYITEM (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZNUMBEROFCOPIES INTEGER, ZFIRSTCOPIEDAT TIMESTAMP, ZLASTCOPIEDAT TIMESTAMP,
                                       ZAPPLICATION VARCHAR, ZPIN VARCHAR, ZTITLE VARCHAR);
            CREATE TABLE ZHISTORYITEMCONTENT (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZITEM INTEGER, ZTYPE VARCHAR, ZVALUE BLOB);
            CREATE INDEX ZHISTORYITEMCONTENT_ZITEM_INDEX ON ZHISTORYITEMCONTENT (ZITEM);
            PRAGMA wal_autocheckpoint = 0;
            """)
    }

    isolated deinit {
        desk.stop()
        board.releaseGlobally()
        db.close()
        try? FileManager.default.removeItem(at: home.root)
    }

    private func item(_ text: String? = nil, days: Double = 0, pin: String? = nil, title: String? = nil,
                      app: String = "com.apple.TextEdit", extra: [(NSPasteboard.PasteboardType, Data)] = []) throws {
        let date = (today - days * 86400).timeIntervalSinceReferenceDate
        let id = try db.insert("""
            INSERT INTO ZHISTORYITEM (ZAPPLICATION, ZFIRSTCOPIEDAT, ZLASTCOPIEDAT, ZPIN, ZTITLE) VALUES (?, ?, ?, ?, ?)
            """, app, date - 100, date, pin, title ?? text)
        for (type, data) in (text.map { [(.string, Data($0.utf8))] } ?? []) + extra {
            try db.run("INSERT INTO ZHISTORYITEMCONTENT (ZITEM, ZTYPE, ZVALUE) VALUES (?, ?, ?)", id, type.rawValue, data)
        }
    }

    private func files() throws -> [String: Data] {
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: urls.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    @discardableResult private func run() async throws -> String {
        let before = try files()
        desk.maccy.start(desk)
        let task = try #require(desk.maccy.task)
        desk.maccy.start(desk)
        #expect(desk.maccy.task == task)
        await task.value
        #expect(try before == files())
        return try #require(desk.maccy.message)
    }

    @Test func openWALAndClosedDatabase() async throws {
        let original = try await clips.add(text: "Existing", app: "Original", now: today - 100)
        let untouched = try await clips.add(text: "Untouched", now: today)
        try item("Existing")
        try item("Untouched", days: 50)
        try item("Kept", days: 37)
        try item("Example", days: 100, pin: "b", title: "A name")
        try item("Another", pin: "p")
        #expect(try files()["Storage.sqlite-wal"]?.isEmpty == false)
        let message = try await run()
        #expect(message.contains("1 copy and 2 pins") && message.contains("1 with their letter, 1 without"))
        #expect(message.contains("2 already here") && message.contains("forever") && message.contains("⇧⌘V"))
        #expect(desk.options.days == 0 && !desk.options.enabled && desk.watch.timer == nil)
        #expect(try await clips.clip(original.id)?.app == "Original")
        #expect(try await clips.clip(original.id)?.createdAt == today)
        #expect(try await clips.clip(untouched.id) == untouched)
        let copies = try await clips.list(), pins = try store.pins()
        #expect(copies.last?.createdAt == today - 37 * 86400 && copies.last?.app == "TextEdit")
        let id = try #require(try store.shortcuts()["b"]?.id)
        #expect(try store.block(id)?.pinName == "A name")
        // macOS sometimes leaves the sidecars in place even on last close.
        try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        db.close()
        for suffix in ["-shm", "-wal"] { unlink(db.path + suffix) }
        #expect(try files().count == 1)
        let version = store.notebookVersion, revision = clips.version
        let again = try await run()
        #expect(store.notebookVersion == version && clips.version == revision)
        #expect(again.contains("5 already here"))
        try await clips.prune()
        #expect(try await clips.list() == copies)
        #expect(try store.pins() == pins)
        let reopened = NotebookDesk(store, board: board)
        #expect(reopened.options.days == 0)
    }

    @Test func stableSnapshotWhileTheWriterContinues() async throws {
        try item("First")
        let reader = try await MaccyReader.open([folder])
        try item("After")
        guard case .copy = try await reader.next(desk.options) else { Issue.record("Missing copy"); return }
        #expect(try await reader.next(desk.options) == nil)
        #expect(try await run().contains("2 copies"))
    }

    @Test func privacyLimitsAndNames() async throws {
        desk.change { $0.patterns = ["do not keep"]; $0.excluded["com.apple.passwords"] = "Passwords" }
        try item("do not keep", pin: "f")
        try item("no", app: "com.apple.Passwords")
        try item("hidden", extra: [(.init("org.nspasteboard.ConcealedType"), Data())])
        try item("from source", extra: [(PasteReader.source, Data("com.apple.passwords".utf8))])
        try item("ghp_" + String(repeating: "x", count: 30))
        try item("large", extra: [(.png, Data(count: Copied.pictureLimit + 1))])
        try item(String(repeating: "x", count: Copied.textLimit + 1))
        try item(extra: [(.png, Data([1]))])
        try item(" first\nsecond\tthird ", pin: "b", title: "·first⏎second⇥third·")
        try item("second", pin: "x", title: "do not keep")
        try item("third", pin: "w", title: "My title")
        let message = try await run()
        #expect(message.contains("3 private or excluded") && message.contains("2 unreadable or too large"))
        #expect(Set(try await clips.list().map(\.text)) == ["large", "hidden", "ghp_" + String(repeating: "x", count: 30)], "what only looks private is kept")
        let names = try store.pins().compactMap { if case .block(let b) = $0 { b.pinName } else { nil } }
        #expect(names.sorted() == ["", "", "My title"])
    }

    @Test func richerCopiesAndExistingPins() async throws {
        let old = try store.addBlock(to: nil, body: "Old")
        try store.setPinKey(old, "x")
        try store.namePin(old, "Mine")
        let blank = try store.addBlock(to: nil, body: "Fill")
        try item("Old", pin: "c", title: "Ignored")
        try item("Fill", pin: "b", title: "New name")
        try item("Taken", pin: "x")
        try item("Old")
        let picture = try png(draw(16, 20)), other = try png(draw(13, 21))
        try item(pin: "y", title: "Recognised words", extra: [(.png, picture)])
        try item(extra: [(.png, other)])
        let urls = ["a file.txt", "b.txt"].map { home.root.appending(path: $0) }
        try item(pin: "d", title: urls.map { $0.absoluteString.removingPercentEncoding ?? "" }.joined(separator: "⏎"),
                 extra: urls.map { (.fileURL, $0.dataRepresentation) })
        let html = Data("<b>formatted</b>".utf8), rtf = Data(#"{\rtf1 formatted}"#.utf8)
        try item("formatted", extra: [(.html, html), (.rtf, rtf)])
        try item(extra: [(.html, Data("<strong>Markup</strong>".utf8))])
        let message = try await run()
        #expect(message.contains("3 copies and 3 pins") && message.contains("3 already here"))
        #expect(try store.block(old)?.pinKey == "x" && store.block(old)?.pinName == "Mine")
        #expect(try store.block(blank)?.pinName == "New name" && store.block(blank)?.pinKey == "b")
        let pins: [Block] = try store.pins().compactMap { if case .block(let b) = $0 { b } else { nil } }
        #expect(pins.first { $0.body == "Taken" }?.pinKey == "")
        let files = try #require(pins.first { $0.fileCount == 2 })
        #expect(files.formats.files == urls && files.pinName == "")
        let image = try #require(pins.first { $0.kind == .image })
        #expect(image.pinName.isEmpty)
        #expect(try await store.picture(ofBlock: image.id) == picture)
        let copies = try await clips.list()
        #expect(copies.contains { $0.formats.html == html && $0.formats.rtf == rtf })
        #expect(copies.contains { $0.text == "Markup" })
        let saved = try #require(copies.first { $0.kind == .image })
        #expect(try await clips.picture(saved.id) == other)
        #expect(try await run().contains("9 already here"))
        #expect(try await clips.list() == copies)
    }

    @Test func widensOnlyAsNeededAndNewestWin() async throws {
        desk.change { $0.days = 1; $0.count = 50 }
        await desk.pruning?.value
        try db.transaction {
            for i in 1...51 { try item("Sample \(i)", days: 2) }
        }
        try await run()
        #expect(desk.options.count == 200 && desk.options.days == 7)
        try db.transaction {
            for i in 52...1003 { try item("Sample \(i)", days: Double(i) / 100) }
        }
        let message = try await run()
        #expect(desk.options.count == 1000 && desk.options.days == 30)
        #expect(message.contains("3 older copies stayed") && message.contains("500 MB"))
        let copies = try await clips.previews(limit: 1000)
        #expect(copies.count == 1000 && !copies.contains { $0.text == "Sample 1003" })
        try await run()
        #expect(try await clips.previews(limit: 1000) == copies)
    }

    @Test func containerFirstAndOnlyFallBackForAMissingFile() async throws {
        let container = desk.library.appending(path: "Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        await desk.maccy.find(in: desk.library)
        #expect(desk.maccy.folders == [container, folder])
        try item("Fallback")
        #expect(try await run().contains("1 copy"))
        try Data("bad".utf8).write(to: container.appending(path: "Storage.sqlite"))
        try item("Not imported")
        #expect(try await run() == MaccyReader.damaged().message)
        #expect(try await clips.list().count == 1)
    }

    @Test func noNarrowingAndFailedWideningNeverAddsTheOldCopy() async throws {
        try item("Old", days: 80)
        try db.execute("PRAGMA wal_checkpoint(PASSIVE)")
        try store.db.execute("CREATE TRIGGER full BEFORE INSERT ON settings BEGIN SELECT RAISE(ABORT, 'full'); END")
        let message = try await run()
        #expect(message.contains("couldn’t change"))
        #expect(try await clips.list().isEmpty)
        try store.db.execute("DROP TRIGGER full")
        desk.change { $0.days = 0; $0.count = 1000 }
        try await run()
        #expect(desk.options.days == 0 && desk.options.count == 1000)
        #expect(try await clips.list().count == 1)
    }

    @Test func badOrRefusedSourceAndStopping() async throws {
        let before = desk.options
        try db.execute("DROP TABLE ZHISTORYITEMCONTENT")
        #expect(try await run() == MaccyReader.damaged().message)
        db.close()
        try Data("broken".utf8).write(to: URL(filePath: db.path))
        #expect(try await run() == MaccyReader.damaged().message)
        desk.maccy.open = { _ in throw MaccyReader.refused() }
        #expect(try await run() == MaccyReader.refused().message)
        desk.maccy.open = { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() }
        desk.maccy.start(desk)
        desk.stop()
        await desk.maccy.task?.value
        #expect(desk.options == before && desk.maccy.task == nil)
        #expect(try await clips.list().isEmpty)
        #expect(try store.pins().isEmpty)
    }
}

extension MaccyTests {
    @Test(arguments: [false, true]) func largerThanThePageCache(open: Bool) async throws {
        try db.transaction {
            for i in 0..<12 {
                try item("Copy \(i)", extra: [(.html, Data(repeating: 32, count: 512 * 1024))])
            }
        }
        if !open {
            try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            db.close()
            for suffix in ["-shm", "-wal"] { unlink(db.path + suffix) }
        }
        let size = try #require(try files()[open ? "Storage.sqlite-wal" : "Storage.sqlite"]?.count)
        #expect(size > 5_000_000)
        #expect(try await run().contains("12 copies"))
        #expect(try await clips.list().filter { $0.formats.html.count == 512 * 1024 }.count == 12)
    }

    @Test func largePictures() async throws {
        let picture = try png(draw(20, 20))
        try db.transaction {
            for i in 0..<12 { try item(extra: [(.png, picture + Data(repeating: UInt8(i), count: 500_000))]) }
        }
        #expect(try await run().contains("12 copies"))
        #expect(try await clips.list().filter { $0.kind == .image }.count == 12)
    }

    @Test func ordinaryCopyDoesNotReplaceAPin() async throws {
        let original = try await clips.add(text: "Same", app: "Original", now: today - 60)
        try item("Same", pin: "s", title: "New name")
        #expect(try await run().contains("1 pin"))
        let id = try #require(try store.shortcuts()["s"]?.id)
        #expect(try store.block(id)?.pinName == "New name")
        let revision = store.notebookVersion
        #expect(try await run().contains("1 already here"))
        #expect(store.notebookVersion == revision)
        #expect(try await clips.list() == [original])
    }

    @Test func secondaryFormatsAndSeveralItems() async throws {
        try item("First", extra: [(.html, Data(count: Copied.textLimit + 1)), (.string, Data("Second".utf8))])
        try item("Valid", extra: [(.rtf, Data())])
        try db.run("UPDATE ZHISTORYITEMCONTENT SET ZVALUE = NULL WHERE ZTYPE = ?", NSPasteboard.PasteboardType.rtf.rawValue)
        try item("Hidden", extra: [(.string, Data("Second".utf8)), (.init("org.nspasteboard.ConcealedType"), Data())])
        let message = try await run()
        #expect(!message.contains("private or excluded"))
        #expect(try await clips.list().map(\.text).sorted() == ["First\nSecond", "Hidden\nSecond", "Valid"])
    }

    @Test func richAutomaticTitles() async throws {
        try item(pin: "h", title: "⇥•⇥One⏎", extra: [(.html, Data("<ul><li>One</li></ul>".utf8))])
        try item(pin: "r", title: "⇥•⇥Two⏎", extra: [(.rtf, Data(#"{\rtf1 Two}"#.utf8))])
        try await run()
        for key in ["r", "h"] {
            let id = try #require(try store.shortcuts()[key]?.id)
            #expect(try store.block(id)?.pinName == "")
        }
    }

    @Test func markerAloneIsSafe() async throws {
        try item("Kept", extra: [(PasteReader.marker, Data())])
        try item("Private", extra: [(PasteReader.marker, Data()), (.init("org.nspasteboard.TransientType"), Data())])
        #expect(try await !run().contains("private or excluded"))
        #expect(try await clips.list().map(\.text).sorted() == ["Kept", "Private"])
    }

    @Test func fileOrderDoesNotMatter() async throws {
        let urls = ["a", "b"].map { home.root.appending(path: $0) }
        let pin = try await store.pin(clips.add(text: "a\nb", formats: .init(files: urls)), from: clips)
        let other = ["c", "d"].map { home.root.appending(path: $0) }
        let clip = try await clips.add(text: "c\nd", formats: .init(files: other))
        try item(pin: "b", extra: urls.reversed().map { (.fileURL, $0.dataRepresentation) })
        try item(extra: other.reversed().map { (.fileURL, $0.dataRepresentation) })
        #expect(try await run().contains("2 already here"))
        #expect(try store.shortcuts()["b"]?.id == pin)
        #expect(try store.pins().count == 1)
        #expect(try await clips.list() == [clip])
    }

    @Test func clearingDoesNotWaitForPermission() async throws {
        try await clips.add(text: "Before")
        let (entered, signal) = AsyncStream<Void>.makeStream()
        let gate = AsyncStream<Void>.makeStream()
        desk.maccy.open = { _ in
            signal.finish()
            await Task.detached { for await _ in gate.stream {} }.value
            throw CancellationError()
        }
        desk.maccy.start(desk)
        for await _ in entered {}
        let task = try #require(desk.maccy.task)
        let clearing = Task { await desk.clear() }
        while !task.isCancelled { await Task.yield() }
        // Wait for work already submitted to the archive, while the permission dialog is still open.
        let empty = try await clips.list().isEmpty
        gate.continuation.finish()
        await clearing.value
        await task.value
        #expect(empty)
    }
}

extension MaccyTests {
    @Test func concurrentEditsRetryOnlyThatPin() async throws {
        try item("Arriving", pin: "b")
        let existing = try store.addBlock(to: nil, body: "Earlier")
        var count = 0
        desk.maccy.match = { [store] pins, copy in
            let result = try await pins.match(copy)
            count += 1
            if count < 5 { try store.namePin(existing, "Edited \(count)") }
            if count == 5 { try store.addBlock(to: nil, body: "Arriving") }
            return result
        }
        #expect(try await run().contains("1 already here"))
        #expect(count == 6)
        #expect(try store.pins().count == 2)
        #expect(try store.shortcuts()["b"]?.id != nil)
    }

    @Test func importRefreshesInBatchesAndWhenStopped() async throws {
        for i in 1...10 { try item("Item \(i)") }
        var now = ContinuousClock.now
        desk.maccy.clock = { now }
        let initial = clips.version
        var matched = 0
        desk.maccy.match = { [weak desk] pins, copy in
            matched += 1
            if matched == 6 { desk?.maccy.stop() }
            if matched == 13 { now += .milliseconds(500) }
            return try await pins.match(copy)
        }
        try await run()
        #expect(try await clips.list().count == 5)
        #expect(clips.version == initial + 1)
        try await run()
        #expect(clips.version == initial + 3)
        #expect(try await clips.list().count == 10)
    }
}

extension MaccyTests {
    @Test func privateSnapshotsOutliveTheCacheAndOnlyTheirOwnerCleansUp() async throws {
        let root = home.root.appending(path: "Verso-Maccy", directoryHint: .isDirectory)
        let dead = root.appending(path: "\(getpid())-\(UUID())", directoryHint: .isDirectory)
        let live = root.appending(path: "\(getppid())-\(UUID())", directoryHint: .isDirectory)
        let manager = FileManager.default
        for url in [dead, live] { try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        let lock = open(live.appending(path: "owner").path, O_CREAT | O_RDWR, 0o600)
        try #require(lock >= 0)
        defer { close(lock) }
        try #require(flock(lock, LOCK_EX | LOCK_NB) == 0)
        try Data().write(to: dead.appending(path: "owner"))
        try item("Sample")
        func count() throws -> Int { try manager.contentsOfDirectory(atPath: root.path).count }
        var first: MaccyReader? = try await MaccyReader.open([folder], root: root)
        #expect(!manager.fileExists(atPath: dead.path))
        #expect(manager.fileExists(atPath: live.path))
        #expect(try count() == 2)
        let second = try await MaccyReader.open([folder], root: root)
        #expect(try count() == 3)
        for url in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            #expect(try manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o700)
        }
        guard case .copy = try await first?.next(desk.options) else { Issue.record("Lost a live reader"); return }
        first = nil
        #expect(try count() == 2)
        let cancelled = Task { try await second.next(desk.options) }
        cancelled.cancel()
        _ = await cancelled.result
        #expect(try count() == 1)
        try db.execute("DROP TABLE ZHISTORYITEM")
        await #expect(throws: CheckProblem.self) { _ = try await MaccyReader.open([folder], root: root) }
        #expect(try count() == 1)
        #expect(manager.fileExists(atPath: live.path))
    }

    @Test func plainCopyFallbackAndFullDisk() async throws {
        try item("Across volumes")
        let root = home.root.appending(path: "Verso-Maccy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let reader = try await MaccyReader.open([folder], root: root) { from, to, flags in
            #expect(flags & UInt32(COPYFILE_CLONE | COPYFILE_NOFOLLOW) == UInt32(COPYFILE_CLONE | COPYFILE_NOFOLLOW))
            return copyfile(from, to, nil, flags & ~UInt32(COPYFILE_CLONE))
        }
        guard case .copy = try await reader.next(desk.options) else { Issue.record("Missing copy"); return }
        do {
            _ = try await MaccyReader.open([folder], root: root) { _, _, _ in errno = ENOSPC; return -1 }
            Issue.record("Expected a disk error")
        } catch let error as CheckProblem {
            #expect(error.message.contains("space"))
        }
    }
}

extension MaccyTests {
    @Test func blockedCopyCanBeStoppedAndRetried() async throws {
        try item("Only once")
        let root = home.root.appending(path: "snapshots", directoryHint: .isDirectory)
        let gate = DispatchSemaphore(value: 0)
        let (entered, signal) = AsyncStream<Void>.makeStream()
        desk.maccy.open = { folders in
            try await MaccyReader.open(folders, root: root) { source, target, flags in
                if !source.hasSuffix("-wal") { signal.finish(); gate.wait() }
                return copyfile(source, target, nil, flags)
            }
        }
        desk.maccy.start(desk)
        for await _ in entered {}
        let first = try #require(desk.maccy.task)
        await desk.maccy.stopForQuit(wait: .zero)
        let stopped = desk.maccy.task == nil
        desk.maccy.open = { try await MaccyReader.open($0, root: root) }
        desk.maccy.start(desk)
        let second = desk.maccy.task
        if second != first { await second?.value }
        let result = desk.maccy.message
        gate.signal()
        await first.value
        #expect(stopped && second != nil && second != first)
        #expect(result?.contains("1 copy") == true && desk.maccy.message == result)
        #expect(try await clips.list().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test(arguments: [true, false]) func unorderedFilesAndText(files: Bool) async throws {
        // Every interleaving of the two types. Names run in the opposite order to the addresses.
        var counts: [Int] = []
        try db.transaction {
            for count in 2...4 {
                for mask in 0..<(1 << (2 * count)) where mask.nonzeroBitCount == count {
                    let rows = counts.count
                    var primary = 0, names = count, parts: [(NSPasteboard.PasteboardType, Data)] = []
                    for i in 0..<(2 * count) {
                        if mask & (1 << i) != 0 {
                            let value = "\(rows)-\(primary)"
                            let url = home.root.appending(path: value)
                            parts.append(files ? (.fileURL, url.dataRepresentation) : (.string, Data(value.utf8)))
                            primary += 1
                        } else {
                            names -= 1
                            parts.append((files ? .string : .html, Data("\(rows)-\(names)".utf8)))
                        }
                    }
                    try item(extra: parts)
                    counts.append(count)
                }
            }
        }
        let result = try await run()
        let copies = try await clips.list(limit: 100)
        #expect(result.contains("\(counts.count) copies"))
        try #require(copies.count == counts.count)
        for (index, copy) in copies.enumerated() {
            let expected = (0..<counts[index]).map { "\(index)-\($0)" }
            #expect(copy.text == expected.joined(separator: "\n"))
            if files { #expect(copy.formats.files.map(\.lastPathComponent) == expected) }
        }
    }

    @Test func partialRepresentationsAndPrivateSideText() async throws {
        desk.change { $0.patterns = ["hidden"] }
        let url = home.root.appending(path: "safe.txt")
        try item(extra: [(.string, Data("a".utf8)), (.string, Data("b".utf8)), (.html, Data("a".utf8)), (.html, Data("b".utf8))])
        try item(extra: [(.html, Data("c".utf8)), (.html, Data("d".utf8)), (.string, Data("c".utf8))])
        try item(extra: [(.fileURL, url.dataRepresentation), (.string, Data("hidden".utf8))])
        try item(extra: [(.string, Data("other".utf8)), (.html, Data("ok".utf8)), (.html, Data("<b>hidden</b>".utf8))])
        try item(extra: [(.string, Data("last".utf8)), (.string, Data("hidden".utf8))])
        try item(extra: [(.fileURL, url.dataRepresentation), (.rtf, Data()), (.rtf, Data(#"{\rtf1 hidden}"#.utf8))])
        #expect(try await run().contains("4 private or excluded"))
        #expect(try await clips.list().map(\.text).sorted() == ["a\nb", "c"])
    }

    /// A private address inside the markup costs the formatting, as for a live copy, and never the copy.
    @Test func privateMarkupCostsOnlyTheFormatting() async throws {
        desk.change { $0.patterns = ["hidden"] }
        try item("Read the report", extra: [(.html, Data("<a href='https://example.com/?t=hidden'>Read the report</a>".utf8))])
        try item("My pin", pin: "b", extra: [(.html, Data("<a href='https://example.com/?t=hidden'>My pin</a>".utf8))])
        try item(extra: [(.png, try png(draw(16, 20))), (.html, Data("<img src='https://example.com/a.png?t=hidden'>".utf8))])
        try item("fine", extra: [(.html, Data("<b>hidden</b>".utf8))])
        #expect(try await run().contains("1 private or excluded"))
        let copies = try await clips.list()
        #expect(copies.count == 2 && copies.contains { $0.kind == .image })
        #expect(copies.first { $0.text == "Read the report" }?.formats.html.isEmpty == true)
        #expect(try store.pins().count == 1)
    }

    @Test func formatsAndNamesOfSeveralTextsAreNotGuessed() async throws {
        try item(extra: [(.html, Data("<b>second</b>".utf8)), (.string, Data("first".utf8)), (.html, Data("<b>first</b>".utf8))])
        try item(pin: "b", title: "one", extra: [(.string, Data("one".utf8)), (.string, Data("two".utf8))])
        try await run()
        let copy = try #require(try await clips.list().first)
        #expect(copy.text == "first" && copy.formats.html.isEmpty)
        guard case .block(let pin) = try #require(try store.pins().first) else { Issue.record("no pin"); return }
        #expect(pin.body == "one\ntwo" && pin.pinName.isEmpty && pin.pinKey == "b")
    }

    @Test func shuffledTitlesAndRecognisedWords() async throws {
        for (i, key) in ["b", "c", "d", "e"].enumerated() {
            let files = ["one \(i)", "two \(i)"].map { URL(filePath: "/tmp/\($0)") }
            let title = files.reversed().map { url in
                [url.absoluteString, url.absoluteString.removingPercentEncoding ?? "", url.path, url.lastPathComponent][i]
            }.joined(separator: "⏎")
            try item(pin: key, title: title, extra: files.map { (.fileURL, $0.dataRepresentation) })
        }
        try item("table\tvalues", pin: "f", title: "Recognised words", extra: [(.png, try png(draw(16, 20)))])
        try await run()
        let pins = try store.pins().compactMap { if case .block(let block) = $0 { block } else { nil } }
        #expect(pins.count == 5 && pins.allSatisfy { $0.pinName.isEmpty })
    }

    @Test func aNameOfTheirOwnStaysOnSeveralFiles() async throws {
        let files = ["one.txt", "two.txt"].map { URL(filePath: "/tmp/\($0)") }
        try item(pin: "b", title: "My files", extra: files.flatMap { [(.fileURL, $0.dataRepresentation), (.string, Data($0.lastPathComponent.utf8))] })
        try await run()
        guard case .block(let pin) = try #require(try store.pins().first) else { Issue.record("no pin"); return }
        #expect(pin.pinName == "My files" && pin.fileCount == 2)
    }

    @Test func unreadablePictureDoesNotBlockOtherCopies() async throws {
        let pngData = try png(draw(16, 20))
        let id = try await store.addPicture(pngData, width: 16, height: 20, to: nil)
        let file = try #require(try store.block(id)?.file)
        try FileManager.default.removeItem(at: home.notebook.appending(path: file))
        try item("Later")
        try item(extra: [(.png, pngData)])
        try item("Earlier")
        let first = try await run(), second = try await run()
        #expect(first.contains("3 copies"))
        #expect(second.contains("3 already here"))
        #expect(try await clips.list().count == 3)
    }

    @Test func fractionalDatesRemainUnchanged() async throws {
        try db.transaction {
            for i in 0..<50 { try item("Item \(i)", days: (Double(i) * 61.7 + 0.1234567) / 86400) }
        }
        try await run()
        let version = clips.version, saved = try await clips.list()
        #expect(try await run().contains("50 already here"))
        #expect(clips.version == version)
        #expect(try await clips.list() == saved)
    }
}

extension MaccyTests {
    @Test func quitHasADeadlineAfterOpening() async throws {
        try item("Pending")
        let gate = AsyncStream<Void>.makeStream(), entered = AsyncStream<Void>.makeStream()
        desk.maccy.match = { _, _ in
            entered.continuation.finish()
            await Task.detached { for await _ in gate.stream {} }.value
            return nil
        }
        desk.maccy.start(desk)
        for await _ in entered.stream {}
        let active = try #require(desk.maccy.task)
        await desk.maccy.stopForQuit(wait: .zero)
        #expect(active.isCancelled && desk.maccy.task == active)
        gate.continuation.finish()
        await active.value
        #expect(desk.maccy.task == nil)
        #expect(try await clips.list().isEmpty)
    }
}

extension MaccyTests {
    @Test func concurrentSnapshotCleanupLeavesEveryLiveReaderAlone() async throws {
        try item("Sample")
        let root = home.root.appending(path: "snapshots", directoryHint: .isDirectory)
        let source = folder
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    for _ in 0..<5 {
                        let reader = try await MaccyReader.open([source], root: root)
                        await MaccyReader.clean(root)
                        guard case .copy = try await reader.next(.init()) else { Issue.record("Lost a reader"); return }
                        await reader.close()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
