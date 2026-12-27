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
            CREATE TABLE ZHISTORYITEM (Z_PK INTEGER PRIMARY KEY, ZFIRSTCOPIEDAT TIMESTAMP, ZLASTCOPIEDAT TIMESTAMP,
                                       ZAPPLICATION VARCHAR, ZPIN VARCHAR, ZTITLE VARCHAR);
            CREATE TABLE ZHISTORYITEMCONTENT (Z_PK INTEGER PRIMARY KEY, ZITEM INTEGER, ZTYPE VARCHAR, ZVALUE BLOB);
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
        desk.change { $0.patterns = ["do not keep"] }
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
        #expect(message.contains("5 private or excluded") && message.contains("3 unreadable or too large"))
        #expect(try await clips.list().isEmpty)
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
        #expect(try await run() == MaccyReader.damaged.message)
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
        #expect(try await run() == MaccyReader.damaged.message)
        db.close()
        try Data("broken".utf8).write(to: URL(filePath: db.path))
        #expect(try await run() == MaccyReader.damaged.message)
        desk.maccy.open = { _ in throw MaccyReader.refused }
        #expect(try await run() == MaccyReader.refused.message)
        desk.maccy.open = { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() }
        desk.maccy.start(desk)
        desk.stop()
        await desk.maccy.task?.value
        #expect(desk.options == before && desk.maccy.task == nil)
        #expect(try await clips.list().isEmpty)
        #expect(try store.pins().isEmpty)
    }
}
