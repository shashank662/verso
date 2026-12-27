import AppKit
import QuartzCore

/// How things move here, after Apple's "Designing Fluid Interfaces": they follow the hand exactly, keep its speed when it lets
/// go, slow down exponentially, stretch at the edges, and can be caught again at any moment.
enum Physics {
    /// A spring, described the way Apple does: how long it takes to respond, and how much it bounces (1 is not at all).
    /// Solved exactly instead of step by step, so it looks the same at any frame rate and cannot blow up after a hiccup.
    struct Spring: Sendable, Equatable {
        var response: Double, damping: Double

        /// For things that move by themselves. Settles without bouncing.
        static let smooth = Spring(response: 0.36, damping: 1)
        /// For fading, which should be over before the movement is.
        static let quick = Spring(response: 0.2, damping: 1)
        /// For things a hand has just let go of. A hint of a bounce shows that there was speed in it.
        static let lively = Spring(response: 0.42, damping: 0.78)
        /// For small things that swing.
        static let loose = Spring(response: 0.55, damping: 0.38)

        private var pace: Double { 2 * .pi / response }

        /// Distance to the target and speed, `time` seconds after starting `offset` away from it with `velocity`.
        func state(offset x: Double, velocity v: Double, after time: Double) -> (offset: Double, velocity: Double) {
            let w = pace, t = min(max(0, time), 60)
            if damping < 0.9999 {
                let d = w * (1 - damping * damping).squareRoot(), a = damping * w, b = (v + a * x) / d
                let e = exp(-a * t), c = cos(d * t), s = sin(d * t)
                return (e * (x * c + b * s), e * ((b * d - a * x) * c - (x * d + a * b) * s))
            }
            let b = v + w * x, e = exp(-w * t)
            return (e * (x + b * t), e * (b - w * (x + b * t)))
        }

        /// The speed that carries something exactly this far past the target before the spring turns it round.
        func speed(reaching distance: Double) -> Double {
            if damping > 0.9999 { return distance * pace * M_E }
            let bend = (1 - damping * damping).squareRoot()
            return distance * pace * exp(damping / bend * acos(damping))
        }
    }

    /// The slowdown of a scroll view: what is left of the speed after each millisecond.
    static let decelerationRate = 0.998
    /// Speed falls to a third in this many seconds, over and over.
    static let decelerationTime = -1 / (1000 * log(decelerationRate))

    /// An exponential slowdown never quite ends. Windows move by whole points, so its last second would be a crawl with visible
    /// ticks. A little dry friction, this much speed, brings things to a stop instead, and is not felt before that.
    static let friction = 30.0

    /// How long something thrown with this speed is on its way, and how far it gets.
    static func throwTime(_ velocity: Double) -> Double { decelerationTime * log(1 + abs(velocity) / friction) }
    static func throwDistance(_ velocity: Double) -> Double { thrown(velocity, after: .infinity).distance }
    static func thrown(_ velocity: Double, after time: Double) -> (distance: Double, velocity: Double) {
        let time = min(max(0, time), throwTime(velocity)), speed = abs(velocity) + friction, left = exp(-time / decelerationTime), way = velocity < 0 ? -1.0 : 1
        return (way * (speed * decelerationTime * (1 - left) - friction * time), way * (speed * left - friction))
    }

    /// Slower than this, a hand is putting something down and not throwing it. It stays exactly where it was put.
    static let placingSpeed = 160.0
    /// What a throw is worth. Starts at nothing, so there is no speed at which things suddenly fly off.
    static func throwing(_ hand: CGVector) -> CGVector {
        let speed = hypot(hand.dx, hand.dy)
        guard speed > placingSpeed else { return .zero }
        let kept = min(speed - placingSpeed, 9000) / speed
        return CGVector(dx: hand.dx * kept, dy: hand.dy * kept)
    }

    /// How far something follows when it is pulled `distance` past an edge: easily at first, then less and less.
    static func rubberBand(_ distance: Double, dimension: Double) -> Double {
        guard dimension > 0 else { return 0 }
        let pulled = abs(distance)
        return (distance < 0 ? -1 : 1) * (1 - 1 / (pulled * 0.55 / dimension + 1)) * dimension
    }

    /// How far something was really pulled if this is where it went.
    static func unstretched(_ value: Double, in range: ClosedRange<Double>, dimension: Double) -> Double {
        func pulled(_ far: Double) -> Double { let far = min(far, dimension * 0.95); return dimension / 0.55 * far / (dimension - far) }
        if value < range.lowerBound { return range.lowerBound - pulled(range.lowerBound - value) }
        if value > range.upperBound { return range.upperBound + pulled(value - range.upperBound) }
        return value
    }

