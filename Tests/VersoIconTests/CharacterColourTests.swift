import Foundation
import Testing
@testable import VersoUI

struct CharacterColourTests {
    @Test func privateDefaultsAreOptionalAndTakePriority() throws {
        try inFolder { folder in
            let shared = #"{"Finch":{"farewell":"web"},"Robin":{"carry":"swing"}}"#
            try Data(shared.utf8).write(to: folder.appending(path: "Characters.json"))
            #expect(CharacterTraits.defaults(in: folder)["Robin"]?.carry == .swing)
            let extra = folder.appending(path: "Characters.private.json")
            try Data(#"{"Robin":{"carry":"suit"}}"#.utf8).write(to: extra)
            let both = CharacterTraits.defaults(in: folder)
            #expect(both["Robin"]?.carry == .suit && both["Finch"]?.farewell == .web)
            try Data(repeating: 0, count: 65_537).write(to: extra)
            #expect(CharacterTraits.defaults(in: folder)["Robin"]?.carry == .swing)
        }
    }

    @Test func onlyRecognisedFieldsSurvive() throws {
        try inFolder { folder in
            let url = folder.appending(path: "character.json")
            func read(_ json: String) throws -> CharacterTraits? {
                try Data(json.utf8).write(to: url)
                return CharacterTraits.read(in: folder)
            }
            let traits = try #require(try read(##"{"carry":"suit","farewell":"leaf","colours":{"ground":"#aB05B2","accent":"#12345Z"}}"##))
            #expect(traits.ground == 0xab05b2 && traits.accent == nil)
            #expect(CarryStyle(character: "Custom", traits: traits) == .powered)
            #expect(Farewell(character: "Spider", traits: traits) == .leaves)
            for bad in ["[]", "{", ##"{"colours":{"ground":"#-12345","accent":"123456"}}"##,
                        ##"{"farewell":[],"carry":"still","colours":{"ground":42}}"##,
                        #"{"carry":"suit"}"# + String(repeating: " ", count: 4096)] {
                #expect(try read(bad) == nil)
            }
            try FileManager.default.removeItem(at: url)
            let real = folder.appending(path: "elsewhere")
            try Data(#"{"carry":"suit"}"#.utf8).write(to: real)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: real)
            #expect(CharacterTraits.read(in: folder) == nil)
        }
    }
}

extension CharacterColourTests {
    @Test func theAccentComesFromTheLivelyPartOfTheFigure() {
        func sample(_ base: Int, _ detail: Int, _ width: Double) -> CharacterColours {
            CharacterColours.sample(draw(96, 96) { pen in
                pen.box(rgb(base), 0, 0, 96, 96)
                pen.box(rgb(detail), 0, 0, width, 96)
            })
        }
        let onBlue = draw(96, 96, background: rgb(0x0000ff)) { $0.box(rgb(0xff0000), 30, 30, 36, 36) }
        #expect(CharacterColours.sample(onBlue).accent == 0xff0000)
        #expect(sample(0x222222, 0xff0000, 2) == .quiet)
        #expect(sample(0x222222, 0xff0000, 3).accent == 0xff0000)
        #expect(sample(0x888888, 0xff0000, 40).ground == CharacterColours.quiet.ground)
        #expect(sample(0xff0000, 0x3066bb, 6) == CharacterColours(ground: 0xff0000, accent: 0x3066bb))
        #expect(sample(0x263559, 0x00ff00, 32).ground == 0x263559)
        #expect(sample(0xaaaaaa, 0xe2a876, 44) == .quiet)
        #expect(CharacterColours.sample(draw(96, 96) { $0.box(rgb(0x3066bb), 0, 0, 2, 24) }).accent == 0x3066bb)
    }

    @Test func lateStandsOutFromEveryAccent() {
        for hue in 0..<360 {
            let accent = Oklab(lightness: 0.6, hue: Double(hue) * .pi / 180, chroma: 0.2).rgb
            let tones = Tones(CharacterTheme(name: "Sample", colours: .init(ground: 0x555555, accent: accent)).palette)
            for side in [tones.light, tones.dark] {
                let a = Oklab(0xff000000 | side.accent), b = Oklab(0xff000000 | side.late)
                #expect(hypot(hypot(a.a - b.a, a.b - b.b), a.lightness - b.lightness) >= 0.05, "Hue \(hue)")
                #expect(Contrast.ratio(side.late, side.hover) >= 4.5)
                for surface in [side.ground, side.raised] {
                    #expect(Contrast.ratio(side.late, Contrast.mix(surface, side.late, Contrast.labelTint)) >= 4.5)
                }
            }
        }
    }

    @Test func bothHalvesReadOnAllThreeSurfaces() {
        let pairs = CharacterTraits.defaults.values.compactMap { traits -> CharacterColours? in
            guard let ground = traits.ground, let accent = traits.accent else { return nil }
            return .init(ground: ground, accent: accent)
        }
        let extra = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Support/Characters.private.json")
        let hasPack = FileManager.default.fileExists(atPath: extra.path)
        #expect(pairs.count == (hasPack ? 13 : 0))
        #expect(CharacterTraits.defaults.values.filter { $0.carry == .suit }.count == (hasPack ? 1 : 0))
        #expect(CharacterTraits.named("Spider")?.farewell == .web)
        for pair in pairs + [0, 0xffffff, 0xff0000, 0x00ff00, 0x0000ff, 0x808080].map({ CharacterColours(ground: $0, accent: $0) }) {
            for dark in [false, true] {
                let side = pair.side(dark: dark)
                let tones = Tones(CharacterTheme(name: "Sample", colours: pair).palette)
                let drawn = dark ? tones.dark : tones.light
                for surface in [drawn.ground, drawn.raised, drawn.hover] {
                    for hue in drawn.hues { #expect(Contrast.ratio(hue, Contrast.mix(surface, hue, Contrast.labelTint)) >= 4.5) }
                }
                #expect(side.hues.count == 8)
                for surface in [side.ground, side.raised, side.hover] {
                    for color in [side.ink, side.ink2, side.ink3, side.accent, side.late, side.good, side.warn] + side.hues {
                        #expect(Contrast.ratio(color, surface) >= 4.5)
                    }
                }
            }
        }
    }
}

extension CharacterColourTests {
    @Test func midToneAccentsHaveLegibleButtonText() {
        for fill: UInt32 in [0xff5d5d, 0x777777, 0x767676, 0x0060ff] {
            let ink = Theme.rgb(Theme.ink(on: Theme.hex(fill)))
            #expect(Contrast.ratio(ink, fill) >= 4.5)
        }
    }
}
