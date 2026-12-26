import Foundation
import Testing
@testable import VersoCore

@MainActor final class ClipsTests: HomeTest {
    private var database: URL { home.clips.appending(path: "clips.sqlite") }
    private var folder: URL { home.clips.appending(path: "Pictures") }
    private let bytes = Data([20, 22, 24])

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

    @Test func deleteScrubsBytesAndOnlyTheLastDeletionCanComeBack() async throws {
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
        #expect(try await !clips.undoDelete(entry.id, now: thisSecond + 6))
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
        for url in [home.clips, folder] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attributes[.posixPermissions] as? Int == 0o700)
        }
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
        db.version = 2
        await #expect(throws: CheckProblem.self) { try await Clips(home: self.home) }
        #expect(db.version == 2)
        #expect(try db.first("SELECT text FROM clips") { $0.text(0) } == entry.text)
    }
}
