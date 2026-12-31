import AppKit
import SwiftUI

/// A little magic for as long as somebody has to wait. Core Animation gets all of it in one piece, and it is gone with the view.
struct MagicView: NSViewRepresentable {
    enum Trick {
        /// A wand that taps, and stars that come out of it.
        case wand
        /// Lines without words yet. Light runs over them, and stars twinkle.
        case lines
    }
    let trick: Trick, tint: Color
    var rest = Theme.line

    func makeNSView(context: Context) -> MagicStage { MagicStage() }
    func updateNSView(_ stage: MagicStage, context: Context) { stage.show(.init(trick: trick, tint: NSColor(tint), rest: NSColor(rest), isStill: Motion.isReduced)) }
}

final class MagicStage: NSView {
    struct Scene: Equatable { let trick: MagicView.Trick, tint: NSColor, rest: NSColor, isStill: Bool }
    private var scene: Scene?, drawn = CGSize.zero
    private(set) var root = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); draw() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); sharpen() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); sharpen() }
    /// Layers that are made by hand don't know how fine the screen is.
    private func sharpen() { if let scale = window?.backingScaleFactor { Magic.sharpen(root, scale) } }

    /// Drawn anew only when something is different. Otherwise every word that comes in would start it from the beginning.
    func show(_ next: Scene) {
        guard next != scene else { return }
        (scene, drawn) = (next, .zero)
        draw()
    }

    private func draw() {
        guard let scene, bounds.size != drawn, !bounds.isEmpty else { return }
        drawn = bounds.size
        root.removeFromSuperlayer()
        root = Magic.layer(scene, bounds.size)
        sharpen()
        layer?.addSublayer(root)
    }
}

@MainActor
enum Magic {
    /// One round of it.
    static let length = 2.4

    static func layer(_ scene: MagicStage.Scene, _ size: CGSize) -> CALayer {
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        switch scene.trick {
        case .wand: wand(in: root, size, scene)
        case .lines: lines(in: root, size, scene)
        }
        return root
    }

    static func sharpen(_ layer: CALayer, _ scale: CGFloat) {
        layer.contentsScale = scale
        for next in (layer.sublayers ?? []) + [layer.mask].compactMap({ $0 }) { sharpen(next, scale) }
    }

    // MARK: The wand

    private static func wand(in root: CALayer, _ size: CGSize, _ scene: MagicStage.Scene) {
        let side = min(size.width, size.height), tint = scene.tint.cgColor
        let stick = CAShapeLayer(), path = CGMutablePath()
        // It turns around the end that somebody would hold.
        path.move(to: .zero); path.addLine(to: CGPoint(x: -side * 0.34, y: side * 0.34))
        (stick.path, stick.strokeColor, stick.fillColor, stick.lineWidth, stick.lineCap) = (path, tint, nil, side * 0.085, .round)
        stick.position = CGPoint(x: side * 0.76, y: side * 0.24)
        root.addSublayer(stick)
        // Two taps in one round, and every tap wakes the stars.
        if !scene.isStill { forever(stick, "transform.rotation.z", [0, -0.3, 0.16, 0, 0], at: [0, 0.16, 0.3, 0.42, 1], length / 2) }
        let stars: [(x: Double, y: Double, size: Double)] = [(0.66, 0.77, 0.15), (0.2, 0.42, 0.115), (0.3, 0.83, 0.085)]
        for (i, star) in stars.enumerated() {
            twinkle(CGPoint(x: side * star.x, y: side * star.y), side * star.size, in: root, scene, from: 0.24 + Double(i) * 0.1, every: length / 2)
        }
    }

    // MARK: The lines

