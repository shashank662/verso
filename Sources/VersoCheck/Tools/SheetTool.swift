import AppKit
@testable import VersoCore
@testable import VersoUI

/// Runs the sprite sheet importer from the command line and lays the result out for inspection.
@MainActor
enum SheetTool {
    static func prompts() {
        print("""
        # Animation prompts

        For an image generator such as Gemini. Attach a picture of your character, so it can see who it is. Then drop each finished sheet on its slot in Verso: Settings, Animations. Verso cuts it into frames and removes the green.

        Every slot is optional. Without one, the icon makes a small hop.

        Verso plays the first of these that you have:

        - A new task: "Big task added" (high or urgent), then "Bug added" or "Story added", then "Task added".
        - A finished task: "Day cleared" (it was the last thing due), then "Big task done", then "Bug fixed", then "Ticked off".
        - An alert: the animation for its kind of watch, then "Good news", then "Any alert". When something is wrong, "Trouble" goes first.

        ## Everything with one prompt

        Paste this once. It makes sheet 1. After that, type 2, 3, 4 and so on.

        ```
        \(Pose.promptForAll)
        ```

        If one frame is off, say so: "3 again, frame 5 has a third arm".

        ## At rest on special days

        Paste this into the same chat with the reference picture. Save each sheet with “-rest” after its name, such as christmas-rest.png.

        ```
        \(Pose.allResting)
        ```

        # One at a time

        In more detail, frame by frame. The copy button on each slot gives you the same text.
        """)
        for (heading, poses) in [("Everyday", [Pose.idle] + Pose.everyday), ("Big moments", Pose.moves), ("Any alert", Pose.alerts), ("By kind of watch", Pose.watches), ("Special days", Pose.festive)] {
            print("\n## \(heading)")
            for pose in poses { print("\n### \(pose.title)\n\n```\n\(pose.prompt)\n```") }
        }
    }

    /// The whole task for an agent that can make pictures, without the sheets that are there already.
    static func brief(skipping names: [String]) { print(Pose.brief(for: Pose.set.filter { !names.contains($0.rawValue) })) }

    /// Resolve links and compare files on disk, since even two different paths can be hard links to one original.
    static func protect(_ files: [String], from previews: [URL]) throws {
        func identities(_ url: URL) throws -> [String] {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            var info = stat()
            if stat(url.path, &info) == 0 { return [path, "\(info.st_dev):\(info.st_ino)"] }
            guard errno == ENOENT else { throw CheckProblem("Couldn’t check the path to \(url.lastPathComponent).") }
            return [path]
        }
        let originals = try Set(files.flatMap { try identities(URL(filePath: $0)) })
        for preview in previews where !originals.isDisjoint(with: try identities(preview)) {
            throw CheckProblem("Writing \(preview.lastPathComponent) would replace an original. Choose another destination for the preview.")
        }
    }

    /// Says in plain words whether sheets will work, and otherwise what to do about it. For whoever makes them, human or not.
    /// Files are named after their occasion. Writes each one that works as an animated picture into `preview`.
    static func check(_ files: [String], preview: String) throws -> Bool {
        let out = URL(filePath: preview, directoryHint: .isDirectory)
        func key(_ pose: Pose, _ resting: Bool) -> String { pose.rawValue + (resting ? "-rest" : "") }
        var good: Set<String> = [], isFine = true
        var sheets: [(url: URL, pose: Pose, resting: Bool, preview: URL)] = []
        for file in files.sorted() {
            let url = URL(filePath: file), name = url.deletingPathExtension().lastPathComponent
            guard let (pose, resting) = Pose.sheet(name) else { isFine = false; print("RENAME \(url.lastPathComponent): the name has to be one of the names in docs/characters.md"); continue }
            sheets.append((url, pose, resting, out.appending(path: key(pose, resting) + ".png")))
        }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try protect(files, from: sheets.map(\.preview))
        for (url, pose, resting, preview) in sheets {
            let problems = try problems(url, pose, resting: resting, preview: preview)
            if problems.isEmpty { good.insert(key(pose, resting)); print("OK     \(url.lastPathComponent)") } else { isFine = false; print("REDO   \(url.lastPathComponent)"); problems.forEach { print("         - \($0)") } }
        }
        // Somebody may only have been asked for some of them.
        let wanted = ProcessInfo.processInfo.environment["VERSO_WANTED"].map {
            $0.split(separator: " ").compactMap { name in
                Pose.sheet(String(name.lowercased().hasSuffix(".png") ? name.dropLast(4) : name)).map { key($0.pose, $0.resting) }
            }
        } ?? Pose.set.map(\.rawValue)
        let missing = wanted.filter { !good.contains($0) }
        print(missing.isEmpty ? "\nAll \(good.count) sheets work." : "\n\(good.count) \(good.count == 1 ? "sheet works" : "sheets work"). Not there yet: \(missing.joined(separator: ", "))")
        return isFine
    }

