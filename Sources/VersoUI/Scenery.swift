import AppKit
import QuartzCore
import VersoCore

/// Numbers that look random and can be repeated.
struct Dice {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return CGFloat((z ^ (z >> 31)) >> 11) / 9_007_199_254_740_992
    }
    mutating func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
}

/// A little something next to the figure on a special day: snow and a tree, a kite, a few lamps. Only for characters that have no
/// animation of their own for it.
///
/// Drawn large and shown small, in a strip no higher than the figure. Put together once from a few shapes and handed to the window
/// server. While it moves, this process has nothing to do.
@MainActor
struct Scenery {
    /// Seconds from the first flake to the last. Tests are in more of a hurry.
    static var length = 3.6

    let size: CGSize
    /// The figure. It stands on the ground.
    let figure: CGRect
    let begins: CFTimeInterval
    private var dice: Dice
    private let root = CALayer()

    init(size: CGSize, figure: CGRect, begins: CFTimeInterval = CACurrentMediaTime(), seed: UInt64 = 7) {
        (self.size, self.figure, self.begins, dice) = (size, figure, begins, Dice(seed))
        root.frame = CGRect(origin: .zero, size: size)
    }

    private var ground: CGFloat { figure.minY + 1 }
    /// Where there is more room next to the figure: -1 is to the left of it.
    private var side: CGFloat { figure.midX > size.width / 2 ? -1 : 1 }
    private func beside(_ distance: CGFloat) -> CGFloat { figure.midX + side * (figure.width / 2 + distance) }

    mutating func layer(for festival: Festival) -> CALayer {
        switch festival {
        case .christmas: snowyGround(); tree(); snow()
        case .newyear: fireworks([0xFFD166, 0xFF6B8B, 0x6FD3FF, 0xB79CFF], every: 0.75); confetti([0xFFD166, 0xFF6B8B, 0x6FD3FF, 0x7CE3A1, 0xB79CFF])
        case .sankranti: kites()
        case .republic, .independence: petals([0xFF9933, 0xFFFFFF, 0x2FA84F], rate: 12)
        case .holi: powder()
        case .eid: stars(18, 0xFFE3A0); crescent(); lanterns()
        case .rakhi: rosette(); petals([0xE8364F, 0xFFC247, 0xFF8FA3], rate: 6)
        case .ganesh: garland(); petals([0xFF9A1F, 0xFFC53A, 0xF2711C], rate: 8)
        case .dussehra: embers(); arrows()
        case .diwali: fireworks([0xFFD166, 0xFF7A59, 0x7CE3A1, 0xFF6BCB], every: 1); lamps()
        }
        let fade = CAKeyframeAnimation(keyPath: "opacity"), end = NSNumber(value: 1 - 0.7 / Self.length)
        (fade.values, fade.keyTimes, fade.duration, fade.beginTime) = ([0, 1, 1, 0], [0, NSNumber(value: 0.35 / Self.length), end, 1], Self.length, begins)
        (fade.fillMode, fade.isRemovedOnCompletion) = (.both, false)
        root.add(fade, forKey: "fade")
        return root
    }

    // MARK: Tools

    /// For particles that come from a line. Their direction is measured from the line, and not from the right as anywhere else.
    private static let down: CGFloat = 0, up: CGFloat = .pi

    private static func color(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor { Theme.hex(value, alpha).cgColor }

    private func shape(_ path: CGPath, _ fill: UInt32? = nil, line: UInt32? = nil, _ width: CGFloat = 1.5) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = path
        layer.fillColor = fill.map { Self.color($0) }
        (layer.strokeColor, layer.lineWidth, layer.lineJoin, layer.lineCap) = (line.map { Self.color($0) }, width, .round, .round)
        layer.contentsScale = 2
        return layer
    }

