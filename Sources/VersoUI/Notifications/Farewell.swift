import AppKit

/// The last trace of a bubble. Drawn in points so the little shapes stay sharp on any display.
struct Farewell: Equatable {
    enum Mark { case leaf, flare, web, bolt, wing, ring, chip, cut, gem, star, drop }
    let mark: Mark
    let colors: [UInt32]
    static let leaves = Farewell(.leaf, [0xDA9B47, 0xEEBD6C, 0xC86843])

    private init(_ mark: Mark, _ colors: [UInt32]) {
        (self.mark, self.colors) = (mark, colors)
    }

    init(character: String, traits: CharacterTraits? = nil) {
        switch traits?.farewell ?? CharacterTraits.named(character)?.farewell ?? .leaf {
        case .flare: self.init(.flare, [0x56E9FF, 0xFFF6BB, 0xFF9429])
        case .ember: self.init(.flare, [0xFF6A13, 0xFFC53A, 0xD4142A])
        case .web: self.init(.web, [0xB4DCFF, 0xE94758, 0x598EFF])
        case .goldBolt: self.init(.bolt, [0xFFCA36, 0xFFF6BA, 0xEF3659])
        case .blueBolt: self.init(.bolt, [0x64ECFF, 0xFFD34E, 0x86BCFF])
        case .bolt: self.init(.bolt, [0x8CB9FF, 0xCAFCFF, 0x458AF9])
        case .ring: self.init(.ring, [0xFFD257, 0xFF8427, 0xFFAD43])
        case .blueRing: self.init(.ring, [0x5CC8F0, 0xB235F7, 0xE4F8FF])
        case .wing: self.init(.wing, [0x343447, 0x52587D, 0x1C2031])
        case .star: self.init(.star, [0x4381E5, 0xF5F5FA, 0xED4557])
        case .chip: self.init(.chip, [0x89D45A, 0x53A852, 0xAC8BD8])
        case .drop: self.init(.drop, [0x35365D, 0x8F89CF, 0x20202D])
        case .cut: self.init(.cut, [0xC4D7EF, 0xFFCA41, 0x829EF0])
        case .goldStar: self.init(.star, [0xE99C27, 0xFFDF74, 0xFFF2AF])
        case .gem: self.init(.gem, [0xB47EFF, 0xFE616F, 0x51CCF2, 0xFEAB42, 0x5BDA8A, 0xFFDF5C])
        case .leaf: self = .leaves
        }
    }

    /// Centred on zero. The leaf follows the curved petals of the original brush dialog.
    var path: CGPath {
        let p = CGMutablePath()
        func polygon(_ points: [(CGFloat, CGFloat)]) {
            p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            p.closeSubpath()
        }
        switch mark {
        case .leaf, .drop:
            let bend: CGFloat = mark == .drop ? 9 : 6
            p.move(to: CGPoint(x: -7, y: -1))
            p.addQuadCurve(to: CGPoint(x: 7, y: 2), control: CGPoint(x: mark == .drop ? -8 : 0, y: bend))
            p.addQuadCurve(to: CGPoint(x: -7, y: -1), control: CGPoint(x: 1, y: -bend * 0.7))
        case .flare, .star:
            let rays = mark == .star ? 5 : 4
            polygon((0..<(rays * 2)).map { i in
                let angle = CGFloat(i) * .pi / CGFloat(rays) + .pi / 2
                let radius: CGFloat = i.isMultiple(of: 2) ? 7.5 : (rays == 5 ? 3.4 : 2)
                return (cos(angle) * radius, sin(angle) * radius)
            })
        case .bolt:
            polygon([(0, 8), (-5, -1), (-1, -1), (-3, -8), (6, 2), (1, 2), (5, 8)])
        case .web:
            for i in 0..<3 {
                let turn = CGAffineTransform(rotationAngle: CGFloat(i) * .pi / 3)
                p.move(to: CGPoint(x: -8, y: 0), transform: turn)
                p.addLine(to: CGPoint(x: 8, y: 0), transform: turn)
            }
            polygon((0..<6).map { i in
                let a = CGFloat(i) * .pi / 3
                return (cos(a) * 5, sin(a) * 5)
            })
        case .wing:
            polygon([(-10, 4), (-5, 3), (-2, 1), (-1, 4), (0, 2), (1, 4), (2, 1), (5, 3), (10, 4),
                     (7, 0), (6, -3), (3, -2), (0, -6), (-3, -2), (-6, -3), (-7, 0)])
        case .chip:
            polygon([(-6, 2), (0, 6), (6, 4), (4, -5), (-3, -4)])
        case .cut:
            for i in [-4.0, 0, 4] { polygon([(i - 3, -6), (i + 1, 6), (i + 3, 7), (i, -3)]) }
        case .gem:
            polygon([(0, 8), (-5, 2), (-4, -4), (0, -8), (5, -1), (4, 5)])
        case .ring:
            p.addEllipse(in: CGRect(x: -6, y: -6, width: 12, height: 12))
            polygon([(0, 5), (5, 0), (0, -5), (-5, 0)])
        }
        return p
    }

