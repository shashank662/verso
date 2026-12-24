import CoreGraphics
import Foundation

/// How a figure rests without freezing: it breathes, blinks, and shifts its weight now and then.
///
/// The breath is drawn into the pictures once, when the icon is loaded. The chest fills, shoulders and head rise with it, and the
/// feet stay where they are. After that, two dozen small pictures are all there is. The window server shows them, no more than
/// 20 a second, while this app sleeps.
enum Resting {
    /// Open, half closed and closed, with four more pictures for a special day.
    static let mark = ".rest.png"
    static func applies(to file: URL) -> Bool { file.lastPathComponent.hasSuffix(mark) }

    /// Fits evenly into what screens with 60 and 120 pictures a second show.
    static let rate = 20.0
    /// Steps between breathed out and an ordinary full breath. Each moves the head by about a third of a pixel.
    private static let steps = 14
    /// How far the head rises, as a part of the figure's height, and how much wider the chest gets.
    private static let lift = 0.030, widening = 0.024
    /// The deepest breath of the loop, compared to an ordinary one.
    private static let deepest = 1.2

    static func load(_ file: URL, size: CGFloat, scale: CGFloat, cartoon: Bool, drawingsOnly: Bool = false) throws -> IconFrames {
        // Twice as large as needed, so that moving things by parts of a pixel does not blur them.
        let poses = try IconLoader.load(file, size: size * 2, scale: scale, background: .keep, cartoon: cartoon)
        return loop(poses, side: size * scale, scale: scale, drawingsOnly: drawingsOnly) ?? poses
    }

    // MARK: The loop

    /// One moment: how much air is in, in steps, and how far the eyes are closed (0 to 2).
    struct Moment: Hashable { var air: Int, eyes = 0 }

    /// Four breaths, no two alike, with three blinks between them: about fifteen seconds.
    static let moments: [Moment] = {
        func breath(_ depth: Double, blinks: Int) -> [Moment] {
            let full = Double(steps) * depth, inhale = 25, exhale = 33
            func soft(_ x: Double) -> Double { x * x * (3 - 2 * x) }
            var all = (1...inhale).map { Moment(air: Int((full * soft(Double($0) / Double(inhale))).rounded())) }
            all += [Moment(air: Int(full.rounded())), Moment(air: Int(full.rounded()))]
            // Air goes out quickly at first and then slowly, which is what makes it look relaxed.
            all += (1...exhale).map { let left = 1 - Double($0) / Double(exhale); return Moment(air: Int((full * pow(left, 1.7)).rounded())) }
            // Eyes close faster than they open.
            for _ in 0..<blinks { all += [0, 0, 1, 2, 2, 1, 1].map { Moment(air: 0, eyes: $0) } }
            return all + Array(repeating: Moment(air: 0), count: 8)
        }
        return breath(1, blinks: 1) + breath(0.8, blinks: 0) + breath(1, blinks: 2) + breath(deepest, blinks: 1)
    }()

    /// Picture numbers start at one in the prompt. Five and six swing back and forth three times.
    static let gesture: [(frame: Int, seconds: Double)] = [(4, 0.25), (5, 0.32), (6, 0.32), (5, 0.32), (6, 0.32), (5, 0.32), (6, 0.32), (7, 0.30)]

    /// The same point at the feet in the drawing and on screen, in pixels from the top left. A hat needs room
    /// above the head, but the breath should still lift it just as far.
    struct Fit {
        let foot: CGPoint, at: CGPoint, height: Double, ratio: Double
    }
    static let headroom = lift * deepest