    /// Stays inside `range`, and only stretches past its ends.
    static func rubberBand(_ value: Double, in range: ClosedRange<Double>, dimension: Double) -> Double {
        if value < range.lowerBound { return range.lowerBound + rubberBand(value - range.lowerBound, dimension: dimension) }
        if value > range.upperBound { return range.upperBound + rubberBand(value - range.upperBound, dimension: dimension) }
        return value
    }
}

/// A number on a spring. It can be sent somewhere else at any time and carries on from where it is, at the speed it has.
struct Sprung {
    private(set) var value: Double, velocity = 0.0
    private(set) var target: Double
    var spring: Physics.Spring
    private var offset = 0.0, speed = 0.0, since = 0.0

    init(_ value: Double, spring: Physics.Spring = .smooth) { (self.value, target, self.spring) = (value, value, spring) }

    /// `now` is the time on the same clock that `advance` uses. `velocity` replaces the speed it has, if given.
    mutating func aim(at target: Double, now: Double, velocity: Double? = nil) {
        if let velocity { self.velocity = velocity }
        (self.target, offset, speed, since) = (target, value - target, self.velocity, now)
    }

    mutating func advance(to time: Double) {
        let now = spring.state(offset: offset, velocity: speed, after: time - since)
        (value, velocity) = (target + now.offset, now.velocity)
    }

    /// Close enough to stop: less than `slack` away, and hardly moving.
    func isAtRest(within slack: Double = 0.2) -> Bool { abs(value - target) < slack && abs(velocity) < slack * 30 }
}

/// One coordinate of something that was thrown. It glides, and once it meets an edge a spring takes over with the speed that is left.
struct Glide {
    private var caught: Sprung?
    private let from: Double, speed: Double, limit: Double
    private var time = 0.0
    private let range: ClosedRange<Double>
    private(set) var value: Double, velocity: Double

    /// `range` is where it may come to rest. It never flies more than `overshoot` past an end of it, however hard it was thrown.
    init(_ value: Double, velocity: Double, in range: ClosedRange<Double>, overshoot: Double = 40) {
        (self.value, self.velocity, from, speed, self.range) = (value, velocity, value, velocity, range)
        limit = Physics.Spring.lively.speed(reaching: overshoot)
        if !range.contains(value) { meet(value < range.lowerBound ? range.lowerBound : range.upperBound, at: 0) }
    }

    private mutating func meet(_ edge: Double, at time: Double) {
        var spring = Sprung(value, spring: .lively)
        spring.aim(at: edge, now: time, velocity: min(max(velocity, -limit), limit))
        caught = spring
    }

    /// Moves on to `time` seconds after the start.
    mutating func advance(to time: Double) {
        self.time = time
        if caught == nil {
            let now = Physics.thrown(speed, after: time)
            (value, velocity) = (from + now.distance, now.velocity)
            // Caught at the edge itself, not where the last frame happened to put it.
            if value < range.lowerBound { value = range.lowerBound; meet(value, at: time) } else if value > range.upperBound { value = range.upperBound; meet(value, at: time) }
        }
        guard caught != nil else { return }
        caught?.advance(to: time)
        (value, velocity) = (caught?.value ?? value, caught?.velocity ?? 0)
    }

    var isAtRest: Bool { caught?.isAtRest() ?? (time >= Physics.throwTime(speed)) }
    /// Where it will be in the end.
    var destination: Double { caught?.target ?? min(max(from + Physics.throwDistance(speed), range.lowerBound), range.upperBound) }
}

/// How fast a hand moves. Only the last moment counts: somebody who stops and then lets go is not throwing.
struct HandSpeed {
    private static let memory = 0.08
    private var samples: [(time: Double, point: CGPoint)] = []

    mutating func add(_ point: CGPoint, at time: Double) {
        samples.append((time, point))
        samples.removeAll { $0.time < time - Self.memory }
    }

    mutating func forget() { samples = [] }

    func velocity(at time: Double) -> CGVector {
        let recent = samples.filter { $0.time >= time - Self.memory }
        guard let first = recent.first, let last = recent.last, last.time - first.time > 0.004 else { return .zero }
        let span = max(last.time, time) - first.time
        return CGVector(dx: (last.point.x - first.point.x) / span, dy: (last.point.y - first.point.y) / span)
    }
}

