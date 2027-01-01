import AppKit
import CoreImage.CIFilterBuiltins
import ImageIO
import QuartzCore
import Vision

/// A picture or animation, decoded and sized for the screen.
public struct IconFrames: Sendable {
    /// At least one, all the same size.
    public let images: [CGImage]
    /// Seconds, one per image. 0 for a picture that isn't an animation.
    public let durations: [Double]
    /// Pixels per point.
    public let scale: CGFloat

    /// A long hold between breaths needn’t raise the rate of the whole loop.
    var preferredRate: Float?

    public var isAnimated: Bool { images.count > 1 }
    /// Seconds for one round.
    public var length: Double { durations.reduce(0, +) }
    /// The same, only faster if it takes longer than this.
    func hurried(within seconds: Double) -> IconFrames {
        length > seconds && seconds > 0 ? IconFrames(images: images, durations: durations.map { $0 * seconds / length }, scale: scale) : self
    }
    /// Pixels divided by scale.
    public var pointSize: CGSize {
        guard let first = images.first else { return .zero }
        return CGSize(width: CGFloat(first.width) / scale, height: CGFloat(first.height) / scale)
    }

    /// Discrete keyframes that loop forever, with a frame-rate cap that suits the slowest smooth playback. nil for a still.
    public func animation() -> CAKeyframeAnimation? {
        guard isAnimated, length > 0 else { return nil }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = images
        animation.calculationMode = .discrete
        // Discrete keyframes need one time more than there are images: when the last one ends.
        var ends = 0.0
        animation.keyTimes = [0] + durations.dropLast().map { ends += $0; return NSNumber(value: ends / length) } + [1]
        animation.duration = length
        animation.repeatCount = .infinity
        // Otherwise it is gone after the layer has been off the screen for a moment.
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: frameRate / 2, maximum: frameRate, preferred: frameRate)
        return animation
    }

    /// The slowest rate that shows every image on time. 60 and 120 Hz screens can both keep all of these evenly.
    var frameRate: Float {
        if let preferredRate { return preferredRate }
        let even = [10.0, 12, 15, 20, 30].first { rate in
            durations.allSatisfy { let ticks = $0 * rate; return ticks > 0.9 && abs(ticks - ticks.rounded()) < 0.02 }
        }
        // Uneven delays need ticks to spare, or some images would stay twice as long as others.
        return Float(even ?? ((durations.min() ?? 0) < 0.055 ? 60 : 30))
    }
}

public enum IconBackground: String, CaseIterable, Sendable { case keep, remove, circle }

public enum IconProblem: Error, Sendable {
    /// Not a picture, damaged, cut short, or completely see-through.
    case unreadable
    case tooLarge

    public var message: String {
        switch self {
        case .unreadable: "This file isn’t a picture that can be shown, or it is damaged"
        case .tooLarge: "This picture is too large. Try up to \(IconLoader.maxFileBytes / 1_048_576) MB, \(IconLoader.maxPixels / 1_000_000) megapixels and \(IconLoader.maxSourceFrames) frames."
        }
    }
}

