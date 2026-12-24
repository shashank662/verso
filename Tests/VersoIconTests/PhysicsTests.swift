import CoreGraphics
import QuartzCore
import Foundation
import Testing
@testable import VersoUI

/// How things move, without a screen.
@Suite struct PhysicsTests {
    static let springs: [Physics.Spring] = [.smooth, .quick, .lively, .loose, .init(response: 0.8, damping: 0.05), .init(response: 0.1, damping: 1)]

    // MARK: Springs

    /// The exact solution against a simulation in very small steps.
    @Test(arguments: springs) func springsObeyTheirEquation(_ spring: Physics.Spring) {
        let w = 2 * Double.pi / spring.response
        for (start, speed) in [(100.0, 0.0), (0, 800), (-60, 1500), (40, -900)] {
            var x = start, v = speed, step = 0.000_02, time = 0.0
            while time < 1.2 {
                // Half a step of speed, a whole one of place, the other half of speed.
                func pull(_ x: Double, _ v: Double) -> Double { -w * w * x - 2 * spring.damping * w * v }
                v += pull(x, v) * step / 2; x += v * step; v += pull(x, v) * step / 2
                time += step
            }
            step = time
            let exact = spring.state(offset: start, velocity: speed, after: step)
            #expect(abs(exact.offset - x) < 0.05, "\(spring) from \(start) at \(speed): \(exact.offset) and \(x)")
            #expect(abs(exact.velocity - v) < 1.5)
        }
    }

