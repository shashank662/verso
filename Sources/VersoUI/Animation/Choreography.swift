import AppKit
import QuartzCore

/// How the whole figure moves while the few pictures of a move change.
///
/// Seven drawings in two seconds look like a flip book. The weight of a body is in what happens between them: it crouches
/// before it jumps, rises and falls like anything that is thrown, gives in when it lands, and is pushed back by a blow. All of
/// that is added here to the drawings as they are, and handed to the window server in one piece.
struct Choreography: Sendable {
    enum Curve: Sendable {
        /// Starts and ends gently.
        case soft
        /// The two halves of a jump: slower and slower on the way up, faster and faster on the way down.
        case up, down
        /// Almost there at once, and then the rest: Apple's exponential curve, for everything sudden.
        case snap

        var points: (Double, Double, Double, Double) {
            switch self { case .soft: (0.42, 0, 0.58, 1); case .up: (0.5, 1, 0.89, 1); case .down: (0.11, 0, 0.5, 0); case .snap: (0.16, 1, 0.3, 1) }
        }
        var timing: CAMediaTimingFunction { let p = points; return CAMediaTimingFunction(controlPoints: Float(p.0), Float(p.1), Float(p.2), Float(p.3)) }

        /// How far along it is after a part of the time, the way Core Animation works it out.
        func value(at time: Double) -> Double {
            let (ax, ay, bx, by) = points
            func bezier(_ a: Double, _ b: Double, _ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t }
            var low = 0.0, high = 1.0
            for _ in 0..<40 { let middle = (low + high) / 2; if bezier(ax, bx, middle) < time { low = middle } else { high = middle } }
            return bezier(ay, by, (low + high) / 2)
        }
    }

    /// A pose of the whole body. Distances are parts of the figure's height, and `stretch` makes it taller and slimmer.
    struct Pose: Sendable, Equatable { var x = 0.0, y = 0.0, stretch = 0.0, turn = 0.0 }
    /// `at` counts in pictures: 2.5 is halfway through the third one.
    struct Key: Sendable { let at: Double, pose: Pose, curve: Curve }

    let keys: [Key]

    private init(_ keys: [Key]) { self.keys = [Key(at: 0, pose: Pose(), curve: .soft)] + keys.sorted { $0.at < $1.at } + [Key(at: 7, pose: Pose(), curve: .soft)] }