    /// Goes round and round. `phase` is where in the round it begins, from 0 to 1.
    private func loop(_ layer: CALayer, _ key: String, _ values: [Any], _ seconds: Double, phase: CGFloat = 0, isSoft: Bool = true) {
        let animation = CAKeyframeAnimation(keyPath: key)
        (animation.values, animation.duration, animation.repeatCount, animation.beginTime) = (values, seconds, .infinity, begins)
        animation.timeOffset = seconds * Double(phase)
        if isSoft { animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(values.count - 1, 1)) }
        layer.add(animation, forKey: key)
    }

    private func once(_ layer: CALayer, _ key: String, _ values: [Any], _ seconds: Double, after: Double, _ timing: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut)) {
        let animation = CAKeyframeAnimation(keyPath: key)
        (animation.values, animation.duration, animation.beginTime) = (values, seconds, begins + after)
        (animation.fillMode, animation.isRemovedOnCompletion) = (.both, false)
        animation.timingFunctions = Array(repeating: timing, count: max(values.count - 1, 1))
        layer.add(animation, forKey: key)
    }

    /// A small picture, drawn once and in white, so it can take on any colour.
    private static func sprite(_ side: Int, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(.white); context.setStrokeColor(.white); context.setLineCap(.round)
        draw(context)
        return context.makeImage()
    }

    private static let disc = sprite(24) { $0.fillEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18)) }
    private static let paper = sprite(24) { $0.fill(CGRect(x: 5, y: 8, width: 14, height: 8)) }
    /// Bright in the middle and gone at the edge.
    private static let glow = sprite(128) { context in
        guard let light = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.42), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 0.34, 1]) else { return }
        context.drawRadialGradient(light, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
    }
    /// Loose dust: many specks, closer together in the middle.
    private static let puff = sprite(128) { context in
        var dice = Dice(3)
        for _ in 0..<420 {
            let far = 60 * pow(dice.next(), 0.75), turn = dice.between(0, 2 * .pi), side = dice.between(1.5, 7) * (1.25 - far / 70)
            context.setAlpha(dice.between(0.25, 0.8) * (1 - far / 66))
            context.fillEllipse(in: CGRect(x: 64 + cos(turn) * far - side / 2, y: 64 + sin(turn) * far - side / 2, width: side, height: side))
        }
    }
    /// White with a hint of blue around it, or nobody would see it in front of a white page.
    private static let dot = sprite(24) { context in
        context.setFillColor(color(0x6F8FC4, 0.45)); context.fillEllipse(in: CGRect(x: 1, y: 1, width: 22, height: 22))
        context.setFillColor(.white); context.fillEllipse(in: CGRect(x: 4, y: 4, width: 16, height: 16))
    }
    private static let flake = sprite(56) { context in
        context.translateBy(x: 28, y: 28)
        for (width, shade) in [(6.2, color(0x6F8FC4, 0.5)), (2.8, CGColor.white)] {
            context.setLineWidth(width)
            context.setStrokeColor(shade)
            for _ in 0..<6 {
                context.move(to: .zero); context.addLine(to: CGPoint(x: 0, y: 21))
                for (out, long) in [(9.0, 6.5), (15.5, 4.2)] { for way in [-1.0, 1] { context.move(to: CGPoint(x: 0, y: out)); context.addLine(to: CGPoint(x: way * long, y: out + long * 0.7)) } }
                context.rotate(by: .pi / 3)
            }
            context.strokePath()
        }
    }

    private func light(_ color: UInt32, _ side: CGFloat, at point: CGPoint, _ opacity: Float) -> CALayer {
        let layer = CALayer()
        layer.contents = Self.glow
        // White pictures take on a colour through a mask of themselves.
        let mask = CALayer()
        (mask.contents, mask.frame) = (Self.glow, CGRect(x: 0, y: 0, width: side, height: side))
        (layer.contents, layer.backgroundColor, layer.mask, layer.opacity) = (nil, Self.color(color), mask, opacity)
        layer.frame = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        return layer
    }

    private func cell(_ picture: CGImage?, _ color: UInt32, rate: Float, life: Float, speed: CGFloat, _ change: (CAEmitterCell) -> Void) -> CAEmitterCell {
        let cell = CAEmitterCell()
        (cell.contents, cell.color, cell.birthRate, cell.lifetime, cell.velocity) = (picture, Self.color(color), rate, life, speed)
        change(cell)
        return cell
    }

    /// Something that comes down all over the place, and has been for a while.
    private func rain(_ cells: [CAEmitterCell], since: Double) {
        let layer = CAEmitterLayer()
        (layer.emitterShape, layer.emitterMode) = (.line, .surface)
        (layer.emitterPosition, layer.emitterSize) = (CGPoint(x: size.width / 2, y: size.height + 14), CGSize(width: size.width * 1.1, height: 1))
        layer.beginTime = begins - since
        layer.emitterCells = cells
        root.addSublayer(layer)
    }

    /// Everything at once, from one point.
    private func burst(at point: CGPoint, after: Double, _ cells: [CAEmitterCell]) {
        let layer = CAEmitterLayer()
        (layer.emitterShape, layer.emitterPosition, layer.beginTime) = (.point, point, begins + after)
        layer.emitterCells = cells
        root.addSublayer(layer)
    }

    // MARK: Christmas

    private func snow() {
        let long = Float(size.height / 30)
        rain([
            cell(Self.dot, 0xFFFFFF, rate: 3.4, life: long, speed: 34) { ($0.velocityRange, $0.emissionLongitude, $0.emissionRange, $0.scale, $0.scaleRange, $0.alphaRange) = (12, Self.down, 0.5, 0.17, 0.09, 0.3) },
            cell(Self.flake, 0xFFFFFF, rate: 2, life: long, speed: 28) { ($0.velocityRange, $0.emissionLongitude, $0.emissionRange, $0.scale, $0.scaleRange, $0.spin, $0.spinRange) = (9, Self.down, 0.7, 0.24, 0.1, 0.3, 1.1) },
            cell(Self.flake, 0xE6F2FF, rate: 0.7, life: long, speed: 38) { ($0.velocityRange, $0.emissionLongitude, $0.emissionRange, $0.scale, $0.scaleRange, $0.spin, $0.spinRange) = (8, Self.down, 0.5, 0.42, 0.1, -0.2, 0.8) },
        ], since: 11)
    }

    private func snowyGround() {
        let from = min(beside(150), figure.midX - side * 46), to = max(beside(150), figure.midX - side * 46), low = ground - 9, path = CGMutablePath()
        path.move(to: CGPoint(x: from, y: low))
        path.addCurve(to: CGPoint(x: from + (to - from) * 0.45, y: low + 13), control1: CGPoint(x: from + 26, y: low + 13), control2: CGPoint(x: from + 50, y: low + 17))
        path.addCurve(to: CGPoint(x: to, y: low), control1: CGPoint(x: from + (to - from) * 0.72, y: low + 9), control2: CGPoint(x: to - 30, y: low + 16))
        path.closeSubpath()
        root.addSublayer(shape(path, 0xF2F7FF, line: 0xC3D3EC, 1))
    }

    private mutating func tree() {
        let tall = min(max(figure.height * 1.35, 84), 150), wide = tall * 0.74, middle = beside(wide * 0.62)
        let tree = CALayer()
        tree.frame = CGRect(x: middle - wide / 2, y: ground - 3, width: wide, height: tall)
        tree.addSublayer(shape(CGPath(rect: CGRect(x: wide / 2 - tall * 0.045, y: 0, width: tall * 0.09, height: tall * 0.16), transform: nil), 0x7A4B2A))
        for (tier, green) in [0x1E6B45 as UInt32, 0x26805A, 0x319A6B].enumerated() {
            let low = tall * [0.1, 0.33, 0.55][tier], high = low + tall * [0.44, 0.38, 0.34][tier], half = wide / 2 * [1, 0.78, 0.55][tier], path = CGMutablePath()
            path.move(to: CGPoint(x: wide / 2, y: high))
            path.addQuadCurve(to: CGPoint(x: wide / 2 + half, y: low), control: CGPoint(x: wide / 2 + half * 0.3, y: low + (high - low) * 0.38))
            let folds = 5 - tier
            for fold in 0..<folds {
                let x = wide / 2 + half - 2 * half * CGFloat(fold + 1) / CGFloat(folds)
                path.addQuadCurve(to: CGPoint(x: x, y: low), control: CGPoint(x: x + half / CGFloat(folds), y: low - tall * 0.055))
            }
            path.addQuadCurve(to: CGPoint(x: wide / 2, y: high), control: CGPoint(x: wide / 2 - half * 0.3, y: low + (high - low) * 0.38))
            tree.addSublayer(shape(path, green))
        }
        // Lights that take turns
        let colors: [UInt32] = [0xFF5D5D, 0xFFD166, 0x6FD3FF, 0xFF9F5A, 0xF7A8FF]
        for i in 0..<13 {
            let up = CGFloat(i) / 13, y = tall * (0.15 + 0.62 * up), x = wide / 2 + (wide / 2 * 0.76) * (1 - up) * (i % 2 == 0 ? 1 : -1) * dice.between(0.15, 0.95), color = colors[i % colors.count]
            let halo = light(color, tall * 0.2, at: CGPoint(x: x, y: y), 0.6), bulb = shape(CGPath(ellipseIn: CGRect(x: x - 2.6, y: y - 2.6, width: 5.2, height: 5.2), transform: nil), color), phase = dice.next(), pace = Double(dice.between(1.1, 2.2))
            loop(halo, "opacity", [0.1, 0.85, 0.1], pace, phase: phase)
            loop(bulb, "opacity", [0.55, 1, 0.55], pace, phase: phase)
            tree.addSublayer(halo); tree.addSublayer(bulb)
        }
        let top = CGPoint(x: wide / 2, y: tall * 0.9), glow = light(0xFFE08A, tall * 0.5, at: top, 0.7), star = shape(Self.star(at: top, tall * 0.085, points: 5, inner: 0.45), 0xFFD54A)
        loop(glow, "opacity", [0.4, 0.9, 0.4], 2.6)
        tree.addSublayer(glow); tree.addSublayer(star)
        root.addSublayer(tree)
        // Two presents
        for (x, side, box, ribbon) in [(middle - wide * 0.36, tall * 0.2, 0xE8364F as UInt32, 0xFFE08A as UInt32), (middle + wide * 0.3, tall * 0.15, 0x3E7BFA, 0xFFFFFF)] {
            let place = CGRect(x: x - side / 2, y: ground - 5, width: side, height: side * 0.82), thick = side * 0.16
            root.addSublayer(shape(CGPath(roundedRect: place, cornerWidth: 2, cornerHeight: 2, transform: nil), box))
            let band = CGMutablePath()
            band.addRect(CGRect(x: place.midX - thick / 2, y: place.minY, width: thick, height: place.height))
            band.addEllipse(in: CGRect(x: place.midX - side * 0.24, y: place.maxY - 1, width: side * 0.24, height: side * 0.16))
            band.addEllipse(in: CGRect(x: place.midX, y: place.maxY - 1, width: side * 0.24, height: side * 0.16))
            root.addSublayer(shape(band, ribbon))
        }
    }

    private static func star(at middle: CGPoint, _ radius: CGFloat, points: Int, inner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<points * 2 {
            let far = i % 2 == 0 ? radius : radius * inner, turn = CGFloat(i) * .pi / CGFloat(points) + .pi / 2, point = CGPoint(x: middle.x + cos(turn) * far, y: middle.y + sin(turn) * far)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    // MARK: Fireworks

    /// A rocket climbs, and its sparks hang in the air for a moment before they fall.
    private mutating func rocket(to point: CGPoint, at time: Double, _ color: UInt32) {
        let rise = 0.55, spark = shape(CGPath(ellipseIn: CGRect(x: -1.6, y: -4, width: 3.2, height: 8), transform: nil), 0xFFF1C9)
        spark.position = CGPoint(x: point.x, y: -20)
        spark.opacity = 0
        once(spark, "position", [NSValue(point: CGPoint(x: point.x + dice.between(-26, 26), y: ground)), NSValue(point: point)], rise, after: time)
        once(spark, "opacity", [0, 1, 1, 0], rise, after: time)
        root.addSublayer(spark)
        let flash = light(color, 190, at: point, 0)
        once(flash, "opacity", [0, 0.85, 0], 0.7, after: time + rise)
        root.addSublayer(flash)
        sparks(at: point, after: time + rise, [(color, 128, 1700), (0xFFFFFF, 66, 700)], life: 1.35, fall: -58)
    }

    /// Every spark draws a line behind it that goes out by itself.
    private func sparks(at point: CGPoint, after: Double, _ kinds: [(color: UInt32, speed: CGFloat, rate: Float)], life: Float, fall: CGFloat) {
        burst(at: point, after: after, kinds.map { kind in
            cell(Self.disc, kind.color, rate: kind.rate, life: life, speed: kind.speed) {
                ($0.duration, $0.lifetimeRange, $0.velocityRange, $0.emissionRange, $0.yAcceleration) = (0.05, life * 0.3, kind.speed * 0.3, 2 * .pi, fall)
                ($0.scale, $0.scaleRange, $0.scaleSpeed, $0.alphaSpeed) = (0.17, 0.05, -0.06, -0.6 / life)
                $0.emitterCells = [cell(Self.disc, kind.color, rate: 42, life: 0.42, speed: 0) { ($0.scale, $0.scaleSpeed, $0.alphaSpeed) = (0.6, -1.1, -2.2) }]
            }
        })
    }

    private mutating func fireworks(_ colors: [UInt32], every seconds: Double) {
        var time = 0.3, i = 0
        while time < Self.length - 2 {
            // Left and right in turn, and always in the upper half, where the dialog is not in front of them.
            let x = size.width * (i % 2 == 0 ? dice.between(0.12, 0.42) : dice.between(0.55, 0.88)), y = size.height * dice.between(0.62, 0.86)
            rocket(to: CGPoint(x: x, y: y), at: time, colors[i % colors.count])
            time += seconds * Double(dice.between(0.75, 1.3)); i += 1
        }
    }

    private func confetti(_ colors: [UInt32]) {
        rain(colors.map { color in
            cell(Self.paper, color, rate: 1.6, life: Float(size.height / 58), speed: 62) {
                ($0.velocityRange, $0.emissionLongitude, $0.emissionRange, $0.xAcceleration, $0.scale, $0.scaleRange, $0.spin, $0.spinRange) = (22, Self.down, 0.6, 3, 0.34, 0.12, 2, 7)
            }
        }, since: 1.5)
    }

    // MARK: Makar Sankranti

    private mutating func kites() {
        let hand = CGPoint(x: figure.midX + side * figure.width * 0.36, y: figure.minY + figure.height * 0.52), wide = size.width, tall = size.height
        let colors: [(UInt32, UInt32)] = [(0xE8364F, 0xFFC53A), (0x3E7BFA, 0xFFFFFF), (0x8E44D6, 0xFF8FC0), (0x1FA971, 0xFFE27A)]
        // The first is his own, the others belong to somebody further away.
        let places: [(CGPoint, CGPoint, CGFloat)] = [(CGPoint(x: wide / 2 + side * wide * 0.1, y: tall * 0.84), hand, 1.25), (CGPoint(x: wide * 0.2, y: tall * 0.68), CGPoint(x: wide * 0.02, y: ground), 0.8),
                                                     (CGPoint(x: wide * 0.83, y: tall * 0.74), CGPoint(x: wide * 0.98, y: ground), 0.7), (CGPoint(x: wide * 0.34, y: tall * 0.93), CGPoint(x: wide * 0.12, y: ground), 0.58)]
        for (i, (home, end, scale)) in places.enumerated() {
            let steps = 48, sway = CGSize(width: dice.between(22, 34) * scale, height: dice.between(9, 16) * scale), phase = dice.next() * 2 * .pi, pace = Double(dice.between(4.2, 6))
            let way = (0...steps).map { step -> (place: CGPoint, turn: CGFloat) in
                let t = CGFloat(step) / CGFloat(steps) * 2 * .pi + phase
                return (CGPoint(x: home.x + sin(t) * sway.width + sin(2 * t + 1) * sway.width * 0.25, y: home.y + cos(2 * t) * sway.height), -cos(t) * 0.2 + sin(3 * t) * 0.05)
            }
            let kite = CALayer(), (w, h) = (22 * scale, 28 * scale)
            func corner(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            func piece(_ points: [CGPoint]) -> CGPath { let path = CGMutablePath(); path.addLines(between: points); path.closeSubpath(); return path }
            kite.addSublayer(shape(piece([corner(0, 1), corner(1, 0.15), corner(0, -1), corner(-1, 0.15)]), colors[i].0))
            kite.addSublayer(shape(piece([corner(0, 1), corner(1, 0.15), corner(0, 0.15)]), colors[i].1)); kite.addSublayer(shape(piece([corner(0, -1), corner(-1, 0.15), corner(0, 0.15)]), colors[i].1))
            kite.addSublayer(shape(piece([corner(0, -0.94), corner(0.3, -1.4), corner(-0.3, -1.4)]), colors[i].0))
            let spars = CGMutablePath()
            spars.addLines(between: [corner(0, 1), corner(0, -1)]); spars.move(to: corner(-1, 0.15)); spars.addQuadCurve(to: corner(1, 0.15), control: corner(0, 0.62))
            kite.addSublayer(shape(spars, line: 0x4A2E1C, 1.1))
            func string(_ from: CGPoint) -> CGPath { let path = CGMutablePath(); path.move(to: from); path.addQuadCurve(to: end, control: CGPoint(x: from.x + (end.x - from.x) * 0.35, y: from.y + (end.y - from.y) * 0.72)); return path }
            let line = shape(string(way[0].place), line: 0xC9B48F, 1.1)
            // Many small steps, so that the string stays tied to the kite.
            loop(line, "path", way.map { string($0.place) }, pace, isSoft: false)
            loop(kite, "position", way.map { NSValue(point: $0.place) }, pace, isSoft: false)
            loop(kite, "transform.rotation.z", way.map { $0.turn }, pace, isSoft: false)
            root.addSublayer(line); root.addSublayer(kite)
        }
    }

    // MARK: Petals

    /// Three of them, drawn once.
    private static let petal: [CGImage] = [9, 12, 6].compactMap { bend in
        sprite(32) { context in
            context.move(to: CGPoint(x: 3, y: 14))
            context.addQuadCurve(to: CGPoint(x: 29, y: 19), control: CGPoint(x: 15, y: 16 + bend))
            context.addQuadCurve(to: CGPoint(x: 3, y: 14), control: CGPoint(x: 18, y: 16 - bend * 0.7))
            context.fillPath()
        }
    }

    /// Petals drifting down.
    private func petals(_ colors: [UInt32], rate: Float) {
        rain(colors.flatMap { color in Self.petal.map { picture in
            cell(picture, color, rate: rate / Float(colors.count * Self.petal.count), life: Float(size.height / 34), speed: 36) {
                ($0.velocityRange, $0.emissionLongitude, $0.emissionRange, $0.xAcceleration, $0.scale, $0.scaleRange, $0.spin, $0.spinRange) = (14, Self.down, 0.8, -2, 0.4, 0.14, 0.4, 2.2)
            }
        } }, since: 5)
    }

    // MARK: Holi

    private mutating func powder() {
        let colors: [UInt32] = [0xFF2E93, 0xFFC400, 0x1FB6FF, 0x2ED573, 0x9B5CFF, 0xFF7A1A]
        var time = 0.25
        for i in 0..<15 where time < Self.length - 2 {
            let isLow = i % 3 == 0, point = CGPoint(x: isLow ? figure.midX + side * dice.between(10, 120) : size.width * dice.between(0.12, 0.88), y: isLow ? figure.minY + figure.height * dice.between(0.2, 1) : size.height * dice.between(0.45, 0.88)), color = colors[i % colors.count]
            burst(at: point, after: time, [
                cell(Self.puff, color, rate: 190, life: 3.2, speed: 17) { ($0.duration, $0.lifetimeRange, $0.velocityRange, $0.emissionRange, $0.yAcceleration, $0.scale, $0.scaleRange, $0.scaleSpeed, $0.alphaSpeed, $0.spinRange) = (0.12, 0.6, 24, 2 * .pi, -4, 0.42, 0.18, 0.2, -0.33, 1) },
                cell(Self.disc, color, rate: 700, life: 1.5, speed: 92) { ($0.duration, $0.lifetimeRange, $0.velocityRange, $0.emissionRange, $0.yAcceleration, $0.scale, $0.scaleRange, $0.alphaSpeed) = (0.08, 0.5, 60, 2 * .pi, -70, 0.12, 0.09, -0.6) },
            ])
            time += Double(dice.between(0.35, 0.6))
        }
    }

    // MARK: Eid

    private mutating func stars(_ count: Int, _ color: UInt32) {
        for _ in 0..<count {
            let point = CGPoint(x: size.width * dice.between(0.05, 0.95), y: size.height * dice.between(0.46, 0.97)), star = shape(Self.star(at: .zero, dice.between(3, 7), points: 4, inner: 0.3), color)
            star.position = point
            let phase = dice.next(), pace = Double(dice.between(1.6, 3.2))
            loop(star, "opacity", [0.1, 1, 0.1], pace, phase: phase)
            loop(star, "transform.scale", [0.6, 1.15, 0.6], pace, phase: phase)
            root.addSublayer(star)
        }
    }

    private func crescent() {
        let radius: CGFloat = 46, moon = CALayer(), home = CGPoint(x: size.width / 2 - side * size.width * 0.02, y: size.height * 0.82)
        let whole = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil), bite = CGPath(ellipseIn: CGRect(x: -radius * 0.46, y: -radius * 0.66, width: radius * 1.66, height: radius * 1.66), transform: nil)
        moon.addSublayer(light(0xFFDF8E, radius * 5, at: .zero, 0.5))
        moon.addSublayer(shape(whole.subtracting(bite), 0xF7CE68))
        let star = shape(Self.star(at: CGPoint(x: radius * 0.42, y: radius * 0.12), 11, points: 5, inner: 0.42), 0xFFE9B0)
        moon.addSublayer(star)
        moon.position = home
        once(moon, "position", [NSValue(point: CGPoint(x: home.x - side * 40, y: home.y - 90)), NSValue(point: home)], 2.6, after: 0)
        loop(moon, "transform.rotation.z", [-0.05, 0.05, -0.05], 6)
        root.addSublayer(moon)
    }

    private mutating func lanterns() {
        for (x, long, scale) in [(0.13, 0.2, 1.0), (0.29, 0.11, 0.75), (0.87, 0.16, 0.9)] as [(CGFloat, CGFloat, CGFloat)] {
            let lantern = CALayer(), chain = size.height * long, (w, h) = (26 * scale, 42 * scale)
            // Hangs from a hook at the top, and swings around it.
            lantern.position = CGPoint(x: size.width * x, y: size.height)
            lantern.addSublayer(shape({ let path = CGMutablePath(); path.addLines(between: [.zero, CGPoint(x: 0, y: -chain)]); return path }(), line: 0xD9A441, 1.3))
            lantern.addSublayer(light(0xFFB84D, h * 3, at: CGPoint(x: 0, y: -chain - h * 0.6), 0.6))
            let cap = CGMutablePath(), body = CGMutablePath(), pane = CGMutablePath(), top = -chain
            cap.move(to: CGPoint(x: 0, y: top)); cap.addQuadCurve(to: CGPoint(x: w * 0.42, y: top - h * 0.24), control: CGPoint(x: w * 0.1, y: top - h * 0.2)); cap.addLine(to: CGPoint(x: -w * 0.42, y: top - h * 0.24)); cap.addQuadCurve(to: CGPoint(x: 0, y: top), control: CGPoint(x: -w * 0.1, y: top - h * 0.2))
            body.addLines(between: [CGPoint(x: -w * 0.4, y: top - h * 0.24), CGPoint(x: w * 0.4, y: top - h * 0.24), CGPoint(x: w * 0.5, y: top - h * 0.62), CGPoint(x: w * 0.3, y: top - h), CGPoint(x: -w * 0.3, y: top - h), CGPoint(x: -w * 0.5, y: top - h * 0.62)]); body.closeSubpath()
            pane.addLines(between: [CGPoint(x: -w * 0.27, y: top - h * 0.31), CGPoint(x: w * 0.27, y: top - h * 0.31), CGPoint(x: w * 0.34, y: top - h * 0.62), CGPoint(x: w * 0.2, y: top - h * 0.92), CGPoint(x: -w * 0.2, y: top - h * 0.92), CGPoint(x: -w * 0.34, y: top - h * 0.62)]); pane.closeSubpath()
            let flame = shape(pane, 0xFFD98A)
            loop(flame, "opacity", [0.8, 1, 0.86, 1, 0.8], 1.7, phase: dice.next())
            for part in [shape(body, 0xB07A2A), flame, shape(cap, 0xD9A441), shape({ let path = CGMutablePath(); path.addLines(between: [CGPoint(x: 0, y: top - h * 0.31), CGPoint(x: 0, y: top - h * 0.92)]); path.move(to: CGPoint(x: -w * 0.34, y: top - h * 0.62)); path.addLine(to: CGPoint(x: w * 0.34, y: top - h * 0.62)); return path }(), line: 0xB07A2A, 1.4)] { lantern.addSublayer(part) }
            loop(lantern, "transform.rotation.z", [-0.06, 0.06, -0.06], Double(dice.between(3.4, 4.6)), phase: dice.next())
            root.addSublayer(lantern)
        }
    }

    // MARK: Raksha Bandhan

    /// The thread is laid from both sides, and the flower opens in the middle.
    private func rosette() {
        let middle = CGPoint(x: size.width / 2, y: size.height * 0.84), reach = min(size.width * 0.42, 200)
        for (shift, color, width) in [(0, 0xC4213B, 5), (.pi, 0xF6B93B, 3)] as [(CGFloat, UInt32, CGFloat)] {
            for way in [-1.0, 1] as [CGFloat] {
                let path = CGMutablePath()
                path.move(to: middle)
                for step in 1...60 { let t = CGFloat(step) / 60; path.addLine(to: CGPoint(x: middle.x + way * reach * t, y: middle.y - 26 * t * t + sin(t * 22 + shift) * 3.4 * (1 - t * 0.3))) }
                let thread = shape(path, line: color, width)
                once(thread, "strokeEnd", [0, 1], 0.9, after: 0.4)
                root.addSublayer(thread)
            }
        }
        let flower = CALayer()
        flower.position = middle
        flower.addSublayer(light(0xFFD98A, 170, at: .zero, 0.45))
        for (ring, (far, color)) in [(30, 0xC4213B), (23, 0xF6B93B), (15, 0xE8364F)].enumerated() as EnumeratedSequence<[(CGFloat, UInt32)]> {
            let path = CGMutablePath(), count = 12
            for petal in 0..<count {
                let turn = CGAffineTransform(rotationAngle: (CGFloat(petal) + (ring % 2 == 0 ? 0 : 0.5)) * 2 * .pi / CGFloat(count))
                path.addEllipse(in: CGRect(x: -far * 0.2, y: far * 0.25, width: far * 0.4, height: far * 0.75), transform: turn)
            }
            let petals = shape(path, color)
            petals.fillRule = .nonZero
            flower.addSublayer(petals)
        }
        flower.addSublayer(shape(CGPath(ellipseIn: CGRect(x: -7, y: -7, width: 14, height: 14), transform: nil), 0xFFF4DC))
        once(flower, "transform.scale", [0, 1.18, 0.95, 1], 0.7, after: 1.1)
        loop(flower, "transform.rotation.z", [-0.12, 0.12, -0.12], 6)
        root.addSublayer(flower)
    }

    // MARK: Ganesh Chaturthi

    /// Marigolds and mango leaves over the door.
    private mutating func garland() {
        let hooks = 4, top = size.height - 14, gap = (size.width - 40) / CGFloat(hooks - 1), sag: CGFloat = 46, all = CALayer()
        all.frame = CGRect(origin: .zero, size: size)
        func spot(_ swag: Int, _ t: CGFloat) -> CGPoint { CGPoint(x: 20 + gap * (CGFloat(swag) + t), y: top - sag * 4 * t * (1 - t)) }
        let string = CGMutablePath()
        string.move(to: spot(0, 0))
        for swag in 0..<hooks - 1 { for step in 1...16 { string.addLine(to: spot(swag, CGFloat(step) / 16)) } }
        all.addSublayer(shape(string, line: 0x2E7D4F, 2))
        for swag in 0..<hooks - 1 { for leaf in 0..<4 {
            let place = spot(swag, (CGFloat(leaf) + 0.5) / 4), path = CGMutablePath(), long = dice.between(26, 32), layer = shape(path, 0x3FA45B)
            path.move(to: .zero); path.addQuadCurve(to: CGPoint(x: 0, y: -long), control: CGPoint(x: 11, y: -long * 0.45)); path.addQuadCurve(to: .zero, control: CGPoint(x: -11, y: -long * 0.45))
            layer.path = path
            layer.position = place
            loop(layer, "transform.rotation.z", [-0.1, 0.1, -0.1], Double(dice.between(2.4, 3.4)), phase: dice.next())
            all.addSublayer(layer)
        } }
        for swag in 0..<hooks - 1 { for step in 0...(swag == hooks - 2 ? 8 : 7) {
            let place = spot(swag, CGFloat(step) / 8), radius = dice.between(8.5, 10.5), (outer, inner): (UInt32, UInt32) = (swag * 8 + step) % 2 == 0 ? (0xFF9A1F, 0xF2711C) : (0xFFC53A, 0xFFA21F), path = CGMutablePath(), heart = CGMutablePath()
            for petal in 0..<9 { let turn = CGFloat(petal) * 2 * .pi / 9; path.addEllipse(in: CGRect(x: cos(turn) * radius * 0.62 - radius * 0.42, y: sin(turn) * radius * 0.62 - radius * 0.42, width: radius * 0.84, height: radius * 0.84)) }
            path.addEllipse(in: CGRect(x: -radius * 0.7, y: -radius * 0.7, width: radius * 1.4, height: radius * 1.4))
            for petal in 0..<6 { let turn = CGFloat(petal) * .pi / 3; heart.addEllipse(in: CGRect(x: cos(turn) * radius * 0.3 - radius * 0.24, y: sin(turn) * radius * 0.3 - radius * 0.24, width: radius * 0.48, height: radius * 0.48)) }
            let flower = CALayer()
            flower.addSublayer(shape(path, outer)); flower.addSublayer(shape(heart, inner))
            flower.position = place
            all.addSublayer(flower)
        } }
        once(all, "position", [NSValue(point: CGPoint(x: size.width / 2, y: size.height / 2 + 90)), NSValue(point: CGPoint(x: size.width / 2, y: size.height / 2 - 6)), NSValue(point: CGPoint(x: size.width / 2, y: size.height / 2))], 0.9, after: 0.1)
        root.addSublayer(all)
    }

    // MARK: Dussehra

    private func embers() {
        let layer = CAEmitterLayer()
        (layer.emitterShape, layer.emitterPosition, layer.emitterSize, layer.beginTime) = (.line, CGPoint(x: size.width / 2, y: ground - 6), CGSize(width: size.width * 0.9, height: 1), begins - 3)
        layer.emitterCells = [0xFFB347, 0xFF7A1A].map { color in
            cell(Self.disc, color, rate: 9, life: 5, speed: 46) { ($0.velocityRange, $0.lifetimeRange, $0.emissionLongitude, $0.emissionRange, $0.scale, $0.scaleRange, $0.alphaSpeed, $0.xAcceleration) = (24, 1.5, Self.up, 0.6, 0.1, 0.06, -0.2, 2) }
        }
        root.addSublayer(layer)
    }

    /// Fiery arrows, one after the other, and a shower of gold where each of them gets to.
    private mutating func arrows() {
        let hand = CGPoint(x: figure.midX + side * figure.width * 0.3, y: figure.minY + figure.height * 0.62)
        for (i, time) in [0.4, 2.9, 6.9, 10.2].enumerated() where time < Self.length - 2 {
            let goal = CGPoint(x: size.width / 2 + side * size.width * [0.24, -0.06, 0.32, 0.08][i], y: size.height * [0.8, 0.88, 0.74, 0.84][i]), way = CGMutablePath(), flight = 0.75
            way.move(to: hand); way.addQuadCurve(to: goal, control: CGPoint(x: hand.x + (goal.x - hand.x) * 0.3, y: hand.y + (goal.y - hand.y) * 0.75))
            let arrow = CALayer(), shaft = CGMutablePath(), head = CGMutablePath(), feather = CGMutablePath()
            shaft.addLines(between: [CGPoint(x: -17, y: 0), CGPoint(x: 14, y: 0)])
            head.addLines(between: [CGPoint(x: 21, y: 0), CGPoint(x: 11, y: 4.6), CGPoint(x: 11, y: -4.6)]); head.closeSubpath()
            for back in [-17.0, -13, -9] { feather.move(to: CGPoint(x: back, y: 0)); feather.addLine(to: CGPoint(x: back - 4.5, y: 4.5)); feather.move(to: CGPoint(x: back, y: 0)); feather.addLine(to: CGPoint(x: back - 4.5, y: -4.5)) }
            for part in [light(0xFFA53A, 74, at: CGPoint(x: 13, y: 0), 0.85), shape(shaft, line: 0x8A5A2B, 2.2), shape(feather, line: 0xFFF1D6, 1.5), shape(head, 0xFFE08A)] { arrow.addSublayer(part) }
            arrow.position = hand
            arrow.opacity = 0
            let fly = CAKeyframeAnimation(keyPath: "position")
            (fly.path, fly.rotationMode, fly.duration, fly.beginTime, fly.fillMode, fly.isRemovedOnCompletion) = (way, .rotateAuto, flight, begins + time, .both, false)
            fly.timingFunction = CAMediaTimingFunction(name: .easeOut)
            arrow.add(fly, forKey: "fly")
            once(arrow, "opacity", [0, 1, 1, 1, 0], flight, after: time)
            root.addSublayer(arrow)
            // Sparks along the way
            let trail = CAEmitterLayer(), follow = CAKeyframeAnimation(keyPath: "emitterPosition")
            (trail.emitterShape, trail.emitterPosition, trail.beginTime) = (.point, hand, 0)
            let spark = cell(Self.disc, 0xFFC14D, rate: 130, life: 0.7, speed: 16) { ($0.velocityRange, $0.emissionRange, $0.yAcceleration, $0.scale, $0.scaleRange, $0.alphaSpeed, $0.beginTime, $0.duration) = (14, 2 * .pi, -40, 0.1, 0.06, -1.3, begins + time, flight) }
            trail.emitterCells = [spark]
            (follow.path, follow.duration, follow.beginTime, follow.fillMode, follow.isRemovedOnCompletion, follow.timingFunction) = (way, flight, begins + time, .both, false, fly.timingFunction)
            trail.add(follow, forKey: "follow")
            root.addSublayer(trail)
            let flash = light(0xFFC14D, 230, at: goal, 0)
            once(flash, "opacity", [0, 0.9, 0], 0.8, after: time + flight * 0.95)
            root.addSublayer(flash)
            sparks(at: goal, after: time + flight * 0.95, [(0xFFD166, 138, 1700), (0xFF7A1A, 84, 1100)], life: 1.75, fall: -78)
        }
    }

    // MARK: Diwali

    private mutating func lamps() {
        for i in 0..<5 {
            let wide: CGFloat = 34, x = beside(26 + CGFloat(i) * 46), y = ground - 4 + (i % 2 == 0 ? 0 : 4)
            guard x > wide / 2, x < size.width - wide / 2 else { continue }
            let lamp = CALayer(), bowl = CGMutablePath(), rim = CGMutablePath(), (w, h) = (wide / 2, wide * 0.36)
            bowl.move(to: CGPoint(x: -w, y: h)); bowl.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: -w * 0.9, y: h * 0.25), control2: CGPoint(x: -w * 0.5, y: 0)); bowl.addCurve(to: CGPoint(x: w * 1.12, y: h * 1.08), control1: CGPoint(x: w * 0.5, y: 0), control2: CGPoint(x: w * 0.86, y: h * 0.25)); bowl.closeSubpath()
            rim.move(to: CGPoint(x: -w, y: h)); rim.addQuadCurve(to: CGPoint(x: w * 1.12, y: h * 1.08), control: CGPoint(x: 0, y: h * 0.72))
            let dots = CGMutablePath()
            for dot in -2...2 { dots.addEllipse(in: CGRect(x: CGFloat(dot) * w * 0.32 - 1.1, y: h * 0.44 + abs(CGFloat(dot)) * 0.7, width: 2.2, height: 2.2)) }
            let wick = CGPoint(x: w * 0.42, y: h * 0.96), flame = CALayer()
            func drop(_ half: CGFloat, _ tall: CGFloat) -> CGPath {
                let path = CGMutablePath()
                path.move(to: .zero); path.addCurve(to: CGPoint(x: 0, y: tall), control1: CGPoint(x: half * 1.7, y: tall * 0.16), control2: CGPoint(x: half * 0.5, y: tall * 0.62)); path.addCurve(to: .zero, control1: CGPoint(x: -half * 0.5, y: tall * 0.62), control2: CGPoint(x: -half * 1.7, y: tall * 0.16))
                return path
            }
            let halo = light(0xFFB03A, 104, at: CGPoint(x: wick.x, y: wick.y + 9), 0.7), pace = Double(dice.between(0.8, 1.2)), phase = dice.next()
            loop(halo, "opacity", [0.5, 0.78, 0.56, 0.72, 0.5], pace * 1.4, phase: phase)
            flame.addSublayer(shape(drop(5.2, 20), 0xFF9A1F)); flame.addSublayer(shape(drop(2.9, 12), 0xFFF0A8))
            flame.position = wick
            loop(flame, "transform.scale.y", [1, 1.18, 0.9, 1.1, 1], pace, phase: phase)
            loop(flame, "transform.rotation.z", [-0.07, 0.08, -0.03, 0.06, -0.07], pace * 1.3, phase: phase)
            for part in [halo, shape(bowl, 0xB5532A), shape(rim, line: 0xE8935A, 2), shape(dots, 0xFFE9C9), flame] { lamp.addSublayer(part) }
            lamp.position = CGPoint(x: x, y: y)
            // Lit one after the other
            once(flame, "opacity", [0, 1], 0.25, after: 0.2 + Double(i) * 0.16)
            root.addSublayer(lamp)
        }
    }
}

