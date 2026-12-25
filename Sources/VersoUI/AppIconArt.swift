import QuartzCore
import SwiftUI

/// Verso is the other side of a page. Somebody lives there and has lifted the corner to look at you.
public enum AppIconArt {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// A rounded tile, with the margins and the shadow every Mac app icon has.
    public static func image(pixels: Int) -> CGImage? {
        guard (1...4096).contains(pixels) else { return nil }
        // The smaller the icon, the larger the corner and the eyes, or nobody would see who looks out.
        let (corner, eyes): (CGFloat, CGFloat) = pixels > 64 ? (0.6, 0.27) : pixels > 32 ? (0.66, 0.31) : (0.76, 0.36)
        // Soft edges on top of each other look muddy in small sizes, so those are drawn large and then scaled down.
        guard pixels < 256 else { return draw(pixels, corner, eyes) }
        guard let large = draw(pixels * 8, corner, eyes), let context = canvas(pixels) else { return nil }
        context.interpolationQuality = .high
        context.draw(large, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage()
    }

    private static func draw(_ pixels: Int, _ share: CGFloat, _ eyes: CGFloat) -> CGImage? {
        guard let context = canvas(pixels) else { return nil }
        // Apple's template is 1024 wide and leaves 100 free on every side.
        let zoom = CGFloat(pixels) / 1024
        context.scaleBy(x: zoom, y: zoom)
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let outline = Path(roundedRect: tile, cornerRadius: 185, style: .continuous).cgPath
        func fade(_ colours: [CGColor], _ places: [CGFloat], from start: CGPoint, to end: CGPoint) {
            guard let gradient = CGGradient(colorsSpace: space, colors: colours as CFArray, locations: places) else { return }
            context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        // The page
        context.saveGState()
        // Shadows ignore the scale of the context.
        context.setShadow(offset: CGSize(width: 0, height: -12 * zoom), blur: 28 * zoom, color: colour(0x000000, 0.3))
        context.addPath(outline)
        context.setFillColor(colour(0x6A2FD0))
        context.fillPath()
        context.restoreGState()
        context.addPath(outline)
        context.clip()
        fade([colour(0xA04BF2), colour(0x6A2FD0), colour(0x2D1590)], [0, 0.45, 1], from: CGPoint(x: 170, y: 924), to: CGPoint(x: 700, y: 180))
        context.addPath(outline)
        context.setStrokeColor(colour(0xFFFFFF, 0.22))
        context.setLineWidth(7)
        context.strokePath()

        // Its corner is folded over from the right side to the lower one. What lies below is the next page.
        let long = tile.width * share
        let right = CGPoint(x: tile.maxX, y: tile.minY + long), low = CGPoint(x: tile.maxX - long, y: tile.minY), tip = CGPoint(x: low.x, y: right.y)
        let fold = CGPoint(x: (right.x + low.x) / 2, y: (right.y + low.y) / 2)
        let below = CGMutablePath()
        below.addLines(between: [right, low, CGPoint(x: tile.maxX, y: tile.minY)])
        below.closeSubpath()
        context.saveGState()
        context.addPath(below)
        context.clip()
        fade([colour(0xFFB52E), colour(0xFFD77A)], [0, 1], from: fold, to: CGPoint(x: tile.maxX, y: tile.minY))
        fade([colour(0x1B0B4A, 0.62), colour(0x1B0B4A, 0.18), colour(0x1B0B4A, 0)], [0, 0.45, 1], from: fold, to: CGPoint(x: fold.x + long * 0.24, y: fold.y - long * 0.24))
        context.restoreGState()

        // The flap. Its sides bend a little, as paper does, and its tip is the round corner of the page.
        let round = min(185, long * 0.4), bend = long * 0.055, inset = bend * 0.35
        let flap = CGMutablePath()
        flap.move(to: right)
        flap.addCurve(to: CGPoint(x: tip.x + round, y: tip.y - inset), control1: CGPoint(x: right.x - long * 0.16, y: right.y - bend * 1.15), control2: CGPoint(x: tip.x + round + long * 0.22, y: tip.y - inset))
        flap.addCurve(to: CGPoint(x: tip.x + inset, y: tip.y - round), control1: CGPoint(x: tip.x + round * 0.36, y: tip.y - inset), control2: CGPoint(x: tip.x + inset, y: tip.y - round * 0.36))
        flap.addCurve(to: low, control1: CGPoint(x: tip.x + inset, y: tip.y - round - long * 0.22), control2: CGPoint(x: low.x + bend * 1.15, y: low.y + long * 0.16))
        flap.closeSubpath()
        context.saveGState()
        context.setShadow(offset: CGSize(width: -10 * zoom, height: 4 * zoom), blur: 46 * zoom, color: colour(0x12063A, 0.6))
        context.addPath(flap)
        context.setFillColor(colour(0xFFFDF4))
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(flap)
        context.clip()
        fade([colour(0xF7E3B8), colour(0xF7E3B8), colour(0xFFFDF4)], [0, 0.03, 0.5], from: fold, to: tip)
        fade([colour(0x8A5A1E, 0.34), colour(0x8A5A1E, 0.05), colour(0x8A5A1E, 0)], [0, 0.16, 0.3], from: fold, to: tip)
        context.restoreGState()

        // Whoever it is looks straight at you.
        let height = long * eyes, width = height * 0.56
        for side in [-1.0, 1.0] as [CGFloat] {
            let eye = CGRect(x: tip.x + long * 0.315 + side * height * 0.47 - width / 2, y: tip.y - long * 0.315 - height / 2, width: width, height: height)
            context.setFillColor(colour(0x1D1140))
            context.fillEllipse(in: eye)
            context.setFillColor(colour(0xFFFFFF))
            context.fillEllipse(in: CGRect(x: eye.minX + width * 0.2, y: eye.maxY - height * 0.44, width: width * 0.42, height: height * 0.31))
        }
        return context.makeImage()
    }

    private static func canvas(_ pixels: Int) -> CGContext? {
        CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    private static func colour(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}
