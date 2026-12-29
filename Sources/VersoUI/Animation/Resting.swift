import CoreGraphics
import Foundation

/// How a figure rests without freezing: it breathes, blinks, and shifts its weight now and then.
///
/// The chest fills, the shoulders follow and the head barely rises. The feet stay put. Verso draws the breath once,
/// when the icon is loaded. The window server shows up to 20 pictures a second while the app sleeps.
enum Resting {
    /// Open, half closed and closed, with four more pictures for a special day.
    static let mark = ".rest.png"
    static func applies(to file: URL) -> Bool { file.lastPathComponent.hasSuffix(mark) }

    /// Fits evenly into what screens with 60 and 120 pictures a second show.
    static let rate = 20.0
    /// Smaller steps near the top, where the shoulders move most. Eighteen pictures, and up to eight for the blinks.
    private static let levels = (0...12).map { 0.85 * Double($0) / 12 } + [0.90, 0.95, 1, 1.05, 1.10]

    static func load(_ file: URL, size: CGFloat, scale: CGFloat, cartoon: Bool, drawingsOnly: Bool = false) throws -> IconFrames {
        // Keep the original strokes for the breath. Enlarging a pose just to shrink it again softens every line.
        let side = size * scale
        let limit = cartoon ? 2 * side : max(2 * side, min(4 * side, 384))
        let poses = try IconLoader.load(file, size: limit / scale, scale: scale, background: .keep, cartoon: cartoon, upscaling: cartoon)
        return loop(poses, side: size * scale, scale: scale, drawingsOnly: drawingsOnly) ?? poses
    }

    // MARK: The loop

    /// One moment: how much air is in, in steps, and how far the eyes are closed (0 to 2).
    struct Moment: Hashable { var air: Int, eyes = 0 }

    /// Three breaths in fifteen seconds, four times over.
    private static let breaths: [Int] = {
        func breath(_ depth: Double, inhale: Int, exhale: Int, rest: Int) -> [Int] {
            func level(_ fraction: Double) -> Int {
                let air = depth * fraction
                return levels.indices.min { abs(levels[$0] - air) < abs(levels[$1] - air) }!
            }
            var all = (1...inhale).map { let t = Double($0) / Double(inhale); return level(t * t * (3 - 2 * t)) }
            all += [level(1), level(1)]
            // Let the air out gently at first, fastest a third of the way through, then ever more slowly.
            all += (1...exhale).map { let t = Double($0) / Double(exhale); return level(pow(1 - t, 3) * (1 + 3 * t)) }
            return all + Array(repeating: level(0), count: rest)
        }
        let three = breath(1, inhale: 34, exhale: 46, rest: 18) + breath(0.85, inhale: 32, exhale: 44, rest: 20) + breath(1.1, inhale: 36, exhale: 48, rest: 16)
        return Array(repeating: three, count: 4).flatMap { $0 }
    }()
    static let length = Double(breaths.count) / rate

    /// Eyes close faster than they open.
    private static let blink = [1, 2, 2, 1, 1]
    /// Open for at least two seconds, and then for as long as chance has it.
    static let open = 2.0, mostOpen = 6.0

    /// A minute of it, with new times for the blinks whenever a figure is loaded. After that nobody has to roll any dice: the
    /// window server repeats the minute by itself. The eyes close only while the chest is still, breathed out or at the top of
    /// a breath, because every other height would need pictures of its own.
    static func moments(using dice: inout some RandomNumberGenerator) -> [Moment] {
        var all = breaths.map { Moment(air: $0) }
        let still = [0, 0.85, 1, 1.1].compactMap(levels.firstIndex)
        var next = open + .random(in: 0...(mostOpen - open), using: &dice), i = 0
        // The first one waits two seconds, so there are at least two where the minute starts over. It ends with open eyes.
        while i + blink.count < all.count {
            let part = breaths[i..<(i + blink.count)]
            guard Double(i) / rate >= next, still.contains(breaths[i]), part.allSatisfy({ $0 == breaths[i] }) else { i += 1; continue }
            for (k, eyes) in blink.enumerated() { all[i + k].eyes = eyes }
            i += blink.count
            next = Double(i) / rate + open + .random(in: 0...(mostOpen - open), using: &dice)
        }
        return all
    }

    /// Picture numbers start at one in the prompt. Five and six swing back and forth three times.
    static let gesture: [(frame: Int, seconds: Double)] = [(4, 0.25), (5, 0.32), (6, 0.32), (5, 0.32), (6, 0.32), (5, 0.32), (6, 0.32), (7, 0.30)]

    /// The same point at the feet in the drawing and on screen, in pixels from the top left. A hat needs room
    /// above the head, but the breath should still lift it just as far.
    struct Fit {
        let foot: CGPoint, at: CGPoint, height: Double, ratio: Double
    }
    // The moves and special-day outfits fit this scale, even though the head hardly rises now.
    static let headroom = 0.036

