import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor
struct PersonaSaveTests {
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