    static func problems(_ url: URL, _ pose: Pose, resting: Bool = false, preview: URL? = nil) throws -> [String] {
        var pixels: SpriteSheet.Pixels
        do {
            guard let still = try SpriteSheet.still(IconLoader.read(url)) else { throw IconProblem.unreadable }
            pixels = still
        } catch let problem as CheckProblem { return [problem.message] }
        catch { return [(error as? IconProblem ?? .unreadable).message] }
        let (w, h) = (pixels.width, pixels.height), ratio = Double(w) / Double(h)
        var problems: [String] = []
        if w < 1200 { problems.append("It is only \(w) pixels wide. Make it at least 1600 wide.") }
        if !(1.5...2.6).contains(ratio) { problems.append("It is \(w) x \(h). It has to be a wide picture, 16:9, 2:1 or 21:9.") }
        guard SpriteSheet.removeBackdrop(&pixels) || SpriteSheet.isCutOut(pixels) else { return problems + [SpriteSheet.backgroundAdvice] }
        SpriteSheet.removeLines(&pixels)
        let grid = SpriteSheet.standard, cells = SpriteSheet.cells(w, h, grid)
        let figures = cells.map { SpriteSheet.isFigure($0, pixels) }
        for (i, isThere) in figures.enumerated() where isThere != (i < 7) { problems.append(i < 7 ? SpriteSheet.missing(i + 1) : "The 8th cell, bottom right, has to stay empty: background only.") }
        // Whatever reaches the edge of its cell belongs to somebody else, or is cut off.
        func covered(_ xs: Range<Int>, _ ys: Range<Int>) -> Double { var n = 0; for y in ys { for x in xs where pixels.bytes[(y * w + x) * 4 + 3] > 40 { n += 1 } }; return Double(n) / Double(max(xs.count * ys.count, 1)) }
        for (i, cell) in cells.prefix(7).enumerated() where figures[i] {
            let (x, y) = cell, edge = min(x.count, y.count, max(2, w / 700))
            let sides = [("left", covered(x.lowerBound..<x.lowerBound + edge, y)), ("right", covered(x.upperBound - edge..<x.upperBound, y)), ("top", covered(x, y.lowerBound..<y.lowerBound + edge)), ("bottom", covered(x, y.upperBound - edge..<y.upperBound))].filter { $0.1 > (resting ? 0 : 0.015) }.map(\.0)
            if !sides.isEmpty { problems.append("Frame \(i + 1) reaches the \(sides.joined(separator: " and ")) edge of its cell. Leave space all around it.") }
        }
        let heights = cells.prefix(7).enumerated().compactMap { i, cell in figures[i] ? pixels.content(in: cell).map { (i + 1, Double($0.y.count)) } : nil }
        if let usual = heights.map(\.1).sorted().dropFirst(heights.count / 2).first, ![Pose.finisher, .cleared, .command, .strike, .done].contains(pose) {
            let odd = heights.filter { $0.1 < usual * (resting ? 0.87 : 0.72) || $0.1 > usual * (resting ? 1.22 : 1.45) }.map { "\($0.0)" }
            if !odd.isEmpty { problems.append("Frame \(odd.joined(separator: ", ")): the figure has a different size than in the others. Keep it the same in every frame.") }
        }
        if resting {
            let feet = cells.prefix(7).compactMap { cell -> CGPoint? in
                guard let ink = pixels.content(in: cell) else { return nil }
                let feet = pixels.feet(of: ink)
                return CGPoint(x: Double(feet.x.lowerBound + feet.x.upperBound) / 2 - Double(cell.x.lowerBound), y: Double(feet.y.upperBound - cell.y.lowerBound))
            }
            if let first = feet.first, feet.contains(where: { abs($0.x - first.x) > Double(w) / 120 || abs($0.y - first.y) > Double(h) / 60 }) {
                problems.append("Keep both feet in the same place in all seven frames.")
            }
        }
        guard problems.isEmpty else { return problems }
        let frames = SpriteSheet.cut(pixels, grid, stands: pose != .held)
        guard frames.count == 7, SpriteSheet.grid(of: pixels) == grid else { return ["The cells can’t be told apart. Leave clear background between all figures, in 4 equal columns and 2 equal rows."] }
        if resting {
            guard let blink = SpriteSheet.blink(frames) else { return ["Save all seven frames as one PNG."] }
            if !blink.isResting { problems.append("Frames 1 to 3 have to be the same drawing. Only the eyelids change.") }
            let samples = frames.compactMap(SpriteSheet.sample)
            guard samples.count == 7 else { return ["Save all seven frames as one PNG."] }
            if !blink.closes || SpriteSheet.difference(samples[1], samples[2]) < 0.001 {
                problems.append("Close the eyes in frame 3. Keep them open in frame 1 and half closed in frame 2.")
            }
            if SpriteSheet.difference(samples[4], samples[5]) < 0.006 { problems.append("Show the two opposite ends of the gesture in frames 5 and 6.") }
            if (3...6).allSatisfy({ SpriteSheet.difference(samples[0], samples[$0]) < 0.01 }) { problems.append("Show a small gesture in frames 4 to 7, different from frame 1.") }
            if problems.isEmpty, let preview { try SpriteSheet.write(SpriteSheet.restingSequence(frames), to: preview) }
            return problems
        }
        // Verso draws the breath itself. Only the three stages of the blink are used.
        if pose == .idle, let poses = SpriteSheet.restingPoses(frames) {
            let images = poses.map(\.image)
            let samples = images.compactMap(SpriteSheet.sample)
            guard Blink(images)?.closes == true, samples.count == 3,
                  SpriteSheet.difference(samples[0], samples[1]) >= 0.001, SpriteSheet.difference(samples[1], samples[2]) >= 0.001 else {
                return ["Keep the eyes open in frame 1, half closed in frame 6 and closed in frame 7."]
            }
            if let preview { try SpriteSheet.write(poses, to: preview) }
            return []
        }
        // The same picture again and again is no animation.
        let small = frames.compactMap { frame -> [UInt8]? in
            guard let context = CGContext(data: nil, width: 48, height: 64, bitsPerComponent: 8, bytesPerRow: 48 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .medium
            context.draw(frame, in: CGRect(x: 0, y: 0, width: 48, height: 64))
            return context.data.map { Array(UnsafeRawBufferPointer(start: $0, count: 48 * 64 * 4)) }
        }
        let same = zip(small, small.dropFirst()).enumerated().filter { zip($0.element.0, $0.element.1).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } < 48 * 64 * 4 * 6 / 10 }.map(\.offset)
        if same.count >= 3 { return ["Frames \(same.map { "\($0 + 1) and \($0 + 2)" }.joined(separator: ", ")) are almost the same picture. Follow the seven steps, with clearly different poses."] }
        if let preview { try SpriteSheet.write(SpriteSheet.sequence(frames, for: pose), to: preview) }
        return []
    }

