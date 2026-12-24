import AppKit
import AVFoundation
import Metal
import QuartzCore
import SwiftUI
@testable import VersoCore
@testable import VersoUI

/// Films a dialog being painted, read and wiped off, without a screen: Core Animation draws the very same layers into memory, for
/// one moment after the other. So it can be looked at frame by frame, also while the Mac is locked.
@MainActor
enum PaintFilm {
    static let size = CGSize(width: 560, height: 420), scale: CGFloat = 2

    /// The words as they are on screen, but as a picture: a view without a window doesn't draw itself.
    private static func words(_ note: SpeechNote, _ controller: Controller) async throws -> (view: NSView, size: CGSize) {
        controller.prefs.usesBubble = true
        controller.say(note)
        try? await Task.sleep(for: .seconds(4))
        guard let content = controller.bubble?.balloon.content, let shot = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw CheckProblem("The words could not be drawn") }
        content.cacheDisplay(in: content.bounds, to: shot)
        let view = NSView(frame: content.bounds)
        view.wantsLayer = true
        view.layer?.contents = shot.cgImage
        return (view, content.bounds.size)
    }

    /// `start` is when its animations were added.
    private static func film(_ root: CALayer, from start: CFTimeInterval, seconds: Double, rate: Double, over backdrop: CGImage, size: CGSize = size) throws -> [CGImage] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw CheckProblem("There is no graphics chip to ask") }
        let (w, h) = (Int(size.width * scale), Int(size.height * scale)), format = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        format.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: format), let queue = device.makeCommandQueue() else { throw CheckProblem("No memory to draw into") }
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        // Two pixels for every point.
        let stage = CALayer()
        stage.frame = CGRect(x: 0, y: 0, width: w, height: h)
        root.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        root.anchorPoint = .zero
        root.position = .zero
        stage.addSublayer(root)
        renderer.layer = stage
        renderer.bounds = stage.bounds
        CATransaction.flush()
        var frames: [CGImage] = []
        for i in 0..<Int(seconds * rate) {
            if let buffer = queue.makeCommandBuffer() {
                let clear = MTLRenderPassDescriptor()
                clear.colorAttachments[0].texture = texture
                clear.colorAttachments[0].loadAction = .clear
                clear.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                buffer.makeRenderCommandEncoder(descriptor: clear)?.endEncoding()
                buffer.commit(); buffer.waitUntilCompleted()
            }
            renderer.beginFrame(atTime: start + Double(i) / rate, timeStamp: nil)
            renderer.addUpdate(renderer.bounds)
            renderer.render()
            renderer.endFrame()
            if let buffer = queue.makeCommandBuffer() { buffer.commit(); buffer.waitUntilCompleted() }
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let picture = bytes.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage() }
            guard let picture, let page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            page.draw(backdrop, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Metal counts its rows from the other end.
            page.translateBy(x: 0, y: CGFloat(h)); page.scaleBy(x: 1, y: -1)
            page.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let done = page.makeImage() { frames.append(done) }
        }
        return frames
    }

    /// Something small enough to send to somebody.
    private static func video(_ frames: [(image: CGImage, seconds: Double)], to file: URL, rounds: Int = 2) async throws {
        try? FileManager.default.removeItem(at: file)
        guard let first = frames.first?.image else { return }
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4), (w, h) = (first.width, first.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        // Two rounds of something short, so there is time to look.
        var time = 0.0
        for (image, seconds) in Array(repeating: frames, count: rounds).joined() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            guard let pool = feed.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            feed.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
            time += seconds
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: time, preferredTimescale: 600))
        await writer.finishWriting()
    }

    /// The sky in the evening, and whoever stands under it.
    private static func backdrop(_ size: CGSize, figure: String?, at place: CGRect, isLight: Bool = false) -> CGImage? {
        let (w, h) = (Int(size.width * scale), Int(size.height * scale)), tones: [UInt32] = isLight ? [0xF4F6FA, 0xE4E9F2, 0xFFFFFF] : [0x1A2136, 0x2B3658, 0x131A2B]
        guard let page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let sky = CGGradient(colorsSpace: nil, colors: tones.map { Theme.hex($0).cgColor } as CFArray, locations: [0, 0.6, 1]) else { return nil }
        page.scaleBy(x: scale, y: scale)
        page.drawLinearGradient(sky, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        return page.makeImage()
    }

    /// Every special day, one after the other: some moments of each as pictures, and all of it as a film.
    static func scenes(to folder: String, figure: String?, only: String?) async throws {
        let out = URL(filePath: folder, directoryHint: .isDirectory), figure0 = CGRect(x: 130, y: 6, width: 62, height: 84), size = SceneryWindow.place(around: figure0.offsetBy(dx: 900, dy: 100), in: CGRect(x: 0, y: 0, width: 1200, height: 900)).size
        let place = CGRect(x: size.width - 6 - figure0.width, y: 6, width: figure0.width, height: figure0.height), rate = 30.0
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let isLight = ProcessInfo.processInfo.environment["VERSO_LIGHT"] != nil
        guard let backdrop = backdrop(size, figure: figure, at: place, isLight: isLight) else { return }
        for festival in Festival.allCases where only.map({ $0.split(separator: ",").contains(Substring(festival.rawValue)) }) ?? true {
            let begin = CACurrentMediaTime(), all = CALayer()
            all.frame = CGRect(origin: .zero, size: size)
            all.addSublayer(SceneryWindow.scene(festival, size: size, figure: place, begins: begin, seed: 11))
            // He stands in front of it.
            if let figure, let source = CGImageSourceCreateWithURL(URL(filePath: figure) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                let him = CALayer(), width = place.height * CGFloat(image.width) / CGFloat(image.height)
                (him.contents, him.frame) = (image, CGRect(x: place.midX - width / 2, y: place.minY, width: width, height: place.height))
                all.addSublayer(him)
            }
            let frames = try film(all, from: begin, seconds: Scenery.length, rate: rate, over: backdrop, size: size)
            for moment in [1.0, 2.6, 4.0, 5.2] {
                guard frames.indices.contains(Int(moment * rate)) else { continue }
                try NSBitmapImageRep(cgImage: frames[Int(moment * rate)]).representation(using: .png, properties: [:])?.write(to: out.appending(path: String(format: "%@-%04.1f.png", festival.rawValue, moment)))
            }
            try await video(frames.map { ($0, 1 / rate) }, to: out.appending(path: "\(festival.rawValue).mp4"), rounds: 1)
            print("\(festival.rawValue): \(frames.count) frames")
        }
    }

    static func run(to folder: String, figure: String?) async throws {
        let out = URL(filePath: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let controller = try await makeController(demo: false), model = controller.model
        controller.prefs.appearance = .dark
        controller.prefs.wrapsUp = false
        controller.start()
        try? await Task.sleep(for: .milliseconds(300))
        let note = SpeechNote(title: "Notes are ready: Quiz release planning", text: "The release moves to Monday, so the quiz page gets one more round of testing.",
                              details: [Detail("You", "Test the quiz page on a slow phone"), Detail("You", "Send the numbers to Ada Lovelace")], tint: model.accent.color,
                              choices: [.init(title: "Add my 2 to-dos", isMain: true) {}, .init(title: "Open") {}, .init(title: "Details") {}])
        let words = try await words(note, controller), seed: UInt64 = 12, speaker = CGRect(x: 400, y: 14, width: 62, height: 84)

        // The backdrop with whoever speaks
        let (w, h) = (Int(size.width * scale), Int(size.height * scale))
        guard let page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let sky = CGGradient(colorsSpace: nil, colors: [Theme.hex(0x3B4A6B).cgColor, Theme.hex(0xB79C86).cgColor, Theme.hex(0x4B6584).cgColor] as CFArray, locations: [0, 0.6, 1]) else { return }
        page.scaleBy(x: scale, y: scale)
        page.drawLinearGradient(sky, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        if let figure, let source = CGImageSourceCreateWithURL(URL(filePath: figure) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let width = speaker.height * CGFloat(image.width) / CGFloat(image.height)
            page.interpolationQuality = .high
            page.draw(image, in: CGRect(x: speaker.midX - width / 2, y: speaker.minY, width: width, height: speaker.height))
        }
        guard let backdrop = page.makeImage() else { return }

        func balloon() -> (Balloon, CGRect) {
            let balloon = Balloon(), spot = Placement.speech(size: words.size, speaker: speaker, in: CGRect(origin: .zero, size: size), gap: Brush.reach), place = spot.box.insetBy(dx: -Balloon.room, dy: -Balloon.room)
            balloon.appearance = NSAppearance(named: .darkAqua)
            balloon.paint = seed
            balloon.tint = NSColor(model.accent.color)
            balloon.frame = place
            balloon.fill(with: words.view)
            balloon.point(at: CGPoint(x: spot.tip.x - place.minX, y: spot.tip.y - place.minY), side: spot.side)
            return (balloon, place)
        }
        /// Views only put their layers together inside of a window, so this does it for them.
        func tree(_ view: NSView) -> CALayer {
            let layer = view.layer ?? CALayer()
            layer.frame = view.frame
            for child in view.subviews { let below = tree(child); if below.superlayer !== layer { layer.addSublayer(below) } }
            return layer
        }
        let rate = 60.0
        Motion.reducedForTests = false
        let (first, place) = balloon()
        let painted = CALayer(); painted.addSublayer(tree(first))
        let begin = CACurrentMediaTime()
        first.brushOn()
        let paint = try film(painted, from: begin, seconds: 0.8, rate: rate, over: backdrop)
        let (second, _) = balloon(), end = CACurrentMediaTime()
        let flakes = Flakes(second.detach(), at: place, colors: first.colors, route: first.route, wind: CGVector(dx: 85, dy: 46), begins: end), blown = CALayer()
        // Out of its window, or its layers belong to that and are drawn nowhere else.
        if let view = flakes.contentView {
            let place = flakes.frame
            flakes.contentView = nil
            view.frame = place
            blown.addSublayer(tree(view))
            if ProcessInfo.processInfo.environment["VERSO_LAYERS"] != nil {
                func list(_ layer: CALayer, _ depth: Int) { print(String(repeating: "  ", count: depth), type(of: layer), layer.frame, "mask", layer.mask != nil, layer.mask?.animationKeys() ?? [], layer.contents == nil ? "" : "picture"); (layer.sublayers ?? []).forEach { list($0, depth + 1) } }
                list(blown, 0)
            }
        }
        let wipe = try film(blown, from: end, seconds: 1.3, rate: rate, over: backdrop)
        let film = paint.map { (image: $0, seconds: 1 / rate) } + [(paint.last!, 1.1)] + wipe.map { ($0, 1 / rate) } + [(backdrop, 0.5)]
        try await video(film.map { (image: $0.0, seconds: $0.1) }, to: out.appending(path: "dialog.mp4"))
        for (name, frames, picks) in [("paint", paint, [4, 10, 16, 22, 28, 36]), ("wipe", wipe, [2, 8, 14, 20, 32, 48])] {
            for pick in picks where frames.indices.contains(pick) { try NSBitmapImageRep(cgImage: frames[pick]).representation(using: .png, properties: [:])?.write(to: out.appending(path: String(format: "%@-%02d.png", name, pick))) }
        }
        print("\(paint.count) and \(wipe.count) frames")
        controller.stop()
        try? FileManager.default.removeItem(at: controller.store.home.root)
    }
}
