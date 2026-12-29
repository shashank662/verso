import CoreGraphics
import Testing
@testable import VersoUI

@Suite("Breathing at rest")
struct RestingTests {
    // A gap beside each arm lets us measure both edges separately.
    private func figure(_ side: Int, foot: CGPoint, scale: Double) -> CGImage {
        draw(side, side) { pen in
            pen.translateBy(x: foot.x, y: foot.y)
            pen.scaleBy(x: scale, y: scale)
            pen.box(rgb(0x446688), -19.5, -66, 39, 66)
            for x in [-36.5, 26.5] { pen.box(rgb(0x446688), x, -66, 10, 32) }
            pen.box(rgb(0xFFCC88), -5.5, -90, 11, 24)
            pen.box(rgb(0xFFCC88), -32.5, -140, 65, 54)
        }
    }

    private let foot = CGPoint(x: 250, y: 360)

    @Test func samePictureWhenBreathedOut() throws {
        // At the old scale, 500 / 259 × 1.036 is exactly two. Every edge lands on a pixel.
        let source = figure(500, foot: foot, scale: 2)
        let poses = IconFrames(images: [source], durations: [], scale: 1)
        let ordinary = try #require(Resting.loop(poses, side: 259, scale: 2, drawingsOnly: true))
        let expected = figure(259, foot: CGPoint(x: 129.5, y: 189), scale: 1)
        #expect(Pixels(ordinary.images[0]).bytes == Pixels(expected).bytes)

        let fit = Resting.Fit(foot: foot, at: CGPoint(x: 76.5, y: 146), height: 280, ratio: 2)
        let festive = IconFrames(images: Array(repeating: source, count: 7), durations: [], scale: 1)
        let day = try #require(Resting.loop(festive, side: 152, scale: 2, fit: fit, drawingsOnly: true))
        let dressed = figure(152, foot: fit.at, scale: 1)
        #expect(Pixels(day.images[0]).bytes == Pixels(dressed).bytes)
    }

    @Test func armsMoveWithoutGrowing() throws {
        let poses = IconFrames(images: [figure(500, foot: foot, scale: 2)], durations: [], scale: 1)
        let fit = Resting.Fit(foot: foot, at: CGPoint(x: 76.5, y: 146), height: 280, ratio: 2)
        let loop = try #require(Resting.loop(poses, side: 152, scale: 2, fit: fit))
        // The belt is at row 146 − 0.24 × 140 = 112.4. Every sample from row 113 down must stay put.
        let below = (113 * 152 * 4)..., still = Pixels(loop.images[0])
        var farthest = 0.0, highest = 0.0, previous = (arm: 0.0, shoulder: 0.0, head: 0.0)
        for image in loop.images {
            let pixels = Pixels(image)
            #expect(pixels.bytes[below].elementsEqual(still.bytes[below]))
            func width(_ range: Range<Int>, _ y: Int) -> Double { Double(range.reduce(0) { $0 + pixels[$1, y].a }) / 255 }
            func height(_ x: Int, _ range: Range<Int>) -> Double { Double(range.reduce(0) { $0 + pixels[x, $1].a }) / 255 }
            let left = width(0..<40, 90), right = width(113..<152, 90)
            #expect(abs(width(0..<53, 90) - 10) <= 0.25 && abs(width(100..<152, 90) - 10) <= 0.25)
            #expect(abs(width(0..<152, 30) - 65) <= 0.25 && abs(height(90, 0..<70) - 54) <= 0.25)
            let shoulder = height(90, 65..<80), head = height(90, 0..<6)
            #expect(abs(left - right) < 0.01)
            #expect(max(abs(left - previous.arm), abs(shoulder - previous.shoulder), abs(head - previous.head)) <= 0.15)
            previous = (left, shoulder, head)
            farthest = max(farthest, left)
            highest = max(highest, shoulder)
        }
        #expect((1.7...1.9).contains(farthest) && (1.4...1.6).contains(highest))
    }

    /// Never two within two seconds, also where the minute starts over, and never the same minute twice.
    @Test func blinksWhenChanceHasIt() {
        var gaps: [Double] = [], minutes: Set<[Resting.Moment]> = []
        for seed in 0..<60 as Range<UInt64> {
            var dice = Dice(seed: seed)
            let moments = Resting.moments(using: &dice), count = moments.count
            minutes.insert(moments)
            #expect(Double(count) == Resting.length * Resting.rate && moments[0].eyes == 0 && moments[count - 1].eyes == 0)
            let starts = moments.indices.filter { moments[$0].eyes == 1 && moments[($0 + count - 1) % count].eyes == 0 }
            for (n, start) in starts.enumerated() {
                #expect(moments[start..<start + 5].map(\.eyes) == [1, 2, 2, 1, 1] && Set(moments[start..<start + 5].map(\.air)).count == 1)
                let next = n + 1 < starts.count ? starts[n + 1] : starts[0] + count
                gaps.append(Double(next - start - 5) / Resting.rate)
            }
            #expect((6...20).contains(starts.count), "\(starts.count) in a minute")
        }
        #expect(minutes.count == 60)
        #expect(gaps.min()! >= Resting.open && gaps.max()! < 15, "\(gaps.min()!) to \(gaps.max()!)")
        // Some soon after the last one, some late. Most come at the next breath.
        let sorted = gaps.sorted()
        #expect(sorted[sorted.count / 10] < 3.2 && sorted[sorted.count * 9 / 10] > 6, "no fixed beat")
    }

    @Test func rhythm() throws {
        var dice = Dice(seed: 1)
        let air = Resting.moments(using: &dice).map(\.air), breaths = air.split(separator: 0)
        #expect(air.first == 0 && air.last == 0)
        #expect(zip(air, air.dropFirst()).allSatisfy { abs($0 - $1) <= 1 })
        #expect((12...14).contains(Double(breaths.count) * 60 * Resting.rate / Double(air.count)))
        for breath in breaths {
            let full = try #require(breath.max())
            #expect(breath.reversed().prefix(while: { $0 < full }).count > breath.prefix(while: { $0 < full }).count)
        }
    }
}