public enum IconLoader {
    /// The next size or move makes the current decode obsolete, even off the main actor.
    static func decode<T: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () async -> T) async -> T {
        let job = Task.detached(priority: priority, operation: work)
        return await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
    }

    /// The first frame, small. Much cheaper than reading the whole animation.
    static func thumbnail(_ url: URL, side: Int) -> CGImage? {
        guard let picture = try? read(url) else { return nil }
        return try? thumbnail(picture, side: side)
    }

    static func thumbnail(_ picture: Picture, side: Int) throws -> CGImage {
        let limit = min(max(1, side), Int(maxSide))
        guard let source = picture.source else { return try Reel.draw(picture.data, longest: limit) }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: limit,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw IconProblem.unreadable }
        return image
    }

    static let maxFileBytes = 60 * 1024 * 1024
    /// Enough for a 100 megapixel camera.
    static let maxPixels = 110_000_000
    /// All frames of an animation together: 30 seconds of full HD at 25 frames a second. Takes a few seconds to read.
    static let maxAnimationPixels = 1_600_000_000
    static let maxSourceFrames = 3_000
    static let maxFrames = 90
    /// A drawing rig makes up to 28 of them, some 33 ms long.
    static let maxDrawings = 32
    static let maxDecodedBytes = 16 * 1024 * 1024
    static let maxSide = 2048.0
    static let stillDetail = 1024

    /// Longest side becomes `size` points. Safe to call off the main thread: SVG and PDF go through `NSImage`, which any one
    /// thread may create and draw, and it never leaves this function. `cartoon` gives the picture a hand-drawn finish.
    public static func load(_ url: URL, size: CGFloat, scale: CGFloat, background: IconBackground, cartoon: Bool = false) throws -> IconFrames {
        try load(url, size: size, scale: scale, background: background, cartoon: cartoon, upscaling: true)
    }

    static func load(_ url: URL, size: CGFloat, scale: CGFloat, background: IconBackground, cartoon: Bool, upscaling: Bool) throws -> IconFrames {
        let longest = Double(size * scale), side = longest.isFinite ? Int(min(max(longest.rounded(), 1), maxSide)) : 1
        // Everything but the result is gone when this returns, even on threads that don't clean up after themselves.
        let (images, durations, density) = try autoreleasepool { try frames(of: read(url), side: side, background: background, cartoon: cartoon, keepPoses: Resting.applies(to: url), upscaling: upscaling) }
        return IconFrames(images: images, durations: durations, scale: (scale.isFinite && scale > 0 ? scale : 1) * density)
    }

    private static func frames(of file: Picture, side limit: Int, background: IconBackground, cartoon: Bool, keepPoses: Bool, upscaling: Bool) throws -> ([CGImage], [Double], CGFloat) {
        let reel = try Reel(file, side: limit)
        let survey = try Survey(of: reel, removing: background == .remove, keepPoses: keepPoses)
        guard !survey.box.isEmpty else { throw IconProblem.unreadable }

        let requested = upscaling ? limit : min(limit, max(survey.box.width, survey.box.height))
        func stamp(at side: Int) -> Stamp {
            Stamp(survey.box, side: side, circle: background == .circle, rim: cartoon && background != .circle && survey.isCutOut ? Cartoon.rim(at: side) : 0, space: reel.space)
        }
        var side = requested
        // Short sequences have a script. Keep every beat and the same size in points,
        // reducing only the pixel density when even the padded rows would be too large.
        if survey.shots.count <= maxDrawings, stamp(at: requested).bytes * survey.shots.count > maxDecodedBytes {
            let budget = maxDecodedBytes / max(1, survey.shots.count)
            var low = 1, high = requested
            while low < high {
                let candidate = (low + high + 1) / 2
                if stamp(at: candidate).bytes <= budget { low = candidate } else { high = candidate - 1 }
            }
            side = low
        }
        let artist = cartoon ? Cartoon(space: reel.space, side: side) : nil
        let stamp = stamp(at: side)
        let shots = thin(survey.shots, to: min(maxFrames, max(1, maxDecodedBytes / stamp.bytes)))
        var images: [CGImage] = [], durations: [Double] = []
        var last: Data?
        for shot in shots {
            try Task.checkCancellation()
            try autoreleasepool {
                let part = try stamp.cut(reel.picture(shot))
                let image = try stamp.press(artist?.finish(part, stamp) ?? part)
                // Small changes can vanish when the picture shrinks.
                let bytes = image.dataProvider?.data as Data?
                if !keepPoses, !images.isEmpty, let last, last == bytes { durations[durations.count - 1] += shot.duration; return }
                last = bytes
                images.append(image)
                durations.append(shot.duration)
            }
        }
        return (images, durations, CGFloat(side) / CGFloat(requested))
    }

    /// Keep the bytes we checked. A link may vanish or be redirected between checking and copying.
    struct Picture {
        let data: Data
        let source: CGImageSource?
        let delays: [Double]
    }

    static func bytes(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw IconProblem.unreadable }
        // Opening a pipe must not wait for a writer. Check the open file and bound the read even if it grows.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw IconProblem.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw IconProblem.unreadable }
        guard info.st_size <= limit else { throw IconProblem.tooLarge }
        guard let data = try? handle.read(upToCount: Int(info.st_size) + 1) else { throw IconProblem.unreadable }
        guard data.count == info.st_size else { throw IconProblem.tooLarge }
        return data
    }

    static func read(_ url: URL) throws -> Picture {
        try Task.checkCancellation()
        let data = try bytes(url.resolvingSymlinksInPath(), limit: maxFileBytes)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, options), let type = CGImageSourceGetType(source) as String?, type != "com.adobe.pdf" {
            try FileCheck.check(data, type: type)
            return try Picture(data: data, source: source, delays: Reel.delays(source))
        }
        // Vector pictures are rasterised at the requested size.
        return Picture(data: data, source: nil, delays: [0])
    }

    /// Drops frames evenly. Each one that stays takes over the time of its dropped neighbours, so the length is unchanged.
    static func thin(_ shots: [IconShot], to limit: Int) -> [IconShot] {
        guard shots.count > limit else { return shots }
        return (0..<limit).compactMap { group in
            let members = shots[(group * shots.count / limit)..<((group + 1) * shots.count / limit)]
            // The one that was on screen longest is the one people would miss.
            var kept = members.max { $0.duration < $1.duration }
            kept?.duration = members.reduce(0) { $0 + $1.duration }
            return kept
        }
    }

    /// Check before repeated pictures are joined and long animations are thinned out.
    static func drawingSize(_ url: URL) -> Int? {
        guard let file = try? read(url), let source = file.source, CGImageSourceGetCount(source) <= maxDrawings,
              file.delays.count == 1 || file.delays.allSatisfy({ Float($0) >= 0.03 }),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    // MARK: Accent

    static func swatch(_ image: CGImage) -> [UInt32] {
        guard let small = Bitmap(width: 96, height: 96, space: Bitmap.sRGB) else { return [] }
        small.draw(image)
        // A single dropped picture can still have a flat backdrop. Leave a solid swatch alone.
        if !small.isCutOut, let backdrop = small.backdrop(), small.edgeShare(of: backdrop) == 1, small.clear(backdrop) == 0 {
            small.draw(image)
        }
        return small.copy()
    }

    /// A lively colour taken from the picture, for buttons and highlights: one version for light backgrounds, one for dark.
    /// nil when the picture is grey.
    public static func accent(of frames: IconFrames) -> (light: CGColor, dark: CGColor)? {
        let bins = 24
        var votes = [Double](repeating: 0, count: bins)
        var colours: [(tint: Oklab, weight: Double)] = []
        var seen = 0.0, coloured = 0.0
        // The first image alone may be blank, or not show the subject yet.
        for index in Set((0..<6).map { $0 * frames.images.count / 6 }) {
            guard frames.images.indices.contains(index), let small = Bitmap(width: 48, height: 48, space: Bitmap.sRGB) else { continue }
            small.draw(frames.images[index])
            for pixel in small.copy() where pixel >> 24 > 127 {
                let tint = Oklab(pixel)
                seen += 1
                guard tint.chroma > 0.045, tint.lightness > 0.2 else { continue }
                coloured += 1
                let weight = tint.chroma * tint.chroma
                votes[Int(tint.hue / (2 * .pi) * Double(bins)) % bins] += weight
                colours.append((tint, weight))
            }
        }
        guard coloured > seen * 0.03 else { return nil }
        // Neighbours count too, or a hue that sits between two bins would lose to a weaker one.
        let smooth = votes.indices.map { votes[$0] * 2 + votes[($0 + 1) % bins] + votes[($0 + bins - 1) % bins] }
        guard let best = smooth.indices.max(by: { smooth[$0] < smooth[$1] }) else { return nil }
        let centre = (Double(best) + 0.5) / Double(bins) * 2 * .pi
        let close = colours.filter { cos($0.tint.hue - centre) > cos(0.4) }
        let total = close.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        let a = close.reduce(0) { $0 + $1.tint.a * $1.weight } / total, b = close.reduce(0) { $0 + $1.tint.b * $1.weight } / total
        // Dull colours are lifted a little and neon ones calmed, so buttons always look like buttons.
        let tint = Oklab(lightness: 0.6, hue: atan2(b, a), chroma: min(max(hypot(a, b), 0.11), 0.19))
        return (tint.readable(onDark: false), tint.readable(onDark: true))
    }
}

/// One frame that will be shown.
struct IconShot {
    var index: Int
    var duration: Double
    /// The background that still has to be cleared.
    fileprivate var backdrop: Backdrop?

    init(index: Int, duration: Double) { (self.index, self.duration) = (index, duration) }
}

// MARK: Reading frames

/// An opened file that hands out its frames.
///
/// Animations store only what changed since the frame before. Reading forwards is cheap, going back means starting over.
private final class Reel {
    /// Seconds each frame stays on screen. A single 0 for a still.
    let delays: [Double]
    let space: CGColorSpace
    private let width: Int, height: Int
    private let decode: (Int) -> CGImage?
    /// Every frame is looked at, but only some will be shown. Those are needed twice, and some formats take 10 ms to decode one.
    private let wanted: Set<Int>
    private var kept: [Int: CGImage] = [:]
    private var keptBytes = 0
    private static let maxKeptBytes = 64 * 1024 * 1024

