import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// A hat on a small, made-up character. Go through the actual icon, stage and speech bubble.
    private static func outfits() async throws {
        let folder = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-outfits-\(UUID().uuidString)", directoryHint: .isDirectory))
        try Store(home: folder).set("icon.size", "48")
        let controller = try await makeController(demo: false, at: folder), prefs = controller.prefs, window = controller.iconWindow, icon = window.icon
        defer { finish(controller) }
        let home = controller.store.home.icon, calendar = controller.store.calendar
        func day(_ n: Int) -> Date { Due(text: "2026-12-\(n)")!.date(calendar: calendar) }
        func draw(_ eyes: Int, hat: Int = 0) -> CGImage {
            let pen = CGContext(data: nil, width: 160, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pen.setFillColor(Theme.hex(0x5588FF).cgColor)
            pen.fill(CGRect(x: 45, y: 0, width: 70, height: 110))
            pen.fill(CGRect(x: 20, y: 90, width: 120, height: 110))
            pen.setFillColor(CGColor(gray: 0, alpha: 1))
            for x in [45, 99] { pen.fill(CGRect(x: x, y: 133 + eyes * 3, width: 16, height: 16 - eyes * 6)) }
            pen.setFillColor(Theme.hex(0xFF4422).cgColor)
            pen.fill(CGRect(x: 18, y: 200, width: 124, height: hat))
            return pen.makeImage()!
        }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try SpriteSheet.write((0...2).map { (draw($0), 0.2) }, to: home.appending(path: "blue.rest.png"))
        try SpriteSheet.write([(draw(0, hat: 24), 1)], to: home.appending(path: "hat.png"))
        try SpriteSheet.write([(draw(0, hat: 10), 1)], to: home.appending(path: "cap.png"))
        try SpriteSheet.write([(draw(0), 0.2), (draw(2), 0.25)], to: home.appending(path: "wave.png"))
        prefs.add(Persona(name: "Blue", file: "blue.rest.png", poses: ["christmas": "hat.png", "done": "wave.png"]))
        prefs.become("Blue")
        prefs.accentFromIcon = true
        prefs.usesBubble = true
        prefs.wrapsUp = false
        controller.start(now: day(22))
        icon.setMoving(true)
        await eventually("already dressed at the start") { icon.outfitExtent != nil }
        let usual = icon.stance, accent = controller.model.accent, tall = window.figure.height
        expect(tall > usual.height + 3 && icon.art.frame.width == window.frame.width, "the hat can use the margin", "\(window.figure), \(usual)")
        expect(abs((icon.art.animation(forKey: "frames")?.duration ?? 0) - Double(Resting.moments.count) / Resting.rate) < 0.01, "the ordinary breathing loop")
        icon.setMoving(false)
        expect(icon.art.animation(forKey: "frames") == nil && icon.art.contents != nil, "the dressed figure can hold still")
        controller.say(SpeechNote(title: "Ready", text: "Here we go."))
        expect(controller.bubble.map { $0.frame.minY + Balloon.room >= window.figure.maxY } == true, "the bubble leaves the hat clear")
        controller.notes.forEach(controller.dismiss)
        let picture = icon.art
        controller.perform([.done], else: nil)
        await eventually("another animation takes over") { window.isPerforming }
        if let stage = window.stage {
            expect(abs(stage.frame.minY - window.pictureFrame.minY - usual.bottom) < 2 && abs(stage.frame.height / 1.25 - usual.height) < 2, "it stands where the ordinary figure stands")
        }
        await eventually("back in the outfit") { !window.isPerforming }
        expect(icon.art === picture && !icon.isAway && icon.stance == usual, "no change of size or position")
        controller.celebrate(now: day(21))
        await eventually("no costume before the season") { icon.outfitExtent == nil }
        expect(icon.stance == usual && accent == controller.model.accent, "the same stance and accent in both")
        controller.celebrate(now: day(23))
        await eventually("dressed at midnight") { icon.outfitExtent != nil }
        prefs.panelSizes[AppModel.Tab.ideas.rawValue] = CGSize(width: 440, height: 380)
        controller.showPanel(.ideas, settings: true)
        if let panel = controller.panel {
            let hands = Hands(window: panel)
            if let button = await hands.waitFor("Dress up", role: "AXCheckBox") {
                hands.scroll(to: button.frame)
                await pause(200)
                if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { Shell2.shoot(panel, "\(folder)/outfits.png") }
                expect(button.value == "1" && hands.find("From three days before.") != nil, "on to start with and says when")
                await hands.click("Dress up", role: "AXCheckBox")
            } else { expect(false, "a Dress up switch") }
            controller.closePanel()
        }
        await eventually("dress up can be switched off") { icon.outfitExtent == nil }
        expect(!Preferences(store: controller.store).dressesUp, "the switch is remembered")
        prefs.dressesUp = true
        await eventually("back on") { icon.outfitExtent != nil }
        prefs.skippedDays = ["christmas"]
        await eventually("nothing for a skipped day") { icon.outfitExtent == nil }
        prefs.skippedDays = []
        await eventually("the day is back") { icon.outfitExtent != nil }
        prefs.poses["christmas"] = "cap.png"
        await eventually("the replacement is worn") { icon.outfitExtent != nil && window.figure.height < tall - 1 }
        let before = icon.art
        prefs.iconSize = 62
        await eventually("the new size has its own pictures") { icon.art !== before && icon.size == 62 && icon.art.frame.width == 86 && icon.outfitExtent != nil && icon.stance.height > usual.height * 1.2 }
        controller.chooseSpider()
        expect(icon.art is MascotLayer && icon.outfitExtent == nil, "another character has its own clothes")
        controller.become("Blue")
        await eventually("the new character dresses too") { icon.outfitExtent != nil }
        prefs.poses["christmas"] = nil
        await eventually("without a picture the usual one stays") { icon.outfitExtent == nil }
        prefs.poses["christmas"] = "cap.png"
        await eventually("another picture arrives") { icon.outfitExtent != nil }
        prefs.celebrates = false
        await eventually("no special days means no costume") { icon.outfitExtent == nil }
        prefs.celebrates = true
        await eventually("special days are back") { icon.outfitExtent != nil }
        #if !DEBUG    // It takes a minute unless the build is an optimised one.
        // Dressing and undressing for years
        func change() async { for isOn in [false, true] { prefs.dressesUp = isOn; await eventually("(changed)") { (icon.outfitExtent != nil) == isOn } } }
        for _ in 0..<6 { await change() }
        let start = footprint
        for _ in 0..<30 { await change() }
        let grown = footprint - start
        expect(grown < 12, "however often he changes, nothing is left behind", String(format: "%.1f MB more", grown))
        #endif
        controller.celebrate(now: day(26))
        await eventually("the next day the outfit is gone") { icon.outfitExtent == nil }
    }

    /// Christmas, Diwali and the others.
    static func days() async throws {
        try await outfits()
        let length = Scenery.length
        Scenery.length = 1.2
        defer { Scenery.length = length }
        let controller = try await makeController(demo: false), store = controller.store, model = controller.model, calendar = store.calendar
        controller.prefs.usesBubble = true
        controller.prefs.wrapsUp = false
        controller.start()
        await pause(300)
        controller.notes.forEach(controller.dismiss)
        func day(_ text: String, hour: Int = 9) -> Date { Due(text: text)!.date(calendar: calendar).addingTimeInterval(Double(hour) * 3600) }

        // An ordinary day
        controller.celebrate(now: day("2027-02-03"))
        expect(controller.notes.isEmpty && controller.scenery == nil && controller.prefs.celebratedDay.isEmpty, "an ordinary day is an ordinary day")

        // Nobody there yet
        controller.isHere = { false }
        controller.celebrate(now: day("2026-12-25", hour: 0))
        expect(controller.notes.isEmpty && controller.prefs.celebratedDay.isEmpty, "nobody is greeted while the screen is locked")
        controller.isHere = { true }
        controller.celebrate(now: day("2026-12-25"))
        expect(controller.notes.first?.title == "Merry Christmas!" && controller.notes.first?.lasts != nil, "but as soon as somebody is there", "\(controller.notes.map(\.title))")
        await pause(150)
        guard let window = controller.scenery else { expect(false, "with the snow"); return finish(controller) }
        expect(window.isVisible && window.ignoresMouseEvents && !window.canBecomeKey && window.level < controller.iconWindow.level && window.level < controller.bubble?.level ?? .normal, "it snows behind him and what he says, and nobody has to click through it")
        let figure = controller.iconWindow.figure
        expect(NSScreen.screens[0].frame.contains(window.frame) && window.frame.intersects(figure), "next to him, and on the screen", "\(window.frame)")
        expect(window.frame.height <= figure.height + 26 && window.frame.width <= figure.width / 2 + 148, "in a strip no higher than he is", "\(window.frame.size) \(figure.size)")
        controller.celebrate(now: day("2026-12-25", hour: 11))
        expect(controller.notes.count == 1 && controller.scenery === window, "once is enough")
        await eventually("the snow ends by itself", seconds: 4) { controller.scenery == nil && !window.isVisible }
        await eventually("and leaves nothing behind", seconds: 2) { window.contentView == nil }
        controller.notes.forEach(controller.dismiss)

        // The next start on the same day
        let again = try await makeController(demo: false, at: store.home)
        again.celebrate(now: day("2026-12-25", hour: 15))
        expect(again.notes.isEmpty && again.scenery == nil, "not after a restart either")
        again.stop(); again.iconWindow.orderOut(nil)

        // Making way
        func celebrate(_ text: String) async { controller.notes.forEach(controller.dismiss); controller.celebrate(now: day(text)); await pause(120) }
        await celebrate("2027-01-01")
        expect(controller.notes.first?.text.contains("2027") == true && controller.scenery != nil, "the new year is called by its name", "\(controller.notes.map(\.text))")
        let icon = controller.iconWindow.icon
        icon.press(at: CGPoint(x: 900, y: 300)); icon.drag(to: CGPoint(x: 860, y: 340), at: 1)
        expect(controller.scenery == nil, "whoever picks him up is not followed by fireworks")
        icon.release(clicks: 1)
        await eventually("(it comes to rest)") { !icon.isHeld }
        await celebrate("2027-03-22")
        expect(controller.scenery != nil, "Holi")
        controller.sleep()
        expect(controller.scenery == nil, "nothing goes on while the lid is closed")

        // Without movement, only the words
        controller.prefs.motion = .never
        await celebrate("2027-10-29")
        expect(controller.notes.first?.title == "Happy Diwali!" && controller.scenery == nil, "somebody who wants no movement gets the greeting alone")
        controller.prefs.motion = .always
        Motion.reducedForTests = true
        await celebrate("2027-08-15")
        expect(controller.notes.first?.title == "Happy Independence Day!" && controller.scenery == nil, "and so does somebody with Reduce Motion")
        Motion.reducedForTests = nil
        controller.prefs.celebrates = false
        await celebrate("2028-01-01")
        expect(controller.notes.isEmpty && controller.scenery == nil, "switched off is off")
        controller.prefs.celebrates = true

        // One greeting is all there is
        controller.notes.forEach(controller.dismiss)
        if let task = store.addIssue(title: "Wrap the presents", project: store.projects[0].id).flatMap(store.issue) { model.finish(task) }
        await pause(100)
        expect(controller.scenery == nil, "work goes on without fireworks")

        // Somebody who dresses up does it alone
        controller.prefs.poses[Pose.christmas.rawValue] = "not-there.png"
        await celebrate("2027-12-25")
        expect(controller.notes.first?.title == "Merry Christmas!" && controller.scenery == nil, "with a costume of his own there is no scenery")
        controller.prefs.poses[Pose.christmas.rawValue] = nil

        // Days somebody has nothing to do with
        expect(controller.prefs.skippedDays.isEmpty, "everybody begins with all of them")
        controller.prefs.skippedDays = ["eid"]
        await celebrate("2027-03-10")
        expect(controller.notes.isEmpty, "one that somebody has taken away is a day like any other")
        controller.prefs.skippedDays = ["diwali"]
        await celebrate("2027-03-10")
        expect(controller.notes.first?.title == "Eid Mubarak!", "and is back as soon as they want it")
        await celebrate("2027-10-29")
        expect(controller.notes.isEmpty, "any other day can be left out as well")
        expect(Preferences(store: store).skippedDays == ["diwali"], "which is remembered")

        // Trying them out in the settings, with him in the corners of the screen too
        let screen = NSScreen.screens[0].frame, side = controller.iconWindow.pictureFrame.width
        let corners = [CGPoint(x: screen.maxX - side - 4, y: screen.minY + 4), CGPoint(x: screen.minX + 4, y: screen.minY + 4), CGPoint(x: screen.minX + 4, y: screen.maxY - side - 4), CGPoint(x: screen.maxX - side - 4, y: screen.maxY - side - 4), CGPoint(x: screen.midX, y: screen.midY)]
        for (i, festival) in Festival.allCases.enumerated() {
            let corner = corners[i % corners.count]
            controller.iconWindow.setFrameOrigin(CGPoint(x: corner.x - IconWindow.margin, y: corner.y - IconWindow.margin))
            model.tryFestival(festival)
            await pause(90)
            expect(controller.scenery.map { $0.isVisible && screen.contains($0.frame) && $0.frame.intersects(controller.iconWindow.figure) } == true, "\(festival.title) can be seen right away", "\(controller.scenery?.frame ?? .zero) \(controller.iconWindow.figure)")
            expect(controller.notes.first.map { !$0.title.isEmpty && !$0.text.isEmpty && $0.festival == festival } == true, "with its greeting")
        }
        expect(NSApp.windows.count { $0 is SceneryWindow && $0.isVisible } == 1, "one at a time")

        // All of it far too small, and he somewhere else entirely
        Scenery.length = length
        for festival in Festival.allCases { for size in [CGSize(width: 500, height: 440), CGSize(width: 120, height: 90), CGSize(width: 20, height: 20)] { for figure in [CGRect(x: 400, y: 10, width: 60, height: 80), CGRect(x: -50, y: -40, width: 30, height: 10), CGRect(x: 5, y: size.height - 20, width: 100, height: 160)] {
            var scenery = Scenery(size: size, figure: figure, seed: 3)
            let layer = scenery.layer(for: festival)
            func isSound(_ layer: CALayer) -> Bool { layer.frame.origin.x.isFinite && layer.frame.size.width.isFinite && layer.position.y.isFinite && (layer.sublayers ?? []).allSatisfy(isSound) }
            // In a window the size of a stamp there is no room for a lamp, and that is fine.
            expect(isSound(layer) && (size.width < 500 || !(layer.sublayers ?? []).isEmpty), "\(festival.title) at \(size)")
        } } }

        // Welcome back
        expect(controller.leftAt == nil, "nobody has left yet")
        controller.leftAt = .now.addingTimeInterval(-3600)
        controller.welcomeBack()
        expect(controller.leftAt == nil, "coming back is noticed once")
        finish(controller)
        expect(controller.scenery == nil, "nothing is left on the screen")
    }
}

extension Drive {
    /// One celebration after the other, and how much memory is left afterwards.
    static func parties() async throws {
        Scenery.length = 0.6
        let controller = try await makeController(demo: false)
        controller.prefs.wrapsUp = false
        controller.start()
        await pause(300)
        func memory() -> Double {
            var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            return Double(info.phys_footprint) / 1_048_576
        }
        weak var last: SceneryWindow?
        var line = ""
        for round in 0..<6 {
            for festival in Festival.allCases { controller.model.tryFestival(festival); last = controller.scenery; await pause(60) }
            controller.notes.forEach(controller.dismiss)
            await pause(1800)
            line += String(format: " %.1f", memory())
            if round == 0 { print("    windows: \(NSApp.windows.count { $0 is SceneryWindow })") }
        }
        print("    memory after each round of \(Festival.allCases.count):\(line) MB, the last window is \(last == nil ? "gone" : "still there"), windows: \(NSApp.windows.count { $0 is SceneryWindow })")
        expect(last == nil && !NSApp.windows.contains { $0 is SceneryWindow }, "a celebration that is over is gone")
        finish(controller)
    }
}
