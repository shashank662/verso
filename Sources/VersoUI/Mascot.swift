import AppKit
import QuartzCore

/// The built-in icon: a small, plump jumping spider that hangs from a golden thread, seen from the front.
///
/// Everything is drawn from paths, so it is sharp at any size, and every movement is handed to Core Animation once, so the app
/// does nothing while it runs. The size is fixed: for another one, make another layer. Expects the usual Mac orientation, with y
/// pointing up, and never draws outside of its bounds.
@MainActor
public final class MascotLayer: CALayer {
    public enum Mood: Sendable { case idle, listening, alert, happy }

    // Core Animation copies layers on its own. Those copies are only for looking up values and need no parts.
    nonisolated(unsafe) private var parts: Parts?

    public init(size: CGFloat) {
        super.init()
        // Core Animation raises an exception for positions that aren't numbers, which is what a size of 0 would lead to.
        let size = size.isFinite ? max(size, 1) : 1, parts = Parts(size: size)
        self.parts = parts
        bounds = CGRect(x: 0, y: 0, width: size, height: size)
        addSublayer(parts.sway)
        contentsScale = 2
    }

    nonisolated override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    nonisolated required init?(coder: NSCoder) { fatalError("not used") }

    /// A picture of him, for choosing between him and others.
    static let portrait: NSImage? = {
        let side = 108
        guard let page = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        MascotLayer(size: CGFloat(side)).render(in: page)
        return page.makeImage().map { NSImage(cgImage: $0, size: .zero) }
    }()

    /// Pixels per point. 2 unless set otherwise.
    nonisolated override public var contentsScale: CGFloat {
        get { super.contentsScale }
        set {
            super.contentsScale = newValue
            // While this is animated, Core Animation sets it on a copy of its own as well, and nothing below that may be changed.
            guard parts != nil else { return }
            for layer in below { layer.contentsScale = newValue; layer.rasterizationScale = newValue }
        }
    }

    nonisolated private var below: [CALayer] {
        var found: [CALayer] = [], open = sublayers ?? []
        while let layer = open.popLast() { found.append(layer); open += layer.sublayers ?? [] }
        return found
    }

    /// Pin the same little gift or lamp as the other characters carry to the golden thread around his back.
    func wear(_ pose: Pose) {
        guard let parts, let name = Cast.steps(for: pose).last?.thing, let image = Cast.things(for: [pose])[name] else { return }
        let pin = CALayer(), side = 23 * parts.unit
        pin.contents = image
        pin.contentsGravity = .resizeAspect
        pin.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        pin.position = CGPoint(x: bounds.midX, y: bounds.height - 26 * parts.unit)
        parts.pose.addSublayer(pin)
    }

    /// Gentle, endless movement. Calling it twice changes nothing.
    public func startMoving() {
        // Asks the layer and keeps no flag of its own, so it can't be wrong about it.
        guard let parts, parts.sway.animation(forKey: Moves.idle) == nil else { return }
        // Periods that don't fit into each other, so it never looks like a loop. All of it starts from the resting pose.
        Moves.wave(parts.sway, .turn, 2.1 * .pi / 180, seconds: 6.7)
        Moves.wave(parts.bob, .up, 1.1 * parts.unit, seconds: 4.1)
        Moves.wave(parts.thread, .tall, -1.1 / Parts.threadLength, seconds: 4.1, around: 1)
        Moves.blink(parts.eyes)
        parts.legs[1].wiggle(at: 6.2, in: 21)
        parts.legs[6].wiggle(at: 9.4, in: 29)
        parts.legs[3].wiggle(at: 14.8, in: 37)
    }

    /// Holds still in the resting pose, with no animation left running.
    public func stopMoving() {
        pose(listening: false, animated: false)
        for layer in below { layer.removeAllAnimations() }
    }

