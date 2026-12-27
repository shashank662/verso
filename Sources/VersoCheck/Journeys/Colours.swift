import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static var characterExamples: [CharacterTheme] {
        let known = CharacterTraits.defaults.keys.sorted().compactMap { name -> CharacterTheme? in
            guard CharacterTraits.named(name)?.ground != nil else { return nil }
            return Persona(name: name).characterTheme
        }
        return known + [
            CharacterTheme(name: "Only red", colours: .init(ground: 0xFF0000, accent: 0xFF0000)),
            CharacterTheme(name: "Only grey", colours: .init(ground: 0x888888, accent: 0x888888)),
            CharacterTheme(name: "Neon", colours: .init(ground: 0xFF00FF, accent: 0x00FF00)),
            CharacterTheme(name: "Snow", colours: .init(ground: 0xFEFEFF, accent: 0xFFFFFE)),
            CharacterTheme(name: "Coal", colours: .init(ground: 0x010102, accent: 0x010101)),
        ]
    }

    static func characterPages() async throws {
        try await guestColours()
        let controller = try await makeController(), prefs = controller.prefs, model = controller.model
        defer { finish(controller) }
        let folder = ProcessInfo.processInfo.environment["VERSO_COLOURS"]
        let examples = characterExamples
        expect(examples.count == 5 || examples.count == 19, "five difficult pairs and any bundled pairs")
        prefs.opacity = 1
        prefs.motion = .never
        prefs.panelSize = Preferences.smallestPanel
        prefs.accentFromIcon = true
        controller.start()
        controller.engine.stop()
        controller.showPanel(.tasks)
        guard let panel = controller.panel else { return expect(false, "a panel") }
        await eventually("the panel has settled") { panel.isOpen && !panel.isTravelling }
        for (index, choice) in examples.enumerated() {
            let name = choice.name
            prefs.add(Persona(name: name, sample: choice.colours))
            controller.become(name)
            let palette = choice.palette, tones = Tones(palette)
            for dark in [true, false] {
                let mode = dark ? "dark" : "light", side = dark ? tones.dark : tones.light
                prefs.appearance = dark ? .dark : .light
                // The panel repaints on the next display pass, after the palette has changed.
                await eventually("the whole palette follows the figure") {
                    guard Look.shared.palette == palette, Look.shared.isDark == dark else { return false }
                    panel.displayIfNeeded()
                    guard let fill = panel.surface?.layer?.backgroundColor.flatMap({ NSColor(cgColor: $0) }) else { return false }
                    return Theme.rgb(fill) == side.ground
                }
                for tab in [AppModel.Tab.tasks, .watch] {
                    model.show(tab)
                    if tab == .watch { model.watchPage = .list }
                    await pause(folder == nil ? 50 : 160)
                    panel.displayIfNeeded()
                    guard let fill = panel.surface?.layer?.backgroundColor.flatMap({ NSColor(cgColor: $0) }) else { return expect(false, "a ground") }
                    let ground = Theme.rgb(fill), accent = Theme.rgb(dark ? model.accent.dark : model.accent.light)
                    expect(ground == side.ground && accent == side.accent && Look.shared.side == side, "page uses the selected pair", "\(name) \(mode) \(tab)")
                    for color in [Theme.ink, Theme.ink2, Theme.ink3, Theme.late, Theme.good, Theme.warn, model.accent.color, Theme.color(of: "work")] {
                        expect(Contrast.ratio(Theme.rgb(NSColor(color)), ground) >= 4.5, "the page reads on its actual ground", "\(name) \(mode) \(tab)")
                    }
                    if let folder, index < 13 { Shell2.shoot(panel, "\(folder)/\(tab.rawValue)-\(mode)-\(index).png") }
                }
            }
            if index == 12, let folder {
                controller.become(examples[9].name)
                prefs.appearance = .dark
                await colourCard(controller, in: panel, folder: folder)
            }
        }
        guard let choice = examples.first else { return }
        prefs.persona.sample = .init(ground: 0x344880, accent: 0x0033dd)
        await eventually("a different picture under the same name refreshes its theme") {
            Look.shared.palette == prefs.persona.characterTheme.palette && model.accent == Look.shared.accent
        }
        prefs.chooseColours(choice)
        controller.chooseSpider()
        await eventually("a pin stays while the figure changes") { Look.shared.palette == choice.palette && prefs.persona.name == Persona.spider }
        expect(model.renameCharacter(choice.name, "Renamed"), "rename the pinned character")
        await eventually("the pinned card keeps its original colours") { Look.shared.palette.title == "Renamed" && Look.shared.side == Tones(choice.palette).light }
        let before = model.palette
        controller.forget("Renamed")
        await eventually("removing the pin returns to the present figure") { prefs.pinned == nil && Look.shared.palette.title == Persona.spider }
        model.undo()
        expect(model.palette == before && Preferences(store: controller.store).pinned?.name == "Renamed", "Undo brings the colours back too")
        controller.forget("Renamed")
        prefs.add(Persona(name: "Renamed"))
        model.undo()
        expect(prefs.pinned?.name == "Renamed 2" && prefs.pinned?.colours == choice.colours, "the pin follows the restored character’s new name")
        controller.forget("Renamed 2")
        prefs.chooseColours(.spider)
        model.undo()
        expect(prefs.pinned == .spider, "Undo leaves a later colour choice alone")
        controller.forget(Persona.spider)
        prefs.chooseColours(nil)
        model.undo()
        expect(prefs.pinned == nil, "choosing to follow the figure also supersedes Undo")
    }
}