    static func of(_ occasion: VersoUI.Pose) -> Choreography? {
        func key(_ at: Double, x: Double = 0, y: Double = 0, stretch: Double = 0, turn: Double = 0, _ curve: Curve = .soft) -> Key { Key(at: at, pose: Pose(x: x, y: y, stretch: stretch, turn: turn), curve: curve) }
        switch occasion {
        // These play in a loop, and the drawings do all of it.
        case .idle, .speaking, .listening, .held, .doze: return nil

        case .strike: return Choreography([
            key(0.8, stretch: -0.03),
            key(1.35, x: -0.07, stretch: -0.06, turn: 5), key(1.95, x: -0.085, stretch: -0.08, turn: 6),
            key(2.7, x: 0.07, stretch: 0.07, turn: -7, .snap), key(3.6, x: 0.14, stretch: 0.02, turn: -4, .snap),
            key(4.25, x: 0.165, stretch: -0.06, turn: -2, .snap), key(4.8, x: 0.155, stretch: -0.03, turn: -1),
            key(5.4, x: 0.10, stretch: 0.015), key(6.2, x: 0.03), key(6.7, x: -0.004),
        ])
        case .finisher: return Choreography([
            key(0.85, stretch: -0.04), key(1.25, stretch: 0.02, turn: 3), key(1.8, x: -0.01, stretch: -0.11, turn: 5),
            key(2.0, x: 0, y: 0.02, stretch: 0.06, turn: -1),
            // Up, and down much harder.
            key(2.62, x: 0.03, y: 0.32, stretch: 0.01, turn: -4, .up), key(3.0, x: 0.05, y: 0, stretch: 0.06, turn: -6, .down),
            key(3.16, x: 0.05, stretch: -0.15, turn: 0, .snap), key(3.34, x: 0.064, stretch: 0.03), key(3.5, x: 0.04, stretch: -0.035), key(3.68, x: 0.055, stretch: 0.012), key(3.9, x: 0.05),
            key(5.0, x: 0.05), key(5.5, x: 0.03, stretch: 0.03), key(6.0, x: 0.01, stretch: -0.012), key(6.5),
        ])
        case .bug: return Choreography([
            key(0.9), key(1.09, x: -0.01, y: 0.08, stretch: 0.05, .up), key(1.24, x: -0.02, y: 0, stretch: 0.02, .down), key(1.34, x: -0.02, stretch: -0.06, .snap), key(1.55, x: -0.02, stretch: 0.01), key(1.7, x: -0.02),
            key(2.0, x: -0.02), key(2.4, x: -0.03, stretch: -0.05, .snap), key(3.0, x: -0.025, stretch: -0.03), key(3.9, x: 0.012, stretch: -0.02, turn: -1.2), key(4.9, x: -0.012, stretch: -0.02, turn: 1.2),
            key(5.3, x: 0.045, stretch: 0.015, turn: -2.4, .snap), key(5.9, x: 0.035, turn: -1), key(6.6, x: 0.008),
        ])
        case .squash: return Choreography([
            key(0.8, stretch: -0.02), key(1.4, x: -0.06, stretch: -0.05, turn: 5), key(1.95, x: -0.08, stretch: -0.07, turn: 7),
            key(2.9, x: 0.11, stretch: 0.05, turn: -5, .snap), key(3.12, x: 0.135, stretch: -0.045, turn: -2, .snap),
            key(3.27, x: 0.118, stretch: 0.012), key(3.42, x: 0.14, stretch: -0.01), key(3.6, x: 0.127), key(4.6, x: 0.12),
            key(5.2, x: 0.05, stretch: 0.035, turn: 2.5, .snap), key(5.7, x: 0.03, stretch: -0.01), key(6.4),
        ])
        case .guarding: return Choreography([
            key(0.8, stretch: -0.03), key(1.3, stretch: 0.03), key(1.75), key(2.25, stretch: 0.04, .snap), key(3.0, stretch: 0.02), key(3.5, stretch: 0.03), key(3.95, stretch: 0.012),
            key(4.3, x: -0.03, stretch: -0.012, turn: 1.8, .snap), key(4.95, x: -0.022, turn: 1), key(5.3, x: 0.03, stretch: -0.012, turn: -1.8, .snap), key(5.95, x: 0.02, turn: -1), key(6.5, stretch: 0.012),
        ])
        case .trouble: return Choreography([
            // Startled, braced, and pushed back over the floor by the blow until friction wins.
            key(0.88), key(1.07, y: 0.10, stretch: 0.06, .up), key(1.2, stretch: 0.02, .down), key(1.27, stretch: -0.07, .snap), key(1.4, stretch: 0.018), key(1.55),
            key(1.95), key(2.35, x: 0.012, stretch: -0.055, .snap), key(3.0, x: 0.014, stretch: -0.05),
            key(3.5, x: -0.085, stretch: -0.02, turn: 4.5, .snap), key(4.4, x: -0.125, stretch: -0.03, turn: 3.2, .up), key(4.55, x: -0.115, stretch: -0.03, turn: 3), key(4.7, x: -0.128, stretch: -0.028, turn: 3), key(4.95, x: -0.12, stretch: -0.02, turn: 2.4),
            key(5.7, x: -0.05, stretch: 0.012, turn: 0.4), key(6.4, x: -0.005),
        ])
        case .cleared: return Choreography([
            key(0.7, stretch: -0.03), key(1.1, stretch: 0.03, turn: 2.4), key(1.7, turn: -2.8), key(2.5, stretch: 0.02, turn: 2.6), key(3.0, turn: 0.4),
            key(3.35, stretch: -0.03, .snap), key(3.7, stretch: 0.01), key(4.6, stretch: 0.012), key(5.35, stretch: -0.02, turn: -3), key(5.9, stretch: -0.02, turn: -3),
            key(6.3, stretch: 0.035, .snap), key(6.7, stretch: -0.006),
        ])
        case .done: return Choreography([
            key(0.8, stretch: -0.11), key(1.0, stretch: 0.07), key(2.6, y: 0.26, .up), key(4.0, stretch: 0.05, .down), key(4.35, stretch: -0.12, .snap), key(4.8, stretch: 0.035), key(5.2, stretch: -0.01), key(5.6, stretch: 0.02), key(6.2),
        ])
        case .reminder:
            // As long as the clock rings, all of him shakes with it.
            var keys = [key(0.85, stretch: -0.02), key(1.2, y: 0.03, stretch: 0.03, .up), key(1.6, .down), key(2.9)], side = 1.0
            for at in stride(from: 3.0, to: 4.95, by: 0.16) { keys.append(key(at, x: 0.006 * side, turn: 2.1 * side)); side = -side }
            return Choreography(keys + [key(5.1), key(5.5, stretch: 0.015), key(6.1)])
        case .leaving: return Choreography([
            key(0.8, stretch: -0.015), key(1.6, stretch: 0.015), key(3.0), key(3.4, stretch: -0.03, .snap), key(3.8, stretch: 0.01), key(4.4, turn: 2), key(5.4, turn: -2), key(6.4, turn: 1.4),
        ])
        // The whole body goes along with the brush.
        case .paint: return Choreography([key(0.7, stretch: -0.02), key(1.5, x: -0.035, stretch: -0.035, turn: 4), key(2.6, x: 0.01, stretch: 0.03, turn: -2, .snap), key(3.6, x: 0.045, stretch: 0.02, turn: -5), key(4.7, x: -0.03, stretch: -0.01, turn: 3.5, .snap), key(5.4, stretch: 0.035, turn: -1, .snap), key(6.2)])
        case .send: return Choreography([key(2.4, stretch: 0.01), key(3.6, x: -0.03, stretch: -0.045, turn: 5), key(4.3, x: 0.04, stretch: 0.045, turn: -5, .snap), key(5.2, x: 0.015, stretch: 0.02, turn: -1.5), key(6.3)])
        // Over before the next word is typed.
        case .paste: return Choreography([key(1.2, x: -0.02, stretch: -0.03, turn: 3), key(2.9, x: 0.03, stretch: 0.03, turn: -4, .snap), key(4.4, x: 0.01, stretch: 0.01, turn: -1), key(6.2)])
        case .hello: return Choreography([key(1.4, stretch: -0.01), key(2.2, stretch: 0.04, .snap), key(3.4, stretch: 0.015, turn: 2), key(4.4, stretch: 0.015, turn: -2), key(5.3, stretch: -0.025, turn: -2.5), key(6.3)])
        case .idea: return Choreography([key(1.8, stretch: -0.02), key(3.0, stretch: -0.05), key(3.35, y: 0.05, stretch: 0.05, .up), key(3.7, stretch: 0.01, .down), key(3.95, stretch: -0.03, .snap), key(4.4, stretch: 0.01), key(5.2)])
        case .good: return Choreography([key(1.6, stretch: -0.02), key(2.8, stretch: -0.06), key(3.3, y: 0.09, stretch: 0.04, .up), key(3.75, stretch: 0.02, .down), key(4.0, stretch: -0.05, .snap), key(4.5, stretch: 0.012), key(5.2)])
        case .gitlab: return Choreography([key(1.8, stretch: -0.03), key(2.9, stretch: -0.05), key(3.3, stretch: 0.05, .snap), key(4.2, stretch: 0.035), key(5.4, stretch: 0.03, turn: 1.2), key(6.4, stretch: -0.008)])
        // The special days
        case .christmas:
            var keys = [key(0.9, stretch: 0.02), key(1.9, stretch: -0.01)], side = 1.0
            for at in stride(from: 2.1, to: 2.95, by: 0.17) { keys.append(key(at, x: 0.006 * side, turn: 1.8 * side)); side = -side }
            return Choreography(keys + [key(3.0, stretch: -0.045), key(3.3, y: 0.07, stretch: 0.05, .up), key(3.7, stretch: 0.02, .down), key(3.9, stretch: -0.03, .snap), key(4.4, stretch: 0.015), key(5.5, stretch: -0.025, turn: -2.5), key(6.4)])
        case .newyear: return Choreography([key(1.0, stretch: -0.02), key(1.95, stretch: -0.07), key(2.3, y: 0.08, stretch: 0.06, .up), key(2.75, stretch: 0.01, .down), key(2.95, stretch: -0.04, .snap), key(3.5, stretch: 0.015), key(5.3, stretch: 0.03, turn: -2, .snap), key(6.2)])
        case .sankranti: return Choreography([key(0.9, stretch: -0.04), key(1.4, stretch: 0.05, turn: -3, .snap), key(2.5, x: -0.02, stretch: -0.02, turn: 4), key(3.5, x: -0.03, stretch: -0.02, turn: 6), key(4.5, x: 0.02, stretch: 0.01, turn: -3), key(5.4, turn: 1), key(6.3)])
        case .flag: return Choreography([key(1.4, stretch: 0.02), key(3.0, turn: 0.8), key(4.0, turn: -0.4), key(4.2, stretch: 0.035, .snap), key(5.6, stretch: 0.025), key(6.5)])
        case .holi: return Choreography([key(1.6, stretch: -0.05, turn: 3), key(2.35, stretch: 0.06, turn: -4, .snap), key(3.3, stretch: 0.01), key(4.15, x: -0.035, stretch: -0.03, turn: 4, .snap), key(4.8, x: -0.015), key(5.3, stretch: 0.03), key(5.7, stretch: -0.02), key(6.2, stretch: 0.015), key(6.6)])
        case .dussehra: return Choreography([key(1.3, stretch: -0.01), key(2.8, x: -0.03, stretch: 0.01, turn: 5), key(3.12, x: -0.06, stretch: -0.03, turn: 1, .snap), key(3.9, x: -0.02), key(4.6, stretch: 0.02, turn: 1.5), key(6.2, stretch: -0.015)])
        case .diwali: return Choreography([key(1.6, stretch: -0.01), key(2.6, stretch: 0.015), key(3.4, stretch: -0.02), key(4.3, stretch: 0.03, .snap), key(4.9, turn: 3), key(5.4, turn: -3), key(5.9, turn: 1.5), key(6.4, stretch: -0.015)])
        case .eid, .rakhi, .ganesh: return Choreography([key(1.3, stretch: 0.015), key(2.3, stretch: 0.03, .snap), key(3.4, stretch: 0.015, turn: 1), key(4.4, stretch: 0.01, turn: -1), key(5.4, stretch: -0.025, turn: -2), key(6.4)])
        // A little life for the quiet ones: they give a bit whenever something changes in their hands.
        case .task, .story, .noted, .news, .price, .site, .page, .json, .feed, .mail, .meeting, .command, .file, .hook:
            var keys: [Key] = []
            for picture in 1...6 {
                let at = Double(picture), stretch = picture == 3 || picture == 4 ? 0.028 : 0.016, turn = picture % 2 == 0 ? 0.7 : -0.7
                keys.append(key(at + 0.28, stretch: stretch, turn: turn, .snap))
                keys.append(key(at + 0.75, stretch: -0.006))
            }
            return Choreography(keys)
        }
    }

