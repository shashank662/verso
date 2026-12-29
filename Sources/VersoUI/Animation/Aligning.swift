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

    /// And how much is still different once they lie over each other, from 0 to 96.
    static func between(_ a: CGImage, _ b: CGImage) -> (way: Alignment, rest: Double) {
        let height = 72, width = max(1, Int((Double(a.width) / Double(a.height) * Double(height)).rounded()))
        guard let from = small(a, width, height), let to = small(b, width, height) else { return (.none, 0) }
        // Only where the first one is drawn: what the second one holds in its hand says nothing about its body. The head and the trunk
        // count, because arms and legs are what moves.
        let spots = stride(from: 0, to: width * height, by: 1).filter { from[$0 * 4 + 3] > 128 }
        guard spots.count > 60 else { return (.none, 0) }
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
        let still = cost(.none, spots)
        guard still > 6 else { return (.none, still) }
        // First roughly, with every fifth spot. The best few are then looked at more closely, because the very best of the rough ones can
        // be a wrong size that happens to lie well.
        let few = spots.enumerated().filter { $0.offset % 5 == 0 }.map(\.element), step = 1 / Double(height)
        var rough: [(look: Alignment, cost: Double)] = []
        for scale in stride(from: 0.76, through: 1.28, by: 0.04) { for x in stride(from: -12.0, through: 12, by: 2) { for y in stride(from: -6.0, through: 6, by: 2) {
            let look = Alignment(scale: scale, x: x * step, y: y * step)
            rough.append((look, cost(look, few, exact: false)))
        } } }
        var best = Alignment.none, least = still
        for start in rough.sorted(by: { $0.cost < $1.cost }).prefix(5) {
            var here = start.look, value = cost(here, spots), size = 0.02, move = step
            while size > 0.002 {
                let middle = here
                for s in -1...1 { for x in -1...1 { for y in -1...1 {
                    let look = Alignment(scale: middle.scale + Double(s) * size, x: middle.x + Double(x) * move, y: middle.y + Double(y) * move), other = cost(look, spots)
                    if other < value { (here, value) = (look, other) }
                } } }
                // Only once there is nothing better around.
                if here == middle { (size, move) = (size / 2, move / 2) }
            }
            if value < least { (best, least) = (here, value) }
        }
        // Another pose altogether has no better place. Then it stays where it is.
        return least < still * 0.8 ? (best, least) : (.none, still)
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
