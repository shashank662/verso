import CoreGraphics
import Foundation

/// How the figure in one drawing lies over the figure in the next: a little larger, or a step to the side.
///
/// Two drawings of a move often aren't made to the same measure. Asked for what lies between them, macOS then blurs the whole body.
/// So the body is laid over itself first, and only what really moves, such as an arm, is left for macOS.
struct Alignment: Equatable {
    /// About the middle of the lower edge, where the feet are. The step is in parts of the height.
    var scale = 1.0, x = 0.0, y = 0.0
    static let none = Alignment()

    /// The way there, as far as `part` of it, for a picture of this size.
    func transform(_ part: Double, _ size: CGSize) -> CGAffineTransform {
        let scale = 1 + (self.scale - 1) * part, middle = size.width / 2
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: middle - middle * scale + x * part * size.height, ty: y * part * size.height)
    }
    /// And from the other side, for the drawing it leads to.
    func inverse(_ part: Double, _ size: CGSize) -> CGAffineTransform { transform(1, size).inverted().concatenating(transform(part, size)) }

    struct Found: Equatable {
        var way: Alignment
        /// How different the first figure still is on average once they lie over each other, from 0 to 96.
        var rest: Double
        /// The part of both figures together that is clearly something else then. One arm that goes up is hardly any of the average.
        var moved: Double
        /// Nobody would see it jump. A figure that is drawn a step further on still has to get there.
        var isCalm: Bool { moved < 0.07 && max(abs(way.scale - 1), abs(way.x), abs(way.y)) < 0.07 }
    }

    static func between(_ a: CGImage, _ b: CGImage) -> Found {
        let height = 72, width = max(1, Int((Double(a.width) / Double(a.height) * Double(height)).rounded()))
        guard let from = small(a, width, height), let to = small(b, width, height) else { return Found(way: .none, rest: 0, moved: 0) }
        // Only where the first one is drawn: what the second one holds in its hand says nothing about its body. The head and the trunk
        // count, because arms and legs are what moves.
        let spots = stride(from: 0, to: width * height, by: 1).filter { from[$0 * 4 + 3] > 128 }
        guard spots.count > 60 else { return Found(way: .none, rest: 0, moved: 0) }
        /// `exact` reads between the points of the small picture. At this size half a point is a visible step.
        func cost(_ look: Alignment, _ spots: [Int], exact: Bool = true) -> Double {
            let t = look.transform(1, CGSize(width: width, height: height))
            return from.withUnsafeBufferPointer { from in to.withUnsafeBufferPointer { to in
                var sum = 0.0
                for i in spots {
                    // Rows go from the top, and the transform from the bottom.
                    let px = t.a * (Double(i % width) + 0.5) + t.tx - 0.5, py = Double(height) - (t.d * (Double(height - 1 - i / width) + 0.5) + t.ty) - 0.5
                    let x = Int((exact ? px : px + 0.5).rounded(.down)), y = Int((exact ? py : py + 0.5).rounded(.down))
                    guard x >= 0, y >= 0, x < width - 1, y < height - 1 else { sum += 96; continue }
                    let j = (y * width + x) * 4, fx = px - Double(x), fy = py - Double(y)
                    var difference = 0.0
                    for c in 0..<4 {
                        let there = exact ? (Double(to[j + c]) * (1 - fx) + Double(to[j + 4 + c]) * fx) * (1 - fy) + (Double(to[j + width * 4 + c]) * (1 - fx) + Double(to[j + width * 4 + 4 + c]) * fx) * fy : Double(to[j + c])
                        difference = max(difference, abs(Double(from[i * 4 + c]) - there))
                    }
                    sum += min(difference, 96)
                }
                return sum / Double(spots.count)
            } }
        }
        func result(_ look: Alignment, _ rest: Double) -> Found {
            let back = look.transform(1, CGSize(width: width, height: height)).inverted()
            var both = 0, other = 0
            for j in 0..<width * height {
                let point = CGPoint(x: Double(j % width) + 0.5, y: Double(height - 1 - j / width) + 0.5).applying(back)
                let x = Int(point.x.rounded(.down)), y = height - 1 - Int(point.y.rounded(.down)), isInside = x >= 0 && y >= 0 && x < width && y < height
                let i = isInside ? (y * width + x) * 4 : -1
                guard to[j * 4 + 3] > 128 || i >= 0 && from[i + 3] > 128 else { continue }
                both += 1
                for c in 0..<4 where abs((i >= 0 ? Int(from[i + c]) : 0) - Int(to[j * 4 + c])) > 80 { other += 1; break }
            }
            return Found(way: look, rest: rest, moved: both == 0 ? 0 : Double(other) / Double(both))
        }
        let still = cost(.none, spots)
        // A picture without a figure has edges, and they would show if it moved.
        guard still > 6, spots.count < width * height * 9 / 10 else { return result(.none, still) }
        // First roughly, with a few of the spots. The best few are then looked at more closely, because the very best of the rough ones can
        // be a wrong size that happens to lie well.
        let few = stride(from: 0, to: spots.count, by: 7).map { spots[$0] }, more = stride(from: 0, to: spots.count, by: 3).map { spots[$0] }, step = 1 / Double(height)
        var rough: [(look: Alignment, cost: Double)] = []
        for scale in stride(from: 0.76, through: 1.28, by: 0.04) { for x in stride(from: -12.0, through: 12, by: 2) { for y in stride(from: -6.0, through: 6, by: 2) {
            let look = Alignment(scale: scale, x: x * step, y: y * step)
            rough.append((look, cost(look, few, exact: false)))
        } } }
        var best = Alignment.none, least = still
        for start in rough.sorted(by: { $0.cost < $1.cost }).prefix(4) {
            var here = start.look, value = cost(here, more), size = 0.02, move = step
            while size > 0.002 {
                let middle = here
                for s in -1...1 { for x in -1...1 { for y in -1...1 {
                    let look = Alignment(scale: middle.scale + Double(s) * size, x: middle.x + Double(x) * move, y: middle.y + Double(y) * move), other = cost(look, more)
                    if other < value { (here, value) = (look, other) }
                } } }
                // Only once there is nothing better around.
                if here == middle { (size, move) = (size / 2, move / 2) }
            }
            value = cost(here, spots)
            if value < least { (best, least) = (here, value) }
        }
        // Another pose altogether has no better place. Then it stays where it is.
        return least < still * 0.8 ? result(best, least) : result(.none, still)
    }

    private static func small(_ image: CGImage, _ width: Int, _ height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDone = bytes.withUnsafeMutableBytes { raw in
            guard let pen = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            pen.interpolationQuality = .medium
            pen.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return isDone ? bytes : nil
    }

    static func moved(_ image: CGImage, _ transform: CGAffineTransform) -> CGImage? {
        guard let pen = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        pen.interpolationQuality = .high
        pen.concatenate(transform)
        pen.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pen.makeImage()
    }
}