    init(_ file: IconLoader.Picture, side: Int) throws {
        let data = file.data
        delays = file.delays
        if let source = file.source {
            // More detail than the screen will show, to leave room for trimmed margins and clean cut-outs.
            let detail = delays.count > 1 ? max(2 * side, 384) : max(side, IconLoader.stillDetail)
            let only = delays.count > 1 ? nil : CGImageSourceGetPrimaryImageIndex(source)
            let how = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: detail,
            ] as CFDictionary
            decode = { CGImageSourceCreateThumbnailAtIndex(source, only ?? $0, how) }
        } else {
            let image = try Self.draw(data, longest: max(side, IconLoader.stillDetail))
            decode = { _ in image }
        }
        guard let first = decode(0) else { throw IconProblem.unreadable }
        let all = delays.enumerated().map { IconShot(index: $0, duration: $1) }
        wanted = Set(IconLoader.thin(all, to: IconLoader.maxFrames).map(\.index))
        (width, height) = (first.width, first.height)
        space = first.colorSpace?.isWideGamutRGB == true ? Bitmap.p3 : Bitmap.sRGB
        keep(first, 0)
    }

    /// Reads the delays, and checks the dimensions on the way. Nothing is decoded for that.
    static func delays(_ source: CGImageSource) throws -> [Double] {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw IconProblem.unreadable }
        guard count <= IconLoader.maxSourceFrames else { throw IconProblem.tooLarge }
        var delays: [Double?] = [], largest = (width: 0, height: 0)
        for index in 0..<count {
            try Task.checkCancellation()
            guard let about = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
                  let width = about[kCGImagePropertyPixelWidth as String] as? Int, let height = about[kCGImagePropertyPixelHeight as String] as? Int,
                  width > 0, height > 0 else { throw IconProblem.unreadable }
            largest = (max(largest.width, width), max(largest.height, height))
            delays.append(delay(about))
        }
        // Without delays, several pictures are the pages of a document or the sizes of one icon.
        let isAnimation = count > 1 && delays.contains { $0 != nil }
        try FileCheck.checkSize(largest.width, largest.height, frames: isAnimation ? count : 1)
        return isAnimation ? delays.map { $0 ?? 0.1 } : [count == 1 ? delays[0] ?? 0 : 0]
    }

    /// Every animated format has its own dictionary, with the same names inside.
    private static func delay(_ about: [String: Any]) -> Double? {
        for case let format as [String: Any] in about.values {
            guard let delay = (format["UnclampedDelayTime"] ?? format["DelayTime"]) as? Double else { continue }
            // Browsers slow down anything up to 10 ms, because old GIFs asked for speeds no computer could reach then.
            // GIF has nothing between that and 20 ms, but other formats do: 60 frames a second is 17 ms and plays as it should.
            return delay > 0.0105 && delay.isFinite ? delay : 0.1
        }
        return nil
    }

    static func draw(_ data: Data, longest: Int) throws -> CGImage {
        // A PDF that was cut short lacks its end mark. NSImage would show what is there.
        guard !data.starts(with: Data("%PDF".utf8)) || data.suffix(1024).range(of: Data("%%EOF".utf8)) != nil,
              let drawing = NSImage(data: data), drawing.isValid else { throw IconProblem.unreadable }
        let size = drawing.size, most = max(size.width, size.height)
        guard size.width > 0, size.height > 0, most.isFinite else { throw IconProblem.unreadable }
        let width = max(1, Int(size.width / most * CGFloat(longest))), height = max(1, Int(size.height / most * CGFloat(longest)))
        guard let bitmap = Bitmap(width: width, height: height, space: Bitmap.sRGB) else { throw IconProblem.unreadable }
        bitmap.draw(drawing)
        try Task.checkCancellation()
        guard let image = bitmap.image() else { throw IconProblem.unreadable }
        return image
    }

    func picture(at index: Int) throws -> CGImage {
        if let known = kept[index] { return known }
        guard let image = decode(index) else { throw IconProblem.unreadable }
        if wanted.contains(index) { keep(image, index) }
        return image
    }

    /// Back to what is in the file.
    func forget() { (kept, keptBytes) = ([:], 0) }

    private func keep(_ image: CGImage, _ index: Int) {
        let bytes = image.bytesPerRow * image.height
        guard keptBytes + bytes <= Self.maxKeptBytes else { return }
        kept[index] = image
        keptBytes += bytes
    }

    /// Uses this from now on instead of what is in the file. False if there is no room for it.
    @discardableResult
    func replace(_ index: Int, with image: CGImage) -> Bool {
        if let old = kept.removeValue(forKey: index) { keptBytes -= old.bytesPerRow * old.height }
        keep(image, index)
        return kept[index] != nil
    }

    /// The frame with its background cleared, if it has one that should go.
    func picture(_ shot: IconShot) throws -> CGImage {
        guard let backdrop = shot.backdrop else { return try picture(at: shot.index) }
        let bitmap = try bitmap()
        bitmap.draw(try picture(at: shot.index))
        bitmap.clear(backdrop)
        guard let image = bitmap.image() else { throw IconProblem.unreadable }
        return image
    }

    /// Blank, and large enough for any frame.
    func bitmap() throws -> Bitmap {
        guard let bitmap = Bitmap(width: width, height: height, space: space) else { throw IconProblem.unreadable }
        return bitmap
    }
}

/// One look at every frame, before any of them is made ready for the screen.
private struct Survey {
    /// In a resting sheet even identical pictures have places in the script.
    let shots: [IconShot]
    /// What is visible in at least one frame. The same for all of them, so the icon doesn't jitter.
    let box: Box
    /// The subject stands alone, without a background.
    let isCutOut: Bool

    init(of reel: Reel, removing: Bool, keepPoses: Bool) throws {
        let now = try reel.bitmap(), before = try reel.bitmap()
        var shots: [IconShot] = [], whole = Box.empty(now)
        for (index, delay) in reel.delays.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                now.draw(try reel.picture(at: index))
                if !keepPoses, index > 0, now.isSame(as: before) { shots[shots.count - 1].duration += delay; return }
                before.copy(now)
                now.stretch(&whole)
                var shot = IconShot(index: index, duration: delay)
                if removing { shot.backdrop = now.backdrop() }
                shots.append(shot)
            }
        }
        let wasCutOut = before.isCutOut
        if removing, let (cleared, box) = try Self.clear(shots, reel, now) {
            (self.shots, self.box, isCutOut) = (cleared, box, true)
        } else if removing, !wasCutOut, reel.delays.count == 1, before.keepSubject(), let image = before.image() {
            // Photos have no flat background, so Vision looks for the subject. Only in stills: masks found one by one would flicker.
            var box = Box.empty(before)
            before.stretch(&box)
            reel.replace(0, with: image)
            (self.shots, self.box, isCutOut) = ([IconShot(index: 0, duration: 0)], box, true)
        } else {
            // A sheet has already lost its backdrop. The cartoon rim belongs on it even
            // when there is nothing left to remove.
            (self.shots, box, isCutOut) = (shots.map { IconShot(index: $0.index, duration: $0.duration) }, whole, wasCutOut)
        }
    }

    /// Clears the background of every frame, and tells what is visible then. nil when it isn't flat, or when nothing would be left.
    private static func clear(_ all: [IconShot], _ reel: Reel, _ bitmap: Bitmap) throws -> (shots: [IconShot], box: Box)? {
        var shots = IconLoader.thin(all, to: IconLoader.maxFrames), box = Box.empty(bitmap), left = 0
        let found = shots.compactMap(\.backdrop)
        // Most frames must have one. The usual one is the one that most of these agree on.
        guard found.count * 2 > shots.count, let usual = found.map({ one in (one, found.count { one.isLike($0) }) }).max(by: { $0.1 < $1.1 })?.0 else { return nil }
        for i in shots.indices {
            try Task.checkCancellation()
            try autoreleasepool {
                bitmap.draw(try reel.picture(at: shots[i].index))
                // A subject can fill most of the edge for a moment. While some of the usual background is left, it is still that.
                let backdrop = shots[i].backdrop.flatMap { bitmap.edgeShare(of: usual) > 0.1 ? nil : $0 } ?? usual
                left = max(left, bitmap.clear(backdrop))
                bitmap.stretch(&box)
                shots[i].backdrop = backdrop
                if let image = bitmap.image(), reel.replace(shots[i].index, with: image) { shots[i].backdrop = nil }
            }
        }
        guard left * 500 > bitmap.pixels.count, !box.isEmpty else {
            reel.forget()
            return nil
        }
        return (shots, box)
    }
}

