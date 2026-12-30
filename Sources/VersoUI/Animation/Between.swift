import AppKit
import VideoToolbox

/// Only used in the helper. VideoToolbox takes video-range YUV, in blocks of sixteen, without alpha.
final class Between {
    static var supported: Bool { VTLowLatencyFrameInterpolationConfiguration.isSupported }
    private let processor = VTFrameProcessor()
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private let width: Int, height: Int, area: CGRect

    init(width: Int, height: Int) throws {
        self.width = (width + 31) / 16 * 16
        self.height = (height + 31) / 16 * 16
        area = CGRect(x: 8, y: 8, width: width, height: height)
        guard Self.supported, let configuration = VTLowLatencyFrameInterpolationConfiguration(frameWidth: self.width, frameHeight: self.height, numberOfInterpolatedFrames: 3) else { throw IconProblem.unreadable }
        try processor.startSession(configuration: configuration)
    }
    deinit { processor.endSession() }

    private func frame(_ time: Int, _ image: CGImage? = nil, white: Bool = false) throws -> VTFrameProcessorFrame {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let buffer = made, let frame = VTFrameProcessorFrame(buffer: buffer, presentationTimeStamp: CMTime(value: CMTimeValue(time), timescale: 30)) else { throw IconProblem.unreadable }
        // Core Image otherwise guesses from the dimensions. Use the same matrix in both directions.
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        if let image {
            let foreground = CIImage(cgImage: image, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
            context.render(foreground.composited(over: CIImage(color: white ? .white : .black)), to: buffer)
        }
        return frame
    }

    private func pass(_ a: CGImage, _ b: CGImage, _ phases: [Int], white: Bool) async throws -> [VTFrameProcessorFrame] {
        let outputs = try phases.map { try frame($0) }
        guard let parameters = try VTLowLatencyFrameInterpolationParameters(sourceFrame: frame(8, b, white: white), previousFrame: frame(0, a, white: white), interpolationPhase: phases.map { Float($0) / 8 }, destinationFrames: outputs) else { throw IconProblem.unreadable }
        // The other overloads can raise an Objective-C exception.
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            processor.process(parameters: parameters) { _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        return outputs
    }

    private func pixels(_ frame: VTFrameProcessorFrame) -> SpriteSheet.Pixels {
        var result = SpriteSheet.Pixels(width: Int(area.width), height: Int(area.height))
        CVBufferSetAttachment(frame.buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        let image = CIImage(cvPixelBuffer: frame.buffer, options: [.colorSpace: NSNull()])
        context.render(image, toBitmap: &result.bytes, rowBytes: result.width * 4, bounds: area, format: .RGBA8, colorSpace: nil)
        return result
    }

    /// The places are sixteenths of the way. macOS knows only eighths: asked for one in between it hands out the next eighth, twice.
    /// So the picture half way is made first, and then what lies on either side of it.
    func pictures(_ a: CGImage, _ b: CGImage, _ places: [Int]) async throws -> [CGImage] {
        guard places.contains(where: { $0 % 2 == 1 }) else { return try await eighths(a, b, places.map { $0 / 2 }) }
        let half = try await eighths(a, b, [4])[0], before = places.filter { $0 < 8 }, after = places.filter { $0 > 8 }
        var found = [8: half]
        if !before.isEmpty { for (place, image) in zip(before, try await eighths(a, half, before)) { found[place] = image } }
        if !after.isEmpty { for (place, image) in zip(after, try await eighths(half, b, after.map { $0 - 8 })) { found[place] = image } }
        return places.map { found[$0]! }
    }

    private func eighths(_ a: CGImage, _ b: CGImage, _ phases: [Int]) async throws -> [CGImage] {
        guard let left = SpriteSheet.Pixels(a), let right = SpriteSheet.Pixels(b), left.width == Int(area.width), left.height == Int(area.height), right.width == left.width, right.height == left.height else { throw IconProblem.unreadable }
        // A still drawing loses colour along sharp edges in 4:2:0, even when nothing moves.
        if left.bytes == right.bytes { return Array(repeating: a, count: phases.count) }
        let black = try await pass(a, b, phases, white: false), white = try await pass(a, b, phases, white: true)
        return try phases.indices.map { n in
            var dark = pixels(black[n])
            let light = pixels(white[n]).bytes
            // What shows through on white is exactly what is missing on black.
            dark.bytes.withUnsafeMutableBufferPointer { d in
                for i in stride(from: 0, to: d.count, by: 4) {
                    let difference = Int(light[i]) + Int(light[i+1]) + Int(light[i+2]) - Int(d[i]) - Int(d[i+1]) - Int(d[i+2])
                    var alpha = min(max(255 - Double(difference) / 3, 0), 255), fade = 1.0
                    if alpha > 249 || (alpha > 140 && left.bytes[i+3] == 255 && right.bytes[i+3] == 255) {
                        // The two can disagree inside the body, particularly at a moving dark line. Between two legs they don't.
                        alpha = 255
                    } else if left.bytes[i+3] == 0 && right.bytes[i+3] == 0 {
                        // Where neither drawing has anything, some haze can be left. It would end in a straight line at the edge of the picture.
                        fade = max(0, alpha - 24) / 231 * 255 / max(alpha, 1)
                    }
                    for c in i...i+2 {
                        // Any doubt makes the colour too dark on black and too light on white. The truth is in the middle.
                        let colour = (Double(d[c]) + Double(light[c]) - (255 - alpha)) / 2
                        d[c] = UInt8((min(max(colour, 0), alpha) * fade).rounded())
                    }
                    d[i+3] = UInt8((alpha * fade).rounded())
                }
            }
            guard let image = dark.image() else { throw IconProblem.unreadable }
            return image
        }
    }
}

extension SmoothJob {
    static let argument = "--draw-between"
    static func runIfAsked() {
        guard CommandLine.arguments.dropFirst().first == argument else { return }
        guard CommandLine.arguments.count == 3, let data = Data(base64Encoded: CommandLine.arguments[2]), let job = try? JSONDecoder().decode(Self.self, from: data) else { exit(1) }
        // Verso stops a helper that takes too long. This one is for the day Verso itself is no longer there to do it.
        alarm(90)
        Task.detached(priority: .utility) {
            do { try await job.make(); exit(0) } catch { exit(1) }
        }
        dispatchMain()
    }

    private static func draw(_ image: CGImage, in rect: CGRect, on size: CGSize) throws -> CGImage {
        guard let pen = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw IconProblem.unreadable }
        pen.interpolationQuality = .high
        pen.draw(image, in: rect)
        guard let result = pen.makeImage() else { throw IconProblem.unreadable }
        return result
    }

    private static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw IconProblem.unreadable }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw IconProblem.unreadable }
        return data as Data
    }

    func make() async throws {
        guard Between.supported, (44...160).contains(size), let background = IconBackground(rawValue: background) else { throw IconProblem.unreadable }
        let url = home.icon.appending(path: idle), margin = IconWindow.margin
        let resting = Resting.applies(to: url) && background != .circle
        let usual = try resting ? Resting.load(url, size: size, scale: 2, cartoon: cartoon, drawingsOnly: true) : IconLoader.load(url, size: size, scale: 2, background: background, cartoon: cartoon)
        let stance = IconView.stance(of: usual, at: size)
        let fitting = outfit.map { Outfit.Fitting(idle: url, festive: home.icon.appending(path: $0)) }
        func dressed(_ scale: Double) async throws -> IconFrames {
            guard let fitting else { return usual }
            guard let look = try await fitting.dress(stance, size: size, scale: scale, margin: margin, cartoon: cartoon, drawingsOnly: true) else { throw IconProblem.unreadable }
            return look.frames
        }
        let look = try await dressed(2), still = look.images[0]
        let rest = CGRect(x: ((size * 2 - Double(still.width)) / 2).rounded(), y: ((size * 2 - Double(still.height)) / 2).rounded(), width: Double(still.width), height: Double(still.height))
        var frame = rest, own = stance, line = Timeline.gesture, offset = CGPoint.zero
        var drawings: [Int: CGImage] = [:], large: [Int: CGImage] = [:]
        if let move, let occasion = pose.flatMap(Pose.init) {
            let source = home.icon.appending(path: move)
            guard let limit = IconLoader.drawingSize(source) else { throw IconProblem.unreadable }
            let act = try Act.load(source, pose: occasion, size: size, scale: 2, takingOverFrom: stance, like: url, cartoon: cartoon)
            let originals = act.frames.images
            let beats = originals.count == 1 ? [2.5 / Double(occasion.rounds ?? 1)] : act.frames.durations
            guard beats.count <= IconLoader.maxDrawings, beats.allSatisfy({ $0 > 0 && $0 <= 3600 }) else { throw IconProblem.unreadable }
            line = Timeline.move(beats, rounds: occasion.rounds)
            // Grow in whole pixels. Never scale a move to fit the resting picture, or the other way round.
            let place = CGRect(x: (act.frame.minX * 2).rounded(), y: (act.frame.minY * 2).rounded(), width: act.frame.width * 2, height: act.frame.height * 2)
            offset = CGPoint(x: act.frame.minX - place.minX / 2, y: act.frame.minY - place.minY / 2)
            frame = frame.union(place)
            own = act.stance
            own.middle += (place.minX - frame.minX) / 2
            own.bottom += (place.minY - frame.minY) / 2
            let box = place.offsetBy(dx: -frame.minX, dy: -frame.minY), idleBox = rest.offsetBy(dx: -frame.minX, dy: -frame.minY)
            drawings[0] = try Self.draw(still, in: idleBox, on: frame.size)
            for (i, image) in originals.enumerated() { drawings[i+1] = try Self.draw(image, in: box, on: frame.size) }
            let factor = min(2, CGFloat(limit) / max(box.width, box.height))
            if factor != 1 {
                let big = try IconLoader.load(source, size: max(box.width, box.height) * factor, scale: 1, background: .keep, cartoon: cartoon)
                if big.images.count == originals.count {
                    let zoom = CGAffineTransform(scaleX: factor, y: factor), canvas = frame.size.applying(zoom)
                    large[0] = try Self.draw(still, in: idleBox.applying(zoom), on: canvas)
                    for (i, image) in big.images.enumerated() { large[i+1] = try Self.draw(image, in: box.applying(zoom), on: canvas) }
                }
            }
        } else {
            guard look.images.count == 5 else { throw IconProblem.unreadable }
            drawings = Dictionary(uniqueKeysWithValues: zip([0, 4, 5, 6, 7], look.images))
            guard let fitting, let limit = IconLoader.drawingSize(fitting.festive) else { throw IconProblem.unreadable }
            let factor = min(2, Double(min(384, limit)) / max(rest.width, rest.height))
            if factor != 1 {
                let big = try await dressed(2 * factor)
                large = Dictionary(uniqueKeysWithValues: zip([0, 4, 5, 6, 7], big.images))
            }
        }
        // Laid over each other once for every two drawings that follow each other, and used again further down.
        var ways: [[Int]: Alignment.Found] = [:]
        func between(_ a: Int, _ b: Int) -> Alignment.Found {
            if let known = ways[[a, b]] { return known }
            let found = drawings[a].flatMap { a in drawings[b].map { Alignment.between(a, $0) } } ?? Alignment.Found(way: .none, rest: 0, moved: 0)
            ways[[a, b]] = found
            return found
        }
        if let occasion = pose.flatMap(Pose.init), move != nil {
            // An arm that goes all the way up needs its time, however short the beats are. Where hardly anything moves, nobody has to wait.
            // Pasting and painting go with something that happens on the screen right then.
            // He follows a hand at once, so his arms and legs mustn't be long behind.
            let whole = occasion == .paste || occasion == .paint ? 0.16 : occasion == .held ? 0.24 : 0.3
            func time(_ a: Int, _ b: Int, _ usual: Double) -> Double { max(usual, between(a, b).isCalm ? 0.12 : whole) }
            var beats = line.beats
            let count = beats.count
            // With seven drawings the body moves along with the beats, so those stay as they are. So does the rhythm of a flight.
            if count != 7, count > 1, occasion != .held {
                for i in 1..<count where between(i, i + 1).rest >= 45 { (beats[i-1], beats[i]) = (max(beats[i-1], 0.16), max(beats[i], 0.16)) }
                if occasion.rounds != 1, between(count, 1).rest >= 45 { (beats[count-1], beats[0]) = (max(beats[count-1], 0.16), max(beats[0], 0.16)) }
            }
            var swing = Timeline.Swing(out: time(0, 1, 0.6 * min(0.3, beats[0])), back: time(count, 0, 0.6 * min(0.3, beats[count-1])), isFine: true)
            line = Timeline.move(beats, rounds: occasion.rounds, swing: swing)
            // A very large figure has to do with half as many.
            if frame.width * frame.height * Double(line.pictures.count) > Self.room * 4 {
                swing.isFine = false
                line = Timeline.move(beats, rounds: occasion.rounds, swing: swing)
            }
        }
        guard frame.width * frame.height * Double(line.pictures.count) <= Self.room * 4 else { throw IconProblem.tooLarge }
        let source = large.isEmpty ? drawings : large
        guard let sample = source[0] else { throw IconProblem.unreadable }
        let painter = try Between(width: sample.width, height: sample.height)
        var archive = Archive(frame: frame.applying(CGAffineTransform(scaleX: 0.5, y: 0.5)).offsetBy(dx: offset.x, dy: offset.y), stance: own, timeline: line, png: [:])
        for key in line.pictures where archive.png[key] == nil {
            guard let a = source[key.from], let b = source[key.to], let original = drawings[key.from] else { throw IconProblem.unreadable }
            if key.sixteenth == 0 { archive.png[key] = try Self.png(original); continue }
            let pair = line.pictures.filter { $0.from == key.from && $0.to == key.to }.sorted { $0.sixteenth < $1.sixteenth }
            let alignment = line.swing == nil ? .none : between(key.from, key.to).way
            var images: [CGImage] = []
            if alignment == .none { images = try await painter.pictures(a, b, pair.map(\.sixteenth)) } else {
                let size = CGSize(width: a.width, height: a.height)
                for one in pair {
                    let part = Double(one.sixteenth) / 16
                    guard let left = Alignment.moved(a, alignment.transform(part, size)), let right = Alignment.moved(b, alignment.inverse(part, size)) else { throw IconProblem.unreadable }
                    images += try await painter.pictures(left, right, [one.sixteenth])
                }
            }
            for (key, image) in zip(pair, images) {
                archive.png[key] = try Self.png(large.isEmpty ? image : Self.draw(image, in: CGRect(origin: .zero, size: frame.size), on: frame.size))
            }
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try Self.write(encoder.encode(archive), to: file)
    }
}
