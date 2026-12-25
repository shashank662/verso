import CoreGraphics
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers
import VersoCore

/// Turns a picture with a coloured backdrop, or a whole sheet of frames, into something that can float.
///
/// Image generators make stills, not animations. What they can do is draw all the frames next to each other on plain
/// green. This cuts such a sheet apart, takes the green away and writes an ordinary animated PNG.
enum SpriteSheet {
    struct Grid: Equatable { var columns: Int, rows: Int }

    /// Pixels as four bytes each, premultiplied RGBA.
    struct Pixels {
        let width: Int, height: Int
        var bytes: [UInt8]

        init?(_ image: CGImage) {
            (width, height) = (image.width, image.height)
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = Self.context(buffer.baseAddress, width, height) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            if !drawn { return nil }
        }

        init(width: Int, height: Int) { (self.width, self.height) = (width, height); bytes = [UInt8](repeating: 0, count: width * height * 4) }

        private static func context(_ data: UnsafeMutableRawPointer?, _ width: Int, _ height: Int) -> CGContext? {
            CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }

        func image() -> CGImage? {
            var copy = bytes
            return copy.withUnsafeMutableBytes { Self.context($0.baseAddress, width, height)?.makeImage() }
        }

        /// Every move and outfit stands on the same lowest tenth of the figure.
        static func footRows(_ rows: Range<Int>) -> Range<Int> {
            rows.upperBound - max(1, rows.count / 10)..<rows.upperBound
        }

        func feet(of area: (x: Range<Int>, y: Range<Int>, count: Int)) -> (x: Range<Int>, y: Range<Int>, count: Int) {
            content(in: (area.x, Self.footRows(area.y))) ?? area
        }