/// Cuts the visible part out of a frame and brings it to the size it will have on screen.
private struct Stamp {
    let box: Box, width: Int, height: Int, circle: Bool, space: CGColorSpace
    /// Room left on every side for an outline around the picture.
    let rim: Double
    /// Rows start at multiples of 64 bytes, as the graphics hardware likes it.
    private var rowBytes: Int { (width * 4 + 63) / 64 * 64 }
    var bytes: Int { rowBytes * height }

    init(_ box: Box, side: Int, circle: Bool, rim: Double, space: CGColorSpace) {
        self.box = circle ? box.square : box
        // The smallest icons have no room for more.
        let rim = min(rim, Double(side) / 8)
        let scale = (Double(side) - 2 * rim) / Double(max(self.box.width, self.box.height, 1))
        width = max(1, Int((Double(self.box.width) * scale + 2 * rim).rounded()))
        height = max(1, Int((Double(self.box.height) * scale + 2 * rim).rounded()))
        (self.circle, self.rim, self.space) = (circle, rim, space)
    }

    func cut(_ image: CGImage) throws -> CGImage {
        guard let part = image.cropping(to: box.rect(in: image)) else { throw IconProblem.unreadable }
        return part
    }

    func press(_ part: CGImage) throws -> CGImage {
        // The layout the window server uses itself, so nothing has to be converted when it is shown.
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes, space: space, bitmapInfo: Bitmap.layout) else {
            throw IconProblem.unreadable
        }
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        if circle { context.addEllipse(in: area); context.clip() }
        context.interpolationQuality = .high
        context.draw(part, in: area)
        guard let result = context.makeImage() else { throw IconProblem.unreadable }
        return result
    }
}

// MARK: Pixels

/// Half-open, from the top left.
private struct Box {
    var left: Int, top: Int, right: Int, bottom: Int
    /// The picture it was measured in.
    let inside: (width: Int, height: Int)

    static func empty(_ bitmap: Bitmap) -> Box {
        Box(left: bitmap.width, top: bitmap.height, right: 0, bottom: 0, inside: (bitmap.width, bitmap.height))
    }

    var isEmpty: Bool { left >= right || top >= bottom }
    var width: Int { right - left }
    var height: Int { bottom - top }

    /// The largest square around the same centre.
    var square: Box {
        let side = min(width, height)
        var box = self
        box.left += (width - side) / 2
        box.top += (height - side) / 2
        (box.right, box.bottom) = (box.left + side, box.top + side)
        return box
    }

    /// Frames of one file can differ in size, so this is relative to the frame at hand.
    func rect(in image: CGImage) -> CGRect {
        let x = CGFloat(image.width) / CGFloat(inside.width), y = CGFloat(image.height) / CGFloat(inside.height)
        return CGRect(x: CGFloat(left) * x, y: CGFloat(top) * y, width: CGFloat(width) * x, height: CGFloat(height) * y)
    }
}

/// A colour, 0 to 255 each.
private struct Shade {
    var r: Int, g: Int, b: Int

    init(r: Int, g: Int, b: Int) { (self.r, self.g, self.b) = (r, g, b) }
    init(_ pixel: UInt32) { self.init(r: Int(pixel >> 16 & 255), g: Int(pixel >> 8 & 255), b: Int(pixel & 255)) }

    static func - (a: Shade, b: Shade) -> Shade { Shade(r: a.r - b.r, g: a.g - b.g, b: a.b - b.b) }
    /// Dot product.
    static func * (a: Shade, b: Shade) -> Int { a.r * b.r + a.g * b.g + a.b * b.b }
    var largest: Int { max(abs(r), abs(g), abs(b)) }

    static func average(_ colours: [Shade]) -> Shade? {
        guard !colours.isEmpty else { return nil }
        let sum = colours.reduce(into: Shade(r: 0, g: 0, b: 0)) { $0.r += $1.r; $0.g += $1.g; $0.b += $1.b }
        return Shade(r: sum.r / colours.count, g: sum.g / colours.count, b: sum.b / colours.count)
    }
}

/// The colour behind the subject.
private struct Backdrop {
    var shade: Shade
    /// How far a channel may stray from it and still be background.
    var tolerance: Int

    func covers(_ colour: Shade) -> Bool { (colour - shade).largest <= tolerance }
    func isLike(_ other: Backdrop) -> Bool { (other.shade - shade).largest <= 24 }
}

