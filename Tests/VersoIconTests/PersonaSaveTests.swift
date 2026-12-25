import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor
struct PersonaSaveTests {
    @Test func unknownTraitsLeaveTheCharacterAndItsPicturesAlone() throws {
        try inFolder { folder in
            let store = try Store(home: Home(root: folder))
            let text = #"[{"name":"Pip","file":"bird.png","poses":{},"isCartoon":false,"background":"keep","traits":{"carry":"glide","farewell":"snow","accent":123}}]"#
            store.set("icon.personas", text)
            let prefs = Preferences(store: store)
            #expect(prefs.persona.file == "bird.png")
            #expect(prefs.persona.traits?.accent == 123)
            #expect(prefs.persona.traits?.carry == nil && prefs.persona.traits?.farewell == nil)
        }
    }

    @Test func aDamagedEntryKeepsItsNeighboursAndTheOriginalText() throws {
        try inFolder { folder in
            let store = try Store(home: Home(root: folder))
            let birds = [Persona(name: "Pip"), Persona(name: "Finch", file: "bird.png"), Persona(name: "Sky")]
            let text = String(decoding: try JSONEncoder().encode(birds), as: UTF8.self).replacingOccurrences(of: #""Finch""#, with: "7")
            store.set("icon.personas", text)
            store.set("icon.persona", "Sky")
            store.set("icon.leaving", #"["bird.png"]"#)
            let prefs = Preferences(store: store)
            #expect(prefs.personas.map(\.name) == ["Pip", "Sky"])
            #expect(prefs.persona.name == "Sky")
            #expect(prefs.leavingPictures.isEmpty)
            try store.db.execute("PRAGMA query_only = ON")
            #expect(!prefs.add(Persona(name: "Robin")))
            #expect(store.setting("icon.personas") == text)
            try store.db.execute("PRAGMA query_only = OFF")
            #expect(prefs.add(Persona(name: "Robin")))
            #expect(Preferences(store: store).personas.map(\.name) == ["Pip", "Sky", "Robin"])
            #expect(store.setting("icon.personas.damaged") == text)
            #expect(Preferences(store: store).leavingPictures.isEmpty)
        }
    }

    @Test func failedSelectionRollsBackTheWholeChange() throws {
        try inFolder { folder in
            let store = try Store(home: Home(root: folder)), prefs = Preferences(store: store)
            let blue = Persona(name: "Blue", file: "blue.png", poses: ["done": "done.png"])
            try #require(prefs.add(blue))
            try #require(prefs.become(blue.name))
            let before = prefs.personas
            // Fail the second write, after the list of pictures has already changed.
            try store.db.execute("""
                CREATE TRIGGER full BEFORE INSERT ON settings WHEN NEW.key = 'icon.persona'
                BEGIN SELECT RAISE(ABORT, 'disk full'); END
                """)
            #expect(!prefs.change(blue.name) { $0.name = "Renamed"; $0.file = "new.png" })
            #expect(!prefs.forget(blue.name))
            #expect(!prefs.become(Persona.spider))
            #expect(!prefs.add(Persona(name: "Red")))
            #expect(store.problem != nil)
            for saved in [prefs, Preferences(store: store)] {
                #expect(saved.personas == before)
                #expect(saved.personaName == blue.name)
                #expect(saved.persona == blue)
            }
            try store.db.execute("DROP TRIGGER full")
            #expect(prefs.change(blue.name) { $0.name = "Renamed" })
            #expect(Preferences(store: store).persona.name == "Renamed")
            #expect(prefs.forget("Renamed"))
            #expect(Preferences(store: store).persona.name == Persona.spider)
        }
    }

    @Test func preservesTheOldPictureAndRejectsMissingCharacters() throws {
        try inFolder { folder in
            let store = try Store(home: Home(root: folder))
            store.set("icon.file", "usual.png")
            store.set("icon.poses", #"{"done":"done.png"}"#)
            let prefs = Preferences(store: store)
            let old = Persona(name: "Verso", file: "usual.png", poses: ["done": "done.png"])
            #expect(prefs.persona == old)
            #expect(!prefs.forget(old.name))
            #expect(!prefs.change("Missing") { $0.name = "Red" })
            #expect(!prefs.become("Missing"))
            #expect(!prefs.add(Persona(name: "verso")))
            #expect(prefs.add(Persona(name: "Blue")))
            #expect(!prefs.forget("Missing"))
            #expect(!prefs.change("Blue") { $0.name = "VERSO" })
            #expect(Preferences(store: store).persona == old)
            try store.db.execute("PRAGMA query_only = ON")
            #expect(prefs.change(old.name) { $0.file = old.file })
            #expect(prefs.become(old.name))
            #expect(store.problem == nil)
        }
    }
}

extension PersonaSaveTests {
    @Test func undoSavesTheCharacterAndItsColoursTogether() throws {
        try inFolder { folder in
            let store = try Store(home: Home(root: folder)), prefs = Preferences(store: store)
            let blue = Persona(name: "Blue", sample: .init(ground: 0x112233, accent: 0x3366cc))
            try store.db.execute("""
                CREATE TRIGGER full BEFORE INSERT ON settings WHEN NEW.key = 'look.character'
                BEGIN SELECT RAISE(ABORT, 'disk full'); END
                """)
            #expect(!prefs.restore(blue, at: 1, select: true, pin: true))
            for saved in [prefs, Preferences(store: store)] {
                #expect(saved.persona(named: blue.name) == nil && saved.pinned == nil)
                #expect(saved.persona.name == Persona.spider)
            }
        }
    }

    @Test func existingThemesSurviveAndPinsFollowTheRightCharacter() throws {
        try inFolder { folder in
            let store = try Store(home: Home(root: folder)), prefs = Preferences(store: store)
            #expect(prefs.theme == .character)
            for id in Palette.ID.allCases {
                prefs.chooseTheme(id)
                #expect(Preferences(store: store).theme == id)
            }
            store.set("look.theme", "future")
            #expect(Preferences(store: store).theme == .tokyoNight)
            let name = try #require(CharacterTraits.defaults.keys.first { CharacterTraits.named($0)?.carry == .suit })
            let first = Persona(name: name)
            try #require(prefs.add(first))
            prefs.chooseColours(first.characterTheme)
            #expect(prefs.theme == .character && prefs.persona.name == Persona.spider)
            try #require(prefs.change(name) { $0.name = "Finch" })
            let renamed = Preferences(store: store)
            #expect(renamed.pinned?.name == "Finch" && renamed.pinned?.colours == first.colours)
            #expect(renamed.persona(named: "Finch")?.colours == first.colours)
            try store.db.execute("PRAGMA query_only = ON")
            prefs.chooseColours(nil)
            prefs.chooseTheme(.flexoki)
            #expect(!prefs.forget("Finch"))
            #expect(prefs.pinned == renamed.pinned && prefs.theme == .character && store.problem != nil)
            try store.db.execute("PRAGMA query_only = OFF")
            #expect(prefs.forget("Finch"))
            #expect(Preferences(store: store).pinned == nil)
        }
    }
}
