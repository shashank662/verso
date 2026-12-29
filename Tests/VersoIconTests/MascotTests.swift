import CoreGraphics
import Foundation
import Metal
import QuartzCore
import Testing
@testable import VersoUI

/// Draws a layer without a window, with its animations as they are at a chosen moment.
@MainActor
private final class Stage {
    private let root = CALayer(), pixels: Int, scale: CGFloat
    private let queue: any MTLCommandQueue, texture: any MTLTexture, renderer: CARenderer
    private var start = CACurrentMediaTime()

    init(_ layer: CALayer, scale: CGFloat = 2) throws {
        let pixels = Int(layer.bounds.width * scale), device = try #require(MTLCreateSystemDefaultDevice())
        let about = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixels, height: pixels, mipmapped: false)
        about.usage = [.renderTarget, .shaderRead]
        about.storageMode = .shared
        (self.pixels, self.scale) = (pixels, scale)
        queue = try #require(device.makeCommandQueue())
        texture = try #require(device.makeTexture(descriptor: about))
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        root.anchorPoint = .zero
        root.bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        root.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        layer.anchorPoint = .zero
        root.addSublayer(layer)
        renderer.layer = root
        renderer.bounds = root.bounds
        begin()
        _ = try picture(at: 0)
    }

    /// Time counts from here.
    func begin() { CATransaction.flush(); start = CACurrentMediaTime() }

    func picture(at time: Double) throws -> Pixels {
        // What is asked for shows up one frame later.
        for _ in 0..<2 {
            let clear = MTLRenderPassDescriptor()
            clear.colorAttachments[0].texture = texture
            clear.colorAttachments[0].loadAction = .clear
            clear.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            clear.colorAttachments[0].storeAction = .store
            let first = try #require(queue.makeCommandBuffer())
            try #require(first.makeRenderCommandEncoder(descriptor: clear)).endEncoding()
            first.commit()
            renderer.beginFrame(atTime: start + time, timeStamp: nil)
            renderer.addUpdate(renderer.bounds)
            renderer.render()
            renderer.endFrame()
            let last = try #require(queue.makeCommandBuffer())
            last.commit()
            last.waitUntilCompleted()
        }
        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        texture.getBytes(&bytes, bytesPerRow: pixels * 4, from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0)
        // The rows come from the bottom up.
        let row = pixels * 4
        var rows: [UInt8] = []
        for y in (0..<pixels).reversed() { rows += bytes[(y * row)..<((y + 1) * row)] }
        let image = CGImage(width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                            provider: CGDataProvider(data: Data(rows) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        return Pixels(try #require(image))
    }
}

@MainActor
private func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }

@MainActor
private func animations(_ layer: CALayer) -> [CAAnimation] { layers(layer).flatMap { layer in (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) } } }

/// The picture as `render(in:)` makes it, which ignores animations.
@MainActor
private func still(_ layer: CALayer, scale: CGFloat = 2) -> Pixels {
    let side = Int(layer.bounds.width * scale)
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)
    layer.render(in: context)
    return Pixels(context.makeImage()!)
}