/// A picture in memory whose pixels can be looked at and changed. Each is 0xAARRGGBB, with the colour already multiplied by alpha.
private final class Bitmap {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3) ?? sRGB
    static let layout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    let width: Int, height: Int
    let pixels: UnsafeMutableBufferPointer<UInt32>
    private let context: CGContext
    private var area: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    init?(width: Int, height: Int, space: CGColorSpace) {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: Self.layout),
              let memory = context.data else { return nil }
        (self.width, self.height, self.context) = (width, height, context)
        pixels = UnsafeMutableBufferPointer(start: memory.assumingMemoryBound(to: UInt32.self), count: width * height)
        context.interpolationQuality = .high
    }

    /// Replaces everything.
    func draw(_ image: CGImage) {
        context.setBlendMode(.copy)
        context.draw(image, in: area)
    }

    func draw(_ drawing: NSImage) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        drawing.cacheMode = .never
        drawing.draw(in: area, from: .zero, operation: .sourceOver, fraction: 1)
    }

    func image() -> CGImage? { context.makeImage() }
    /// The pixels on their own. `pixels` is only valid for as long as the bitmap exists.
    func copy() -> [UInt32] { Array(pixels) }
    func copy(_ other: Bitmap) { memcpy(pixels.baseAddress, other.pixels.baseAddress, pixels.count * 4) }
    func isSame(as other: Bitmap) -> Bool { memcmp(pixels.baseAddress, other.pixels.baseAddress, pixels.count * 4) == 0 }

    /// Grows `box` until it holds everything visible. Only looks outside of it, so after the first frame this costs next to nothing.
    func stretch(_ box: inout Box) {
        // Compression leaves specks nobody can see in areas that should be fully transparent.
        func isSeen(_ x: Int, _ y: Int) -> Bool { pixels[y * width + x] >> 24 > 4 }
        func row(_ y: Int) -> Bool { (0..<width).contains { isSeen($0, y) } }
        if let top = (0..<box.top).first(where: row) { box.top = top }
        if let bottom = (max(box.bottom, box.top)..<height).last(where: row) { box.bottom = bottom + 1 }
        func column(_ x: Int) -> Bool { (box.top..<max(box.top, box.bottom)).contains { isSeen(x, $0) } }
        if let left = (0..<box.left).first(where: column) { box.left = left }
        if let right = (max(box.right, box.left)..<max(box.right, width)).last(where: column) { box.right = right + 1 }
    }

    // MARK: Background

    /// The most compression changes a channel right next to the subject.
    private static let noise = 48

    private var edge: [Int] {
        let top = Array(0..<width), sides = (0..<height).flatMap { [$0 * width, $0 * width + width - 1] }
        return top + sides + top.map { $0 + (height - 1) * width }
    }

    /// The colour most of the edge has. nil when no colour covers half of it, or only roughly, as in most photos.
    func backdrop() -> Backdrop? {
        let edge = edge, solid = edge.map { pixels[$0] }.filter { $0 >> 24 > 250 }.map(Shade.init)
        func bin(_ c: Shade) -> Int { c.r / 16 * 256 + c.g / 16 * 16 + c.b / 16 }
        var counts = [Int](repeating: 0, count: 4096)
        for colour in solid { counts[bin(colour)] += 1 }
        guard let top = counts.indices.max(by: { counts[$0] < counts[$1] }), let rough = Shade.average(solid.filter { bin($0) == top }) else { return nil }
        // Noise and shading spread one colour over several bins, so look again at everything around the middle.
        let near = solid.filter { ($0 - rough).largest <= 40 }
        guard near.count * 2 >= edge.count, let shade = Shade.average(near) else { return nil }
        // Real flat backgrounds stray by 4 or less, even in noisy files. Blurry leaves and lawns by 10 to 20.
        let strays = near.map { ($0 - shade).largest }.sorted()
        guard strays[strays.count / 2] <= 9 else { return nil }
        // A clean background needs little tolerance, which spares a subject of nearly the same colour. A shaded or dithered one needs more.
        return Backdrop(shade: shade, tolerance: min(max(strays[strays.count * 4 / 5] * 3 / 2 + 8, 16), 40))
    }

    /// Most of the edge is see-through, so there is no background left to remove.
    var isCutOut: Bool {
        let edge = edge
        return edge.count { pixels[$0] >> 24 <= 4 } * 2 > edge.count
    }

    /// How much of the edge looks like `backdrop`, from 0 to 1.
    func edgeShare(of backdrop: Backdrop) -> Double {
        let edge = edge
        return Double(edge.count { pixels[$0] >> 24 > 250 && backdrop.covers(Shade(pixels[$0])) }) / Double(edge.count)
    }

    /// Clears everything but what Vision takes for the subject of a photo. Returns false and changes nothing when it finds none.
    func keepSubject() -> Bool {
        guard let image = image() else { return false }
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let mask = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler),
              CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent32Float,
              CVPixelBufferGetWidth(mask) == width, CVPixelBufferGetHeight(mask) == height,
              CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let memory = CVPixelBufferGetBaseAddress(mask) else { return false }
        let rows = (0..<height).map { (memory + $0 * CVPixelBufferGetBytesPerRow(mask)).assumingMemoryBound(to: Float.self) }
        // A subject of a few pixels is a mistake, and nobody would find the icon again.
        let left = rows.reduce(0) { sum, row in sum + (0..<width).count { row[$0] > 0.5 } }
        guard left * 200 > pixels.count else { return false }
        for (y, row) in rows.enumerated() {
            for x in 0..<width {
                // Written so that a value that isn't a number counts as background.
                let pixel = pixels[y * width + x], share = row[x] > 0 ? min(row[x], 1) : 0
                func part(_ shift: UInt32) -> UInt32 { UInt32((Float(pixel >> shift & 255) * share).rounded()) << shift }
                pixels[y * width + x] = part(24) | part(16) | part(8) | part(0)
            }
        }
        return true
    }

    /// Clears what looks like `backdrop` and is connected to the edge. Returns how many pixels are left.
    @discardableResult
    func clear(_ backdrop: Backdrop) -> Int {
        let unknown: UInt8 = 0, gone: UInt8 = 1, rim: UInt8 = 2
        var state = [UInt8](repeating: unknown, count: pixels.count)
        var open: [Int] = [], ring: [Int] = []
        func visit(_ i: Int) {
            guard state[i] == unknown else { return }
            if isBackground(i, backdrop) { state[i] = gone; open.append(i) } else { state[i] = rim; ring.append(i) }
        }
        edge.forEach(visit)
        var cleared = 0
        while let i = open.popLast() {
            cleared += 1
            let x = i % width
            if x > 0 { visit(i - 1) }
            if x < width - 1 { visit(i + 1) }
            if i >= width { visit(i - width) }
            if i < pixels.count - width { visit(i + width) }
        }
        // From the outside in, for as long as pixels turn out to be mixed. One or two rings when sharp, more when blurry.
        var changes: [(Int, UInt32)] = []
        for _ in 0..<12 where !ring.isEmpty {
            var next: [Int] = []
            for i in ring {
                guard let pixel = unmix(i, backdrop.shade, isSubject: { state[$0] != gone }) else { continue }
                changes.append((i, pixel))
                around(i) { if state[$0] == unknown { state[$0] = rim; next.append($0) } }
            }
            ring = next
        }
        for (i, pixel) in changes { pixels[i] = pixel }
        for i in state.indices where state[i] == gone { pixels[i] = 0 }
        return pixels.count - cleared
    }

    private func isBackground(_ i: Int, _ backdrop: Backdrop) -> Bool {
        let alpha = pixels[i] >> 24
        guard alpha > 250 else { return alpha <= 4 }
        let colour = Shade(pixels[i])
        if backdrop.covers(colour) { return true }
        // Compression leaves odd pixels near the subject. They don't matter as long as the average around them is right.
        guard (colour - backdrop.shade).largest <= Self.noise else { return false }
        var nearby = [colour]
        around(i) { nearby.append(Shade(pixels[$0])) }
        return Shade.average(nearby).map(backdrop.covers) ?? false
    }

    private func around(_ i: Int, reach: Int = 1, _ body: (Int) -> Void) {
        let x = i % width, y = i / width
        for v in max(0, y - reach)...min(height - 1, y + reach) {
            for u in max(0, x - reach)...min(width - 1, x + reach) where u != x || v != y { body(v * width + u) }
        }
    }

    /// Where subject and background meet, a pixel is a mix of both. Works out how much of it is subject, and gives it the
    /// subject's colour with that much opacity. Without this, a pale line would remain around everything cut from a white background.
    /// nil when the pixel is no mix.
    private func unmix(_ i: Int, _ backdrop: Shade, isSubject: (Int) -> Bool) -> UInt32? {
        let own = Shade(pixels[i]) - backdrop
        guard pixels[i] >> 24 > 250 else { return nil }
        // Walk on in the direction this pixel differs from the background, until it differs no further: that is the subject's own
        // colour. Other directions lead into other parts of the subject. A pixel that hardly differs has no direction, just noise.
        let faint = own.largest <= Self.noise
        var subject = own, at = i
        for _ in 0..<(faint ? 3 : 12) {
            var next = at
            // Two pixels at a time, to get past the small steps in enlarged pictures.
            around(at, reach: 2) {
                let c = Shade(pixels[$0]) - backdrop, along = own * c, full = c * c
                if full > subject * subject, faint || (along > 0 && along * along * 10 > own * own * full * 7), isSubject($0) { subject = c; next = $0 }
            }
            if next == at { break }
            at = next
        }
        let opacity = max(Double(own * subject) / Double(max(subject * subject, 1)), 0)
        // Close to solid is solid: noise alone changes colours this much, and treating it as a mix would eat into the subject.
        guard opacity < 0.85 else { return nil }
        func part(_ change: Int, _ base: Int) -> UInt32 { UInt32((Double(change + base) * opacity).rounded()) }
        return UInt32((255 * opacity).rounded()) << 24 | part(subject.r, backdrop.r) << 16 | part(subject.g, backdrop.g) << 8 | part(subject.b, backdrop.b)
    }
}

