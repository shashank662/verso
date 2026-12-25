import AppKit
import Observation
import SwiftUI

/// A set of colours for light and dark. Apart from Verso's own, these are published palettes, credited below.
struct Palette: Identifiable, Sendable, Equatable {
    enum ID: String, CaseIterable, Sendable { case character, verso, catppuccin, rosePine, tokyoNight, flexoki, kanagawa, everforest }

    /// One half of a palette, as published. `Tones` makes sure the text can be read.
    struct Side: Sendable, Equatable {
        var ground: UInt32, raised: UInt32, hover: UInt32
        var ink: UInt32, ink2: UInt32, ink3: UInt32
        var accent: UInt32, late: UInt32, good: UInt32, warn: UInt32
        /// For labels, in a fixed order.
        var hues: [UInt32]
    }

    let id: ID
    let title: String
    let note: String
    /// Who made it, and under which licence.
    let credit: String?
    let light: Side, dark: Side

    static func named(_ id: ID) -> Palette {
        if id == .character { return CharacterTheme.spider.palette }
        return all.first { $0.id == id } ?? all[0]
    }

    static let all: [Palette] = [
        Palette(id: .verso, title: "Verso", note: "Quiet greys with indigo and gold. Takes its accent from your own icon.", credit: nil,
                light: Side(ground: 0xF5F4F8, raised: 0xFFFFFF, hover: 0xECEAF1, ink: 0x1B1922, ink2: 0x5E5A6B, ink3: 0x716D80, accent: 0x5440CC, late: 0xC22F4A, good: 0x1B7A4B, warn: 0x965200,
                            hues: [0x5440CC, 0x0B6E99, 0x1B7A4B, 0x8A5A00, 0xB23A1E, 0xA62B6B, 0x3E6B00, 0x6B3FA0]),
                dark: Side(ground: 0x17161B, raised: 0x211F27, hover: 0x2C2A34, ink: 0xF3F1F7, ink2: 0xAFABBC, ink3: 0x918DA0, accent: 0xFFC44D, late: 0xFF8493, good: 0x63D49C, warn: 0xFFB95C,
                           hues: [0xB3A6FF, 0x7CCBEE, 0x7FDBAC, 0xF2C46D, 0xFFA48C, 0xFF9BCB, 0xB7DB7C, 0xD5AEFF])),
        Palette(id: .catppuccin, title: "Catppuccin", note: "Soft pastels on blue-grey. Latte by day, Mocha by night.", credit: "Catppuccin, MIT licence",
                light: Side(ground: 0xE6E9EF, raised: 0xEFF1F5, hover: 0xDCE0E8, ink: 0x4C4F69, ink2: 0x5C5F77, ink3: 0x6C6F85, accent: 0x8839EF, late: 0xD20F39, good: 0x40A02B, warn: 0xFE640B,
                            hues: [0x7287FD, 0x04A5E5, 0x179299, 0xDF8E1D, 0xFE640B, 0xEA76CB, 0x40A02B, 0x8839EF]),
                dark: Side(ground: 0x181825, raised: 0x1E1E2E, hover: 0x313244, ink: 0xCDD6F4, ink2: 0xA6ADC8, ink3: 0x7F849C, accent: 0xCBA6F7, late: 0xF38BA8, good: 0xA6E3A1, warn: 0xFAB387,
                           hues: [0xB4BEFE, 0x89DCEB, 0x94E2D5, 0xF9E2AF, 0xFAB387, 0xF5C2E7, 0xA6E3A1, 0xCBA6F7])),
        Palette(id: .rosePine, title: "Rosé Pine", note: "Muted rose and pine on deep violet. Dawn is warm paper.", credit: "Rosé Pine, MIT licence",
                light: Side(ground: 0xFAF4ED, raised: 0xFFFAF3, hover: 0xF2E9E1, ink: 0x464261, ink2: 0x797593, ink3: 0x9893A5, accent: 0xB4637A, late: 0xB4637A, good: 0x286983, warn: 0xEA9D34,
                            hues: [0x907AA9, 0x56949F, 0x286983, 0xEA9D34, 0xD7827E, 0xB4637A, 0x56949F, 0x907AA9]),
                dark: Side(ground: 0x191724, raised: 0x1F1D2E, hover: 0x26233A, ink: 0xE0DEF4, ink2: 0x908CAA, ink3: 0x6E6A86, accent: 0xEBBCBA, late: 0xEB6F92, good: 0x9CCFD8, warn: 0xF6C177,
                           hues: [0xC4A7E7, 0x9CCFD8, 0x31748F, 0xF6C177, 0xEBBCBA, 0xEB6F92, 0x9CCFD8, 0xC4A7E7])),
        Palette(id: .tokyoNight, title: "Tokyo Night", note: "Clear neon blues on midnight. Crisp and high in contrast.", credit: "Tokyo Night by Folke Lemaitre and enkia, Apache 2.0 licence",
                light: Side(ground: 0xD0D5E3, raised: 0xE1E2E7, hover: 0xC4C8DA, ink: 0x3760BF, ink2: 0x6172B0, ink3: 0x68709A, accent: 0x2E7DE9, late: 0xF52A65, good: 0x587539, warn: 0xB15C00,
                            hues: [0x7847BD, 0x007197, 0x118C74, 0x8C6C3E, 0xB15C00, 0xF52A65, 0x587539, 0x9854F1]),
                dark: Side(ground: 0x16161E, raised: 0x1A1B26, hover: 0x292E42, ink: 0xC0CAF5, ink2: 0xA9B1D6, ink3: 0x737AA2, accent: 0x7AA2F7, late: 0xF7768E, good: 0x9ECE6A, warn: 0xFF9E64,
                           hues: [0x9D7CD8, 0x7DCFFF, 0x1ABC9C, 0xE0AF68, 0xFF9E64, 0xF7768E, 0x9ECE6A, 0xBB9AF7])),
        Palette(id: .flexoki, title: "Flexoki", note: "Printing inks on warm paper. Made for reading and writing.", credit: "Flexoki by Steph Ango (stephango.com/flexoki), MIT licence",
                light: Side(ground: 0xF2F0E5, raised: 0xFFFCF0, hover: 0xE6E4D9, ink: 0x100F0F, ink2: 0x575653, ink3: 0x6F6E69, accent: 0x24837B, late: 0xAF3029, good: 0x66800B, warn: 0xBC5215,
                            hues: [0x5E409D, 0x205EA6, 0x24837B, 0xAD8301, 0xBC5215, 0xA02F6F, 0x66800B, 0xAF3029]),
                dark: Side(ground: 0x100F0F, raised: 0x1C1B1A, hover: 0x282726, ink: 0xCECDC3, ink2: 0x9F9D96, ink3: 0x878580, accent: 0x3AA99F, late: 0xD14D41, good: 0x879A39, warn: 0xDA702C,
                           hues: [0x8B7EC8, 0x4385BE, 0x3AA99F, 0xD0A215, 0xDA702C, 0xCE5D97, 0x879A39, 0xD14D41])),
        Palette(id: .kanagawa, title: "Kanagawa", note: "Ink, old paper and a streak of orange, after Japanese prints.", credit: "Kanagawa by Tommaso Laurenzi, MIT licence",
                light: Side(ground: 0xE5DDB0, raised: 0xF2ECBC, hover: 0xDCD5AC, ink: 0x43436C, ink2: 0x545464, ink3: 0x716E61, accent: 0xCC6D00, late: 0xC84053, good: 0x6F894E, warn: 0x77713F,
                            hues: [0x624C83, 0x4D699B, 0x597B75, 0x77713F, 0xCC6D00, 0xB35B79, 0x6F894E, 0x4E8CA2]),
                dark: Side(ground: 0x16161D, raised: 0x1F1F28, hover: 0x2A2A37, ink: 0xDCD7BA, ink2: 0xC8C093, ink3: 0x727169, accent: 0xFFA066, late: 0xE46876, good: 0x98BB6C, warn: 0xE6C384,
                           hues: [0x957FB8, 0x7FB4CA, 0x7AA89F, 0xE6C384, 0xFFA066, 0xD27E99, 0x98BB6C, 0x7E9CD8])),
        Palette(id: .everforest, title: "Everforest", note: "Low-glare greens and bark. Easy on the eyes for long days.", credit: "Everforest by Sainnhe Park, MIT licence",
                light: Side(ground: 0xF4F0D9, raised: 0xFDF6E3, hover: 0xE6E2CC, ink: 0x5C6A72, ink2: 0x5C6A72, ink3: 0x829181, accent: 0x8DA101, late: 0xF85552, good: 0x35A77C, warn: 0xF57D26,
                            hues: [0xDF69BA, 0x3A94C5, 0x35A77C, 0xDFA000, 0xF57D26, 0xDF69BA, 0x8DA101, 0x3A94C5]),
                dark: Side(ground: 0x232A2E, raised: 0x2D353B, hover: 0x3D484D, ink: 0xD3C6AA, ink2: 0x9DA9A0, ink3: 0x859289, accent: 0xA7C080, late: 0xE67E80, good: 0x83C092, warn: 0xE69875,
                           hues: [0xD699B6, 0x7FBBB3, 0x83C092, 0xDBBC7F, 0xE69875, 0xD699B6, 0xA7C080, 0x7FBBB3])),
    ]
}

