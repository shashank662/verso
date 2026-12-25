import AppKit

/// What the spider pins to his thread on special days.
struct Keepsake {
    let name: String
    private let color: UInt32

    init?(_ pose: Pose) {
        switch pose {
        case .christmas, .rakhi: (name, color) = ("gift.fill", 0xE8364F)
        case .newyear: (name, color) = ("wineglass.fill", 0xFFE08A)
        case .sankranti: (name, color) = ("diamond.fill", 0xFFC53A)
        case .flag: (name, color) = ("flag.fill", 0xFF9A1F)
        case .holi: (name, color) = ("paintpalette.fill", 0xFF8FC0)
        case .ganesh: (name, color) = ("camera.macro", 0xFFC53A)
        case .dussehra: (name, color) = ("arrow.up.right", 0xFF9A1F)
        case .diwali: (name, color) = ("flame.fill", 0xFF9A1F)
        case .eid: (name, color) = ("moon.stars.fill", 0xFFE08A)
        default: return nil
        }
    }

    /// A dark rim keeps the symbol visible on any background.
    @MainActor func draw() -> CGImage? {
        let look = NSImage.SymbolConfiguration(pointSize: 46, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return nil }
        let rim: CGFloat = 3.5, size = CGSize(width: ceil(symbol.size.width + 2 * rim + 2), height: ceil(symbol.size.height + 2 * rim + 2))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var place = CGRect(origin: CGPoint(x: rim + 1, y: rim + 1), size: symbol.size)
        guard let shape = symbol.cgImage(forProposedRect: &place, context: NSGraphicsContext(cgContext: context, flipped: false), hints: nil) else { return nil }
        func stamp(_ color: CGColor, _ dx: CGFloat, _ dy: CGFloat) {
            context.saveGState()
            context.clip(to: place.offsetBy(dx: dx, dy: dy), mask: shape)
            context.setFillColor(color)
            context.fill(CGRect(origin: .zero, size: size))
            context.restoreGState()
        }
        for turn in 0..<16 { stamp(Theme.hex(0x1B2238).cgColor, cos(CGFloat(turn) * .pi / 8) * rim, sin(CGFloat(turn) * .pi / 8) * rim) }
        stamp(Theme.hex(color).cgColor, 0, 0)
        // Two spars turn the diamond into a kite.
        if name == "diamond.fill" {
            context.saveGState()
            context.clip(to: place, mask: shape)
            context.setStrokeColor(Theme.hex(0xA54232).cgColor)
            context.setLineWidth(3)
            context.move(to: CGPoint(x: place.midX, y: place.minY)); context.addLine(to: CGPoint(x: place.midX, y: place.maxY))
            context.move(to: CGPoint(x: place.minX, y: place.midY)); context.addQuadCurve(to: CGPoint(x: place.maxX, y: place.midY), control: CGPoint(x: place.midX, y: place.midY + 10))
            context.strokePath()
            context.restoreGState()
        }
        return context.makeImage()
    }
}