    @Test(arguments: springs) func springsComeToRest(_ spring: Physics.Spring) {
        for time in [20.0, 60, 1e9, .infinity] {
            let end = spring.state(offset: 500, velocity: 9000, after: time)
            #expect(end.offset.isFinite && end.velocity.isFinite)
            if spring.damping > 0.1 { #expect(abs(end.offset) < 0.01 && abs(end.velocity) < 0.1, "\(spring) after \(time): \(end)") }
        }
        let now = spring.state(offset: 12, velocity: 34, after: 0)
        #expect(abs(now.offset - 12) < 1e-9 && abs(now.velocity - 34) < 1e-9, "it starts where it is")
        let before = spring.state(offset: 12, velocity: 34, after: -5)
        #expect(abs(before.offset - 12) < 1e-9, "a clock that runs backwards does no harm")
    }

    @Test func aSmoothSpringNeverOvershoots() {
        for i in 0...400 { #expect(Physics.Spring.smooth.state(offset: 100, velocity: 0, after: Double(i) / 200).offset >= -1e-9) }
    }

    @Test(arguments: springs) func theSpeedForADistanceIsRight(_ spring: Physics.Spring) {
        let speed = spring.speed(reaching: 40)
        let farthest = (0...8000).map { spring.state(offset: 0, velocity: speed, after: Double($0) / 4000).offset }.max() ?? 0
        #expect(abs(farthest - 40) < 0.05, "\(spring) went \(farthest)")
    }

    // MARK: Slowing down

    @Test func slowsDownLikeAScrollView() {
        // What is left after a millisecond, a tenth and half a second, by Apple's own constant. Friction takes a few points at most.
        for (seconds, left) in [(0.001, 0.998), (0.1, pow(0.998, 100)), (0.5, pow(0.998, 500))] {
            let speed = Physics.thrown(3000, after: seconds).velocity
            #expect(speed <= 3000 * left && speed > 3000 * left - Physics.friction, "\(seconds): \(speed)")
        }
        // UIKit's well-known answer for where a flick ends: v/1000 · d/(1−d). This one stops a little earlier.
        for speed in [400.0, 1000, 3000] { let far = Physics.throwDistance(speed), apple = speed / 1000 * 0.998 / 0.002; #expect(far < apple && far > apple * 0.8, "\(speed): \(far) of \(apple)") }
    }

    @Test func comesToAStop() {
        for speed in [-4000.0, -200, 5, 900, 7000] {
            let time = Physics.throwTime(speed), end = Physics.thrown(speed, after: time), later = Physics.thrown(speed, after: time + 100), before = Physics.thrown(speed, after: time - 0.02)
            #expect(abs(end.velocity) < 1e-9 && later.distance == end.distance && later.velocity == end.velocity, "and stays there")
            #expect(abs(before.velocity) < 3, "gently: \(before.velocity)")
            #expect(time < 3 && (end.distance < 0) == (speed < 0) && Physics.throwDistance(speed) == end.distance)
        }
        #expect(Physics.throwTime(0) == 0 && Physics.throwDistance(0) == 0)
    }

    @Test func puttingDownIsNotThrowing() {
        #expect(Physics.throwing(CGVector(dx: 100, dy: -90)) == .zero)
        #expect(Physics.throwing(.zero) == .zero)
        let slow = Physics.throwing(CGVector(dx: Physics.placingSpeed + 1, dy: 0))
        #expect(slow.dx > 0 && slow.dx < 2, "no jump at the point where throwing begins")
        let fast = Physics.throwing(CGVector(dx: 3000, dy: -4000))
        #expect(abs(fast.dx / fast.dy - 3000.0 / -4000) < 1e-9, "the direction stays")
        #expect(abs(hypot(fast.dx, fast.dy) - (5000 - Physics.placingSpeed)) < 1e-6)
        let wild = Physics.throwing(CGVector(dx: 1e6, dy: 0))
        #expect(wild.dx <= 9000)
    }

    // MARK: Edges

    @Test func stretchesLessAndLess() {
        var last = 0.0, lastGain = Double.infinity
        for pulled in stride(from: 5.0, through: 400, by: 5) {
            let far = Physics.rubberBand(pulled, dimension: 76), gain = far - last
            #expect(far > last && far < 76 && gain < lastGain)
            #expect(Physics.rubberBand(-pulled, dimension: 76) == -far)
            (last, lastGain) = (far, gain)
        }
        #expect(Physics.rubberBand(10, dimension: 0) == 0)
        #expect(Physics.rubberBand(50, in: 0...100, dimension: 76) == 50 && Physics.rubberBand(0, in: 0...100, dimension: 76) == 0)
    }

    @Test func canBeCaughtPastAnEdgeWithoutAJump() {
        for place in stride(from: -70.0, through: 170, by: 3.7) {
            let pulled = Physics.unstretched(place, in: 0...100, dimension: 76)
            #expect(abs(Physics.rubberBand(pulled, in: 0...100, dimension: 76) - place) < 0.001, "\(place)")
        }
        #expect(Physics.unstretched(-5000, in: 0...100, dimension: 76).isFinite)
    }

    // MARK: Gliding

    private func fly(_ glide: Glide, rate: Double = 120, seconds: Double = 12) -> (glide: Glide, places: [Double], time: Double) {
        var glide = glide, places = [glide.value], time = 0.0
        while !glide.isAtRest, time < seconds { time += 1 / rate; glide.advance(to: time); places.append(glide.value) }
        return (glide, places, time)
    }

    @Test func glidesAndStops() {
        let start = Glide(500, velocity: 600, in: 0...2000), (end, places, time) = fly(start)
        #expect(abs(end.value - start.destination) < 0.01, "stops where it said it would: \(end.value), \(start.destination)")
        #expect(zip(places, places.dropFirst()).allSatisfy { $0 <= $1 }, "never backwards")
        let steps = zip(places, places.dropFirst()).map { $1 - $0 }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 >= $1 - 1e-9 }, "slower with every frame")
        #expect(time < 3)
    }

    @Test(arguments: [-9000.0, -2500, -400, 0, 400, 2500, 9000]) func alwaysEndsInside(_ speed: Double) {
        for value in [-60.0, 0, 3, 700, 1650, 1652, 1720] {
            for rate in [120.0, 60, 30, 3] {
                let (end, places, time) = fly(Glide(value, velocity: speed, in: 0...1652, overshoot: 38), rate: rate, seconds: 20)
                #expect(end.isAtRest && end.value > -0.5 && end.value < 1652.5, "from \(value) at \(speed): \(end.value) after \(time)")
                let highest = places.max() ?? 0, lowest = places.min() ?? 0
                #expect(lowest >= min(-39, value - 39) && highest <= max(1652 + 39, value + 39), "it never flies far past the edge: \(lowest) \(highest)")
            }
        }
    }

    /// The same throw looks the same on every screen, also after a hiccup.
    @Test func framesDoNotChangeTheFlight() {
        func place(at time: Double, rate: Double) -> Double {
            var glide = Glide(100, velocity: -900, in: 0...1000)
            for i in 1...max(1, Int((time * rate).rounded())) { glide.advance(to: Double(i) / rate) }
            return glide.value
        }
        for time in [0.1, 0.2, 0.5, 1] { #expect(abs(place(at: time, rate: 120) - place(at: time, rate: 60)) < 2.5, "\(time): \(place(at: time, rate: 120)) \(place(at: time, rate: 60))") }
    }

    @Test func canBeSentToOnePlace() {
        let (end, places, _) = fly(Glide(900, velocity: 0, in: 100...100, overshoot: 40))
        #expect(abs(end.value - 100) < 0.5 && (places.min() ?? 0) > 100 - 41)
        #expect(Glide(900, velocity: 300, in: 100...100).destination == 100)
    }

    // MARK: Changing course

    @Test func keepsItsSpeedWhenItIsSentSomewhereElse() {
        var x = Sprung(0, spring: .smooth)
        x.aim(at: 400, now: 0)
        x.advance(to: 0.12)
        let (place, speed) = (x.value, x.velocity)
        #expect(place > 10 && speed > 500)
        x.aim(at: -200, now: 0.12)
        #expect(x.value == place && x.velocity == speed, "nothing changes at that moment")
        x.advance(to: 0.125)
        #expect(x.value > place, "it still goes the old way for a moment")
        x.advance(to: 3)
        #expect(x.isAtRest() && abs(x.value + 200) < 0.2)
    }

    // MARK: The hand

    @Test func feelsHowFastAHandIs() {
        var hand = HandSpeed()
        for i in 0...20 { hand.add(CGPoint(x: Double(i) * 10, y: -Double(i) * 5), at: 100 + Double(i) * 0.01) }
        let speed = hand.velocity(at: 100.2)
        #expect(abs(speed.dx - 1000) < 1 && abs(speed.dy + 500) < 1)
        #expect(hand.velocity(at: 100.4) == .zero, "held still before letting go")
        #expect(hand.velocity(at: 100.25).dx < 500, "and slower and slower on the way there")
        #expect(HandSpeed().velocity(at: 1) == .zero)
        var once = HandSpeed(); once.add(.zero, at: 5)
        #expect(once.velocity(at: 5) == .zero)
        var twice = HandSpeed(); twice.add(.zero, at: 5); twice.add(CGPoint(x: 500, y: 0), at: 5)
        #expect(twice.velocity(at: 5) == .zero, "two places at the same moment are no speed")
        hand.forget()
        #expect(hand.velocity(at: 100.2) == .zero)
    }

    // MARK: Displays

    @Test func knowsHowFarItMayGo() {
        let laptop = CGRect(x: 0, y: 0, width: 1728, height: 1117), right = CGRect(x: 1728, y: 200, width: 1920, height: 1080), above = CGRect(x: 100, y: 1117, width: 1200, height: 800)
        func icon(_ x: Double, _ y: Double) -> CGRect { CGRect(x: x, y: y, width: 76, height: 76) }
        #expect(Placement.room(around: icon(900, 400), displays: [laptop]) == laptop)
        #expect(Placement.room(around: icon(900, 400), displays: [laptop, right]).maxX == 3648, "the way to the other display is open")
        #expect(Placement.room(around: icon(900, 60), displays: [laptop, right]).maxX == 1728, "but not where there is none")
        #expect(Placement.room(around: icon(900, 170), displays: [laptop, right]).maxX == 1728, "and not where it would only half fit")
        #expect(Placement.room(around: icon(500, 700), displays: [laptop, right, above]).maxY == 1917)
        #expect(Placement.room(around: icon(20, 700), displays: [laptop, right, above]).maxY == 1117)
        // Half over the border, the hand decides where it is.
        #expect(Placement.room(around: icon(1700, 400), hand: CGPoint(x: 1740, y: 430), displays: [laptop, right]) == CGRect(x: 0, y: 200, width: 3648, height: 1080))
        #expect(Placement.room(around: icon(9000, 9000), displays: [laptop, right]).width > 0)
        #expect(Placement.room(around: icon(1, 2), displays: []) == icon(1, 2))
    }

    // MARK: Speech bubbles

    @Test func bubblesGoOverTheHead() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1084), size = CGSize(width: 300, height: 140)
        let middle = Placement.speech(size: size, speaker: CGRect(x: 800, y: 300, width: 60, height: 76), in: screen)
        #expect(middle.side == .below && middle.box.minY > 376 && abs(middle.box.midX - 830) < 1 && middle.tip == CGPoint(x: 830, y: 378))
        let top = Placement.speech(size: size, speaker: CGRect(x: 800, y: 1000, width: 60, height: 76), in: screen)
        #expect(top.side == .above && top.box.maxY < 1000, "under the feet when there is no room above")
    }

