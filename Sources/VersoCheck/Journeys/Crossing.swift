import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// From one character to the next: a goodbye, an entrance, and never two of them or the wrong one.
    static func crossing() async throws {
        guard !Motion.isReduced, !ProcessInfo.processInfo.isLowPowerModeEnabled else { print("    skipped because motion or power is reduced"); return }
        let controller = try await makeController(demo: false), window = controller.iconWindow, icon = window.icon, prefs = controller.prefs
        defer { finish(controller) }
        let folder = controller.store.home.icon
        try drawSheets(in: folder, ["idle", "leaving", "held"])
        for (name, side) in [("Red", 60), ("Blue", 90), ("Green", 120)] {
            let pen = CGContext(data: nil, width: side, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pen.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1))
            pen.fill(CGRect(x: 4, y: 4, width: side - 8, height: 152))
            try SpriteSheet.write([(pen.makeImage()!, 1)], to: folder.appending(path: name + ".png"))
        }
        let moves = ["leaving": "leaving.png", "held": "held.png"]
        prefs.add(Persona(name: "Red", file: "Red.png", poses: moves))
        prefs.add(Persona(name: "Blue", file: "Blue.png", poses: moves))
        prefs.add(Persona(name: "Green", file: "Green.png"))
        prefs.wrapsUp = false
        controller.start()
        /// How wide the one who stands there is, compared to the height.
        func width() -> Int? {
            guard let image = icon.art.contents as! CGImage?, let pixels = SpriteSheet.Pixels(image), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height)) else { return nil }
            return (100 * area.x.count / max(1, area.y.count) + 5) / 10
        }
        func rests(as name: String) async -> CALayer {
            await eventually("\(name) stands there in the end") { !window.isPerforming && !icon.isAway && prefs.persona.name == name && (name == Persona.spider) == icon.hangs }
            await pause(250)
            expect(!window.isPerforming && !window.isLeaving, "and nothing follows")
            return icon.art
        }
        _ = await rests(as: Persona.spider)

        // Neither the spider nor a single picture has drawings for it.
        controller.wardrobe.become("Green")
        await eventually("the spider sets out") { window.isLeaving }
        expect(icon.hangs && icon.isAway, "and it is still the spider")
        let green = await rests(as: "Green"), greenWidth = width()

        for (name, before) in [("Red", green), ("Blue", nil)] {
            let old = before ?? icon.art
            controller.wardrobe.become(name)
            await eventually("\(name): the one before leaves") { window.isLeaving }
            var early = false, gap = false
            while window.isLeaving { early = early || icon.art !== old; gap = gap || !icon.isAway; await pause(10) }
            expect(!early, "nobody changes in the middle of a goodbye")
            await eventually("then \(name) comes in") { gap = gap || !icon.isAway; return window.isPerforming && !window.isLeaving && icon.art !== old }
            expect(!gap && icon.isAway, "without either of them standing there meanwhile")
            await eventually("and stays") { !window.isPerforming }
            _ = await rests(as: name)
        }
        let blueWidth = width()
        expect(blueWidth != greenWidth, "the pictures differ")

        // Clicking through them
        controller.wardrobe.become("Red")
        await eventually("Blue leaves") { window.isLeaving }
        let blue = icon.art, stage = window.stage
        controller.wardrobe.become("Blue"); controller.wardrobe.become("Red"); await pause(300); controller.wardrobe.become("Green")
        expect(window.isLeaving && window.stage === stage && icon.art === blue, "one goodbye, however many are clicked")
        _ = await rests(as: "Green")
        expect(width() == greenWidth, "and only the last one comes")

        // Straight after the goodbye, while the next one is still being read
        controller.wardrobe.become("Red")
        await eventually("Green leaves") { window.isLeaving }
        await window.departure?.value
        controller.wardrobe.become("Blue")
        expect(!window.isPerforming || icon.isAway, "Green doesn’t come back")
        _ = await rests(as: "Blue")
        expect(width() == blueWidth, "Blue has come")

        // Anything else goes first.
        controller.wardrobe.become("Red")
        await eventually("Blue is leaving") { window.isLeaving }
        window.endPerformance()
        expect(!window.isLeaving && !icon.isAway, "an interruption ends it")
        var entrance = false
        await eventually("and Red is there") { entrance = entrance || window.isPerforming; return width() != blueWidth }
        expect(!entrance, "without waiting or making an entrance")
        _ = await rests(as: "Red")
        controller.wardrobe.become("Blue")
        await eventually("Red is leaving") { window.isLeaving }
        icon.press(at: CGPoint(x: 400, y: 300), time: ProcessInfo.processInfo.systemUptime)
        for i in 1...40 { icon.drag(to: CGPoint(x: 400 + 6 * i, y: 300), at: ProcessInfo.processInfo.systemUptime); await pause(12) }
        expect(!window.isLeaving, "a hand doesn’t wait for a goodbye")
        icon.release(clicks: 1)
        icon.land()
        _ = await rests(as: "Blue")
        expect(width() == blueWidth, "Blue is in the hand and after it")

        // The size slider asks many times a second, and never leaves the place empty.
        let usual = prefs.iconSize
        controller.wardrobe.become("Green")
        await eventually("Blue leaves while the size changes") { window.isLeaving }
        var steps = 0
        while width() == blueWidth, steps < 200 {
            steps += 1
            prefs.iconSize = usual + Double(steps % 20)
            await pause(30)
            if width() == blueWidth { expect(icon.isAway, "Blue doesn’t come back") }
        }
        expect(steps < 200, "Green comes although the slider goes on")
        prefs.iconSize = usual + 30
        await eventually("and is sharp at the last size") { !window.isPerforming && ((icon.art.contents as! CGImage?)?.height ?? 0) >= Int(2 * (usual + 30)) - 2 }
        prefs.iconSize = usual
        _ = await rests(as: "Green")

        // Whatever comes in between belongs to the next one, and so does its size.
        prefs.change("Red") { $0.poses["news"] = "held.png" }
        controller.wardrobe.become("Red")
        await eventually("Green goes for the news") { window.isLeaving }
        controller.wardrobe.perform([.news], else: nil)
        expect(!window.isLeaving, "news doesn’t wait")
        await eventually("Red has the news") { window.isPerforming }
        expect(width() != greenWidth && abs((window.playing?.stance.height ?? 0) - icon.stance.height) < 3, "at the size of Red")
        _ = await rests(as: "Red")
        controller.wardrobe.become("Blue")
        controller.say(SpeechNote(title: "Something was left out", lasts: 1))
        await eventually("words alone don’t stop a goodbye") { window.isLeaving }
        _ = await rests(as: "Blue")

        controller.wardrobe.become(Persona.spider)
        await eventually("Blue goes") { window.isLeaving }
        expect(!icon.hangs, "the spider waits")
        _ = await rests(as: Persona.spider)

        controller.wardrobe.become("Red")
        controller.wardrobe.forget("Red")
        for _ in 0..<20 { expect(!window.isPerforming, "nobody leaves only to come back"); await pause(30) }
        _ = await rests(as: prefs.persona.name)

        prefs.motion = .never
        controller.wardrobe.become("Green")
        await eventually("without movement the next one is simply there") { width() == greenWidth && !icon.hangs }
        expect(!window.isPerforming, "and nothing plays")
    }
}