    /// A single sweep, travelling with the fade. No redraw timer or emitter running in the background.
    @MainActor func scatter(on layer: CALayer, in box: CGRect, wind: CGVector) {
        let shape = path, outline = mark == .ring || mark == .web
        let count = Int(min(25, max(12, box.width * box.height / 1200)))
        let start = layer.convertTime(CACurrentMediaTime(), from: nil)
        for i in 0..<count {
            let fraction = (CGFloat(i) + 0.5) / CGFloat(count)
            let x = box.minX + fraction * box.width
            let y = box.minY + (CGFloat((i * 7) % 11) + 0.5) / 11 * box.height
            let particle = CAShapeLayer(), color = Theme.hex(colors[i % colors.count]).cgColor
            particle.path = shape
            particle.bounds = CGRect(x: -10, y: -10, width: 20, height: 20)
            particle.contentsScale = layer.contentsScale
            particle.fillColor = outline ? nil : color
            particle.strokeColor = outline ? color : Theme.hex(0x191733, 0.36).cgColor
            particle.lineWidth = outline ? 1.35 : 0.65
            particle.lineJoin = .round
            particle.opacity = 0
            particle.zPosition = 1
            layer.addSublayer(particle)

            let flight = CAKeyframeAnimation(keyPath: "position"), spin = CABasicAnimation(keyPath: "transform.rotation.z")
            let size = CAKeyframeAnimation(keyPath: "transform.scale"), fade = CAKeyframeAnimation(keyPath: "opacity")
            let arc = CGMutablePath(), drift = CGFloat.random(in: 0.48...1)
            let end = CGPoint(x: x + drift * wind.dx, y: y + drift * wind.dy + CGFloat.random(in: -30...26))
            arc.move(to: CGPoint(x: x, y: y))
            arc.addQuadCurve(to: end, control: CGPoint(x: x + wind.dx * 0.4, y: y + wind.dy * 0.36 + CGFloat.random(in: 10...42)))
            flight.path = arc
            let turn: CGFloat = mark == .wing || mark == .bolt ? 0.55 : 2.9
            (spin.fromValue, spin.toValue) = (CGFloat.random(in: -0.4...0.4), CGFloat.random(in: -turn...turn))
            (size.values, size.keyTimes) = ([0.28, CGFloat.random(in: 0.70...1.04), 0.14], [0, 0.24, 1])
            (fade.values, fade.keyTimes) = ([0, 1, 0.85, 0], [0, 0.14, 0.48, 1])
            let group = CAAnimationGroup()
            group.animations = [flight, spin, size, fade]
            group.beginTime = start + Double(wind.dx > 0 ? fraction : 1 - fraction) * 0.28
            group.duration = Double.random(in: 0.52...0.79)
            particle.add(group, forKey: "drift")
        }
    }
}