    // MARK: Playing it

    /// Seconds after which a key is reached, when each picture stays for its own time.
    private static func time(_ at: Double, _ durations: [Double]) -> Double {
        let whole = min(Int(at), durations.count)
        return durations[..<whole].reduce(0, +) + (whole < durations.count ? (at - Double(whole)) * durations[whole] : 0)
    }

    private static func transform(_ pose: Pose, height: Double, foot: CGPoint) -> CATransform3D {
        var move = CATransform3DMakeTranslation(foot.x + pose.x * height, foot.y + pose.y * height, 0)
        move = CATransform3DRotate(move, pose.turn * .pi / 180, 0, 0, 1)
        move = CATransform3DScale(move, 1 - pose.stretch * 0.55, 1 + pose.stretch, 1)
        return CATransform3DTranslate(move, -foot.x, -foot.y, 0)
    }

    /// `foot` is measured from the middle of the layer.
    func animation(durations: [Double], height: Double, foot: CGPoint) -> CAKeyframeAnimation {
        let length = durations.reduce(0, +), animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = keys.map { NSValue(caTransform3D: Self.transform($0.pose, height: height, foot: foot)) }
        animation.keyTimes = keys.map { NSNumber(value: min(1, Self.time($0.at, durations) / length)) }
        animation.timingFunctions = keys.dropFirst().map(\.curve.timing)
        animation.duration = length
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        return animation
    }