// MARK: Cartoon

/// Gives a picture a hand-drawn finish: painted areas instead of texture, shading in soft steps, dark contours, and a light rim
/// around cut-outs, like a sticker. Nothing here depends on the picture, so every frame of an animation is treated the same.
private final class Cartoon {
    private let context: CIContext, space: CGColorSpace
    /// Everything is drawn this many times larger than the icon, so lines and edges are smooth once it is scaled down.
    private let zoom: Double
    /// The width of a thin line, in pixels of the icon. Grows with it, so a picture looks the same at every size.
    private let line: Double
    /// A dark line and a light one around it.
    static func rim(at side: Int) -> Double { max(Double(side) / 144, 0.85) * 3 }

    init(space: CGColorSpace, side: Int) {
        self.space = space
        // Beyond this size the graphics memory needed would get out of hand, and enlarged paint still looks like paint.
        zoom = min(3, 1200 / Double(side))
        line = Self.rim(at: side) / 3
        // Brightness steps and lines are judged the way eyes do, so the numbers must not be converted to linear light.
        context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false, .memoryTarget: 64])
    }

    /// Returns a picture `zoom` times the size of the icon, or nil if the graphics system fails.
    func finish(_ part: CGImage, _ stamp: Stamp) -> CGImage? {
        let w = line * zoom, inset = stamp.rim * zoom
        let canvas = CGRect(x: 0, y: 0, width: (Double(stamp.width) * zoom).rounded(), height: (Double(stamp.height) * zoom).rounded())
        let area = canvas.insetBy(dx: inset, dy: inset)
        let fit = CGAffineTransform(translationX: area.minX, y: area.minY).scaledBy(x: area.width / CGFloat(part.width), y: area.height / CGFloat(part.height))
        let picture = CIImage(cgImage: part).transformed(by: fit, highQualityDownsample: true).composited(over: CIImage(color: .clear)).cropped(to: canvas)
        // Continue the subject's colours past its edge, so the edge alone doesn't count as a contour.
        let around = picture.applyingGaussianBlur(sigma: 3 * w).unpremultiplyingAlpha().settingAlphaOne(in: canvas)
        let painted = picture.composited(over: around).cropped(to: canvas).painted(0.45 * w, reach: 0.8 * w).cropped(to: canvas).painted(0.5 * w, reach: 0.9 * w).cropped(to: canvas)

        let steps = CIFilter.colorCube()
        steps.inputImage = painted
        steps.cubeDimension = Float(Self.shades)
        steps.cubeData = Self.palette
        // Where a narrow blur is darker than a wide one lies the dark side of an edge. That is where a pen would go.
        // Looking at red, green and blue separately finds borders between colours of the same brightness too.
        let endless = painted.clampedToExtent()
        let darker = endless.applyingGaussianBlur(sigma: 1.05 * w).minus(endless.applyingGaussianBlur(sigma: 0.42 * w))
        let contours = darker.applyingFilter("CIMaximumComponent").asOpacity(gain: 60, from: 0.507)
        guard let colours = steps.outputImage else { return nil }
        var result = CIImage(color: Self.ink).masked(by: contours.cropped(to: canvas)).composited(over: colours).masked(by: picture)
        if inset > 0 {
            // Ragged edges are rounded off first, or the rim would show every bump twice as large.
            let body = picture.applyingGaussianBlur(sigma: 0.7 * w).asOpacity(gain: 3, from: 1.0 / 3, alpha: true).cropped(to: canvas)
            for (width, colour) in [(inset / 3, Self.ink), (inset, Self.paper)] { result = result.composited(over: CIImage(color: colour).masked(by: body.grown(by: width).cropped(to: canvas))) }
        }
        return context.createCGImage(result, from: canvas, format: .BGRA8, colorSpace: space)
    }

    private static let ink = CIColor(red: 0.09, green: 0.06, blue: 0.16), paper = CIColor(red: 1, green: 0.98, blue: 0.95)
    private static let shades = 32

    /// What every colour turns into: a little richer, and its lightness pulled towards one of six steps.
    private static let palette: Data = {
        var values: [Float] = []
        let levels = (0..<shades).map { UInt32($0 * 255 / (shades - 1)) }
        for b in levels { for g in levels { for r in levels {
            var colour = Oklab(255 << 24 | r << 16 | g << 8 | b)
            let place = colour.lightness * 5, below = place.rounded(.down), way = min(max((place - below - 0.5) / 0.5 + 0.5, 0), 1)
            let step = (below + way * way * (3 - 2 * way)) / 5
            colour.lightness += (step - colour.lightness) * 0.6
            colour.a *= 1.2
            colour.b *= 1.2
            let c = colour.coded
            values += [Float(c.r), Float(c.g), Float(c.b), 1]
        } } }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }()
}

private extension CIImage {
    /// Turns texture into areas with clear borders, as if painted: every point takes the average of the most even patch next to it.
    func painted(_ sigma: Double, reach: Double) -> CIImage {
        let level = grey.clampedToExtent().applyingGaussianBlur(sigma: sigma)
        let squares = grey.times(grey).clampedToExtent().applyingGaussianBlur(sigma: sigma)
        let average = clampedToExtent().applyingGaussianBlur(sigma: sigma), unrest = squares.minus(level.times(level))
        var best = average, least = unrest
        for direction in 0..<8 {
            let angle = Double(direction) * .pi / 4, step = CGAffineTransform(translationX: cos(angle) * reach, y: sin(angle) * reach)
            let next = average.transformed(by: step), itsUnrest = unrest.transformed(by: step)
            let calmer = least.minus(itsUnrest).scaled(gain: 160, from: 0.497)
            (best, least) = (next.blended(over: best, by: calmer), itsUnrest.blended(over: least, by: calmer))
        }
        return best
    }

