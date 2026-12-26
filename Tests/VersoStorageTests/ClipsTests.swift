import Foundation
import Testing
@testable import VersoCore

@MainActor final class ClipsTests: HomeTest {
    private var database: URL { home.clips.appending(path: "clips.sqlite") }
    private var folder: URL { home.clips.appending(path: "Pictures") }
    private let bytes = Data([20, 22, 24])

    @Test func shortListsLeaveTheWholeCopyAvailable() async throws {
        let clips = try await Clips(home: home), store = try openStore()
        let full = String(repeating: "abcdefghij ", count: 200)
        let original = try await clips.add(text: full)
        let second = try await clips.add(text: "Next")
        let row = try #require(try await clips.previews(after: second, limit: 1).first)
        #expect(row.id == original.id && row.text == String(full.prefix(220)) && row.bytes == full.utf8.count)
        #expect(try await clips.clip(original.id)?.text == full)
        try await clips.setLanguage(.swift, for: original.id)
        #expect(try await store.searchNotebook("swift", clips: clips).hits.map(\.id) == [.clip(original.id)])
        let copy = try #require(try await clips.clip(original.id))
        let block = try await store.pin(copy, from: clips)
        guard case .block(let pin) = try store.pins(previews: true).first else { Testing.Issue.record("Missing pin"); return }
        #expect(pin.body == row.text && pin.language == "swift")
        #expect(try store.block(block)?.body == full)
        let book = try store.addBook("Home"), chapter = try store.addChapter("House", to: book)
        let page = try store.addPage("Notes", to: chapter)
        try store.move(.block(block), to: page)
        let long = try store.addBlock(to: page, body: String(repeating: "z", count: 6000))
        #expect(try await Store.blockPreviews(in: home, page: page, limit: 1, through: nil).count == 1)
        let shown = try await Store.blockPreviews(in: home, page: page, limit: 1, through: long)
        #expect(shown.count == 2 && shown.last?.body.count == 4001)
        #expect(try store.block(long)?.body.count == 6000)
    }

    @Test func newestFirstEvenWhenTheClockHasNotTicked() async throws {
        let clips = try await Clips(home: home)
        let first = try await clips.add(text: "first", now: thisSecond)
        let second = try await clips.add(text: "second", now: thisSecond)
        let again = try await clips.add(kind: .code, text: first.text, language: "Swift", app: "Editor", bundleID: "test.editor", now: thisSecond)
        #expect(try await clips.list(limit: 1) == [again])
        #expect(try await clips.list(after: again) == [second])
        #expect(again.kind == .code && again.language == "Swift" && again.bundleID == "test.editor")
        let image = try await clips.add(kind: .image, picture: bytes, width: 2, height: 3)
        try await clips.setWords("ticket", for: image.id)
        let latest = try await clips.add(kind: .image, picture: bytes, width: 2, height: 3)
        #expect(latest.file == image.file && latest.bytes == 3 && latest.words == "ticket")
        #expect(try await clips.list() == [latest, again, second])
        #expect(try await clips.picture(latest.id) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        let back = try await clips.recopy(again.id, now: latest.createdAt)
        #expect(try await clips.list().first == back)
        #expect(back.app == "Editor" && back.language == "Swift")
        try await clips.setWords("late", for: image.id)
        #expect(try await clips.clip(latest.id)?.words == "ticket")
    }

