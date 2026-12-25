import CoreGraphics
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

extension CharacterImportTests {
    @Test func theCopyOutlivesTheLinkAndTheOriginal() async throws {
        let link = home.root.appending(path: "link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let name = try await Controller.importPicture(link, pose: .done, into: home.icon, background: .keep).get().file
        try FileManager.default.removeItem(at: source)
        _ = try IconLoader.load(home.icon.appending(path: name), size: 76, scale: 2, background: .keep)
    }

    @Test func foldersAndLargeFilesNeverReachTheDestination() async throws {
        let huge = home.root.appending(path: "huge.png")
        try Data().write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(IconLoader.maxFileBytes + 1))
        try handle.close()
        for file in [huge, home.root] {
            let result = await Controller.importPicture(file, pose: .idle, into: home.icon, background: .keep)
            guard case .failure(.picture(let problem)) = result else { Testing.Issue.record("Expected a picture error"); return }
            #expect(problem.message == (file == huge ? IconProblem.tooLarge.message : IconProblem.unreadable.message))
            try checkFiles()
        }
    }

    @Test func aPictureKeepsItsOrientation() throws {
        let stored = draw(600, 400, background: rgb(0x00FF00)) { $0.box(rgb(0xAA3322), 100, 170, 400, 60) }
        try encode([stored], as: "public.jpeg", quality: 1, orientation: 6).write(to: source)
        let made = try #require(try SpriteSheet.convert(source, into: home.icon, pose: .idle))
        let cut = try IconLoader.load(made, size: 100, scale: 1, background: .keep)
        #expect(cut.pointSize.height > cut.pointSize.width)
    }

    @Test func failedWritesLeaveNoPicture() async throws {
        for file in [source, try restingSheet("idle.png")] {
            let result = await Controller.importPicture(file, pose: .idle, into: source, background: .keep)
            guard case .failure(.save) = result else { Testing.Issue.record("Expected a save error"); return }
            try checkFiles()
        }
    }
}

extension CharacterImportTests {
    private func figures(on ground: Int?, missing: Int? = nil, patterned: Bool = false) throws -> URL {
        try png(draw(800, 400, background: ground.map { rgb($0) }) { pen in
            if patterned {
                for x in stride(from: 0, to: 800, by: 20) { pen.box(rgb(0x999999), Double(x), 0, 10, 400) }
            }
            for i in 0..<7 where i != missing {
                let x = Double(i % 4 * 200 + 100), y = Double(i / 4 * 200)
                pen.box(rgb(0x3366cc), x - 25, y + 80, 50, 96)
                pen.disc(rgb(0xffcc88), x, y + 64, 42)
                pen.box(rgb(0xc04040), x + 20, y + 90 + Double(i) * 6, 35, 14)
            }
        }).write(to: source)
        return source
    }

    @Test func transparentSheetsAreCutButSinglePicturesStayWhole() throws {
        #expect(try SpriteSheet.convert(source, into: home.icon, pose: .done) == nil)
        let file = try #require(try SpriteSheet.convert(figures(on: nil), into: home.icon, pose: .done))
        let move = try IconLoader.load(file, size: 76, scale: 2, background: .keep)
        #expect(move.images.count == 7)
    }

    @Test func badSheetsExplainWhyForBothKindsOfDrop() async throws {
        for (ground, gap, pattern) in [(0xffffff, nil as Int?, false), (0x999999, nil, false), (0xffffff, nil, true), (0x00ff00, 2, false)] {
            let file = try figures(on: ground, missing: gap, patterned: pattern)
            let reason = gap == nil ? "The background has to be plain green" : "Frame 3 is missing"
            let result = await Controller.importPicture(file, pose: .done, into: home.icon, background: .keep)
            guard case .failure(let problem) = result else { Testing.Issue.record("Accepted an unusable sheet"); return }
            #expect(problem.message.contains(reason))
            let set = Controller.SheetSet(name: "Robin", sheets: [.idle: file])
            let report = await pictures.install(set, for: set.name, revision: nil)
            #expect(report.problem == .missingIdle(CheckProblem(problem.message)))
            try checkFiles()
        }
    }

    /// One bit per pixel keeps a full camera picture cheap to make.
    private func largePicture(sheet: Bool) throws -> Data {
        let width = sheet ? 9_600 : 8_000, height = sheet ? 5_000 : 6_000, stride = width / 8
        var data = Data(repeating: 255, count: stride * height)
        let cells = sheet ? SpriteSheet.standard : SpriteSheet.Grid(columns: 1, rows: 1)
        for (x, y) in SpriteSheet.cells(stride, height, cells).prefix(7) {
            let row = Data(repeating: 0, count: x.count / 2)
            for line in y.dropFirst(y.count / 4).prefix(y.count / 2) {
                let start = line * stride + x.lowerBound + x.count / 4
                data.replaceSubrange(start..<start + row.count, with: row)
            }
        }
        let provider = try #require(CGDataProvider(data: data as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: stride,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                                         shouldInterpolate: false, intent: .defaultIntent))
        return try png(image)
    }

