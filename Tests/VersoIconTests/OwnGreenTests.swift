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

    /// A yellow flame and the light it casts. The arm and body can close off the whole gap around the lamp.
    private static func lamp(_ size: Int, on key: CGColor, enclosed: Bool = false, paint: CGColor? = nil) -> SpriteSheet.Pixels {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let side = CGFloat(size), centre = CGPoint(x: side / 2, y: side / 2)
        context.setFillColor(key); context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let flame = color(255, 196, 40)
        let light = CGGradient(colorsSpace: space, colors: [flame, key] as CFArray, locations: nil)!
        context.drawRadialGradient(light, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: side / 3, options: [])
        context.setFillColor(flame); context.fillEllipse(in: CGRect(x: side * 0.46, y: side * 0.42, width: side * 0.08, height: side * 0.16))
        if enclosed {
            context.setStrokeColor(color(22, 18, 16)); context.setLineWidth(8)
            // Even the corners of this gap have some light on them.
            context.stroke(CGRect(x: centre.x - 80, y: centre.y - 80, width: 160, height: 160))
        }
        if let paint {
            context.setFillColor(paint); context.fill(CGRect(x: 16, y: 16, width: 48, height: 48))
        }
        return SpriteSheet.Pixels(context.makeImage()!)!
    }

    @Test(arguments: [(384, false), (96, false), (384, true)])
    func lampLightStaysWarm(_ size: Int, _ enclosed: Bool) {
        var pixels = Self.lamp(size, on: Self.color(0, 255, 0), enclosed: enclosed)
        let centre = size / 2, flame = pixel(pixels, centre, centre)
        #expect(SpriteSheet.removeBackdrop(&pixels))
        #expect(pixel(pixels, centre, centre) == flame)
        let light = pixel(pixels, centre + size / 6, centre)
        #expect((110...170).contains(light[3]) && light[0] >= light[1] && light[1] > light[2], "\(light)")
        let b = pixels.bytes
        var green = 0
        for i in stride(from: 0, to: b.count, by: 4) where b[i + 3] > 40 {
            if Int(b[i + 1]) * 100 > Int(max(b[i], b[i + 2])) * 112 { green += 1 }
        }
        #expect(green == 0)
    }

    @Test func otherBackdropsLeaveLightAndPaint() {
        for (key, ink) in [(Self.color(0, 0, 255), Self.color(57, 149, 212)), (Self.color(255, 0, 255), Self.color(212, 57, 149))] {
            var lamp = Self.lamp(384, on: key, paint: ink)
            let before = pixel(lamp, 40, 40)
            // The same mixture at the edge already gets the right treatment.
            let sample = pixel(lamp, 278, 192)
            for j in 0..<4 { lamp.bytes[4 * (8 * lamp.width + 8) + j] = sample[j] }
            #expect(SpriteSheet.removeBackdrop(&lamp))
            let light = pixel(lamp, 278, 192)
            #expect((105...175).contains(light[3]) && light[0] > light[2], "\(light)")
            #expect(light == pixel(lamp, 8, lamp.height - 9))
            #expect(pixel(lamp, 40, 40) == before)
        }
    }

    /// A dark outline, a sharp edge or one to three pixels of antialiasing. Along a curve the colour
    /// can change in tiny steps even when the change across the edge is sharp.
    @Test(arguments: [-1, 0, 1, 2, 3])
    func brightSkinWithOrWithoutAnOutline(_ fringe: Int) {
        var pixels = SpriteSheet.Pixels(width: 96, height: 96)
        let skin = [149.0, 212, 57, 255], key = [0.0, 255, 0, 255]
        for y in 0..<96 { for x in 0..<96 {
            let d = hypot(Double(x - 48), Double(y - 48)) - 24, i = (y * 96 + x) * 4
            if fringe < 0 && d > 0 && d <= 4 {
                pixels.bytes[i + 3] = 255
            } else {
                let amount = fringe > 0 ? min(1, max(0, d / Double(fringe))) : (d > 0 ? 1.0 : 0.0)
                for j in 0..<4 { pixels.bytes[i + j] = UInt8(skin[j] * (1 - amount) + key[j] * amount) }
            }
        } }
        let before = pixels.bytes
        #expect(SpriteSheet.removeBackdrop(&pixels))
        #expect((36...60).allSatisfy { y in
            let row = (y * 96 + 36) * 4..<(y * 96 + 61) * 4
            return pixels.bytes[row] == before[row]
        })
    }

    @Test func greenStripeBetweenOtherColours() {
        var pixels = Self.sheet(own: Self.color(110, 224, 90))
        let stripe = pixel(pixels, 200, 175)
        for y in 155..<163 { for x in 100..<300 {
            let i = ((399 - y) * 400 + x) * 4
            pixels.bytes[i] = 60; pixels.bytes[i + 1] = 95; pixels.bytes[i + 2] = 220
        } }
        #expect(SpriteSheet.removeBackdrop(&pixels))
        #expect(pixel(pixels, 200, 175) == stripe)
        #expect(pixel(pixels, 200, 160) == [60, 95, 220, 255] && pixel(pixels, 200, 210) == [255, 255, 255, 255])
    }

    @Test func noBackdropLeavesThePictureAlone() {
        var pixels = Self.lamp(96, on: Self.color(160, 160, 160))
        let before = pixels.bytes
        #expect(!SpriteSheet.removeBackdrop(&pixels))
        #expect(pixels.bytes == before)
    }
}
