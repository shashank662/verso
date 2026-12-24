import AppKit
import QuartzCore
import SwiftUI

/// Strokes of a broad brush. Every number gives strokes of its own, and always the same ones, so nothing changes under the words
/// when a window is laid out again.
enum Brush {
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

    /// How far its ends are torn.
    private static let tear: CGFloat = 16
    /// How far in from its ends a surface is whole for certain. Words keep this distance.
    static let margin: CGFloat = 22
    /// How far below the surface the line runs, and with it the closest a figure can be.
    static let reach: CGFloat = 24

    /// One end of a stroke: the bristles let go one after the other, in soft pointed fingers.
    private static func fringe(_ path: CGMutablePath, x: CGFloat, from y0: CGFloat, to y1: CGFloat, reach: CGFloat, out: CGFloat, coarse: CGFloat, _ dice: inout Dice) {
        let count = max(2, Int((abs(y1 - y0) / coarse).rounded())), step = (y1 - y0) / CGFloat(count)
        var y = y0, inner = path.currentPoint.x
        for i in 0..<count {
            let isLast = i == count - 1, next = isLast ? y1 : y + step * dice.between(0.75, 1.2), round = sin((CGFloat(i) + 0.5) / CGFloat(count) * .pi)
            let long = reach * (0.25 + 0.75 * round) * dice.between(0.35, 1), tip = CGPoint(x: x + out * long, y: (y + next) / 2 + step * dice.between(-0.18, 0.18))
            let valley = isLast ? x - out * reach * 0.1 : x + out * reach * dice.between(-0.12, 0.22) * round
            path.addCurve(to: tip, control1: CGPoint(x: inner + (tip.x - inner) * 0.62, y: y + (tip.y - y) * 0.12), control2: CGPoint(x: tip.x, y: tip.y - (tip.y - y) * 0.42))
            path.addCurve(to: CGPoint(x: valley, y: next), control1: CGPoint(x: tip.x, y: tip.y + (next - tip.y) * 0.42), control2: CGPoint(x: valley + (tip.x - valley) * 0.62, y: next - (next - tip.y) * 0.12))
            (inner, y) = (valley, next)
        }
    }

    /// One broad stroke: blunt where the brush was put down, torn where it was lifted, and never quite straight.
    private static func stroke(_ box: CGRect, rightwards: Bool, tear: CGFloat, coarse: CGFloat, _ dice: inout Dice) -> CGPath {
        let path = CGMutablePath(), blunt: CGFloat = 4, wave = min(2, box.height * 0.035)
        let left = box.minX + (rightwards ? blunt : tear), right = box.maxX - (rightwards ? tear : blunt)
        func edge(_ y: CGFloat, _ from: CGFloat, _ to: CGFloat) {
            let (a, b) = (dice.between(-wave, wave), dice.between(-wave, wave))
            path.addCurve(to: CGPoint(x: to, y: y), control1: CGPoint(x: from + (to - from) * 0.33, y: y + a), control2: CGPoint(x: from + (to - from) * 0.66, y: y + b))
        }
        path.move(to: CGPoint(x: left, y: box.minY))
        edge(box.minY, left, right)
        fringe(path, x: right, from: box.minY, to: box.maxY, reach: rightwards ? tear : blunt, out: 1, coarse: rightwards ? coarse : coarse * 2.2, &dice)
        edge(box.maxY, right, left)
        fringe(path, x: left, from: box.maxY, to: box.minY, reach: rightwards ? blunt : tear, out: -1, coarse: rightwards ? coarse * 2.2 : coarse, &dice)
        path.closeSubpath()
        // A few single bristles went on a little further.
        for _ in 0..<Int(box.height / 17) {
            let y = dice.between(box.minY + box.height * 0.16, box.maxY - box.height * 0.16), long = dice.between(tear * 0.5, tear * 1.1), thick = dice.between(0.9, 2.1)
            let middle = (rightwards ? right + tear * 0.75 : left - tear * 0.75) + dice.between(-3, 5) * (rightwards ? 1 : -1)
            path.move(to: CGPoint(x: middle - long / 2, y: y))
            path.addQuadCurve(to: CGPoint(x: middle + long / 2, y: y + dice.between(-1, 1)), control: CGPoint(x: middle, y: y + thick))
            path.addQuadCurve(to: CGPoint(x: middle - long / 2, y: y), control: CGPoint(x: middle, y: y - thick))
            path.closeSubpath()
        }
        return path
    }