    var grey: CIImage {
        let filter = CIFilter.colorMatrix(), weights = CIVector(x: 0.35, y: 0.5, z: 0.15, w: 0)
        filter.inputImage = self
        (filter.rVector, filter.gVector, filter.bVector) = (weights, weights, weights)
        return filter.outputImage ?? self
    }

    func times(_ other: CIImage) -> CIImage { applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: other]) }

    /// Half the difference, around a middle grey, because negative numbers get lost on the way.
    func minus(_ other: CIImage) -> CIImage {
        let filter = CIFilter.mix()
        (filter.inputImage, filter.backgroundImage, filter.amount) = (other.applyingFilter("CIColorInvert"), self, 0.5)
        return filter.outputImage ?? self
    }

    /// `from` becomes 0, and everything above rises `gain` times as fast, up to 1.
    func scaled(gain: Double, from: Double) -> CIImage {
        let filter = CIFilter.colorMatrix(), bias = -from * gain
        filter.inputImage = self
        (filter.rVector, filter.gVector, filter.bVector) = (CIVector(x: gain, y: 0, z: 0, w: 0), CIVector(x: 0, y: gain, z: 0, w: 0), CIVector(x: 0, y: 0, z: gain, w: 0))
        filter.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
        return (filter.outputImage ?? self).applyingFilter("CIColorClamp")
    }

    /// The same, but the result becomes the opacity of an otherwise black picture. Starts from the red channel, or from `alpha`.
    func asOpacity(gain: Double, from: Double, alpha: Bool = false) -> CIImage {
        let filter = CIFilter.colorMatrix(), none = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.inputImage = self
        (filter.rVector, filter.gVector, filter.bVector) = (none, none, none)
        filter.aVector = CIVector(x: alpha ? 0 : gain, y: 0, z: 0, w: alpha ? gain : 0)
        filter.biasVector = CIVector(x: 0, y: 0, z: 0, w: -from * gain)
        return (filter.outputImage ?? self).applyingFilter("CIColorClamp")
    }

    func masked(by mask: CIImage) -> CIImage { applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask]) }

    func blended(over other: CIImage, by mask: CIImage) -> CIImage {
        let filter = CIFilter.blendWithMask()
        (filter.inputImage, filter.backgroundImage, filter.maskImage) = (self, other, mask)
        return filter.outputImage ?? other
    }

    func grown(by radius: Double) -> CIImage { applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius]) }
}

// MARK: Colour

/// A colour described the way eyes work: changing the lightness leaves the hue alone.
struct Oklab {
    var lightness: Double, a: Double, b: Double
    var chroma: Double { hypot(a, b) }
    /// 0 to 2π.
    var hue: Double { let angle = atan2(b, a); return angle < 0 ? angle + 2 * .pi : angle }

    init(lightness: Double, hue: Double, chroma: Double) { (self.lightness, a, b) = (lightness, chroma * cos(hue), chroma * sin(hue)) }

