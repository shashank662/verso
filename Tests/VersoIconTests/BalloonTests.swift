import AppKit
import Testing
@testable import VersoCore
@testable import VersoUI

/// It may look drawn by hand. The words in it may not suffer from that.
@MainActor @Suite("Balloon")
struct BalloonTests {
    /// From a single line to the longest list before leaving
    nonisolated private static let sizes = [CGSize(width: 258, height: 40), CGSize(width: 258, height: 62), CGSize(width: 258, height: 118), CGSize(width: 258, height: 205), CGSize(width: 306, height: 333), CGSize(width: 306, height: 640)]
    nonisolated private static let sides = [Balloon.Side.below, .above, .left, .right]

    private func tip(_ box: CGRect, _ side: Balloon.Side, _ along: CGFloat) -> CGPoint {
        let far = Balloon.reach - 2
        return switch side {
        case .below: CGPoint(x: box.minX + box.width * along, y: box.minY - far)
        case .above: CGPoint(x: box.minX + box.width * along, y: box.maxY + far)
        case .left: CGPoint(x: box.minX - far, y: box.minY + box.height * along)
        case .right: CGPoint(x: box.maxX + far, y: box.minY + box.height * along)
        }
    }

    /// Everything that is written stands on paper, wherever he is and however little there is to say.
    @Test(arguments: sizes, sides) func theWordsAreInside(_ size: CGSize, _ side: Balloon.Side) {
        let box = CGRect(origin: CGPoint(x: 44, y: 44), size: size), words = box.insetBy(dx: 11, dy: 11)
        for along in stride(from: 0.0, through: 1, by: 0.05) {
            let tip = tip(box, side, along), path = Balloon.outline(box, side: side, tip: tip), around = path.boundingBoxOfPath
            var bare = 0
            for i in 0...14 { for j in 0...8 where !path.contains(CGPoint(x: words.minX + words.width * CGFloat(i) / 14, y: words.minY + words.height * CGFloat(j) / 8)) { bare += 1 } }
            #expect(bare == 0, "\(size) \(side) \(along)")
            // The tail ends exactly at him, and nothing but the tail goes any further than the bulge.
            #expect(around.insetBy(dx: -0.01, dy: -0.01).contains(tip) && box.insetBy(dx: -3.1, dy: -3.1).union(CGRect(origin: tip, size: .zero)).insetBy(dx: -0.01, dy: -0.01).contains(around), "\(size) \(side) \(along): \(around)")
            // Drawn in one line that never crosses itself: filled either way, it is the same.
            for i in 0...30 { for j in 0...12 {
                let point = CGPoint(x: around.minX + around.width * (CGFloat(i) + 0.5) / 31, y: around.minY + around.height * (CGFloat(j) + 0.5) / 13)
                if path.contains(point, using: .winding) != path.contains(point, using: .evenOdd) { Issue.record("\(size) \(side) \(along) crosses itself near \(point)") }
            } }
        }
    }

