import Foundation
import Testing
@testable import VersoCore

@MainActor final class ClipWindowStorageTests: HomeTest {
    @Test func lettersFromElevenAndRestoringBranches() throws {
        let db = try Database(path: home.database.path)
        for step in Schema.migrations.prefix(11) { try db.execute(step) }
        db.version = 11
        try db.run("INSERT INTO blocks(kind, body, pinned, position, created_at, pin_name) VALUES ('text', 'old', 1, 1, 1, 'Earlier')")
        db.close()
        try Schema.rebuild(11, from: home.database.path, to: file("eleven.sqlite").path)
        let store = try openStore()
        #expect(store.db.version == 12)
        #expect(try store.block(1)?.pinName == "Earlier" && store.block(1)?.pinKey == "")
        let book = try store.addBook("Home"), chapter = try store.addChapter("Outdoors", to: book)
        let page = try store.addPage("Garden", to: chapter), other = try store.addBlock(to: page, body: "Another")
        #expect(throws: CheckProblem.self) { try store.setPinKey(other, "b") }
        try store.setBlockPinned(other, true)
        for key in ["a","v","z","q","w","p","y","B","bb","2"] {
            #expect(throws: CheckProblem.self) { try store.setPinKey(other, key) }
        }
        for key in Block.pinKeys { try store.setPinKey(other, key) }
        #expect(throws: CheckProblem.self) { try store.setPinKey(1, "x") }
        #expect(throws: DatabaseError.self) { try store.db.run("UPDATE blocks SET pin_key = 'x' WHERE id = 1") }
        for item in [NotebookItem.block(other), .page(page), .chapter(chapter), .book(book)] {
            try store.delete(item)
            #expect(try store.shortcuts().isEmpty)
            try store.restore(item)
            #expect(try store.shortcuts()["x"]?.id == other)
            try store.delete(item)
            try store.setPinKey(1, "x")
            try store.restore(item)
            #expect(try store.block(other)?.pinKey == "" && store.shortcuts()["x"]?.id == 1)
            try store.setPinKey(1, "")
            try store.setPinKey(other, "x")
        }
        try store.setBlockPinned(other, false)
        #expect(try store.shortcuts().isEmpty)
    }

    @Test func shippedClipboardKeepsOldNamesAsText() async throws {
        try Pictures.prepare(home.clips)
        let path = home.clips.appending(path: "clips.sqlite").path
        let db = try Database(opening: path)
        try db.execute(ClipArchive.schema)
        try db.run("""
            INSERT INTO clips(digest, kind, text, language, app, bundle_id, width, height, bytes, created_at, words)
            VALUES(x'11','text','old.txt','','Finder','',0,0,7,?,'')
            """, Date.now)
        #expect(db.version == 1)
        db.close()
        let clips = try await Clips(home: home)
        let old = try #require(try await clips.clip(1))
        #expect(old.text == "old.txt" && old.formats.files.isEmpty)
        #expect(try Database(reading: path).version == 2)
        let a = file("old.txt"), b = file("dir/old.txt")
        for url in [a, b] { try await clips.add(text: old.text, formats: .init(files: [url])) }
        #expect(try await clips.list().count == 3)
        let reopened = try await Clips(home: home)
        #expect(try await reopened.list().first?.formats.files == [b])
        #expect(try await reopened.previews(limit: 3).map(\.fileCount) == [1, 1, 0])
        await #expect(throws: CheckProblem.self) {
            try await clips.add(text: "files", formats: .init(files: Array(repeating: a, count: 101)))
        }
    }

    @Test func shippedNotebookAndBothRebuildsKeepPinsSearchable() async throws {
        let db = try Database(path: home.database.path)
        for step in Schema.migrations.prefix(10) { try db.execute(step) }
        db.version = 10
        try db.run("INSERT INTO blocks(kind, body, pinned, position, created_at) VALUES ('text', 'older', 1, 1, 1)")
        db.close()
        try Schema.rebuild(10, from: home.database.path, to: file("ten.sqlite").path)
        let store = try openStore(), clips = try await Clips(home: home)
        #expect(store.db.version == 12)
        #expect(try store.block(1)?.body == "older" && store.block(1)?.pinName == "")
        let rich = CopyFormats(rtf: Data("formatted".utf8), html: Data("<b>word</b>".utf8))
        let copy = try await clips.add(text: "ordinary", bundleID: "test.writer", formats: rich)
        let (wait, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        clips.waitForUndo = { for await _ in wait { break } }
        try await clips.delete(copy.id, now: copy.createdAt)
        #expect(try await clips.undoDelete(copy.id, now: copy.createdAt + 1))
        #expect(try await clips.clip(copy.id)?.formats == rich)
        let id = try await store.pin(copy, from: clips)
        try store.namePin(id, "Lighthouse")
        #expect(try store.block(id)?.formats == rich && store.block(id)?.bundleID == copy.bundleID)
        #expect(try await store.searchNotebook("lightohuse").hits.first?.preview == "Lighthouse")
        #expect(try await store.searchNotebook("ordinary").hits.first?.id == .item(.block(id)))
        try store.delete(.block(id))
        #expect(try await store.searchNotebook("lighthouse").hits.isEmpty)
        try store.restore(.block(id))
        try store.setPinKey(id, "b")
        let path = file("twelve.sqlite").path
        try Schema.rebuild(12, from: home.database.path, to: path)
        let rebuilt = try Database(reading: path)
        #expect(try rebuilt.first("SELECT rowid FROM notebook WHERE notebook MATCH 'lighthouse'") { $0.int(0) } == id * 4 + 3)
        #expect(try rebuilt.first("SELECT pin_key FROM blocks WHERE id = ?", id) { $0.text(0) } == "b")
        #expect(try rebuilt.first("SELECT html FROM blocks WHERE id = ?", id) { $0.data(0) } == rich.html)
        try await store.unpin(id, into: clips)
        let again = try #require(try await clips.list().first)
        #expect(again.formats == rich && again.bundleID == copy.bundleID)
        let pin = try await store.pin(again, from: clips)
        try store.editBlock(pin, body: "revised")
        #expect(try store.block(pin)?.formats == CopyFormats())
    }
}