    @Test func a48MegapixelPhotoCanBeTheFigure() async throws {
        let data = try largePicture(sheet: false)
        try data.write(to: source)
        pictures.replace(.idle, with: source) { _ in }
        await pictures.finishPictures()
        let name = try #require(prefs.iconFile)
        #expect(try Data(contentsOf: home.icon.appending(path: name)) == data)
        try checkFiles()
    }

    @Test func tooManyPixelsAreRefusedBeforeCutting() async throws {
        for (picture, limit) in [(try largePicture(sheet: true), SpriteSheet.maxPixels),
                                 (hollowPNG(width: 14000, height: 14000), IconLoader.maxPixels)] {
            try picture.write(to: source)
            let result = await Controller.importPicture(source, pose: .done, into: home.icon, background: .keep)
            guard case .failure(let problem) = result else { Testing.Issue.record("Expected a size error"); return }
            #expect(problem.message.contains("\(limit / 1_000_000) megapixels"), "\(problem.message)")
            try checkFiles()
        }
    }
}

extension CharacterImportTests {
    @Test func cleanupNeedsACompleteListAndAnHour() async throws {
        let orphan = home.icon.appending(path: "done-0A1B2C3D.png")
        try Data([1]).write(to: orphan)
        pictures.replace(.idle, with: source) { _ in }
        await pictures.finishPictures()
        await pictures.tidy()
        #expect(FileManager.default.fileExists(atPath: orphan.path))
        let saved = store.setting("icon.personas")
        for invalid in ["[", "[]"] {
            store.set("icon.personas", invalid)
            await pictures.tidy(now: .now.addingTimeInterval(3700))
            #expect(FileManager.default.fileExists(atPath: orphan.path))
        }
        store.set("icon.personas", saved)
        await pictures.tidy(now: .now.addingTimeInterval(3700))
        try checkFiles()
    }
}

extension CharacterImportTests {
    @Test func aFolderKeepsItsChoicesThroughRenameAndRefresh() async throws {
        let folder = home.root.appending(path: "Finch", directoryHint: .isDirectory)
        let sheets = folder.appending(path: "sheets", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sheets, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: restingSheet("idle.png"), to: sheets.appending(path: "idle.png"))
        let file = folder.appending(path: "character.json")
        try Data(##"{"carry":"suit","colours":{"accent":"#02CCAA"}}"##.utf8).write(to: file)
        let first = try #require(LocalCharacter.inFolder(home.root).first)
        let result = await pictures.install(first.sheets, for: first.name, revision: first.changed, fingerprint: first.fingerprint)
        #expect(result.arrived && prefs.persona.traits?.accent == 0x02ccaa)
        try Data(#"{"farewell":"ring"}"#.utf8).write(to: file)
        let changed = try #require(LocalCharacter.inFolder(home.root, known: [first]).first)
        #expect(changed.needsImport(over: prefs.persona, in: home.icon))
        #expect(prefs.change(first.name) { $0.name = "Bird" })
        let saved = Preferences(store: store).persona
        #expect(saved.appearanceName == first.name && saved.traits?.carry == .suit)
        #expect(changed.sheets.traits?.farewell == .ring && changed.sheets.traits?.carry == nil)
    }
}

extension CharacterImportTests {
    @Test func aNewIdleReplacesTheSampleAndOldPicturesGetOne() async throws {
        pictures.replace(.idle, with: source) { _ in }
        await pictures.finishPictures()
        let first = try #require(prefs.persona.sample)
        #expect(first.accent == 0xff0102)
        try png(draw(60, 60, background: rgb(0x3066bb))).write(to: source)
        pictures.replace(.idle, with: source) { _ in }
        await pictures.finishPictures()
        let second = try #require(prefs.persona.sample)
        #expect(second.accent == 0x3066bb)
        prefs.persona.sample = nil
        await pictures.sampleOldPictures()
        #expect(Preferences(store: store).persona.sample == second)
        pictures.replace(.idle, with: nil) { _ in }
        #expect(prefs.persona.sample == nil)
    }
}

extension CharacterImportTests {
    @Test func cleanupLeavesUnfamiliarNamesAndUndoAlone() async throws {
        pictures.replace(.done, with: source) { _ in }
        await pictures.finishPictures()
        let held = try #require(prefs.poses["done"])
        prefs.poses = [:]
        pictures.keepForUndo([held])
        let mine = ["my drawing.psd", "idle-1234abcd.png", "hello-1234567.png", "done-12345678.png.bak",
                    "other-12345678.png", "done-12345678.rest.png", "idle-12345678.txt", "idle-12345678.PNG"]
        for name in mine { try Data([1]).write(to: home.icon.appending(path: name)) }
        await pictures.tidy(now: .now.addingTimeInterval(3700))
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: home.icon.path)) == Set(mine + [held]))
    }

    @Test func cleanupNeedsASavedListAndAllItsPictures() async throws {
        let name = try await Controller.importPicture(source, pose: .done, into: home.icon, background: .keep).get().file
        let url = home.icon.appending(path: name)
        let later = Date.now.addingTimeInterval(3700)
        await pictures.tidy(now: later)
        #expect(FileManager.default.fileExists(atPath: url.path))
        prefs.iconFile = "missing.png"
        await pictures.tidy(now: later)
        #expect(FileManager.default.fileExists(atPath: url.path))
        prefs.iconFile = nil
        await pictures.tidy(now: later)
        try checkFiles()
    }

    @Test(arguments: [true, false])
    func restoredListsProtectLaterPicturesEvenAfterAnotherStart(_ hasList: Bool) async throws {
        let home = Home(root: self.home.root.appending(path: "recovery", directoryHint: .isDirectory))
        let files = FileManager.default
        do {
            let original = try Store(home: home), prefs = Preferences(store: original)
            if hasList { #expect(prefs.add(Persona(name: "Pip"))) }
            try home.backUp(force: true)
            let imports = CharacterImports(prefs, in: home.icon)
            imports.replace(.idle, with: source) { _ in }
            imports.replace(.done, with: source) { _ in }
            await imports.finishPictures()
        }
        let before = try Set(files.contentsOfDirectory(atPath: home.icon.path))
        #expect(before.count == 2)
        for end in ["-wal", "-shm"] { try? files.removeItem(atPath: home.database.path + end) }
        try Data("not a database".utf8).write(to: home.database)
        do {
            let restored = try Store(home: home)
            #expect(restored.recoveryNote != nil)
            let prefs = Preferences(store: restored)
            #expect(prefs.add(Persona(name: "Finch")))
            // A crash may prevent even the first clean-up from running.
            if hasList { await CharacterImports(prefs, in: home.icon).tidy(now: .now.addingTimeInterval(3700)) }
            #expect(try Set(files.contentsOfDirectory(atPath: home.icon.path)) == before)
        }
        let again = try Store(home: home)
        #expect(again.recoveryNote == nil)
        let prefs = Preferences(store: again)
        #expect(prefs.persona(named: "Finch") != nil)
        await CharacterImports(prefs, in: home.icon).tidy(now: .now.addingTimeInterval(3700))
        #expect(try Set(files.contentsOfDirectory(atPath: home.icon.path)) == before)
    }
}

