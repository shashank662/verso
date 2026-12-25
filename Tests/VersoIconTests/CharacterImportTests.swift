import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor
final class CharacterImportTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-import-\(UUID().uuidString)", directoryHint: .isDirectory))
    private let store: Store, prefs: Preferences, pictures: CharacterImports
    private let source: URL

    init() throws {
        store = try Store(home: home)
        prefs = Preferences(store: store)
        pictures = CharacterImports(prefs, in: home.icon)
        source = home.root.appending(path: "picture.png")
        try png(draw(60, 60) { $0.disc(rgb(0xff0102), 30, 30, 20) }).write(to: source)
    }

    deinit { try? FileManager.default.removeItem(at: home.root) }

    private func checkFiles() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: home.icon.path)
        #expect(Set(files) == Set(prefs.personas.flatMap(\.files)))
        #expect(Preferences(store: store).personas == prefs.personas)
    }

    @Test func cancelAndReplaceOnlyTheIntendedSlot() async throws {
        var shown: [Pose] = []
        let first = pictures.replace(.done, with: source) { _ in Testing.Issue.record("superseded result") }
        pictures.replace(.done, with: source) { _ in shown.append(.done) }
        let cleared = pictures.replace(.idea, with: source) { _ in Testing.Issue.record("cleared result") }
        pictures.replace(.idea, with: nil) { _ in }
        pictures.replace(.hello, with: source) { _ in shown.append(.hello) }
        await pictures.finishPictures()
        await first?.value
        await cleared?.value
        #expect(Set(shown) == [.done, .hello])
        #expect(Set(prefs.poses.keys) == ["done", "hello"])
        try checkFiles()
    }

    /// The first three drawings stand still so Verso can detect a resting sheet from its contents.
    private func restingSheet(_ filename: String) throws -> URL {
        let url = home.root.appending(path: filename)
        try png(draw(800, 400, background: rgb(0x00FF00)) { pen in
            for i in 0..<7 {
                let x = Double(i % 4 * 200 + 100), y = Double(i / 4 * 200)
                pen.box(rgb(0x3366cc), x - 25, y + 80, 50, 96)
                pen.disc(rgb(0xffcc88), x, y + 64, 42)
                pen.disc(rgb(0x231121), x - 12, y + 62, 5)
                pen.disc(rgb(0x231121), x + 12, y + 62, 5)
            }
        }).write(to: url)
        return url
    }

    @Test(arguments: ["christmas-rest.png", "christmas.png"])
    func festivalSlotsCanArriveTogether(_ filename: String) async throws {
        let sheet = try restingSheet(filename)
        pictures.replace(.christmas, with: source) { _ in }
        pictures.replace(.christmas, with: sheet) { _ in }
        await pictures.finishPictures()
        let rest = try #require(prefs.poses[Pose.christmas.restKey])
        #expect(rest.hasSuffix(Resting.mark))
        #expect(prefs.poses["christmas"] != nil)
        try checkFiles()

        pictures.replace(.christmas, with: sheet) { _ in Testing.Issue.record("cleared rest returned") }
        pictures.replace(.christmas, with: source) { _ in }
        pictures.replace(.christmas, with: nil, resting: true) { _ in }
        await pictures.finishPictures()
        #expect(Set(prefs.poses.keys) == ["christmas"])
        try checkFiles()

        pictures.replace(.christmas, with: sheet) { _ in }
        pictures.replace(.christmas, with: nil) { _ in }
        await pictures.finishPictures()
        #expect(Set(prefs.poses.keys) == [Pose.christmas.restKey])
        try checkFiles()
    }

    @Test func idleHasOnlyOneSlotEvenForRestingPictures() async throws {
        let sheet = try restingSheet("idle.png")
        pictures.replace(.idle, with: sheet) { _ in }
        await pictures.finishPictures()
        #expect(prefs.persona.fromSheet)
        pictures.replace(.idle, with: sheet) { _ in Testing.Issue.record("cleared idle returned") }
        pictures.replace(.idle, with: nil, resting: true) { _ in }
        await pictures.finishPictures()
        #expect(prefs.persona.files.isEmpty)
        try checkFiles()
    }

    @Test func aReusedNameDoesNotReceiveAnEarlierDrop() async throws {
        let name = prefs.persona.name
        let first = pictures.replace(.idle, with: source) { _ in Testing.Issue.record("wrong character") }
        #expect(prefs.change(name) { $0.name = "Other" })
        pictures.cancel(name)
        #expect(prefs.add(Persona(name: name)))
        await first?.value
        #expect(prefs.personas.flatMap(\.files).isEmpty)
        try checkFiles()
    }

    @Test func sharingAndFailedSavingPreserveOldPictures() async throws {
        pictures.replace(.done, with: source) { _ in }
        await pictures.finishPictures()
        let before = prefs.persona
        let shared = try #require(before.poses["done"])
        #expect(prefs.add(Persona(name: "Also", file: shared)))
        try store.db.execute("PRAGMA query_only = ON")
        pictures.replace(.done, with: source) { _ in Testing.Issue.record("reported a failed replacement as saved") }
        await pictures.finishPictures()
        #expect(prefs.persona == before)
        try checkFiles()
        try store.db.execute("PRAGMA query_only = OFF")
        pictures.replace(.done, with: nil) { _ in }
        #expect(prefs.poses.isEmpty)
        try checkFiles()
    }

    @Test func aWholePackCommitsItsRevisionAndPicturesTogether() async throws {
        let broken = home.root.appending(path: "speaking.png")
        try Data("broken".utf8).write(to: broken)
        let pack = Controller.SheetSet(name: "Blue", sheets: [.idle: source, .speaking: broken])
        let revision = Date.now
        let refused = await pictures.install(pack, for: "Blue", revision: revision)
        #expect(refused.refused == ["speaking.png"])
        #expect(prefs.persona(named: "Blue") == nil)
        try checkFiles()
        try Data(contentsOf: source).write(to: broken)
        let installed = await pictures.install(pack, for: "Blue", revision: revision)
        #expect(installed.learned == [.speaking])
        let before = try #require(prefs.persona(named: "Blue"))
        #expect(before.importedAt == revision)
        try store.db.execute("PRAGMA query_only = ON")
        let failed = await pictures.install(pack, for: "Blue", revision: revision.addingTimeInterval(2))
        #expect(!failed.refused.isEmpty)
        #expect(prefs.persona(named: "Blue") == before)
        try checkFiles()
    }
}
