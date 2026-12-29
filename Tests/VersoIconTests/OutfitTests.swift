import AppKit
import Testing
@testable import VersoUI

@Suite("A familiar face in new clothes")
struct OutfitTests {
    /// The hat makes the drawing taller, so the artist has made the whole figure smaller.
    private func figure(_ eyes: Int = 0, hat: Bool = false, lamp: Bool = false, spark: Bool = false) -> CGImage {
        draw(240, 240) { pen in
            if lamp { pen.disc(rgb(0xFFAA22), 208, 213, 7) }
            if spark { pen.disc(rgb(0xFFAA22), 192, 50, 5) }
            if hat { pen.translateBy(x: 37, y: 44); pen.scaleBy(x: 0.8, y: 0.8) }
            pen.box(rgb(0x6699FF), 80, 108, 80, 112)
            pen.disc(rgb(0xFFE099), 120, 76, 56)
            if hat { pen.box(rgb(0xEE2222), 80, 0, 80, 40) }
            for x in [98.0, 142] {
                pen.box(rgb(0x221122), x - 9, 80 - Double(8 >> eyes), 18, Double(16 >> eyes))
                pen.box(rgb(0x663322), x - 12, 62, 24, 4)
            }
        }
    }

    @Test func aHatAndNoSparks() throws {
        let usual = [figure(), figure(1), figure(2)]
        let festive = [figure(), figure(hat: true, lamp: true), figure(hat: true, spark: true), figure(2, hat: true)]
        let cut = try #require(Outfit.choose(idle: usual, festive: festive))
        #expect(cut.index == 1 && cut.blinks)
        #expect(abs(cut.height - 160) < 3)
        #expect(abs(cut.foot.x - 133) < 2 && abs(cut.foot.y - 220) < 2)
        let stance = Stance(height: 86, bottom: 1, middle: 45)
        let dressed = try #require(cut.draw(idle: usual, festive: festive, stance: stance, size: 90, scale: 2, margin: 12))
        let loop = dressed.frames
        #expect(abs(loop.length - Resting.length) < 0.001)
        #expect((20...26).contains(Set(loop.images.map(ObjectIdentifier.init)).count))
        let open = Pixels(loop.images[0]), visible = try #require(open.visible)
        #expect(abs(visible.bottom - 201) <= 1 && visible.top < 24 && visible.top > 2)
        #expect(open[95, 76].brightness < 70)
        #expect(loop.images.contains { Pixels($0)[95, 76].brightness > 150 })
    }

    /// The same made-up figure is as tall as always when it celebrates, and the hat goes on top.
    @Test func nobodyShrinksUnderAHat() throws {
        try inFolder { folder in
            let idle = folder.appending(path: "idle.rest.png"), party = folder.appending(path: "party.png"), stance = Stance(height: 70, bottom: 2, middle: 38)
            try SpriteSheet.write(zip([figure(), figure(1), figure(2)], [4, 0.1, 0.1]).map { ($0, $1) }, to: idle)
            try SpriteSheet.write((0..<7).map { (figure(hat: true, lamp: $0 == 3), 0.4) }, to: party)
            func tall(_ pose: Pose, like idle: URL?) throws -> Double { try Act.load(party, pose: pose, size: 76, scale: 2, takingOverFrom: stance, like: idle).stance.height }
            let festive = try tall(.christmas, like: idle), unknown = try tall(.christmas, like: nil), usual = try tall(.done, like: idle)
            // 160 of the 176 rows are the figure itself.
            #expect(abs(festive - 70 * 176 / 160) < 1.6)
            #expect(abs(unknown - 70) < 1 && abs(usual - 70) < 1)
        }
    }

    @Test func evenALongFlagFits() throws {
        let flag = draw(360, 200) { pen in
            pen.box(rgb(0x446688), 40, 0, 80, 200)
            pen.box(rgb(0xFFAA33), 100, 20, 260, 60)
        }
        let cut = try #require(Outfit.choose(idle: [], festive: [flag]))
        let stance = Stance(height: 70, bottom: 1, middle: 36)
        let dressed = try #require(cut.draw(idle: [], festive: [flag], stance: stance, size: 72, scale: 1, margin: 12))
        let still = try #require(Pixels(dressed.frames.images[0]).visible)
        #expect((90...94).contains(still.right) && (81...83).contains(still.bottom))
        #expect(dressed.extent.maxX <= 84.01 && dressed.extent.height < stance.height)
        #expect(Set(dressed.frames.images.map(ObjectIdentifier.init)).count == 18)
    }