extension CharacterImportTests {
    @Test func aFailedSaveIsNamedEvenWithOtherBadPictures() throws {
        let failed = CharacterImports.Warning(name: "Sky", problem: .save, files: [])
        let bad = CharacterImports.Warning(name: "Pip", problem: .hops, files: ["done.png"])
        for warnings in [[failed], [failed, bad], [bad, failed]] {
            let note = try #require(CharacterImports.Warning.note(for: warnings))
            #expect(note.title.contains("Sky") && note.title.contains("save"))
            #expect(note.text.contains("drop the folder again"))
            if warnings.count > 1 { #expect(note.text.contains("Pip/done.png")) }
        }
    }
}

extension CharacterImportTests {
    @Test func aLateDrawingCannotReplaceTheNextChoice() async throws {
        let (finished, signal) = AsyncStream<Bool>.makeStream()
        let result = await Controller.stagePicture(into: home.icon, limit: .milliseconds(30)) { staging in
            let late = staging.appending(path: "late.png")
            try? Data([1]).write(to: late)
            do { try await Task.sleep(for: .seconds(10)) } catch {}
            signal.yield(Task.isCancelled)
            signal.finish()
            return .success((late.lastPathComponent, nil))
        }
        guard case .failure(.slow) = result else { Testing.Issue.record("A slow drawing was accepted"); return }
        pictures.replace(.idle, with: source) { _ in }
        await pictures.finishPictures()
        var next = finished.makeAsyncIterator()
        #expect(await next.next() == true)
        #expect(prefs.iconFile != nil)
        try checkFiles()
    }

    @Test func drawingsAreSavedAtRetinaSizeAsPictures() async throws {
        for (ext, data) in [("svg", svg), ("pdf", pdf { $0.box(rgb(0x7A4BE0), 20, 20, 160, 60) })] {
            let drawing = home.root.appending(path: "portrait.\(ext)")
            try data.write(to: drawing)
            let saved = try await Controller.importPicture(drawing, pose: .idle, into: home.icon, background: .keep).get()
            #expect(saved.file.hasSuffix(".png"))
            let copy = home.icon.appending(path: saved.file)
            let image = try #require(IconLoader.thumbnail(copy, side: 1024))
            #expect(image.width >= Int(Preferences.sizes.upperBound * 2))
            #expect(try IconLoader.read(copy).source != nil)
            let icon = try IconLoader.load(copy, size: Preferences.sizes.upperBound, scale: 2, background: .keep)
            #expect(Pixels(icon.images[0])[2, 60].a > 250)
        }
    }
}
