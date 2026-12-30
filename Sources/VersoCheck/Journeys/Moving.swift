import AppKit
@testable import VersoCore
@testable import VersoUI

/// Real windows on the move: thrown, caught, sent around and interrupted.
extension Drive {
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Takes hold of the icon in its middle and moves it, one step a frame.
    private static func pull(_ window: IconWindow, by distance: CGVector, steps: Int, letGo: Bool = true, waiting: Int = 0) async {
        let start = CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY)
        window.icon.press(at: start, time: now)
        for i in 1...steps {
            await pause(8)
            window.icon.drag(to: CGPoint(x: start.x + distance.dx * Double(i) / Double(steps), y: start.y + distance.dy * Double(i) / Double(steps)), at: now)
        }
        if waiting > 0 { await pause(waiting) }
        if letGo { window.icon.release(clicks: 1, at: now) }
    }

    static func facing() async throws {
        let controller = try await makeController(demo: false), prefs = controller.prefs, window = controller.iconWindow
        let home = controller.store.home, icon = window.icon, screen = NSScreen.screens[0].frame
        defer { Motion.reducedForTests = nil; finish(controller) }
        Motion.reducedForTests = false
        icon.displays = { [screen] }
        // The feet are well to one side and the arm reaches out to the other.
        func shape(_ step: Int) -> CGImage {
            let pen = CGContext(data: nil, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pen.setFillColor(Theme.hex(0x5588FF).cgColor)
            pen.fill(CGRect(x: 24, y: 8, width: 48, height: 136))
            pen.fill(CGRect(x: 60, y: 65 + step * 4, width: 94, height: 12))
            return pen.makeImage()!
        }
        try FileManager.default.createDirectory(at: home.icon, withIntermediateDirectories: true)
        try SpriteSheet.write([(shape(0), 1)], to: home.icon.appending(path: "blue.rest.png"))
        try SpriteSheet.write((0..<7).map { (shape($0), 0.3) }, to: home.icon.appending(path: "reach.png"))
        try Pictures.gif(at: home.icon.appending(path: "dot.gif"))
        prefs.add(Persona(name: "Blue", file: "blue.rest.png", poses: ["held": "reach.png", "strike": "reach.png", "price": "reach.png"]))
        prefs.add(Persona(name: "Dot", file: "dot.gif"))
        prefs.become("Blue")
        prefs.usesBubble = true
        prefs.wrapsUp = false
        controller.start()
        await eventually("on the right it looks left") { icon.isTurned }
        expect(icon.turn.animation(forKey: "turn") == nil && icon.stance.middle < icon.size * 0.4, "the first picture is already facing in")

        /// Takes him to another part of the screen, holds him still, and puts him down.
        func drop(at part: Double, turned: Bool) async {
            let way = screen.minX + part * screen.width - window.pictureFrame.midX
            await pull(window, by: CGVector(dx: way, dy: 0), steps: 5, letGo: false)
            expect(icon.isHeld && icon.isTurned == (way < 0), "in the hand he looks where he is going", "\(way)")
            await eventually("held still, he stands") { !window.isPerforming && icon.isHeld && !icon.isAway }
            expect(icon.isTurned == (way < 0), "and still looks the same way")
            // Let go too early, and it is a throw.
            await pause(150)
            icon.release(clicks: 1)
            await eventually("put down, he turns into the screen") { !icon.isHeld && !window.isPerforming && icon.isTurned == turned }
        }
        await drop(at: 0.25, turned: false)
        await drop(at: 0.52, turned: true)
        await drop(at: 0.5 - 5 / screen.width, turned: true)
        await drop(at: 0.48, turned: false)
        await drop(at: 0.5 + 5 / screen.width, turned: false)
        await drop(at: 0.7, turned: true)
        func middle() -> CGPoint { CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY) }

        // Taken hold of, and nothing else
        let there = middle()
        icon.press(at: there, time: now)
        await pause(300)
        expect(!window.isPerforming && !icon.isHeld && icon.isTurned, "a hand on him changes nothing")
        icon.drag(to: CGPoint(x: there.x, y: there.y + 6), at: now)
        await pause(300)
        expect(icon.isHeld && !window.isPerforming && icon.isTurned, "nor does a tremor")
        // Right across the middle and back
        for (x, turned) in [(screen.midX + 40, true), (screen.midX - 60, true), (screen.midX - 45, true), (screen.midX - 30, false), (screen.midX + 60, false), (screen.midX + 50, false), (screen.midX + 30, true)] {
            icon.drag(to: CGPoint(x: x, y: there.y), at: now)
            expect(icon.isTurned == turned, "the middle of the screen means nothing on the way, only a real change of direction does", "\(x - screen.midX) \(icon.isTurned)")
        }
        expect(icon.turn.animation(forKey: "turn")?.duration == 0.3, "he turns, he doesn't jump round")
        // Kept moving: he flies for as long as that takes, also straight up.
        if CGDisplayIsAsleep(CGMainDisplayID()) == 0 {
            for i in 0..<50 { icon.drag(to: CGPoint(x: screen.midX + 30, y: there.y + Double(i) * 4), at: now); await pause(8) }
            expect(window.isPerforming && icon.isUnderway && icon.isTurned, "on the way he flies, and up is no reason to turn")
            await eventually("he stops flying as soon as the hand rests", seconds: 1.5) { !window.isPerforming && icon.isHeld }
            await pause(200)
            expect(Motion.running == 0, "nothing runs while he hangs there")
            for i in 0..<20 { icon.drag(to: CGPoint(x: screen.midX + 30 + Double(i) * 8, y: there.y + 200), at: now); await pause(8) }
            expect(window.isPerforming && !icon.isTurned, "and sets out again with the hand")

            // Interrupted under a hand that then rests
            func sweep(_ steps: Int = 25) async { for i in 0..<steps { icon.drag(to: CGPoint(x: screen.midX + 200 - Double(i) * 6, y: there.y + 150), at: now); await pause(8) } }
            await sweep()
            expect(window.isPerforming, "(flying)")
            controller.placeIcon()
            expect(!window.isPerforming && !icon.isAway, "a change of displays ends the flight, also in a hand")
            await sweep()
            icon.press(at: middle(), time: now)
            expect(!window.isPerforming && !icon.isAway, "so does a second press after a lost release")
            await sweep()
            let news = SpeechNote(title: "News", text: "While he is on his way.")
            controller.wardrobe.perform([.strike], else: nil)
            await pause(120)
            await sweep(10)
            expect(window.isPerforming && icon.travel == .swing, "nothing else takes over on the way", "\(news.title)")
            prefs.motion = .never
            await sweep()
            expect(!window.isPerforming, "with animations off he is only moved")
            prefs.motion = .always
            await sweep()
            controller.wardrobe.become("Dot")
            // He has to stand still in between, or nobody would ask again how he flies.
            await pause(500)
            await sweep()
            expect(!window.isPerforming, "somebody new doesn't fly like the one before")
            controller.wardrobe.become("Blue")
            icon.release(clicks: 1, at: now)
            await eventually("(down)") { !icon.isHeld && !window.isPerforming && icon.stance.middle < icon.size * 0.4 }
            icon.press(at: middle(), time: now)
            icon.drag(to: CGPoint(x: middle().x + 5, y: middle().y), at: now)
        } else { print("  – [facing] the display is asleep, so nothing can be said about flying in the hand") }
        icon.drag(to: there, at: now)
        await pause(150)
        icon.release(clicks: 1, at: now)
        await eventually("(back again)") { !icon.isHeld && !window.isPerforming && icon.isTurned }

        // Thrown across the middle
        let start = middle()
        icon.press(at: start, time: 1)
        icon.drag(to: CGPoint(x: start.x - 120, y: start.y), at: 1.03)
        icon.release(clicks: 1, at: 1.031)
        expect(icon.isHeld && icon.isTurned && (icon.destination?.x ?? screen.maxX) < screen.midX, "thrown across the middle, looking ahead")
        await eventually("he flies through the air") { window.isPerforming || !icon.isHeld }
        if CGDisplayIsAsleep(CGMainDisplayID()) == 0, let stage = window.stage, let root = stage.contentView?.layer {
            var behind = 0.0, fits = true, isAlike = true, looksAhead = true
            while window.stage === stage, icon.isHeld {
                let art = stage.picture, head = art.convert(CGPoint(x: art.bounds.midX, y: art.bounds.maxY), to: root), feet = art.convert(CGPoint(x: art.bounds.midX, y: 0), to: root)
                let angle = atan2(feet.x - head.x, head.y - feet.y)
                isAlike = isAlike && abs(angle - icon.swing.value) < 0.02
                fits = fits && root.bounds.insetBy(dx: -1, dy: -1).contains(art.convert(art.bounds, to: root))
                behind = max(behind, angle)
                looksAhead = looksAhead && icon.isTurned
                await pause(8)
            }
            expect(looksAhead, "in the air he looks ahead all the way")
            expect(behind > 0.2 && isAlike, "it leans like the icon, with the feet trailing behind", "\(behind)")
            expect(fits, "and there is room for it")
        } else { expect(false, "there is a stage to look at") }
        await eventually("and turns into the screen once he has landed") { !icon.isHeld && !icon.isTurned && !window.isPerforming }

        // Caught in the air
        icon.press(at: middle(), time: 1)
        icon.drag(to: CGPoint(x: middle().x + 60, y: start.y), at: 1.03)
        icon.release(clicks: 1, at: 1.031)
        await eventually("(on the way again)") { window.isPerforming }
        icon.press(at: middle(), time: now)
        expect(!window.isPerforming && !icon.isAway, "a hand that catches him stops the flight")
        icon.release(clicks: 1, at: now)
        await eventually("(put down)") { !icon.isHeld && !window.isPerforming }
        window.setFrameOrigin(CGPoint(x: window.frame.minX, y: screen.midY - 200))
        icon.fly(to: CGPoint(x: window.pictureFrame.minX + 4, y: window.pictureFrame.minY + 160))
        expect(icon.goesLeft == nil, "sent straight up later, the old direction is forgotten")
        await eventually("(up there)") { !icon.isHeld }
        await drop(at: 0.25, turned: false)

        // A voice note that begins or ends in somebody's hand
        func record(_ on: Bool) { controller.voice.state = on ? .recording(since: .now) : .idle; controller.voice.onChange(on) }
        func dragging(_ middleOfIt: () -> Void) async {
            let from = middle()
            icon.press(at: from, time: now)
            for i in 1...20 { icon.drag(to: CGPoint(x: from.x + Double(i) * 3, y: from.y), at: now); await pause(8); if i == 12 { middleOfIt() } }
            await pause(150)
            icon.release(clicks: 1, at: now)
            await eventually("(put down)") { !icon.isHeld }
        }
        prefs.change("Blue") { $0.poses["listening"] = "reach.png" }
        await dragging { record(true) }
        await eventually("begun on the way, he listens once he is down") { window.isPerforming && icon.travel == .still }
        record(false)
        expect(!window.isPerforming, "and stops with the recording")
        for flies in [true, false] {
            prefs.change("Blue") { $0.poses["held"] = flies ? "reach.png" : nil }
            record(true)
            await eventually("he listens") { window.isPerforming }
            await dragging { record(false) }
            await pause(400)
            expect(!window.isPerforming && !icon.isAway, "ended on the way, he doesn’t listen to nobody", "flies: \(flies)")
        }
        prefs.change("Blue") { $0.poses["held"] = "reach.png"; $0.poses["listening"] = nil }
        await drop(at: 0.25, turned: false)

        func checkFeet(_ pose: Pose) {
            guard let stage = window.stage, let root = stage.contentView?.layer, let image = stage.picture.contents, case let (turn, art) = (stage.turn, stage.picture),
                  let feet = Stance(of: IconFrames(images: [image as! CGImage], durations: [0], scale: art.contentsScale)) else { return expect(false, "the act has a picture") }
            let spot = art.convert(CGPoint(x: feet.middle, y: feet.bottom), to: root)
            let dx = stage.frame.minX + spot.x - window.figure.midX, dy = stage.frame.minY + spot.y - window.pictureFrame.minY - icon.stance.bottom
            expect(abs(dx) <= 1 && abs(dy) <= 1, "the feet stay put for \(pose)", "\(dx), \(dy)")
            expect(turn.transform.m11 == (icon.isTurned && pose != .price ? -1 : 1), "only the chart always goes the same way")
        }
        for right in [false, true] {
            if right { await drop(at: 0.75, turned: true) }
            for pose in [Pose.strike, .price] {
                controller.wardrobe.perform([pose], else: nil)
                await eventually("an act starts") { window.isPerforming }
                checkFeet(pose)
                let stage = window.stage, frame = stage?.frame
                prefs.persona.isReversed = true
                await eventually("a turn in the middle of the act") { icon.isTurned != right }
                expect(window.stage === stage && stage?.frame == frame, "the stage does not move")
                checkFeet(pose)
                prefs.persona.isReversed = false
                await eventually("turns back") { icon.isTurned == right }
                window.endPerformance()
            }
        }

        controller.say(SpeechNote(title: "Ready", text: "Here we go."))
        let old = window.figure.midX
        prefs.looksInward = false
        await eventually("looks straight ahead with the switch off") { !icon.isTurned }
        if let bubble = controller.bubble {
            let tip = bubble.frame.minX + bubble.balloon.tip.x
            let towards = switch bubble.balloon.side {
            case .above, .below: window.figure.midX
            case .left: window.figure.maxX + 2
            case .right: window.figure.minX - 2
            }
            expect(bubble.isVisible && screen.contains(bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room)) && abs(tip - towards) <= 1 && abs(window.figure.midX - old) > 5, "the dialog still points at the figure", "\(tip), \(window.figure)")
        } else { expect(false, "a dialog is open") }
        controller.notes.forEach(controller.dismiss)
        Motion.reducedForTests = true
        prefs.looksInward = true
        await eventually("Reduce Motion still faces in") { icon.isTurned }
        expect(icon.turn.animation(forKey: "turn") == nil, "without a turn animation")
        Motion.reducedForTests = false

        let before = icon.art
        prefs.iconSize = 113
        await eventually("the bigger picture faces in too") { icon.art !== before && icon.size == 113 && icon.isTurned }
        controller.wardrobe.become("Dot")
        await eventually("a GIF stays as drawn") { !icon.isTurned }
        expect(icon.turn.animation(forKey: "turn") == nil, "no turn on changing pictures")
        controller.wardrobe.become("Blue")
        await eventually("the character looks in again") { icon.isTurned }
        prefs.panelSize = Preferences.smallestPanel
        controller.showPanel(.ideas, settings: true)
        guard let panel = controller.panel else { return expect(false, "Settings opened") }
        await eventually("the settings are at full size") { !panel.isTravelling }
        let hands = Hands(window: panel)
        guard let button = await hands.waitFor("Turn around", role: "AXButton") else { return expect(false, "a button to turn around") }
        // What lies below the edge is prepared before it has its final place, so this looks again.
        await eventually("it can be scrolled to") {
            hands.scroll(to: hands.find("Turn around", role: "AXButton")?.frame ?? button.frame)
            return hands.find("Turn around", role: "AXButton").map { panel.frame.insetBy(dx: 0, dy: 8).contains($0.frame) } == true
        }
        await pause(300)
        if let button = hands.find("Turn around", role: "AXButton"), let toggle = hands.find("Looks into the screen", role: "AXCheckBox") {
            expect(panel.frame.width == 440 && panel.frame.contains(button.frame.union(toggle.frame)) && !button.frame.intersects(toggle.frame) && hands.find("Drawn facing the other way?") != nil, "both controls fit in the smallest panel", "\(panel.frame), \(toggle.frame), \(button.frame)")
        } else { expect(false, "both controls are present") }
        await hands.click("Turn around", role: "AXButton")
        await eventually("the button reverses this character") { prefs.persona.isReversed == true && !icon.isTurned }
        await hands.click("Looks into the screen", role: "AXCheckBox")
        await eventually("the switch leaves the manual turn in place") { !prefs.looksInward && icon.isTurned }
        controller.closePanel()
        controller.stop()
        window.orderOut(nil)
        let again = try await makeController(demo: false, at: home)
        again.start()
        await eventually("after a restart the direction and both choices are remembered") { again.iconWindow.icon.isTurned && !again.prefs.looksInward && again.prefs.persona.isReversed == true && again.prefs.persona(named: "Dot")?.isReversed == nil }
        let suit = again.iconWindow
        let pilot = try JSONDecoder().decode(CharacterTraits.self, from: Data(#"{"carry":"suit"}"#.utf8))
        again.prefs.add(Persona(name: "Pilot", file: "blue.rest.png", poses: ["held": "reach.png"], traits: pilot))
        again.wardrobe.become("Pilot")
        again.prefs.change("Pilot") { $0.name = "Nicknamed suit" }
        await eventually("the suit is ready") { suit.icon.art.contents != nil && !suit.icon.isTurned }
        again.prefs.place = nil
        suit.setFrameOrigin(CGPoint(x: screen.midX, y: screen.midY))
        again.placeIcon(slides: true)
        await eventually("the return uses the suit after a rename", seconds: 1) { suit.stage?.thruster != nil }
        if let stage = suit.stage {
            stage.lean(.pi / 4)
            suit.face(false, animated: true)
            expect(stage.turn.transform.m11 == 1, "the suit looks where it is going, whichever way it banks")
            stage.lean(-.pi / 4)
            suit.face(true, animated: true)
            expect(stage.turn.transform.m11 == 1 && stage.turn.animation(forKey: "turn") == nil, "the suit faces right without folding")
        }
        expect(suit.icon.turn.animation(forKey: "turn") == nil, "landing cannot reveal a half-turned picture")
        again.placeIcon()
        await pause(80)
        expect(!suit.icon.isHeld && !suit.isPerforming && !suit.icon.isAway, "interrupting a return clears the held pose")
        again.prefs.change("Nicknamed suit") { $0.poses["strike"] = "reach.png" }
        again.wardrobe.perform([.strike], else: nil)
        await eventually("and he is free for the next thing") { suit.isPerforming }
        suit.endPerformance()

        // In a hand: out to the right, a little way back, and still.
        func carry(_ way: [Double]) async -> Set<Bool> {
            let from = CGPoint(x: suit.pictureFrame.midX, y: suit.pictureFrame.midY)
            var x = 0.0, seen = Set<Bool>()
            suit.icon.press(at: from, time: now)
            for leg in way { for _ in 0..<Int(abs(leg) / 4) {
                x += leg < 0 ? -4 : 4
                suit.icon.drag(to: CGPoint(x: from.x + x, y: from.y), at: now)
                await pause(8)
                if let stage = suit.stage { seen.insert(stage.turn.transform.m11 < 0) }
            } }
            await eventually("(held still)") { !suit.isPerforming }
            return seen
        }
        suit.setFrameOrigin(CGPoint(x: screen.midX - 200, y: screen.midY))
        for reversed in [false, true] {
            again.prefs.persona.isReversed = reversed
            await pause(400)
            let seen = await carry([240, -16])
            expect(!seen.contains(true) && suit.icon.goesLeft == false && suit.icon.isTurned == reversed, "a suit doesn’t turn round for a small step back, and stands as it flew", "\(seen) \(suit.icon.isTurned)")
            suit.icon.release(clicks: 1, at: now)
            await eventually("(down)") { !suit.icon.isHeld && !suit.isPerforming }
            _ = await carry([-240])
            expect(suit.icon.goesLeft == true && suit.icon.isTurned != reversed, "and to the left it is the other way round")
            suit.icon.release(clicks: 1, at: now)
            await eventually("(down again)") { !suit.icon.isHeld && !suit.isPerforming }
        }

        // Hidden on the way
        suit.icon.press(at: CGPoint(x: 700, y: 500), time: 1)
        suit.icon.drag(to: CGPoint(x: 640, y: 500), at: 1.03)
        suit.icon.release(clicks: 1, at: 1.031)
        if let hide = suit.icon.makeMenu().items.first(where: { $0.title.hasPrefix("Hide for") }) { _ = hide.target?.perform(hide.action) } else { expect(false, "the menu can hide him") }
        again.unhide()
        again.wardrobe.perform([.strike], else: nil)
        await eventually("back from hiding he acts as before") { suit.isPerforming }
        again.stop()
        again.iconWindow.orderOut(nil)
    }

    static func flight() async throws {
        let controller = try await makeController(demo: false)
        controller.start()
        let window = controller.iconWindow, icon = window.icon, prefs = controller.prefs, screen = NSScreen.screens[0].frame
        // One display, whatever is plugged in.
        icon.displays = { [screen] }
        func place(_ x: Double, _ y: Double) { icon.halt(); window.setFrameOrigin(CGPoint(x: screen.minX + x, y: screen.minY + y)) }
        func rest() async { await eventually("it comes to rest") { !icon.isHeld && Motion.running == 0 } }

        icon.setBadge(123)
        func badge() -> CGRect {
            let layer = icon.layer?.sublayers?.first { $0.sublayers?.first is CATextLayer }
            return (layer?.frame ?? .zero).offsetBy(dx: window.frame.minX, dy: window.frame.minY)
        }
        place(screen.width - icon.size - IconWindow.margin, screen.height - icon.size - IconWindow.margin)
        icon.onMoved()
        expect(badge().maxX == screen.maxX && badge().maxY == screen.maxY, "the whole number fits at the top right")
        expect(window.pictureFrame.maxX == screen.maxX && window.pictureFrame.maxY == screen.maxY, "the picture keeps its place")
        icon.displays = { [screen, screen.offsetBy(dx: screen.width, dy: 0)] }
        icon.onMoved()
        expect(badge().maxX == screen.maxX + 9 && badge().maxY == screen.maxY, "only the top is an edge where two displays meet")
        place(screen.width - icon.size - IconWindow.margin, 300)
        icon.onMoved()
        expect(badge().maxX == screen.maxX + 9, "the number can reach onto the next display")
        icon.displays = { [screen] }
        controller.placeIcon()
        expect(badge().maxX == screen.maxX, "unplugging it brings just the number inside")
        place(screen.width - icon.size - IconWindow.margin - 5, 300)
        icon.onMoved()
        expect(badge().maxX == screen.maxX, "only the four points outside move in")
        prefs.iconSize = 60
        await eventually("shrinking the picture frees the corner") { icon.size == 60 && badge().maxX == window.pictureFrame.maxX + 9 }
        prefs.iconSize = 76
        await eventually("growing it brings the number inside again") { icon.size == 76 && badge().maxX == screen.maxX }

        // Thrown
        place(screen.width - 300, 300)
        await pull(window, by: CGVector(dx: -160, dy: 60), steps: 10)
        let atRelease = window.pictureFrame.origin
        expect(icon.isHeld, "after a throw it is on its way")
        guard let goal = icon.destination else { expect(false, "it knows where it will land"); return finish(controller) }
        expect(goal.x < atRelease.x - 80 && goal.y > atRelease.y + 20, "in the direction of the hand", "\(atRelease) → \(goal)")
        var last = atRelease.x, steps: [Double] = []
        var widest = 0.0
        for _ in 0..<12 { widest = max(widest, abs(icon.swing.value)); await pause(30); steps.append(last - window.pictureFrame.minX); last = window.pictureFrame.minX }
        // A display that sleeps shows no pictures in between, and everything goes straight to its place.
        if CGDisplayIsAsleep(CGMainDisplayID()) == 0 {
            expect(steps[0] > 3 && steps.allSatisfy { $0 >= -0.6 }, "it glides on without a break", "\(steps)")
            expect(steps[0] > steps[10], "and gets slower", "\(steps)")
            expect(widest > 0.06 && widest < 0.6, "it leans into the movement", "\(widest)")
        } else { print("  – [flight] the display is asleep, so nothing can be said about the way there") }
        await rest()
        expect(icon.swing.value == 0 || abs(icon.swing.value) < 0.003, "and hangs straight again", "\(icon.swing.value)")
        expect(hypot(window.pictureFrame.minX - goal.x, window.pictureFrame.minY - goal.y) < 9, "it lands where it was going", "\(goal) \(window.pictureFrame.origin)")
        let landed = Placement.origin(for: prefs.place, size: window.pictureFrame.size, screens: [(Placement.id(of: NSScreen.screens[0]), screen, screen)])
        expect(hypot(window.pictureFrame.minX - landed.x, window.pictureFrame.minY - landed.y) < 1, "and that place is remembered", "\(landed) \(window.pictureFrame.origin)")

        // Put down
        place(700, 400)
        await pull(window, by: CGVector(dx: 90, dy: 0), steps: 14, waiting: 160)
        let putDown = window.pictureFrame.origin
        expect(!icon.isHeld, "held still and let go, it stays")
        await pause(250)
        expect(window.pictureFrame.origin == putDown, "exactly there")

        // Thrown at an edge, much too hard
        for (name, way) in [("right", CGVector(dx: 700, dy: 0)), ("left", CGVector(dx: -700, dy: 0)), ("top", CGVector(dx: 0, dy: 420)), ("bottom", CGVector(dx: 0, dy: -420)), ("corner", CGVector(dx: 600, dy: -400))] {
            place(way.dx > 0 ? screen.width - 900 : 860, way.dy > 0 ? screen.height - 520 : 480)
            await pull(window, by: way, steps: 8)
            var farthest = 0.0
            while icon.isHeld, farthest < 1000 {
                let picture = window.pictureFrame
                farthest = max(farthest, screen.minX - picture.minX, picture.maxX - screen.maxX, screen.minY - picture.minY, picture.maxY - screen.maxY)
                await pause(4)
            }
            await rest()
            expect(screen.contains(badge()), "the number lands on screen too")
            expect(farthest <= 76 * 0.5 + 1, "it gives way at the \(name) edge, but never disappears", "\(farthest)")
            expect(screen.insetBy(dx: -0.5, dy: -0.5).contains(window.pictureFrame), "and ends up inside", "\(window.pictureFrame)")
        }

        // Pulled past an edge by hand
        place(screen.width - 400, 300)
        await pull(window, by: CGVector(dx: 372, dy: 0), steps: 30, letGo: false)
        let over = window.pictureFrame.maxX - screen.maxX
        expect(icon.isStretched && over > 10 && over < 45, "past the edge it follows only reluctantly", "\(over)")
        await pause(120)
        icon.release(clicks: 1, at: now)
        await rest()
        expect(abs(window.pictureFrame.maxX - screen.maxX) < 1 && !icon.isStretched, "and comes back when it is let go", "\(window.pictureFrame.maxX)")

        expect(badge().maxX == screen.maxX, "the number comes back with it")
        icon.setBadge(0)

        // Caught
        place(300, 500)
        await pull(window, by: CGVector(dx: 260, dy: 0), steps: 12)
        await pause(90)
        let caughtAt = window.frame.origin
        icon.press(at: CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY), time: now)
        await pause(200)
        expect(hypot(window.frame.minX - caughtAt.x, window.frame.minY - caughtAt.y) < 25, "a hand on it stops it in mid-flight", "\(caughtAt) \(window.frame.origin)")
        let held = window.frame.origin
        await pause(120)
        expect(window.frame.origin == held, "completely")
        icon.release(clicks: 1, at: now)
        expect(controller.panel?.isOpen != true, "catching it is not a click")
        // Where a spring turns round it is slow, but not there yet.
        place(screen.width - 500, 500)
        await pull(window, by: CGVector(dx: 380, dy: 0), steps: 10)
        var isTurning = false
        for _ in 0..<600 where !isTurning { isTurning = window.pictureFrame.maxX > screen.maxX + 8 && abs(icon.speed) < 60; if !isTurning { try? await Task.sleep(for: .milliseconds(2)) } }
        if isTurning {
            icon.press(at: CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY), time: now); icon.release(clicks: 1, at: now)
            expect(controller.panel?.isOpen != true, "and neither is catching it where it turns round")
        }
        await rest()
        let kept = Placement.origin(for: prefs.place, size: window.pictureFrame.size, screens: [(Placement.id(of: NSScreen.screens[0]), screen, screen)])
        expect(hypot(kept.x - window.pictureFrame.minX, kept.y - window.pictureFrame.minY) < 1, "and it stays where it was caught")
        icon.press(at: CGPoint(x: 500, y: 500)); icon.release(clicks: 1)
        expect(controller.panel?.isOpen == true, "the next click opens the panel")
        controller.closePanel()

        // Caught and thrown again without letting go in between
        place(300, 500)
        await pull(window, by: CGVector(dx: 260, dy: 0), steps: 12)
        await pause(60)
        await pull(window, by: CGVector(dx: -150, dy: 80), steps: 10)
        expect((icon.destination?.x ?? 0) < window.pictureFrame.minX, "it can be thrown back out of the air")
        await rest()

        // The panel opens where the icon is going to be.
        place(screen.width - 260, 300)
        await pull(window, by: CGVector(dx: -200, dy: 0), steps: 12)
        let anchor = window.anchor
        expect(anchor.minX < window.pictureFrame.minX - 40, "(still on its way)")
        controller.showPanel(.ideas)
        await rest()
        await eventually("(the panel is there)") { controller.panel?.isTravelling == false }
        if let panel = controller.panel {
            let wanted = Placement.frame(size: panel.frame.size, beside: window.pictureFrame, in: NSScreen.screens[0].visibleFrame)
            expect(hypot(panel.frame.minX - wanted.minX, panel.frame.minY - wanted.minY) < 10 && hypot(anchor.minX - window.pictureFrame.minX, anchor.minY - window.pictureFrame.minY) < 9, "a panel opened in mid-flight waits at the landing place", "\(panel.frame) \(wanted)")
        }
        controller.closePanel()

        // Sent home, and interrupted by everything that can interrupt it
        place(400, 700)
        prefs.place = nil
        controller.placeIcon(slides: true)
        expect(icon.isHeld, "“Back to the corner” slides")
        await rest()
        let corner = Placement.origin(for: nil, size: window.pictureFrame.size, screens: [("", screen, NSScreen.screens[0].visibleFrame)])
        expect(hypot(window.pictureFrame.minX - corner.x, window.pictureFrame.minY - corner.y) < 1.5, "all the way", "\(corner) \(window.pictureFrame.origin)")
        await pull(window, by: CGVector(dx: -300, dy: 200), steps: 10)
        window.orderOut(nil)
        expect(!icon.isHeld && Motion.running == 0, "hiding it ends the flight")
        window.orderFrontRegardless()
        await pull(window, by: CGVector(dx: -200, dy: 200), steps: 10)
        prefs.iconSize = 110
        await eventually("changing the size in mid-flight") { window.pictureFrame.width == 110 }
        await rest()
        prefs.iconSize = 76
        await eventually("(and back)") { window.pictureFrame.width == 76 }
        await rest()

        // Onto another display and back. There is none to the left here, so it is made up.
        let other = CGRect(x: screen.minX - 1200, y: screen.minY, width: 1200, height: screen.height)
        icon.displays = { [screen, other] }
        place(60, 500)
        await pull(window, by: CGVector(dx: -300, dy: 0), steps: 20, letGo: false)
        expect(!icon.isStretched && window.pictureFrame.maxX < screen.minX, "where one display leads to another there is no edge", "\(window.pictureFrame)")
        icon.release(clicks: 1, at: now)
        await rest()
        icon.displays = { [screen] }

        // Reduce Motion
        Motion.reducedForTests = true
        place(600, 500)
        await pull(window, by: CGVector(dx: 260, dy: 0), steps: 10)
        expect(!icon.isHeld && Motion.running == 0, "with Reduce Motion it stays where it was let go")
        expect(abs(window.pictureFrame.minX - (screen.minX + 600 + IconWindow.margin + 260)) < 6, "exactly", "\(window.pictureFrame.minX)")
        Motion.reducedForTests = nil

        // The end of a drag got lost, and it is pressed again and again
        place(screen.width - 300, 300)
        await pull(window, by: CGVector(dx: 420, dy: -400), steps: 12, letGo: false)
        for _ in 0..<3 { icon.press(at: CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY), time: now) }
        icon.release(clicks: 2, at: now)
        await rest()
        expect(screen.insetBy(dx: -1, dy: -1).contains(window.pictureFrame), "it does not stay half off the screen", "\(window.pictureFrame)")
        controller.closePanel()

        // Anything, in any order. With a second display next to this one, it may well end up over there.
        func isOnAScreen() -> Bool { NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(window.pictureFrame) } }
        var dice = SystemRandomNumberGenerator()
        for round in 0..<480 {
            // Three times over, each with an end of its own.
            if round % 160 == 159 {
                icon.release(clicks: 2, at: now)
                controller.closePanel()
                await rest()
                expect(isOnAScreen(), "whatever happens to it, it ends up on the screen", "\(window.pictureFrame)")
            }
            let point = CGPoint(x: Double.random(in: -200...screen.width + 200, using: &dice), y: Double.random(in: -200...screen.height + 200, using: &dice))
            switch Int.random(in: 0..<9, using: &dice) {
            case 0, 1: icon.press(at: point, time: now)
            case 2, 3, 4: icon.drag(to: point, at: now)
            case 5: icon.release(clicks: Int.random(in: 1...2), at: now)
            case 6: controller.togglePanel()
            case 7: controller.placeIcon(slides: true)
            default: await pause(Int.random(in: 1...30, using: &dice))
            }
        }
        icon.release(clicks: 2, at: now)
        controller.closePanel()
        await rest()
        expect(isOnAScreen(), "whatever happens to it, it ends up on the screen", "\(window.pictureFrame)")
        finish(controller)
        expect(Motion.running == 0, "and nothing is left running")
    }

    static func sliding() async throws {
        let controller = try await makeController()
        Motion.reducedForTests = false
        defer { Motion.reducedForTests = nil }
        controller.start()
        let model = controller.model
        func rest() async { await eventually("windows come to rest") { Motion.running == 0 } }
        func solidity(_ window: NSWindow?) -> CGFloat { window.flatMap { Shell2.solidity[ObjectIdentifier($0)] } ?? -1 }
        /// How large the window would be that the page is laid out for.
        func page(_ panel: FloatingPanel) -> CGSize { (panel.surface?.content.frame.size).map { CGSize(width: $0.width, height: $0.height + PanelHeader.height) } ?? .zero }

        let icon = controller.iconWindow
        /// Nothing may be drawn outside the round corners, not even the shadow of the glass.
        func isCut(_ window: FloatingPanel, _ corner: CGFloat) -> Bool {
            guard let pane = window.contentView as? Pane else { return window.contentView === window.surface }
            return pane.glass.cornerRadius == corner && pane.layer?.cornerRadius == corner && pane.layer?.masksToBounds == true && pane.glass.frame == pane.bounds
        }
        func first(_ window: FloatingPanel) {
            let box = window.frame, figure = icon.figure, home = window.home
            expect(window.isOpen && window.isTravelling && solidity(window) == 1 && box.size == CGSize(width: 28, height: 28), "a solid square from the first frame", "\(box) \(solidity(window))")
            let x = min(max(figure.midX, home.minX + 14), home.maxX - 14), y = min(max(figure.midY, home.minY + 14), home.maxY - 14)
            expect(home.contains(box) && hypot(box.midX - x, box.midY - y) < 1, "at the figure", "\(box) \(figure) \(home)")
            let radius = window.surface?.layer?.cornerRadius ?? 0
            expect(abs(radius - 28.0 / 3) < 0.01 && isCut(window, radius), "even the little square has round corners", "\(radius)")
            expect(window.surface?.pages.alphaValue == 0 && (window.surface?.layer?.borderColor?.alpha ?? 0) > 0.95, "just the accent line and the glass")
        }

        /// How far every list is scrolled.
        func lists(_ window: FloatingPanel) -> [CGFloat] {
            func all(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(all) }
            return window.contentView.map(all)?.map(\.contentView.bounds.minY) ?? []
        }
        /// How large the page is drawn.
        func drawn(_ surface: Surface) -> CGSize {
            guard let scale = surface.pages.layer?.sublayerTransform else { return .zero }
            return CGSize(width: surface.pages.frame.width * scale.m11, height: surface.pages.frame.height * scale.m22)
        }

        func whole(_ window: FloatingPanel, corner: CGFloat = 16) {
            guard let surface = window.surface else { return expect(false, "it has a surface") }
            let pages = surface.pages
            expect(window.isOpen && window.frame == window.home && !window.isTravelling && solidity(window) == 1 && surface.settled == nil, "solid and at rest", "\(window.frame) \(window.home)")
            expect(pages.frame == pages.bounds && pages.bounds == surface.bounds && pages.alphaValue == 1 && pages.layer.map { CATransform3DIsIdentity($0.transform) && CATransform3DIsIdentity($0.sublayerTransform) } == true, "the scale is gone", "\(pages.frame) \(pages.bounds)")
            expect(surface.layer?.cornerRadius == corner && isCut(window, corner) && surface.layer?.borderColor == Theme.hex(Look.shared.side.ink, 0.13).cgColor, "ordinary corners and hairline", "\(String(describing: surface.layer?.borderColor))")
        }

        func shut(_ window: FloatingPanel) {
            expect(!window.isOpen && window.isVisible && Shell2.passesClicks[ObjectIdentifier(window)] == true, "closed and clicks go through straight away")
            expect(!window.isAccessibilityElement() && window.accessibilityChildren()?.isEmpty == true, "and gone from VoiceOver")
            let page = window.surface?.content.frame, header = window.surface?.header?.frame
            var fixed = true, faded = false
            for i in 1...36 where window.isVisible {
                window.motion.advance(to: Double(i) / 120)
                // The small ones are emptied once they are gone.
                if let surface = window.surface { fixed = fixed && page == surface.content.frame && header == surface.header?.frame }
                if i == 10 { expect(window.surface?.pages.alphaValue == 0, "the words are gone after 80 ms") }
                if window.isVisible && solidity(window) < 1 { faded = true; expect(max(window.frame.width, window.frame.height) < 40, "only the square disappears") }
            }
            expect(fixed && faded && !window.isVisible && !window.isTravelling && Motion.running == 0, "no layout on the way out, gone in 300 ms", "\(fixed) \(faded) \(window.frame) \(Motion.running)")
        }

        // Drive the same display link by hand, even on a sleeping display.
        func opening(_ window: FloatingPanel, in screen: NSScreen, vertical: Bool) {
            first(window)
            let goal = window.home, surface = window.surface
            let header = surface?.header?.frame, content = surface?.content.frame, scrolled = lists(window)
            var frames = [window.frame], full = 0, steady = true, fits = true, scaled = true, still = true
            for i in 1...72 where window.isTravelling {
                window.motion.advance(to: Double(i) / 120)
                let box = window.frame
                frames.append(box)
                steady = steady && header == surface?.header?.frame && content == surface?.content.frame && page(window) == goal.size
                still = still && lists(window) == scrolled
                fits = fits && goal.insetBy(dx: -8, dy: -8).contains(box) && screen.visibleFrame.contains(box) && solidity(window) == 1
                if let surface {
                    let pages = surface.pages, size = drawn(surface)
                    scaled = scaled && abs(size.width - box.width) < 1 && abs(size.height - box.height) < 1
                    if box.height < goal.height / 3 { scaled = scaled && pages.alphaValue == 0 }
                    if box.height > goal.height * 0.75 { scaled = scaled && pages.alphaValue == 1 }
                }
                let w = (box.width - 28) / (goal.width - 28), h = (box.height - 28) / (goal.height - 28)
                if i == 10 { expect((vertical ? h - w : w - h) > 0.15, "the far edge leads", "\(w) \(h)") }
                if min(w, h) < 0.98 { full = i + 1 }
            }
            for key in [\CGRect.minX, \.minY, \.maxX, \.maxY] {
                let points = frames.map { $0[keyPath: key] }
                let changes = zip(points, points.dropFirst()).compactMap { $0 == $1 ? nil : $0 < $1 }
                expect(zip(changes, changes.dropFirst()).count { $0 != $1 } <= 1, "an edge turns back at most once", "\(points)")
            }
            expect(steady && fits && scaled, "one layout, scaled in place, inside the screen", "\(steady) \(fits) \(scaled) \(goal)")
            expect(still && !scrolled.isEmpty, "and lists stay where they are", "\(scrolled) \(lists(window))")
            expect(full <= 42 && !window.isTravelling, "98% by 350 ms, at rest by 600 ms", "\(full) \(frames.count)")
            print("    \(screen.backingScaleFactor)× \(Int(goal.width))×\(Int(goal.height)): 98% in \(full * 1000 / 120) ms, at rest in \((frames.count - 1) * 1000 / 120) ms")
            whole(window)
        }

        controller.showPanel(.ideas)
        guard let panel = controller.panel else { expect(false, "the panel opens"); return finish(controller) }
        first(panel)
        func turn(after time: Double) {
            panel.motion.advance(to: time)
            let box = panel.frame, speeds = panel.edges.map(\.velocity), open = panel.isOpen
            controller.togglePanel()
            expect(Shell2.passesClicks[ObjectIdentifier(panel)] == open && model.isOpen == !open, "clicks and the page follow the change of mind")
            expect(panel.isOpen != open && box == panel.frame && speeds.contains { abs($0) > 100 } && speeds == panel.edges.map(\.velocity), "turns round without a jump or losing speed", "\(box) → \(panel.frame) \(speeds)")
        }
        turn(after: 0.105); turn(after: 0.07)
        await rest()
        whole(panel)
        controller.closePanel()
        shut(panel)
        for screen in NSScreen.screens {
            let area = screen.visibleFrame
            for (x, y) in [(area.minX, area.minY), (area.maxX - 76, area.maxY - 76), (area.minX, area.midY - 38), (area.maxX - 76, area.midY - 38)] {
                let vertical = abs(y - area.midY) > 80
                controller.prefs.panelSize = CGSize(width: 440, height: vertical ? 380 : max(380, (area.height * 0.65).rounded(.up)))
                icon.setFrameOrigin(CGPoint(x: x - IconWindow.margin, y: y - IconWindow.margin))
                controller.showPanel(.ideas)
                opening(panel, in: screen, vertical: vertical)
                controller.closePanel()
                shut(panel)
            }
        }

        // Whoever knows where things are clicks before the window has got there.
        let area = NSScreen.screens[0].visibleFrame
        icon.setFrameOrigin(CGPoint(x: area.minX - IconWindow.margin, y: area.maxY - 76 - IconWindow.margin))
        controller.showPanel(.ideas)
        await rest()
        if let tab = Hands(window: panel).find("Tasks")?.frame {
            let middle = CGPoint(x: tab.midX, y: tab.midY)
            func click(_ type: NSEvent.EventType) {
                let place = panel.convertPoint(fromScreen: middle)
                NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0).map(panel.sendEvent)
            }
            controller.closePanel()
            await rest()
            controller.showPanel(.ideas)
            var time = 0.0
            while panel.isTravelling, !panel.frame.insetBy(dx: 4, dy: 4).contains(middle) { time += 1.0 / 120; panel.motion.advance(to: time) }
            expect(panel.isTravelling && model.tab == .ideas, "(the place of the tab is inside before the window has come to rest)", "\(time) \(panel.frame) \(tab)")
            click(.leftMouseDown)
            whole(panel)
            await pause(60)
            click(.leftMouseUp)
            await eventually("the click finds what is there in the end") { model.tab == .tasks }
        } else { expect(false, "the tab is there") }
        controller.closePanel()
        await rest()
        controller.prefs.panelSize = nil
        controller.placeIcon()
        controller.showPanel(.ideas)
        await rest()
        whole(panel)
        expect(NSScreen.screens[0].visibleFrame.contains(panel.frame), "on the screen")

        // From tab to tab
        func stays(_ why: String) async {
            let before = panel.frame, home = panel.home
            for tab in AppModel.Tab.allCases + [.ideas] {
                model.show(tab)
                expect(!panel.isTravelling && panel.frame == before && panel.home == home, why, "\(tab) \(panel.frame) \(before)")
                await pause(30)
                expect(!panel.isTravelling && panel.frame == before && page(panel) == before.size, "\(why), also a moment later", "\(tab) \(panel.frame) \(before)")
            }
        }
        await stays("the window stays as it is")
        expect(panel.frame.width == Preferences.usualPanel.width, "in the usual size")

        // From size to size, for example on the way to a smaller display
        func beside(_ width: CGFloat, _ height: CGFloat) -> CGRect { Placement.frame(size: CGSize(width: width, height: height), beside: controller.iconWindow.anchor, in: NSScreen.screens[0].visibleFrame) }
        for place in [beside(920, 640), beside(470, 640), beside(440, 380), beside(920, 640), beside(470, 640)] {
            let before = panel.frame.size, wanted = place.size
            panel.travel(to: place)
            if wanted != before {
                expect(panel.isTravelling && page(panel) == wanted, "what is in it is laid out for the final size once", "\(page(panel)) \(wanted)")
                var widths: [CGFloat] = [], edges: [CGFloat] = [], keepsPace = true
                while panel.isTravelling, widths.count < 400 {
                    widths.append(panel.frame.width)
                    edges.append(panel.frame.minX + (panel.surface?.content.frame.minX ?? 0))
                    keepsPace = keepsPace && panel.surface?.header?.frame == CGRect(x: 0, y: 0, width: panel.frame.width, height: PanelHeader.height)
                    await pause(4)
                }
                expect(keepsPace, "the tabs keep pace with the edges")
                expect(edges.allSatisfy { abs($0 - panel.home.minX) < 0.51 }, "and the page keeps still on the screen", "\(edges) \(panel.home)")
                let isGrowing = wanted.width > before.width
                expect(zip(widths, widths.dropFirst()).allSatisfy { isGrowing ? $0 <= $1 + 0.51 : $0 >= $1 - 0.51 }, "it grows and shrinks without shaking", "\(widths)")
                expect(widths.allSatisfy { ($0 * 2).rounded() == $0 * 2 }, "on whole pixels")
                expect(page(panel) == wanted, "and stays laid out")
            }
            await rest()
            expect(panel.frame == place && page(panel) == place.size && panel.surface?.content.frame.minX == 0, "it gets there", "\(panel.frame) \(place)")
        }

        // Changing one's mind halfway
        panel.travel(to: beside(920, 640)); await pause(70)
        let halfway = panel.frame.width
        panel.travel(to: beside(470, 640))
        await pause(12)
        expect(abs(panel.frame.width - halfway) < 160, "it turns round from where it is", "\(halfway) \(panel.frame.width)")
        await rest()
        expect(panel.frame == panel.home && panel.frame.width == controller.panel?.home.width, "and gets there")

        // Somebody drags its edge
        let own = CGRect(x: panel.frame.minX, y: panel.frame.minY, width: panel.frame.width + 40, height: panel.frame.height)
        panel.setFrame(own, display: true)
        expect(page(panel) == own.size && panel.surface?.header?.frame.width == own.width, "what is in it follows a resize by hand")
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: panel)
        expect(controller.prefs.panelSize == own.size, "and that is the size from now on")
        await stays("a size of one's own counts for every tab")
        controller.closePanel(); controller.showPanel(.tasks); await rest()
        expect(panel.frame.size == own.size, "also after closing it")

        // As small as it gets
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.closePanel(); controller.showPanel(.tasks); await rest()
        await stays("small, it stays as it is")
        for tab in [AppModel.Tab.reminders, .tasks, .watch, .tasks, .done, .ideas] {
            model.show(tab)
            await pause(60)
            expect(PanelHeader.fit(model, width: panel.surface?.header?.frame.width ?? 0).end - PanelHeader.room(in: panel.frame.width) - 8 < 0.5, "and its tabs always fit", "\(tab)")
            let hands = Hands(window: panel), names = model.tabs.compactMap { hands.find($0.title)?.frame }
            expect(names.count == model.tabs.count && names.allSatisfy { $0.height <= PanelHeader.height + 0.5 && abs($0.midY - names[0].midY) < 0.5 } && zip(names, names.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 0.5 }, "next to each other on one line", "\(names)")
        }
        controller.prefs.panelSize = nil

        // In a hurry
        var isOpen = true
        for _ in 0..<40 { controller.togglePanel(); isOpen.toggle(); await pause(Int.random(in: 0...50)) }
        await rest()
        expect(controller.panel?.isOpen == isOpen, "opened and closed forty times, it is what it should be", "\(isOpen)")
        if !isOpen { controller.showPanel(); await rest() }
        whole(panel)
        controller.closePanel()
        shut(panel)

        let before = footprint
        for _ in 0..<100 {
            autoreleasepool {
                controller.showPanel(.ideas)
                panel.motion.advance(to: 0.12); panel.motion.finish()
                controller.closePanel()
                panel.motion.advance(to: 0.08); panel.motion.finish()
            }
            await pause(8)
        }
        await pause(400)
        malloc_zone_pressure_relief(nil, 0)
        let after = footprint
        print(String(format: "    100 openings and closings, %.1f → %.1f MiB", before, after))
        expect(after - before < 30 && Motion.running == 0, "a hundred times leaves nothing running and no growth in memory")
        controller.showPanel()
        controller.closePanel()

        // Pointing at the icon gets it ready
        controller.releasePanel()
        expect(!panel.isVisible && Motion.running == 0, "letting go of the panel ends the movement")
        controller.preparePanel()
        expect(controller.panel != nil && controller.panel?.isOpen == false, "the panel is ready before the click")
        controller.showPanel(.tasks)
        await rest()
        expect(controller.panel.map { $0.isOpen && $0.frame == $0.home && $0.frame.width == Preferences.usualPanel.width } == true, "and right even if something else is asked for")
        controller.closePanel()

        // Getting ready is not looking
        controller.releasePanel()
        model.show(.watch); model.watchPage = .alerts
        _ = try await Self.alert(controller, "Something happened")
        let unseen = controller.store.alerts.count { !$0.seen }
        controller.preparePanel()
        await pause(400)
        expect(unseen > 0 && controller.store.alerts.count(where: { !$0.seen }) == unseen, "an alert nobody has looked at stays new")
        controller.showPanel()
        await eventually("until the panel is open") { !controller.store.alerts.contains { !$0.seen } }
        controller.closePanel()
        _ = try await Self.alert(controller, "Something else happened")
        await pause(400)
        expect(controller.store.alerts.contains { !$0.seen }, "and one that comes right after closing it is new as well")

        // A balloon still makes way at once.
        controller.say(SpeechNote(title: "Just a moment"))
        expect(controller.bubble?.isVisible == true && controller.bubble?.isTravelling == false, "the balloon pops up on its own")

        // Quick capture
        controller.showCapture()
        expect(controller.bubble?.isVisible == false, "the balloon makes way as before")
        controller.notes.forEach(controller.dismiss)
        guard let capture = controller.capture else { expect(false, "capture opens"); return finish(controller) }
        first(capture)
        capture.motion.advance(to: 0.14)
        controller.toggleCapture()
        capture.motion.advance(to: 0.045)
        let opacity = capture.surface?.pages.alphaValue, partway = capture.frame
        controller.toggleCapture()
        expect(capture.surface?.pages.alphaValue == opacity && capture.frame == partway, "the field comes back from where it was")
        expect(await Hands(window: capture).ready(with: ""), "and can take typing again")
        await rest()
        whole(capture)
        let bottom = capture.frame.minY, height = capture.frame.height
        model.captureKind = .task; model.captureDraft = "Fix it !high #work\nby friday"
        await eventually("capture grows with what is typed") { capture.home.height > height + 5 }
        await rest()
        expect(capture.frame == capture.home && abs(capture.frame.minY - bottom) < 1, "upwards", "\(capture.frame) \(bottom)")
        model.captureDraft = ""
        controller.toggleCapture()

        shut(capture)

        // Without ever turning on the microphone.
        controller.voice.state = .recording(since: .now)
        controller.unhide()
        if let pill = controller.pill {
            first(pill)
            await rest()
            whole(pill, corner: 12)
            controller.voice.state = .idle
            controller.unhide()
            shut(pill)
        } else { expect(false, "the recorder opens") }

        // Nobody can see it: a display that is asleep, or a view that is nowhere
        let nowhere = Motion()
        var steps = 0, isDone = false, spring = Sprung(0)
        spring.aim(at: 100, now: 0)
        nowhere.run(on: NSView()) { _, time in steps += 1; spring.advance(to: time); return !spring.isAtRest() } finished: { isDone = true }
        await eventually("without a screen, things go straight to their place", seconds: 2) { isDone }
        expect(steps < 5 && abs(spring.value - 100) < 0.01 && !nowhere.isRunning, "at once", "\(steps) \(spring.value)")

        controller.setUp()
        if let setup = controller.welcome {
            first(setup)
            setup.motion.finish()
            whole(setup)
            setup.onCancel()
            shut(setup)
        } else { expect(false, "setup opens") }

        // Reduce Motion
        Motion.reducedForTests = true
        controller.showPanel(.ideas)
        expect(controller.panel.map { $0.frame == $0.home && !$0.isTravelling } == true && solidity(controller.panel) == 1, "with Reduce Motion the panel is simply there")
        controller.panel?.travel(to: beside(920, 640))
        expect(controller.panel.map { $0.frame == beside(920, 640) && !$0.isTravelling } == true, "and changes its size in one step")
        controller.closePanel()
        expect(controller.panel?.isVisible == false && Motion.running == 0, "and is gone in one step")
        finish(controller)
        expect(Motion.running == 0, "nothing is left running")
    }

    /// Something a watch noticed, saved and ready to be announced.
    static func alert(_ controller: Controller, _ title: String, body: String = "It was 5 and is 12 now", level: Alert.Level = .info) async throws -> Alert {
        let store = controller.store
        let id = store.watches.first?.id ?? store.addWatch(name: "Number", source: .hook(key: "number"), rule: .everything) ?? 0
        guard let alert = store.record(id, state: WatchState(), draft: AlertDraft(title: title, body: body, details: [Detail("Before", "five"), Detail("Limit", "eleven")], level: level)) else { throw CheckProblem("No alert") }
        return alert
    }

    /// A dialog can be thrown away, and nothing of it stays behind.
    static func flicking() async throws {
        let controller = try await makeController(demo: false)
        (controller.prefs.wrapsUp, controller.prefs.usesBubble) = (false, true)
        controller.start()
        await pause(150)
        var flying: Int { NSApp.windows.count { $0 is Parting && $0.isVisible } }
        await eventually("any earlier dialog has finished fading") { flying == 0 }
        /// Takes hold of the dialog and moves it this far within this time.
        func pull(_ way: CGVector, seconds: Double) {
            guard let note = controller.notes.first else { return expect(false, "(there is something to pull)") }
            let start = CGPoint(x: 700, y: 500), now = ProcessInfo.processInfo.systemUptime
            for i in 0...8 { controller.bubbleDragged(note, isOver: false, hand: CGPoint(x: start.x + way.dx * CGFloat(i) / 8, y: start.y + way.dy * CGFloat(i) / 8), at: now + seconds * Double(i) / 8) }
            controller.bubbleDragged(note, isOver: true, hand: CGPoint(x: start.x + way.dx, y: start.y + way.dy), at: now + seconds)
        }

        controller.announce([try await alert(controller, "First", level: .warning), try await alert(controller, "Second", level: .warning)])
        guard let bubble = controller.bubble else { expect(false, "an alert is said"); return finish(controller) }
        await pause(600)
        let home = bubble.frame
        pull(CGVector(dx: -40, dy: 12), seconds: 0.6)
        expect(controller.notes.count == 2 && bubble.isVisible, "a little tug is not a throw")
        let placed = bubble.frame
        expect(placed != home && controller.prefs.bubbleOffset != nil, "the dialog stays where it was put")
        pull(CGVector(dx: -110, dy: 40), seconds: 0.09)
        expect(controller.notes.map(\.title) == ["Second"], "a flick throws it away", "\(controller.notes.map(\.title))")
        expect(bubble.isVisible && flying == 1, "the next one is there while the last one is still flying off", "\(flying)")
        expect(bubble.frame.origin == placed.origin, "the next message keeps its spot")
        await eventually("the flick fades away") { flying == 0 }
        pull(CGVector(dx: -300, dy: 0), seconds: 1.5)
        expect(controller.notes.count == 1 && bubble.isVisible, "even a long drag keeps the message")
        controller.resetBubblePosition()
        expect(controller.prefs.bubbleOffset == nil && bubble.frame == home, "reset restores automatic placement")
        controller.notes.first.map(controller.dismiss)
        await eventually("and nothing is left on the screen", seconds: 4) { flying == 0 }

        // Closed with its cross it dissolves, and with Reduce Motion it is simply gone
        controller.announce([try await alert(controller, "Third", level: .warning), try await alert(controller, "And third", level: .warning)])
        await pause(500)
        controller.notes.first.map(controller.dismiss)
        expect(bubble.isVisible && flying == 1, "the last one fades away behind the next one")
        await eventually("in no time") { flying == 0 }
        Motion.reducedForTests = true
        controller.notes.first.map(controller.dismiss)
        expect(!bubble.isVisible && flying == 0, "with Reduce Motion it is simply gone")
        Motion.reducedForTests = nil
        // Moving the icon in the middle of it takes nothing away
        controller.announce([try await alert(controller, "Fourth", level: .warning)])
        await pause(300)
        controller.iconWindow.icon.press(at: .zero); controller.iconWindow.icon.drag(to: CGPoint(x: -60, y: 30), at: 1)
        expect(!bubble.isVisible && controller.notes.count == 1 && flying == 0, "while he is carried, it only waits")
        controller.iconWindow.icon.release(clicks: 1)
        await eventually("(it is back)") { bubble.isVisible }

        Motion.reducedForTests = false
        defer { Motion.reducedForTests = nil }
        controller.prefs.motion = .never
        await eventually("(he is told not to move)") { !controller.iconWindow.icon.mayHop }
        controller.notes.forEach(controller.dismiss)
        expect(!bubble.isVisible && flying == 0, "with Movement set to Never nothing flies about")
        finish(controller)
        await eventually("(all gone)") { flying == 0 }
    }

    static func talking() async throws {
        try await readingMessages()
        try await oneClickPerMessage()
        try await longReminderTitles()
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory))
        expect(Preferences(store: try Store(home: home)).usesBubble, "Verso says things itself unless told otherwise")
        let controller = try await makeController(demo: false, at: home)
        let notifier = controller.notifier as! FakeNotifier, window = controller.iconWindow, model = controller.model, store = controller.store
        controller.prefs.wrapsUp = false
        controller.start()
        await pause(200)
        func rest() async { await eventually("(all is still)") { Motion.running == 0 } }

        controller.announce([try await alert(controller, "The number changed", level: .warning)])
        guard let bubble = controller.bubble else { expect(false, "an alert opens a speech bubble"); return finish(controller) }
        expect(bubble.isVisible && notifier.posted.isEmpty && notifier.asked == 0, "an alert is said, and macOS is left out of it")
        expect(bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room).minY > window.figure.maxY, "over its head", "\(bubble.frame) \(window.figure)")
        expect(window.icon.isTalking, "it moves as if it were talking")
        let hands = Hands(window: bubble)
        expect(await hands.sees("The number changed"), "the bubble says what happened")
        expect(await hands.sees("It was 5 and is 12 now"), "and the rest of it")
        expect(hands.things().contains { $0.value.contains("Limit") && $0.value.contains("eleven") }, "with the details")
        expect(window.talkingUntil.timeIntervalSinceNow < 2.5, "it does not go on forever")
        await pause(2600)
        expect(bubble.isVisible && controller.notes.count == 1, "the bubble stays until it is answered")

        // Dragged along
        let start = CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY)
        window.icon.press(at: start, time: now)
        for i in 1...12 { window.icon.drag(to: CGPoint(x: start.x - Double(i) * 20, y: start.y + Double(i) * 12), at: now); await pause(8) }
        expect(!bubble.isVisible, "it holds its tongue while it is being moved")
        await pause(120); window.icon.release(clicks: 1, at: now)
        await eventually("then the bubble is back") { bubble.isVisible }
        expect(window.talkingUntil < .now, "without saying it all again")
        let box = bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room)
        expect(box.minX <= window.figure.midX && box.maxX >= window.figure.midX && box.minY > window.figure.maxY, "over its head again")

        // Sent home with something to say
        controller.placeIcon()
        window.setFrameOrigin(CGPoint(x: window.frame.minX - 500, y: window.frame.minY + 200))
        controller.placeIcon(slides: true)
        expect(!bubble.isVisible, "it does not talk while it flies")
        await eventually("but as soon as it has landed") { bubble.isVisible && !window.icon.isHeld }

        // Two more
        controller.announce([try await alert(controller, "Second"), try await alert(controller, "Third")])
        expect(controller.notes.count == 3 && model.notesWaiting == 2 && controller.notes[0].title == "The number changed", "others wait their turn", "\(controller.notes.map(\.title))")
        expect(await hands.sees("Clear all 3"), "and the bubble says how many")
        await hands.click("Dismiss")
        await eventually("the next one is said") { controller.notes.count == 2 && window.icon.isTalking && window.talkingUntil > .now }
        expect(await hands.sees("Second"), "in the same bubble")
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
        await hands.click("Details")
        await eventually("Details opens the watchlist") { controller.panel?.isOpen == true && model.tab == .watch }
        expect(!bubble.isVisible && controller.notes.map(\.title) == ["Third"], "what was waiting does not cover it", "\(controller.notes.map(\.title))")

        // With the panel open
        model.show(.ideas)
        await rest()
        controller.announce([try await alert(controller, "While you are busy")])
        expect(bubble.isVisible, "something new is said even while the panel is open")
        expect(await hands.sees("While you are busy"), "and it is the new one that shows")
        if let panel = controller.panel {
            let box = bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room)
            expect(!box.intersects(panel.home) || panel.home.minY < 200, "next to the panel, if there is any room", "\(box) \(panel.home)")
        }
        model.show(.watch); model.watchPage = .alerts
        await rest()
        let before = controller.notes.count
        controller.announce([try await alert(controller, "On this very page")])
        expect(controller.notes.count == before + 1, "also when its own page is open, where it may be far up out of sight")
        controller.closePanel()
        expect(bubble.isVisible, "the rest comes back once the panel closes")
        controller.notes.forEach(controller.dismiss)
        expect(!bubble.isVisible, "and then all is said")

        // In the middle of something else
        controller.showCapture()
        controller.announce([try await alert(controller, "During capture")])
        expect(!bubble.isVisible, "nothing covers quick capture")
        controller.toggleCapture()
        expect(bubble.isVisible, "it is said right after")
        controller.notes.forEach(controller.dismiss)
        window.orderOut(nil)
        controller.announce([try await alert(controller, "While hidden")])
        expect(!bubble.isVisible, "while it is hidden it says nothing")
        controller.unhide()
        expect(bubble.isVisible, "and afterwards it does")
        controller.notes.forEach(controller.dismiss)

        // A passing remark
        await pause(2500)
        controller.say(SpeechNote(title: "Saved", lasts: 0.4))
        expect(bubble.isVisible, "(it says so)")
        await eventually("a passing remark goes away by itself", seconds: 3) { !bubble.isVisible && controller.notes.isEmpty }
        await pause(800)
        expect(bubble.balloon.content == nil, "and leaves nothing behind")

        // Reduce Motion, or no movement at all
        Motion.reducedForTests = true
        controller.say(SpeechNote(title: "Quietly", lasts: 5))
        expect(bubble.isVisible && window.talkingUntil < .now, "with Reduce Motion there are only words")
        controller.notes.forEach(controller.dismiss)
        Motion.reducedForTests = nil
        controller.prefs.motion = .never
        await eventually("(it is told not to move)") { !window.icon.mayHop }
        controller.say(SpeechNote(title: "Still", lasts: 5))
        expect(bubble.isVisible && window.talkingUntil < .now, "and the same when the icon is told never to move")
        controller.notes.forEach(controller.dismiss)
        controller.prefs.motion = .always

        // Everything at once
        store.markAlertsSeen()
        let ring = Date.now.addingTimeInterval(-60), reminder = store.addReminder(title: "Call back", due: Due(ring, hasTime: true, calendar: store.calendar)) ?? 0
        controller.lookAtClock(now: ring.addingTimeInterval(-120)); controller.lookAtClock()
        controller.announce([try await alert(controller, "One", level: .warning), try await alert(controller, "Two", level: .warning)])
        expect(controller.notes.map(\.title) == ["Call back", "One", "Two"] && model.waiting == 3, "(three are waiting)", "\(controller.notes.map(\.title)), \(model.waiting)")
        expect(await hands.sees("Clear all 3"), "a stack can be cleared")
        if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { await pause(2500); Shell2.shoot(bubble, "\(folder)/clear-all.png") }
        await hands.click("Clear all 3")
        await eventually("one click puts all of it away") { controller.notes.isEmpty && !bubble.isVisible }
        expect(store.alerts.allSatisfy(\.seen) && store.reminders.contains { $0.id == reminder } && model.waiting == 1, "the alerts are seen, and the reminder is still to be done", "\(model.waiting)")
        controller.announce([try await alert(controller, "On its own")])
        expect(bubble.isVisible && hands.find("Clear all") == nil, "a single one has its cross and no more")
        controller.notes.forEach(controller.dismiss)
        store.delete(.reminder(reminder))

        // Missed while it was not running
        let due = Date.now.addingTimeInterval(-600)
        store.addReminder(title: "Missed", due: Due(due, hasTime: true, calendar: store.calendar))
        controller.stop()
        controller.prefs.announcedUntil = due.addingTimeInterval(-600)
        controller.iconWindow.orderOut(nil); bubble.orderOut(nil)
        let later = try await makeController(demo: false, at: home)
        later.start()
        later.lookAtClock()
        expect(later.notes.map(\.title) == ["Missed"] && later.bubble?.isVisible == true, "what came due while it was not running is said at the start", "\(later.notes.map(\.title))")
        later.notes.forEach(later.dismiss)
        later.stop()
        later.iconWindow.orderOut(nil); later.bubble?.orderOut(nil)
        let last = try await makeController(demo: false, at: home)
        last.start()
        last.lookAtClock()
        expect(last.notes.isEmpty, "once", "\(last.notes.map(\.title))")
        // Without macOS notifications in the way, nothing ever has to be allowed.
        expect(notifier.asked == 0 && notifier.planned.isEmpty && notifier.posted.isEmpty && notifier.summaries.isEmpty, "macOS was never asked for anything")
        finish(last)
        expect(Motion.running == 0, "nothing is left running")
    }

    private static func oneClickPerMessage() async throws {
        let controller = try await makeController(demo: false), store = controller.store
        (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
        controller.start(); await pause(200)
        /// The second press comes a sixth of a second after the first, at the same spot on the screen.
        func doubleClick(_ title: String) async {
            guard let bubble = controller.bubble, let button = await Hands(window: bubble).waitFor(title, role: "AXButton") else { return expect(false, "(there is a button “\(title)”)") }
            let spot = CGPoint(x: button.frame.midX, y: button.frame.midY)
            for _ in 0..<2 {
                let hands = Hands(window: bubble), place = hands.window.convertPoint(fromScreen: spot)
                hands.mouse(.leftMouseDown, place); await pause(50); hands.mouse(.leftMouseUp, place); await pause(110)
            }
            await pause(500)
        }
        let due = Date.now.addingTimeInterval(-60)
        for title in ["Take the pill", "Lock the back door"] { store.addReminder(title: title, due: Due(due, hasTime: true, calendar: store.calendar)) }
        controller.lookAtClock(now: due.addingTimeInterval(-120)); controller.lookAtClock()
        await pause(2800)
        expect(controller.notes.map(\.title) == ["Take the pill", "Lock the back door"], "(both are waiting)", "\(controller.notes.map(\.title))")
        await doubleClick("Done")
        expect(store.reminders.map(\.title) == ["Lock the back door"], "a double click on Done ticks off one reminder, and not one that nobody has read", "left: \(store.reminders.map(\.title)), done: \(store.history().map(\.title))")
        controller.notes.forEach(controller.dismiss); await pause(1500)

        let id = store.addWatch(name: "Notes", source: .hook(key: "notes"), rule: .everything) ?? 0
        guard let alert = store.record(id, state: WatchState(), draft: AlertDraft(title: "Notes are ready: Planning", body: "What it was about", todos: [Todo("Send the plan", whose: .mine)])) else { return finish(controller) }
        // Once, to be sure that the button does what it says
        controller.announce([alert]); await pause(2800)
        if let bubble = controller.bubble { await Hands(window: bubble).click("Add my to-do", role: "AXButton") }
        expect(store.issues.map(\.title) == ["Send the plan"], "(a single click puts it on the board)", "\(store.issues.map(\.title))")
        controller.notes.first?.choices.first { $0.title == "Undo" }?.action(); controller.notes.forEach(controller.dismiss); await pause(1500)
        expect(store.issues.isEmpty, "(and Undo takes it off)")
        controller.announce(store.alerts.filter { $0.id == alert.id }); await pause(2800)
        await doubleClick("Add my to-do")
        expect(store.issues.contains { $0.title == "Send the plan" }, "a double click on “Add my to-do” leaves it on the board", "board: \(store.issues.map(\.title)), said: \(controller.notes.map(\.title))")
        finish(controller)
    }

    private static func longReminderTitles() async throws {
        let controller = try await makeController(demo: false), store = controller.store, screen = NSScreen.screens[0].visibleFrame
        (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
        controller.start(); await pause(200)
        for letters in [300, 900, 1800] {
            let due = Date.now.addingTimeInterval(-60), words = String(String(repeating: "and then ask the landlord about the heating ", count: 60).prefix(letters))
            store.reminders.forEach { store.delete(.reminder($0.id)) }
            store.addReminder(title: words, due: Due(due, hasTime: true, calendar: store.calendar))
            controller.lookAtClock(now: due.addingTimeInterval(-120)); controller.lookAtClock(); await pause(600)
            guard let bubble = controller.bubble, bubble.isVisible, let content = bubble.balloon.content else { expect(false, "(it is said)"); continue }
            let box = bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room), hands = Hands(window: bubble)
            let done = hands.find("Done", role: "AXButton")?.frame, cross = hands.find("Dismiss", role: "AXButton")?.frame
            print("    \(letters) letters: needs \(Int(content.fittingSize.height)) points, the balloon has \(Int(box.height)), the screen \(Int(screen.height))")
            expect(done.map(box.insetBy(dx: -1, dy: -1).contains) == true && cross.map(box.insetBy(dx: -1, dy: -1).contains) == true, "\(letters) letters: its buttons are inside the balloon", "balloon \(box), Done \(String(describing: done)), cross \(String(describing: cross))")
            controller.notes.forEach(controller.dismiss)
        }
        finish(controller)
    }

    private static func goodNewsOnReturn() async throws {
        let controller = try await makeController(demo: false)
        (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
        var flying: Int { NSApp.windows.count { $0 is Parting && $0.isVisible } }
        var idle = 400.0
        controller.idleTime = { idle }; controller.patience = .milliseconds(200)
        Motion.reducedForTests = false
        defer { Motion.reducedForTests = nil }
        controller.start(); await pause(200)
        let good = try await alert(controller, "Passed", level: .good)
        controller.say(SpeechNote(title: good.title, lasts: 1.2, alerts: [good.id]))
        await pause(3500)
        expect(controller.notes.count == 1 && controller.bubble?.isVisible == true && flying == 0, "(it waits)", "\(controller.notes.count) \(flying)")
        idle = 0
        var dissolves = 0
        for _ in 0..<90 { if controller.notes.count == 1 { dissolves = max(dissolves, flying) }; await pause(10) }
        expect(dissolves == 0, "a note that stays on the screen doesn’t fall apart when somebody comes back", "\(dissolves) at once, while the note is still up")
        await eventually("(and goes)") { controller.notes.isEmpty }
        await pause(2500)
        expect(!NSApp.windows.contains { $0 is Parting }, "nothing is left of it", "\(NSApp.windows.count { $0 is Parting })")
        finish(controller)
    }

    private static func readingMessages() async throws {
        let controller = try await makeController(demo: false), icon = controller.iconWindow.icon
        defer { finish(controller) }
        controller.prefs.wrapsUp = false
        var words: [String] = [], pressed = 0
        controller.announceToVoiceOver = { words.append($0) }
        controller.start()
        controller.showCapture()
        controller.say(SpeechNote(title: "Ready", text: "Read this", choices: [.init(title: "Accept") { pressed += 1 }]))
        expect(words.isEmpty && icon.makeMenu().item(withTitle: "Message") == nil, "a covered message is neither read nor offered")
        controller.toggleCapture()
        controller.unhide()
        expect(words == ["Ready\nRead this"], "the new message is announced just once")
        guard let menu = icon.makeMenu().item(withTitle: "Message")?.submenu,
              let index = menu.items.firstIndex(where: { $0.title == "Accept" }) else { return expect(false, "the message has its choices in the menu") }
        menu.performActionForItem(at: index)
        expect(pressed == 1 && controller.notes.isEmpty, "an answer from the keyboard closes the bubble")
        controller.lockChanged(true)
        controller.say(SpeechNote(title: "While locked"))
        expect(words.count == 1 && icon.makeMenu().item(withTitle: "Message") == nil, "nothing is read out on the lock screen")
        controller.lockChanged(false); controller.welcomeBack()
        expect(words.last == "While locked", "the waiting note is announced after unlocking")
    }

}

/// What is said must arrive, whatever happens in between.
extension Drive {
    static func lasting() async throws {
        try await lastingWarnings()
        try await missedReminders()
        try await interruptedRing()
        try await unansweredAlert()
        try await goodNewsOnReturn()
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory))
        func open() async throws -> Controller {
            let controller = try await makeController(demo: false, at: home)
            controller.prefs.wrapsUp = false
            controller.start()
            // A real crash would end this backup before the next copy opened the same folder.
            await controller.backup?.value
            await pause(120)
            return controller
        }
        /// As if it had crashed: nothing is told that the end is near.
        func crash(_ controller: Controller) { controller.engine.stop(); controller.bubble?.orderOut(nil); controller.iconWindow.orderOut(nil) }

        // Unanswered when the app ended
        var controller = try await open()
        let calendar = controller.store.calendar
        controller.announce([try await alert(controller, "First"), try await alert(controller, "Second")])
        let due = Date.now.addingTimeInterval(-60)
        controller.store.addReminder(title: "Call back", due: Due(due, hasTime: true, calendar: calendar))
        controller.lookAtClock(now: due.addingTimeInterval(-120)); controller.lookAtClock()
        expect(controller.notes.map(\.title) == ["Call back", "First", "Second"], "(three things are waiting)", "\(controller.notes.map(\.title))")
        controller.dismiss(controller.notes[1])
        crash(controller)
        controller = try await open()
        expect(controller.notes.map(\.title) == ["Call back", "Second"], "what was not answered is back after a crash", "\(controller.notes.map(\.title))")
        controller.lookAtClock()
        expect(controller.notes.count == 2, "and is not said twice", "\(controller.notes.map(\.title))")
        controller.stop(); crash(controller)
        controller = try await open()
        expect(controller.notes.map(\.title) == ["Call back", "Second"], "the same after quitting")
        if let reminder = controller.store.reminders.first { controller.store.completeReminder(reminder.id) }
        controller.store.markAlertsSeen()
        crash(controller)
        controller = try await open()
        expect(controller.notes.isEmpty, "what was dealt with stays away", "\(controller.notes.map(\.title))")
        for i in 1...5 { controller.announce([try await alert(controller, "Number \(i)")]) }
        crash(controller)
        controller = try await open()
        expect(controller.notes.count == 1 && controller.notes[0].title == "5 things happened", "a long list is summed up", "\(controller.notes.map(\.title))")
        crash(controller)
        controller = try await open()
        expect(controller.notes.count == 1, "which lasts as well")
        controller.notes.forEach(controller.dismiss)
        controller.store.markAlertsSeen()

        // Due in the moment before its timer, while something else changes
        let store = controller.store
        let soon = Date.now.addingTimeInterval(1.2)
        store.addReminder(title: "Right now", due: nil)
        if let id = store.reminders.first(where: { $0.title == "Right now" })?.id { store.snooze(id, until: soon) }
        while Date.now < soon.addingTimeInterval(0.03) { try? await Task.sleep(for: .milliseconds(4)) }
        store.addReminder(title: "Something else", due: Due(Date.now.addingTimeInterval(86400), hasTime: true, calendar: calendar))
        await eventually("a reminder is not skipped when another one is saved in that very moment", seconds: 3) { controller.notes.contains { $0.title == "Right now" } }

        // A button that could not do what it says
        if let note = controller.notes.first(where: { $0.title == "Right now" }), let bubble = controller.bubble {
            let hands = Hands(window: bubble)
            try store.db.execute("CREATE TRIGGER broken BEFORE UPDATE ON reminders BEGIN SELECT RAISE(ABORT, 'disk full'); END")
            try store.db.execute("CREATE TRIGGER broken2 BEFORE DELETE ON reminders BEGIN SELECT RAISE(ABORT, 'disk full'); END")
            await hands.click("Done", role: "AXButton")
            await pause(200)
            expect(controller.notes.contains(note) && store.reminders.contains { $0.title == "Right now" }, "a reminder that could not be ticked off keeps its bubble", "\(controller.notes.map(\.title))")
            try store.db.execute("DROP TRIGGER broken"); try store.db.execute("DROP TRIGGER broken2")
            store.problem = nil
            controller.notes.filter { $0 != note }.forEach(controller.dismiss)
            try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            await hands.click("Done", role: "AXButton")
            await eventually("and goes once it could") { !controller.notes.contains(note) && !store.reminders.contains { $0.title == "Right now" } }
        } else { expect(false, "it is in the bubble") }
        controller.notes.forEach(controller.dismiss)

        // Good news
        var idle = 0.0
        controller.idleTime = { idle }
        controller.patience = .milliseconds(200)
        let good = try await alert(controller, "Pipeline passed", body: "Fix the timer", level: .good)
        controller.announce([good, try await alert(controller, "Another one", body: "", level: .good)])
        expect(controller.notes.count == 2 && controller.notes.allSatisfy { $0.lasts == 8 }, "good news leaves by itself, one after the other", "\(controller.notes.map(\.title))")
        controller.say(SpeechNote(title: "Saved", lasts: 0.2))
        expect(controller.notes.map(\.title) == ["Saved", "Pipeline passed", "Another one"], "and is not pushed out by a passing remark")
        await eventually("(which passes)") { controller.notes.count == 2 }
        // The same with less patience.
        controller.notes.forEach(controller.dismiss)
        store.markAlertsSeen()
        let quick = try await alert(controller, "Quick one", level: .good)
        idle = 400
        controller.say(SpeechNote(title: quick.title, lasts: 0.3, alerts: [quick.id]))
        await pause(1500)
        expect(controller.notes.count == 1 && controller.bubble?.isVisible == true && store.alerts.contains { $0.id == quick.id && !$0.seen }, "with nobody at the Mac it stays")
        idle = 0
        await eventually("until somebody has been back for a moment", seconds: 4) { controller.notes.isEmpty }
        expect(store.alerts.contains { $0.id == quick.id && $0.seen }, "and then it has been heard")

        // Several at once, all of them good
        controller.announce([try await alert(controller, "One", level: .good), try await alert(controller, "Two", level: .good), try await alert(controller, "Three", level: .good), try await alert(controller, "Four", level: .good)])
        expect(controller.notes.count == 1 && controller.notes[0].lasts == 8, "four good ones are summed up and leave by themselves too")
        controller.notes.forEach(controller.dismiss); store.markAlertsSeen()

        // The form never lets a token go to another server.
        var draft = WatchDraft(kind: .gitlab)
        draft.use(token: "glpat-one", for: "https://gitlab.com")
        func address(_ text: String) { draft.target = text; draft.addressChanged() }
        address("https://gitlab.com/group")
        expect(draft.token == "glpat-one", "another page on the same server is fine")
        draft.target = "https://gitlab.com.example.org"
        expect(draft.headers.isEmpty, "a longer name is somebody else, even before the form has noticed")
        draft.addressChanged()
        expect(draft.token.isEmpty && draft.missing == "Enter a token for this server" && draft.whereItWent?.contains("belongs to gitlab.com,") == true, "and it says where the token went", draft.whereItWent ?? "nothing")
        address("https://gitlab.com")
        expect(draft.token == "glpat-one" && draft.whereItWent == nil, "with the old address it is back")
        address("https://git.example.net"); draft.token = "glpat-typed"; address("https://git.example.org")
        expect(draft.token == "glpat-typed" && draft.missing == nil, "what is typed in by hand is up to the user")
        address("https://gitlab.com")
        expect(draft.token == "glpat-one", "but every server gets its own")
        draft.target = "http://gitlab.com"
        expect(draft.headers.isEmpty && draft.missing == "The address has to start with https", "and it never travels in the open")
        draft = WatchDraft(Watch(id: 5, name: "x", source: .gitlab(server: "https://gitlab.com"), rule: .everything, headerVersion: 1), headers: ["PRIVATE-TOKEN": "glpat-saved"])
        address("https://gitlab.org")
        expect(draft.token.isEmpty, "nor does a saved one follow a new address")
        // The same for every other kind, whose headers are shown as they are
        let saved = ["Authorization": "Bearer saved", "X-Team": "7"]
        draft = WatchDraft(Watch(id: 6, name: "x", source: .json(url: "https://api.example.com/v1", path: "v"), rule: .changes, headerVersion: 1), headers: saved)
        address("https://api.example.com/v2")
        expect(draft.headers == saved && draft.whereItWent == nil, "headers stay for another page of the same server")
        address("https://api.example.co")
        expect(draft.headerText.isEmpty && draft.headers.isEmpty && draft.whereItWent != nil, "and never go to another server")
        draft.headerText = "Authorization: Bearer typed"
        expect(draft.headers == ["Authorization": "Bearer typed"] && draft.whereItWent == nil, "which gets what is typed for it")
        address("https://api.example.com/v1")
        expect(draft.headers == saved, "a slip of the finger costs nothing")
        draft = WatchDraft(Watch(id: 6, name: "x", source: .json(url: "https://api.example.com/v1", path: "v"), rule: .changes, headerVersion: 1), headers: [:])
        expect(draft.whereItWent?.contains("missing from your Keychain") == true, "headers that got lost are asked for again")
        draft = WatchDraft(kind: .page)
        (draft.target, draft.headerText) = ("https://a.example", "X: 1"); address("https://b.example")
        expect(draft.headers == ["X": "1"], "while a new watch is filled in, nothing belongs to anybody yet")

        // GitLab, with a sign-in from elsewhere. Nobody answers at that address.
        let server = "http://127.0.0.1:9"
        await controller.connectGitLab([.init(server: server, token: "glpat-one")])
        func watch() -> Watch? { store.watches.first { if case .gitlab = $0.source { true } else { false } } }
        expect(watch().map { $0.source == .gitlab(server: server) && !$0.paused && $0.every == 120 } == true, "GitLab is on the watchlist")
        expect(controller.engine.secrets.headers(for: watch()?.id ?? 0, at: server) == ["PRIVATE-TOKEN": "glpat-one"], "with its token in the Keychain")
        let written = try String(decoding: Data(contentsOf: home.database), as: UTF8.self) + ((try? String(decoding: Data(contentsOf: URL(filePath: home.database.path + "-wal")), as: UTF8.self)) ?? "")
        expect(!written.contains("glpat-one"), "and nowhere else")
        expect(controller.notes.contains { $0.title == "GitLab is connected" }, "it says so")
        await controller.connectGitLab([.init(server: server, token: "glpat-two")])
        expect(store.watches.count { if case .gitlab = $0.source { true } else { false } } == 1 && controller.engine.secrets.headers(for: watch()?.id ?? 0, at: server) == ["PRIVATE-TOKEN": "glpat-two"], "connecting again only brings the new token")
        expect(watch()?.headerVersion == 2, "and it counts as a new one", "\(watch()?.headerVersion ?? -1)")
        await eventually("an unreachable server is noted on the list") { watch()?.state.problem != nil }
        expect(!store.alerts.contains { $0.title.contains("GitLab") }, "and nothing is made of it")
        await controller.connectGitLab([])
        expect(controller.notes.contains { $0.title.contains("can’t find your GitLab sign-in") }, "without a sign-in it says what to do")
        finish(controller)
        expect(Motion.running == 0, "nothing is left running")
    }

    private static func unansweredAlert() async throws {
        let line = PretendPhone(), controller = try await makeController(demo: false, secrets: PhoneSecrets(), pushover: line), store = controller.store
        (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
        controller.start(); await pause(200)
        (controller.phone.user, controller.phone.token) = codes
        controller.phone.connect()
        await eventually("the phone is connected") { controller.phone.isOn && !controller.phone.isBusy }
        let backup = store.addWatch(name: "Backup", source: .hook(key: "backup"), rule: .everything) ?? 0, log = store.addWatch(name: "Log", source: .hook(key: "log"), rule: .everything) ?? 0
        guard let alert = store.record(backup, state: WatchState(), draft: AlertDraft(title: "The backup failed", body: "", level: .warning), now: .now.addingTimeInterval(-3600)) else { return finish(controller) }
        controller.announce([alert]); await pause(300)
        expect(controller.notes.count == 1, "(it waits for an answer)")
        for i in 0..<205 { var quiet = AlertDraft(title: "Line \(i)", body: ""); quiet.silent = true; store.record(log, state: WatchState(), draft: quiet) }
        await pause(500)
        expect(controller.notes.map(\.title) == ["The backup failed"], "what nobody has answered stays, however much is listed quietly after it", "\(controller.notes.map(\.title)), alerts in the list: \(store.alerts.count), in the database: \((try? store.db.first("SELECT COUNT(*) FROM alerts WHERE title = 'The backup failed' AND seen = 0") { $0.int(0) }) ?? nil ?? -1)")
        controller.idleTime = { 500 }
        controller.phone.look()
        await eventually("the iPhone still gets the older alert") { line.got.last?.title == "The backup failed" }
        finish(controller)
    }

    private static func lastingWarnings() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory))
        do {
            let before = try Store(home: home)
            before.set("welcomed", "1"); before.addIdea("From yesterday"); try home.backUp(); before.addIdea("Written this morning")
        }
        try Data("not a database".utf8).write(to: home.database)
        for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: home.database.path + end) }
        var controller = try await makeController(demo: false, at: home)
        controller.start(); await pause(200)
        expect(controller.notes.map(\.title) == ["Your data was repaired"] && controller.store.ideas.map(\.body) == ["From yesterday"], "(it says that a backup was restored)", "\(controller.notes.map(\.title))")
        controller.model.calendars.lost()
        controller.stop(); controller.iconWindow.orderOut(nil); controller.bubble?.orderOut(nil)
        controller = try await makeController(demo: false, at: home)
        controller.start(); await pause(200)
        expect(controller.notes.contains { $0.title == "Your data was repaired" }, "nobody has read it yet, so it is still said after a restart", "\(controller.notes.map(\.title))")
        expect(controller.notes.contains { $0.title == "I can’t see your calendars any more" && $0.choices.first?.title == "Settings" }, "the calendar warning comes back with its button")
        let mac = PretendCalendars()
        mac.allowed = .full
        controller.model.calendars.source = mac
        await controller.model.calendars.look()
        expect(controller.notes.map(\.title) == ["Your data was repaired"], "access restored during a restart clears only the calendar warning")
        controller.dismissAll()
        expect(Preferences(store: controller.store).unanswered.isEmpty, "clearing the warnings settles them")
        finish(controller)
    }

    private static func interruptedRing() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory))
        var controller = try await makeController(demo: false, at: home)
        let store = controller.store
        (controller.prefs.usesBubble, controller.prefs.wrapsUp, controller.prefs.celebrates) = (true, false, false)
        controller.start(); await pause(200)
        let due = Date.now.addingTimeInterval(-60)
        store.addReminder(title: "Call back", due: Due(due, hasTime: true, calendar: store.calendar))
        controller.lookAtClock(now: due.addingTimeInterval(-120))
        try store.db.execute("CREATE TRIGGER ended BEFORE INSERT ON settings WHEN NEW.key = 'alerts.unanswered' BEGIN SELECT RAISE(ABORT, 'it has ended'); END")
        controller.lookAtClock()
        try store.db.execute("DROP TRIGGER ended")
        controller.engine.stop(); controller.iconWindow.orderOut(nil); controller.bubble?.orderOut(nil)
        controller = try await makeController(demo: false, at: home)
        controller.start(); controller.lookAtClock(); await pause(300)
        expect(controller.notes.contains { $0.title == "Call back" }, "a reminder that nobody was told about is said after the next start", "\(controller.notes.map(\.title)), announced until \(controller.prefs.announcedUntil.map { "\(Int($0.timeIntervalSince(due))) s after it was due" } ?? "never")")
        finish(controller)
    }

    private static func missedReminders() async throws {
        for allowed in [false, true] {
            var controller = try await makeController(demo: false)
            let home = controller.store.home, due = Date.now.addingTimeInterval(-600)
            (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (false, false)
            controller.store.addReminder(title: "Missed", due: Due(due, hasTime: true, calendar: controller.store.calendar))
            controller.prefs.announcedUntil = due.addingTimeInterval(-600)
            controller = try await makeController(demo: false, at: home)
            (controller.notifier as! FakeNotifier).allowed = allowed
            controller.start()
            await controller.refreshPermission()
            controller.lookAtClock()
            expect(controller.notes.count { $0.title == "Missed" } == (allowed ? 0 : 1), allowed ? "macOS already said it" : "Verso says the missed reminder once")
            finish(controller)
        }
    }

}
