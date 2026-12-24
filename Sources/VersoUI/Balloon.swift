import AppKit
import SwiftUI

/// What is around the words: a balloon as in a comic. Its tail swings over to whoever is speaking, and a star on its corner says at a
/// glance what it is about.
///
/// It is solid and not made of glass like the other windows. It has to be readable at a glance over anything, however see-through
/// the panel is, and it belongs to the character more than to the Mac.
final class Balloon: NSView {
    /// On which side of the words the speaker is.
    enum Side { case below, above, left, right }
    /// From the box to the figure. The tail fills it.
    nonisolated static let reach: CGFloat = 20
    /// See-through space all around, for whatever goes beyond the box: the tail, the star, the shadow, and the swing when it pops up.
    static let room: CGFloat = 44
    /// How thick the ink is, and how far the shadow lies from what throws it.
    private static let ink: CGFloat = 2, drop: CGFloat = 3.5

    private(set) var content: NSView?
    // The view that pops up. A part of its own, because a window's outermost view is not Verso's to transform.
    private var cloud = NSView(), shade = CAShapeLayer(), under = CAShapeLayer(), paper = CAShapeLayer(), dots = CAShapeLayer(), line = CAShapeLayer()
    private var star = CALayer(), points = (under: CAShapeLayer(), over: CAShapeLayer()), sign = CALayer()
    private(set) var side = Side.below
    /// Where the speaker's mouth is, in this view.
    private(set) var tip = CGPoint.zero
    /// Its shadow has the colour of the theme, and the star says with its own how good or bad it is. Without a symbol there is no star.
    var accent = Accent(), tint: NSColor?, symbol: String?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        prepare()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Created in code only") }

    private func prepare() {
        cloud = NSView()
        (shade, under, paper, dots, line) = (CAShapeLayer(), CAShapeLayer(), CAShapeLayer(), CAShapeLayer(), CAShapeLayer())
        (star, points, sign) = (CALayer(), (CAShapeLayer(), CAShapeLayer()), CALayer())
        cloud.wantsLayer = true
        cloud.autoresizesSubviews = false
        addSubview(cloud)
        for (i, layer) in [shade, under, paper, dots, line, star].enumerated() {
            layer.zPosition = CGFloat(i - 6)
            cloud.layer?.addSublayer(layer)
        }
        for layer in [shade, under, line, points.under, points.over] { (layer.lineWidth, layer.lineJoin) = (Self.ink, .round) }
        line.fillColor = nil
        [points.under, points.over, sign].forEach(star.addSublayer)
    }

    /// Hands over the picture with everything in it, and starts again with an empty one.
    func detach() -> NSView {
        let old = cloud
        old.removeFromSuperview()
        content = nil
        prepare()
        return old
    }

    func fill(with view: NSView?) {
        content?.removeFromSuperview()
        content = view
        if let view { cloud.addSubview(view) }
        lay()
    }

