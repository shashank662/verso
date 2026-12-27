import AppKit
import Testing
@testable import VersoUI

@Suite("Picking a character up")
struct TravelTests {
    // The helmet is fixed. The space occupied by exhaust or a line above it varies independently.
    private func drawing(lid: Int = 0, flame: Bool = false, line: Bool = false, step: Int = 0) -> CGImage {
        draw(320, 320) { pen in
            if flame || line {
                pen.translateBy(x: 26, y: line ? 54 : 8)
                pen.scaleBy(x: 0.8, y: 0.8)
            }
            pen.box(rgb(0xBD102C), 100, 144, 120, 136)
            pen.disc(rgb(0xF1C132), 160, 110, 70)
            for x in [131.0, 189] {
                pen.box(rgb(0x262134), x - 15, 91, 30, 6)
                pen.box(rgb(0x141123), x - 12, 117 - Double(10 >> lid), 24, Double(20 >> lid))
                if flame { pen.box(rgb(0xFF5729), x - 6, 279, 12, 61 - Double(step)) }
            }
            if line { pen.box(rgb(0x6B7285), 214, -20, 5, 183 + Double(step)) }
            pen.box(rgb(0x753249), 194, 161, 30 + Double(step * 2), 13)
        }
    }

    private func helmet(_ image: CGImage, origin: CGPoint, scale: CGFloat) throws -> CGRect {
        let pixels = Pixels(image)
        var x0 = pixels.width, y0 = pixels.height, x1 = 0, y1 = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixels[x, y].isNear(0xF1C132) {
                x0 = min(x, x0); y0 = min(y, y0); x1 = max(x + 1, x1); y1 = max(y + 1, y1)
            }
        }
        try #require(x1 > x0 && y1 > y0)
        return CGRect(x: origin.x + Double(x0) / scale, y: origin.y + Double(pixels.height - y1) / scale,
                      width: Double(x1 - x0) / scale, height: Double(y1 - y0) / scale)
    }

    @Test(arguments: [1, 7, 14]) func effectsDoNotShrinkTheHead(count: Int) throws {
        try inFolder { folder in
            let idle = folder.appending(path: "stand.rest.png")
            try SpriteSheet.write(SpriteSheet.restingSequence((0...2).map { drawing(lid: $0) }), to: idle)
            let still = try Resting.load(idle, size: 100, scale: 2, cartoon: false, drawingsOnly: true)
            let stance = IconView.stance(of: still, at: 100)
            let head = try helmet(still.images[0], origin: CGPoint(x: (100 - still.pointSize.width) / 2, y: (100 - still.pointSize.height) / 2), scale: 2)
            for flame in [true, false] {
                let movie = folder.appending(path: "held.png")
                try SpriteSheet.write((0..<count).map { (drawing(flame: flame, line: !flame, step: $0), 0.08) }, to: movie)
                let act = try Act.load(movie, pose: .held, size: 100, scale: 2, takingOverFrom: stance, like: idle)
                #expect(act.frames.images.count == count)
                let held = try helmet(act.frames.images[0], origin: act.frame.origin, scale: act.frames.scale)
                #expect(abs(held.width - head.width) <= 1.5)
                #expect(abs(held.midX - head.midX) <= 1.5)
                #expect(abs(held.midY - head.midY) <= 1.5)
                #expect(act.frame.height > 110)
            }
        }
    }

    @MainActor @Test func aSlowLoopHasABoundedPreview() throws {
        let stage = Stage(), icon = IconView(size: 100), place = CGRect(x: 200, y: 200, width: 100, height: 100)
        let frames = IconFrames(images: [drawing(), drawing(lid: 1)], durations: [3, 3], scale: 2)
        let act = Act(frames: frames, frame: CGRect(origin: .zero, size: frames.pointSize), stance: try #require(Stance(of: frames)), body: nil, isOneWay: false)
        let duration = try #require(stage.play(act, at: place, like: icon, rounds: 1))
        #expect(duration <= Pose.longest)
        #expect(stage.play(act, at: place, like: icon, rounds: nil) == nil)
        if !Motion.isReduced { #expect(stage.picture.animation(forKey: "act")?.duration == 6) }
        stage.clear()
    }

    @Test func bankFollowsTravelAndOnlyAppliesToTheSuit() throws {
        let looks = CharacterTraits.defaults
        let pilot = try JSONDecoder().decode(CharacterTraits.self, from: Data(#"{"carry":"suit"}"#.utf8))
        let style = CarryStyle(character: "Pilot", traits: pilot)
        #expect(style == .powered)
        #expect(style.angle(dx: 650) == -.pi / 4)
        #expect(style.angle(dx: -2200) == .pi / 4)
        #expect(style.angle(dx: 7) == 0)
        #expect(style.angle(dx: -100) > 0 && style.angle(dx: -100) < .pi / 4)
        for name in Array(looks.keys) + ["Own picture"] {
            if looks[name]?.carry == .suit {
                #expect(CarryStyle(character: name) == .powered)
                continue
            }
            let regular = CarryStyle(character: name)
            #expect(regular == .swing)
            #expect(regular.angle(dx: 4000) == -IconView.mostSwing)
        }
    }

    @MainActor @Test func backThrusterTurnsOffAtRestAndOnStageReuse() throws {
        let stage = Stage(), icon = IconView(size: 100), place = CGRect(x: 200, y: 200, width: 100, height: 100)
        let frames = IconFrames(images: [drawing(flame: true), drawing(flame: true, step: 4)], durations: [0.1, 0.1], scale: 2)
        let act = Act(frames: frames, frame: CGRect(x: -30, y: -30, width: 160, height: 160), stance: Stance(height: 96, bottom: 32, middle: 83), body: nil, isOneWay: false)
        defer { stage.clear() }
        _ = stage.play(act, at: place, like: icon, rounds: nil, travel: .powered)
        if Motion.isReduced { #expect(stage.thruster == nil); return }
        let nozzle = try #require(stage.thruster?.layer), root = try #require(stage.contentView?.layer)
        #expect(nozzle.isHidden)
        icon.turn.face(true, animated: false)
        stage.face(like: icon, act, animated: true)
        #expect(stage.turn.transform.m11 == -1)
        for angle in [Double.pi / 4, -.pi / 4] {
            stage.lean(angle)
            let facing: CGFloat = angle > 0 ? -1 : 1
            #expect(stage.turn.transform.m11 == facing)
            icon.turn.face(angle < 0, animated: false)
            stage.face(like: icon, act, animated: true)
            #expect(stage.turn.transform.m11 == facing)
            #expect(!nozzle.isHidden && nozzle.transform.m11 * angle > 0)
            #expect(nozzle.position.x == 3 * facing)
            #expect(stage.turn.animation(forKey: "turn") == nil)
            #expect(root.bounds.contains(stage.picture.convert(stage.picture.bounds, to: root)))
            #expect(root.bounds.contains(nozzle.convert(nozzle.bounds, to: root)))
            stage.lean(-angle * 0.01)
            #expect(stage.turn.transform.m11 == facing)
        }
        stage.lean(0)
        #expect(nozzle.isHidden)
        _ = stage.play(act, at: place, like: icon, rounds: nil, travel: .powered)
        #expect(stage.turn.transform.m11 == -1 && stage.thruster?.layer.isHidden == true)
        _ = stage.play(act, at: place, like: icon, rounds: nil, travel: .swing)
        #expect(stage.thruster == nil && nozzle.superlayer == nil)
        _ = stage.play(act, at: place, like: icon, rounds: 1)
        #expect(stage.thruster == nil)
    }

    @Test func turnedProfileCanMarkWhereTheBootsEnd() throws {
        try inFolder { folder in
            let idle = folder.appending(path: "stand.rest.png"), move = folder.appending(path: "held.png")
            try SpriteSheet.write(SpriteSheet.restingSequence((0...2).map { drawing(lid: $0) }), to: idle)
            let profile = draw(160, 240) { pen in
                pen.box(rgb(0xC11929), 30, 20, 100, 160)
                pen.box(rgb(0xFF7526), 45, 180, 12, 40)
            }
            for mark in ["Verso boots 0.8", "Verso boots nan", "Verso boots 0.1", "Another 0.8"] {
                let output = try #require(CGImageDestinationCreateWithURL(move as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(output, profile, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: mark]] as CFDictionary)
                try #require(CGImageDestinationFinalize(output))
                let fit = Outfit.Carry(move: move, idle: idle)
                if mark == "Verso boots 0.8" {
                    let carry = try #require(fit)
                    #expect(carry.height == 0.8 && carry.foot.x == 0.5 && abs(carry.foot.y - 0.2) < 0.001)
                } else { #expect(fit == nil) }
            }
        }
    }

    @Test func aFlyingFigureCanSayHowItWouldStand() throws {
        try inFolder { folder in
            let idle = folder.appending(path: "stand.rest.png"), move = folder.appending(path: "held.png")
            try SpriteSheet.write(SpriteSheet.restingSequence((0...2).map { drawing(lid: $0) }), to: idle)
            let flight = draw(160, 240) { $0.box(rgb(0xC11929), 30, 20, 100, 200) }
            let usual = Stance(height: 86, bottom: 4, middle: 47)
            for (mark, fits) in [("Verso stands 0.75 0.4 0.1", true), ("Verso stands 0.75 0.4 -0.2", true), ("Verso stands 0.75 0.4", false), ("Verso stands 0.75 0.4 0.1 1", false),
                                 ("Verso stands 9 0.4 0.1", false), ("Verso stands 0.75 nan 0.1", false), ("Verso stands 0.75 0.4 x", false), ("Verso", false), ("", false)] {
                let output = try #require(CGImageDestinationCreateWithURL(move as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(output, flight, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: mark]] as CFDictionary)
                try #require(CGImageDestinationFinalize(output))
                let carry = Outfit.Carry(move: move, idle: idle)
                #expect((carry != nil) == fits, "\(mark)")
                guard fits else { continue }
                #expect(carry?.height == 0.75 && carry?.foot.x == 0.4)
                // The same size as at rest, and the feet on the same spot.
                let act = try Act.load(move, pose: .held, size: 100, scale: 2, takingOverFrom: usual, like: idle)
                #expect(abs(act.stance.height - usual.height) < 1.2)
                #expect(abs(act.frame.minX + act.stance.middle - usual.middle) < 0.1 && abs(act.frame.minY + act.stance.bottom - usual.bottom) < 0.1)
            }
        }
    }

    @Test func aJourneyIgnoresTremorsAndSmallStepsBack() {
        var journey = Journey()
        func go(_ x: Double) { journey.pass(CGPoint(x: x, y: 0)) }
        journey.begin(at: CGPoint(x: 100, y: 0))
        go(104); go(97)
        #expect(journey.goesLeft == nil)
        go(93)
        #expect(journey.goesLeft == true)
        go(20); go(43)
        #expect(journey.goesLeft == true, "a small step back")
        go(44)
        #expect(journey.goesLeft == false)
        go(300); go(277)
        #expect(journey.goesLeft == false)
        go(276)
        #expect(journey.goesLeft == true)
        journey.pause(at: CGPoint(x: 276, y: 0))
        #expect(journey.goesLeft == true && !journey.isUnderway, "caught, he keeps looking the same way")
        journey.fly(speed: 900, way: 0)
        #expect(journey.goesLeft == false)
        journey.fly(speed: 0, way: -10)
        #expect(journey.goesLeft == false, "the last bit into the screen is no journey")
        journey.fly(speed: 0, way: -30)
        #expect(journey.goesLeft == true)
        journey.end()
        #expect(journey.goesLeft == nil)
    }

    @Test func aJourneyLastsWhileSomethingMoves() {
        var journey = Journey()
        journey.begin(at: .zero)
        func look(_ x: Double, _ speed: Double, _ time: Double, flying: Bool = false) -> Bool {
            journey.look(at: CGPoint(x: x, y: 0), speed: speed, isFlying: flying, time: time)
            return journey.isUnderway
        }
        #expect(!look(3, 200, 1), "a twitch")
        #expect(!look(9, 20, 1.1), "too slow")
        #expect(look(9, 200, 1.2))
        #expect(look(9, 0, 1.45), "a short rest")
        #expect(look(12, 90, 1.5) && look(12, 0, 1.75))
        #expect(!look(12, 0, 1.8))
        #expect(!look(14, 90, 1.9) && look(19, 90, 2))
        journey.end()
        #expect(look(0, 40, 5, flying: true), "something thrown is on its way at once")
    }

    @Test func unrelatedMotionKeepsTheOrdinaryFit() throws {
        try inFolder { folder in
            let idle = folder.appending(path: "stand.rest.png"), move = folder.appending(path: "move.png")
            try SpriteSheet.write(SpriteSheet.restingSequence((0...2).map { drawing(lid: $0) }), to: idle)
            try SpriteSheet.write([14.0, 18.0].map { x in (draw(64, 128) { $0.box(rgb(0x4C65AB), x, 12, 32, 110) }, 0.1) }, to: move)
            let usual = Stance(height: 86, bottom: 4, middle: 47)
            let reference = try Act.load(move, pose: .held, size: 100, scale: 2, takingOverFrom: usual)
            let pickedUp = try Act.load(move, pose: .held, size: 100, scale: 2, takingOverFrom: usual, like: idle)
            #expect(pickedUp.frames.isAnimated)
            #expect(reference.frame == pickedUp.frame)
            #expect(reference.stance == pickedUp.stance)
        }
    }
}