    @Test(arguments: Pose.festive) @MainActor func theSpiderDressesUp(_ pose: Pose) throws {
        let pin = try #require(Keepsake(pose))
        #expect(NSImage(systemSymbolName: pin.name, accessibilityDescription: nil) != nil)
        let image = try #require(pin.draw())
        #expect(Pixels(image).visible != nil)
    }

    @Test func withoutEyesNothingIsPastedOn() throws {
        let shots = [figure(), figure(lamp: true), figure(spark: true)]
        let cut = try #require(Outfit.choose(idle: [figure()], festive: shots))
        #expect(cut.index == 1 && !cut.blinks && cut.height == 200)
        #expect(Outfit.choose(idle: [], festive: [draw(1, 1)]) == nil)
        let blank = draw(240, 240) { $0.box(rgb(0x443388), 20, 30, 200, 200) }
        let other = try #require(Outfit.choose(idle: [figure(), figure(1), figure(2)], festive: [blank]))
        #expect(!other.blinks && other.height == 200)
    }

    @Test func restingPrompts() {
        let original = """
        The attached picture shows my character. Make sprite sheets of exactly this character AT REST on special days: standing calmly in a festive outfit, with one small gesture. ONE sheet per message: make number 1 now, and each time I write a number, make that one. Never combine two.

        RULES FOR EVERY SHEET
        - Wide image, 2048 x 1024: 4 columns by 2 rows of equal cells. No lines, numbers or text.
        - 7 frames, left to right, top to bottom. The 8th cell, bottom right, stays empty: only background.
        - Frames 1, 2 and 3 are THE SAME DRAWING three times: standing relaxed, facing the viewer, a friendly look, already wearing and holding everything festive. Only the eyelids differ: 1 open, 2 half closed, 3 closed. Nothing else changes, not even a strand of hair.
        - Whatever the character holds is on the RIGHT of the picture.
        - Frames 4 to 7 are the gesture. It is small and calm, with arms and head only. 4 begins it. 5 and 6 are its two opposite ends and will alternate a few times. 7 is almost back in the pose of frame 1.
        - Legs and feet are the same in all 7 frames. No steps, no jumps, no turning around.
        - Same face, hair, clothes, colours, outlines and size in every frame. The character keeps its own clothes, the festive things are added to them.
        - Whole body visible, with clear green space above the hat and on all sides. Nothing crosses into the next cell.
        - Everything is held close to the body: no frame is wider than the character is tall. Nothing ever covers the eyes.
        - Modern 2D cartoon, clean outlines, flat colours with one soft shadow tone, as in the picture. No pixel art, no 3D, no blur.
        - Flames, light, powder and sparkles are small solid shapes with crisp edges, never see-through.
        - Background: one flat pure green #00FF00, no ground shadow. Use that green nowhere else.

        SHEETS
        1 Christmas: a red hat with white trim and a white bobble, a small present with a golden ribbon held in both hands. Gesture: 4 lifts the present to one ear, curious. 5 shakes it, present and bobble swing left. 6 present and bobble swing right, a grin. 7 lowers it again.
        2 New Year: a small shiny golden party hat, a paper streamer over one shoulder, a slim glass with a golden sparkling drink in one hand. Gesture: 4 raises the glass to the viewer. 5 the glass tips left, a few golden bubbles rise, a smile. 6 the glass tips right, a wide smile. 7 lowers it again.
        3 Makar Sankranti: a yellow scarf with red ends, a small red and yellow diamond kite on a short string. The kite floats right next to the head and is smaller than the head. Gesture: 4 tugs at the string. 5 the kite tips left, the eyes follow it. 6 the kite tips right, the eyes follow it. 7 the kite is calm again.
        4 Flag of India: a small flag on a short pole, held upright close to the shoulder. It is saffron on top, white with a small navy blue wheel in the middle and dark green #0B6623 at the bottom. A ribbon in the same three colours on the chest. Gesture: 4 the free hand goes to the heart. 5 the cloth waves up, a proud look. 6 the cloth waves down. 7 the hand is lowered again.
        5 Holi: pink, yellow and blue powder on hair, cheeks and clothes, a small bowl of pink powder in one hand. Gesture: 4 takes a pinch of powder. 5 a small pink puff hops from the fingers, delighted. 6 the puff is a little higher and rounder, laughing. 7 the hand is back at the bowl.
        6 Rakhi: a red and gold scarf, a red thread with a large golden flower around one wrist, held at chest height. Gesture: 4 raises the wrist and looks at it. 5 turns it left, a golden glint on the flower. 6 turns it right, a glint on its other side, a warm smile. 7 lowers it again.
        7 Ganesh Chaturthi: a garland of orange marigolds around the neck, a small brass plate of white modak dumplings in one hand. Gesture: 4 lifts one dumpling to the mouth. 5 chews with the left cheek full, eyes shut with joy. 6 chews with the right cheek full. 7 the hand is back at the plate, content.
        8 Dussehra: a red headband with a golden edge, a quiver of arrows on the back, a wooden bow held upright close to the body. Gesture: 4 takes an arrow from the quiver. 5 twirls it in the fingers, its golden tip points left. 6 the tip points right. 7 the arrow is back in the quiver.
        9 Diwali: a red and gold scarf, a small burning clay lamp on the open palm at chest height, warm light on the face. Gesture: 4 the other hand comes up to shield the flame. 5 the flame leans left. 6 the flame leans right and is brighter, a warm smile. 7 the hand is lowered again.
        """
        #expect(Pose.allResting.dropLast(Pose.allResting.split(separator: "\n").last!.count + 1) == original)
        let days = Pose.allResting.split(separator: "\n").suffix(10)
        #expect(days.last?.hasPrefix("10 Eid:") == true)
        for (i, pose) in Pose.festive.enumerated() {
            let line = days[days.startIndex + i]
            #expect(line.hasPrefix("\(i + 1) ") && pose.restingPrompt.hasSuffix(line.drop(while: { $0 != " " }).dropFirst()))
            #expect(pose.restingPrompt.components(separatedBy: "Gesture:").count == 2)
        }
    }