/// How much two pictures differ, from 0 to 255 per channel on average.
private func difference(_ a: Pixels, _ b: Pixels) -> Double {
    zip(a.bytes, b.bytes).reduce(0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / Double(a.bytes.count)
}

@MainActor
@Suite("Mascot", .serialized) struct MascotTests {
    /// On his way to a screen with other pixels, Core Animation asks copies of its own how things look. Whoever changes one of
    /// those is thrown out, and the app with them.
    @Test func anotherScreen() throws {
        let mascot = MascotLayer(size: 76), stage = try Stage(mascot)
        for (i, scale) in [1.0, 2, 1, 2].enumerated() {
            CATransaction.begin(); CATransaction.setDisableActions(false)
            mascot.contentsScale = scale
            CATransaction.commit(); CATransaction.flush()
            _ = try stage.picture(at: 0.02 * Double(i))
            #expect(mascot.presentation() != nil && mascot.contentsScale == scale)
        }
        var open = mascot.sublayers ?? [], scales = Set<CGFloat>()
        while let layer = open.popLast() { scales.insert(layer.contentsScale); open += layer.sublayers ?? [] }
        #expect(scales == [2], "every part of him is as sharp as he is")
    }

    @Test("Moving twice is the same as moving once") func startTwice() {
        let spider = MascotLayer(size: 72)
        #expect(animations(spider).isEmpty)
        spider.startMoving()
        let first = animations(spider)
        #expect(first.count > 4)
        spider.startMoving()
        #expect(animations(spider).map(ObjectIdentifier.init) == first.map(ObjectIdentifier.init))
        #expect(first.allSatisfy { $0.repeatCount == .infinity && !$0.isRemovedOnCompletion }, "it never stops on its own")
    }

    @Test("Stopping leaves the resting pose and nothing running", arguments: [MascotLayer.Mood.idle, .listening, .alert, .happy]) func stop(mood: MascotLayer.Mood) {
        let resting = still(MascotLayer(size: 72)), spider = MascotLayer(size: 72)
        spider.startMoving()
        spider.show(mood)
        spider.stopMoving()
        #expect(animations(spider).isEmpty)
        #expect(still(spider).bytes == resting.bytes)
        spider.startMoving()
        #expect(!animations(spider).isEmpty, "and it can move again")
    }

    @Test("Reactions end where they began", arguments: [MascotLayer.Mood.alert, .happy]) func reactions(mood: MascotLayer.Mood) throws {
        let spider = MascotLayer(size: 72), stage = try Stage(spider)
        let resting = try stage.picture(at: 0)
        spider.show(mood)
        stage.begin()
        #expect(difference(try stage.picture(at: 0.3), resting) > 3, "something should happen")
        // Hardly any frame is drawn, and none just as it ends.
        for time in [0.6, 1.1, 1.6, 4] { _ = try stage.picture(at: time) }
        #expect(difference(try stage.picture(at: 5), resting) < 0.2)
        #expect(animations(spider).allSatisfy { $0.isRemovedOnCompletion && $0.repeatCount == 0 && $0.duration < 1.5 })
    }

    @Test("Listening stays until another mood is set") func listening() throws {
        for next in [MascotLayer.Mood.idle, .happy, .alert] {
            let spider = MascotLayer(size: 72), stage = try Stage(spider)
            let resting = try stage.picture(at: 0)
            spider.show(.listening)
            stage.begin()
            let leaning = try stage.picture(at: 1)
            #expect(difference(leaning, resting) > 3)
            #expect(difference(try stage.picture(at: 60), leaning) < 0.2)
            spider.show(.listening)
            stage.begin()
            #expect(difference(try stage.picture(at: 0.1), leaning) < 0.2, "asking again changes nothing")
            spider.show(next)
            stage.begin()
            // Only seven frames a second, as if the Mac were very busy.
            for step in 0..<10 { _ = try stage.picture(at: Double(step) * 0.15) }
            #expect(difference(try stage.picture(at: 2), resting) < 0.2, "after \(next)")
        }
    }

    @Test("Movement switched off during a recording leaves him upright after it") func leaningEnds() throws {
        let icon = IconView(size: 72), spider = try #require(icon.art as? MascotLayer), resting = still(spider)
        icon.setListening(true)
        #expect(still(spider).bytes != resting.bytes)
        icon.mayHop = false
        icon.setListening(true)
        #expect(icon.layer?.sublayers?.contains { $0.animation(forKey: "pulse") != nil } == false, "the ring holds still")
        icon.setListening(false)
        #expect(still(spider).bytes == resting.bytes)
    }

    @Test("Starts moving from the resting pose, blinks, and keeps going") func idle() throws {
        let spider = MascotLayer(size: 72), stage = try Stage(spider)
        let resting = try stage.picture(at: 0)
        spider.startMoving()
        stage.begin()
        #expect(difference(try stage.picture(at: 0), resting) < 0.5, "no jump")
        #expect(difference(try stage.picture(at: 1.7), resting) > 1)
        #expect(difference(try stage.picture(at: 5000), try stage.picture(at: 5001)) > 0.3)
        // Eyes are the darkest thing in the face, so they are counted there while open and while closed.
        func eyes(_ pixels: Pixels) -> Int { (60...100).reduce(0) { sum, y in sum + (44...100).count { pixels[$0, y].brightness < 45 && pixels[$0, y].a > 250 } } }
        let (open, closed) = (eyes(try stage.picture(at: 1.9)), eyes(try stage.picture(at: 2.1)))
        #expect(closed * 3 < open, "open \(open), closed \(closed)")
    }

    @Test("Nothing is cut off at the edges, whatever happens", arguments: [48.0, 160]) func room(size: Double) throws {
        var dice = Dice(seed: 3)
        for mood in [nil, .listening, .alert, .happy] as [MascotLayer.Mood?] {
            for _ in 0..<4 {
                let spider = MascotLayer(size: size), stage = try Stage(spider, scale: 1)
                spider.startMoving()
                stage.begin()
                if let mood { spider.show(mood); stage.begin() }
                for step in 0..<16 {
                    let quick = mood == .alert || mood == .happy
                    let pixels = try stage.picture(at: quick ? Double(step) * 0.07 : Double.random(in: 0...300, using: &dice)), last = pixels.width - 1
                    for i in 0...last {
                        #expect(pixels[0, i].a == 0 && pixels[last, i].a == 0 && pixels[i, last].a == 0)
                        // Only the thread leaves through the top.
                        if abs(i - pixels.width / 2) > pixels.width / 12 { #expect(pixels[i, 0].a == 0) }
                    }
                    #expect(pixels[pixels.width / 2, 0].a > 200, "the thread reaches the top edge")
                }
            }
        }
    }

    @Test("Never more than 30 frames a second") func frameRates() {
        let spider = MascotLayer(size: 72)
        spider.startMoving()
        for mood in [MascotLayer.Mood.listening, .alert, .happy] { spider.show(mood) }
        for animation in animations(spider) { #expect(animation.preferredFrameRateRange.maximum <= 30 && animation.preferredFrameRateRange.maximum > 0) }
    }

    @Test("Sharp on every screen, down to the last layer") func scale() {
        let spider = MascotLayer(size: 72)
        #expect(layers(spider).allSatisfy { $0.contentsScale == 2 })
        spider.contentsScale = 3
        #expect(layers(spider).allSatisfy { $0.contentsScale == 3 })
        // Flattened layers have a scale of their own, and look blurry when it is forgotten.
        #expect(layers(spider).allSatisfy { !$0.shouldRasterize || $0.rasterizationScale == 3 })
    }

    @Test("Stands out from every wallpaper at 48 points", arguments: [0x000000, 0xFFFFFF, 0x808080, 0x5030C0]) func legible(wallpaper: Int) throws {
        let pixels = still(MascotLayer(size: 48)), side = pixels.width
        /// On top of the wallpaper.
        func seen(_ p: Pixels.Pixel) -> Int { Pixels.Pixel(r: p.r + (wallpaper >> 16 & 255) * (255 - p.a) / 255, g: p.g + (wallpaper >> 8 & 255) * (255 - p.a) / 255, b: p.b + (wallpaper & 255) * (255 - p.a) / 255, a: 255).brightness }
        // Walk in from the left in the rows where the body is. Within a few pixels something must differ clearly from the wallpaper.
        for y in stride(from: side / 3, to: side * 4 / 5, by: 3) {
            let edge = try #require((0..<side).first { pixels[$0, y].a > 128 })
            let own = (edge..<(edge + side / 8)).map { seen(pixels[$0, y]) }, around = seen(Pixels.Pixel(r: 0, g: 0, b: 0, a: 0))
            #expect(own.contains { abs($0 - around) > 70 }, "row \(y): \(own) on \(around)")
        }
        #expect(pixels.all.count { $0.a > 200 } > side * side * 35 / 100, "and it is large enough")
    }

    @Test("Copies made by Core Animation are harmless") func copies() {
        let spider = MascotLayer(size: 72), copy = MascotLayer(layer: spider)
        copy.startMoving()
        copy.show(.alert)
        copy.stopMoving()
        #expect(animations(copy).isEmpty)
    }

    @Test("Nonsense sizes don't crash", arguments: [0, -10, .nan, .infinity] as [CGFloat]) func nonsense(size: CGFloat) {
        let spider = MascotLayer(size: size)
        spider.startMoving()
        #expect(spider.bounds.width >= 1 && spider.bounds.width.isFinite)
    }
}

@MainActor
@Suite("App icon") struct AppIconTests {
    @Test("A rounded tile with Apple's margins", arguments: [16, 32, 64, 128, 256, 512, 1024]) func tile(pixels: Int) throws {
        let image = try #require(AppIconArt.image(pixels: pixels)), icon = Pixels(image)
        #expect(image.width == pixels && image.height == pixels)
        for (x, y) in [(0.0, 0.0), (1, 0), (0, 1), (1, 1)] { #expect(icon.at(x, y).a < 8) }
        // At 16 pixels, the soft edge reaches a little further in.
        #expect(icon.at(0.5, 0.5).a > 250 && icon.at(0.14, 0.5).a > 200 && icon.at(0.86, 0.5).a > 200)
        // 100 of 1024 on every side, apart from the shadow. The corners of the tile itself are round.
        if pixels >= 128 {
            #expect(icon.at(0.08, 0.5).a < 60 && icon.at(0.92, 0.5).a < 60 && icon.at(0.5, 0.08).a < 60)
            #expect(icon.at(0.105, 0.105).a < 60 && icon.at(0.3, 0.12).a == 255)
        }
    }

    @Test("Sizes no icon has give nothing") func nonsense() {
        for pixels in [0, -1, .min, 100_000, .max] { #expect(AppIconArt.image(pixels: pixels) == nil) }
    }
}