    /// A short reaction, then back to what it was doing. `listening` stays until another mood is set, whichever that is.
    public func show(_ mood: Mood) {
        guard let parts else { return }
        pose(listening: mood == .listening, animated: true)
        switch mood {
        case .idle, .listening: break
        case .alert:
            // Ducks, jumps up the thread with its legs in the air, and settles.
            let times = [0, 0.09, 0.27, 0.42, 0.62, 0.78, 0.95]
            let height = [0, -1.6, 7, 7.4, -1.4, 0.6, 0]
            Moves.play(parts.hop, .up, height.map { $0 * parts.unit }, at: times)
            Moves.play(parts.threadHop, .tall, height.map { 1 - $0 / Parts.threadLength }, at: times)
            for (leg, angle) in zip(parts.legs, [38.0, 44, 40, 24, 38, 44, 40, 24]) { leg.play([0, -6, angle, angle, -5, 2, 0], at: times) }
            for eye in parts.bigEyes { Moves.play(eye, .size, [1, 1, 1.13, 1.13, 1.05, 1, 1], at: times) }
        case .happy:
            // Two small bounces with laughing eyes.
            let times = [0, 0.13, 0.32, 0.5, 0.68, 0.84, 1]
            let height = [0, -2, 2.6, -1.6, 1.4, -0.5, 0]
            Moves.play(parts.hop, .up, height.map { $0 * parts.unit }, at: times)
            Moves.play(parts.threadHop, .tall, height.map { 1 - $0 / Parts.threadLength }, at: times)
            Moves.play(parts.hop, .tall, [1, 1.035, 0.95, 1.025, 0.975, 1.01, 1], at: times)
            Moves.play(parts.hop, .wide, [1, 0.975, 1.03, 0.98, 1.015, 0.995, 1], at: times)
            for (index, leg) in parts.legs.enumerated() { leg.play([0, -7, 13, -5, 9, -2, 0].map { index % 4 < 2 ? $0 : $0 * 0.6 }, at: times) }
            Moves.play(parts.eyes, .shown, [1, 0, 0, 1], at: [0, 0.07, 0.9, 0.97])
            Moves.play(parts.laugh, .shown, [0, 1, 1, 0], at: [0, 0.07, 0.9, 0.97])
        }
    }

    /// Leaning in with a tilted head, wide eyes and a leg raised to hear better, or not.
    private func pose(listening: Bool, animated: Bool) {
        guard let parts else { return }
        func settle(_ layers: [CALayer], size: Double = 1, turn: Double = 0) {
            let target = CATransform3DScale(CATransform3DMakeRotation(turn * .pi / 180, 0, 0, 1), size, size, 1)
            for layer in layers { Moves.settle(layer, listening ? target : CATransform3DIdentity, animated) }
        }
        settle([parts.pose], size: 1.025)
        settle(parts.head, size: 1.07, turn: -7)
        settle(parts.bigEyes, size: 1.12)
        settle([parts.legs[4].layer, parts.legs[4].halo], turn: 30)
    }
}

// MARK: Movement

@MainActor
private enum Moves {
    static let idle = "idle", reaction = "reaction", pose = "pose"

    enum Path: String {
        case up = "transform.translation.y", turn = "transform.rotation.z", shown = "opacity"
        case size = "transform.scale", tall = "transform.scale.y", wide = "transform.scale.x"
    }

    /// Follows a quarter of a sine wave very closely, so waves have no corners.
    private static let risingQuarter = CAMediaTimingFunction(controlPoints: 0.3261, 0.5123, 0.6381, 1)
    private static let fallingQuarter = CAMediaTimingFunction(controlPoints: 0.3619, 0, 0.6739, 0.4877)

    /// Swings evenly around `middle` forever.
    static func wave(_ layer: CALayer, _ path: Path, _ reach: Double, seconds: Double, around middle: Double = 0) {
        let wave = keyframes(path, [middle, middle + reach, middle, middle - reach, middle], at: [0, 1, 2, 3, 4].map { $0 * seconds / 4 })
        wave.timingFunctions = [risingQuarter, fallingQuarter, risingQuarter, fallingQuarter]
        forever(wave, layer)
    }

    static func blink(_ eyes: CALayer) {
        var values = [1.0], times = [0.0]
        // Irregular, with one double blink.
        for start in [2.1, 5.9, 6.3, 11.2, 14.6, 19.8] {
            values += [1, 0.09, 0.09, 1]
            times += [start, start + 0.08, start + 0.12, start + 0.24]
        }
        forever(keyframes(.tall, values + [1], at: times + [23]), eyes)
    }

    /// Every value is an extreme, reached and left softly.
    static func play(_ layer: CALayer, _ path: Path, _ values: [Double], at times: [Double]) {
        once(keyframes(path, values, at: times), layer, key: reaction + path.rawValue, CAMediaTimingFunction(name: .easeInEaseOut))
    }