        /// The area that has anything in it. Specks that are almost transparent do not count.
        func content(in area: (x: Range<Int>, y: Range<Int>), threshold: UInt8 = 40) -> (x: Range<Int>, y: Range<Int>, count: Int)? {
            var left = Int.max, right = -1, top = Int.max, bottom = -1, count = 0
            for y in area.y { for x in area.x where bytes[(y * width + x) * 4 + 3] > threshold { left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y); count += 1 } }
            return right < 0 ? nil : (left..<right + 1, top..<bottom + 1, count)
        }
    }

    /// Imports a still picture if its backdrop is a strong plain colour. Returns the new file, or nil when the picture is
    /// something else and should be used as it is.
    static func convert(_ url: URL, into folder: URL, pose: Pose) throws -> URL? {
        try convert(IconLoader.read(url), into: folder, pose: pose)
    }

    static let maxPixels = 40_000_000

    static func still(_ picture: IconLoader.Picture, sheetOnly: Bool = true) throws -> Pixels? {
        guard let source = picture.source, CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
        if width > maxPixels / height {
            // Check the layout on a small copy. A camera photo can go straight to the
            // normal loader without allocating a full sheet of pixels here.
            if !sheetOnly {
                guard var sample = Pixels(try IconLoader.thumbnail(picture, side: 640)) else { throw IconProblem.unreadable }
                if removeBackdrop(&sample) || isCutOut(sample) {
                    removeLines(&sample)
                    guard try layout(sample) != nil else { return nil }
                } else if !looksLikeSheet(sample) { return nil }
            }
            throw CheckProblem("This sheet is too large. Try one up to \(maxPixels / 1_000_000) megapixels.")
        }
        // Leave upright pictures on the original path, with no resampling or colour change.
        if (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1 {
            return CGImageSourceCreateImageAtIndex(source, 0, nil).flatMap(Pixels.init)
        }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).flatMap(Pixels.init)
    }

    static func convert(_ picture: IconLoader.Picture, into folder: URL, pose: Pose) throws -> URL? {
        guard var pixels = try still(picture, sheetOnly: false) else { return nil }
        let keyed = removeBackdrop(&pixels)
        if !keyed && !isCutOut(pixels) {
            if looksLikeSheet(pixels) { throw CheckProblem(backgroundAdvice) }
            return nil
        }
        removeLines(&pixels)
        let frames: [CGImage]
        if let grid = try layout(pixels) { frames = cut(pixels, grid, stands: pose != .held) }
        else if keyed, let single = trimmed(pixels) { frames = [single] }
        else { return nil }
        guard !frames.isEmpty else { return nil }
        var rest = pose == .idle ? restingPoses(frames) : nil
        if let poses = rest, let blink = Blink(poses.map(\.image)), blink.closes { rest = Array(zip(blink.poses, poses.map(\.seconds))) }
        if Pose.festive.contains(pose), let blink = blink(frames), blink.isResting { rest = restingSequence(blink.poses + frames[3...]) }
        let target = folder.appending(path: "\(pose.rawValue)-\(UUID().uuidString.prefix(8))" + (rest == nil ? ".png" : Resting.mark))
        try write(rest ?? sequence(frames, for: pose), to: target)
        return target
    }

    static let standard = Grid(columns: 4, rows: 2)
    static let backgroundAdvice = "The background has to be plain green. Fill it with #00FF00 right to the edges."
    static func missing(_ frame: Int) -> String { "Frame \(frame) is missing. Put frames 1 to 4 on top and 5 to 7 below." }

    static func isCutOut(_ pixels: Pixels) -> Bool {
        let w = pixels.width, h = pixels.height
        return (0..<w).count { pixels.bytes[$0 * 4 + 3] < 40 && pixels.bytes[((h - 1) * w + $0) * 4 + 3] < 40 } > w * 3 / 4
    }

    /// Never try to erase a white or patterned ground. Look for the signature of the requested
    /// sheet instead: seven figures away from the edges and an empty last cell.
    private static func looksLikeSheet(_ pixels: Pixels) -> Bool {
        let w = pixels.width, h = pixels.height
        guard w >= 80, h >= 40, (1.5...2.6).contains(Double(w) / Double(h)) else { return false }
        let boxes = cells(w, h, standard)
        func color(_ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 4
            return Int(pixels.bytes[i] >> 5) * 64 + Int(pixels.bytes[i+1] >> 5) * 8 + Int(pixels.bytes[i+2] >> 5)
        }
        var ground = Set<Int>()
        for box in boxes {
            for x in stride(from: box.x.lowerBound, to: box.x.upperBound, by: max(1, box.x.count / 100)) {
                ground.insert(color(x, box.y.lowerBound))
                ground.insert(color(x, box.y.upperBound - 1))
            }
            for y in stride(from: box.y.lowerBound, to: box.y.upperBound, by: max(1, box.y.count / 100)) {
                ground.insert(color(box.x.lowerBound, y))
                ground.insert(color(box.x.upperBound - 1, y))
            }
        }
        for (index, box) in boxes.enumerated() {
            var ink = 0, samples = 0
            for y in stride(from: box.y.lowerBound, to: box.y.upperBound, by: max(1, box.y.count / 48)) {
                for x in stride(from: box.x.lowerBound, to: box.x.upperBound, by: max(1, box.x.count / 48)) {
                    samples += 1
                    if !ground.contains(color(x, y)) { ink += 1 }
                }
            }
            if (ink > samples / 25) != (index < 7) { return false }
        }
        return true
    }

    /// A hole in a seven-frame sheet can make a coarser grid look valid. Check for it
    /// before accepting a column containing two drawings as a single picture.
    static func layout(_ pixels: Pixels) throws -> Grid? {
        let found = grid(of: pixels)
        if (found.map { $0.columns * $0.rows } ?? 1) < 8 {
            let boxes = cells(pixels.width, pixels.height, standard)
            let filled = boxes.map { isFigure($0, pixels) }
            if filled.last == false, filled.count(where: { $0 }) == 6, let gap = filled.firstIndex(of: false),
               boxes.enumerated().allSatisfy({ index, cell in
                   guard filled[index], let ink = pixels.content(in: cell) else { return true }
                   return ink.x.lowerBound > cell.x.lowerBound && ink.x.upperBound < cell.x.upperBound
                       && ink.y.lowerBound > cell.y.lowerBound && ink.y.upperBound < cell.y.upperBound
               }) { throw CheckProblem(missing(gap + 1)) }
        }
        return found
    }

    // MARK: The backdrop

    /// Takes away a plain, strongly coloured backdrop, including where it shows through between arm and body. Returns false,
    /// changing nothing, when there is none.
    static func removeBackdrop(_ pixels: inout Pixels) -> Bool {
        let (w, h) = (pixels.width, pixels.height)
        guard w > 8, h > 8 else { return false }
        func color(_ x: Int, _ y: Int) -> SIMD3<Float> { let i = (y * w + x) * 4; return SIMD3(Float(pixels.bytes[i]), Float(pixels.bytes[i + 1]), Float(pixels.bytes[i + 2])) }
        // The frame around the picture tells what the backdrop is. If a line was drawn around everything, a little further in does.
        func backdrop(at inset: Int) -> SIMD3<Float>? {
            var edge: [SIMD3<Float>] = []
            for x in stride(from: inset, to: w - inset, by: max(1, w / 200)) { edge.append(color(x, inset)); edge.append(color(x, h - 1 - inset)) }
            for y in stride(from: inset, to: h - inset, by: max(1, h / 200)) { edge.append(color(inset, y)); edge.append(color(w - 1 - inset, y)) }
            let usual = SIMD3(median(edge.map(\.x)), median(edge.map(\.y)), median(edge.map(\.z)))
            return edge.count(where: { distance($0, usual) < 40 }) > edge.count * 9 / 10 ? usual : nil
        }
        func isStrong(_ c: SIMD3<Float>) -> Bool { c.max() - c.min() > 90 }
        guard let backdrop = [backdrop(at: 1), backdrop(at: max(2, min(w, h) / 80))].compactMap({ $0 }).first(where: isStrong) else { return false }
        // Only green, blue or magenta. White or grey could be part of the figure as well.
        let strong = backdrop.y - max(backdrop.x, backdrop.z) > 90 ? 1 : backdrop.z - max(backdrop.x, backdrop.y) > 90 ? 2 : min(backdrop.x, backdrop.z) - backdrop.y > 90 ? 3 : 0
        guard strong > 0 else { return false }

        /// How much of the backdrop's own colour is in a pixel.
        func excess(_ c: SIMD3<Float>) -> Float { switch strong { case 1: c.y - max(c.x, c.z); case 2: c.z - max(c.x, c.y); default: min(c.x, c.z) - c.y } }
        let full = excess(backdrop)
        // Bright paint inside a figure can share the key's hue. A shadow on the backdrop
        // has very little of the other channels, however bright or dark it is.
        func isPaint(_ c: SIMD3<Float>) -> Bool {
            switch strong {
            case 1: c.x + c.z > c.y * 0.3
            case 2: c.x + c.y > c.z * 0.3
            default: c.y > min(c.x, c.z) * 0.15
            }
        }
        // Light fades into the backdrop in small steps. Start inside gaps too, where even the clearest
        // patch can have a faint tint. Dark paint must not be reachable by way of a shadow.
        let possible: UInt8 = 1, light: UInt8 = 2, pure: UInt8 = 3
        let (tint, edge) = pixels.bytes.withUnsafeBufferPointer { bytes in
            var tint = [UInt8](repeating: 0, count: w * h)
            func rgb(_ p: Int) -> SIMD3<Float> { SIMD3(Float(bytes[p * 4]), Float(bytes[p * 4 + 1]), Float(bytes[p * 4 + 2])) }
            for p in tint.indices {
                let c = rgb(p), amount = excess(c), share = amount / full
                if share >= 0.86 { tint[p] = pure }
                else if share >= 0.75 && !isPaint(c) { tint[p] = light }
                else if share > 0.06 {
                    // As the key fades the other colour takes its place. Their sum stays bright.
                    let key = strong == 3 ? min(c.x, c.z) : c.max()
                    if key + (key - amount) >= full * 0.86 { tint[p] = possible }
                }
            }
            let edge = within(max(3, w / 500), width: w, height: h) { tint[$0] == pure }

            // On the lamp sheet, 95% of steps in the bright green fringe were at most 47 levels
            // per channel. Keep the outer edge below the 37 per step of skin antialiased over three pixels.
            func spread(_ direction: Int) {
                let forward = direction > 0, first = forward ? 0 : w - 1
                for p in stride(from: forward ? 0 : tint.count - 1, to: forward ? tint.count : -1, by: direction) where tint[p] == possible {
                    let x = p % w, previous = p - direction * w, c = rgb(p), limit: Float = edge[p] ? 32 : 48
                    // Following a curved outline can hide a sharp step across it.
                    if edge[p], x > 0, x + 1 < w, p >= w, p + w < tint.count,
                       max(distance(rgb(p - 1), rgb(p + 1)), distance(rgb(p - w), rgb(p + w))) > 48 {
                        tint[p] = 0
                        continue
                    }
                    func from(_ q: Int) -> Bool { tint[q] >= light && distance(c, rgb(q)) <= limit }
                    if x != first && from(p - direction) { tint[p] = light; continue }
                    guard tint.indices.contains(previous) else { continue }
                    if from(previous) || (x > 0 && from(previous - 1)) || (x + 1 < w && from(previous + 1)) { tint[p] = light }
                }
            }
            // A second trip round catches paths that turn behind a flame. No queue the size of the sheet.
            for _ in 0..<2 { spread(1); spread(-1) }
            return (tint, edge)
        }
        pixels.bytes.withUnsafeMutableBufferPointer { bytes in
            for i in stride(from: 0, to: bytes.count, by: 4) {
                var c = SIMD3(Float(bytes[i]), Float(bytes[i + 1]), Float(bytes[i + 2]))
                let share = excess(c) / full
                if share <= 0.06 || (!edge[i / 4] && tint[i / 4] != light && isPaint(c)) { continue }
                let alpha = share >= 0.86 ? 0 : 1 - (share - 0.06) / 0.80
                if alpha <= 0.02 { bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0; bytes[i + 3] = 0; continue }
                // An edge pixel is part figure, part backdrop. Take the backdrop's part out, then any tint it left behind.
                c = simd_clamp((c - backdrop * (1 - alpha)) / alpha, SIMD3(repeating: 0), SIMD3(repeating: 255))
                switch strong { case 1: c.y = min(c.y, max(c.x, c.z)); case 2: c.z = min(c.z, max(c.x, c.y)); default: let m = min(c.x, c.z) - c.y; if m > 0 { c.x -= m; c.z -= m } }
                bytes[i] = UInt8(c.x * alpha); bytes[i + 1] = UInt8(c.y * alpha); bytes[i + 2] = UInt8(c.z * alpha); bytes[i + 3] = UInt8(alpha * 255)
            }
        }
        if strong == 1 { calmEdges(&pixels) }
        return true
    }

    /// Everything that is no further than `reach` from something: first along the rows, then along the columns.
    private static func within(_ reach: Int, width w: Int, height h: Int, of isIt: (Int) -> Bool) -> [Bool] {
        // Look ahead by reach so each pixel is checked once. On the way down we can write
        // over the same mask: the most recent hit is all we need from the rows already read.
        var isNear = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            let start = y * w
            var last = -2 * reach - 1
            for x in 0..<w + reach {
                if x < w && isIt(start + x) { last = x }
                if x >= reach { isNear[start + x - reach] = x - last <= 2 * reach }
            }
        }
        let vertical = min(h, reach)
        for x in 0..<w {
            var last = -2 * vertical - 1
            for y in 0..<h + vertical {
                if y < h && isNear[y * w + x] { last = y }
                if y >= vertical { isNear[(y - vertical) * w + x] = y - last <= 2 * vertical }
            }
        }
        return isNear
    }

    /// Generated pictures are saved with coarse colour, so the green also bleeds a few pixels into the figure. On skin that
    /// looks sickly. Near the edges, pale warm colours lose what they have too much of. A strong yellow is meant to be yellow.
    private static func calmEdges(_ pixels: inout Pixels, reach: Int = 4) {
        let (w, h) = (pixels.width, pixels.height)
        let isNear = pixels.bytes.withUnsafeBufferPointer { bytes in within(reach, width: w, height: h) { bytes[$0 * 4 + 3] < 128 } }
        pixels.bytes.withUnsafeMutableBufferPointer { bytes in
            for p in 0..<w * h where isNear[p] {
                let i = p * 4, r = Float(bytes[i]), g = Float(bytes[i + 1]), b = Float(bytes[i + 2])
                guard bytes[i + 3] > 0, r >= b, r > 0 else { continue }
                let excess = g - (r + b) / 2 * 1.05
                guard excess > 0 else { continue }
                let pale = min(max((b / r - 0.30) / 0.25, 0), 1)
                bytes[i + 1] = UInt8(g - excess * pale)
            }
        }
    }

    /// Some generators draw thin lines between the cells although they were asked not to. Nothing else reaches from one edge
    /// to the other and is only a few pixels thin.
    static func removeLines(_ pixels: inout Pixels) {
        let (w, h) = (pixels.width, pixels.height)
        /// Runs of rows or columns that are solid almost all the way.
        func lines(_ count: Int, _ length: Int, _ alpha: (Int, Int) -> UInt8) -> [Range<Int>] {
            let solid = (0..<count).map { i in (0..<length).count { alpha(i, $0) > 40 } > length * 95 / 100 }
            var runs: [Range<Int>] = [], start: Int?
            for i in 0...count {
                if i < count, solid[i] { start = start ?? i } else if let from = start { runs.append(from..<i); start = nil }
            }
            return runs.filter { $0.count <= max(6, count / 150) }
        }
        let columns = lines(w, h) { x, y in pixels.bytes[(y * w + x) * 4 + 3] }, rows = lines(h, w) { y, x in pixels.bytes[(y * w + x) * 4 + 3] }
        /// The line itself goes completely, and so does the faint edge it leaves on both sides.
        func wipe(_ line: Range<Int>, _ count: Int, _ length: Int, _ index: (Int, Int) -> Int) {
            for i in max(0, line.lowerBound - 2)..<min(count, line.upperBound + 2) {
                for j in 0..<length {
                    let at = index(i, j) * 4
                    if line.contains(i) || pixels.bytes[at + 3] < 200 { for c in 0..<4 { pixels.bytes[at + c] = 0 } }
                }
            }
        }
        for line in columns { wipe(line, w, h) { $1 * w + $0 } }
        for line in rows { wipe(line, h, w) { $0 * w + $1 } }
    }

    private static func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
    private static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { let d = abs(a - b); return max(d.x, d.y, d.z) }

    // MARK: The grid

    static func cells(_ w: Int, _ h: Int, _ grid: Grid) -> [(x: Range<Int>, y: Range<Int>)] {
        (0..<grid.rows).flatMap { row in (0..<grid.columns).map { column in (column * w / grid.columns..<(column + 1) * w / grid.columns, row * h / grid.rows..<(row + 1) * h / grid.rows) } }
    }

    /// Finds how the sheet is divided: the finest even grid whose lines run through empty space and whose cells all hold a
    /// figure. Cells at the end may be empty. nil for a single picture.
    static func grid(of pixels: Pixels) -> Grid? {
        let (w, h) = (pixels.width, pixels.height)
        // The tip of a sword may touch the line. A figure in the way covers far more of it.
        func isClear(column x: Int) -> Bool { (0..<h).count { pixels.bytes[($0 * w + x) * 4 + 3] > 40 } <= h * 3 / 200 }
        func isClear(row y: Int) -> Bool { (0..<w).count { pixels.bytes[(y * w + $0) * 4 + 3] > 40 } <= w * 3 / 200 }
        var best: Grid?
        for rows in 1...6 where (1..<max(rows, 1)).allSatisfy({ isClear(row: $0 * h / rows) }) {
            for columns in 1...8 where rows * columns > 1 && rows * columns > (best.map { $0.rows * $0.columns } ?? 1) {
                guard (1..<max(columns, 1)).allSatisfy({ isClear(column: $0 * w / columns) }) else { continue }
                let filled = cells(w, h, Grid(columns: columns, rows: rows)).map { isFigure($0, pixels) }
                let count = filled.lastIndex(of: true).map { $0 + 1 } ?? 0
                // No holes, and at most a row's worth of empty cells at the end.
                if count > 1, filled.prefix(count).allSatisfy({ $0 }), rows * columns - count < columns { best = Grid(columns: columns, rows: rows) }
            }
        }
        return best
    }

    /// Something of substance, not just a small mark in an otherwise empty cell.
    static func isFigure(_ cell: (x: Range<Int>, y: Range<Int>), _ pixels: Pixels) -> Bool {
        guard let content = pixels.content(in: cell) else { return false }
        return content.count > cell.x.count * cell.y.count / 25 && content.y.count > cell.y.count / 3
    }

    /// Cuts out the frames, all the same size, with small wobbles between them evened out. A figure that hangs in the air has no
    /// place where it stands.
    static func cut(_ pixels: Pixels, _ grid: Grid, stands isStanding: Bool = true) -> [CGImage] {
        let cells = cells(pixels.width, pixels.height, grid).filter { isFigure($0, pixels) }
        let size = (w: pixels.width / grid.columns, h: pixels.height / grid.rows)

        /// Where the figure stands: the middle of its lowest part, measured from the corner of its cell.
        func feet(_ cell: (x: Range<Int>, y: Range<Int>)) -> (x: Double, y: Double) {
            guard let content = pixels.content(in: cell) else { return (0, 0) }
            let low = Pixels.footRows(content.y)
            var sum = 0.0, count = 0.0
            for y in low { for x in content.x where pixels.bytes[(y * pixels.width + x) * 4 + 3] > 40 { sum += Double(x); count += 1 } }
            return ((count > 0 ? sum / count : 0) - Double(cell.x.lowerBound), Double(content.y.upperBound - cell.y.lowerBound))
        }
        let stands = cells.map(feet)
        guard !stands.isEmpty else { return [] }
        let usual = (x: stands.map(\.x).sorted()[stands.count / 2], y: stands.map(\.y).sorted()[stands.count / 2])
        /// A step of a few pixels is a drawing error. A bigger one, such as a jump, was meant.
        func wobble(_ value: Double, _ usual: Double, _ full: Int) -> Int { let off = value - usual; return isStanding && abs(off) < Double(full) * 0.035 ? Int(off.rounded()) : 0 }

        var frames: [Pixels] = zip(cells, stands).map { cell, stand in
            var frame = Pixels(width: size.w, height: size.h)
            let (dx, dy) = (wobble(stand.x, usual.x, size.w), wobble(stand.y, usual.y, size.h))
            for y in 0..<size.h {
                for x in 0..<size.w {
                    // Never reads beyond its own cell, so nothing of a neighbour slips in.
                    let from = (x: cell.x.lowerBound + x + dx, y: cell.y.lowerBound + y + dy)
                    guard cell.x.contains(from.x), cell.y.contains(from.y) else { continue }
                    let a = (from.y * pixels.width + from.x) * 4, b = (y * size.w + x) * 4
                    for c in 0..<4 { frame.bytes[b + c] = pixels.bytes[a + c] }
                }
            }
            return frame
        }
        // One common crop for all frames, or the figure would jump about.
        let areas = frames.compactMap { $0.content(in: (0..<size.w, 0..<size.h), threshold: 12) }
        guard let left = areas.map(\.x.lowerBound).min(), let right = areas.map(\.x.upperBound).max(), let top = areas.map(\.y.lowerBound).min(), let bottom = areas.map(\.y.upperBound).max() else { return [] }
        let crop = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        defer { frames = [] }
        return frames.compactMap { $0.image()?.cropping(to: crop) }
    }

    private static func trimmed(_ pixels: Pixels) -> CGImage? {
        guard let content = pixels.content(in: (0..<pixels.width, 0..<pixels.height), threshold: 12) else { return nil }
        return pixels.image()?.cropping(to: CGRect(x: content.x.lowerBound, y: content.y.lowerBound, width: content.x.count, height: content.y.count))
    }

    /// A generator may redraw a few outlines. Compare the ink, not the empty space around it, at a fixed size.
    static func sample(_ image: CGImage) -> Pixels? {
        let w = min(400, max(1, Int(200 * Double(image.width) / Double(image.height))))
        guard let pen = CGContext(data: nil, width: w, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        pen.interpolationQuality = .medium
        pen.draw(image, in: CGRect(x: 0, y: 0, width: w, height: 200))
        return pen.makeImage().flatMap(Pixels.init)
    }

    static func difference(_ a: Pixels, _ b: Pixels) -> Double {
        guard a.width == b.width, a.height == b.height else { return 1 }
        var ink = 0, changed = 0
        for i in stride(from: 0, to: a.bytes.count, by: 4) where max(a.bytes[i + 3], b.bytes[i + 3]) > 40 {
            ink += 1
            for j in i...i + 3 where abs(Int(a.bytes[j]) - Int(b.bytes[j])) > 48 { changed += 1; break }
        }
        return ink == 0 ? 1 : Double(changed) / Double(ink)
    }

    /// Whether a sheet for a special day shows the character at rest. nil when it isn't one of seven pictures. An eighth is an extra
    /// that nobody has asked for.
    static func blink(_ frames: [CGImage]) -> Blink? { 7...8 ~= frames.count ? Blink(Array(frames.prefix(3))) : nil }

    // MARK: Timing

    /// Puts the frames in playing order with their durations. Evenly timed, everything would look like a machine: a breath is
    /// slow, a blink is quick, and a strike needs a moment before and after it.
    static func sequence(_ frames: [CGImage], for pose: Pose) -> [(image: CGImage, seconds: Double)] {
        guard frames.count > 1 else { return frames.map { ($0, 1) } }
        if pose.beats.count == frames.count { return Array(zip(frames, pose.beats)) }
        if pose == .listening { return frames.map { ($0, 0.20) } }
        // Lingers on the last frame, which is usually the one that shows something.
        return frames.enumerated().map { ($0.element, $0.offset == frames.count - 1 ? 0.45 : 0.14) }
    }

    static func restingSequence(_ frames: [CGImage]) -> [(image: CGImage, seconds: Double)] {
        Array(zip(frames, [4, 0.08, 0.10, 0.25, 0.32, 0.32, 0.30]))
    }

    /// Standing with the eyes open, half closed and closed, where the script of an idle sheet puts them. In a file of their own
    /// they are a figure that blinks every few seconds. nil for a sheet that follows some other script.
    static func restingPoses(_ frames: [CGImage]) -> [(image: CGImage, seconds: Double)]? {
        switch frames.count {
        case 1: [(frames[0], 1)]
        case 7, 8: [(frames[0], 4), (frames[5], 0.08), (frames[6], 0.10)]
        case 15, 16: [(frames[0], 4), (frames[10], 0.08), (frames[8], 0.10)]
        default: nil
        }
    }

    static func write(_ frames: [(image: CGImage, seconds: Double)], to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, frames.count, nil) else { throw IconProblem.unreadable }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        for frame in frames {
            CGImageDestinationAddImage(destination, frame.image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: frame.seconds, kCGImagePropertyAPNGUnclampedDelayTime: frame.seconds]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw IconProblem.unreadable }
    }
}