    @Test func deleteScrubsBytesAndEachDeletionExpiresSeparately() async throws {
        let clips = try await Clips(home: home)
        // Only the dates passed below advance the clock, even when the main actor is busy.
        clips.waitForUndo = {
            let wait = AsyncStream<Void>.makeStream()
            defer { wait.continuation.finish() }
            for await _ in wait.stream {}
        }
        let word = "seventythreeuniquewords"
        let entry = try await clips.add(text: word, now: thisSecond)
        #expect(try Data(contentsOf: database).range(of: Data(word.utf8)) != nil)
        try await clips.delete(entry.id, now: thisSecond)
        #expect(try Data(contentsOf: database).range(of: Data(word.utf8)) == nil)
        #expect(try await clips.undoDelete(entry.id, now: thisSecond + 1))
        #expect(try await clips.clip(entry.id) == entry)
        let image = try await clips.add(kind: .image, picture: bytes)
        try await clips.delete(image.id, now: thisSecond)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(try await clips.undoDelete(image.id, now: thisSecond + 1))
        #expect(try await clips.picture(image.id) == bytes)
        try await clips.delete(entry.id, now: thisSecond)
        try await clips.delete(image.id, now: thisSecond + 2)
        #expect(try await !clips.undoDelete(entry.id, now: thisSecond + 6))
        #expect(try await clips.undoDelete(image.id, now: thisSecond + 6))
        try await clips.delete(image.id, now: thisSecond)
        try await clips.clear()
        #expect(try await !clips.undoDelete(image.id, now: thisSecond + 1))
        #expect(try await clips.list().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func bothLimitsAndOnlyPicturesCountTowardTheBytes() async throws {
        let clips = try await Clips(home: home, limits: .init(days: nil, count: 3, pictureBytes: 4))
        try await clips.add(text: "old", now: thisSecond - days(50))
        let first = try await clips.add(kind: .image, picture: bytes, now: thisSecond - days(10))
        let text = try await clips.add(text: "still here", now: thisSecond - days(7))
        let last = try await clips.add(kind: .image, picture: Data([1, 2]), now: thisSecond)
        #expect(try await clips.list() == [last, text])
        #expect(try await clips.clip(first.id) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        try await clips.prune(.init(), now: thisSecond)
        #expect(try await clips.list() == [last])
        try await clips.prune(.init(days: nil), now: thisSecond + days(100))
        #expect(try await clips.list() == [last])
        try await clips.clear()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func damageAndOrphansCannotStopTheApp() async throws {
        let store = try openStore()
        try Pictures.prepare(home.clips)
        let bad = Data(repeating: 93, count: 4096)
        try bad.write(to: database)
        let clips = try await Clips(home: home)
        #expect(clips.recovered && store.recoveryNote == nil)
        let saved = try #require(try FileManager.default.contentsOfDirectory(at: home.clips, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("damaged-") })
        #expect(try Data(contentsOf: saved) == bad)
        let image = try await clips.add(kind: .image, picture: bytes)
        let kept = try await clips.add(text: "still here")
        try FileManager.default.removeItem(at: folder.appending(path: try #require(image.file)))
        try bytes.write(to: folder.appending(path: UUID().uuidString))
        let next = try await Clips(home: home)
        #expect(try await next.list() == [kept])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try await store.pictureCleanup?.value
        for url in [home.clips, home.notebook, folder] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attributes[.posixPermissions] as? Int == 0o700)
        }
    }

    @Test func clearReplacesTheFileAndKeepsIdsDistinct() async throws {
        let clips = try await Clips(home: home)
        let before = try FileManager.default.attributesOfItem(atPath: database.path)[.systemFileNumber] as? NSNumber
        let db = try Database(opening: database.path)
        try db.run("""
            WITH RECURSIVE series(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM series WHERE x < 1000)
            INSERT INTO clips(digest,kind,text,language,app,bundle_id,width,height,bytes,created_at,words)
            SELECT randomblob(32),'text','something long to index ' || x,'','','',0,0,30,1,'' FROM series
            """)
        db.close()
        try await clips.clear()
        let after = try FileManager.default.attributesOfItem(atPath: database.path)[.systemFileNumber] as? NSNumber
        #expect(before != after && before != nil)
        #expect(try await clips.list().isEmpty)
        #expect(try await clips.add(text: "Later").id > 1000)
        #expect(try home.clips.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func damageHasAnExpiryAndClearRemovesIt() async throws {
        try Pictures.prepare(home.clips)
        let bad = Data(repeating: 45, count: 4096)
        let prior = home.clips.appending(path: "damaged-\(UUID()).sqlite")
        try bad.write(to: prior)
        try bad.write(to: database)
        let clips = try await Clips(home: home)
        func saved() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: home.clips.path).filter { $0.hasPrefix("damaged-") } }
        #expect(try saved().count == 1)
        try await clips.prune(now: .now + days(8))
        #expect(try saved().isEmpty)
        try bad.write(to: prior)
        try await clips.clear()
        #expect(try saved().isEmpty)
    }

    @Test func repairOrDeleteAMissingPicture() async throws {
        let clips = try await Clips(home: home)
        let first = try await clips.add(kind: .image, picture: bytes)
        try FileManager.default.removeItem(at: folder.appending(path: try #require(first.file)))
        let second = try await clips.add(kind: .image, picture: bytes)
        #expect(try await clips.picture(second.id) == bytes)
        try FileManager.default.removeItem(at: folder.appending(path: try #require(second.file)))
        try await clips.delete(second.id)
        #expect(try await clips.list().isEmpty)
        #expect(try await !clips.undoDelete(second.id))
    }

    @Test func earlierClockAndSeveralPortionsOfPruning() async throws {
        let clips = try await Clips(home: home, limits: .init(count: 20))
        for i in 0..<20 { try await clips.add(text: "copy \(i)", now: thisSecond + days(365)) }
        let new = try await clips.add(text: "next", now: thisSecond)
        #expect(try await clips.list().first == new)
        try await clips.prune(.init(count: 1), now: thisSecond)
        #expect(try await clips.list() == [new])
    }

    @Test func newerClipboardAndOversizedCopiesAreLeftAlone() async throws {
        let clips = try await Clips(home: home)
        let entry = try await clips.add(text: "kept")
        await #expect(throws: CheckProblem.self) { try await clips.add(text: String(repeating: "a", count: Clips.textLimit + 1)) }
        await #expect(throws: CheckProblem.self) { try await clips.add(kind: .image, picture: self.bytes, width: Int.max, height: 2) }
        await #expect(throws: CheckProblem.self) { try await clips.add(kind: .image) }
        await #expect(throws: CheckProblem.self) { try await clips.add(text: "  ") }
        #expect(try await clips.list() == [entry])
        let db = try Database(opening: database.path)
        db.version = 3
        await #expect(throws: CheckProblem.self) { try await Clips(home: self.home) }
        #expect(db.version == 3)
        #expect(try db.first("SELECT text FROM clips") { $0.text(0) } == entry.text)
    }

    @Test func dailyBackupKnowsOnlyWhatWasKept() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let kept = try await clips.add(text: "savedforever")
        let pin = try await store.pin(kept, from: clips)
        let copy = try await clips.add(text: "onlyontheclipboard")
        let image = try await clips.add(kind: .image, picture: bytes, words: "picturewordsonly")
        try home.backUp()
        let backup = try #require(home.backupFiles().first)
        let contents = try Data(contentsOf: backup)
        #expect(contents.range(of: Data(kept.text.utf8)) != nil)
        #expect(contents.range(of: Data(copy.text.utf8)) == nil && contents.range(of: Data(image.words.utf8)) == nil)
        #expect(try await clips.clip(kept.id) == nil)
        try await store.unpin(pin, into: clips)
        #expect(try store.block(pin) == nil)
        #expect(try await clips.list().first?.text == kept.text)
    }

    @Test func aFailedMoveAlwaysLeavesTheSourceAndAFiledBlockStaysPut() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let chapter = try store.addChapter("C", to: store.addBook("B")), page = try store.addPage("P", to: chapter)
        let image = try await clips.add(kind: .image, app: "Camera", picture: bytes, width: 2, height: 1, words: "Label")
        await #expect(throws: CheckProblem.self) { try await store.file(image, from: clips, to: -1) }
        #expect(try await clips.picture(image.id) == bytes)
        let pin = try await store.pin(image, from: clips)
        #expect(try await store.picture(ofBlock: pin) == bytes)
        #expect(try await clips.list().isEmpty)
        await #expect(throws: CheckProblem.self) { try await store.pin(image, from: clips) }
        try await clips.prune(.init(pictureBytes: 1))
        await #expect(throws: CheckProblem.self) { try await store.unpin(pin, into: clips) }
        #expect(try await store.picture(ofBlock: pin) == bytes)
        try await clips.prune(.init())
        try await store.unpin(pin, into: clips)
        let again = try #require(try await clips.list().first)
        #expect(again.words == "Label" && again.app == "Camera")
        let filed = try await store.file(again, from: clips, to: page)
        try store.setBlockPinned(filed, true)
        try await store.unpin(filed, into: clips)
        #expect(try store.pins().isEmpty)
        #expect(try store.blocks(of: page).map(\.id) == [filed])
        #expect(try await clips.list().isEmpty)
        #expect(try await store.picture(ofBlock: filed) == bytes)
    }

    @Test func failureBetweenCommitsLeavesBothCopies() async throws {
        let store = try openStore(), clips = try await Clips(home: home)
        let clip = try await clips.add(kind: .image, picture: bytes)
        let other = try Database(opening: database.path)
        try other.execute("CREATE TRIGGER fail BEFORE DELETE ON clips BEGIN SELECT raise(ABORT, 'stop'); END")
        let id = try await store.pin(clip, from: clips)
        #expect(store.problem != nil)
        #expect(try await store.picture(ofBlock: id) == bytes)
        #expect(try await clips.picture(clip.id) == bytes)
        try other.execute("DROP TRIGGER fail")
        try store.db.execute("CREATE TRIGGER fail BEFORE DELETE ON blocks BEGIN SELECT raise(ABORT, 'stop'); END")
        await #expect(throws: DatabaseError.self) { try await store.unpin(id, into: clips) }
        let again = try #require(try await clips.list().first)
        #expect(try await clips.picture(again.id) == bytes)
        #expect(try await store.picture(ofBlock: id) == bytes)
    }
}