    /// A hat, a blink and a bright glass that goes higher than the hat.
    private func festive(_ i: Int, mask: Bool = false, change: Bool = false) -> CGImage {
        draw(240, 240) { pen in
            pen.box(rgb(0x5588EE), 80, 100, 80, 120)
            pen.disc(rgb(0xFFDD88), 120, 78, 52)
            pen.box(rgb(0xE12255), 80, 16, 80, 27)
            for x in [98.0, 142] {
                let h = mask ? 16.0 : [16, 9, 3, 16, 16, 16, 16][i]
                pen.box(rgb(0x221122), x - 9, 80 - h / 2, 18, h)
            }
            if change { pen.box(rgb(0xEE2222), 90, 160, 36, 20) }
            if i > 2 { pen.box(rgb(0xFFAA22), [165, 180, 198, 178][i - 3], [60, 2, 14, 87][i - 3], 22, 24) }
        }
    }

    @Test func twoSheetsForOneDay() throws {
        let old = Data(#"{"name":"Blue","file":"blue.png","poses":{"christmas":"cap.png"},"background":"keep","isCartoon":false}"#.utf8)
        var blue = try JSONDecoder().decode(Persona.self, from: old)
        #expect(blue.outfit(.christmas) == "cap.png")
        let first = blue.wear("red.rest.png", for: .christmas)
        #expect(first == nil && blue.outfit(.christmas) == "red.rest.png")
        let cap = blue.wear("hat.png", for: .christmas)
        let red = blue.wear("green.rest.png", for: .christmas)
        #expect(cap == "cap.png" && red == "red.rest.png")
        #expect(Set(blue.files) == ["blue.png", "hat.png", "green.rest.png"])
        #expect(try JSONDecoder().decode(Persona.self, from: JSONEncoder().encode(blue)) == blue)
    }

    @Test func recognisesTheBlink() throws {
        let shots = (0..<7).map { festive($0) }
        #expect(SpriteSheet.blink(shots)?.closes == true)
        #expect(SpriteSheet.blink(Array(shots.dropLast())) == nil)
        let masked = try #require(SpriteSheet.blink((0..<7).map { festive($0, mask: true) }))
        #expect(masked.isResting && !masked.closes)
        let faces = (0..<7).map { festive($0, mask: true) }
        let loop = try #require(Resting.loop(IconFrames(images: faces, durations: [], scale: 1), side: 48, scale: 1))
        #expect(Set(loop.images.map(ObjectIdentifier.init)).count == 18 && abs(loop.length - Resting.length) < 0.001)
        var action = shots
        action[1] = figure(hat: true)
        #expect(SpriteSheet.blink(action)?.isResting == false)
        action[1] = shots[0]
        action[2] = festive(0, change: true)
        #expect(SpriteSheet.blink(action)?.isResting == false)
        for separator in [" ", "-", "_", "."] {
            let name = try #require(Pose.sheet("ChRiStMaS" + separator + "REST"))
            #expect(name.pose == .christmas && name.resting)
        }
        #expect(Pose.sheet("idle-rest") == nil && Pose.sheet("news.rest") == nil)
    }

    @Test func cutSeven() throws {
        try inFolder { folder in
            for mask in [false, true] {
                let sheet = draw(960, 480, background: rgb(0x00FF00)) { pen in
                    for i in 0..<7 {
                        pen.saveGState()
                        pen.translateBy(x: CGFloat(i % 4 * 240 + (i < 3 ? i : 0)), y: CGFloat(i / 4 * 240 + 240 - i % 3))
                        pen.scaleBy(x: 1, y: -1)
                        pen.draw(festive(i, mask: mask), in: CGRect(x: 0, y: 0, width: 240, height: 240))
                        if !mask && i == 2 { pen.noise(240, 240, strength: 0.07, step: 2) }
                        pen.restoreGState()
                    }
                    pen.disc(rgb(0xEEEEEE), 905, 444, 14)
                    for x in [240.0, 480, 720] { pen.box(rgb(0), x - 1, 0, 2, 480) }
                    pen.box(rgb(0), 0, 239, 960, 2)
                }
                let url = folder.appending(path: "christmas.png")
                try png(sheet).write(to: url)
                let converted = try #require(try SpriteSheet.convert(url, into: folder, pose: .christmas))
                #expect(Resting.applies(to: converted))
                let frames = try Outfit.pictures(converted)
                #expect(frames.count == 7)
                #expect(Set(frames.compactMap { Pixels($0).visible?.bottom }).count == 1)
                let ordinary = try #require(try SpriteSheet.convert(url, into: folder, pose: .done))
                #expect(!Resting.applies(to: ordinary))
            }
        }
    }

    @Test func itsOwnEyesAndGesture() throws {
        let idle = [figure(), figure(1), figure(2)], shots = (0..<7).map { festive($0) }
        let cut = try #require(Outfit.choose(idle: idle, festive: shots, resting: true))
        #expect(cut.index == 0 && abs(cut.height - 200) < 1)
        #expect(cut.bounds.minY == 2 && cut.bounds.maxX == 220)
        let stance = Stance(height: 64, bottom: 2, middle: 36)
        let dressed = try #require(cut.draw(idle: idle, festive: shots, stance: stance, size: 72, scale: 1, margin: 12))
        let loop = dressed.frames
        #expect(abs(loop.length - Resting.length) < 0.001 && loop.frameRate == 20)
        #expect((20...26).contains(Set(loop.images.map(ObjectIdentifier.init)).count) && loop.images.first === loop.images.last)
        let drawings = try #require(cut.draw(idle: idle, festive: shots, stance: stance, size: 72, scale: 1, margin: 12, drawingsOnly: true))
        let act = try #require(Act.gesture(drawings.frames, stance: stance))
        let frames = act.frames
        #expect(frames.durations == [0.25, 0.32, 0.32, 0.32, 0.32, 0.32, 0.32, 0.30])
        #expect(frames.length <= Pose.longest && act.body == nil && !act.isOneWay)
        #expect(Set(frames.images.map(ObjectIdentifier.init)).count == 4)
        for (j, point) in [CGPoint(x: 66, y: 35), CGPoint(x: 71, y: 16), CGPoint(x: 76, y: 20), CGPoint(x: 70, y: 43)].enumerated() {
            let pixels = Pixels(frames.images[[0, 1, 2, 7][j]])
            #expect(pixels[Int(point.x), Int(point.y)].isNear(0xFFAA22))
            #expect(pixels.visible?.bottom == Pixels(loop.images[0]).visible?.bottom)
        }
        #expect(frames.images[1] === frames.images[3] && frames.images[3] === frames.images[5])
        #expect(frames.images[2] === frames.images[4] && frames.images[4] === frames.images[6])
        #expect(dressed.extent.maxY > 71 && dressed.extent.maxX >= 68)
        let open = Pixels(loop.images[0])
        #expect(open[41, 35].brightness < 100)
        #expect(loop.images.contains { Pixels($0)[41, 35].brightness > 180 })
        let without = try #require(Outfit.choose(idle: [], festive: shots, resting: true))
        #expect(without.height == 204 && without.index == 0)
        #expect(Outfit.choose(idle: [], festive: Array(shots.dropLast()), resting: true) == nil)
        var blank = shots
        blank[4] = draw(240, 240)
        #expect(Outfit.choose(idle: [], festive: blank, resting: true) == nil)
    }
}
