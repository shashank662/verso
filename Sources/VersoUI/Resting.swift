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
    /// Smaller steps near the top, where the shoulders move most. Eighteen pictures leave two for the blink.
    private static let levels = (0...12).map { 0.85 * Double($0) / 12 } + [0.90, 0.95, 1, 1.05, 1.10]

    static func load(_ file: URL, size: CGFloat, scale: CGFloat, cartoon: Bool, drawingsOnly: Bool = false) throws -> IconFrames {
        // Twice as large as needed, so that moving things by parts of a pixel does not blur them.
        let poses = try IconLoader.load(file, size: size * 2, scale: scale, background: .keep, cartoon: cartoon)
        return loop(poses, side: size * scale, scale: scale, drawingsOnly: drawingsOnly) ?? poses
    }

    // MARK: The loop

    /// One moment: how much air is in, in steps, and how far the eyes are closed (0 to 2).
    struct Moment: Hashable { var air: Int, eyes = 0 }

    /// Three breaths and four blinks in fifteen seconds. The eyes close only while the chest is still.
    static let moments: [Moment] = {
        func breath(_ depth: Double, inhale: Int, exhale: Int, rest: Int, blinks: Int) -> [Moment] {
            func moment(_ fraction: Double) -> Moment {
                let air = depth * fraction
                let nearest = levels.indices.min { abs(levels[$0] - air) < abs(levels[$1] - air) }!
                return Moment(air: nearest)
            }
            var all = (1...inhale).map { let t = Double($0) / Double(inhale); return moment(t * t * (3 - 2 * t)) }
            all += [moment(1), moment(1)]
            // Let the air out gently at first, fastest a third of the way through, then ever more slowly.
            all += (1...exhale).map { let t = Double($0) / Double(exhale); return moment(pow(1 - t, 3) * (1 + 3 * t)) }
            // Eyes close faster than they open.
            let blink = [0, 0, 1, 2, 2, 1, 1].map { Moment(air: 0, eyes: $0) }
            for _ in 0..<blinks { all += blink }
            return all + Array(repeating: moment(0), count: rest - blinks * blink.count)
        }
        return breath(1, inhale: 34, exhale: 46, rest: 18, blinks: 1)
            + breath(0.85, inhale: 32, exhale: 44, rest: 20, blinks: 2)
            + breath(1.1, inhale: 36, exhale: 48, rest: 16, blinks: 1)
    }()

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
            let image = draw(sources[i], width, height, place, air: levels[air])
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
        // Once after the first three breaths, at rest on either side. Reuse the very same pictures on every round.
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
                    // Four samples for each pixel keep the outlines clean.
                    var rows: [(y: Double, push: Double, stretch: Double)] = []
                    for part in [0.25, 0.75] {
                        let above = (place.at.y - Double(y) - part) * place.ratio
                        let out = above / tall
                        // Even above the shoulders the slope stays below 0.08, so five passes are plenty.
                        var u = out
                        for _ in 0..<5 { u = out - rise(u) }
                        let p = push(u)
                        rows.append((floor - u * tall, p, 1 + p / halfChest))
                    }
                    for x in 0..<width {
                        var sum = (0.0, 0.0, 0.0, 0.0)
                        for row in rows {
                            for part in [0.25, 0.75] {
                                // The chest widens, but the arms only move along with it.
                                let out = (Double(x) + part - place.at.x) * place.ratio
                                let offset = abs(out) <= halfChest + row.push ? out / row.stretch : out - copysign(row.push, out)
                                let sx = middle + offset - 0.5, sy = row.y - 0.5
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