extension Drive {
    /// Draw the same popover content inside the hidden test window. Opening a system
    /// popover would put a real window in front of whoever is working on this Mac.
    private static func colourCard(_ controller: Controller, in panel: FloatingPanel, folder: String) async {
        let hands = Hands(window: panel), model = controller.model
        model.showsSettings = true
        await pause(300)
        guard let button = await hands.waitFor("Choose whose colours to use"), let list = hands.lists.first, let page = list.documentView,
              let host = panel.contentView else { return expect(false, "a colour menu on the first theme") }
        let rect = page.convert(panel.convertFromScreen(button.frame), from: nil)
        list.contentView.scroll(to: CGPoint(x: 0, y: max(0, rect.minY - 93)))
        list.reflectScrolledClipView(list.contentView)
        await pause(300)
        Shell2.shoot(panel, "\(folder)/settings.png")
        let menu = NSHostingView(rootView: ColourMenu(model: model) {}.clipShape(.rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line)))
        menu.setFrameSize(menu.fittingSize)
        menu.setFrameOrigin(CGPoint(x: host.bounds.width - menu.frame.width - 22, y: (host.bounds.height - menu.frame.height) / 2))
        host.addSubview(menu)
        defer { menu.removeFromSuperview() }
        await pause(200)
        Shell2.shoot(panel, "\(folder)/settings-menu.png")
    }
}

extension Drive {
    private static func guestColours() async throws {
        let controller = try await makeController(demo: false)
        defer { finish(controller) }
        let model = controller.model, prefs = controller.prefs
        let folder = controller.store.home.characters.appending(path: "Robin")
        try drawSheets(in: folder, ["idle"])
        controller.start()
        await model.findLocalCharacters()
        guard let choice = model.characterThemes.first(where: { $0.name == "Robin" }) else { return expect(false, "an unchosen folder has a theme") }
        let menu = ColourMenu(model: model) {}
        expect(menu.isSelected(nil), "the colours follow the figure at first")
        prefs.chooseTheme(.tokyoNight)
        expect(!menu.isSelected(nil), "another theme leaves the colour menu clear")
        prefs.chooseColours(choice)
        expect(menu.isSelected(choice), "the menu ticks the kept colours")
        prefs.chooseTheme(.tokyoNight)
        expect(!menu.isSelected(choice), "a saved pin stays unticked under another theme")
        prefs.chooseTheme(.character)
        await eventually("a guest lends its colours without moving in") { Look.shared.palette == choice.palette && prefs.personas.count == 1 }
        let idle = folder.appending(path: "idle.png"), whole = try Data(contentsOf: idle)
        try whole.prefix(whole.count / 2).write(to: idle)
        await model.findLocalCharacters()
        expect(prefs.pinned == choice && Preferences(store: controller.store).pinned == choice, "a half-written picture keeps the last colours")
        try whole.write(to: idle)
        try Data(##"{"colours":{"accent":"#00CC33"}}"##.utf8).write(to: folder.appending(path: "character.json"))
        await model.findLocalCharacters()
        await eventually("a revised guest updates the active pin") { prefs.pinned?.colours.accent == 0x00cc33 && model.palette == Look.shared.palette }
        try FileManager.default.removeItem(at: folder)
        await model.findLocalCharacters()
        await eventually("a departed guest gives the figure back its colours") { prefs.pinned == nil && Look.shared.palette == prefs.persona.characterTheme.palette }
    }
}
