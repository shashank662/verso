import CoreGraphics
import Testing
@testable import VersoUI

/// Sheets come on plain green. A flag or a tree on them has a green of its own, which must stay.
@Suite("Green on green")
struct OwnGreenTests {
    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }

    /// A flag with a dark outline, and a soft shadow on the backdrop below it.
    private static func sheet(own: CGColor, backdrop: CGColor = color(0, 255, 0)) -> SpriteSheet.Pixels {
        let context = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(backdrop); context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        context.setFillColor(color(0, 170, 0)); context.fillEllipse(in: CGRect(x: 80, y: 30, width: 240, height: 50))
        context.setFillColor(color(20, 20, 24)); context.fill(CGRect(x: 96, y: 146, width: 208, height: 158))
        context.setFillColor(color(255, 153, 51)); context.fill(CGRect(x: 100, y: 250, width: 200, height: 50))
        context.setFillColor(color(255, 255, 255)); context.fill(CGRect(x: 100, y: 200, width: 200, height: 50))
        context.setFillColor(own); context.fill(CGRect(x: 100, y: 150, width: 200, height: 50))
        return SpriteSheet.Pixels(context.makeImage()!)!
    }
    /// `y` counts from the bottom here.
    private func pixel(_ pixels: SpriteSheet.Pixels, _ x: Int, _ y: Int) -> [UInt8] { let i = ((pixels.height - 1 - y) * pixels.width + x) * 4; return Array(pixels.bytes[i..<i + 4]) }

    @Test func vividColoursSurviveOtherBackdrops() {
        for (ink, key) in [(Self.color(57, 149, 212), Self.color(0, 0, 255)), (Self.color(212, 57, 149), Self.color(255, 0, 255))] {
            var pixels = Self.sheet(own: ink, backdrop: key)
            let before = pixel(pixels, 200, 175)
            #expect(SpriteSheet.removeBackdrop(&pixels))
            #expect(pixel(pixels, 200, 175) == before && pixel(pixels, 20, 390)[3] == 0)
        }
    }

    @Test(arguments: [(11, 102, 35), (24, 108, 36), (12, 84, 36), (34, 139, 60),
                      (149, 212, 57), (140, 197, 48), (193, 232, 88)] as [(CGFloat, CGFloat, CGFloat)])
    func aFlagKeepsItsGreen(_ green: (CGFloat, CGFloat, CGFloat)) {
        var pixels = Self.sheet(own: Self.color(green.0, green.1, green.2))
        #expect(SpriteSheet.removeBackdrop(&pixels))
        for (x, y) in [(200, 175), (120, 165), (285, 190)] {
            let p = pixel(pixels, x, y)
            #expect(p[3] == 255 && abs(Int(p[1]) - Int(green.1)) < 3 && abs(Int(p[0]) - Int(green.0)) < 3, "\(p) at \(x), \(y)")
        }
        #expect(pixel(pixels, 200, 275)[0] > 250 && pixel(pixels, 200, 225) == [255, 255, 255, 255])
        // The backdrop is gone, and its shadow with it.
        #expect(pixel(pixels, 20, 390)[3] == 0 && pixel(pixels, 200, 120)[3] == 0)
        let shadow = pixel(pixels, 200, 55)
        #expect(shadow[3] < 130 && shadow[1] < 40, "\(shadow)")
    }
}