    /// He can also be in the way, on a screen that has no room left. Then there is no tail.
    @Test(arguments: sides) func withoutRoomThereIsNoTail(_ side: Balloon.Side) {
        let box = CGRect(x: 44, y: 44, width: 258, height: 100)
        let around = Balloon.outline(box, side: side, tip: CGPoint(x: box.midX, y: box.midY)).boundingBoxOfPath
        #expect(box.insetBy(dx: -3.1, dy: -3.1).contains(around) && around.contains(box.insetBy(dx: 0.01, dy: 0.01)))
        for odd in [CGPoint(x: -4000, y: -4000), CGPoint(x: 4000, y: 4000), CGPoint(x: box.minX, y: box.minY)] { #expect(Balloon.outline(box, side: side, tip: odd).contains(CGPoint(x: box.midX, y: box.midY))) }
    }

    @Test(arguments: sizes) func theDotsKeepOutOfTheWay(_ size: CGSize) {
        let box = CGRect(origin: CGPoint(x: 44, y: 44), size: size), path = Balloon.outline(box, side: .below, tip: tip(box, .below, 0.8)), dots = Balloon.dots(in: box, within: path), around = dots.boundingBoxOfPath
        #expect(!dots.isEmpty && path.boundingBoxOfPath.contains(around) && around.minX > box.midX - 8, "\(around)")
    }

    /// It is worked out in the moment something is said, so it has to be quick.
    @Test func drawingTakesNoTime() {
        let box = CGRect(x: 44, y: 44, width: 306, height: 330), start = ContinuousClock.now
        for i in 0..<40 { _ = Balloon.dots(in: box, within: Balloon.outline(box, side: .below, tip: CGPoint(x: 60 + CGFloat(i) * 5, y: 26))) }
        #expect((ContinuousClock.now - start) / 40 < .milliseconds(8))
    }

    /// The star says at a glance what it is about. What has gone wrong comes before what it is about.
    @Test func everythingHasItsStar() {
        let reminder = Reminder(id: 1, title: "Call")
        #expect(SpeechNote(title: "Saved").symbol == nil && SpeechNote(title: "Saved", sign: "mic").symbol == "mic")
        #expect(SpeechNote(title: "Call", reminders: [reminder]).symbol == "bell" && SpeechNote(title: "3 things happened", alerts: [1, 2, 3]).symbol == "bell")
        #expect(SpeechNote(title: "Failed", mood: .late, alerts: [1]).symbol == "exclamationmark" && SpeechNote(title: "Hm", mood: .warn, answer: 1).symbol == "exclamationmark" && SpeechNote(title: "Passed", mood: .good, alerts: [1]).symbol == "checkmark")
        #expect(SpeechNote(title: "Answered", answer: 1).symbol == "sparkles" && SpeechNote(title: "Logging out?", isWrapUp: true).symbol == Pose.leaving.symbol)
        for festival in Festival.allCases { let note = SpeechNote(title: "Happy day", festival: festival); #expect(note.symbol == festival.pose.symbol && note.tint != nil) }
        // Every one of them exists on this Mac, as a symbol or as one of the marks Verso brings along.
        for name in Set(Pose.allCases.map(\.symbol) + ["bell", "gift", "calendar", "checkmark", "exclamationmark", "sparkles", "gearshape"]) { #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil || Logo.image(name, side: 14) != nil, "\(name)") }
    }

    /// GitHub and GitLab have their own marks; on a balloon they are in its one colour. Everything else stays a symbol.
    @Test func servicesShowTheirOwnMarks() throws {
        #expect(WatchDraft.Kind.github.symbol == Logo.github && WatchDraft.Kind.gitlab.symbol == Logo.gitlab && Pose.gitlab.symbol == Logo.gitlab)
        #expect(Logo.image("bell", side: 14) == nil)
        for name in [Logo.github, Logo.gitlab] {
            let plain = try #require(Logo.image(name, side: 15))
            // GitLab keeps its oranges, GitHub takes the colour of the text.
            #expect(plain.isTemplate == (name == Logo.github) && Logo.hasColours(name) == (name == Logo.gitlab) && plain.size == NSSize(width: 15, height: 15))
            let tinted = try #require(Logo.image(name, side: 20, tint: .systemRed))
            let data = try #require(tinted.tiffRepresentation), picture = try #require(NSBitmapImageRep(data: data))
            var filled = 0, red = 0
            for x in 0..<picture.pixelsWide { for y in 0..<picture.pixelsHigh { if let c = picture.colorAt(x: x, y: y), c.alphaComponent > 0.9 { filled += 1; if c.redComponent > 0.8 && c.greenComponent < 0.4 { red += 1 } } } }
            // A mark, not a square and not nothing, and all of it in the tint.
            #expect(filled > picture.pixelsWide * picture.pixelsHigh / 4 && filled < picture.pixelsWide * picture.pixelsHigh * 9 / 10 && red == filled, "\(name) \(filled) \(red)")
        }
    }

    @Test func roomForFiveTitlesAndTheRest() {
        let reminders = (1...7).map { Reminder(id: $0, title: "Call \($0)") }
        #expect(SpeechNote(title: "Due", reminders: reminders).lineLimit == 6)
        #expect(SpeechNote(title: "Two", reminders: Array(reminders.prefix(2))).lineLimit == 6)
        #expect(SpeechNote(title: "One", reminders: [reminders[0]]).lineLimit == 4)
        #expect(SpeechNote(title: "News").lineLimit == 4)
    }

    @Test func aHandDecidesWhatHappens() throws {
        Motion.reducedForTests = true
        defer { Motion.reducedForTests = nil }
        let window = SpeechWindow()
        window.setFrame(CGRect(x: 500, y: 500, width: 420, height: 240), display: false)
        window.drag(to: CGPoint(x: 600, y: 600), at: 1)
        window.drag(to: CGPoint(x: 620, y: 590), at: 1.1)
        #expect(window.frame.origin == CGPoint(x: 520, y: 490), "it follows exactly")
        window.drag(to: CGPoint(x: 620, y: 590), at: 1.5)
        #expect(window.letGo(at: 1.6) == nil && window.frame.origin == CGPoint(x: 520, y: 490), "a slow drag puts the note down here")
        window.drag(to: CGPoint(x: 600, y: 600), at: 2)
        for i in 1...6 { window.drag(to: CGPoint(x: 600 + CGFloat(i) * 14, y: 600 + CGFloat(i) * 6), at: 2 + Double(i) * 0.012) }
        let push = try #require(window.letGo(at: 2.075))
        #expect(push.dx > 420 && push.dy > 100, "a flick is a flick, however short")
        window.setFrameOrigin(CGPoint(x: 500, y: 500))
        window.drag(to: .zero, at: 3); window.drag(to: CGPoint(x: -200, y: 0), at: 3.5); window.drag(to: CGPoint(x: -200, y: 0), at: 4)
        #expect(window.letGo(at: 4.2) == nil && window.frame.minX == 300, "distance alone never dismisses a note")
        #expect(window.letGo(at: 5) == nil, "nothing is held any more")
    }

    @Test func aBubbleKeepsItsDistanceAcrossDisplaysAndRestarts() throws {
        let speaker = CGRect(x: 500, y: 320, width: 76, height: 100), screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let size = CGSize(width: 258, height: 60), offset = CGSize(width: 300, height: 42)
        let beside = Placement.speech(size: size, speaker: speaker, in: screen, prefersSide: true)
        #expect(beside.box.minX > speaker.maxX && beside.side == .left)
        let placed = Placement.speech(size: size, speaker: speaker, in: screen, offset: offset)
        #expect(placed.box.midX == speaker.midX + 300 && placed.box.midY == speaker.midY + 42)
        let shifted = Placement.speech(size: size, speaker: speaker.offsetBy(dx: -1200, dy: 0), in: screen.offsetBy(dx: -1200, dy: 0), offset: offset)
        #expect(placed.box.offsetBy(dx: -1200, dy: 0) == shifted.box)
        let taller = Placement.speech(size: CGSize(width: 306, height: 340), speaker: speaker, in: screen, avoiding: placed.box, offset: offset)
        #expect(!taller.box.intersects(placed.box) && !taller.box.intersects(speaker))
        let jump = speaker.insetBy(dx: -52, dy: -105)
        let raised = Placement.speech(size: size, speaker: speaker, in: screen, offset: CGSize(width: 0, height: 112), stage: jump)
        #expect(!raised.box.intersects(jump))
        #expect(Placement.speech(size: size, speaker: speaker, in: screen, offset: offset, stage: jump) == placed)
        for far in [-10_000.0, 0, 10_000.0] {
            let spot = Placement.speech(size: size, speaker: speaker, in: screen, offset: CGSize(width: far, height: -far))
            #expect(screen.contains(spot.box) && !speaker.intersects(spot.box))
            #expect(spot.box.insetBy(dx: -Balloon.room, dy: -Balloon.room).contains(spot.tip))
        }
        try inFolder { folder in
            let store = try Store(home: Home(root: folder)), prefs = Preferences(store: store)
            prefs.bubbleOffset = offset
            #expect(Preferences(store: store).bubbleOffset == offset)
            prefs.bubbleOffset = nil
            #expect(Preferences(store: store).bubbleOffset == nil)
        }
    }

    @Test func eachLookLeavesItsOwnTrace() throws {
        // Spider shares its trace with one of the optional looks.
        let extra = CharacterTraits.defaults.keys.filter { $0 != Persona.spider }
        let names = (extra.isEmpty ? [Persona.spider] : extra) + ["Verso"]
        var seen = [Farewell]()
        for name in names {
            let style = Farewell(character: name)
            #expect(!seen.contains(style) && !style.path.isEmpty, "\(name)")
            seen.append(style)
            let surface = CALayer()
            style.scatter(on: surface, in: CGRect(x: 50, y: 50, width: 240, height: 180), wind: CGVector(dx: 76, dy: 40))
            let flakes = try #require(surface.sublayers)
            #expect((12...25).contains(flakes.count))
            #expect(flakes.allSatisfy { $0.opacity == 0 && ($0.animation(forKey: "drift")?.duration ?? 10) < 1 })
        }
        #expect(Farewell(character: "Other") == .leaves)
        #expect(Farewell(character: " spiDER ") == Farewell(character: Persona.spider))
    }
}