    /// 0xAARRGGBB in sRGB, with the colour multiplied by alpha.
    init(_ pixel: UInt32) {
        let alpha = max(Double(pixel >> 24), 1), shade = Shade(pixel)
        func linear(_ value: Int) -> Double { let v = min(Double(value) / alpha, 1); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(shade.r), g = linear(shade.g), blue = linear(shade.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * blue)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * blue)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * blue)
        lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    }

    /// Red, green and blue before gamma. Outside 0 to 1 when a screen can't show it.
    var linear: (r: Double, g: Double, b: Double) {
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    private var fits: Bool { let c = linear; return [c.r, c.g, c.b].allSatisfy { $0 > -0.0005 && $0 < 1.0005 } }

    /// Stay in gamut by giving up chroma before clipping a channel would change the hue.
    var rgb: UInt32 {
        var fitted = self
        while !fitted.fits, fitted.chroma >= 0.002 { fitted.a *= 0.96; fitted.b *= 0.96 }
        let c = fitted.coded
        func byte(_ value: Double) -> UInt32 { UInt32((value * 255).rounded(.toNearestOrEven)) }
        return byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
    }

    /// The same hue, as light or dark as it must be to stand out: 4.5 to 1 against white, or against the darkest grey windows use.
    func readable(onDark: Bool) -> CGColor {
        var colour = self
        colour.lightness = onDark ? 0.72 : 0.62
        for _ in 0..<60 {
            // Give up colour before leaving what the screen can show, which would shift the hue.
            var fitting = colour
            while !fitting.fits, fitting.chroma > 0.002 { fitting.a *= 0.95; fitting.b *= 0.95 }
            let c = fitting.linear, luminance = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
            let contrast = onDark ? (luminance + 0.05) / (0.013 + 0.05) : 1.05 / (luminance + 0.05)
            if contrast >= 4.5 { return fitting.cgColor }
            colour.lightness += onDark ? 0.01 : -0.01
        }
        return colour.cgColor
    }

    /// Red, green and blue as they are stored, cut to what a screen can show.
    var coded: (r: Double, g: Double, b: Double) {
        func code(_ value: Double) -> Double { let v = min(max(value, 0), 1); return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        let c = linear
        return (code(c.r), code(c.g), code(c.b))
    }

    private var cgColor: CGColor { let c = coded; return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
}

// MARK: Damaged files

/// ImageIO shows whatever it can save from a damaged file and doesn't mention that anything is wrong.
/// These walk through a file from part to part and tell whether it is all there. WebP is missing because ImageIO does refuse that.
private enum FileCheck {
    private typealias Bytes = UnsafeRawBufferPointer

    static func check(_ data: Data, type: String) throws {
        try data.withUnsafeBytes { bytes in
            let isComplete = switch type {
            case "com.compuserve.gif": try gif(bytes)
            case "public.png": try png(bytes)
            case "public.jpeg", "public.mpo-image": jpeg(bytes)
            case "public.tiff": tiff(bytes)
            case "public.jpeg-xl": bytes.first == 0xFF || boxes(bytes)
            case "public.heic", "public.heics", "public.heif", "public.avci", "public.avif", "public.avis": boxes(bytes)
            default: true
            }
            guard isComplete else { throw IconProblem.unreadable }
        }
    }

    /// Throws when a picture, or all frames of an animation together, would take too much time and memory to decode.
    static func checkSize(_ width: Int, _ height: Int, frames: Int) throws {
        let area = width.multipliedReportingOverflow(by: height)
        guard !area.overflow, area.partialValue <= IconLoader.maxPixels, frames <= IconLoader.maxSourceFrames,
              frames < 2 || area.partialValue <= IconLoader.maxAnimationPixels / frames else { throw IconProblem.tooLarge }
    }

    /// A number of one to four bytes, or nil past the end.
    private static func number(_ bytes: Bytes, _ at: Int, _ size: Int, little: Bool = false) -> Int? {
        guard at >= 0, at <= bytes.count - size else { return nil }
        let part = bytes[at..<(at + size)]
        return (little ? part.reversed() : Array(part)).reduce(0) { $0 << 8 | Int($1) }
    }

    private static func gif(_ bytes: Bytes) throws -> Bool {
        /// Data comes in runs that start with their length. The last one is empty.
        func afterRuns(_ start: Int) -> Int? {
            var at = start
            while let length = number(bytes, at, 1) { at += length + 1; if length == 0 { return at } }
            return nil
        }
        func paletteSize(_ flags: Int) -> Int { flags & 0x80 == 0 ? 0 : 3 << (flags & 7 + 1) }
        guard let width = number(bytes, 6, 2, little: true), let height = number(bytes, 8, 2, little: true), let flags = number(bytes, 10, 1) else { return false }
        var at = 13 + paletteSize(flags), pictures = 0
        // Ends at the end mark, or at something browsers take for it.
        walk: while let kind = number(bytes, at, 1) {
            switch kind {
            case 0x21:
                guard let next = afterRuns(at + 2) else { return false }
                at = next
            case 0x2C:
                guard let flags = number(bytes, at + 9, 1), let next = afterRuns(at + 11 + paletteSize(flags)) else { return false }
                at = next
                pictures += 1
                guard pictures <= IconLoader.maxSourceFrames else { throw IconProblem.tooLarge }
            default: break walk
            }
        }
        try checkSize(width, height, frames: pictures)
        // Some programs forget the end mark. Nothing is missing then.
        return pictures > 0 && at <= bytes.count
    }

    private static func png(_ bytes: Bytes) throws -> Bool {
        var at = 8, size = (width: 0, height: 0), frames = 1
        while let length = number(bytes, at, 4), let kind = number(bytes, at + 4, 4), let sum = number(bytes, at + 8 + length, 4) {
            let name = Name(kind)
            // Notes about the picture may be wrong. What makes up the picture may not.
            if ["IHDR", "PLTE", "IDAT", "IEND", "acTL", "fcTL", "fdAT"].contains(name.text) {
                guard checksum(bytes[(at + 4)..<(at + 8 + length)]) == UInt32(sum) else { return false }
            }
            switch name.text {
            case "IHDR": size = (number(bytes, at + 8, 4) ?? 0, number(bytes, at + 12, 4) ?? 0)
            case "acTL":
                frames = number(bytes, at + 8, 4) ?? 1
                guard frames <= IconLoader.maxSourceFrames else { throw IconProblem.tooLarge }
            case "IEND":
                try checkSize(size.width, size.height, frames: frames)
                return true
            default: break
            }
            at += length + 12
        }
        return false
    }

    /// The four letters that name a part of a file.
    private struct Name {
        let text: String
        init(_ number: Int) { text = String(decoding: [24, 16, 8, 0].map { UInt8(number >> $0 & 255) }, as: UTF8.self) }
    }

    private static let table: [UInt32] = (0..<256).map { (0..<8).reduce(UInt32($0)) { value, _ in value & 1 == 1 ? 0xEDB88320 ^ value >> 1 : value >> 1 } }

    private static func checksum(_ bytes: Slice<Bytes>) -> UInt32 {
        table.withUnsafeBufferPointer { table in ~bytes.reduce(~0) { table[Int(($0 ^ UInt32($1)) & 255)] ^ $0 >> 8 } }
    }

    private static func jpeg(_ bytes: Bytes) -> Bool {
        var at = 2
        while let mark = find(0xFF, in: bytes, from: at), let kind = number(bytes, mark + 1, 1) {
            switch kind {
            case 0xD9: return true
            case 0xFF: at = mark + 1
            case 0x00, 0x01, 0xD0...0xD8: at = mark + 2    // inside picture data, or without a length
            default:
                guard let length = number(bytes, mark + 2, 2) else { return false }
                at = mark + 2 + length
            }
        }
        return false
    }

    private static func find(_ value: Int32, in bytes: Bytes, from start: Int) -> Int? {
        guard let base = bytes.baseAddress, start < bytes.count, let found = memchr(base + start, value, bytes.count - start) else { return nil }
        return UnsafeRawPointer(found) - base
    }

    /// HEIC, AVIF and boxed JPEG XL. Each box starts with its size and a name.
    private static func boxes(_ bytes: Bytes) -> Bool {
        let picture = ["mdat", "jxlc", "jxlp"], needed = picture + ["meta", "moov"]
        var at = 0, found = false
        while let short = number(bytes, at, 4), let name = number(bytes, at + 4, 4) {
            let name = Name(name).text
            var size = short
            if short == 1 {
                guard let high = number(bytes, at + 8, 4), let low = number(bytes, at + 12, 4), high < 1 << 16 else { return found }
                size = high << 32 | low
            }
            if picture.contains(name) { found = true }
            if short == 0 { return found }    // runs to the end of the file
            // Cut short. Harmless when it is something a phone added after the picture.
            if size < 8 || size > bytes.count - at { return found && !needed.contains(name) }
            at += size
        }
        return found
    }

    private static func tiff(_ bytes: Bytes) -> Bool {
        let little = bytes.first == 0x49
        func read(_ at: Int, _ size: Int) -> Int? { number(bytes, at, size, little: little) }
        // 43 marks files over 4 GB, which never get this far, or programs that always write them. ImageIO decides about those.
        guard read(2, 2) == 42 else { return true }
        guard let list = read(4, 4), let count = read(list, 2) else { return false }
        /// How many bytes a value of each kind takes: numbers, text, fractions.
        let sizes = [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4]
        typealias Table = (first: Int, count: Int, size: Int)
        var starts: Table?, lengths: Table?
        for entry in (0..<count).map({ list + 2 + $0 * 12 }) {
            guard let tag = read(entry, 2), let kind = read(entry + 2, 2), let amount = read(entry + 4, 4), let place = read(entry + 8, 4) else { return false }
            guard let size = sizes[kind] else { continue }
            // Values are right there if they fit into four bytes, otherwise elsewhere in the file.
            let first = amount * size > 4 ? place : entry + 8
            guard first + amount * size <= bytes.count else { return false }
            // Read each table once, after checking the directory. A repeated tag could point
            // at the same very large table thousands of times.
            if tag == 273 || tag == 324 {
                guard starts == nil, size <= 4 else { return false }
                starts = (first, amount, size)
            }
            if tag == 279 || tag == 325 {
                guard lengths == nil, size <= 4 else { return false }
                lengths = (first, amount, size)
            }
        }
        guard let starts, let lengths, starts.count > 0, starts.count == lengths.count else { return false }
        for i in 0..<starts.count {
            guard let offset = read(starts.first + i * starts.size, starts.size),
                  let length = read(lengths.first + i * lengths.size, lengths.size), offset <= bytes.count - length else { return false }
        }
        return true
    }
}

extension Accent {
    /// Keep the colour sampled from the picture so changing the theme can start afresh.
    func checked(on tones: Tones) -> Accent {
        func checked(_ color: NSColor, _ side: Palette.Side) -> NSColor {
            Theme.hex(Contrast.legibleOnOwnTint(Theme.rgb(color), on: [side.ground, side.raised], hover: side.hover))
        }
        return Accent(light: checked(light, tones.light), dark: checked(dark, tones.dark))
    }
}
