import CoreGraphics

/// Three pictures that should be the same drawing with the eyes open, half closed and closed.
///
/// A generator draws each of them anew: a hair's breadth to one side, a touch larger, a line a little thicker. Shown one after the
/// other as they are, the whole figure would twitch at every blink. So they are laid on top of each other here, and only the eyelids
/// are taken from the second and the third.
struct Blink {
    typealias Pixels = SpriteSheet.Pixels
    /// Nothing but the eyes and a few outlines has changed.
    let isResting: Bool
    /// The eyes are closed in the third one. They never are behind a mask.
    let closes: Bool
    /// The same three, and nothing moves but the eyelids. As they came, when they aren't the same drawing.
    let poses: [CGImage]
    /// What has changed besides the eyes, as a part of the figure.
    let rest: Double

    init?(_ pictures: [CGImage]) {
        guard pictures.count == 3, case let small = pictures.compactMap(SpriteSheet.sample), small.count == 3, small.allSatisfy({ $0.width == small[0].width }),
              let figure = small[0].content(in: (0..<small[0].width, 0..<small[0].height)) else { return nil }
        let everything = (x: 0..<small[0].width, y: 0..<small[0].height), tall = figure.y.count
        let ground = (x: figure.x.lowerBound + figure.x.count / 2, y: figure.y.upperBound)
        let moves = small.map { picture in
            // Where it stands first, then how large it is.
            let near = Self.lay(picture, on: small[0], .init(ground: ground), reach: 5, in: everything, step: 2)
            return [0.985, 0.99, 0.995, 1.005, 1.01, 1.015].reduce(near) { best, zoom in
                var other = best.move
                other.zoom = zoom
                let found = Self.lay(picture, on: small[0], other, reach: 1, in: everything, step: 2)
                return found.distance < best.distance ? found : best
            }.move
        }
        let changes = zip(small, moves).map { Self.changes($0, $1, from: small[0]) }

        // The eyes are where most has changed in the third: somewhere in the upper part, in an area that is low and no wider than a face.
        let upper = changes[2].filter { $0.y < figure.y.lowerBound + tall * 62 / 100 }.sorted { $0.x < $1.x }, band = max(6, tall / 11)
        var found: ArraySlice<(x: Int, y: Int)> = []
        for top in figure.y.lowerBound..<figure.y.lowerBound + max(1, tall * 62 / 100) {
            let row = upper.filter { (top..<top + band).contains($0.y) }
            var start = 0
            for (end, point) in row.enumerated() {
                while point.x - row[start].x > tall * 45 / 100 { start += 1 }
                if end - start >= found.count { found = row[start...end] }
            }
        }
        var eyes: (x: Range<Int>, y: Range<Int>)?
        if found.count >= max(8, figure.count / 2500), var top = found.map(\.y).min(), var bottom = found.map(\.y).max() {
            // Without the odd speck to the left and the right.
            let few = found.count / 50, xs = found.map(\.x)
            var (left, right) = (xs[few], xs[xs.count - 1 - few])
            // On a tilted head one eye is lower than the other. And where the lashes of the closed eye lie on the dark of the open one,
            // nothing seems to change, but below that it goes on.
            let reach = max(4, tall / 24), margin = max(4, tall / 45)
            while true {
                let near = upper.filter { $0.x >= left - reach && $0.x <= right + reach && $0.y >= top - reach && $0.y <= bottom + reach }
                let new = (left: near.map(\.x).min() ?? left, right: near.map(\.x).max() ?? right, top: near.map(\.y).min() ?? top, bottom: near.map(\.y).max() ?? bottom)
                if new == (left, right, top, bottom) || new.bottom - new.top > tall / 5 || new.right - new.left > tall / 2 { break }
                (left, right, top, bottom) = new
            }
            eyes = (left - margin..<right + margin + 1, top - margin..<bottom + margin * 3 / 2 + 1)
        }
        let others = changes.dropFirst().map { points in points.count { point in eyes.map { !$0.x.contains(point.x) || !$0.y.contains(point.y) } ?? true } }
        rest = Double(others.max() ?? 0) / Double(max(figure.count, 1))
        // Of real sheets, those for resting have stayed below 0.003, however much they were shaken, and celebrations begin at 0.023.
        isResting = rest < (eyes == nil ? 0.004 : 0.01)
        closes = isResting && eyes != nil
        guard isResting else { poses = pictures; return }
        guard let eyes, let open = Pixels(pictures[0]) else { poses = Array(repeating: pictures[0], count: 3); return }
        // In full size, and only by what is around the eyes.
        let zoom = Double(open.height) / Double(small[0].height)
        func full(_ range: Range<Int>, _ more: Int, _ end: Int) -> Range<Int> {
            let low = min(max(0, Int(Double(range.lowerBound - more) * zoom)), end - 1)
            return low..<min(max(low + 1, Int(Double(range.upperBound + more) * zoom)), end)
        }
        let face = (x: full(eyes.x, tall / 12, open.width), y: full(eyes.y, tall / 12, open.height)), lids = (x: full(eyes.x, 0, open.width), y: full(eyes.y, 0, open.height))
        poses = [pictures[0]] + zip(pictures, moves).dropFirst().map { picture, move in
            guard let lid = Pixels(picture), lid.width == open.width, lid.height == open.height else { return pictures[0] }
            var near = move
            (near.x, near.y) = (Int((Double(move.x) * zoom).rounded()), Int((Double(move.y) * zoom).rounded()))
            near.ground = (Int(Double(move.ground.x) * zoom), Int(Double(move.ground.y) * zoom))
            return Self.paste(lid, Self.lay(lid, on: open, near, reach: Int(zoom) + 1, in: face, step: 2).move, into: open, lids, feather: max(2, 2 * zoom)) ?? pictures[0]
        }
    }

