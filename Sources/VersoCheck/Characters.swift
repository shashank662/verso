import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func drawSheets(in folder: URL, _ names: [String]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sheet = Sheets.draw(4, 2, count: 7, size: CGSize(width: 384, height: 192))
        for name in names { _ = try Sheets.save(sheet, folder.appending(path: "\(name).png")) }
    }

    /// Who the icon can be, and what belongs to whom.
    static func characters() async throws {
        let controller = try await makeController(demo: false), prefs = controller.prefs, model = controller.model, home = controller.store.home
        controller.prefs.usesBubble = true
        controller.prefs.wrapsUp = false
        let moves: [Pose] = [.hello, .done, .speaking, .strike, .news]
        try drawSheets(in: home.characters.appending(path: "Pip"), ["idle"] + moves.map(\.rawValue))
        try drawSheets(in: home.characters.appending(path: "Sky"), ["idle"])
        controller.start()
        func files() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: home.icon.path)) ?? []) }
        /// Every picture belongs to somebody, and everything somebody has is there.
        func isTidy() -> Bool { Set(prefs.personas.flatMap(\.files)) == files() }
        expect(prefs.personas.map(\.name) == [Persona.spider] && prefs.iconFile == nil && files().isEmpty, "it starts as a spider", "\(prefs.personas)")

        // Two characters on this Mac. Only one can move in at a time.
        await eventually("both are there to choose from") { model.localGuests.map(\.name) == ["Pip", "Sky"] }
        guard let pip = model.localGuests.first, let sky = model.localGuests.last else { return finish(controller) }
        model.become(pip.name)
        expect(model.isDressing, "getting dressed takes a moment")
        model.become(sky.name)
        await eventually("Pip is there", seconds: 20) { prefs.persona.name == "Pip" && !model.isDressing }
        expect(prefs.personas.map(\.name) == ["Spider", "Pip"] && Set(prefs.poses.keys) == Set(moves.map(\.rawValue)) && prefs.iconFile != nil, "with all his moves, and nobody else pushed in", "\(prefs.personas.map(\.name)) \(prefs.poses.keys)")
        expect(isTidy() && model.localGuests.map(\.name) == ["Sky"], "every picture belongs to him and only Sky is still a guest")
        await eventually("he can be seen", seconds: 5) { controller.iconWindow.icon.stance.height > 20 }
        controller.perform([.done], else: nil)
        await eventually("and moves", seconds: 5) { controller.iconWindow.isPerforming }
        for pose in moves {
            let act = try? Act.load(home.icon.appending(path: prefs.poses[pose.rawValue] ?? ""), pose: pose, size: 76, scale: 2, takingOverFrom: controller.iconWindow.icon.stance)
            expect(act?.frames.durations.count == 7 && (pose.rounds.map { Double($0) * (act?.frames.length ?? 99) <= Pose.longest + 0.01 } ?? true) && abs((act?.stance.height ?? 0) - controller.iconWindow.icon.stance.height) < controller.iconWindow.icon.stance.height * 0.35, "“\(pose.title)” fits his size", "\(act?.stance.height ?? 0) \(controller.iconWindow.icon.stance.height)")
        }
        let pictures = files()

        // The originals can go away. The copy stays.
        try FileManager.default.removeItem(at: home.characters)
        await model.findLocalCharacters()
        model.chooseSpider()
        expect(prefs.persona.name == Persona.spider && prefs.iconFile == nil && prefs.poses.isEmpty, "the spider has nothing of his")
        model.become(pip.name)
        expect(prefs.persona.name == "Pip" && files() == pictures, "the second time he is there at once")

        // A folder of sheets, named after somebody
        let outside = FileManager.default.temporaryDirectory.appending(path: "verso-characters-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: outside) }
        func sheets(_ folder: String, _ names: [String]) throws -> URL {
            try drawSheets(in: outside.appending(path: folder, directoryHint: .isDirectory), names)
            return outside.appending(path: folder.components(separatedBy: "/")[0], directoryHint: .isDirectory)
        }
        controller.learnMoves(in: try sheets("Night Watch", ["idle", "Speaking", "done", "holiday"]))
        await eventually("somebody new is here", seconds: 15) { prefs.persona.name == "Night Watch" && !model.isDressing }
        expect(prefs.poses.keys.sorted() == ["done", "speaking"] && isTidy(), "with what is his, and nothing that nobody knows", "\(prefs.poses.keys.sorted())")
        expect(controller.notes.contains { $0.title == "Night Watch is here" }, "and says so", "\(controller.notes.map(\.title))")

        // New moves for somebody who is known
        controller.learnMoves(in: try sheets("again/night watch/sheets", ["news"]))
        await eventually("moves go to whom the folder is named after", seconds: 10) { prefs.persona(named: "Night Watch")?.poses["news"] != nil && !model.isDressing }
        controller.become("Pip")
        controller.learnMoves(in: try sheets("downloads", ["idea"]))
        await eventually("(it has been read)", seconds: 10) { !model.isDressing }
        expect(prefs.persona.name == "Pip" && prefs.poses["idea"] != nil && prefs.persona(named: "Night Watch")?.poses["idea"] == nil && prefs.personas.count == 3 && isTidy(), "without a name that is known, to whoever is here", "\(prefs.personas.map(\.name))")

        // Several at once
        _ = try sheets("team/Ada", ["idle", "done"]); let team = try sheets("team/Grace/sheets", ["idle"])
        controller.learnMoves(in: team)
        await eventually("a folder of folders brings all of them", seconds: 15) { prefs.persona(named: "Ada") != nil && prefs.persona(named: "Grace") != nil && !model.isDressing }
        expect(prefs.persona(named: "Ada")?.poses.count == 1 && isTidy(), "each with their own")

        // Changing over while a picture is still being read
        controller.become("Ada")
        controller.usePose(.idea, outside.appending(path: "downloads/idea.png"))
        controller.become("Grace")
        await eventually("it goes to whom it was meant for", seconds: 10) { prefs.persona(named: "Ada")?.poses["idea"] != nil }
        expect(prefs.persona(named: "Grace")?.poses["idea"] == nil && isTidy(), "and not to who is here now")

        // Names
        prefs.change("Grace") { $0.name = "Hopper" }
        expect(prefs.persona.name == "Hopper" && prefs.persona(named: "hopper") != nil && prefs.persona(named: "Grace") == nil, "a new name")
        prefs.add(Persona(name: "HOPPER"))
        expect(prefs.personas.count == 5, "is there only once")

        // Leaving
        controller.forget("Hopper")
        expect(prefs.persona(named: "Hopper") == nil && prefs.persona.name == Persona.spider && isTidy(), "whoever leaves takes everything along", "\(prefs.persona.name)")
        for name in ["Ada", "Night Watch", "Spider"] { controller.forget(name) }
        expect(prefs.personas.map(\.name) == ["Pip"] && prefs.persona.name == "Pip" && isTidy(), "in any order", "\(prefs.personas.map(\.name))")
        controller.forget("Pip")
        expect(prefs.personas.count == 1, "but somebody has to stay")

        // The menu, and the next start
        let menu = controller.iconWindow.icon.makeMenu(), names = menu.items.first { $0.title == "Character" }?.submenu?.items ?? []
        expect(names.map(\.title) == ["Pip", "Spider"] && names.first?.state == .on, "a right-click lists everybody", "\(names.map(\.title))")
        let again = Preferences(store: controller.store)
        expect(again.persona == prefs.persona && again.personas == prefs.personas, "the next start knows")

        // New folders appear without changing the current character.
        let packs = try sheets("packs/Robin/sheets", ["idle", "done"])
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
            model.become(robin.name)
            await eventually("the local guest brings its own moves", seconds: 15) { prefs.persona.name == "Robin" && prefs.poses["done"] != nil && !model.isDressing }
            expect(model.localGuests.isEmpty && isTidy(), "a chosen guest appears only once")

            // His folder gets a new picture
            let taken = prefs.persona, sheet = home.characters.appending(path: "Robin/sheets/done.png")
            model.become("Bolder"); model.become("Pip"); model.become("Robin")
            expect(prefs.persona == taken && !model.isDressing, "coming back brings nothing new")
            try FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: sheet.path)
            await model.findLocalCharacters()
            model.become("Robin")
            await eventually("choosing him again takes over the new pictures", seconds: 15) { prefs.persona.name == "Robin" && prefs.poses["done"] != nil && prefs.poses["done"] != taken.poses["done"] && !model.isDressing }
            expect(prefs.personas.filter { $0.name == "Robin" }.count == 1 && isTidy(), "in place of the old ones")
            let renewed = prefs.persona
            model.become("Robin")
            await pause(100)
            expect(prefs.persona == renewed && !model.isDressing, "once is enough")
            controller.forget("Robin")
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