    /// The pose at any moment. For drawing it without a screen.
    func transform(at time: Double, durations: [Double], height: Double, foot: CGPoint) -> CATransform3D {
        guard let next = keys.firstIndex(where: { Self.time($0.at, durations) > time }), next > 0 else { return CATransform3DIdentity }
        let (a, b) = (keys[next - 1], keys[next]), start = Self.time(a.at, durations), end = Self.time(b.at, durations)
        let part = b.curve.value(at: end > start ? (time - start) / (end - start) : 1)
        func mix(_ part: Double, _ value: KeyPath<Pose, Double>) -> Double { a.pose[keyPath: value] + (b.pose[keyPath: value] - a.pose[keyPath: value]) * part }
        return Self.transform(Pose(x: mix(part, \.x), y: mix(part, \.y), stretch: mix(part, \.stretch), turn: mix(part, \.turn)), height: height, foot: foot)
    }

    /// The room it takes around the picture, for a figure of this height.
    func room(height: Double) -> NSEdgeInsets {
        func most(_ value: (Pose) -> Double) -> Double { keys.map { value($0.pose) }.max() ?? 0 }
        // Turning and stretching move the head and whatever is held up high.
        let lean = most { abs($0.turn) } * .pi / 180 * 1.3, taller = most { max(0, $0.stretch) } * 1.3
        return NSEdgeInsets(top: (most(\.y) + taller + 0.05) * height, left: (most { -$0.x } + lean + 0.06) * height, bottom: 0.06 * height, right: (most(\.x) + lean + 0.06) * height)
    }
}