    static func rows(in box: CGRect) -> Int { max(2, min(9, Int((box.height / 64).rounded()))) }

    /// A surface to write on: a few strokes back and forth. All of the box is covered, but for `margin` at its ends.
    static func surface(_ box: CGRect, seed: UInt64) -> CGPath {
        var dice = Dice(seed), whole: CGPath?
        let rows = rows(in: box), height = box.height / CGFloat(rows)
        for row in 0..<rows {
            let isLowest = row == 0, isHighest = row == rows - 1, (l, r) = (dice.between(-5, 4), dice.between(-4, 5))
            let place = CGRect(x: box.minX + l, y: box.minY + CGFloat(row) * height - (isLowest ? 0 : 5), width: box.width + r - l, height: height + (isLowest ? 0 : 5) + (isHighest ? 0 : 3))
            let next = stroke(place, rightwards: (UInt64(row) + seed) % 2 == 0, tear: tear, coarse: 7.5, &dice)
            // One outline around all of them, so that they can have a rim.
            whole = whole?.union(next) ?? next
        }
        return whole ?? CGPath(rect: box, transform: nil)
    }

    /// A small dab, for something to press.
    static func dab(_ box: CGRect, seed: UInt64) -> CGPath {
        var dice = Dice(seed &* 31 &+ 7)
        return stroke(box, rightwards: seed % 2 == 0, tear: 9, coarse: 6, &dice)
    }

    /// The line under the surface. It starts at the figure's brush, swings up to the surface and runs along its edge until the
    /// paint is used up.
    static func line(_ box: CGRect, side: Balloon.Side, tip: CGPoint, seed: UInt64) -> CGPath {
        var dice = Dice(seed &+ 99)
        let path = CGMutablePath()
        guard side == .below || side == .above else {
            // Beside the figure it is two: one along the lower edge, and a short one that comes from him.
            let edge = side == .right ? box.maxX : box.minX, way: CGFloat = side == .right ? -1 : 1, half: CGFloat = 8
            path.addPath(stroke(CGRect(x: box.minX - 6, y: box.minY - 8, width: box.width * 0.8, height: 20), rightwards: side == .left, tear: 30, coarse: 5, &dice))
            path.move(to: tip)
            path.addQuadCurve(to: CGPoint(x: edge + way * 12, y: tip.y + half), control: CGPoint(x: edge, y: tip.y + 1))
            path.addLine(to: CGPoint(x: edge + way * 12, y: tip.y - half))
            path.addQuadCurve(to: tip, control: CGPoint(x: edge, y: tip.y - 4))
            path.closeSubpath()
            return path
        }
        // Drawn as if the figure stood below and to the right, and then turned over to where he is.
        let isLeft = tip.x < box.midX, isAbove = side == .above
        let x = isLeft ? box.minX + box.maxX - tip.x : tip.x, out = min(isAbove ? box.maxY - tip.y : tip.y - box.minY, -10) + box.minY, start = CGPoint(x: min(max(x, box.midX), box.maxX + 30), y: out)
        let low = box.minY - 6, thick: CGFloat = 15, bend: CGFloat = 38, end = box.minX + 14
        path.move(to: start)
        path.addCurve(to: CGPoint(x: start.x - bend, y: low + thick), control1: CGPoint(x: start.x + 5, y: start.y + (low - start.y) * 0.75), control2: CGPoint(x: start.x - bend * 0.35, y: low + thick))
        path.addCurve(to: CGPoint(x: end, y: low + thick - 1), control1: CGPoint(x: start.x - bend - 60, y: low + thick + 2), control2: CGPoint(x: end + 60, y: low + thick - 2))
        fringe(path, x: end, from: low + thick - 1, to: low, reach: 30, out: -1, coarse: 5, &dice)
        path.addCurve(to: CGPoint(x: start.x - bend - 6, y: low + 1), control1: CGPoint(x: end + 70, y: low - 2), control2: CGPoint(x: start.x - bend - 70, y: low + 2))
        path.addCurve(to: start, control1: CGPoint(x: start.x - bend * 0.45, y: low), control2: CGPoint(x: start.x - 5, y: start.y + (low - start.y) * 0.45))
        path.closeSubpath()
        var turn = CGAffineTransform.identity
        if isLeft { turn = turn.translatedBy(x: box.minX + box.maxX, y: 0).scaledBy(x: -1, y: 1) }
        if isAbove { turn = turn.translatedBy(x: 0, y: box.minY + box.maxY).scaledBy(x: 1, y: -1) }
        return path.copy(using: &turn) ?? path
    }