    /// Moves to a pose and stays there.
    static func settle(_ layer: CALayer, _ target: CATransform3D, _ animated: Bool) {
        guard !CATransform3DEqualToTransform(layer.transform, target) else { return }
        let move = CAKeyframeAnimation(keyPath: "transform")
        move.values = [(layer.presentation() ?? layer).transform, target].map { NSValue(caTransform3D: $0) }
        move.keyTimes = [0, 1]
        move.duration = 0.32
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        // Goes a little too far and comes back.
        if animated { once(move, layer, key: pose, CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.15)) }
    }

    /// Runs one time and holds its last value for a moment. If the renderer skips a frame just as a movement ends, it goes on
    /// showing the frame before until something else changes, so the last value has to be there for longer than that.
    private static func once(_ move: CAKeyframeAnimation, _ layer: CALayer, key: String, _ pace: CAMediaTimingFunction) {
        let length = move.duration, hold = 0.2
        move.timingFunctions = (move.values ?? []).map { _ in pace }
        move.values = (move.values ?? []) + [move.values?.last].compactMap { $0 }
        move.keyTimes = (move.keyTimes ?? []).map { NSNumber(value: $0.doubleValue * length / (length + hold)) } + [1]
        move.duration = length + hold
        move.preferredFrameRateRange = lively
        layer.add(move, forKey: key)
    }

    static func forever(_ move: CAKeyframeAnimation, _ layer: CALayer) {
        move.preferredFrameRateRange = calm
        move.repeatCount = .infinity
        // Otherwise it is gone after the layer has been off the screen for a moment.
        move.isRemovedOnCompletion = false
        layer.add(move, forKey: idle)
    }

    static func keyframes(_ path: Path, _ values: [Double], at times: [Double]) -> CAKeyframeAnimation {
        let move = CAKeyframeAnimation(keyPath: path.rawValue)
        let length = times.last ?? 1
        move.values = values
        move.keyTimes = times.map { NSNumber(value: $0 / length) }
        move.duration = length
        return move
    }

    /// Reactions are quick.
    private static let lively = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
    /// The rest runs all day and moves less than half a pixel per frame, so more would cost energy and show nothing.
    private static let calm = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 20)
}

// MARK: Drawing

/// One of the eight. The outline is a layer of its own, because all outlines lie behind the whole body.
@MainActor
private struct Leg {
    let layer: CALayer, halo: CALayer
    /// 1 on the right, -1 on the left: the direction that raises it.
    let side: Double

    func play(_ degrees: [Double], at times: [Double]) {
        for part in [layer, halo] { Moves.play(part, .turn, degrees.map { $0 * side * .pi / 180 }, at: times) }
    }

    func wiggle(at start: Double, in seconds: Double) {
        let angles = [0.0, 0, 11, -5, 9, -3, 0, 0], times = [0, start, start + 0.16, start + 0.34, start + 0.52, start + 0.7, start + 0.88, seconds]
        for part in [layer, halo] { Moves.forever(Moves.keyframes(.turn, angles.map { $0 * side * .pi / 180 }, at: times), part) }
    }
}

/// The layers that make up the spider.
///
/// All coordinates are in a square of 100 by 100 with y pointing down, the way pictures are usually described.
@MainActor
private final class Parts {
    /// Turns around the point where the thread leaves the top edge.
    let sway = CALayer()
    let thread: CALayer, threadHop: CALayer
    /// Up and down, one inside the other: always, in a reaction, and leaning in.
    let bob: CALayer, hop: CALayer, pose: CALayer
    /// The head and its outline.
    let head: [CALayer]
    /// All four eyes, for blinking. The big ones are also on their own, to open wide.
    private(set) var eyes = CALayer(), bigEyes: [CALayer] = []
    /// Eyes closed with joy. Hidden most of the time.
    private(set) var laugh = CALayer()
    /// Left from top to bottom, then right from top to bottom.
    private(set) var legs: [Leg] = []

    static let threadLength = 13.4
    /// Widths of the light rim around everything and of the dark lines inside it.
    private static let rim = 1.2, line = 1.6
    /// How much of the square the drawing fills. The rest is room to move.
    private static let fit = 0.935
    private let size: CGFloat
    /// One of the hundred parts, in points.
    var unit: Double { Self.fit * size / 100 }

