import CoreGraphics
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
        #expect(abs(loop.length - Double(Resting.moments.count) / Resting.rate) < 0.001)
        #expect(Set(loop.images.map(ObjectIdentifier.init)).count == 20)
        let open = Pixels(loop.images[0]), visible = try #require(open.visible)
        #expect(abs(visible.bottom - 201) <= 1 && visible.top < 24 && visible.top > 2)
        #expect(open[95, 76].brightness < 70)
        #expect(loop.images.contains { Pixels($0)[95, 76].brightness > 150 })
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

    @Test func everyCelebrationEndsWithSomethingInHand() {
        for pose in Pose.festive {
            let last = Cast.steps(for: pose).last
            #expect(last?.pose == "hold" && last?.thing != nil && last?.spot == .hand)
        }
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
}
