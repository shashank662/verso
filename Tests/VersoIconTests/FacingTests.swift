import AppKit
import Testing
@testable import VersoUI

@Suite @MainActor struct FacingTests {
    @Test func eitherSideOfEachDisplay() {
        for screen in [CGRect(x: -1800, y: 400, width: 1800, height: 1000), CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: -300, width: 2600, height: 1400)] {
            func right(_ part: Double, _ was: Bool?) -> Bool {
                Placement.onRight(CGRect(x: screen.midX + part * screen.width - 32, y: screen.midY, width: 64, height: 64), in: screen, was: was)
            }
            #expect(right(0, nil) && !right(-0.001, nil))
            #expect(right(-0.04, true) && !right(0.04, false))
            #expect(!right(-0.041, true) && right(0.041, false))
        }
    }

    @Test func oldCharactersStillOpen() throws {
        let saved = #"{"name":"Blue","file":"blue.rest.png","poses":{"done":"jump.png"},"background":"keep","isCartoon":true}"#
        let blue = try JSONDecoder().decode(Persona.self, from: Data(saved.utf8))
        #expect(blue == Persona(name: "Blue", file: "blue.rest.png", poses: ["done": "jump.png"], isCartoon: true))
        #expect(blue.isReversed == nil && blue.turned(onRight: true, inward: true))
    }

    @Test func onlySheetsTurnByThemselves() {
        for right in [false, true] { for inward in [false, true] { for reversed in [false, true] {
            for file in ["blue.rest.png", "photo.jpg", "logo.png", "wave.gif", nil] {
                let who = Persona(name: "Blue", file: file, isReversed: reversed)
                let automatic = file == "blue.rest.png" && inward && right
                #expect(who.turned(onRight: right, inward: inward) == (file != nil && (reversed ? !automatic : automatic)))
            }
        } } }
    }

    private var picture: IconFrames {
        let shape = draw(80, 80) { pen in
            pen.box(rgb(0x3060FF), 12, 24, 20, 50)
            pen.box(rgb(0xFFCC00), 24, 34, 40, 10)
        }
        return IconFrames(images: [shape], durations: [0], scale: 1)
    }

    @Test func theWholeOutfitTurnsAroundTheMiddle() {
        _ = NSApplication.shared
        let window = IconWindow(size: 80), frames = picture
        defer { window.close() }
        for dressed in [false, true] {
            let outfit = Outfit.Dressed(frames: frames, extent: CGRect(x: 5, y: 3, width: 84, height: 85))
            window.icon.show(frames, outfit: dressed ? outfit : nil)
            window.face(false, animated: false)
            let before = window.figure, square = window.pictureFrame
            window.face(true, animated: true)
            let after = window.figure
            #expect(before.midX == square.minX + 22 && after.midX == square.maxX - 22)
            #expect(after.size == before.size && after.minY == before.minY)
            #expect(!dressed || (after.width == 134 && after.height == 85))
            #expect(window.icon.turn.animation(forKey: "turn") == nil)
        }
    }

    /// Clicks between his arms and legs belong to him, so there has to be something for macOS to find. Nobody may ever see it.
    @Test func whatTakesTheClicksCannotBeSeen() throws {
        let icon = IconView(size: 80), root = try #require(icon.layer), disc = try #require(root.sublayers?.first { $0.cornerRadius == 40 })
        #expect((disc.backgroundColor?.alpha ?? 0) * 255 > 0.99, "with less, clicks could fall through")
        for page in [0, 0.2, 0.5, 0.8, 1] {
            func seen(_ isThere: Bool) -> Pixels {
                disc.isHidden = !isThere
                return Pixels(draw(104, 104) { $0.setFillColor(gray: page, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 104, height: 104)); root.render(in: $0) })
            }
            let most = zip(seen(true).bytes, seen(false).bytes).map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(most <= (page == 1 ? 0 : 1), "on a page of \(page) it is \(most) steps of 255")
        }
    }

    @Test func theNumberWearsTheTheme() throws {
        let icon = IconView(size: 80)
        icon.setBadge(3)
        let root = try #require(icon.layer)
        for id in Palette.ID.allCases { for side in [Tones(.named(id)).light, Tones(.named(id)).dark] {
            icon.wear(Theme.hex(side.accent), rim: Theme.hex(side.ground))
            let seen = Pixels(draw(104, 104) { root.render(in: $0) })
            // Next to the number, and on the rim. It comes out upside down here.
            #expect(seen[85, 91].isNear(Int(side.accent)) && seen[91, 100].isNear(Int(side.ground)), "\(id)")
        } }
    }

    @Test func thePictureTurnsButTheBadgeStaysPut() throws {
        let icon = IconView(size: 80)
        icon.show(picture)
        let root = try #require(icon.layer)
        func rendered() -> Pixels { Pixels(draw(104, 104) { root.render(in: $0) }) }
        let usual = rendered()
        icon.turn.face(true, animated: false)
        let turned = rendered()
        #expect(turned.bytes != usual.bytes)
        #expect((0..<104).allSatisfy { y in (0..<104).allSatisfy { x in turned[x, y] == usual[103 - x, y] } })
        icon.setBadge(23)
        let withBadge = rendered()
        icon.turn.face(false, animated: false)
        let back = rendered()
        let changed = (0..<104).flatMap { y in (0..<104).compactMap { x in withBadge[x, y] == turned[x, y] ? nil : x } }
        #expect(changed.count > 200 && changed.allSatisfy { $0 > 70 })
        #expect((0..<104).allSatisfy { y in (0..<104).allSatisfy { x in withBadge[x, y] == turned[x, y] ? back[x, y] == usual[x, y] : back[x, y] == withBadge[x, y] } })
    }
}
