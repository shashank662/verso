import CoreGraphics
import Foundation
import ImageIO

/// Measurements only. They survive a drag of the size slider, but none of the original pictures do.
struct Outfit: Sendable {
    typealias Pixels = SpriteSheet.Pixels
    let index: Int
    let foot: CGPoint, height: Double, bounds: CGRect
    private var eyes: CGRect?, match: Match?
    private var resting = false
    var blinks: Bool { resting || match != nil }

    /// Read at the same resolution every time. Even at the largest setting there are only 320 pixels to show.
    static func pictures(_ file: URL, cartoon: Bool = false) throws -> [CGImage] {
        try IconLoader.load(file, size: 384, scale: 1, background: .keep, cartoon: cartoon).images
    }

    static func choose(idle: [CGImage], festive: [CGImage], resting: Bool = false) -> Outfit? {
        let face = Face(idle)
        if resting {
            guard festive.count == 7, let first = Pixels(festive[0]), let shape = Shape(first) else { return nil }
            var bounds = shape.bounds, height = shape.height
            // A raised hand can reach well above the hat. Keep the balloon clear even at rest.
            for image in festive.dropFirst() {
                guard let pixels = Pixels(image), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height), threshold: 12) else { return nil }
                bounds = bounds.union(CGRect(x: area.x.lowerBound, y: area.y.lowerBound, width: area.x.count, height: area.y.count))
            }
            if let face, let own = Face(Array(festive.prefix(3))), own.concentrated {
                let measured = (shape.foot.y - own.eyes.midY) * face.height / (face.foot.y - face.eyes.midY)
                if measured > height * 0.5, measured < height * 1.2 { height = measured }
            } else if let body = face?.measure(first, shape) { height = body.height }
            return Outfit(index: 0, foot: shape.foot, height: height, bounds: bounds, resting: true)
        }
        var last: Outfit?, quiet: Outfit?
        for i in festive.indices.reversed() {
            guard let pixels = Pixels(festive[i]), let shape = Shape(pixels) else { continue }
            let cut = Outfit(index: i, foot: shape.foot, height: shape.height, bounds: shape.bounds)
            if last == nil { last = cut }
            guard shape.calm else { continue }
            if quiet == nil { quiet = cut }
            guard let face else { return cut }
            guard let (height, found) = face.measure(pixels, shape) else { continue }
            var fitted = Outfit(index: i, foot: shape.foot, height: height, bounds: shape.bounds)
            if found.open > 0.65, found.open > found.closed + 0.18, abs(found.scale * face.height / height - 1) < 0.16 {
                fitted.eyes = face.eyes
                fitted.match = found
            }
            return fitted
        }
        return quiet ?? last
    }

    /// How much of all that is drawn is the body, from top to bottom. With a hat on it is less than one. nil when the face can't be found.
    static func body(in picture: CGImage, like idle: [CGImage]) -> Double? {
        guard let face = Face(idle), let pixels = Pixels(picture), let shape = Shape(pixels), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height)) else { return nil }
        return face.measure(pixels, shape).map { $0.height / Double(area.y.count) }
    }

    /// The resting figure's proportions inside the first carried drawing. A web can reach above
    /// the head and a flame below the boots, so neither edge tells us how big the character is.
    struct Carry {
        let height: Double, foot: CGPoint

        private init(height: Double, foot: CGPoint) { (self.height, self.foot) = (height, foot) }

        /// `Verso boots 0.84`: the soles are 84% of the way down the first picture, in its middle.
        /// `Verso stands 0.7 0.4 0.1`: a figure at rest is 70% as tall as the first picture, and its feet would be 40% from
        /// the left and 10% above the lower edge. For somebody who hangs from a rope or flies. Margins don't count.
        private static func marked(_ move: URL) -> Carry? {
            guard let source = CGImageSourceCreateWithURL(move as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any],
                  let mark = png[kCGImagePropertyPNGDescription] as? String, mark.utf8.count <= 40 else { return nil }
            let words = mark.split(separator: " "), numbers = words.dropFirst(2).compactMap { Double($0) }
            guard words.first == "Verso", numbers.count == words.count - 2 else { return nil }
            if words[1] == "boots", numbers.count == 1, (0.65...1).contains(numbers[0]) {
                return Carry(height: numbers[0], foot: CGPoint(x: 0.5, y: 1 - numbers[0]))
            }
            if words[1] == "stands", numbers.count == 3, (0.4...1.5).contains(numbers[0]), (0...1).contains(numbers[1]), (-0.6...0.6).contains(numbers[2]) {
                return Carry(height: numbers[0], foot: CGPoint(x: numbers[1], y: numbers[2]))
            }
            return nil
        }

        init?(move: URL, idle: URL) {
            guard Resting.applies(to: idle) else { return nil }
            // A profile may show only one eye, so a drawing can say it itself.
            if let own = Self.marked(move) { self = own; return }
            guard let reference = try? Outfit.pictures(idle),
                  let face = Face(reference), face.concentrated,
                  let first = IconLoader.thumbnail(move, side: 384), let pixels = Pixels(first),
                  let shape = Shape(pixels), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height)) else { return nil }
            let match = face.find(in: pixels, shape, carried: true)
            let ratio = face.height * match.scale / Double(area.y.count)
            // Unrelated pictures and ambiguous matches keep the ordinary fit.
            guard match.open > 0.8, match.open > match.closed + 0.04, (0.65...1.2).contains(ratio) else { return nil }
            let x = match.center.x + (face.foot.x - face.eyes.midX) * match.scale
            let y = match.center.y + (face.foot.y - face.eyes.midY) * match.scale
            height = ratio
            foot = CGPoint(x: (x - Double(area.x.lowerBound)) / Double(area.x.count),
                           y: (Double(area.y.upperBound) - y) / Double(area.y.count))
        }
    }

    struct Dressed: Sendable {
        let frames: IconFrames
        /// Room for the hat and anything in the hands, in the icon's coordinates.
        let extent: CGRect
    }

    func draw(idle: [CGImage], festive: [CGImage], stance: Stance, size: CGFloat, scale: CGFloat, margin: CGFloat, drawingsOnly: Bool = false) -> Dressed? {
        guard festive.indices.contains(index), stance.height > 0 else { return nil }
        let picture = festive[index]
        var poses = resting ? festive : [picture]
        if let eyes, let match, idle.count >= 3 {
            for lid in idle[1...2] {
                guard let blink = match.blink(lid, eyes, over: picture) else { poses = [picture]; break }
                poses.append(blink)
            }
        }
        let side = size + 2 * margin, x = margin + stance.middle, y = margin + stance.bottom
        let top = foot.y - bounds.minY + height * Resting.headroom
        // Leave room for the chest to widen and for the small lean around the feet.
        let left = (foot.x - bounds.minX) * 1.03 + top * 0.02, right = (bounds.maxX - foot.x) * 1.03 + top * 0.02
        let bottom = max(0, bounds.maxY - foot.y)
        let factor = min(stance.height / height, (side - y) / top, x / left, (side - x) / right, y / max(bottom, 1))
        guard factor > 0, factor.isFinite else { return nil }
        let fit = Resting.Fit(foot: foot, at: CGPoint(x: x * scale, y: (side - y) * scale), height: height, ratio: 1 / (factor * scale))
        let sources = IconFrames(images: poses, durations: Array(repeating: 1, count: poses.count), scale: 1)
        guard let frames = Resting.loop(sources, side: side * scale, scale: scale, fit: fit, drawingsOnly: drawingsOnly) else { return nil }
        let extent = CGRect(x: stance.middle - left * factor, y: stance.bottom - bottom * factor, width: (left + right) * factor, height: (top + bottom) * factor)
        return Dressed(frames: frames, extent: extent)
    }

    /// The largest connected part stands on the ground. Lamps beside it can stay, sparks in the air cannot.
    fileprivate struct Shape {
        let foot: CGPoint, height: Double, bounds: CGRect, calm: Bool

        init?(_ pixels: Pixels) {
            let w = pixels.width, h = pixels.height
            guard let area = pixels.content(in: (0..<w, 0..<h), threshold: 12) else { return nil }
            bounds = CGRect(x: area.x.lowerBound, y: area.y.lowerBound, width: area.x.count, height: area.y.count)
            var ink = stride(from: 3, to: pixels.bytes.count, by: 4).map { pixels.bytes[$0] > 40 }
            var parts: [(count: Int, bottom: Int)] = [], body: [Int] = []
            for start in ink.indices where ink[start] {
                var part = [start], cursor = 0, low = 0
                ink[start] = false
                while cursor < part.count {
                    let p = part[cursor], x = p % w, y = p / w
                    low = max(low, y)
                    for row in max(0, y - 1)...min(h - 1, y + 1) {
                        for next in (row * w + max(0, x - 1))...(row * w + min(w - 1, x + 1)) where ink[next] {
                            ink[next] = false
                            part.append(next)
                        }
                    }
                    cursor += 1
                }
                if part.count > body.count { body = part }
                if part.count > 4 { parts.append((part.count, low + 1)) }
            }
            guard let first = body.first, let last = body.max() else { return nil }
            let ground = last / w + 1, tall = ground - first / w
            var left = w, right = 0
            let low = Pixels.footRows(ground - tall..<ground)
            for p in body where low.contains(p / w) { left = min(left, p % w); right = max(right, p % w) }
            foot = CGPoint(x: Double(left + right + 1) / 2, y: Double(ground))
            height = Double(tall)
            calm = !parts.contains { $0.bottom < ground - tall / 9 && $0.count > max(4, body.count / 1800) }
        }
    }

    fileprivate struct Match {
        var center = CGPoint.zero, scale = 1.0, angle = 0.0, open = -1.0, closed = -1.0

        /// Feather the edges into the cheeks. Leave the eyebrows, hair and the rest of the picture alone.
        func blink(_ lid: CGImage, _ eyes: CGRect, over picture: CGImage) -> CGImage? {
            guard let source = Pixels(lid), var target = Pixels(picture) else { return nil }
            let feather = max(2, eyes.width * 0.065)
            let w = eyes.width / 2 + 1.6 * feather, h = eyes.height / 2 + 2 * feather
            let top = eyes.height / 2 + feather * 1.4
            let c = cos(angle), s = sin(angle), width = scale * (w * c + h * abs(s)), height = scale * (h * c + w * abs(s))
            let x0 = max(0, Int(center.x - width)), x1 = min(target.width, Int(center.x + width) + 1)
            let y0 = max(0, Int(center.y - height)), y1 = min(target.height, Int(center.y + height) + 1)
            guard x0 < x1, y0 < y1 else { return nil }
            for y in y0..<y1 { for x in x0..<x1 {
                let u = (Double(x) + 0.5 - center.x) / scale, v = (Double(y) + 0.5 - center.y) / scale
                let dx = u * c + v * s, dy = v * c - u * s
                guard abs(dx) < w, abs(dy) < h else { continue }
                // Carry the skin above the lid a little further, so the brow never appears twice.
                let sx = Int(eyes.midX + dx), sy = Int(eyes.midY + max(dy, -eyes.height * 0.4))
                guard (0..<source.width).contains(sx), (0..<source.height).contains(sy) else { return nil }
                let a = (sy * source.width + sx) * 4, b = (y * target.width + x) * 4
                // Keep the bridge of the nose when there are two eyes well apart.
                let bridge = eyes.width > 3 * eyes.height ? abs(dx) - eyes.width * 0.07 : feather
                let weight = max(0, min(1, min(w - abs(dx), top + dy, h - dy, bridge) / feather))
                guard source.bytes[a + 3] > 240, target.bytes[b + 3] > 240 else { if weight > 0.8 { return nil }; continue }
                for c in 0..<3 { target.bytes[b + c] = UInt8(Double(source.bytes[a + c]) * weight + Double(target.bytes[b + c]) * (1 - weight)) }
            } }
            return target.image()
        }
    }

    /// Only the eyes should change in a resting sheet. Ignore small variations in shading and stray marks.
    struct Face {
        let eyes: CGRect, foot: CGPoint, height: Double
        let concentrated: Bool
        private let open: Pixels, closed: Pixels

        init?(_ idle: [CGImage]) {
            guard idle.count == 3, let first = Pixels(idle[0]), let last = Pixels(idle[2]), first.width == last.width, first.height == last.height,
                  let area = first.content(in: (0..<first.width, 0..<first.height)) else { return nil }
            open = first; closed = last
            let feet = first.feet(of: area)
            foot = CGPoint(x: Double(feet.x.lowerBound + feet.x.upperBound) / 2, y: Double(area.y.upperBound))
            height = Double(area.y.count)
            var xs: [Int] = [], ys: [Int] = []
            for y in area.y { for x in area.x {
                let i = (y * first.width + x) * 4
                if first.bytes[i + 3] > 245, last.bytes[i + 3] > 245, abs(Self.light(first, i) - Self.light(last, i)) > 65 { xs.append(x); ys.append(y) }
            } }
            guard xs.count > 12 else { return nil }
            // A few strands of hair or a belt can shift between drawings. Take the band around the median change.
            let middle = ys[ys.count / 2], band = Int(height * 0.09)
            let changes = zip(xs, ys).filter { abs($0.1 - middle) <= band }
            concentrated = changes.count * 2 > xs.count
            xs = changes.map(\.0).sorted(); ys = changes.map(\.1)
            let a = xs.count / 40, b = xs.count - 1 - a
            eyes = CGRect(x: xs[a], y: ys[a], width: xs[b] - xs[a] + 1, height: ys[b] - ys[a] + 1)
            guard eyes.width > height * 0.08, eyes.height < height * 0.22, eyes.midY < foot.y - height * 0.36 else { return nil }
        }

        private static func light(_ pixels: Pixels, _ i: Int) -> Double {
            Double(Int(pixels.bytes[i]) + 2 * Int(pixels.bytes[i + 1]) + Int(pixels.bytes[i + 2])) / 4
        }

        /// How tall somebody with this face is in another picture. From eyes to soles is much less sensitive to small drawing errors
        /// than the width of an eye.
        fileprivate func measure(_ picture: Pixels, _ shape: Shape) -> (height: Double, found: Match)? {
            let found = find(in: picture, shape), tall = (shape.foot.y - found.center.y) * height / (foot.y - eyes.midY)
            guard found.open > 0.50, found.open > found.closed + 0.035, tall > shape.height * 0.65, tall < shape.height * 1.15 else { return nil }
            return (tall, found)
        }

        /// Normalised correlation of brightness. First find the face on a coarse grid, then refine the best match.
        fileprivate func find(in picture: Pixels, _ shape: Shape, carried: Bool = false) -> Match {
            let light = stride(from: 0, to: picture.bytes.count, by: 4).map { Self.light(picture, $0) }
            // A bent knee can put the centre of the feet far to one side. Use more of the
            // face to disambiguate a wider search, then measure scale to one percent.
            let box = carried ? eyes.insetBy(dx: -height * 0.075, dy: -height * 0.075)
                               : eyes.insetBy(dx: -eyes.width * 0.09, dy: -eyes.width * 0.14)
            let usual = shape.height / height
            var best = Match()
            func search(around center: CGPoint, reach: Double, step: Double, scales: [Double], angles: [Double] = [0], samples: Int) {
                var points: [(x: Double, y: Double, open: Double, closed: Double)] = []
                let spacing = box.width / Double(samples)
                for y in stride(from: box.minY + spacing / 2, to: box.maxY, by: spacing) {
                    for x in stride(from: box.minX + spacing / 2, to: box.maxX, by: spacing) {
                        guard x >= 0, y >= 0, x < Double(open.width), y < Double(open.height) else { continue }
                        let i = (Int(y) * open.width + Int(x)) * 4
                        points.append((x - eyes.midX, y - eyes.midY, Self.light(open, i), Self.light(closed, i)))
                    }
                }
                let count = Double(points.count)
                guard count > 10 else { return }
                let mean = points.reduce(0) { $0 + $1.open } / count, shut = points.reduce(0) { $0 + $1.closed } / count
                let norm = sqrt(points.reduce(0) { $0 + pow($1.open - mean, 2) }), other = sqrt(points.reduce(0) { $0 + pow($1.closed - shut, 2) })
                guard norm > 1 else { return }
                best = Match()
                for scale in scales where scale > 0 { for angle in angles {
                    let c = scale * cos(angle), s = scale * sin(angle)
                    let offsets = points.map { point in
                        let x = Int((point.x * c - point.y * s).rounded()), y = Int((point.y * c + point.x * s).rounded())
                        return (y * picture.width + x, (point.open - mean) / norm, (point.closed - shut) / max(1, other))
                    }
                    let hw = (box.width * c + box.height * abs(s)) / 2 + 1, hh = (box.height * c + box.width * abs(s)) / 2 + 1
                    let xs = stride(from: max(hw, center.x - reach), through: min(Double(picture.width) - hw, center.x + reach), by: step)
                    for y in stride(from: max(hh, center.y - reach), through: min(Double(picture.height) - hh, center.y + reach), by: step) {
                        for x in xs {
                            let start = Int(y) * picture.width + Int(x)
                            var sum = 0.0, squares = 0.0, a = 0.0, b = 0.0
                            for (offset, open, closed) in offsets {
                                let v = light[start + offset]
                                sum += v; squares += v * v; a += v * open; b += v * closed
                            }
                            let deviation = sqrt(max(1, squares - sum * sum / count))
                            if max(a, b) / deviation > max(best.open, best.closed) {
                                best = Match(center: CGPoint(x: Double(Int(x)) + 0.5, y: Double(Int(y)) + 0.5), scale: scale, angle: angle, open: a / deviation, closed: b / deviation)
                            }
                        }
                    }
                } }
            }
            let center = CGPoint(x: shape.foot.x + (eyes.midX - foot.x) * usual, y: shape.foot.y + (eyes.midY - foot.y) * usual)
            let step = max(1, shape.height / (carried ? 92 : 70))
            search(around: center, reach: shape.height * (carried ? 0.26 : 0.17), step: step,
                   scales: [0.72, 0.80, 0.88, 0.96, 1.04, 1.12].map { $0 * usual }, samples: carried ? 28 : 18)
            let coarse = best
            guard max(coarse.open, coarse.closed) > 0 else { return coarse }
            let steps = carried ? 8 : 4
            let scales = (-steps...steps).map { coarse.scale + Double($0) * usual * (0.08 / Double(steps)) }
            search(around: coarse.center, reach: ceil(step * 1.4), step: 1, scales: scales, samples: carried ? 52 : 42)
            // A head tilted to one side can leave the second eyelid in the wrong place.
            if best.open > 0.5, best.open > best.closed, best.open < 0.85 {
                let level = best
                search(around: level.center, reach: 3, step: 1, scales: (-2...2).map { level.scale + Double($0) * usual * 0.02 },
                       angles: (-4...4).map { Double($0) * 0.04 }, samples: 36)
            }
            return best
        }
    }
}

extension Outfit {
    /// A new pair of files gets a new fitting. Resizes share the measurements even if the first one is still being made.
    actor Fitting {
        let idle: URL, festive: URL
        private var cut: Outfit?

        init(idle: URL, festive: URL) { self.idle = idle; self.festive = festive }

        func dress(_ stance: Stance, size: CGFloat, scale: CGFloat, margin: CGFloat, cartoon: Bool, drawingsOnly: Bool = false) throws -> Dressed? {
            guard !Task.isCancelled else { return nil }
            let shots = try Outfit.pictures(festive, cartoon: cartoon)
            let usual = Resting.applies(to: idle) && (cut == nil || cut?.match != nil) ? try Outfit.pictures(idle, cartoon: cartoon) : []
            if cut == nil { cut = Outfit.choose(idle: usual, festive: shots, resting: Resting.applies(to: festive)) }
            guard !Task.isCancelled else { return nil }
            return cut?.draw(idle: usual, festive: shots, stance: stance, size: size, scale: scale, margin: margin, drawingsOnly: drawingsOnly)
        }
    }
}
