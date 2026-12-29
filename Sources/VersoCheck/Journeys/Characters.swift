import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func drawSheets(in folder: URL, _ names: [String]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sheet = Sheets.draw(4, 2, count: 7, size: CGSize(width: 384, height: 192))
        for name in names { _ = try Sheets.save(sheet, folder.appending(path: "\(name).png")) }
    }

    /// Limit only this process, while there is no controller running.
    private static func outOfSpace(_ home: Home, gif: URL) async throws {
        let sheet = home.root.appending(path: "done.png")
        _ = try Sheets.save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 2048, height: 1024)), sheet)
        var old = rlimit()
        guard getrlimit(RLIMIT_FSIZE, &old) == 0 else { return expect(false, "read the file size limit") }
        let previous = signal(SIGXFSZ, SIG_IGN)
        defer { signal(SIGXFSZ, previous) }
        var small = rlimit(rlim_cur: 4000, rlim_max: old.rlim_max)
        guard setrlimit(RLIMIT_FSIZE, &small) == 0 else { return expect(false, "limit the file size") }
        defer { setrlimit(RLIMIT_FSIZE, &old) }
        for (url, pose) in [(sheet, Pose.done), (gif, .idle)] {
            let result = await Wardrobe.importPicture(url, pose: pose, into: home.icon, background: .keep)
            guard case .failure(.save) = result else { return expect(false, "a full disk gives a save error", "\(result)") }
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: home.icon.path)
        expect(left.isEmpty, "no partial pictures remain")
    }

    private static func changingPictures() async throws {
        let controller = try await makeController(demo: false), prefs = controller.prefs, home = controller.store.home
        defer { finish(controller) }
        prefs.panelSize = Preferences.smallestPanel
        prefs.wrapsUp = false
        let icon = controller.iconWindow.icon, gif = home.root.appending(path: "picture.gif")
        try Pictures.gif(at: gif)
        try await outOfSpace(home, gif: gif)
        let folder = home.root.appending(path: "Extras", directoryHint: .isDirectory)
        try drawSheets(in: folder, ["done", "news"])
        controller.start()
        icon.onFolder(folder)
        controller.wardrobe.usePose(.hello, gif)
        icon.onPicture(gif)
        expect(icon.showsTarget, "the ring stays during a folder drop")
        await eventually("the last picture is shown before the ring goes", seconds: 20) {
            !icon.showsTarget && prefs.iconFile != nil && !(icon.art is MascotLayer)
        }
        expect(prefs.poses["hello"] == nil && prefs.poses["done"] != nil && controller.notes.isEmpty, "only the last choice follows the folder, quietly")
        // Follow the actual import path, which prepares Retina pictures even on the smaller screen.
        let art = icon.art, width = (art.contents as! CGImage?)?.width ?? 0
        icon.viewDidChangeBackingProperties()
        expect(icon.art === art && art.contentsScale == 2 && Double(width) >= prefs.iconSize * 2 - 1, "a change of screen keeps the same sharp picture")
        let menu = icon.makeMenu().items.first { $0.title == "Character" }?.submenu
        guard let item = menu?.item(withTitle: Persona.restoreSpider) else { return expect(false, "the menu offers the spider") }
        _ = item.target?.perform(item.action)
        expect(prefs.iconFile == nil && icon.art is MascotLayer, "the menu restores the spider")
        icon.onPicture(gif)
        await eventually("the picture is back") { prefs.iconFile != nil && !icon.showsTarget }
        controller.showPanel(settings: true)
        guard let panel = controller.panel else { return expect(false, "Settings open") }
        let hands = Hands(window: panel)
        await eventually("the small panel opens") { panel.isOpen && !panel.isTravelling }
        expect(await hands.click(Persona.restoreSpider, role: "AXButton"), "Settings have a button for the spider")
        await eventually("Settings restore the spider with no second character") { prefs.iconFile == nil && icon.art is MascotLayer }
    }

    private static func choosingAfterADrop() async throws {
        let controller = try await makeController(demo: false)
        defer { finish(controller) }
        let prefs = controller.prefs, model = controller.model, home = controller.store.home
        let folder = home.characters.appending(path: "Robin"), drop = home.root.appending(path: "Robin")
        try drawSheets(in: folder, ["idle", "hello"])
        try drawSheets(in: drop, ["idle"])
        let first = Task { await model.findLocalCharacters(); return model.localGuests.first?.portrait }
        await model.findLocalCharacters()
        let portrait = await first.value
        expect(portrait != nil && portrait === model.localGuests.first?.portrait, "two looks share one portrait")
        controller.wardrobe.pick("Robin")
        await eventually("Robin moved in") { !model.isDressing && prefs.persona.name == "Robin" }
        try Data(#"{"carry":"suit"}"#.utf8).write(to: folder.appending(path: "character.json"))
        await model.findLocalCharacters()
        controller.wardrobe.useIcon(drop.appending(path: "idle.png"))
        controller.wardrobe.pick("Robin")
        await eventually("the picture and the choice have settled") { !model.isDressing && !controller.iconWindow.icon.showsTarget }
        expect(prefs.persona.importedAt == nil && prefs.persona.traits == nil, "a pending drop keeps its picture through a choice")

        controller.wardrobe.learnMoves(in: drop)
        await eventually("the dropped Robin moved in") { !model.isDressing }
        let mine = prefs.persona
        controller.wardrobe.pick("Robin")
        await eventually("the choice is finished") { !model.isDressing }
        expect(prefs.persona == mine && mine.files.allSatisfy { FileManager.default.fileExists(atPath: home.icon.appending(path: $0).path) },
               "choosing Robin keeps the dropped version and all its files")
    }

    /// Who the icon can be, and what belongs to whom.
    static func characters() async throws {
        try await changingPictures()
        try await choosingAfterADrop()
        let controller = try await makeController(demo: false), prefs = controller.prefs, model = controller.model, home = controller.store.home
        controller.prefs.usesBubble = true
        controller.prefs.wrapsUp = false
        let moves: [Pose] = [.hello, .done, .speaking, .strike, .news]
        try drawSheets(in: home.characters.appending(path: "Pip"), ["idle"] + moves.map(\.rawValue))
        try drawSheets(in: home.characters.appending(path: "Sky"), ["idle"])
        controller.start()
        func files() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: home.icon.path)) ?? []) }
        var waitingForUndo = Set<String>()
        func remove(_ name: String) {
            let before = prefs.persona(named: name)
            controller.wardrobe.forget(name)
            if let before, prefs.persona(named: name) == nil { waitingForUndo.formUnion(before.files) }
        }
        /// Every picture belongs to somebody or is still available through Undo.
        func isTidy() -> Bool {
            let owned = Set(prefs.personas.flatMap(\.files)), there = files()
            return owned.isSubset(of: there) && there.subtracting(owned).isSubset(of: waitingForUndo)
        }
        expect(prefs.personas.map(\.name) == [Persona.spider] && prefs.iconFile == nil && files().isEmpty, "it starts as a spider", "\(prefs.personas)")

        // Two characters on this Mac. Only one can move in at a time.
        await eventually("both are there to choose from") { model.localGuests.map(\.name) == ["Pip", "Sky"] }
        guard let pip = model.localGuests.first, let sky = model.localGuests.last else { return finish(controller) }
        model.actions.become(pip.name)
        expect(model.isDressing, "getting dressed takes a moment")
        expect(controller.iconWindow.icon.showsTarget, "the drop ring stays up during import")
        model.actions.become(sky.name)
        model.actions.become(pip.name)
        await eventually("Pip is there", seconds: 20) { prefs.persona.name == "Pip" && !model.isDressing }
        expect(prefs.personas.map(\.name) == ["Spider", "Pip"] && Set(prefs.poses.keys) == Set(moves.map(\.rawValue)) && prefs.iconFile != nil, "with all his moves, and nobody else pushed in", "\(prefs.personas.map(\.name)) \(prefs.poses.keys)")
        expect(isTidy() && model.localGuests.map(\.name) == ["Sky"], "every picture belongs to him and only Sky is still a guest")
        await eventually("he can be seen", seconds: 5) { controller.iconWindow.icon.stance.height > 20 }
        await eventually("he has come in") { !controller.iconWindow.isPerforming }
        await pause(250)
        expect(controller.notes.isEmpty && !controller.iconWindow.isPerforming, "coming in settles into idle, even with a hello animation")
        controller.wardrobe.perform([.done], else: nil)
        await eventually("and moves", seconds: 5) { controller.iconWindow.isPerforming }
        for pose in moves {
            let act = try? Act.load(home.icon.appending(path: prefs.poses[pose.rawValue] ?? ""), pose: pose, size: 76, scale: 2, takingOverFrom: controller.iconWindow.icon.stance)
            expect(act?.frames.durations.count == 7 && (pose.rounds.map { Double($0) * (act?.frames.length ?? 99) <= Pose.longest + 0.01 } ?? true) && abs((act?.stance.height ?? 0) - controller.iconWindow.icon.stance.height) < controller.iconWindow.icon.stance.height * 0.35, "“\(pose.title)” fits his size", "\(act?.stance.height ?? 0) \(controller.iconWindow.icon.stance.height)")
        }
        let pictures = files()

        // The originals can go away. The copy stays.
        try FileManager.default.removeItem(at: home.characters)
        await model.findLocalCharacters()
        model.actions.chooseSpider()
        expect(prefs.persona.name == Persona.spider && prefs.iconFile == nil && prefs.poses.isEmpty, "the spider has nothing of his")
        model.actions.become(pip.name)
        expect(prefs.persona.name == "Pip" && files() == pictures, "the second time he is there at once")

        // A folder of sheets, named after somebody
        let outside = FileManager.default.temporaryDirectory.appending(path: "verso-characters-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: outside) }
        func sheets(_ folder: String, _ names: [String]) throws -> URL {
            try drawSheets(in: outside.appending(path: folder, directoryHint: .isDirectory), names)
            return outside.appending(path: folder.components(separatedBy: "/")[0], directoryHint: .isDirectory)
        }
        controller.wardrobe.learnMoves(in: try sheets("Night Watch", ["idle", "Speaking", "done", "holiday"]))
        await eventually("somebody new is here", seconds: 15) { prefs.persona.name == "Night Watch" && !model.isDressing }
        expect(prefs.poses.keys.sorted() == ["done", "speaking"] && isTidy(), "with what is his, and nothing that nobody knows", "\(prefs.poses.keys.sorted())")
        expect(controller.notes.isEmpty, "a successful import needs no announcement")

        // New moves for somebody who is known
        controller.wardrobe.learnMoves(in: try sheets("again/night watch/sheets", ["news"]))
        await eventually("moves go to whom the folder is named after", seconds: 10) { prefs.persona(named: "Night Watch")?.poses["news"] != nil && !model.isDressing }
        expect(controller.notes.isEmpty, "adding moves is quiet too")
        controller.wardrobe.become("Pip")
        let extras = try sheets("downloads", ["idea"])
        try Data("broken".utf8).write(to: extras.appending(path: "news.png"))
        controller.wardrobe.learnMoves(in: extras)
        await eventually("(it has been read)", seconds: 10) { !model.isDressing }
        expect(prefs.persona.name == "Pip" && prefs.poses["idea"] != nil && prefs.persona(named: "Night Watch")?.poses["idea"] == nil && prefs.personas.count == 3 && isTidy(), "without a name that is known, to whoever is here", "\(prefs.personas.map(\.name))")

        let note = controller.notes.first?.text ?? ""
        expect(note.contains("news.png") && note.contains(IconProblem.unreadable.message), "the one missing move is named with its reason", note)
        controller.dismissAll()

        // A new character can start with just idle and whatever other pictures work.
        let finch = try sheets("Finch", ["idle", "done"])
        try Data("broken".utf8).write(to: finch.appending(path: "christmas-rest.png"))
        controller.wardrobe.learnMoves(in: finch)
        await eventually("the folder has been read", seconds: 15) { !model.isDressing }
        expect(prefs.persona.name == "Finch" && prefs.iconFile != nil && prefs.poses.keys.sorted() == ["done"] && isTidy(), "one broken picture leaves the other moves available")
        expect(Preferences(store: controller.store).persona == prefs.persona, "the choice survives a restart")
        let warning = controller.notes.first
        expect(controller.notes.count == 1 && warning?.text.contains("christmas-rest.png") == true && warning?.text.contains("hop") == true, "one note names the missing picture and says what takes its place")
        func checkSize(_ warning: SpeechNote) {
            // The bubble leaves 15 points on the left and 11 on the right.
            let font = NSFont.systemFont(ofSize: 12.5)
            let height = (warning.text as NSString).boundingRect(with: CGSize(width: 232, height: CGFloat.greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: font]).height
            expect(height <= CGFloat(warning.lineLimit) * NSLayoutManager().defaultLineHeight(for: font), "the whole message fits in the bubble", warning.text)
        }
        if let warning { checkSize(warning) }
        controller.dismissAll()
        controller.iconWindow.endPerformance()
        controller.wardrobe.perform([.done], else: nil)
        await eventually("the new character can move") { controller.iconWindow.isPerforming }
        let installed = prefs.personas, finchFiles = files()
        model.actions.removeAnimations()
        expect(prefs.poses.isEmpty && files() == finchFiles && model.toast?.undo != nil, "Remove all keeps every drawing until Undo expires")
        model.undo()
        expect(prefs.personas == installed && Preferences(store: controller.store).personas == installed, "Undo restores every animation")
        model.actions.forget("Finch")
        expect(prefs.persona(named: "Finch") == nil && files() == finchFiles && model.toast?.undo != nil, "the removed character can come back")
        model.undo()
        expect(prefs.personas == installed && prefs.persona.name == "Finch" && isTidy(), "Undo restores the character in the same place")
        controller.wardrobe.become("Pip")
        remove("Finch")

        try Data("broken".utf8).write(to: finch.appending(path: "idle.png"))
        controller.wardrobe.learnMoves(in: finch)
        await eventually("the bad idle has been read") { !model.isDressing }
        expect(prefs.persona(named: "Finch") == nil && prefs.persona.name == "Pip" && isTidy(), "without idle nobody moves in")
        if let warning = controller.notes.first { checkSize(warning) }
        expect(controller.notes.first?.text.contains("idle.png") == true && controller.notes.first?.text.contains(IconProblem.unreadable.message) == true, "the required picture and the reason come first")
        controller.dismissAll()

        // Several at once
        _ = try sheets("team/Ada", ["idle", "done"]); let team = try sheets("team/Grace/sheets", ["idle"])
        controller.wardrobe.learnMoves(in: team)
        await eventually("a folder of folders brings all of them", seconds: 15) { prefs.persona(named: "Ada") != nil && prefs.persona(named: "Grace") != nil && !model.isDressing }
        expect(prefs.persona(named: "Ada")?.poses.count == 1 && isTidy(), "each with their own")

        // A broken refresh, a new arrival and a missing idle share one message.
        let night = prefs.persona(named: "Night Watch")
        let group = try sheets("group/Night Watch", ["idle"])
        _ = try sheets("group/Finch", ["idle"])
        _ = try sheets("group/Sky", ["done"])
        let missing = ["Night Watch/christmas-rest.png", "Finch/bug.png", "Sky/idle.png"]
        for path in missing + ["Finch/trouble.png", "Finch/mail.png"] {
            try Data("broken".utf8).write(to: group.appending(path: path))
        }
        controller.wardrobe.learnMoves(in: group)
        await eventually("all three folders have been read", seconds: 15) { !model.isDressing }
        expect(prefs.persona(named: "Night Watch") == night && prefs.persona.name == "Finch" && prefs.persona(named: "Sky") == nil && isTidy(), "each character keeps its own result")
        let summary = controller.notes.first?.text ?? ""
        expect(controller.notes.count == 1 && controller.notes.first?.title == "5 pictures can’t be used" && ["Finch/bug.png", "Finch/mail.png", "Finch/trouble.png"].allSatisfy { summary.contains($0) } && summary.contains("and 2 more"), "one message names the pictures with their folders", summary)
        if let warning = controller.notes.first { checkSize(warning) }
        controller.dismissAll()
        remove("Finch")

        // Changing over while a picture is still being read
        controller.wardrobe.become("Ada")
        controller.wardrobe.usePose(.idea, outside.appending(path: "downloads/idea.png"))
        controller.wardrobe.become("Grace")
        await eventually("it goes to whom it was meant for", seconds: 10) { prefs.persona(named: "Ada")?.poses["idea"] != nil }
        expect(prefs.persona(named: "Grace")?.poses["idea"] == nil && isTidy(), "and not to who is here now")

        // Names
        prefs.change("Grace") { $0.name = "Hopper" }
        expect(prefs.persona.name == "Hopper" && prefs.persona(named: "hopper") != nil && prefs.persona(named: "Grace") == nil, "a new name")
        prefs.add(Persona(name: "HOPPER"))
        expect(prefs.personas.count == 5, "is there only once")

        // Leaving
        remove("Hopper")
        expect(prefs.persona(named: "Hopper") == nil && prefs.persona.name == Persona.spider && isTidy(), "whoever leaves takes everything along", "\(prefs.persona.name)")
        for name in ["Ada", "Night Watch", "Spider"] { remove(name) }
        expect(prefs.personas.map(\.name) == ["Pip"] && prefs.persona.name == "Pip" && isTidy(), "in any order", "\(prefs.personas.map(\.name))")
        remove("Pip")
        expect(prefs.personas.count == 1, "but somebody has to stay")

        // The menu, and the next start
        let menu = controller.iconWindow.icon.makeMenu(), names = menu.items.first { $0.title == "Character" }?.submenu?.items ?? []
        expect(names.map(\.title) == ["Pip", "Spider"] && names.first?.state == .on, "a right-click lists everybody", "\(names.map(\.title))")
        let again = Preferences(store: controller.store)
        expect(again.persona == prefs.persona && again.personas == prefs.personas, "the next start knows")

        // New folders appear without changing the current character.
        let packs = try sheets("packs/Robin/sheets", ["idle", "done", "held", "listening"])
        _ = try sheets("packs/Extra", ["news"])
        _ = try sheets("packs/Spider", ["idle"])
        _ = try sheets("packs/Bad", ["idle"])
        try Data("broken".utf8).write(to: packs.appending(path: "Bad/idle.png"))
        try FileManager.default.moveItem(at: packs, to: home.characters)
        await model.findLocalCharacters()
        let menuGuests = controller.iconWindow.icon.makeMenu().items.first { $0.title == "Character" }?.submenu?.items ?? []
        expect(model.localGuests.map(\.name) == ["Robin"] && menuGuests.map(\.title) == ["Pip", "Robin", "Spider"], "only local guests with a usable idle sheet appear")
        expect(prefs.persona == again.persona && isTidy(), "discovery leaves the current character alone")
        if let robin = model.localGuests.first {
            model.actions.become(robin.name)
            await eventually("the local guest brings its own moves", seconds: 15) { prefs.persona.name == "Robin" && prefs.poses["done"] != nil && !model.isDressing }
            expect(model.localGuests.isEmpty && isTidy(), "a chosen guest appears only once")

            // A preview lasts a moment, without having to pick up the icon or start the microphone.
            for pose in [Pose.held, .listening] {
                controller.iconWindow.endPerformance()
                model.actions.tryPose(pose)
                await eventually("\(pose.title) plays in Settings") { controller.iconWindow.isPerforming }
                expect(!controller.voice.isRecording && !controller.iconWindow.icon.isHeld, "a preview leaves the microphone and drag alone")
                await eventually("\(pose.title) preview ends by itself") { !controller.iconWindow.isPerforming }
            }

            // Finder preserves the date of a drawing made before the others.
            let robinFolder = home.characters.appending(path: "Robin/sheets")
            let previousDate = model.localCharacters.first?.changed
            try drawSheets(in: robinFolder, ["hello"])
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-86400)], ofItemAtPath: robinFolder.appending(path: "hello.png").path)
            await model.findLocalCharacters()
            expect(model.localCharacters.first?.changed == previousDate, "the latest date stayed the same")
            model.actions.become("Robin")
            await eventually("the new older sheet is taken over", seconds: 15) { !model.isDressing && prefs.poses["hello"] != nil }
            expect(Preferences(store: controller.store).persona.sheetFingerprint != nil, "the list of sheets survives a restart")

            // His folder gets a new picture
            let taken = prefs.persona, sheet = home.characters.appending(path: "Robin/sheets/done.png")
            model.actions.become("Bolder"); model.actions.become("Pip"); model.actions.become("Robin")
            expect(prefs.persona == taken && !model.isDressing, "coming back brings nothing new")
            // One unreadable move must not replace even the idle, or mark this revision as imported.
            let lastSheet = home.characters.appending(path: "Robin/sheets/listening.png")
            let original = try Data(contentsOf: lastSheet), changed = Date.now.addingTimeInterval(20)
            try Data("broken".utf8).write(to: lastSheet)
            try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: lastSheet.path)
            await model.findLocalCharacters()
            model.actions.become("Pip")
            model.actions.become("Robin")
            expect(prefs.persona == taken && model.isDressing, "the saved Robin is here before the refresh finishes")
            await eventually("a broken pack is refused") { !model.isDressing }
            expect(controller.notes.contains { $0.mood == .warn && $0.text.contains("listening.png") && $0.title == "Robin stays as before" }, "an unreadable move is still reported")
            expect(prefs.persona == taken && Preferences(store: controller.store).persona == taken && isTidy(), "no part of a broken pack is published")

            controller.dismissAll()
            model.actions.become("Pip")
            model.actions.become("Robin")
            expect(prefs.persona == taken && !model.isDressing && controller.notes.isEmpty, "a bad sheet is reported only once")

            // Repair it without changing the date, but fail the database commit after copying all the pictures.
            try original.write(to: lastSheet)
            try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: lastSheet.path)
            await model.findLocalCharacters()
            try controller.store.db.execute("""
                CREATE TRIGGER no_pictures BEFORE INSERT ON settings WHEN NEW.key = 'icon.personas'
                BEGIN SELECT RAISE(ABORT, 'disk full'); END
                """)
            model.actions.become("Robin")
            expect(model.isDressing, "a changed size is enough for another try")
            await eventually("a failed write leaves the previous version in place") { !model.isDressing }
            expect(controller.store.problem == nil && controller.notes.count == 1 && controller.notes.first?.title == "I couldn’t save Robin"
                   && controller.notes.first?.text == "Choose Robin again.", "a failed save says to choose the character again")
            controller.dismissAll()
            controller.wardrobe.learnMoves(in: robinFolder)
            await eventually("the dropped folder also fails to save") { !model.isDressing }
            expect(controller.notes.first?.title == "I couldn’t save Robin" && controller.notes.first?.text == "Please drop the folder again.", "a failed drop asks for the folder again")
            controller.dismissAll()
            controller.wardrobe.usePose(.done, nil)
            remove("Robin")
            expect(prefs.persona == taken && Preferences(store: controller.store).persona == taken && isTidy(), "failed refresh, clear and removal keep every file")
            try controller.store.db.execute("DROP TRIGGER no_pictures")
            controller.store.problem = nil
            model.actions.become("Robin")
            await eventually("choosing him again takes over the new pictures", seconds: 15) { prefs.persona.name == "Robin" && prefs.poses["done"] != nil && prefs.poses["done"] != taken.poses["done"] && !model.isDressing }
            expect(prefs.personas.filter { $0.name == "Robin" }.count == 1 && isTidy(), "in place of the old ones")
            let renewed = prefs.persona
            model.actions.become("Robin")
            await pause(100)
            expect(prefs.persona == renewed && !model.isDressing, "once is enough")
            // Clearing the slot immediately wins over the outstanding drop. A move-only import waits for the slot reads.
            controller.wardrobe.usePose(.done, sheet)
            controller.wardrobe.usePose(.done, nil)
            controller.wardrobe.learnMoves(in: extras)
            await eventually("the separate drop has finished") { !model.isDressing }
            await eventually("a late result never undoes a clear") { prefs.poses["idea"] != nil && prefs.poses["done"] == nil && isTidy() }
            remove("Robin")
            expect(model.localGuests.map(\.name) == ["Robin"] && isTidy() && FileManager.default.fileExists(atPath: home.characters.appending(path: "Robin/sheets/idle.png").path), "removing a copy leaves the default available")

            // Settings look again every time they open
            let robin = model.localCharacters.first?.portrait
            try FileManager.default.moveItem(at: try sheets("later/Wren", ["idle"]).appending(path: "Wren"), to: home.characters.appending(path: "Wren"))
            controller.showPanel(settings: true)
            await eventually("somebody added later is there once Settings open", seconds: 10) { model.localGuests.map(\.name) == ["Robin", "Wren"] }
            expect(robin != nil && model.localCharacters.first?.portrait === robin, "and nobody is cut out twice")
            controller.closePanel()
            let idle = home.characters.appending(path: "Robin/sheets/idle.png")
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: idle.path)
            await model.findLocalCharacters()
            expect(model.localGuests.count == 2 && model.localCharacters.first?.portrait !== robin, "unless there is a new picture")
            try FileManager.default.removeItem(at: home.characters)
            await model.findLocalCharacters()
            expect(model.localGuests.isEmpty, "and who is gone leaves the list")
        }

        await eventually("after Undo expires every remaining file has an owner", seconds: 10) {
            files() == Set(prefs.personas.flatMap(\.files))
        }

        // From an older version, with one picture and its animations
        let old = try Store(home: Home(root: outside.appending(path: "old", directoryHint: .isDirectory)))
        old.set("icon.file", "mine.png"); old.set("icon.poses", #"{"done":"done-1.png"}"#); old.set("icon.background", "circle"); old.set("icon.cartoon", "1")
        let moved = Preferences(store: old)
        expect(moved.persona == Persona(name: "Verso", file: "mine.png", poses: ["done": "done-1.png"], background: "circle", isCartoon: true) && moved.iconBackground == .circle && moved.isCartoon, "an older version’s picture moves in", "\(moved.persona)")
        moved.poses["idea"] = "idea-1.png"
        expect(Preferences(store: old).poses.count == 2, "and stays")
        finish(controller)
    }
}
