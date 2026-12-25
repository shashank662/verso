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

    private func broken(_ name: String) throws -> URL {
        let url = home.root.appending(path: name)
        try Data("broken".utf8).write(to: url)
        return url
    }

    private func snapshot() throws -> [String: Data] {
        var bytes: [String: Data] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: home.icon, includingPropertiesForKeys: nil) {
            bytes[file.lastPathComponent] = try Data(contentsOf: file)
        }
        for (key, value) in try store.db.query("SELECT key, value FROM settings", map: { ($0.text(0), $0.data(1)) }) {
            bytes["settings/\(key)"] = value
        }
        return bytes
    }

    @Test func aWholePackCommitsItsRevisionAndPicturesTogether() async throws {
        let speaking = try broken("speaking.png")
        let pack = Controller.SheetSet(name: "Blue", sheets: [.idle: source, .done: source, .speaking: speaking])
        let revision = Date.now
        let partial = await pictures.install(pack, for: "Blue", revision: revision)
        #expect(partial.refused == ["speaking.png"])
        #expect(partial.learned == [.done] && partial.arrived && partial.problem == .hops)
        #expect(prefs.persona.name == pack.name && Preferences(store: store).persona == prefs.persona)
        let blue = try #require(prefs.persona(named: "Blue"))
        #expect(blue.file != nil && blue.poses.keys.sorted() == ["done"] && blue.importedAt == nil)
        try checkFiles()

        try Data(contentsOf: source).write(to: speaking)
        let installed = await pictures.install(pack, for: "Blue", revision: revision)
        #expect(installed.learned == [.done, .speaking])
        #expect(prefs.persona(named: "Blue")?.importedAt == revision)
        try checkFiles()
    }

    @Test func aNewCharacterNeedsAUsableIdleEvenWithGoodMoves() async throws {
        let pack = Controller.SheetSet(name: "Blue", sheets: [.idle: try broken("idle.png"), .done: source, .bug: try broken("bug.png")])
        let before = try snapshot()
        let result = await pictures.install(pack, for: pack.name, revision: .now)
        #expect(result.refused == ["idle.png"] && result.learned.isEmpty)
        #expect(result.problem == .missingIdle(CheckProblem(IconProblem.unreadable.message)))
        #expect(prefs.persona(named: pack.name) == nil)
        #expect(try snapshot() == before)
        try checkFiles()
    }

    @Test(arguments: [true, false])
    func aBrokenRefreshLeavesEveryPictureAndSettingAlone(_ local: Bool) async throws {
        var pack = Controller.SheetSet(name: "Blue", sheets: [.idle: source, .done: source, .speaking: source])
        let revision = Date.now
        _ = await pictures.install(pack, for: pack.name, revision: revision)
        #expect(prefs.change(pack.name) { $0.isReversed = true })
        let before = try snapshot(), everyone = prefs.personas, selected = prefs.persona
        pack.sheets[.speaking] = try broken("speaking.png")
        pack.sheets[.done] = try restingSheet("done.png")
        let result = await pictures.install(pack, for: pack.name, revision: local ? revision.addingTimeInterval(2) : nil)
        #expect(result.refused == ["speaking.png"] && result.learned.isEmpty)
        #expect(result.problem == .unchanged && !result.arrived)
        #expect(prefs.personas == everyone && prefs.persona == selected)
        #expect(try snapshot() == before)
        try checkFiles()
    }

    @Test(arguments: [true, false])
    func aFailedSaveIsNotABadPicture(_ known: Bool) async throws {
        let pack = Controller.SheetSet(name: "Blue", sheets: [.idle: source, .speaking: source])
        if known { _ = await pictures.install(pack, for: pack.name, revision: .now) }
        let before = try snapshot(), everyone = prefs.personas, selected = prefs.persona
        store.problem = "An earlier problem."
        try store.db.execute("""
            CREATE TRIGGER no_choice BEFORE INSERT ON settings WHEN NEW.key = 'icon.persona' AND NEW.value = 'Blue'
            BEGIN SELECT RAISE(ABORT, 'disk full'); END
            """)
        let failed = await pictures.install(pack, for: pack.name, revision: .now)
        #expect(failed.problem == .save && !failed.arrived && failed.refused.isEmpty && failed.learned.isEmpty)
        #expect(store.problem == "An earlier problem.")
        #expect(prefs.personas == everyone && prefs.persona == selected)
        #expect(try snapshot() == before)
        try checkFiles()
    }

    @Test func cancellationLeavesNoPicturesOrSettings() async throws {
        let pack = Controller.SheetSet(name: "Blue", sheets: [.idle: source, .done: source])
        let before = try snapshot()
        let job = Task { await pictures.install(pack, for: pack.name, revision: .now) }
        job.cancel()
        let result = await job.value
        #expect(!result.arrived && result.learned.isEmpty)
        #expect(try snapshot() == before)
        try checkFiles()
    }
}
