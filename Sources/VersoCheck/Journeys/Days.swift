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
        expect(abs((icon.art.animation(forKey: "frames")?.duration ?? 0) - Resting.length) < 0.01, "the ordinary breathing loop")
        icon.setMoving(false)
        expect(icon.art.animation(forKey: "frames") == nil && icon.art.contents != nil, "the dressed figure can hold still")
        controller.say(SpeechNote(title: "Ready", text: "Here we go."))
        expect(controller.bubble.map { !$0.frame.insetBy(dx: Balloon.room, dy: Balloon.room).intersects(window.figure) } == true, "the bubble leaves the hat clear")
        controller.notes.forEach(controller.dismiss)
        let picture = icon.art
        controller.wardrobe.perform([.done], else: nil)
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
        prefs.panelSize = Preferences.smallestPanel
        controller.showPanel(.ideas, settings: true)
        if let panel = controller.panel {
            let hands = Hands(window: panel)
            if let button = await hands.waitFor("Dress up", role: "AXCheckBox") {
                hands.scroll(to: button.frame)
                await pause(200)
                if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { Shell2.shoot(panel, "\(folder)/outfits.png") }
                expect(button.value == "1" && hands.find("A greeting on the day, and an outfit from three days before.") != nil, "on to start with and says when")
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
        controller.wardrobe.chooseSpider()
        await eventually("another character has its own clothes") { icon.art is MascotLayer && icon.outfitExtent == nil }
        controller.wardrobe.become("Blue")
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

    /// The same day gets two sheets. The raised present belongs to the gesture, never to the celebration.
    private static func restingDays() async throws {
        let place = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
        try Store(home: place).set("icon.size", "46")
        let controller = try await makeController(demo: false, at: place), prefs = controller.prefs, model = controller.model, window = controller.iconWindow
        let icon = window.icon, home = controller.store.home, folder = home.root.appending(path: "Blue", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.icon, withIntermediateDirectories: true)
        let usual = Sheets.draw(1, 1, count: 1, size: CGSize(width: 140, height: 160), backdrop: .clear)
        _ = try Sheets.save(usual, home.icon.appending(path: "still.png"))
        let party = folder.appending(path: "christmas.png")
        try SpriteSheet.write([(usual, 0.35), (Sheets.draw(1, 1, count: 1, size: CGSize(width: 140, height: 160), backdrop: .clear, tall: 0.8), 0.4)], to: party)
        try FileManager.default.copyItem(at: party, to: home.icon.appending(path: "party.png"))
        prefs.add(Persona(name: "Blue", file: "still.png", poses: ["christmas": "party.png"]))
        prefs.become("Blue")
        prefs.usesBubble = true
        prefs.wrapsUp = false
        prefs.panelSize = Preferences.smallestPanel
        func day(_ n: Int) -> Date { Due(text: "2026-12-\(n)")!.date(calendar: controller.store.calendar) }
        controller.start(now: day(18))
        icon.setMoving(true)
        func dressed(_ window: IconWindow) -> Bool {
            window.icon.outfitExtent != nil && window.figure.height > window.icon.stance.height + 4 && abs((window.icon.art.animation(forKey: "frames")?.duration ?? 0) - Resting.length) < 0.01
        }
        func preview() -> Bool { dressed(window) && window.playing?.frames.durations == Resting.gesture.map(\.seconds) }
        let rest = folder.appending(path: "CHRISTMAS_rest.png")
        try drawRest(to: rest)
        expect(controller.wardrobe.tryOnTime == .seconds(8), "eight seconds to try on the outfit")
        controller.wardrobe.tryOnTime = .seconds(3)
        model.actions.usePose(.christmas, rest)
        await eventually("a drop tries on the celebration", seconds: 20) { window.isPerforming && prefs.poses["christmas.rest"] != nil }
        await eventually("then the gesture even out of season", preview)
        expect(prefs.poses["christmas"] == "party.png" && prefs.poses["christmas.rest"]?.hasSuffix(Resting.mark) == true, "two pictures, each in its own place")
        expect(icon.art.animation(forKey: "weight") != nil && window.figure.height > icon.stance.height + 4, "the balloon leaves room for the raised present", "\(window.figure.height), \(icon.stance.height), \(icon.art.animationKeys() ?? [])")
        icon.setMoving(false)
        expect(icon.art.animation(forKey: "frames") == nil && icon.art.animation(forKey: "weight") == nil && icon.art.contents != nil, "when motion stops the first picture stays")
        let motion = MotionPolicy { icon.setMoving($0) }
        motion.motion = .hover
        expect(!motion.isMoving, "no pointer, no breathing")
        motion.isHovering = true
        motion.motion = .never
        expect(!motion.isMoving && icon.art.animation(forKey: "frames") == nil, "never means no breathing even under the pointer")
        Motion.reducedForTests = true
        motion.motion = .always
        expect(!motion.isMoving && icon.art.contents != nil, "Reduce Motion keeps the first picture")
        Motion.reducedForTests = nil
        icon.setMoving(true)
        controller.say(SpeechNote(title: "A toast", text: "Here’s to you!"))
        expect(controller.bubble.map { !$0.frame.insetBy(dx: Balloon.room, dy: Balloon.room).intersects(window.figure) } == true, "the bubble leaves the present clear")
        await eventually("back to the ordinary picture") { icon.outfitExtent == nil }
        controller.notes.forEach(controller.dismiss)
        controller.wardrobe.tryOnTime = .seconds(8)
        controller.showPanel(.ideas, settings: true)
        if let panel = controller.panel {
            let hands = Hands(window: panel), label = "Christmas animation, set, has a resting state"
            if let slot = await hands.waitFor(label) {
                hands.scroll(to: slot.frame)
                await pause(300)
                if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { Shell2.shoot(panel, "\(folder)/resting-days.png") }
                await hands.click(label)
            } else { expect(false, "the day says it has both sheets") }
            controller.closePanel()
        }
        await eventually("clicking the date plays the celebration first") { window.isPerforming }
        await eventually("then the gesture", preview)
        model.actions.tryFestival(.holi)
        await eventually("another day takes over") { icon.outfitExtent == nil }
        model.actions.tryFestival(.christmas)
        await eventually("back for another look", preview)
        prefs.dressesUp = false
        await eventually("switching off removes the preview") { icon.outfitExtent == nil }
        prefs.dressesUp = true
        controller.celebrate(now: day(22))
        await eventually("in season the resting state wins") { dressed(window) }
        let old = prefs.poses["christmas.rest"] ?? ""
        model.actions.removeResting(.christmas)
        await eventually("the celebration still supplies a costume") { icon.outfitExtent != nil && !dressed(window) }
        expect(!FileManager.default.fileExists(atPath: home.icon.appending(path: old).path) && prefs.poses["christmas"] == "party.png", "only the resting file went")
        controller.celebrate(now: day(18))
        // The manual festival preview has its own three-second greeting. It may expire during the import.
        let previousNotes = Set(controller.notes.map(\.id))
        icon.onFolder(folder)
        await eventually("the folder brings both back", seconds: 12) { !model.isDressing && preview() }
        expect(Set(prefs.poses.keys) == ["christmas", "christmas.rest"], "the celebration and resting outfit are both available")
        expect(controller.notes.allSatisfy { previousNotes.contains($0.id) }, "restoring the outfit adds no message", "\(controller.notes.map(\.title))")
        controller.wardrobe.chooseSpider()
        controller.wardrobe.become("Blue")
        await eventually("switching characters ended the preview") { !(icon.art is MascotLayer) && icon.outfitExtent == nil }
        controller.celebrate(now: day(25))
        await eventually("the special day still has its celebration") { window.playing?.frames.images.count == 2 }
        await eventually("the outfit stays when it ends") { !window.isPerforming && dressed(window) }
        await pause(300)
        expect(!window.isPerforming, "no gesture after the day’s own celebration")
        model.actions.usePose(.christmas, nil)
        expect(prefs.poses.count == 1 && prefs.poses["christmas.rest"] != nil && dressed(window), "remove just the celebration")
        controller.celebrate(now: day(18))
        await eventually("alone it comes off out of season too") { icon.outfitExtent == nil }
        model.actions.tryFestival(.christmas)
        await eventually("a resting state alone can be tried on", preview)
        prefs.skippedDays = ["christmas"]
        await eventually("skipping that day ends the fitting", seconds: 2) { icon.outfitExtent == nil }
        prefs.skippedDays = []
        model.actions.tryFestival(.christmas)
        await eventually("it can be tried on again before quitting", preview)
        controller.stop()
        window.orderOut(nil)
        controller.bubble?.orderOut(nil)
        let again = try await makeController(demo: false, at: home)
        defer { finish(again) }
        again.start(now: day(18))
        again.iconWindow.icon.setMoving(true)
        await eventually("quitting lost the preview") { !(again.iconWindow.icon.art is MascotLayer) && again.iconWindow.icon.outfitExtent == nil }
        again.celebrate(now: day(23))
        await eventually("the resting sheet survived a restart") { dressed(again.iconWindow) }
        try await festiveNews(again, party)
        again.model.actions.removeResting(.christmas)
        await eventually("neither sheet is left") { again.prefs.poses.isEmpty && again.iconWindow.icon.outfitExtent == nil }
    }

    private static func festiveNews(_ controller: Controller, _ party: URL) async throws {
        let store = controller.store, window = controller.iconWindow, model = controller.model, prefs = controller.prefs
        let icon = window.icon, dressed = icon.art, home = store.home.icon, before = prefs.poses
        try FileManager.default.copyItem(at: party, to: home.appending(path: "notice.png"))
        for pose in [Pose.news, .good, .trouble, .reminder, .leaving, .done] { prefs.poses[pose.rawValue] = "notice.png" }
        for pose in [Pose.speaking, .paint] { prefs.poses[pose.rawValue] = "still.png" }
        func clear() { window.endPerformance(); controller.notes.forEach(controller.dismiss) }
        func gesture(_ why: String) async {
            await eventually(why) { window.playing?.frames.durations == Resting.gesture.map(\.seconds) }
            expect(icon.art === dressed && icon.isAway && window.playing?.frame == icon.art.frame, "the same outfit fills the stage")
        }
        func picture() -> CALayer? { window.stage?.picture }
        guard let loop = dressed.animation(forKey: "frames") as? CAKeyframeAnimation, let pictures = loop.values as? [CGImage] else { return expect(false, "a breathing loop") }
        expect(abs(loop.duration - Resting.length) < 0.01 && loop.repeatCount.isInfinite && !window.isPerforming, "a minute of breathing, however long he waits")
        let calm = Stance(of: IconFrames(images: pictures, durations: [], scale: 1))
        expect(pictures.allSatisfy { (Stance(of: IconFrames(images: [$0], durations: [], scale: 1))?.height ?? .infinity) <= (calm?.height ?? 0) + 2 }, "the present never rises in the repeating pictures")
        // Ask the loop for another five rounds. It has no second part waiting to play.
        guard let times = loop.keyTimes?.map(\.doubleValue), times.count == pictures.count + 1 else { return expect(false, "times for every picture") }
        func at(_ seconds: Double) -> CGImage {
            let t = seconds.truncatingRemainder(dividingBy: loop.duration) / loop.duration
            return pictures[times.lastIndex { $0 <= t } ?? 0]
        }
        expect((1...5).allSatisfy { at(Resting.length * Double($0) + 0.27) === at(0.27) }, "and only the breathing repeats")
        guard let file = prefs.poses["christmas.rest"] else { return expect(false, "a resting sheet") }
        let fitting = Outfit.Fitting(idle: home.appending(path: "still.png"), festive: home.appending(path: file))
        for scale in [1.0, 2] {
            func dress(_ only: Bool) async throws -> Outfit.Dressed? {
                try await fitting.dress(icon.stance, size: icon.size, scale: scale, margin: IconWindow.margin, cartoon: false, drawingsOnly: only)
            }
            guard let rest = try await dress(false), let drawings = try await dress(true), let act = Act.gesture(drawings.frames, stance: icon.stance),
                  let feet = Stance(of: rest.frames) else { return expect(false, "two sizes of drawing") }
            window.perform(act, rounds: 1)
            expect(picture()?.frame == dressed.frame && act.frames.images.allSatisfy { image in
                guard let own = Stance(of: IconFrames(images: [image], durations: [0], scale: scale)) else { return false }
                return own.bottom == feet.bottom && own.middle == feet.middle
            }, "feet stay put at \(Int(scale))×")
            window.endPerformance()
        }
        window.face(true, animated: false)
        let snaps = ProcessInfo.processInfo.environment["VERSO_SNAPS"]
        if let snaps { Shell2.shoot(window, "\(snaps)/rest.png") }
        controller.announce([store.happen("A parcel has arrived")])
        await gesture("a message brings the gesture")
        let start = ContinuousClock.now
        let drawing = window.figure.union(window.stage?.frame ?? .null)
        expect(controller.bubble?.isVisible == true && controller.bubble.map { !$0.frame.insetBy(dx: Balloon.room, dy: Balloon.room).intersects(drawing) } == true, "the message clears even the raised present")
        expect(picture()?.animation(forKey: "act")?.repeatCount == 1 && picture()?.animation(forKey: "body") == nil, "one round, no hop")
        if let stage = window.stage, let middle = stage.contentView?.layer?.convert(stage.turn.position, from: stage.turn.superlayer) {
            expect(stage.turn.transform.m11 == -1 && middle.x + stage.frame.minX == window.pictureFrame.midX && middle.y + stage.frame.minY == window.pictureFrame.midY, "turned around the same centre even at the edge")
        }
        if let snaps, let stage = window.stage, let balloon = controller.bubble, let layer = picture() {
            await pause(1100)
            // A window photograph uses the layer's contents, not the picture Core Animation is showing.
            let last = layer.contents
            layer.contents = window.playing?.frames.images.dropFirst(3).first
            Shell2.shoot(stage, "\(snaps)/gesture.png")
            layer.contents = last
            Shell2.shoot(balloon, "\(snaps)/balloon.png")
            print("    stage \(stage.frame), balloon \(balloon.frame)")
        }
        await window.performance?.value
        expect(ContinuousClock.now - start <= .seconds(3.4) && !window.isPerforming && icon.art === dressed && !icon.isAway && abs((dressed.animation(forKey: "frames")?.duration ?? 0) - Resting.length) < 0.01, "back to breathing in the outfit within 3.4 seconds")
        clear()
        controller.announce([store.happen("Delivered", .good), store.happen("Signed for", .good)])
        await gesture("good news together gets one gesture")
        clear()
        controller.announce([store.happen("The build failed. The tests for the address book couldn’t find a delivery address for the parcel. Please check the last change and try again.", .warning), store.happen("Another delivery", .good)])
        await eventually("a warning keeps its own act") { window.playing?.frames.images.count == 2 }
        await window.performance?.value
        await pause(180)
        expect(!window.isPerforming && icon.art === dressed && icon.isTalking, "after bad news he just nods in his outfit")
        clear()
        controller.say(SpeechNote(title: "Still here"))
        await pause(150)
        expect(icon.isTalking && !window.isPerforming, "neither paint nor speaking replaces the outfit")
        clear()
        let soon = Date.now.addingTimeInterval(120)
        store.addReminder(title: "Tea", due: Due(soon, hasTime: true, calendar: store.calendar))
        controller.lookAtClock(now: soon.addingTimeInterval(1))
        await gesture("a reminder rings")
        clear()
        guard let task = model.addIssue(model.parser.issue("Pack the parcel today")) else { return expect(false, "a task for today") }
        controller.wrapUp()
        await gesture("the end of the day")
        clear()
        model.finish(task)
        await eventually("finishing a task keeps its own act") { window.playing?.frames.images.count == 2 }
        clear()
        if let turn = store.ask("Where is it?", in: nil, begins: (.t3code, "/p")) {
            store.setAnswer(turn.answer, in: turn.chat, "On the desk.", .done, isUnread: true)
            if let chat = store.chats.first(where: { $0.id == turn.chat }), let answer = store.messages(of: turn.chat).last { model.ask.answered(chat, answer) }
        }
        await gesture("an assistant answers")
        clear()
        controller.announce([store.happen("While he is getting ready")])
        controller.wardrobe.perform([.done], else: nil)
        await eventually("a new act cancels a gesture still being read") { window.playing?.frames.images.count == 2 }
        clear()
        prefs.motion = .never
        controller.announce([store.happen("Quiet")])
        await pause(350)
        expect(!window.isPerforming, "Never skips the gesture")
        clear()
        prefs.motion = .always
        Motion.reducedForTests = true
        controller.announce([store.happen("Just one picture")])
        await gesture("Reduce Motion still shows the outfit")
        expect(picture()?.contents != nil && picture()?.animationKeys()?.isEmpty != false, "one still picture on stage")
        Motion.reducedForTests = nil
        clear()
        prefs.dressesUp = false
        await eventually("off comes the outfit") { icon.outfitExtent == nil }
        controller.announce([store.happen("Back to normal")])
        await eventually("an ordinary alert has its usual act again") { window.playing?.frames.images.count == 2 }
        clear()
        prefs.poses = before
        prefs.dressesUp = true
    }

    static func drawRest(to url: URL, fault: String = "") throws {
        let pen = CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pen.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        pen.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
        for i in 0..<7 {
            let x = CGFloat(i % 4 * 300 + 150), y = CGFloat(i < 4 ? 320 : 20)
            pen.saveGState()
            pen.translateBy(x: x + (fault == "feet" && i == 6 ? 30 : 0), y: y)
            if fault == "size" && i == 6 { pen.scaleBy(x: 0.7, y: 0.7) }
            let step = i < 3 || fault == "gesture" ? 0 : fault == "ends" && i == 5 ? 4 : i
            let lift = [66.0, 0, 0, 142, 230, 201, 75][step]
            Sheets.figure(pen, 0, 0, 220, arm: (lift - 66) / 220)
            pen.setFillColor(CGColor(gray: 0, alpha: 1))
            let h = CGFloat(i < 3 && fault != "eyes" ? 16 - i * 6 : 16)
            for eye in [-26.0, 12] { pen.fill(CGRect(x: eye, y: 166 - h / 2, width: 14, height: h)) }
            pen.setFillColor(Theme.hex(0xFF9922).cgColor)
            if fault == "drawing" && i == 1 { pen.fill(CGRect(x: -40, y: 30, width: 80, height: 120)) }
            let gift = CGRect(x: step == 5 ? 66 : 50, y: lift - 5, width: 40, height: 36)
            pen.setFillColor(Theme.hex(0xDE3344).cgColor)
            pen.fill(gift)
            pen.setFillColor(Theme.hex(0xFFCC33).cgColor)
            pen.fill(gift.insetBy(dx: 16, dy: 0))
            pen.fill(gift.insetBy(dx: 0, dy: 14))
            if fault == "edge" && i == 3 { pen.fill(CGRect(x: 124, y: 80, width: 26, height: 22)) }
            pen.restoreGState()
        }
        _ = try Sheets.save(pen.makeImage()!, url)
    }

    private static func checkResting() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sheet = folder.appending(path: "christmas-rest.png")
        for (fault, words) in [("", ""), ("drawing", "Frames 1 to 3 have to be the same drawing. Only the eyelids change."), ("eyes", "Close the eyes"), ("ends", "opposite ends"), ("gesture", "small gesture"), ("feet", "both feet"), ("size", "different size"), ("edge", "edge of its cell")] {
            try drawRest(to: sheet, fault: fault)
            let problems = try SheetTool.problems(sheet, .christmas, resting: true)
            expect(fault.isEmpty ? problems.isEmpty : problems.contains { $0.contains(words) }, "advice for “\(fault)”", problems.joined(separator: " "))
        }
    }

    /// Christmas, Diwali and the others.
    static func days() async throws {
        let part = ProcessInfo.processInfo.environment["VERSO_PART"]
        // Checking eight full sheets is a journey of its own in a debug build.
        if part == "check" { try checkResting(); return }
        if part == nil || part == "resting" { try await restingDays() }
        if part == "resting" { return }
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
            model.actions.tryFestival(festival)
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
            for festival in Festival.allCases { controller.model.actions.tryFestival(festival); last = controller.scenery; await pause(60) }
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