    /// How a picture has to be moved to lie on another one. It grows and shrinks around the place where the figure stands.
    private struct Move {
        var x = 0, y = 0, zoom = 1.0
        var ground: (x: Int, y: Int)
        /// Where something in the other picture comes from.
        func source(_ x: Int, _ y: Int) -> (x: Int, y: Int) {
            let (u, v) = (x - self.x, y - self.y)
            return zoom == 1 ? (u, v) : (ground.x + Int((Double(u - ground.x) / zoom).rounded()), ground.y + Int((Double(v - ground.y) / zoom).rounded()))
        }
    }

    /// Tries every place up to `reach` pixels away.
    private static func lay(_ b: Pixels, on a: Pixels, _ start: Move, reach: Int, in area: (x: Range<Int>, y: Range<Int>), step: Int) -> (move: Move, distance: Int) {
        let (w, h) = (a.width, a.height)
        return a.bytes.withUnsafeBufferPointer { a in b.bytes.withUnsafeBufferPointer { b in
            func distance(_ move: Move, atMost least: Int) -> Int {
                var sum = 0
                for y in stride(from: area.y.lowerBound, to: area.y.upperBound, by: step) {
                    for x in stride(from: area.x.lowerBound, to: area.x.upperBound, by: step) {
                        let i = (y * w + x) * 4, (u, v) = move.source(x, y), isInside = u >= 0 && u < w && v >= 0 && v < h, j = isInside ? (v * w + u) * 4 : 0
                        for c in 0..<4 { sum += abs(Int(a[i + c]) - (isInside ? Int(b[j + c]) : 0)) }
                    }
                    if sum >= least { return least }
                }
                return sum
            }
            var best = start, least = distance(start, atMost: .max)
            for dy in -reach...reach { for dx in -reach...reach {
                var move = start
                (move.x, move.y) = (start.x + dx, start.y + dy)
                let sum = distance(move, atMost: least)
                if sum < least { (best, least) = (move, sum) }
            } }
            return (best, least)
        } }
    }

    /// Where more than an outline is different: everything around such a pixel is, too.
    private static func changes(_ b: Pixels, _ move: Move, from a: Pixels) -> [(x: Int, y: Int)] {
        let (w, h) = (a.width, a.height)
        var isOther = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4, (u, v) = move.source(x, y), isInside = u >= 0 && u < w && v >= 0 && v < h, j = isInside ? (v * w + u) * 4 : 0
            isOther[y * w + x] = (0..<4).contains { abs(Int(a.bytes[i + $0]) - (isInside ? Int(b.bytes[j + $0]) : 0)) > 48 }
        } }
        var found: [(x: Int, y: Int)] = []
        for y in 1..<max(2, h - 1) where h > 2 { for x in 1..<max(2, w - 1) where w > 2 && isOther[y * w + x] {
            if (y - 1...y + 1).allSatisfy({ row in (x - 1...x + 1).allSatisfy { isOther[row * w + $0] } }) { found.append((x, y)) }
        } }
        return found
    }

    /// The eyelids of one on the face of the other, with soft edges.
    private static func paste(_ lid: Pixels, _ move: Move, into open: Pixels, _ area: (x: Range<Int>, y: Range<Int>), feather: Double) -> CGImage? {
        var result = open
        for y in area.y { for x in area.x {
            let (u, v) = move.source(x, y)
            guard u >= 0, u < lid.width, v >= 0, v < lid.height else { continue }
            let edge = Double(min(x - area.x.lowerBound, area.x.upperBound - 1 - x, y - area.y.lowerBound, area.y.upperBound - 1 - y)), weight = min(1, (edge + 0.5) / feather)
            let i = (y * open.width + x) * 4, j = (v * lid.width + u) * 4
            for c in 0..<4 { result.bytes[i + c] = UInt8((Double(lid.bytes[j + c]) * weight + Double(open.bytes[i + c]) * (1 - weight)).rounded()) }
        } }
        return result.image()
    }
}