    /// The pictures `iconutil` turns into Support/AppIcon.icns.
    static func appIcon(folder: String) throws {
        let out = URL(filePath: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for (scale, suffix) in [(1, ""), (2, "@2x")] {
                guard let image = AppIconArt.image(pixels: size * scale) else { throw CheckProblem("The icon could not be drawn") }
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: out.appending(path: "icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }

    /// Puts a picture or a sheet into the installed Verso, the same way as dropping it on a slot in Settings.
    static func wear(_ file: String, as name: String) async throws {
        guard let (pose, resting) = Pose.sheet(name) else { throw CheckProblem("Not an occasion: \(name). One of \(Pose.allCases.map(\.rawValue).joined(separator: ", "))") }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.verso").isEmpty else { throw CheckProblem("Quit Verso first, or drop the picture on its slot in Settings") }
        let new = try await wear(URL(filePath: file), for: pose, resting: resting, in: Store(home: .standard))
        print("\(pose.title): \(new)")
    }

    static func wear(_ file: URL, for pose: Pose, resting: Bool = false, in store: Store) async throws -> String {
        let pictures = CharacterImports(Preferences(store: store), in: store.home.icon)
        var result: Result<String?, CheckProblem>?
        pictures.replace(pose, with: file, resting: resting) { result = $0 }
        await pictures.finishPictures()
        guard let new = try result?.get() else { throw CheckProblem(store.problem ?? "Couldn’t save the new picture.") }
        return new
    }

    /// The resting loop: a strip from breathed out to breathed in, and the whole loop as an animated picture, three times as large.
    static func rest(_ file: String, folder: String) throws {
        let out = URL(filePath: folder), stripURL = out.appending(path: "resting-strip.png"), animatedURL = out.appending(path: "resting.png")
        try protect([file], from: [stripURL, animatedURL])
        let start = ContinuousClock.now
        let frames = try Resting.load(URL(filePath: file), size: 76, scale: 2, cartoon: false)
        let distinct = Set(frames.images.map(ObjectIdentifier.init)).count, first = frames.images[0]
        print("\(frames.images.count) steps from \(distinct) pictures of \(first.width)×\(first.height), \(String(format: "%.1f", frames.length)) s, \(frames.frameRate) a second, \(distinct * first.bytesPerRow * first.height / 1024) KB, made in \(ContinuousClock.now - start)")
        let w = first.width * 3, h = first.height * 3, space = CGColorSpace(name: CGColorSpace.sRGB)!
        func canvas(_ width: Int) -> CGContext {
            let context = CGContext(data: nil, width: width, height: h + 24, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(Theme.hex(0x1A1B26).cgColor); context.fill(CGRect(x: 0, y: 0, width: width, height: h + 24)); context.interpolationQuality = .high
            return context
        }
        let picks = [0, 4, 7, 10, 15, 36, 37].filter(frames.images.indices.contains), strip = canvas(w * picks.count)
        for (i, pick) in picks.enumerated() { strip.draw(frames.images[pick], in: CGRect(x: i * w, y: 12, width: w, height: h)) }
        // A line at the height of the head when breathed out makes the rise visible.
        if let stance = Stance(of: frames) { strip.setFillColor(CGColor(srgbRed: 0.48, green: 0.64, blue: 0.97, alpha: 0.8)); strip.fill(CGRect(x: 0, y: 12 + (stance.bottom + stance.height) * 6, width: CGFloat(w * picks.count), height: 1)) }
        try NSBitmapImageRep(cgImage: strip.makeImage()!).representation(using: .png, properties: [:])?.write(to: stripURL)
        let animated = frames.images.enumerated().map { i, image -> (image: CGImage, seconds: Double) in
            let context = canvas(w + 60); context.draw(image, in: CGRect(x: 30, y: 12, width: w, height: h)); return (context.makeImage()!, frames.durations[i])
        }
        try SpriteSheet.write(animated, to: animatedURL)
    }

    /// Breathed out, the eyes go from open to shut and back in five pictures. nil without a blink like that.
    private static func shut(_ loop: IconFrames) -> Int? {
        let all = loop.images
        return all.indices.dropFirst(2).dropLast(2).first { all[$0 - 2] === all[0] && all[$0 + 2] === all[0] }
    }

    /// Now and then chance leaves such a blink out of the minute. Then it gets another go.
    private static func withBlink(_ load: () throws -> IconFrames) rethrows -> IconFrames {
        var loop = try load()
        for _ in 0..<4 where shut(loop) == nil { loop = try load() }
        return loop
    }

    /// The resting figure at 90 points on a Retina screen, enlarged three times. The lines mark the eyes and soles.
    static func outfit(_ file: String, _ costumes: [String], to target: String) throws {
        try protect([file] + costumes, from: [URL(filePath: target)])
        let size: CGFloat = 90, scale: CGFloat = 2, margin = IconWindow.margin, side = size + 2 * margin
        let url = URL(filePath: file), idle = try Outfit.pictures(url), usual = try withBlink { try Resting.load(url, size: size, scale: scale, cartoon: false) }
        let view = IconView(size: size)
        view.show(usual, isResting: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try costumes.map { name in
            let url = URL(filePath: name)
            let pose = Pose.sheet(url.deletingPathExtension().lastPathComponent)?.pose ?? .christmas
            return try SpriteSheet.convert(url, into: folder, pose: pose) ?? url
        }
        func atRest(_ url: URL) -> Bool { Resting.applies(to: url) || Pose.sheet(url.deletingPathExtension().lastPathComponent)?.resting == true }
        let rows = files.contains(where: atRest) ? 6 : 2
        let stance = view.stance, width = side * CGFloat(files.count + 1), height = side * CGFloat(rows)
        guard let page = CGContext(data: nil, width: Int(width * 6), height: Int(height * 6), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw IconProblem.unreadable }
        page.scaleBy(x: 6, y: 6)
        page.interpolationQuality = .high
        page.setFillColor(Theme.hex(0x232638).cgColor); page.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func draw(_ loop: IconFrames, _ column: Int, gesture: [CGImage] = []) {
            let blink = shut(loop) ?? 0
            let w = loop.pointSize.width, h = loop.pointSize.height
            var pictures = [loop.images[0], loop.images[blink]]
            if column == 0 { pictures += Array(repeating: loop.images[0], count: rows - 2) }
            pictures += gesture
            for (row, image) in pictures.enumerated() {
                page.draw(image, in: CGRect(x: CGFloat(column) * side + (side - w) / 2, y: CGFloat(rows - 1 - row) * side + (side - h) / 2, width: w, height: h))
            }
        }
        draw(usual, 0)
        for (i, file) in files.enumerated() {
            let festive = try Outfit.pictures(file), start = ContinuousClock.now
            let resting = atRest(file)
            guard let cut = Outfit.choose(idle: idle, festive: festive, resting: resting) else { throw IconProblem.unreadable }
            let took = ContinuousClock.now - start
            guard var dressed = cut.draw(idle: idle, festive: festive, stance: stance, size: size, scale: scale, margin: margin) else { throw IconProblem.unreadable }
            for _ in 0..<4 where cut.blinks && shut(dressed.frames) == nil { dressed = cut.draw(idle: idle, festive: festive, stance: stance, size: size, scale: scale, margin: margin) ?? dressed }
            print("Column \(i + 2): picture \(cut.index + 1), \(cut.blinks ? "blinks" : "eyes unchanged"), analysis \(took), with loop \(ContinuousClock.now - start)")
            let pictures = Set(dressed.frames.images.map(ObjectIdentifier.init)).count, first = dressed.frames.images[0]
            print("\(pictures) pictures of \(first.width)×\(first.height), \(pictures * first.bytesPerRow * first.height / 1024) KiB, \(String(format: "%.2f", dressed.frames.length)) s")
            var gesture = [CGImage]()
            if resting {
                guard let drawings = cut.draw(idle: idle, festive: festive, stance: stance, size: size, scale: scale, margin: margin, drawingsOnly: true) else { throw IconProblem.unreadable }
                gesture = Array(drawings.frames.images.dropFirst())
            }
            draw(dressed.frames, i + 1, gesture: gesture)
        }
        let eyes = Outfit.Face(idle).map { ($0.foot.y - $0.eyes.midY) * stance.height / $0.height } ?? stance.height * 0.7
        page.setFillColor(CGColor(srgbRed: 0.45, green: 0.85, blue: 1, alpha: 0.44))
        for row in 0..<rows { for line in [0, eyes] {
            page.fill(CGRect(x: 0, y: CGFloat(row) * side + margin + stance.bottom + line, width: width, height: 0.25))
        } }
        guard let image = page.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw IconProblem.unreadable }
        try data.write(to: URL(filePath: target))
    }

    /// Every move next to the idle figure, at the size and place it has on screen. The box is the icon's own square, the line
    /// is the floor. Takes files that were already cut.
    static func strip(idle: String, acts: [String], to target: String) throws {
        try protect([idle] + acts, from: [URL(filePath: target)])
        let size: CGFloat = 76, scale: CGFloat = 2, cell = CGSize(width: 190, height: 120)
        let view = IconView(size: size)
        let frames = try IconLoader.load(URL(filePath: idle), size: size, scale: scale, background: .keep)
        view.show(frames)
        let columns = 9, context = CGContext(data: nil, width: Int(cell.width * scale) * columns, height: Int(cell.height * scale) * acts.count, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(Theme.hex(0x1A1B26).cgColor); context.fill(CGRect(x: 0, y: 0, width: cell.width * CGFloat(columns), height: cell.height * CGFloat(acts.count)))
        for (row, file) in acts.enumerated() {
            let act = try Act.load(URL(filePath: file), size: size, scale: scale, takingOverFrom: view.stance)
            print("\(URL(filePath: file).lastPathComponent): \(act.frames.images.count) frames, \(Int(act.frame.width))×\(Int(act.frame.height)) points, \(String(format: "%.2f", act.frames.length)) s, \(act.frames.images.reduce(0) { $0 + $1.bytesPerRow * $1.height } / 1024) KB")
            for column in 0..<columns {
                let corner = CGPoint(x: CGFloat(column) * cell.width + (cell.width - size) / 2, y: CGFloat(acts.count - 1 - row) * cell.height + 14)
                context.setStrokeColor(CGColor(gray: 1, alpha: 0.13)); context.setLineWidth(1)
                context.stroke(CGRect(origin: corner, size: CGSize(width: size, height: size)))
                context.move(to: CGPoint(x: corner.x - 50, y: corner.y + view.stance.bottom)); context.addLine(to: CGPoint(x: corner.x + size + 50, y: corner.y + view.stance.bottom)); context.strokePath()
                if column == 0 {
                    let w = frames.pointSize.width, h = frames.pointSize.height
                    context.draw(frames.images[0], in: CGRect(x: corner.x + (size - w) / 2, y: corner.y + (size - h) / 2, width: w, height: h))
                } else if act.frames.images.indices.contains(column - 1) {
                    context.draw(act.frames.images[column - 1], in: act.frame.offsetBy(dx: corner.x, dy: corner.y))
                }
            }
        }
        if let image = context.makeImage() { try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: target)) }
    }

    /// Every move as a strip of moments, one row each: what is drawn together with how the body moves. Files are named after
    /// their occasion, the way Verso keeps them.
    static func moves(_ files: [String], to target: String) throws {
        try protect(files, from: [URL(filePath: target)])
        let size: CGFloat = 76, scale: CGFloat = 2, columns = 18, cell = CGSize(width: 104, height: 116)
        let context = CGContext(data: nil, width: Int(cell.width * scale) * columns, height: Int(cell.height * scale) * files.count, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        context.setFillColor(Theme.hex(0x1A1B26).cgColor); context.fill(CGRect(x: 0, y: 0, width: cell.width * CGFloat(columns), height: cell.height * CGFloat(files.count)))
        for (row, file) in files.enumerated() {
            guard let pose = Pose(rawValue: String(URL(filePath: file).lastPathComponent.prefix { $0.isLetter })) else { continue }
            let act = try Act.load(URL(filePath: file), pose: pose, size: size, scale: scale, takingOverFrom: Stance(height: 70, bottom: 2, middle: 38))
            let floor = CGFloat(files.count - 1 - row) * cell.height + 12, length = act.frames.length
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.18)); context.setLineWidth(1)
            context.move(to: CGPoint(x: 0, y: floor + 2)); context.addLine(to: CGPoint(x: cell.width * CGFloat(columns), y: floor + 2)); context.strokePath()
            for column in 0..<columns {
                let time = length * (Double(column) + 0.5) / Double(columns)
                var end = 0.0, index = 0
                for (i, duration) in act.frames.durations.enumerated() { end += duration; index = i; if time < end { break } }
                let move = act.body?.transform(at: time, durations: act.frames.durations, height: act.stance.height, foot: act.foot) ?? CATransform3DIdentity
                context.saveGState()
                context.translateBy(x: CGFloat(column) * cell.width + (cell.width - size) / 2 + act.frame.midX, y: floor + act.frame.midY)
                context.concatenate(CATransform3DGetAffineTransform(move))
                context.draw(act.frames.images[index], in: CGRect(x: -act.frame.width / 2, y: -act.frame.height / 2, width: act.frame.width, height: act.frame.height))
                context.restoreGState()
            }
        }
        if let image = context.makeImage() { try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: target)) }
    }

    static func run(_ file: String, pose: String, folder: String) throws {
        let out = URL(filePath: folder, directoryHint: .isDirectory)
        let preview = out.appending(path: "check-\(pose).png")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try protect([file], from: [preview])
        let start = ContinuousClock.now
        guard let result = try SpriteSheet.convert(URL(filePath: file), into: out, pose: Pose.sheet(pose)?.pose ?? .idle) else { print("not a picture on a plain backdrop"); return }
        let took = ContinuousClock.now - start
        guard let source = CGImageSourceCreateWithURL(result as CFURL, nil) else { return }
        let count = CGImageSourceGetCount(source)
        let frames = (0..<count).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
        print("\(result.path)\n\(count) frames of \(frames[0].width)×\(frames[0].height), took \(took)")
        // Every frame on dark, light and strong colours, where leftover green would show at once.
        let w = 180, h = w * frames[0].height / frames[0].width, colors: [NSColor] = [.black, .white, .systemRed, Theme.hex(0x1A1B26)]
        let columns = min(count, 16)
        guard let context = CGContext(data: nil, width: w * columns, height: h * colors.count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.interpolationQuality = .high
        for (row, color) in colors.enumerated() {
            context.setFillColor(color.cgColor); context.fill(CGRect(x: 0, y: row * h, width: w * columns, height: h))
            for i in 0..<columns { context.draw(frames[i], in: CGRect(x: i * w, y: row * h, width: w, height: h)) }
        }
        if let image = context.makeImage() { try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: preview) }
    }
}