/// Which way something is going, and whether it is going anywhere at all. A trembling hand is no journey, and a short rest
/// on the way is not the end of one.
struct Journey {
    /// Slower than this is standing still, in points a second.
    static let slowest = 30.0
    /// How long it has to stand still before that counts.
    static let patience = 0.28
    /// How far it has to go before it sets out, and before it turns round.
    static let start = 6.0, turning = 24.0

    /// Nil until it has gone somewhere sideways.
    private(set) var goesLeft: Bool?
    private(set) var isUnderway = false
    /// The farthest it got in its direction. A way back is measured from there.
    private var mark: Double?
    private var rest: CGPoint?
    private var movedAt = 0.0

    mutating func begin(at place: CGPoint) { self = Journey(); (mark, rest) = (place.x, place) }

    /// Every step, also those between two frames.
    mutating func pass(_ place: CGPoint) {
        guard let mark else { begin(at: place); return }
        let way = place.x - mark
        switch goesLeft {
        case nil: if abs(way) >= Self.start { goesLeft = way < 0; self.mark = place.x }
        case true?: if way < 0 { self.mark = place.x } else if way >= Self.turning { goesLeft = false; self.mark = place.x }
        case false?: if way > 0 { self.mark = place.x } else if way <= -Self.turning { goesLeft = true; self.mark = place.x }
        }
    }

    /// Something thrown goes where it was thrown. If the edge of the screen sends it back a little, it doesn't turn round for that.
    mutating func fly(speed: Double, way: Double) {
        if abs(speed) >= Self.slowest { goesLeft = speed < 0 } else if abs(way) >= Self.turning { goesLeft = way < 0 }
    }

    /// Once a frame. `time` only has to go forward.
    mutating func look(at place: CGPoint, speed: Double, isFlying: Bool, time: Double) {
        if speed >= Self.slowest { movedAt = time }
        if isUnderway {
            if time - movedAt > Self.patience { isUnderway = false; rest = place }
        } else if speed >= Self.slowest, isFlying || rest.map({ hypot(place.x - $0.x, place.y - $0.y) >= Self.start }) ?? true {
            isUnderway = true
        }
    }

    /// Caught on the way. He keeps looking where he was going until the hand decides otherwise.
    mutating func pause(at place: CGPoint) { (mark, rest, isUnderway) = (place.x, place, false) }

    mutating func end() { self = Journey() }
}

/// Runs something in step with the screen, up to 120 times a second, for exactly as long as it moves.
@MainActor
final class Motion {
    private var link: CADisplayLink?
    private var start: CFTimeInterval?
    /// Gets the seconds since the start, first as they were at the last step and then as they are now. Returns false once
    /// everything has come to rest.
    private var step: ((_ before: Double, _ now: Double) -> Bool)?
    private var finished: (() -> Void)?
    private var guardian: Timer?
    private var ticks = 0, ticksBefore = 0
    /// Seconds since the start, as of the last step.
    private(set) var time = 0.0
    var isRunning: Bool { step != nil }

    /// Nothing should move while Reduce Motion is on.
    static var isReduced: Bool { reducedForTests ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reducedForTests: Bool?
    /// How many are running at this moment. Zero whenever everything is still.
    private(set) static var running = 0

    func run(on view: NSView, _ step: @escaping (_ before: Double, _ now: Double) -> Bool, finished: @escaping () -> Void = {}) {
        stop()
        (self.step, self.finished) = (step, finished)
        Self.running += 1
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        // A display that is asleep or a window nobody can see gets no frames. Whatever was on its way goes straight to its place then,
        // so that nothing is ever left half open.
        let guardian = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(guardian, forMode: .common)
        self.guardian = guardian
    }

    private func check() {
        if ticks == ticksBefore { finish() }
        ticksBefore = ticks
    }

    @objc private func tick(_ link: CADisplayLink) {
        ticks += 1
        // Aims at when the picture will be seen, not at when it is made.
        let begin = start ?? link.timestamp
        start = begin
        advance(to: link.targetTimestamp - begin)
    }

    /// Moves on to `time` seconds after the start. Tests call this, which have no screen to wait for.
    func advance(to time: Double) {
        guard let step else { return }
        let before = self.time
        self.time = time
        guard !step(before, time) else { return }
        let finished = finished
        stop()
        finished?()
    }

    /// Straight to the end.
    func finish() { for _ in 0..<100 where isRunning { advance(to: time + 30) } }

    /// Whatever moves stays where it is.
    func stop() {
        if step != nil { Self.running -= 1 }
        link?.invalidate()
        guardian?.invalidate()
        (link, guardian, start, step, finished) = (nil, nil, nil, nil, nil)
        (time, ticks, ticksBefore) = (0, 0, 0)
    }
}
