import AppKit
import Testing
@testable import VersoUI

struct CrossingTests {
    private func act(_ count: Int, film: Bool = false, each: Double = 0.4) -> Act {
        let images = (0...count).map { shade in
            let page = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            page.setFillColor(CGColor(gray: Double(shade) / 20, alpha: 1))
            page.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            return page.makeImage()!
        }
        let times = Array(repeating: each, count: count), line = Timeline.move(times, rounds: 1)
        let frames = IconFrames(images: Array(images.dropFirst()), durations: times, scale: 2)
        let pictures = Dictionary(uniqueKeysWithValues: line.pictures.map { ($0, images[$0.from]) })
        return Act(frames: frames, frame: CGRect(x: 0, y: 0, width: 10, height: 10), stance: Stance(height: 10, bottom: 0, middle: 5), body: nil, isOneWay: false,
                   smooth: film ? Film(timeline: line, pictures: pictures) : nil)
    }

    @Test(arguments: [(7, 2), (8, 2), (14, 4), (15, 4), (16, 4), (3, 0), (30, 0)]) func theGoodbyeStartsWithTheWave(count: Int, skipped: Int) {
        for film in [false, true] {
            let whole = act(count, film: film, each: 0.09), way = Crossing.leaving(whole)
            // Pictures number zero, the figure at rest, must not come back at the end.
            #expect(way.act.frames.images.first === (film ? whole.smooth!.pictures[.init(skipped + 1)] : whole.frames.images[skipped]))
            #expect(way.act.frames.images.last === (film ? whole.smooth!.pictures[.init(count)] : whole.frames.images.last))
            #expect(abs(way.act.frames.length - Crossing.goodbye) < 0.001 && way.isDrawn && way.act.smooth == nil)
        }
    }

    /// The character pack: fourteen drawings, 3.04 seconds, and he sets off in the ninth.
    @Test func thePackLeavesToTheEnd() {
        let times = [0.26, 0.24, 0.3, 0.22, 0.24, 0.2, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.2, 0.42], usual = act(14)
        let whole = Act(frames: IconFrames(images: usual.frames.images, durations: times, scale: 2), frame: usual.frame, stance: usual.stance, body: nil, isOneWay: false)
        let shown = Crossing.leaving(whole).act.frames
        #expect(shown.images.count == 10 && zip(shown.images, usual.frames.images[4...]).allSatisfy { $0 === $1 })
        #expect(abs(shown.length - Crossing.goodbye) < 0.001)
    }

    @Test func theEntranceEndsAtRest() {
        let whole = act(7, film: true, each: 0.15), way = Crossing.arriving(whole)
        #expect(way.act.frames.images.last === whole.smooth!.pictures[.init(0)])
        #expect(abs(way.act.frames.length - Crossing.entrance) < 0.001)
        #expect(Crossing.goodbye + Crossing.entrance <= Pose.longest)
    }

    @Test(arguments: [false, true]) func aLongLoopKeepsItsPace(film: Bool) {
        let whole = act(20, film: film), own = film ? whole.smooth!.frames(whole.smooth!.timeline.first.filter { $0.picture.from >= 1 }) : whole.frames
        let shown = Crossing.arriving(whole).act.frames
        #expect(zip(shown.durations.dropLast(), own.durations).allSatisfy { abs($0 - $1) < 0.001 }, "\(shown.durations)")
        #expect(shown.images.count < own.images.count / 3 && abs(shown.length - Crossing.entrance) < 0.001)
        #expect(Crossing.leaving(whole).act.frames.images.last === whole.frames.images.last || film, "a goodbye is played to its end")
    }

    @Test func everybodyIsGoneAndThenInPlace() {
        for hangs in [false, true] {
            for leaves in [false, true] {
                let way = Crossing(act: act(1), leaves: leaves, hangs: hangs).way
                #expect(way.map(\.at) == way.map(\.at).sorted() && way.first?.at == 0 && way.last?.at == 1)
                let place = leaves ? way.first : way.last
                #expect(place == .init(at: leaves ? 0 : 1, x: 0, y: 0, size: 1, stretch: 0, opacity: 1))
                #expect((leaves ? way.last : way.first)?.opacity == 0)
            }
        }
        let still = Crossing.leaving(act(1))
        #expect(!still.isDrawn && still.act.frames.images.count == 1, "one picture makes the way by itself")
    }
}