    init(size: CGFloat) {
        self.size = size
        (thread, threadHop, bob, hop, pose, head) = (CALayer(), CALayer(), CALayer(), CALayer(), CALayer(), [CALayer(), CALayer()])
        place(sway, 50, 0)
        put(thread, on: sway, 50, 0)
        put(threadHop, on: thread, 50, 0)
        for (layer, parent) in [(bob, sway), (hop, bob), (pose, hop)] { put(layer, on: parent, 50, Self.threadLength) }
        let halo = CALayer(), body = CALayer(), abdomen = CALayer(), face = CALayer()
        for (layer, parent) in [(halo, pose), (body, pose), (abdomen, body)] { put(layer, on: parent, 50, 50) }
        drawThread()
        drawAbdomen(abdomen, halo)
        for side in [-1.0, 1] {
            drawLeg(body, halo, side, hip: (69, 46), knee: (81, 29), foot: (88.5, 43.5))
            drawLeg(body, halo, side, hip: (74, 57), knee: (89.5, 49.5), foot: (90, 65.5))
            drawLeg(body, halo, side, hip: (72, 67), knee: (85.5, 67), foot: (83, 82.5))
            drawLeg(body, halo, side, hip: (60, 73), knee: (70, 77), foot: (67, 91.5))
        }
        for (layer, parent) in zip(head, [body, halo]) { put(layer, on: parent, 50, 57.5) }
        put(face, on: head[0], 50, 50)
        drawHead(face, head[1])
        drawFace(face)
        drawEyes(head[0])
        // Most of the time the body moves as a whole, and nothing ever moves inside of its larger parts. Flattened, they are a
        // few pictures instead of 130 layers, which takes the window server a fifth of the work.
        for part in [pose, abdomen, face] + legs.map(\.layer) { part.shouldRasterize = true }
    }

    private var headOutline: CGPath { blob(50, 57.5, 29, 21, 0.63) }

    private func drawThread() {
        // Longer than needed and hidden behind the body, so no gap can open when it stretches.
        let line = path { $0.move(to: at(50, 0)); $0.addLine(to: at(50, Self.threadLength + 5)) }
        for (colour, width) in [(Paint.cream, 5.0), (Paint.ink, 3.4), (Paint.gold, 1.7)] { threadHop.addSublayer(shape(line, stroke: colour, width: width, cap: .butt)) }
    }

    private func drawAbdomen(_ body: CALayer, _ halo: CALayer) {
        let middle = 32.0, rx = 23.0, ry = 19.5
        let outline = blob(50, middle, rx, ry, 0.57), knot = blob(50, Self.threadLength, 2.7, 2.3)
        halo.addSublayer(rim(outline.union(knot)))
        body.addSublayer(shape(outline, fill: Paint.deep))
        // Thread wound around it, like on a spool.
        let windings = stride(from: 20.0, through: 38, by: 2.9).map { y in
            let half = rx * (1 - pow(abs(y - middle) / ry, 2.2)).squareRoot() - 3.6
            return path { $0.move(to: at(50 - half, y)); $0.addQuadCurve(to: at(50 + half, y), control: at(50, y + 5)) }
        }
        for (colour, first) in [(Paint.gold, 0), (Paint.amber, 1)] {
            let turns = path { for i in stride(from: first, to: windings.count, by: 2) { $0.addPath(windings[i]) } }
            body.addSublayer(shape(turns, stroke: colour, width: 3))
        }
        // The head throws a little shade on it.
        body.addSublayer(shape(shade(of: outline).union(blob(50, 55.4, 29.5, 21.5, 0.63).intersection(outline)), fill: Paint.shadow))
        body.addSublayer(shape(outline, stroke: Paint.ink, width: Self.line))
        body.addSublayer(shape(knot, fill: Paint.gold, stroke: Paint.ink, width: Self.line * 0.8))
    }

    private func drawLeg(_ body: CALayer, _ halo: CALayer, _ side: Double, hip: (Double, Double), knee: (Double, Double), foot: (Double, Double)) {
        func mirror(_ p: (Double, Double)) -> CGPoint { at(50 + (p.0 - 50) * side, p.1) }
        func mix(_ p: CGPoint, _ q: CGPoint, _ t: Double) -> CGPoint { CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t) }
        func tube(_ from: CGPoint, _ control: CGPoint, _ to: CGPoint, _ width: Double, _ cap: CGLineCap = .butt) -> CGPath {
            path { $0.move(to: from); $0.addQuadCurve(to: to, control: control) }.copy(strokingWithWidth: width * unit, lineCap: cap, lineJoin: .round, miterLimit: 1).normalized()
        }
        let a = mirror(hip), b = mirror(knee), c = mirror(foot), cut = 0.66
        let leg = Leg(layer: CALayer(), halo: CALayer(), side: side)
        for (layer, parent) in [(leg.layer, body), (leg.halo, halo)] { put(layer, on: parent, 50 + (hip.0 - 50) * side, hip.1) }
        legs.append(leg)

