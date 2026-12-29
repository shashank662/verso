import AppKit
import Testing
@testable import VersoUI

/// The body of one drawing over the next, and the time an arm gets for its way.
@Suite struct AligningTests {
    /// A figure with a head, a trunk, legs and one arm, drawn at a given size and place.
    private func figure(scale: Double = 1, x: Double = 0, arm up: Bool = false) -> CGImage {
        let pen = CGContext(data: nil, width: 240, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pen.translateBy(x: 120 + x, y: 10)
        pen.scaleBy(x: scale, y: scale)
        func box(_ hex: UInt32, _ rect: CGRect) {
            pen.setFillColor(CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1))
            pen.fill(rect)
        }
        box(0x222244, CGRect(x: -25, y: 0, width: 18, height: 50)); box(0x222244, CGRect(x: 7, y: 0, width: 18, height: 50))
        box(0x884422, CGRect(x: -30, y: 50, width: 60, height: 70))
        box(0xEEC8A0, CGRect(x: -35, y: 120, width: 70, height: 60)); box(0x111111, CGRect(x: -30, y: 145, width: 60, height: 12)); box(0xDDDDEE, CGRect(x: -38, y: 178, width: 76, height: 30))
        box(0x884422, up ? CGRect(x: 30, y: 105, width: 60, height: 14) : CGRect(x: 30, y: 50, width: 14, height: 60))
        return pen.makeImage()!
    }

    @Test func aStepAndASize() {
        let height = 260.0
        for (scale, x) in [(0.86, 14.0), (1.0, -20), (1.12, 0), (0.92, -9)] {
            let found = Alignment.between(figure(arm: false), figure(scale: scale, x: x, arm: true))
            // The feet stand ten points above the edge, so a smaller figure also has to come down a little.
            #expect(abs(found.way.scale - scale) < 0.02 && abs(found.way.x * height - x) < 3 && abs(found.way.y * height - 10 * (1 - scale)) < 3.5, "\(scale) \(x): \(found)")
            #expect(found.rest < 20)
            #expect(!Alignment.between(figure(), figure(scale: scale, x: x * 2)).isCalm, "the whole figure somewhere else")
        }
    }

    @Test func nothingToAlign() {
        #expect(Alignment.between(figure(), figure()) == .init(way: .none, rest: 0, moved: 0))
        // Only the arm moves. Then the body stays exactly where it is.
        let arm = Alignment.between(figure(), figure(arm: true))
        #expect(arm.way == .none && arm.moved > 0.07, "one arm is enough: \(arm.moved)")
        #expect(Alignment.between(figure(arm: true), figure()).moved > 0.07)
        // A photo has edges, and they stay where they are.
        let photo = figure(), pen = CGContext(data: nil, width: 240, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pen.setFillColor(CGColor(srgbRed: 0.4, green: 0.6, blue: 0.5, alpha: 1)); pen.fill(CGRect(x: 0, y: 0, width: 240, height: 260)); pen.draw(photo, in: CGRect(x: 0, y: 0, width: 240, height: 260))
        let near = pen.makeImage()!
        pen.fill(CGRect(x: 0, y: 0, width: 240, height: 260)); pen.draw(photo, in: CGRect(x: 20, y: 0, width: 200, height: 217))
        let far = Alignment.between(near, pen.makeImage()!)
        #expect(far.way == .none && far.moved > 0 && far.rest > 0)
        pen.setFillColor(CGColor(srgbRed: 0.9, green: 0.5, blue: 0.1, alpha: 1)); pen.fill(CGRect(x: 0, y: 0, width: 240, height: 260))
        #expect(!Alignment.between(near, pen.makeImage()!).isCalm, "another photo altogether")
        let empty = CGContext(data: nil, width: 240, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        #expect(Alignment.between(empty, figure()).way == .none && Alignment.between(figure(), empty).way == .none)
    }

    /// Half way from either side is the same place.
    @Test func bothSidesMeet() {
        let way = Alignment(scale: 0.8, x: 0.1, y: -0.05), size = CGSize(width: 240, height: 260), point = CGPoint(x: 90, y: 200)
        for part in [0.0, 0.25, 0.5, 1] {
            let left = point.applying(way.transform(part, size)), right = point.applying(way.transform(1, size)).applying(way.inverse(part, size))
            #expect(abs(left.x - right.x) < 0.0001 && abs(left.y - right.y) < 0.0001)
        }
    }

    @Test(arguments: [false, true]) func aSwingHasItsTime(isFine: Bool) throws {
        for beats in [[0.3], Pose.strike.beats, Array(repeating: 0.08, count: 14)] {
            for rounds: Int? in [1, 2, nil] {
                let line = Timeline.move(beats, rounds: rounds, swing: .init(out: 0.3, back: 0.25, isFine: isFine)), n = beats.count, all = line.first + line.again + line.end
                func time(_ steps: [Timeline.Step], _ from: Int, _ to: Int) -> Double { steps.filter { $0.picture.sixteenth != 0 && $0.picture.from == from && $0.picture.to == to }.map(\.seconds).reduce(0, +) }
                #expect(abs(time(line.first, 0, 1) - 0.3) < 0.000001 && abs(time(line.end, n, 0) - 0.25) < 0.000001)
                #expect(all.allSatisfy { $0.seconds > 0 })
                #expect(line.first.first?.picture == .init(0) && line.end.last?.picture == .init(0) && line.beats == beats)
                // Every drawing is there, and on the way from one to the next it never goes back.
                #expect(Set(all.filter { $0.picture.sixteenth == 0 }.map(\.picture.from)) == Set(0...n))
                func goesOn(_ a: Timeline.Picture, _ b: Timeline.Picture) -> Bool { a.from != b.from || a.to != b.to || a == b || a.sixteenth < b.sixteenth }
                #expect(zip(all, all.dropFirst()).allSatisfy { goesOn($0.picture, $1.picture) })
                // The beats keep their length. Only the way out and back is longer: the middle of it is where they used to begin and end.
                func part(_ beat: Double) -> Double { min(0.14, isFine ? max(0.3 * beat, min(0.45 * beat, (beat - 1.0 / 60) / 2)) : 0.3 * beat) }
                let half = part(min(0.3, beats[0])), last = part(min(0.3, beats[n-1]))
                // Every drawing gets at least one refresh, wherever there is time for it.
                if isFine { #expect(all.filter { $0.picture.sixteenth == 0 }.allSatisfy { $0.seconds > 0.0166 }) }
                #expect(abs(line.lead - (1.0 / 60 + 0.3 - half)) < 0.000001)
                let whole: Double = beats.reduce(0, +), expected: Double = whole + 2.0 / 60 + 0.3 - half + 0.25 - last
                #expect(abs(line.length(rounds: 1) - expected) < 0.000001)
                let again: Double = line.again.map(\.seconds).reduce(0, +)
                if rounds != 1 { #expect(abs(again - whole) < 0.000001) }
                #expect(try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(line)) == line)
            }
        }
        // Slow at both ends.
        let steps = Timeline.move([0.3, 0.3], rounds: 1, swing: .init(out: 0.3, back: 0.3)).first.filter { $0.picture.from == 0 && $0.picture.sixteenth != 0 }.map(\.seconds)
        #expect(steps.count == 7 && steps[0] > steps[3] && steps[6] > steps[3])
        // Twice as many, and never one that is shown for longer than two refreshes and a half.
        let fine = Timeline.move(Array(repeating: 0.08, count: 14), rounds: 1, swing: .init(out: 0.3, back: 0.3, isFine: true))
        #expect((fine.first + fine.end).allSatisfy { $0.seconds < 0.042 })
    }
}