    static func loop(_ poses: IconFrames, side: CGFloat, scale: CGFloat, fit: Fit? = nil, drawingsOnly: Bool = false) -> IconFrames? {
        let pictures = poses.images.prefix(poses.images.count == 7 ? 7 : 3)
        let sources = pictures.compactMap(SpriteSheet.Pixels.init)
        guard let first = sources.first, sources.count == pictures.count else { return nil }
        let width: Int, height: Int, place: Fit
        if let fit {
            width = max(1, Int(side.rounded())); height = width
            place = fit
        } else {
            guard let area = first.content(in: (0..<first.width, 0..<first.height)) else { return nil }
            let feet = first.content(in: (area.x, area.y.upperBound - max(1, area.y.count / 10)..<area.y.upperBound)) ?? area
            let shrink = side / CGFloat(max(first.width, first.height))
            width = max(1, Int((CGFloat(first.width) * shrink).rounded())); height = max(1, Int((CGFloat(first.height) * shrink).rounded()))
            let ratio = Double(first.width) / Double(width), foot = CGPoint(x: Double(feet.x.lowerBound + feet.x.upperBound) / 2, y: Double(area.y.upperBound))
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
            let image = draw(sources[i], width, height, place, air: Double(air) / Double(steps))
            drawn[key] = image
            return image
        }
        // The helper only needs the figure at rest and the four drawings of the gesture.
        if drawingsOnly {
            let indices = sources.count == 7 ? [0, 3, 4, 5, 6] : [0]
            let images = indices.compactMap { picture($0, air: 0) }
            guard images.count == indices.count else { return nil }
            return IconFrames(images: images, durations: indices.map { _ in 0 }, scale: scale)
        }
        var images: [CGImage] = [], durations: [Double] = []
        for moment in moments {
            // Without pictures for a blink, the eyes stay open.
            guard !Task.isCancelled, let image = picture(min(moment.eyes, sources.count - 1), air: moment.air) else { return nil }
            if images.last === image { durations[durations.count - 1] += 1 / rate } else { images.append(image); durations.append(1 / rate) }
        }
        // Once after the first four breaths, at rest on either side. Reuse the very same pictures on every round.
        let gestureStart = sources.count == 7 ? images.count : nil
        if sources.count == 7 {
            let breaths = images, times = durations
            for step in gesture {
                guard !Task.isCancelled, let image = picture(step.frame - 1, air: 0) else { return nil }
                images.append(image)
                durations.append(step.seconds)
            }
            for _ in 0..<4 { images += breaths; durations += times }
        }
        return IconFrames(images: images, durations: durations, scale: scale, preferredRate: Float(rate), gestureStart: gestureStart)
    }

    /// Draws one state of the breath. `air` is 0 when breathed out, 1 for an ordinary breath.
    private static func draw(_ source: SpriteSheet.Pixels, _ width: Int, _ height: Int, _ place: Fit, air: Double) -> CGImage? {
        func smooth(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
        /// Nothing moves below the hips. From there to the shoulders the body gets longer, and the head goes along as it is.
        func rise(_ u: Double) -> Double { lift * air * smooth((u - 0.20) / 0.34) }
        func chest(_ u: Double) -> Double { let d = (u - 0.40) / 0.11; return widening * air * exp(-d * d) }

        let tall = place.height, floor = place.foot.y, middle = place.foot.x
        var result = SpriteSheet.Pixels(width: width, height: height)
        let (sw, sh) = (source.width, source.height)
        source.bytes.withUnsafeBufferPointer { from in
            result.bytes.withUnsafeMutableBufferPointer { to in
                for y in 0..<height {
                    // Four samples for each pixel keep the outlines clean.
                    var rows: [(y: Double, stretch: Double)] = []
                    for part in [0.25, 0.75] {
                        let above = (place.at.y - Double(y) - part) * place.ratio
                        let out = above / tall
                        // Where in the resting figure does this come from? Closes in quickly, since the breath is small.
                        var u = out
                        for _ in 0..<5 { u = out - rise(u) }
                        rows.append((floor - u * tall, 1 + chest(u)))
                    }
                    for x in 0..<width {
                        var sum = (0.0, 0.0, 0.0, 0.0)
                        for row in rows {
                            for part in [0.25, 0.75] {
                                let sx = middle + (Double(x) + part - place.at.x) * place.ratio / row.stretch - 0.5, sy = row.y - 0.5
                                let x0 = Int(sx.rounded(.down)), y0 = Int(sy.rounded(.down)), fx = sx - Double(x0), fy = sy - Double(y0)
                                for (dx, dy, weight) in [(0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)] {
                                    let px = x0 + dx, py = y0 + dy
                                    guard px >= 0, px < sw, py >= 0, py < sh, weight > 0 else { continue }
                                    let i = (py * sw + px) * 4
                                    sum.0 += Double(from[i]) * weight; sum.1 += Double(from[i + 1]) * weight; sum.2 += Double(from[i + 2]) * weight; sum.3 += Double(from[i + 3]) * weight
                                }
                            }
                        }
                        let i = (y * width + x) * 4
                        to[i] = UInt8(min(255, sum.0 / 4 + 0.5)); to[i + 1] = UInt8(min(255, sum.1 / 4 + 0.5)); to[i + 2] = UInt8(min(255, sum.2 / 4 + 0.5)); to[i + 3] = UInt8(min(255, sum.3 / 4 + 0.5))
                    }
                }
            }
        }
        return result.image()
    }
}
