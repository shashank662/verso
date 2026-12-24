import QuartzCore
import SwiftUI

public enum AppIconArt {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// The mascot on a rounded tile, with the margins and the shadow every Mac app icon has.
    @MainActor
    public static func image(pixels: Int) -> CGImage? {
        guard (1...4096).contains(pixels) else { return nil }
        // Tiny icons show the face up close, or it would be nothing but a few dots.
        let (size, above): (CGFloat, CGFloat) = pixels > 64 ? (850, 0) : pixels > 32 ? (930, 10) : (1240, 215)
        // Dozens of soft edges on top of each other look muddy in small sizes, so those are drawn large and then scaled down.
        guard pixels < 256 else { return draw(pixels, size, above) }
        guard let large = draw(pixels * 8, size, above), let context = canvas(pixels) else { return nil }
        context.interpolationQuality = .high
        context.draw(large, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage()
    }

    @MainActor
    private static func draw(_ pixels: Int, _ size: CGFloat, _ above: CGFloat) -> CGImage? {
        guard let context = canvas(pixels) else { return nil }
        // Apple's template is 1024 wide and leaves 100 free on every side.
        let zoom = CGFloat(pixels) / 1024
        context.scaleBy(x: zoom, y: zoom)
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let outline = Path(roundedRect: tile, cornerRadius: 185, style: .continuous).cgPath

        context.saveGState()
        // Shadows ignore the scale of the context.
        context.setShadow(offset: CGSize(width: 0, height: -12 * zoom), blur: 28 * zoom, color: colour(0x000000, 0.3))
        context.addPath(outline)
        context.setFillColor(colour(0x7FD7CB))
        context.fillPath()
        context.restoreGState()

        context.addPath(outline)
        context.clip()
        if let sky = CGGradient(colorsSpace: space, colors: [colour(0xBFF4E6), colour(0x3DB9AE)] as CFArray, locations: nil) {
            context.drawLinearGradient(sky, start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])
        }
        // A soft light behind the spider.
        if let light = CGGradient(colorsSpace: space, colors: [colour(0xF0FFFA, 0.85), colour(0xF0FFFA, 0)] as CFArray, locations: nil) {
            let middle = CGPoint(x: 512, y: 520)
            context.drawRadialGradient(light, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 430, options: [])
        }
        context.translateBy(x: tile.midX - size / 2, y: tile.maxY - size + above)
        MascotLayer(size: size).render(in: context)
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