    @Test func bubblesStayOnScreenAndPointAtTheSpeaker() {
        for screen in [CGRect(x: 0, y: 0, width: 1728, height: 1084), CGRect(x: -1280, y: 200, width: 1280, height: 720), CGRect(x: 0, y: 25, width: 800, height: 500)] {
            for size in [CGSize(width: 300, height: 60), CGSize(width: 300, height: 180), CGSize(width: 340, height: 330)] {
                for x in stride(from: 0.0, through: 1, by: 0.1) {
                    for y in stride(from: 0.0, through: 1, by: 0.1) {
                        let speaker = CGRect(x: screen.minX + x * (screen.width - 60), y: screen.minY + y * (screen.height - 76), width: 60, height: 76)
                        let busy: CGRect? = Int(x * 10) % 2 == 0 ? Placement.frame(size: CGSize(width: 470, height: 640), beside: speaker, in: screen) : nil
                        let spot = Placement.speech(size: size, speaker: speaker, in: screen, avoiding: busy)
                        #expect(screen.contains(spot.box), "\(spot) for \(speaker) in \(screen)")
                        if screen.height > 700 { #expect(!spot.box.intersects(speaker), "it never covers the speaker: \(spot) \(speaker)") }
                        // The tail starts somewhere on the edge it belongs to.
                        let along = spot.side == .below || spot.side == .above ? (spot.box.minX...spot.box.maxX).contains(spot.tip.x) : (spot.box.minY...spot.box.maxY).contains(spot.tip.y)
                        #expect(along, "\(spot) for \(speaker)")
                    }
                }
            }
        }
    }

    @Test func bubblesLeaveThePanelFree() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1084), speaker = CGRect(x: 1580, y: 200, width: 60, height: 76)
        let panel = Placement.frame(size: CGSize(width: 470, height: 640), beside: speaker, in: screen)
        let spot = Placement.speech(size: CGSize(width: 300, height: 140), speaker: speaker, in: screen, avoiding: panel)
        #expect(!spot.box.intersects(panel) && spot.side == .above, "\(spot)")
        // With the Dock in the way underneath, it moves to the side and as far down as it has to.
        let low = CGRect(x: 1400, y: 163, width: 55, height: 70), over = CGRect(x: 1003, y: 242, width: 470, height: 640), dock = CGRect(x: 0, y: 80, width: 1728, height: 1004)
        let beside = Placement.speech(size: CGSize(width: 248, height: 98), speaker: low, in: dock, avoiding: over)
        #expect(!beside.box.intersects(over) && beside.side == .right && dock.contains(beside.box) && !beside.box.intersects(low), "\(beside)")
    }

    @Test(arguments: [Balloon.Side.below, .above, .left, .right]) @MainActor func theTailEndsAtTheMouth(_ side: Balloon.Side) {
        let box = CGRect(x: 26, y: 26, width: 300, height: 120)
        let tip = switch side { case .below: CGPoint(x: 200, y: 12); case .above: CGPoint(x: 200, y: 160); case .left: CGPoint(x: 12, y: 80); case .right: CGPoint(x: 340, y: 80) }
        let path = Balloon.outline(box, corner: 16, side: side, tip: tip), around = path.boundingBoxOfPath
        #expect(path.contains(CGPoint(x: box.midX, y: box.midY)) && !path.isEmpty)
        #expect(around.union(CGRect(origin: tip, size: .zero)).insetBy(dx: -0.01, dy: -0.01).contains(around) && around.contains(box.insetBy(dx: 0.5, dy: 0.5)))
        #expect(abs(around.minX - min(box.minX, tip.x)) < 0.01 && abs(around.maxX - max(box.maxX, tip.x)) < 0.01 && abs(around.minY - min(box.minY, tip.y)) < 0.01 && abs(around.maxY - max(box.maxY, tip.y)) < 0.01, "\(around)")
        // Far off to the side, the tail still leaves the box between its corners.
        for far in [-900.0, 0, 330, 4000] {
            let odd = side == .below || side == .above ? CGPoint(x: far, y: tip.y) : CGPoint(x: tip.x, y: far)
            #expect(Balloon.outline(box, corner: 16, side: side, tip: odd).contains(CGPoint(x: box.midX, y: box.midY)))
        }
    }

    // MARK: Moving a figure

    @Test @MainActor func jumpsAndTalkEndWhereTheyBegan() throws {
        for animation in [Hop.animation(height: 10, foot: CGPoint(x: 1, y: -30))] + [0.2, 0.5, 1.7, 2.4].map({ Talking.animation(for: $0, foot: CGPoint(x: 1, y: -30)) }) {
            let values = try #require(animation.values as? [NSValue]), times = try #require(animation.keyTimes).map(\.doubleValue)
            #expect(values.count == times.count && animation.timingFunctions?.count == values.count - 1)
            #expect(times.first == 0 && abs((times.last ?? 0) - 1) < 1e-9 && zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
            for end in [values[0], values[values.count - 1]] {
                let m = end.caTransform3DValue
                #expect(abs(m.m11 - 1) < 1e-9 && abs(m.m22 - 1) < 1e-9 && abs(m.m12) < 1e-9 && abs(m.m41) < 1e-9 && abs(m.m42) < 1e-9)
            }
            // While the feet are on the ground they stay on their spot.
            for value in values { let m = value.caTransform3DValue; #expect(m.m11.isFinite && m.m22 > 0.8 && m.m22 < 1.2) }
        }
        let talk = Talking.animation(for: 1.4, foot: CGPoint(x: 3, y: -34))
        for value in try #require(talk.values as? [NSValue]) {
            let m = value.caTransform3DValue
            #expect(abs(3 * m.m11 - 34 * m.m21 + m.m41 - 3) < 1e-6 && abs(3 * m.m12 - 34 * m.m22 + m.m42 + 34) < 1e-6, "the feet do not slide")
        }
        #expect(talk.duration > 1.3 && talk.duration < 1.9)
    }

    @Test(arguments: Pose.allCases) @MainActor func everyMoveIsWhole(_ pose: Pose) throws {
        guard let move = Choreography.of(pose) else { #expect([.idle, .speaking, .listening, .held, .doze].contains(pose)); return }
        let durations = pose.beats.isEmpty ? Array(repeating: 0.14, count: 6) + [0.45] : pose.beats, length = durations.reduce(0, +), foot = CGPoint(x: 2, y: -36)
        let animation = move.animation(durations: durations, height: 72, foot: foot)
        let values = try #require(animation.values as? [NSValue]).map(\.caTransform3DValue), times = try #require(animation.keyTimes).map(\.doubleValue)
        #expect(values.count == times.count && animation.timingFunctions?.count == values.count - 1 && abs(animation.duration - length) < 1e-9)
        #expect(times.first == 0 && times.last == 1 && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }, "\(pose): \(times)")
        #expect(CATransform3DIsIdentity(values[0]) || abs(values[0].m22 - 1) < 1e-9, "it starts as it stands")
        #expect(abs((values.last?.m22 ?? 0) - 1) < 1e-9 && abs(values.last?.m41 ?? 1) < 1e-9 && abs(values.last?.m42 ?? 1) < 1e-9, "and ends the same way")
        for key in move.keys {
            #expect(key.pose.y >= 0 && key.pose.y < 0.5 && abs(key.pose.x) < 0.25 && abs(key.pose.stretch) <= 0.16 && abs(key.pose.turn) < 10, "\(pose) at \(key.at): \(key.pose)")
        }
        // Without a screen it is worked out in another way, which has to come to the same. Between the keys it stays in the room it asked for.
        for (time, value) in zip(times, values).dropFirst().dropLast() {
            let drawn = move.transform(at: time * length - 1e-7, durations: durations, height: 72, foot: foot)
            #expect(abs(drawn.m41 - value.m41) < 0.05 && abs(drawn.m42 - value.m42) < 0.05 && abs(drawn.m22 - value.m22) < 0.001 && abs(drawn.m12 - value.m12) < 0.001, "\(pose) at \(time)")
        }
        let room = move.room(height: 72), picture = CGRect(x: -30, y: -38, width: 60, height: 76)
        let stage = CGRect(x: picture.minX - room.left, y: picture.minY - room.bottom, width: picture.width + room.left + room.right, height: picture.height + room.top + room.bottom)
        for i in 0...200 {
            let now = picture.applying(CATransform3DGetAffineTransform(move.transform(at: length * Double(i) / 200, durations: durations, height: 72, foot: foot)))
            #expect(stage.contains(now), "\(pose) leaves its stage: \(now) in \(stage)")
        }
    }

    @Test func curvesAreWhatTheySay() {
        // Half of a parabola each, which is what gravity does.
        for time in stride(from: 0.05, to: 1, by: 0.05) {
            #expect(abs(Choreography.Curve.up.value(at: time) - (1 - (1 - time) * (1 - time))) < 0.012, "\(time)")
            #expect(abs(Choreography.Curve.down.value(at: time) - time * time) < 0.012, "\(time)")
        }
        #expect(Choreography.Curve.snap.value(at: 0.25) > 0.75 && Choreography.Curve.snap.value(at: 1) > 0.999 && Choreography.Curve.soft.value(at: 0) < 0.001)
    }
}