/// The window it is in: behind the figure, in front of everything else, and never in anybody's way.
final class SceneryWindow: FloatingPanel {
    static let scale: CGFloat = 0.42
    private var end: Task<Void, Never>?

    /// Next to the figure, on the side where there is more room, and never past the edge of the display.
    static func place(around figure: CGRect, in screen: CGRect) -> CGRect {
        let size = CGSize(width: min(figure.width / 2 + 146, screen.width), height: min(figure.height + 24, screen.height)), isLeft = figure.midX > screen.midX
        let x = isLeft ? figure.maxX + 6 - size.width : figure.minX - 6
        return CGRect(x: min(max(x, screen.minX), screen.maxX - size.width), y: min(max(figure.minY - 6, screen.minY), screen.maxY - size.height), width: size.width, height: size.height).integral
    }

    init(_ festival: Festival, around figure: CGRect, in screen: CGRect) {
        let place = Self.place(around: figure, in: screen)
        super.init(size: place.size)
        takesKeys = false
        hasShadow = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        setFrame(place, display: false)
        let view = NSView(frame: CGRect(origin: .zero, size: place.size))
        view.wantsLayer = true
        contentView = view
        view.layer?.addSublayer(Self.scene(festival, size: place.size, figure: figure.offsetBy(dx: -place.minX, dy: -place.minY), begins: CACurrentMediaTime() + 0.05, seed: UInt64.random(in: 1...9999)))
    }

    static func scene(_ festival: Festival, size: CGSize, figure: CGRect, begins: CFTimeInterval, seed: UInt64) -> CALayer {
        let large = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        var scenery = Scenery(size: size.applying(large), figure: figure.applying(large), begins: begins, seed: seed)
        let layer = scenery.layer(for: festival)
        (layer.anchorPoint, layer.position) = (.zero, .zero)
        layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        return layer
    }

    func begin(done: @escaping @MainActor () -> Void) {
        orderFrontRegardless()
        CATransaction.flush()
        end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Scenery.length + 0.3))
            guard !Task.isCancelled else { return }
            self?.vanish()
            done()
        }
    }

    /// Fades away, and gives back everything it takes up.
    func vanish() {
        end?.cancel()
        leave()
        Task { try? await Task.sleep(for: .milliseconds(500)); contentView = nil }
    }
}