/// Measures and repairs contrast.
///
/// Editor palettes keep comments faint on purpose. Verso uses the same greys for dates and counts in small type, so any
/// colour that falls short is moved towards black or white just far enough, keeping its hue.
enum Contrast {
    static func luminance(_ color: UInt32) -> Double {
        func linear(_ byte: UInt32) -> Double { let v = Double(byte & 0xff) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color >> 16) + 0.7152 * linear(color >> 8) + 0.0722 * linear(color)
    }

    /// 1 for identical colours, 21 for black on white. Small text needs 4.5.
    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 { UInt32((Double(a >> shift & 0xff) * (1 - amount) + Double(b >> shift & 0xff) * amount).rounded()) << shift }
        return channel(16) | channel(8) | channel(0)
    }

    /// The nearest colour that reads at `minimum` on every one of the backgrounds, and at `onGlass` on the worst that usually
    /// shows through the window. That happens over a pure white or black page only, so it may be a little lower.
    static func legible(_ color: UInt32, on backgrounds: [UInt32], minimum: Double = 4.5, glass: UInt32? = nil, onGlass: Double = 3.4) -> UInt32 {
        adjust(color, on: backgrounds) { candidate in
            backgrounds.allSatisfy { ratio(candidate, $0) >= minimum } && glass.map { ratio(candidate, $0) >= onGlass } ?? true
        }
    }

    /// For text on a light wash of its own colour, as labels are drawn. The wash moves along with the colour.
    static func legibleOnOwnTint(_ color: UInt32, on backgrounds: [UInt32], hover: UInt32? = nil) -> UInt32 {
        adjust(color, on: backgrounds) { candidate in
            backgrounds.allSatisfy { ratio(candidate, mix($0, candidate, labelTint)) >= 4.5 } && (hover.map { ratio(candidate, $0) >= 4.5 } ?? true)
        }
    }

    static let labelTint = 0.14

    private static func adjust(_ color: UInt32, on backgrounds: [UInt32], until isFine: (UInt32) -> Bool) -> UInt32 {
        let isLight = backgrounds.map(luminance).reduce(0, +) / Double(backgrounds.count) > 0.18
        for step in 0...50 {
            let candidate = mix(color, isLight ? 0x000000 : 0xFFFFFF, Double(step) / 50)
            if isFine(candidate) { return candidate }
        }
        return isLight ? 0x000000 : 0xFFFFFF
    }
}