    /// `mouth` in this view's own coordinates.
    func point(at mouth: CGPoint, side: Side) {
        (tip, self.side) = (mouth, side)
        lay()
    }

    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); lay() }

    var body: CGRect { bounds.insetBy(dx: Self.room, dy: Self.room) }

    private func lay() {
        cloud.frame = bounds
        guard body.width > 40, body.height > 20 else { return }
        content?.frame = body
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let path = Self.outline(body, side: side, tip: tip)
        for layer in [shade, under, paper, line] { (layer.frame, layer.path) = (bounds, path) }
        (dots.frame, dots.path) = (bounds, Self.dots(in: body, within: path))
        shade.position.x += Self.drop; shade.position.y -= Self.drop
        // Ink is never the same all the way round. It is a little stronger away from the light.
        under.position.x += 0.8; under.position.y -= 0.8
        star.position = CGPoint(x: body.minX + 6, y: body.maxY - 6)
        repaint()
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); repaint() }

    func repaint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, tones = isDark ? Look.shared.tones.dark : Look.shared.tones.light, ink = Theme.hex(tones.ink).cgColor
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = (isDark ? accent.dark : accent.light).cgColor, tint = tint?.cgColor ?? accent
            (shade.fillColor, shade.strokeColor, under.fillColor, under.strokeColor) = (accent, accent, ink, ink)
            (paper.fillColor, line.strokeColor, dots.fillColor) = (Theme.hex(tones.raised).cgColor, ink, accent.copy(alpha: isDark ? 0.2 : 0.24))
            (points.under.fillColor, points.under.strokeColor, points.over.fillColor, points.over.strokeColor) = (ink, ink, tint, ink)
            draw(symbol, on: NSColor(cgColor: tint) ?? .black)
        }
    }

    // MARK: The star

    private func draw(_ symbol: String?, on color: NSColor) {
        star.isHidden = symbol == nil
        guard let symbol else { return }
        points.under.path = Self.points
        points.over.path = Self.points
        points.under.position = CGPoint(x: 1.6, y: -1.6)
        let look = NSImage.SymbolConfiguration(pointSize: 14, weight: .heavy).applying(.init(paletteColors: [Theme.ink(on: color)])), scale = window?.backingScaleFactor ?? 2
        guard let image = (NSImage(systemSymbolName: symbol + ".fill", accessibilityDescription: nil) ?? NSImage(systemSymbolName: symbol, accessibilityDescription: nil))?.withSymbolConfiguration(look) else { sign.contents = nil; return }
        // Some are wide and some are tall. All of them get the same room between the points.
        let fits = min(15.5 / image.size.width, 13 / image.size.height)
        (sign.contents, sign.contentsScale, sign.bounds.size) = (image.layerContents(forContentsScale: scale), scale, CGSize(width: image.size.width * fits, height: image.size.height * fits))
    }

    /// Around zero, and no two of its points alike.
    private static let points: CGPath = {
        let path = CGMutablePath(), long: [CGFloat] = [1, 0.92, 1.05, 0.95, 1.03, 0.91, 1.04, 0.96, 1, 0.93, 1.03]
        for i in 0..<long.count * 2 {
            let turn = CGFloat(i) / CGFloat(long.count) * .pi + 0.16, far = 15 * (i % 2 == 0 ? long[i / 2] : 0.77), point = CGPoint(x: cos(turn) * far, y: sin(turn) * far)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }()

    // MARK: The balloon

    /// A box whose edges bulge a little, drawn in one line with the tail. Worked out for a speaker below it, and turned to where he is.
    static func outline(_ box: CGRect, side: Side, tip: CGPoint) -> CGPath {
        let turn = switch side {
        case .below: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: box.minX, ty: box.minY)
        case .above: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: box.minX, ty: box.maxY)
        case .left: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: box.minX, ty: box.minY)
        case .right: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.maxX, ty: box.minY)
        }
        let isLevel = side == .below || side == .above, w = isLevel ? box.width : box.height, h = isLevel ? box.height : box.width
        let half = min(12, w * 0.2), corner = min(18, h / 2, w / 2 - half - 1), mouth = tip.applying(turn.inverted()), deep = -mouth.y
        let edges = [Edge(from: CGPoint(x: corner, y: 0), out: CGVector(dx: 0, dy: -1), length: w - 2 * corner), Edge(from: CGPoint(x: w, y: corner), out: CGVector(dx: 1, dy: 0), length: h - 2 * corner),
                     Edge(from: CGPoint(x: w - corner, y: h), out: CGVector(dx: 0, dy: 1), length: w - 2 * corner), Edge(from: CGPoint(x: 0, y: h - corner), out: CGVector(dx: -1, dy: 0), length: h - 2 * corner)]
        let path = CGMutablePath()
        path.move(to: edges[0].spot(0), transform: turn)
        for (i, edge) in edges.enumerated() {
            if i == 0, deep > 4 {
                // It leaves the box on the way to the middle, and from there it leans over to him.
                let low = corner + half + 1, root = min(max(mouth.x + (mouth.x > w / 2 ? -half : half), low), max(low, w - low)), (a, b) = ((root - half - corner) / edge.length, (root + half - corner) / edge.length)
                edge.follow(path, 0, a, turn)
                // Like a horn: one side swings out, and the other one follows it.
                let isRight = mouth.x >= root, (far, near) = isRight ? (edge.spot(a), edge.spot(b)) : (edge.spot(b), edge.spot(a)), back = far.x - mouth.x
                let outer = [CGPoint(x: far.x + (near.x - far.x) * 0.05, y: far.y - deep * 0.6), CGPoint(x: mouth.x + back * 0.5, y: mouth.y + deep * 0.08)]
                let inner = [CGPoint(x: near.x + (far.x - near.x) * 0.2, y: near.y - deep * 0.4), CGPoint(x: mouth.x + back * 0.22, y: mouth.y + deep * 0.3)]
                let (there, home) = isRight ? (outer, inner) : (inner, outer)
                path.addCurve(to: mouth, control1: there[0], control2: there[1], transform: turn)
                path.addCurve(to: edge.spot(b), control1: home[1], control2: home[0], transform: turn)
                edge.follow(path, b, 1, turn)
            } else { edge.follow(path, 0, 1, turn) }
            let next = edges[(i + 1) % 4], (start, end) = (edge.spot(1), next.spot(0)), (off, on) = (edge.way(1), next.way(0)), round = corner * 0.5523
            path.addCurve(to: end, control1: CGPoint(x: start.x + off.dx * round, y: start.y + off.dy * round), control2: CGPoint(x: end.x - on.dx * round, y: end.y - on.dy * round), transform: turn)
        }
        path.closeSubpath()
        return path
    }

    /// One side of the box, counterclockwise, with its belly to the outside.
    private struct Edge {
        let from: CGPoint, out: CGVector, length: CGFloat
        private var along: CGVector { CGVector(dx: -out.dy, dy: out.dx) }
        private var belly: CGFloat { min(3, length * 0.04) }
        /// `part` goes from 0 to 1.
        func spot(_ part: CGFloat) -> CGPoint {
            let far = length * part, lift = 4 * belly * part * (1 - part)
            return CGPoint(x: from.x + along.dx * far + out.dx * lift, y: from.y + along.dy * far + out.dy * lift)
        }
        /// The direction it has there. For a short edge that is hardly more than a corner, too.
        func way(_ part: CGFloat) -> CGVector {
            let lift = length > 0 ? 4 * belly * (1 - 2 * part) / length : 0, whole = hypot(1, lift)
            return CGVector(dx: (along.dx + out.dx * lift) / whole, dy: (along.dy + out.dy * lift) / whole)
        }
        func follow(_ path: CGMutablePath, _ a: CGFloat, _ b: CGFloat, _ turn: CGAffineTransform) {
            // Exactly on the curve, wherever it is cut.
            let start = spot(a), lift = 4 * belly * (1 - 2 * a), half = (b - a) / 2
            path.addQuadCurve(to: spot(b), control: CGPoint(x: start.x + (along.dx * length + out.dx * lift) * half, y: start.y + (along.dy * length + out.dy * lift) * half), transform: turn)
        }
    }

    /// Dots as in cheap printing: largest in the corner away from the light, and gone before they get to the words.
    static func dots(in box: CGRect, within shape: CGPath) -> CGPath {
        let path = CGMutablePath(), pitch: CGFloat = 8.4, wide = min(box.width * 0.52, 136), tall = min(box.height * 0.92, 84)
        for row in 0...Int(tall / pitch * 2) {
            for column in 0...Int(wide / pitch) {
                let x = box.maxX - 1 - (CGFloat(column) + (row % 2 == 0 ? 0 : 0.5)) * pitch, y = box.minY + 1 + CGFloat(row) * pitch / 2, r = 2.5 * (1 - hypot((box.maxX - x) / wide, (y - box.minY) / tall))
                // Whole ones only, so nothing has to be cut off at the edge.
                guard r > 0.4, [(-r, 0), (r, 0), (0, -r), (0, r)].allSatisfy({ shape.contains(CGPoint(x: x + $0.0, y: y + $0.1)) }) else { continue }
                path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
        }
        return path
    }

    // MARK: Coming and going

    func fadeIn() {
        let appear = CABasicAnimation(keyPath: "opacity")
        (appear.fromValue, appear.toValue, appear.duration) = (0, 1, 0.12)
        cloud.layer?.add(appear, forKey: "appear")
    }

    /// Shoots out of the speaker's mouth and swings into its size, and then the star. Handed to the window server, so it stays smooth
    /// whatever this app is doing.
    func pop() {
        fadeIn()
        guard let layer = cloud.layer, !Motion.isReduced else { return }
        func swing(_ from: CATransform3D, _ seconds: Double, _ bounce: Double) -> CASpringAnimation {
            let swing = CASpringAnimation(perceptualDuration: seconds, bounce: bounce)
            swing.keyPath = "transform"
            (swing.fromValue, swing.toValue, swing.duration) = (NSValue(caTransform3D: from), NSValue(caTransform3D: CATransform3DIdentity), swing.settlingDuration)
            swing.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            return swing
        }
        layer.add(swing(Self.shrunk(to: tip, 0.2, turned: tip.x > bounds.midX ? -0.12 : 0.12), 0.36, 0.34), forKey: "pop")
        let late = swing(CATransform3DRotate(CATransform3DMakeScale(0.01, 0.01, 1), 1.4, 0, 0, 1), 0.34, 0.5)
        (late.beginTime, late.fillMode) = (star.convertTime(CACurrentMediaTime(), from: nil) + 0.17, .backwards)
        star.add(late, forKey: "pop")
    }

    /// Around the tip of the tail. A view's layer turns around its corner, so the tip is brought back to where it was.
    static func shrunk(to tip: CGPoint, _ scale: CGFloat, turned: CGFloat = 0) -> CATransform3D {
        CATransform3DTranslate(CATransform3DRotate(CATransform3DScale(CATransform3DMakeTranslation(tip.x, tip.y, 0), scale, scale, 1), turned, 0, 0, 1), -tip.x, -tip.y, 0)
    }
}

