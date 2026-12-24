import AppKit
import ImageIO
import VersoCore

/// The characters that come with Verso. Drawn by Kenney (kenney.nl) and in the public domain, so they can go wherever Verso goes.
///
/// Each of them is one picture with 45 poses. For every occasion, seven of those become an animation, with something in the hand
/// or above the head that says what it is about.
enum Cast: String, CaseIterable, Identifiable, Sendable {
    case bolt, ivy, finn, maya, arjun, mort

    var id: Self { self }
    var name: String { rawValue.capitalized }
    var about: String {
        switch self {
        case .bolt: "Robot"
        case .ivy, .finn: "Adventurer"
        case .maya, .arjun: "From next door"
        case .mort: "Friendly zombie"
        }
    }

    static func named(_ name: String) -> Cast? { allCases.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame } }

    /// Inside the app, or next to the sources while it is being worked on. An app that is passed on doesn't tell in which folder it
    /// was built, because the name of whoever built it is usually part of that.
    private var file: URL? {
        var places = [Bundle.main.resourceURL?.appending(path: "Characters")]
        #if DEBUG
        places.append(URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Support/Characters").standardizedFileURL)
        #endif
        return places.compactMap { $0?.appending(path: "\(rawValue).png") }.first { FileManager.default.isReadableFile(atPath: $0.path) }
    }
    var sheet: CGImage? { file.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

    // MARK: The sheet

    static let cell = CGSize(width: 192, height: 256)
    private static let poses = [["idle", "jump", "fall", "duck", "hit", "climb0", "climb1", "cheer0", "cheer1"], ["back", "slide", "interact", "switch0", "switch1", "kick", "side", "shove", "shoveBack"],
                                ["talk", "attackKick", "hang", "hold", "show", "behindBack", "run0", "run1", "run2"], ["attack0", "attack1", "attack2", "think", "down", "drag", "hurt", "wide", "rope"],
                                ["walk0", "walk1", "walk2", "walk3", "walk4", "walk5", "walk6", "walk7", "fallDown"]]
    static func place(of pose: String) -> CGRect? {
        for (row, names) in poses.enumerated() { if let column = names.firstIndex(of: pose) { return CGRect(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height, width: cell.width, height: cell.height) } }
        return nil
    }

    /// Where a hand is that can hold something, from the top left of the cell. All six are built the same way.
    private static let hands: [String: CGPoint] = [
        "idle": CGPoint(x: 145, y: 222), "jump": CGPoint(x: 163, y: 112), "fall": CGPoint(x: 173, y: 168), "duck": CGPoint(x: 128, y: 218), "hit": CGPoint(x: 172, y: 183), "cheer0": CGPoint(x: 159, y: 112), "cheer1": CGPoint(x: 158, y: 98),
        "interact": CGPoint(x: 172, y: 166), "switch0": CGPoint(x: 169, y: 132), "switch1": CGPoint(x: 169, y: 214), "side": CGPoint(x: 138, y: 214), "shove": CGPoint(x: 98, y: 200), "shoveBack": CGPoint(x: 159, y: 160), "talk": CGPoint(x: 172, y: 184),
        "hang": CGPoint(x: 156, y: 90), "hold": CGPoint(x: 99, y: 190), "behindBack": CGPoint(x: 99, y: 196), "attack0": CGPoint(x: 168, y: 170), "attack1": CGPoint(x: 150, y: 104), "attack2": CGPoint(x: 171, y: 208),
        "think": CGPoint(x: 134, y: 200), "drag": CGPoint(x: 138, y: 172), "wide": CGPoint(x: 171, y: 186),
    ]

    // MARK: The moves

    /// Seven poses for an occasion. "+" puts something into the hand, "^" above the head, and "_" on the ground next to it.
    static func script(for pose: Pose) -> String {
        switch pose {
        case .idle: "idle"
        case .speaking: "talk behindBack wide behindBack talk behindBack wide"
        case .paint: "hold+paintbrush.fill attack1+paintbrush.fill switch0+paintbrush.fill wide+paintbrush.fill switch1+paintbrush.fill hang+paintbrush.fill talk+paintbrush.fill"
        case .listening: "think^waveform side think^waveform side behindBack^waveform side think^waveform"
        case .idea: "think think behindBack jump^lightbulb.fill cheer0^lightbulb.fill cheer0^lightbulb.fill wide"
        case .task: "idle hold+list.clipboard.fill hold+list.clipboard.fill drag+pencil hold+list.clipboard.fill cheer0 talk+list.clipboard.fill"
        case .story: "idle hold+map.fill hold+map.fill think+map.fill interact+mappin.and.ellipse hold+map.fill wide"
        case .noted: "idle hold+bell.fill hold+bell.fill switch0+bell.fill talk+bell.fill think wide"
        case .reminder: "idle behindBack cheer0^alarm.fill cheer0^alarm.fill cheer0^alarm.fill interact^alarm.fill talk"
        case .done: "duck jump cheer1 cheer1 duck cheer0 talk"
        case .leaving: "idle think^clock.fill behindBack^clock.fill hold+briefcase.fill hang switch0 hang"
        case .send: "hold+doc.fill hold+paperplane.fill attack1+paperplane.fill drag+paperplane.fill switch0 hang cheer0"
        case .hello: "side behindBack wide hang switch0 hang talk"
        case .held: "hit fall hit jump hit fall jump"
        case .doze: "duck duck^zzz duck duck^zzz duck duck^zzz duck"
        case .strike: "side drag attack0 attack1+burst.fill attack2+burst.fill side talk"
        case .finisher: "duck jump cheer1 attackKick duck_burst.fill duck_sparkles cheer0"
        case .bug: "idle_ladybug.fill behindBack_ladybug.fill side_ladybug.fill attack0_ladybug.fill side_ladybug.fill drag_ladybug.fill talk_ladybug.fill"
        case .squash: "side_ladybug.fill drag_ladybug.fill kick_ladybug.fill kick_burst.fill attackKick idle cheer0"
        case .guarding: "idle hold+shield.fill switch0+shield.fill side+shield.fill interact+shield.fill side+shield.fill hold+shield.fill"
        case .cleared: "cheer0 cheer1 wide show duck duck^sparkles cheer0^sparkles"
        case .news: "idle behindBack+envelope.fill interact+envelope.fill switch0+envelope.fill interact+envelope.fill switch0+envelope.fill talk+envelope.fill"
        case .good: "idle talk hold cheer0^hand.thumbsup.fill cheer1^hand.thumbsup.fill cheer0 wide"
        case .trouble: "behindBack^exclamationmark.triangle.fill hit^exclamationmark.triangle.fill drag+shield.fill drag+shield.fill shoveBack+shield.fill shove side"
        case .price: "hold+chart.line.uptrend.xyaxis hold+chart.line.uptrend.xyaxis behindBack+chart.line.uptrend.xyaxis jump^chart.line.uptrend.xyaxis cheer0^chart.line.uptrend.xyaxis cheer0 talk"
        case .site: "hold+cable.connector think+cable.connector hold+cable.connector hold+cable.connector hold+bolt.fill cheer0^bolt.fill talk"
        case .page: "hold+doc.text.fill hold+doc.text.fill think+magnifyingglass drag+magnifyingglass behindBack^exclamationmark interact+doc.text.fill talk+doc.text.fill"
        case .json: "interact+curlybraces interact+curlybraces switch0+curlybraces interact+curlybraces behindBack+curlybraces switch0+curlybraces talk+curlybraces"
        case .feed: "behindBack hang+newspaper.fill hold+newspaper.fill hold+newspaper.fill think+newspaper.fill behindBack+newspaper.fill talk+newspaper.fill"
        case .mail: "behindBack^envelope.fill jump^envelope.fill hold+envelope.fill interact+envelope.open.fill think+envelope.open.fill hold+envelope.open.fill talk+envelope.open.fill"
        case .gitlab: "hold+arrow.triangle.branch interact+arrow.triangle.branch switch0+arrow.triangle.branch hang+arrow.triangle.branch cheer1^checkmark.seal.fill cheer0^checkmark.seal.fill talk"
        case .meeting: "hold+book.closed.fill hold+book.fill drag+pencil drag+pencil hold+book.fill hold+doc.text.fill talk+doc.text.fill"
        case .command: "hold+laptopcomputer hold+laptopcomputer drag+laptopcomputer hold+laptopcomputer behindBack+laptopcomputer cheer0^checkmark.circle.fill talk+laptopcomputer"
        case .file: "hold+folder.fill hold+folder.fill hit+folder.fill jump^doc.fill hang+doc.fill interact+doc.fill talk+doc.fill"
        case .hook: "behindBack hang+shippingbox.fill hold+shippingbox.fill hold+shippingbox.fill behindBack+shippingbox.fill cheer0^gift.fill talk+shippingbox.fill"
        case .christmas: "hold+gift.fill drag+gift.fill behindBack+gift.fill jump^star.fill cheer1^star.fill duck hold+gift.fill"
        case .newyear: "hold+party.popper.fill duck+party.popper.fill cheer1^sparkles cheer0^sparkles jump hang+wineglass.fill hold+wineglass.fill"
        case .sankranti: "hold attack1 hang switch0 hang switch0 hold+diamond.fill"
        case .flag: "side interact+flag.fill switch0+flag.fill hang+flag.fill hang+flag.fill side+flag.fill hold+flag.fill"
        case .holi: "hold drag attack1 cheer1 hit cheer0 hold+paintpalette.fill"
        case .eid: "hold+moon.stars.fill hold+moon.stars.fill cheer0^moon.stars.fill cheer0^moon.stars.fill wide^moon.stars.fill duck hold+moon.stars.fill"
        case .rakhi: "interact interact hold hang+sparkles cheer0 talk+gift.fill hold+gift.fill"
        case .ganesh: "hold drag cheer1 cheer0 hold duck hold+camera.macro"
        case .dussehra: "side drag attack0+arrow.up.right switch0 hang cheer0^sparkles hold+arrow.up.right"
        case .diwali: "hold+flame.fill hold+flame.fill duck+flame.fill duck+flame.fill hang+sparkles switch0+sparkles hold+flame.fill"
        }
    }

    struct Step: Equatable { enum Spot: Equatable { case hand, above, ground }; var pose: String; var thing: String?; var spot = Spot.hand }
    static func steps(for pose: Pose) -> [Step] {
        script(for: pose).split(separator: " ").map { word in
            for (mark, spot) in [("+", Step.Spot.hand), ("^", .above), ("_", .ground)] as [(Character, Step.Spot)] {
                if let at = word.firstIndex(of: mark) { return Step(pose: String(word[..<at]), thing: String(word[word.index(after: at)...]), spot: spot) }
            }
            return Step(pose: String(word))
        }
    }

    // MARK: Things

    private static func color(of thing: String) -> UInt32 {
        switch thing {
        case "lightbulb.fill", "burst.fill", "star.fill", "bolt.fill", "hand.thumbsup.fill": 0xFFD54A
        case "bell.fill", "cable.connector", "pencil", "exclamationmark": 0xFFC53A
        case "sparkles", "moon.stars.fill", "wineglass.fill": 0xFFE08A
        case "alarm.fill", "exclamationmark.triangle.fill", "mappin.and.ellipse": 0xFF6B5D
        case "ladybug.fill", "book.closed.fill", "gift.fill": 0xE8364F
        case "flame.fill", "flag.fill", "arrow.up.right": 0xFF9A1F
        case "arrow.triangle.branch": 0xFC6D26
        case "shield.fill", "folder.fill", "paintbrush.fill", "waveform": 0x6FA8FF
        case "chart.line.uptrend.xyaxis", "checkmark.seal.fill", "checkmark.circle.fill", "curlybraces": 0x6BE39A
        case "briefcase.fill", "shippingbox.fill": 0xC98B57
        case "map.fill", "list.clipboard.fill": 0xF4D7A1
        case "diamond.fill", "camera.macro": 0xFFC53A
        case "party.popper.fill", "paintpalette.fill": 0xFF8FC0
        default: 0xF4F6FF
        }
    }

    /// macOS has a symbol for everything. In colour, and with a dark rim, so that it can be seen in front of anything.
    @MainActor static func things(for poses: [Pose]) -> [String: CGImage] {
        var drawn: [String: CGImage] = [:]
        for thing in Set(poses.flatMap(steps).compactMap(\.thing)) {
            let look = NSImage.SymbolConfiguration(pointSize: 46, weight: .semibold)
            guard let symbol = NSImage(systemSymbolName: thing, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { continue }
            let rim: CGFloat = 3.5, size = CGSize(width: ceil(symbol.size.width + 2 * rim + 2), height: ceil(symbol.size.height + 2 * rim + 2))
            guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            var place = CGRect(origin: CGPoint(x: rim + 1, y: rim + 1), size: symbol.size)
            guard let shape = symbol.cgImage(forProposedRect: &place, context: NSGraphicsContext(cgContext: context, flipped: false), hints: nil) else { continue }
            func stamp(_ color: CGColor, _ dx: CGFloat, _ dy: CGFloat) {
                context.saveGState()
                context.clip(to: place.offsetBy(dx: dx, dy: dy), mask: shape)
                context.setFillColor(color)
                context.fill(CGRect(origin: .zero, size: size))
                context.restoreGState()
            }
            for turn in 0..<16 { stamp(Theme.hex(0x1B2238).cgColor, cos(CGFloat(turn) * .pi / 8) * rim, sin(CGFloat(turn) * .pi / 8) * rim) }
            stamp(Theme.hex(color(of: thing)).cgColor, 0, 0)
            // Two spars turn the diamond into a kite.
            if thing == "diamond.fill" {
                context.saveGState()
                context.clip(to: place, mask: shape)
                context.setStrokeColor(Theme.hex(0xA54232).cgColor)
                context.setLineWidth(3)
                context.move(to: CGPoint(x: place.midX, y: place.minY)); context.addLine(to: CGPoint(x: place.midX, y: place.maxY))
                context.move(to: CGPoint(x: place.minX, y: place.midY)); context.addQuadCurve(to: CGPoint(x: place.maxX, y: place.midY), control: CGPoint(x: place.midX, y: place.midY + 10))
                context.strokePath()
                context.restoreGState()
            }
            drawn[thing] = context.makeImage()
        }
        return drawn
    }

    // MARK: Putting it together

    /// The pictures for an occasion, all the same size. nil when the sheet is not what it should be.
    static func frames(for pose: Pose, from sheet: CGImage, _ things: [String: CGImage]) -> [CGImage]? {
        // Room above and beside for what doesn't fit into the cell.
        let room = NSEdgeInsets(top: 60, left: 22, bottom: 4, right: 62), width = Int(cell.width + room.left + room.right), height = Int(cell.height + room.top + room.bottom)
        var pages: [SpriteSheet.Pixels] = []
        for (i, step) in steps(for: pose).enumerated() {
            guard let place = place(of: step.pose), let figure = sheet.cropping(to: place), let outline = SpriteSheet.Pixels(figure), let area = outline.content(in: (0..<outline.width, 0..<outline.height)),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            // A few reach over into the next cell by a hair.
            let home = CGRect(x: room.left, y: room.bottom, width: cell.width, height: cell.height)
            context.saveGState(); context.clip(to: home.insetBy(dx: 2, dy: 0)); context.draw(figure, in: home); context.restoreGState()
            if let thing = step.thing.flatMap({ things[$0] }) {
                let size = CGSize(width: thing.width, height: thing.height), top = CGFloat(area.y.lowerBound), head = outline.content(in: (area.x, area.y.lowerBound..<min(area.y.lowerBound + 30, area.y.upperBound))) ?? area
                // From the top left of the cell, like the hands
                let middle = switch step.spot {
                case .hand: hands[step.pose] ?? CGPoint(x: 150, y: 190)
                case .above: CGPoint(x: CGFloat(head.x.lowerBound + head.x.upperBound) / 2, y: top - size.height / 2 - 4)
                case .ground: CGPoint(x: cell.width + 14, y: cell.height - size.height / 2 - 2)
                }
                context.draw(thing, in: CGRect(x: room.left + middle.x - size.width / 2, y: room.bottom + cell.height - middle.y - size.height / 2, width: size.width, height: size.height))
            }
            // macOS makes one picture out of two that are the same, and then the moves would not fit any more. A speck nobody can
            // see keeps them apart.
            let middle = CGPoint(x: room.left + CGFloat((area.x.lowerBound + area.x.upperBound) / 2 + i), y: room.bottom + cell.height - CGFloat((area.y.lowerBound + area.y.upperBound) / 2))
            context.setFillColor(CGColor(gray: 0.5, alpha: 0.1))
            context.fill(CGRect(origin: middle, size: CGSize(width: 1, height: 1)))
            guard let page = context.makeImage(), let pixels = SpriteSheet.Pixels(page) else { return nil }
            pages.append(pixels)
        }
        // One common crop, or the figure would jump about.
        let areas = pages.compactMap { $0.content(in: (0..<width, 0..<height), threshold: 12) }
        guard areas.count == pages.count, let left = areas.map(\.x.lowerBound).min(), let right = areas.map(\.x.upperBound).max(), let top = areas.map(\.y.lowerBound).min(), let bottom = areas.map(\.y.upperBound).max() else { return nil }
        return pages.compactMap { $0.image()?.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top)) }
    }

    /// Writes everything this character needs into Verso's folder and returns who that is.
    func arrive(in folder: URL) async throws -> Persona {
        let all = Pose.allCases, things = await Self.things(for: all), marks = String(UUID().uuidString.prefix(8))
        return try await Task.detached(priority: .userInitiated) {
            guard let sheet else { throw CheckProblem("\(name) is missing from the app. Build it again with build.sh.") }
            var persona = Persona(name: name)
            do {
                for pose in all {
                    guard let frames = Self.frames(for: pose, from: sheet, things) else { throw CheckProblem("The picture of \(name) is damaged") }
                    let file = "\(pose.rawValue)-\(marks)" + (pose == .idle ? Resting.mark : ".png")
                    try SpriteSheet.write(pose == .idle ? [(frames[0], 1)] : SpriteSheet.sequence(frames, for: pose), to: folder.appending(path: file))
                    if pose == .idle { persona.file = file } else { persona.poses[pose.rawValue] = file }
                }
            } catch {
                // Nothing half-finished stays behind.
                for file in persona.files { try? FileManager.default.removeItem(at: folder.appending(path: file)) }
                throw error
            }
            return persona
        }.value
    }

    /// Only the figure, for choosing.
    func portrait() -> CGImage? { sheet.flatMap { Self.frames(for: .idle, from: $0, [:])?.first } }
}
