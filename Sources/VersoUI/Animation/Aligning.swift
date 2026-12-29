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
        func cost(_ look: Alignment) -> Double {
            let t = look.transform(1, CGSize(width: width, height: height))
            var sum = 0.0
            for i in spots {
                // Rows go from the top, and the transform from the bottom.
                let px = Double(i % width) + 0.5, py = Double(height - 1 - i / width) + 0.5
                let x = Int((t.a * px + t.tx).rounded(.down)), y = height - 1 - Int((t.d * py + t.ty).rounded(.down))
                guard x >= 0, y >= 0, x < width, y < height else { sum += 255; continue }
                let j = (y * width + x) * 4
                var difference = 0
                for c in 0..<4 { difference = max(difference, abs(Int(from[i * 4 + c]) - Int(to[j + c]))) }
                sum += Double(min(difference, 96))
            }
            return sum / Double(spots.count)
        }
        let still = cost(.none)
        guard still > 6 else { return (.none, still) }
        var best = Alignment.none, least = still, steps = (scale: 0.04, move: 3.0 / Double(height))
        for scale in stride(from: 0.76, through: 1.28, by: 0.04) { for x in stride(from: -12.0, through: 12, by: 3) { for y in stride(from: -6.0, through: 6, by: 3) {
            let look = Alignment(scale: scale, x: x / Double(height), y: y / Double(height)), value = cost(look)
            if value < least { (best, least) = (look, value) }
        } } }
        for _ in 0..<4 {
            steps = (steps.scale / 2, steps.move / 2)
            let middle = best
            for s in -1...1 { for x in -1...1 { for y in -1...1 {
                let look = Alignment(scale: middle.scale + Double(s) * steps.scale, x: middle.x + Double(x) * steps.move, y: middle.y + Double(y) * steps.move), value = cost(look)
                if value < least { (best, least) = (look, value) }
            } } }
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