/// A dialog that is over: it shrinks back to where it came from, or flies off the way it was thrown. A window of its own, so that the
/// next one can begin at once. Handed to the window server in one go, this process does nothing while it lasts.
final class Parting: FloatingPanel {
    private let seconds: Double

    /// `picture` is what was on screen at `place`, with the tip of its tail at `tip`.
    init(_ picture: NSView, at place: CGRect, tip: CGPoint, thrown push: CGVector?) {
        // Room to fly.
        let spread: CGFloat = push == nil ? 0 : 150, frame = place.insetBy(dx: -spread, dy: -spread)
        seconds = push == nil ? 0.2 : 0.3
        super.init(size: frame.size)
        takesKeys = false
        hasShadow = false
        ignoresMouseEvents = true
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        contentView = view
        setFrame(frame, display: false)
        picture.setFrameOrigin(CGPoint(x: spread, y: spread))
        view.addSubview(picture)

        let move = CAKeyframeAnimation(keyPath: "transform"), fade = CAKeyframeAnimation(keyPath: "opacity"), both = CAAnimationGroup()
        if let push {
            let fast = max(hypot(push.dx, push.dy), 1), middle = CGPoint(x: place.width / 2, y: place.height / 2)
            let there = CATransform3DConcat(Balloon.shrunk(to: middle, 0.92, turned: push.dx > 0 ? -0.16 : 0.16), CATransform3DMakeTranslation(push.dx / fast * 130, push.dy / fast * 130, 0))
            (move.values, move.timingFunctions) = ([CATransform3DIdentity, there].map { NSValue(caTransform3D: $0) }, [CAMediaTimingFunction(name: .easeOut)])
            (fade.values, fade.keyTimes) = ([1, 0.9, 0], [0, 0.35, 1])
        } else {
            (move.values, move.keyTimes) = ([CATransform3DIdentity, Balloon.shrunk(to: tip, 1.035), Balloon.shrunk(to: tip, 0.12)].map { NSValue(caTransform3D: $0) }, [0, 0.35, 1])
            move.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
            (fade.values, fade.keyTimes) = ([1, 1, 0], [0, 0.6, 1])
        }
        (both.animations, both.duration, both.fillMode, both.isRemovedOnCompletion) = ([move, fade], seconds, .forwards, false)
        both.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        picture.layer?.add(both, forKey: "part")
    }

