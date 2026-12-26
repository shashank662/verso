import Foundation
import Testing
@testable import VersoCore

@MainActor final class NotebookTests: HomeTest {
    @Test func filingAndOrdering() throws {
        let store = try openStore(), a = try store.addBook(" A "), b = try store.addBook("B")
        let c = try store.addChapter("C", to: a), d = try store.addChapter("D", to: b)
        let p = try store.addPage("P", to: c), q = try store.addPage("Q", to: d)
        let x = try store.addBlock(to: p, body: "one"), y = try store.addBlock(to: q, body: "two")
        let version = store.notebookVersion
        try store.move(.book(b), before: a)
        try store.move(.chapter(c), to: b, before: d)
        try store.move(.page(p), to: d, before: q)
        try store.move(.block(x), to: q, before: y, now: thisSecond)
        #expect(try store.page(q)?.updatedAt == thisSecond)
        #expect(try store.books().map(\.title) == ["B", "A"])
        #expect(try store.chapters(of: b).map(\.id) == [c, d])
        #expect(try store.pages(of: d).map(\.id) == [p, q])
        #expect(try store.blocks(of: q).map(\.id) == [x, y])
        #expect(try store.blocks(of: q, offset: 1, limit: 1).map(\.id) == [y])
        try store.move(.block(x))
        try store.rename(.book(a), to: "Book")
        try store.rename(.chapter(d), to: "Chapter")
        try store.rename(.page(q), to: "Page")
        try store.editBlock(x, body: "print(1)", kind: .code, language: "Swift")
        #expect(try store.book(a)?.title == "Book")
        #expect(try store.chapter(d)?.title == "Chapter")
        #expect(try store.page(q)?.title == "Page")
        #expect(try store.block(x)?.language == "Swift")
        #expect(try store.blocks(of: q).map(\.id) == [y, x])
        #expect(store.notebookVersion > version)
        #expect(throws: CheckProblem.self) { try store.move(.block(x), to: p, before: y) }
        #expect(throws: CheckProblem.self) { try store.move(.chapter(d), to: -1) }
        #expect(throws: CheckProblem.self) { try store.addPage(" ", to: c) }
        #expect(throws: CheckProblem.self) { try store.addBlock(to: -1, body: "no page") }
        #expect(try store.blocks(of: q).map(\.id) == [y, x])
    }

    @Test func undoRestoresOnlyTheRightBranchEvenAtTheSameInstant() throws {
        let store = try openStore(), book = try store.addBook("Recipes"), chapter = try store.addChapter("Soup", to: book)
        let page = try store.addPage("Peas", to: chapter), old = try store.addPage("Beans", to: chapter)
        let block = try store.addBlock(to: page, body: "Salt", pinned: true)
        try store.setPagePinned(page, true)
        try store.delete(.page(old), now: thisSecond)
        try store.delete(.chapter(chapter), now: thisSecond)
        #expect(try store.pins().isEmpty)
        #expect(try store.pages(of: chapter).isEmpty)
        #expect(try store.block(block) == nil)
        #expect(throws: CheckProblem.self) { try store.restore(.page(old)) }
        #expect(throws: CheckProblem.self) { try store.editBlock(block, body: "Sugar") }
        try store.restore(.chapter(chapter))
        #expect(try store.pages(of: chapter).map(\.id) == [page])
        #expect(try Set(store.pins().map(\.id)) == [.page(page), .block(block)])
        try store.delete(.book(book), now: thisSecond)
        #expect(try store.pins().isEmpty)
        try store.restore(.book(book))
        try store.setPagePinned(page, false)
        try store.setBlockPinned(block, false)
        #expect(try store.pins().isEmpty)
        try store.delete(.block(block))
        try store.restore(.block(block))
        #expect(try store.block(block)?.body == "Salt")
        try store.delete(.book(book), now: thisSecond)
        store.tidy(now: thisSecond + days(31))
        #expect(throws: CheckProblem.self) { try store.restore(.book(book)) }
        #expect(try store.db.first("SELECT COUNT(*) FROM blocks") { $0.int(0) } == 0)
    }