        // The sock covers what is left of the curve after cutting it, and ends in a round toe.
        let ab = mix(a, b, cut), bc = mix(b, c, cut), top = mix(ab, bc, cut)
        let skin = tube(a, b, c, 6.8, .round)
        let sock = tube(top, bc, c, 8.8).union(CGPath(ellipseIn: CGRect(x: c.x - 4.6 * unit, y: c.y - 4.6 * unit, width: 9.2 * unit, height: 9.2 * unit), transform: nil))
        let length = hypot(bc.x - ab.x, bc.y - ab.y), end = CGPoint(x: top.x + (bc.x - ab.x) / length * 2.8 * unit, y: top.y + (bc.y - ab.y) / length * 2.8 * unit)
        let cuff = tube(top, mix(top, end, 0.5), end, 10)
        let all = skin.union(sock).union(cuff)

        leg.halo.addSublayer(rim(all))
        for (part, colour, dark) in [(skin, Paint.leg, Paint.deep), (sock, Paint.gold, Paint.amber)] {
            leg.layer.addSublayer(shape(part, fill: colour))
            leg.layer.addSublayer(shape(shade(of: part), fill: dark))
            leg.layer.addSublayer(shape(part, stroke: Paint.ink, width: Self.line))
        }
        leg.layer.addSublayer(shape(cuff, fill: Paint.pale, stroke: Paint.ink, width: Self.line * 0.8))
    }

    private func drawHead(_ body: CALayer, _ halo: CALayer) {
        halo.addSublayer(rim(headOutline))
        let tuft = path {
            for (x, y, lean) in [(47.4, 34.2, -1.6), (50.3, 32.4, 0.4), (53, 34.6, 1.9)] {
                $0.move(to: at(50 + (x - 50) * 0.6, 39))
                $0.addQuadCurve(to: at(x + lean, y), control: at(x - lean * 0.4, y + 2))
            }
        }
        body.addSublayer(shape(tuft, stroke: Paint.ink, width: 3.2))
        // Two tones with a soft edge between them.
        let colour = CAGradientLayer()
        put(colour, on: body, 50, 50)
        colour.type = .radial
        colour.colors = [Paint.light, Paint.light, Paint.violet, Paint.violet]
        colour.locations = [0, 0.5, 0.66, 1]
        colour.startPoint = CGPoint(x: 0.4, y: 0.62)
        colour.endPoint = CGPoint(x: 0.92, y: 0.2)
        colour.mask = shape(headOutline, fill: Paint.ink)
        body.addSublayer(shape(headOutline, stroke: Paint.ink, width: Self.line))
        body.addSublayer(shape(tuft, stroke: Paint.light, width: 1.5))
    }

    private func drawFace(_ body: CALayer) {
        let patch = path {
            $0.move(to: at(50, 50.5))
            $0.addCurve(to: at(28.5, 49.5), control1: at(45, 45), control2: at(34.5, 44.5))
            $0.addCurve(to: at(29.5, 70.5), control1: at(22.5, 54.5), control2: at(23, 65.5))
            $0.addCurve(to: at(70.5, 70.5), control1: at(36, 76.2), control2: at(64, 76.2))
            $0.addCurve(to: at(71.5, 49.5), control1: at(77, 65.5), control2: at(77.5, 54.5))
            $0.addCurve(to: at(50, 50.5), control1: at(65.5, 44.5), control2: at(55, 45))
        }
        body.addSublayer(shape(patch, fill: Paint.cream, stroke: Paint.ink, width: 0.9))
        let smile = path { $0.move(to: at(46.9, 70)); $0.addQuadCurve(to: at(53.1, 70), control: at(50, 73.6)) }
        body.addSublayer(shape(smile, stroke: Paint.mouth, width: 1.6))
        for side in [-1.0, 1] { body.addSublayer(shape(blob(50 + side * 18.2, 69, 3.5, 2.1), fill: Paint.blush)) }
    }

    private func drawEyes(_ body: CALayer) {
        put(eyes, on: body, 50, 59.5)
        put(laugh, on: body, 50, 59.5)
        laugh.opacity = 0
        for side in [-1.0, 1] {
            bigEyes.append(drawEye(50 + side * 9.7, 59, 8.2, 9))
            _ = drawEye(50 + side * 21.8, 56.5, 3.2, 3.5)
        }
    }

    private func drawEye(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> CALayer {
        let eye = CALayer(), ball = CAGradientLayer(), r = rx * unit
        put(eye, on: eyes, x, y)
        ball.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
        ball.position = at(x, y)
        ball.cornerRadius = r
        ball.transform = CATransform3DMakeScale(1, ry / rx, 1)
        ball.colors = [Paint.iris, Paint.eye, Paint.eye]
        ball.locations = [0, 0.5, 1]
        ball.startPoint = CGPoint(x: 0.5, y: 0)
        ball.endPoint = CGPoint(x: 0.5, y: 1)
        eye.addSublayer(ball)
        eye.addSublayer(shape(blob(x - rx * 0.3, y - ry * 0.36, rx * 0.35, ry * 0.35), fill: Paint.white))
        if rx > 5 { eye.addSublayer(shape(blob(x + rx * 0.38, y + ry * 0.4, rx * 0.17, ry * 0.17), fill: Paint.white)) }
        let closed = path { $0.move(to: at(x - rx * 0.8, y + ry * 0.3)); $0.addQuadCurve(to: at(x + rx * 0.8, y + ry * 0.3), control: at(x, y - ry * 0.9)) }
        laugh.addSublayer(shape(closed, stroke: Paint.eye, width: rx * 0.34))
        return eye
    }

    // MARK: Tools

    private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: size / 2 + (x - 50) * unit, y: size - y * unit) }

    private func path(_ draw: (CGMutablePath) -> Void) -> CGPath {
        let path = CGMutablePath()
        draw(path)
        return path
    }

    /// An ellipse, or something plumper when `round` is above 0.55.
    private func blob(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ round: Double = 0.5523) -> CGPath {
        path {
            $0.move(to: at(x, y - ry))
            $0.addCurve(to: at(x + rx, y), control1: at(x + rx * round, y - ry), control2: at(x + rx, y - ry * round))
            $0.addCurve(to: at(x, y + ry), control1: at(x + rx, y + ry * round), control2: at(x + rx * round, y + ry))
            $0.addCurve(to: at(x - rx, y), control1: at(x - rx * round, y + ry), control2: at(x - rx, y + ry * round))
            $0.addCurve(to: at(x, y - ry), control1: at(x - rx, y - ry * round), control2: at(x - rx * round, y - ry))
            $0.closeSubpath()
        }
    }

    private func shape(_ path: CGPath, fill: CGColor? = nil, stroke: CGColor? = nil, width: Double = 0, cap: CAShapeLayerLineCap = .round) -> CAShapeLayer {
        let layer = CAShapeLayer()
        place(layer, 50, 50)
        layer.path = path
        layer.fillColor = fill
        layer.strokeColor = stroke
        layer.lineWidth = width * unit
        layer.lineCap = cap
        layer.lineJoin = .round
        return layer
    }

    /// Keeps the dark lines apart from a dark wallpaper.
    private func rim(_ path: CGPath) -> CAShapeLayer { shape(path, fill: Paint.cream, stroke: Paint.cream, width: Self.line + 2 * Self.rim) }

    /// The side away from the light, which comes from the upper left.
    private func shade(of path: CGPath) -> CGPath {
        var move = CGAffineTransform(translationX: -1.7 * unit, y: 1.7 * unit)
        return path.copy(using: &move).map { path.subtracting($0) } ?? path
    }

    private func put(_ layer: CALayer, on parent: CALayer, _ x: Double, _ y: Double) {
        place(layer, x, y)
        parent.addSublayer(layer)
    }

    /// Every layer covers the whole square and turns around its own point, so all paths can share one set of coordinates.
    private func place(_ layer: CALayer, _ x: Double, _ y: Double) {
        let pivot = at(x, y)
        layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        layer.anchorPoint = CGPoint(x: pivot.x / size, y: pivot.y / size)
        layer.position = pivot
    }
}

private enum Paint {
    static let light = rgb(0x8A66F0), violet = rgb(0x6343D3), leg = rgb(0x5A3BCB), deep = rgb(0x4327A6), ink = rgb(0x1D0F52)
    static let eye = rgb(0x150B33), iris = rgb(0x5A3FC0), white = rgb(0xFFFFFF), mouth = rgb(0x4A2352), blush = rgb(0xFF8FA3, 0.6)
    static let gold = rgb(0xFFC642), amber = rgb(0xF0A02E), pale = rgb(0xFFE9A8), cream = rgb(0xFFF1DC), shadow = rgb(0x1D0F52, 0.26)

    private static func rgb(_ hex: Int, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }
}