    /// The way the brush goes: from the figure, back and forth over the whole surface.
    static func route(_ box: CGRect, side: Balloon.Side, tip: CGPoint) -> (path: CGPath, width: CGFloat) {
        let passes = rows(in: box), height = box.height / CGFloat(passes), far: CGFloat = 26, path = CGMutablePath(), isDown = side == .above
        func y(_ pass: CGFloat) -> CGFloat { isDown ? box.maxY - pass * height : box.minY + pass * height }
        var isRight = tip.x > box.midX
        path.move(to: tip)
        path.addLine(to: CGPoint(x: isRight ? box.maxX + far : box.minX - far, y: y(0.2)))
        for pass in 0..<passes {
            isRight.toggle()
            path.addLine(to: CGPoint(x: isRight ? box.maxX + far : box.minX - far, y: y(CGFloat(pass) + 0.8)))
        }
        return (path, height * 1.7 + 24)
    }
}

/// A dab of paint behind something to press.
struct Dab: Shape {
    let seed: UInt64
    nonisolated func path(in rect: CGRect) -> Path { Path(Brush.dab(rect, seed: seed)) }
}

/// Something to press in a painted dialog. The paint runs across it when somebody points at it.
struct DabButtonStyle: ButtonStyle {
    var isMain = false
    let seed: UInt64
    @State private var isHovering = false
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        let isLit = isMain || isHovering
        configuration.label
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(isLit ? accent.ink : Theme.ink)
            .padding(.horizontal, 9).frame(height: 25)
            .background {
                Dab(seed: seed).fill(Theme.ink.opacity(0.13))
                Dab(seed: seed).fill(accent.color).mask(alignment: .leading) { GeometryReader { Rectangle().padding(-12).frame(width: isLit ? $0.size.width + 24 : 0, alignment: .leading).offset(x: -12) } }
                    .brightness(isMain && isHovering ? 0.06 : 0)
            }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.2), value: isHovering)
            .animation(.spring(duration: 0.22, bounce: 0.35), value: configuration.isPressed)
            .contentShape(.rect)
            .onHover { isHovering = $0 }
    }
}

// MARK: What is left of it

/// The paint of a dialog that is over: it is wiped off, and flakes of it are blown away. A window of its own, so that the next
/// dialog can begin at once. Handed to the window server in one go, this process does nothing while it lasts.
final class Flakes: FloatingPanel {
    static let spread: CGFloat = 70
    private static let lifetime = 0.95