    func go() {
        displayIfNeeded()
        orderFrontRegardless()
        CATransaction.flush()
        Task { try? await Task.sleep(for: .seconds(seconds + 0.1)); orderOut(nil); contentView = nil }
    }
}

/// Something to press in a dialog. The main one stands a little above the paper, and goes down when it is pressed.
struct InkButtonStyle: ButtonStyle {
    var isMain = false
    @State private var isHovering = false
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        let isDown = configuration.isPressed, drop = isMain ? 1.8 : 0
        configuration.label
            .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(isMain ? accent.ink : Theme.ink).lineLimit(1)
            .padding(.horizontal, 11).frame(height: 24)
            .background(isMain ? accent.color : isHovering || isDown ? accent.color.opacity(0.22) : Theme.raised, in: .capsule)
            .overlay(Capsule(style: .circular).strokeBorder(Theme.ink.opacity(isMain || isHovering ? 1 : 0.55), lineWidth: 1.4))
            .offset(x: isDown ? drop : 0, y: isDown ? drop : 0)
            .background { if isMain { Capsule().fill(Theme.ink).offset(x: drop, y: drop) } }
            .brightness(isMain && isHovering && !isDown ? 0.04 : 0)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .contentShape(.capsule)
            .onHover { isHovering = $0 }
    }
}