/// A palette after its contrast has been checked: the colours that are really drawn.
///
/// They belong to the theme and to nothing else. Making a window more see-through changes what is behind the words, never the
/// words themselves.
struct Tones: Sendable {
    let light: Palette.Side, dark: Palette.Side

    /// Measured on macOS 27: what its glass makes of a white page in dark mode, and of a black one in light mode.
    static let glassOverWhite: UInt32 = 0xB9B9B9, glassOverBlack: UInt32 = 0x919191
    /// The glass that text is checked on: about as clear as macOS has it out of the box.
    static let usualOpacity = 0.72

    init(_ palette: Palette) {
        light = Self.checked(palette.light, glass: Contrast.mix(palette.light.ground, Self.glassOverBlack, 1 - Self.usualOpacity))
        dark = Self.checked(palette.dark, glass: Contrast.mix(palette.dark.ground, Self.glassOverWhite, 1 - Self.usualOpacity))
    }

    @MainActor private static var known: [Palette.ID: (palette: Palette, tones: Tones)] = [:]
    /// Only the last character stays here, even after hundreds of changes of picture.
    @MainActor static func of(_ palette: Palette) -> Tones {
        if let cached = known[palette.id], cached.palette == palette { return cached.tones }
        let tones = Tones(palette)
        known[palette.id] = (palette, tones)
        return tones
    }