    /// `picture` is the view to be wiped off, at `place` on screen. `wind` is the way the flakes go, in points a second.
    init(_ picture: NSView, at place: CGRect, colors: [CGColor], route: (path: CGPath, width: CGFloat), wind: CGVector, begins: CFTimeInterval = CACurrentMediaTime()) {
        super.init(size: place.size)
        takesKeys = false
        hasShadow = false
        ignoresMouseEvents = true
        let frame = place.insetBy(dx: -Self.spread, dy: -Self.spread), view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        contentView = view
        setFrame(frame, display: false)
        picture.setFrameOrigin(CGPoint(x: Self.spread, y: Self.spread))
        view.addSubview(picture)
        let box = CGRect(origin: picture.frame.origin, size: place.size).insetBy(dx: Balloon.room + 12, dy: Balloon.room + 8)
        view.layer?.addSublayer(Self.dust(in: box, colors, wind, begins))

        let mask = CAShapeLayer()
        mask.path = route.path
        (mask.fillColor, mask.strokeColor, mask.lineWidth, mask.lineJoin, mask.lineCap) = (nil, .black, route.width, .round, .round)
        mask.strokeStart = 1
        let wipe = CABasicAnimation(keyPath: "strokeStart")
        (wipe.fromValue, wipe.toValue, wipe.duration) = (0, 1, 0.34)
        wipe.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.6, 1)
        mask.add(wipe, forKey: "wipe")
        picture.layer?.mask = mask
    }

    private static func dust(in box: CGRect, _ colors: [CGColor], _ wind: CGVector, _ begins: CFTimeInterval) -> CAEmitterLayer {
        let layer = CAEmitterLayer(), speed = hypot(wind.dx, wind.dy)
        layer.emitterShape = .rectangle
        layer.emitterMode = .surface
        layer.emitterPosition = CGPoint(x: box.midX, y: box.midY)
        layer.emitterSize = box.size
        layer.beginTime = begins
        let count = min(40, max(16, box.width * box.height / 900))
        layer.emitterCells = colors.enumerated().flatMap { i, color in
            shapes.map { shape in
                let cell = CAEmitterCell()
                cell.contents = shape
                cell.color = color
                // All of them within a quarter of a second.
                cell.birthRate = Float(count / 0.25 / CGFloat(shapes.count) * (i == 0 ? 0.62 : 0.38 / CGFloat(max(colors.count - 1, 1))))
                (cell.lifetime, cell.lifetimeRange, cell.duration) = (0.7, 0.25, 0.25)
                (cell.velocity, cell.velocityRange) = (speed * 0.8, speed * 0.7)
                (cell.emissionLongitude, cell.emissionRange) = (atan2(wind.dy, wind.dx), 0.9)
                (cell.xAcceleration, cell.yAcceleration) = (wind.dx * 0.9, wind.dy * 0.9 + 26)
                (cell.spin, cell.spinRange) = (2.5, 7)
                (cell.scale, cell.scaleRange, cell.scaleSpeed) = (0.42, 0.26, -0.2)
                (cell.alphaRange, cell.alphaSpeed) = (0.2, -1.05)
                return cell
            }
        }
        return layer
    }

    /// Three little petals, drawn once.
    static let shapes: [CGImage] = (0..<3).compactMap { i in
        let size = 32
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bend = CGFloat([9, 12, 6][i]), path = CGMutablePath()
        path.move(to: CGPoint(x: 3, y: 14))
        path.addQuadCurve(to: CGPoint(x: 29, y: 19), control: CGPoint(x: 15, y: 16 + bend))
        path.addQuadCurve(to: CGPoint(x: 3, y: 14), control: CGPoint(x: 18, y: 16 - bend * 0.7))
        context.setFillColor(.white)
        context.addPath(path)
        context.fillPath()
        return context.makeImage()
    }

    /// Shows it and takes it away again once the last flake is gone.
    func fly() {
        displayIfNeeded()
        orderFrontRegardless()
        CATransaction.flush()
        Task { try? await Task.sleep(for: .seconds(Self.lifetime + 0.3)); orderOut(nil); contentView = nil }
    }
}