    @Test func upgradesNineAndRebuildsLatestWithoutRevivingDeletedWords() throws {
        let db = try Database(path: home.database.path)
        for step in Schema.migrations.prefix(9) { try db.execute(step) }
        db.version = 9
        try db.run("INSERT INTO ideas(kind, body, created_at) VALUES ('text', 'before', 1)")
        db.close()
        let store = try openStore()
        #expect(store.db.version == Schema.migrations.count && store.ideas.first?.body == "before")
        let backup = try #require(home.backupFiles().first)
        #expect(try Database(reading: backup.path).version == 9)
        let book = try store.addBook("Library"), chapter = try store.addChapter("Index", to: book)
        let page = try store.addPage("Letters", to: chapter)
        try store.addBlock(to: page, body: "Invisible")
        try store.delete(.chapter(chapter))
        let pin = try store.addBlock(to: nil, body: "userName")
        let path = file("rebuilt.sqlite").path
        try Schema.rebuild(Schema.migrations.count, from: home.database.path, to: path)
        let rebuilt = try Database(path: path)
        #expect(try rebuilt.query("SELECT rowid FROM notebook WHERE notebook MATCH 'name'") { $0.int(0) } == [pin * 4 + 3])
        #expect(try rebuilt.query("SELECT rowid FROM notebook WHERE notebook MATCH 'invisible'") { $0.int(0) }.isEmpty)
        try rebuilt.run("UPDATE chapters SET deleted_at = NULL WHERE id = ?", chapter)
        #expect(try rebuilt.query("SELECT rowid FROM notebook WHERE notebook MATCH 'invisible'") { $0.int(0) }.count == 1)
        #expect(try rebuilt.first("SELECT seq FROM sqlite_sequence WHERE name = 'blocks'") { $0.int(0) } == pin)
    }

    @Test func unnamedPicturesSurviveARecentRestore() async throws {
        let store = try openStore()
        try await store.pictureCleanup?.value
        let name = try Pictures.save(Data([1]), in: home.notebook)
        let other = try openStore()
        try await other.pictureCleanup?.value
        #expect(try Pictures.read(name, in: home.notebook) == Data([1]))
        try Pictures.cleanNotebook(home, now: .now + days(31))
        #expect(!FileManager.default.fileExists(atPath: home.notebook.appending(path: name).path))
        store.pictureCleanup = Task { throw CheckProblem("Was unavailable") }
        let id = try await store.addPicture(Data([2]), width: 1, height: 1, to: nil)
        #expect(try await store.picture(ofBlock: id) == Data([2]))
    }

    @Test func loosePinsNeedContent() throws {
        let store = try openStore()
        #expect(throws: CheckProblem.self) { try store.addBlock(to: nil, body: "  \n") }
        let id = try store.addBlock(to: nil, body: "Keep")
        #expect(throws: CheckProblem.self) { try store.editBlock(id, body: " ") }
        #expect(try store.block(id)?.body == "Keep")
    }

    @Test func branchesKeepTheirIndex() throws {
        let store = try openStore()
        let book = try store.addBook("Notes"), chapter = try store.addChapter("One", to: book)
        let page = try store.addPage("First", to: chapter)
        #expect(try store.db.first("SELECT v FROM notebook_config WHERE k = 'secure-delete'") { $0.int(0) } != 1)
        try store.db.run("""
            WITH RECURSIVE series(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM series WHERE x < 5000)
            INSERT INTO blocks(page_id,kind,body,position,created_at)
            SELECT ?, 'text', 'kubectl rollout restart deploy/sample' || x, x, 1 FROM series
            """, page)
        let item = NotebookItem.book(book)
        try store.delete(item)
        #expect(try store.db.first("SELECT count(*) FROM notebook") { $0.int(0) } == 0)
        try store.restore(item)
        try store.move(item)
        #expect(try store.db.first("SELECT count(*) FROM notebook") { $0.int(0) } == 5003)
    }

    @Test func picturesStayThroughUndoAndLeaveAfterTidy() async throws {
        let store = try openStore(), bytes = Data([11, 12, 13])
        let pin = try await store.addPicture(bytes, width: 1, height: 1, to: nil)
        let name = try #require(try store.block(pin)?.file)
        try store.delete(.block(pin), now: thisSecond)
        let again = try openStore()
        try await again.pictureCleanup?.value
        try again.restore(.block(pin))
        #expect(try await again.picture(ofBlock: pin) == bytes)
        try again.delete(.block(pin), now: thisSecond)
        again.tidy(now: thisSecond + days(31))
        let last = try openStore()
        try await last.pictureCleanup?.value
        #expect(!FileManager.default.fileExists(atPath: home.notebook.appending(path: name).path))
    }
}
