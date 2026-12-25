import AppKit
import QuartzCore

/// Only the held animation responds to the hand. A preview of that same artwork is stationary.
enum CarryStyle {
    case still, swing, powered

    init(character: String, traits: CharacterTraits? = nil) {
        self = (traits?.carry ?? CharacterTraits.named(character)?.carry) == .suit ? .powered : .swing
    }

    /// Velocity and rotation are both in screen coordinates, independent of the direction the picture faces.
    func angle(dx: Double) -> Double {
        guard self == .powered else { return min(max(-dx / 3200, -IconView.mostSwing), IconView.mostSwing) }
        // Ignore a little hand tremor. Reach full bank on an ordinary sweep across the screen.
        let amount = min(1, max(0, (abs(dx) - 16) / 330))
        return (dx > 0 ? -1 : 1) * amount * (.pi / 4)
    }
}

/// The nozzle sits behind the trailing shoulder. Its dimensions are in hundredths of the standing height.
@MainActor
final class BackThruster {
    let layer = CALayer()
    private(set) var facesLeft: Bool?
    private let flame = CALayer()
    private let scale: CGFloat, center: CGFloat

    init(at origin: CGPoint, height: CGFloat) {
        scale = height / 100
        center = origin.x
        layer.bounds = CGRect(x: 0, y: -50, width: 78, height: 64)
        layer.anchorPoint = CGPoint(x: 0, y: 50.0 / 64)
        layer.position = origin
        layer.isHidden = true

        func plate(_ parent: CALayer, _ color: UInt32, _ outline: UInt32?, _ points: [(CGFloat, CGFloat)]) {
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
            let shape = CAShapeLayer()
            shape.path = path
            shape.fillColor = Theme.hex(color).cgColor
            shape.strokeColor = outline.map { Theme.hex($0).cgColor }
            shape.lineWidth = 0.9
            shape.lineJoin = .round
            parent.addSublayer(shape)
        }
        // The plume points down and out in the suit's coordinates, then banks with the suit.
        let nozzle = CALayer()
        nozzle.position = CGPoint(x: 28, y: 1)
        nozzle.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 4))
        nozzle.addSublayer(flame)
        plate(flame, 0xFF8A10, 0x91391B, [(2, -5), (12, -6), (25, -4), (20, -2.8), (49, 0), (24, 2), (29, 4), (12, 6), (2, 5)])
        plate(flame, 0xFFE958, nil, [(2, -5), (18, -3.5), (15, -2), (42, 0), (15, 2), (19, 3.5), (2, 5)])
        plate(flame, 0x4CDFFF, nil, [(2, -4.5), (13, -3.5), (29, 0), (13, 3.5), (2, 4.5)])
        plate(flame, 0xF5FFFF, nil, [(3, -3.5), (11, -2.5), (20, 0), (11, 2.5), (3, 3.5)])
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale.x")
        pulse.values = [1, 0.87, 1.08, 0.93, 1]
        pulse.duration = 0.32
        pulse.repeatCount = .infinity
        flame.add(pulse, forKey: "thrust")

        plate(layer, 0xAD081C, 0x230E1B, [(6, -3), (13, 8), (23, 10), (30, 6), (24, -4), (13, -6)])
        plate(layer, 0xF2322F, nil, [(12, 3), (16, 7), (23, 9), (28, 6), (23, 5)])
        plate(nozzle, 0xFFC622, 0x261329, [(-7, -5), (-2, -6), (2, -5), (2, 5), (-2, 6), (-7, 5)])
        plate(nozzle, 0x642234, 0x160E23, [(-1, -6), (4, -5), (4, 5), (-1, 6)])
        plate(nozzle, 0xFFFFFF, 0x34CBFF, [(3, -4.5), (5, -4), (5, 4), (3, 4.5)])
        layer.addSublayer(nozzle)
    }

    func lean(_ angle: Double) {
        let power = min(1, max(0, (abs(angle) - 0.04) / 0.55))
        layer.isHidden = power == 0
        guard power > 0 else { return }
        // Hold the last heading through a hover or a little hand tremor.
        facesLeft = angle > 0
        layer.position.x = angle > 0 ? -center : center
        layer.setAffineTransform(CGAffineTransform(scaleX: angle > 0 ? scale : -scale, y: scale))
        layer.opacity = Float(min(1, 3 * power))
        flame.opacity = Float(power)
    }
}
