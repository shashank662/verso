import AppKit
import Testing
@testable import VersoUI

/// Paint may look as if it had been put on carelessly. The words on it may not suffer from that.
@MainActor @Suite("Brush")
struct BrushTests {
    nonisolated private static let sizes = [CGSize(width: 340, height: 62), CGSize(width: 340, height: 118), CGSize(width: 340, height: 205), CGSize(width: 380, height: 333), CGSize(width: 380, height: 640), CGSize(width: 120, height: 40)]

    /// Wherever something can be written there is paint, whatever the strokes look like.
    @Test(arguments: sizes) func allWordsAreOnPaint(_ size: CGSize) {
        let box = CGRect(origin: CGPoint(x: 44, y: 44), size: size), words = box.insetBy(dx: Brush.margin, dy: 8)
        for seed in 0..<120 as Range<UInt64> {
            let path = Brush.surface(box, seed: seed &* 0x1234_5678_9ABC)
            var bare = 0
            for i in 0...14 { for j in 0...14 where !path.contains(CGPoint(x: words.minX + words.width * CGFloat(i) / 14, y: words.minY + words.height * CGFloat(j) / 14)) { bare += 1 } }
            #expect(bare == 0, "strokes number \(seed)")
            // And it stays within the room its window has.
            #expect(box.insetBy(dx: -Balloon.room, dy: -Balloon.room).contains(path.boundingBoxOfPath))
        }
    }

    @Test func theSameNumberGivesTheSameStrokes() {
        let box = CGRect(x: 0, y: 0, width: 340, height: 150)
        #expect(Brush.surface(box, seed: 5) == Brush.surface(box, seed: 5) && Brush.surface(box, seed: 5) != Brush.surface(box, seed: 6))
        #expect(Brush.dab(box, seed: 5) == Brush.dab(box, seed: 5) && Brush.dab(box, seed: 4) != Brush.dab(box, seed: 5))
    }

    /// The line leads to the figure, wherever he is.
    @Test(arguments: [Balloon.Side.below, .above, .left, .right]) func theLineLeadsToHim(_ side: Balloon.Side) {
        let box = CGRect(x: 100, y: 100, width: 340, height: 160)
        for along in [0.0, 0.1, 0.35, 0.5, 0.65, 0.9, 1] {
            let tip = switch side {
            case .below: CGPoint(x: box.minX + box.width * along, y: box.minY - 28)
            case .above: CGPoint(x: box.minX + box.width * along, y: box.maxY + 28)
            case .left: CGPoint(x: box.minX - 28, y: box.minY + box.height * along)
            case .right: CGPoint(x: box.maxX + 28, y: box.minY + box.height * along)
            }
            let around = Brush.line(box, side: side, tip: tip, seed: 9).boundingBoxOfPath
            #expect(!around.isNull && around.width < 480 && around.height < 260 && around.insetBy(dx: -1.5, dy: -1.5).contains(tip), "\(side) at \(along): \(around)")
            #expect(around.intersects(box), "it touches the surface")
            let route = Brush.route(box, side: side, tip: tip)
            #expect(route.path.boundingBoxOfPath.insetBy(dx: -route.width / 2, dy: -route.width / 2).contains(box.insetBy(dx: -4, dy: -4)), "the brush gets everywhere")
        }
    }

    /// It is made in the moment something is said, so it has to be quick.
    @Test func paintingTakesNoTime() {
        let start = ContinuousClock.now
        for seed in 0..<40 as Range<UInt64> { _ = Brush.surface(CGRect(x: 0, y: 0, width: 340, height: 220), seed: seed) }
        #expect((ContinuousClock.now - start) / 40 < .milliseconds(12))
    }

    @Test func aHandDecidesWhatHappens() throws {
        Motion.reducedForTests = true
        defer { Motion.reducedForTests = nil }
        let window = SpeechWindow()
        window.setFrame(CGRect(x: 500, y: 500, width: 420, height: 240), display: false)
        window.drag(to: CGPoint(x: 600, y: 600), at: 1)
        window.drag(to: CGPoint(x: 620, y: 590), at: 1.1)
        #expect(window.frame.origin == CGPoint(x: 520, y: 490), "it follows exactly")
        window.drag(to: CGPoint(x: 620, y: 590), at: 1.5)
        #expect(window.letGo(at: 1.6) == nil && window.frame.origin == CGPoint(x: 500, y: 500), "put down nearby, it goes back")
        window.drag(to: CGPoint(x: 600, y: 600), at: 2)
        for i in 1...6 { window.drag(to: CGPoint(x: 600 + CGFloat(i) * 14, y: 600 + CGFloat(i) * 6), at: 2 + Double(i) * 0.012) }
        let push = try #require(window.letGo(at: 2.075))
        #expect(push.dx > 420 && push.dy > 100, "a flick is a flick, however short")
        window.setFrameOrigin(CGPoint(x: 500, y: 500))
        window.drag(to: .zero, at: 3); window.drag(to: CGPoint(x: -200, y: 0), at: 3.5); window.drag(to: CGPoint(x: -200, y: 0), at: 4)
        #expect(try #require(window.letGo(at: 4.2)).dx < 0, "far away is gone too")
        #expect(window.letGo(at: 5) == nil, "nothing is held any more")
    }
}
