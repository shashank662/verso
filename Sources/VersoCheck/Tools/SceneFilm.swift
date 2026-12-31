import AppKit
import AVFoundation
import Metal
import QuartzCore
import SwiftUI
@testable import VersoCore
@testable import VersoUI

/// Films the scenery of the special days without a screen: Core Animation draws the very same layers into memory, for one moment
/// after the other. So it can be looked at frame by frame, also while the Mac is locked.
@MainActor
enum SceneFilm {
    static let scale: CGFloat = 2
    private static let rate = 30.0

    /// `start` is when its animations were added.
    private static func film(_ root: CALayer, from start: CFTimeInterval, seconds: Double, rate: Double, over backdrop: CGImage, size: CGSize) throws -> [CGImage] {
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

    /// The magic while a prompt is written, as pictures of one round.
    static func magic(to folder: String) throws {
        for (name, trick, size, tint) in [("wand", MagicView.Trick.wand, CGSize(width: 26, height: 26), Theme.accentLight), ("lines", .lines, CGSize(width: 380, height: 74), Theme.accentLight)] {
            guard let page = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            page.setFillColor(.white); page.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let white = page.makeImage() else { continue }
            let start = CACurrentMediaTime(), root = Magic.layer(.init(trick: trick, tint: tint, rest: .lightGray, isStill: false), size)
            try pictures(of: root, size, over: white, from: start, name: name, to: folder)
        }
        guard let page = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        page.setFillColor(CGColor(srgbRed: 0.45, green: 0.6, blue: 0.7, alpha: 1)); page.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let wallpaper = page.makeImage() else { return }
        let start = CACurrentMediaTime(), root = CALayer(), stars = Magic.around(76, tint: Theme.accentDark, rim: .black, isStill: false), figure = MascotLayer(size: 76)
        root.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        for layer in [figure, stars] { layer.frame.origin = CGPoint(x: 12, y: 12); root.addSublayer(layer) }
        try pictures(of: root, root.frame.size, over: wallpaper, from: start, name: "stars", to: folder)
    }

    private static func pictures(of root: CALayer, _ size: CGSize, over backdrop: CGImage, from start: CFTimeInterval, name: String, to folder: String) throws {
        Magic.sharpen(root, scale)
        for (i, frame) in try film(root, from: start, seconds: Magic.length, rate: 10, over: backdrop, size: size).enumerated() {
            try NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])?.write(to: URL(filePath: folder + "/\(name)-\(String(format: "%02d", i)).png"))
        }
    }

    /// Something small enough to send to somebody.
    private static func video(_ frames: [(image: CGImage, seconds: Double)], to file: URL, rounds: Int = 2) async throws {
        guard let first = frames.first?.image else { return }
        // An output path might name a folder that contains the originals. Never remove a directory.
        if unlink(file.path) != 0 && errno != ENOENT { throw CheckProblem("Couldn’t replace \(file.lastPathComponent).") }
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

    private static func backdrop(_ size: CGSize, isLight: Bool) -> CGImage? {
        let (w, h) = (Int(size.width * scale), Int(size.height * scale)), tones: [UInt32] = isLight ? [0xF4F6FA, 0xE4E9F2, 0xFFFFFF] : [0x1A2136, 0x2B3658, 0x131A2B]
        guard let page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let sky = CGGradient(colorsSpace: nil, colors: tones.map { Theme.hex($0).cgColor } as CFArray, locations: [0, 0.6, 1]) else { return nil }
        page.scaleBy(x: scale, y: scale)
        page.drawLinearGradient(sky, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        return page.makeImage()
    }

    static func outputs(in folder: URL, figure: String?, only: String?) throws -> [(festival: Festival, stills: [(Int, URL)], movie: URL)] {
        let selected = only?.split(separator: ",")
        let moments = [1.0, 2.6, 4.0, 5.2].filter { Int($0 * rate) < Int(Scenery.length * rate) }
        let festivals = Festival.allCases.filter { selected?.contains(Substring($0.rawValue)) ?? true }
        let outputs = festivals.map { festival in
            let stills = moments.map { (index: Int($0 * rate), file: folder.appending(path: String(format: "%@-%04.1f.png", festival.rawValue, $0))) }
            return (festival: festival, stills: stills, movie: folder.appending(path: "\(festival.rawValue).mp4"))
        }
        if let figure { try SheetTool.protect([figure], from: outputs.flatMap { $0.stills.map(\.file) + [$0.movie] }) }
        return outputs
    }

    /// Every special day, one after the other: some moments of each as pictures, and all of it as a film.
    static func scenes(to folder: String, figure: String?, only: String?) async throws {
        let out = URL(filePath: folder, directoryHint: .isDirectory), figure0 = CGRect(x: 130, y: 6, width: 62, height: 84), size = SceneryWindow.place(around: figure0.offsetBy(dx: 900, dy: 100), in: CGRect(x: 0, y: 0, width: 1200, height: 900)).size
        let place = CGRect(x: size.width - 6 - figure0.width, y: 6, width: figure0.width, height: figure0.height)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let outputs = try outputs(in: out, figure: figure, only: only)
        let isLight = ProcessInfo.processInfo.environment["VERSO_LIGHT"] != nil
        guard let backdrop = backdrop(size, isLight: isLight) else { return }
        for (festival, stills, movie) in outputs {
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
            for (index, still) in stills where frames.indices.contains(index) {
                try NSBitmapImageRep(cgImage: frames[index]).representation(using: .png, properties: [:])?.write(to: still)
            }
            try await video(frames.map { ($0, 1 / rate) }, to: movie, rounds: 1)
            print("\(festival.rawValue): \(frames.count) frames")
        }
    }
}