    static func loop(_ poses: IconFrames, side: CGFloat, scale: CGFloat, fit: Fit? = nil, drawingsOnly: Bool = false) -> IconFrames? {
        let pictures = poses.images.prefix(drawingsOnly && poses.images.count == 7 ? 7 : 3)
        let sources = pictures.compactMap(SpriteSheet.Pixels.init)
        guard let first = sources.first, sources.count == pictures.count else { return nil }
        let width: Int, height: Int, place: Fit
        if let fit {
            width = max(1, Int(side.rounded())); height = width
            place = fit
        } else {
            guard let area = first.content(in: (0..<first.width, 0..<first.height)) else { return nil }
            let feet = first.feet(of: area)
            let shrink = side / CGFloat(max(first.width, first.height))
            width = max(1, Int((CGFloat(first.width) * shrink).rounded())); height = max(1, Int((CGFloat(first.height) * shrink).rounded()))
            let ratio = Double(max(first.width, first.height)) / Double(max(width, height)), foot = CGPoint(x: Double(feet.x.lowerBound + feet.x.upperBound) / 2, y: Double(area.y.upperBound))
            let bottom = Double(first.height) - (Double(first.height) - foot.y) / (1 + headroom)
            place = Fit(foot: foot, at: CGPoint(x: foot.x / ratio, y: bottom / ratio), height: Double(area.y.count), ratio: ratio * (1 + headroom))
        }
        // Even behind a mask, the gesture has to start at picture four. Share identical pictures without losing their places.
        let same = sources.indices.map { i in
            (0..<i).first { sources[$0].width == sources[i].width && sources[$0].bytes == sources[i].bytes } ?? i
        }
        var drawn: [Moment: CGImage] = [:]
        func picture(_ i: Int, air: Int) -> CGImage? {
            let key = Moment(air: air, eyes: same[i])
            if let image = drawn[key] { return image }
            let image = draw(sources[i], width, height, place, air: levels[air])
            drawn[key] = image
            return image
        }
        // For a move we only need the figure at rest and the four drawings of the gesture.
        if drawingsOnly {
            let indices = sources.count == 7 ? [0, 3, 4, 5, 6] : [0]
            let images = indices.compactMap { picture($0, air: 0) }
            guard images.count == indices.count else { return nil }
            return IconFrames(images: images, durations: indices.map { _ in 0 }, scale: scale)
        }
        var images: [CGImage] = [], durations: [Double] = [], dice = SystemRandomNumberGenerator()
        for moment in moments(using: &dice) {
            // Without pictures for a blink, the eyes stay open.
            guard !Task.isCancelled, let image = picture(min(moment.eyes, sources.count - 1), air: moment.air) else { return nil }
            if images.last === image { durations[durations.count - 1] += 1 / rate } else { images.append(image); durations.append(1 / rate) }
        }
        return IconFrames(images: images, durations: durations, scale: scale, preferredRate: Float(rate))
    }

    /// Draws one state of the breath. `air` is 0 when breathed out, 1 for an ordinary breath.
    private static func draw(_ source: SpriteSheet.Pixels, _ width: Int, _ height: Int, _ place: Fit, air: Double) -> CGImage? {
        func smooth(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
        let shoulders = 0.0095 * pow(air, 1.4), head = 0.0040 * pow(air, 1.8)
        func rise(_ u: Double) -> Double {
            if u <= 0.47 { return shoulders * smooth((u - 0.24) / 0.23) }
            return shoulders + (head - shoulders) * smooth((u - 0.47) / 0.13)
        }
        let tall = place.height, floor = place.foot.y, middle = place.foot.x, halfChest = 0.14 * tall
        func push(_ u: Double) -> Double {
            let bell = u < 0.40 ? smooth((u - 0.24) / 0.16) : smooth((0.60 - u) / 0.20)
            return 0.0115 * tall * air * bell
        }
        var result = SpriteSheet.Pixels(width: width, height: height)
        let (sw, sh) = (source.width, source.height)
        source.bytes.withUnsafeBufferPointer { from in
            result.bytes.withUnsafeMutableBufferPointer { to in
                for y in 0..<height {
                    // How much of the drawing falls inside this row of screen pixels?
                    func level(_ edge: Int) -> Double {
                        let out = (place.at.y - Double(edge)) * place.ratio / tall
                        var u = out
                        for _ in 0..<5 { u = out - rise(u) }
                        return u
                    }
                    let top = level(y), bottom = level(y + 1)
                    let u = (top + bottom) * 0.5, p = push(u), stretch = 1 + p / halfChest
                    let center = floor - u * tall, span = max(1, (top - bottom) * tall)
                    let y0 = center - span / 2, y1 = center + span / 2
                    let start = max(0, Int(y0.rounded(.down))), end = min(sh, Int(y1.rounded(.up)))
                    guard start < end else { continue }
                    // The chest widens, but the arms only move along with it.
                    func column(_ edge: Int) -> Double {
                        let out = (Double(edge) - place.at.x) * place.ratio
                        return middle + (abs(out) <= halfChest + p ? out / stretch : out - copysign(p, out))
                    }
                    var left = column(0)
                    for x in 0..<width {
                        let right = column(x + 1)
                        // A minimum footprint of one source pixel gives bilinear interpolation when enlarging.
                        let length = max(1, right - left), x0 = (left + right - length) / 2, x1 = x0 + length
                        left = right
                        let first = max(0, Int(x0.rounded(.down))), last = min(sw, Int(x1.rounded(.up)))
                        guard first < last else { continue }
                        var sum = (0.0, 0.0, 0.0, 0.0)
                        for py in start..<end {
                            let dy = min(y1, Double(py + 1)) - max(y0, Double(py))
                            for px in first..<last {
                                let weight = dy * (min(x1, Double(px + 1)) - max(x0, Double(px)))
                                let i = (py * sw + px) * 4
                                sum.0 += Double(from[i]) * weight; sum.1 += Double(from[i + 1]) * weight
                                sum.2 += Double(from[i + 2]) * weight; sum.3 += Double(from[i + 3]) * weight
                            }
                        }
                        let i = (y * width + x) * 4, area = span * length
                        to[i] = UInt8(min(255, sum.0 / area + 0.5)); to[i + 1] = UInt8(min(255, sum.1 / area + 0.5))
                        to[i + 2] = UInt8(min(255, sum.2 / area + 0.5)); to[i + 3] = UInt8(min(255, sum.3 / area + 0.5))
                    }
                }
            }
        }
        return result.image()
    }
}
