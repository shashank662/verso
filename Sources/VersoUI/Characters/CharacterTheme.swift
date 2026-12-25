import Foundation

/// A pin can belong to somebody who’s still in the picker. Keep its colours over a restart
/// so the panel doesn't have to wait for a fresh scan of the folders.
struct CharacterTheme: Codable, Hashable, Identifiable {
    let name: String
    let colours: CharacterColours
    var id: String { name }
    static let spider = CharacterTheme(name: Persona.spider, colours: .quiet)

    var palette: Palette {
        Palette(id: .character, title: name, note: "Follow the figure or keep one character’s colours.", credit: nil,
                light: colours.side(dark: false), dark: colours.side(dark: true))
    }
}

extension AppModel {
    var characterThemes: [CharacterTheme] {
        prefs.personas.map(\.characterTheme) + localGuests.map { .init(name: $0.name, colours: $0.colours) }
    }

    var characterTheme: CharacterTheme {
        guard let pinned = prefs.pinned else { return prefs.persona.characterTheme }
        if let saved = prefs.persona(named: pinned.name) { return saved.characterTheme }
        return pinned
    }

    var palette: Palette { prefs.theme == .character ? characterPalette : .named(prefs.theme) }

    var characterPalette: Palette {
        let choice = characterTheme
        if let lastTheme, lastTheme.choice == choice { return lastTheme.palette }
        let palette = choice.palette
        lastTheme = (choice, palette)
        return palette
    }
}