    private static func lines(in root: CALayer, _ size: CGSize, _ scene: MagicStage.Scene) {
        let thick: CGFloat = 8, widths = [0.94, 1, 0.86, 0.52], step = (size.height - thick) / CGFloat(widths.count - 1), path = CGMutablePath()
        for (i, width) in widths.enumerated() {
            path.addRoundedRect(in: CGRect(x: 0, y: size.height - thick - CGFloat(i) * step, width: size.width * width, height: thick), cornerWidth: thick / 2, cornerHeight: thick / 2)
        }
        let bars = CAShapeLayer()
        (bars.path, bars.fillColor) = (path, scene.rest.cgColor)
        root.addSublayer(bars)

        guard !scene.isStill else { return }
        let light = CAGradientLayer(), mask = CAShapeLayer(), clear = scene.tint.withAlphaComponent(0).cgColor
        mask.path = path
        light.frame = root.bounds
        (light.startPoint, light.endPoint) = (CGPoint(x: 0, y: 0.6), CGPoint(x: 1, y: 0.4))
        (light.colors, light.locations, light.mask) = ([clear, scene.tint.withAlphaComponent(0.75).cgColor, clear], [-0.5, -0.25, 0], mask)
        root.addSublayer(light)
        forever(light, "locations", [[-0.5, -0.25, 0], [1, 1.25, 1.5], [1, 1.25, 1.5]], at: [0, 0.7, 1], length)

        // Every star shines just after the light has gone by.
        let stars: [(x: Double, y: Double, size: Double)] = [(0.1, 0.84, 7.5), (0.27, 0.34, 5), (0.42, 0.7, 8.5), (0.58, 0.18, 6.5), (0.72, 0.88, 5.5), (0.83, 0.5, 8)]
        for star in stars {
            twinkle(CGPoint(x: size.width * star.x, y: size.height * star.y), star.size, in: root, scene, from: (star.x + 0.25) / 1.5 * 0.7, every: length)
        }
    }

    // MARK: Around the figure

    /// Stars on a circle around a picture of that size, one after the other. They stay inside the margin of the figure's window, and
    /// leave the corner at the top right to the number. The rim keeps them apart from whatever is behind them.
    static func around(_ side: CGFloat, tint: NSColor, rim: NSColor, isStill: Bool) -> CALayer {
        let root = CALayer(), stars: [(angle: Double, size: Double)] = [(100, 5.5), (335, 6.5), (155, 7), (250, 5), (12, 5), (205, 6)]
        root.frame = CGRect(x: 0, y: 0, width: side, height: side)
        for (i, star) in stars.enumerated() {
            let angle = star.angle * .pi / 180, reach = side / 2 + 3
            twinkle(CGPoint(x: side / 2 + cos(angle) * reach, y: side / 2 + sin(angle) * reach), star.size, in: root, tint, rim: rim, isStill: isStill, from: 0.02 + Double(i) * 0.12, every: length)
        }
        return root
    }

    // MARK: What all of them need

    private static func twinkle(_ place: CGPoint, _ radius: CGFloat, in root: CALayer, _ scene: MagicStage.Scene, from start: Double, every length: Double) {
        twinkle(place, radius, in: root, scene.tint, isStill: scene.isStill, from: start, every: length)
    }

    private static func twinkle(_ place: CGPoint, _ radius: CGFloat, in root: CALayer, _ tint: NSColor, rim: NSColor? = nil, isStill: Bool, from start: Double, every length: Double) {
        let star = CAShapeLayer()
        (star.path, star.fillColor, star.position) = (shape(radius), tint.cgColor, place)
        if let rim { (star.strokeColor, star.lineWidth, star.lineJoin) = (rim.cgColor, 0.75, .round) }
        root.addSublayer(star)
        guard !isStill else { return }
        star.opacity = 0
        let times = [0, start, start + 0.12, start + 0.34, 1]
        forever(star, "opacity", [0, 0, 1, 0, 0], at: times, length)
        forever(star, "transform.scale", [0.2, 0.2, 1.1, 0.4, 0.2], at: times, length)
        forever(star, "transform.rotation.z", [0, 0, 0.35, 0.8, 0.8], at: times, length)
    }

    /// Four points with hollow sides.
    private static func shape(_ radius: CGFloat) -> CGPath {
        let path = CGMutablePath(), tips = [CGPoint(x: 0, y: radius), CGPoint(x: radius, y: 0), CGPoint(x: 0, y: -radius), CGPoint(x: -radius, y: 0)]
        path.move(to: tips[0])
        for i in 1...4 {
            let from = tips[i - 1], to = tips[i % 4]
            path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) * 0.14, y: (from.y + to.y) * 0.14))
        }
        path.closeSubpath()
        return path
    }

    private static func forever(_ layer: CALayer, _ key: String, _ values: [Any], at times: [Double], _ length: Double) {
        let move = CAKeyframeAnimation(keyPath: key)
        (move.values, move.keyTimes, move.duration) = (values, times.map { NSNumber(value: $0) }, length)
        move.timingFunctions = values.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        move.repeatCount = .infinity
        // Otherwise it is gone after the window has been closed for a moment.
        move.isRemovedOnCompletion = false
        move.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
        layer.add(move, forKey: key)
    }
}