    private static func checked(_ side: Palette.Side, glass: UInt32) -> Palette.Side {
        var side = side
        let surfaces = [side.ground, side.raised]
        // The greys carry most of the text and have no hue to lose, so they are also made to read on glass.
        // The main text has to hold up on a highlighted row as well.
        side.ink = Contrast.legible(side.ink, on: surfaces + [side.hover], minimum: 7, glass: glass, onGlass: 4.5)
        side.ink2 = Contrast.legible(side.ink2, on: surfaces + [side.hover], glass: glass, onGlass: 4.5)
        side.ink3 = Contrast.legible(side.ink3, on: surfaces + [side.hover], glass: glass)
        // The colours stay as close to the published ones as the theme's own background allows.
        side.accent = Contrast.legibleOnOwnTint(side.accent, on: surfaces, hover: side.hover)
        side.late = Contrast.legibleOnOwnTint(side.late, on: surfaces, hover: side.hover)
        side.good = Contrast.legibleOnOwnTint(side.good, on: surfaces, hover: side.hover)
        side.warn = Contrast.legibleOnOwnTint(side.warn, on: surfaces, hover: side.hover)
        side.hues = side.hues.map { Contrast.legibleOnOwnTint($0, on: surfaces + [side.hover]) }
        return side
    }
}

/// The colours of one side, ready to draw with.
struct Shades {
    let ground: Color, raised: Color, hover: Color, ink: Color, ink2: Color, ink3: Color, accent: Color, late: Color, good: Color, warn: Color
    let line: Color, hues: [Color]

    init(_ side: Palette.Side) {
        func plain(_ value: UInt32) -> Color { Color(.sRGB, red: Double(value >> 16 & 0xff) / 255, green: Double(value >> 8 & 0xff) / 255, blue: Double(value & 0xff) / 255) }
        (ground, raised, hover) = (plain(side.ground), plain(side.raised), plain(side.hover))
        (ink, ink2, ink3) = (plain(side.ink), plain(side.ink2), plain(side.ink3))
        (accent, late, good, warn) = (plain(side.accent), plain(side.late), plain(side.good), plain(side.warn))
        (line, hues) = (ink.opacity(0.13), side.hues.map(plain))
    }
}

/// The theme in use. Views that read a colour are redrawn when it changes.
///
/// Light and dark are decided here for all windows at once. Colours that decide it for themselves have to be worked out again
/// for every word on the screen, which was a noticeable part of opening a page.
@MainActor @Observable
final class Look {
    static let shared = Look()
    private(set) var tones = Tones.of(.named(.verso))
    private(set) var palette = Palette.named(.verso)
    private(set) var isDark = false
    private(set) var shades = Shades(Tones.of(.named(.verso)).light)
    /// How strongly the theme's colour covers the glass. 1 is solid.
    private(set) var opacity = 1.0
    var isSolid: Bool { opacity > 0.995 }

    func use(_ choice: Palette, opacity: Double) {
        if self.opacity != opacity { self.opacity = opacity }
        guard palette != choice else { return }
        palette = choice
        tones = Tones.of(palette)
        shades = Shades(side)
    }

    func use(isDark: Bool) {
        guard self.isDark != isDark else { return }
        self.isDark = isDark
        shades = Shades(side)
    }

    /// The half that is showing.
    var side: Palette.Side { isDark ? tones.dark : tones.light }
    var accent: Accent { Accent(light: Theme.hex(tones.light.accent), dark: Theme.hex(tones.dark.accent)) }
}
