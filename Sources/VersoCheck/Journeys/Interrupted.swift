import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Everything that can come in between while one character makes room for another.
    static func interrupted() async throws {
        guard !Motion.isReduced, !ProcessInfo.processInfo.isLowPowerModeEnabled else { print("    skipped because motion or power is reduced"); return }
        for part in [probeGrab, probeFestival, probeNewsAndSlider, probeBigger, probeBroken, probeTurning, probeCartoon, probeLocked, probeWords, probeFitting] { try await part() }
    }

    /// Tall is 60 x 160, Flat is 160 x 60: at the same size they stand 71 and 26 points high, so an act at the wrong size shows.
    private static func cast(_ start: String) async throws -> Controller {
        let controller = try await makeController(demo: false), prefs = controller.prefs, folder = controller.store.home.icon
        try drawSheets(in: folder, ["leaving", "held", "news", "diwali"])
        for (name, w, h) in [("Tall", 60, 160), ("Flat", 160, 60), ("Plain", 160, 60)] {
            let pen = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pen.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1))
            pen.fill(CGRect(x: 4, y: 4, width: w - 8, height: h - 8))
            try SpriteSheet.write([(pen.makeImage()!, 1)], to: folder.appending(path: name + ".png"))
        }
        try Data("not a picture".utf8).write(to: folder.appending(path: "Bad.png"))
        let moves = ["leaving": "leaving.png", "held": "held.png", "news": "news.png", "diwali": "diwali.png"]
        prefs.add(Persona(name: "Tall", file: "Tall.png", poses: moves))
        prefs.add(Persona(name: "Flat", file: "Flat.png", poses: moves))
        prefs.add(Persona(name: "Plain", file: "Plain.png", isReversed: true))
        prefs.add(Persona(name: "Broken", file: "Bad.png"))
        prefs.wrapsUp = false
        prefs.become(start)
        controller.start()
        await eventually("\(start) is there") { !controller.iconWindow.icon.hangs && !controller.iconWindow.isPerforming }
        await pause(300)
        return controller
    }
    private static func heights(_ c: Controller) -> (act: Double, rest: Double) { (Double(c.iconWindow.playing?.stance.height ?? -1), Double(c.iconWindow.icon.stance.height)) }

    /// A hand, when the next one has no drawing for being held.
    private static func probeGrab() async throws {
        let c = try await cast("Tall"), w = c.iconWindow, icon = w.icon
        defer { finish(c) }
        c.wardrobe.become("Plain")
        await eventually("Tall leaves") { w.isLeaving }
        let turned = icon.isTurned
        await pause(300)
        icon.press(at: CGPoint(x: 400, y: 300), time: ProcessInfo.processInfo.systemUptime)
        var gone = 0, flipped = false
        for i in 1...100 {
            icon.drag(to: CGPoint(x: 400 + 3 * i, y: 300), at: ProcessInfo.processInfo.systemUptime); await pause(12)
            if w.isLeaving { gone += 1 }
            if w.isLeaving, icon.isTurned != turned { flipped = true }
        }
        expect(gone < 3, "a hand doesn’t wait for a goodbye", "still leaving in \(gone) of 100 steps")
        expect(!flipped, "the one who leaves keeps the side he looks to")
        icon.release(clicks: 1); icon.land()
    }

    private static func probeFestival() async throws {
        let c = try await cast("Tall"), w = c.iconWindow
        defer { finish(c) }
        c.wardrobe.become("Flat")
        await eventually("Tall leaves") { w.isLeaving }
        c.model.actions.tryFestival(.diwali)
        await eventually("the festival plays") { w.isPerforming && !w.isLeaving }
        let first = heights(c)
        await pause(700)
        let then = heights(c)
        expect(abs(first.act - 25) < 6, "at the size of Flat", "act \(first.act), at rest \(first.rest); 0.7 s later act \(then.act), at rest \(then.rest)")
    }

    private static func probeNewsAndSlider() async throws {
        let c = try await cast("Tall"), w = c.iconWindow
        defer { finish(c) }
        c.wardrobe.become("Flat")
        await eventually("Tall leaves") { w.isLeaving }
        c.wardrobe.perform([.news], else: nil)
        await pause(30)
        for i in 1...8 { c.prefs.iconSize = 76 + Double(i); await pause(30) }
        var first: (act: Double, rest: Double)?
        await eventually("the news plays") { if w.isPerforming, !w.isLeaving, first == nil { first = heights(c) }; return first != nil }
        await pause(500)
        let then = heights(c)
        expect(abs((first?.act ?? 0) - 27) < 6, "at the size of Flat", "act \(first!.act), at rest \(first!.rest); later act \(then.act), at rest \(then.rest)")
    }

    private static func probeBigger() async throws {
        let c = try await cast("Flat"), w = c.iconWindow
        defer { finish(c) }
        c.prefs.iconSize = 50
        await pause(600)
        c.wardrobe.become("Tall")
        await eventually("Flat leaves") { w.isLeaving }
        await pause(500)
        for size in stride(from: 60.0, through: 160, by: 10) { c.prefs.iconSize = size; await pause(20) }
        await eventually("Tall arrives") { w.isPerforming && !w.isLeaving }
        let now = heights(c)
        expect(abs(now.act - now.rest) < 5, "the entrance has the chosen size", "act \(now.act), at rest \(now.rest)")
        await eventually("lands") { !w.isPerforming }
        await pause(600)
        expect(!w.isPerforming && !w.icon.isAway, "and nothing loops")
    }

    private static func probeBroken() async throws {
        let c = try await cast("Plain"), w = c.iconWindow
        defer { finish(c) }
        expect(w.icon.isTurned, "Plain is mirrored")
        c.wardrobe.become("Broken")
        await eventually("the spider stands in") { w.icon.hangs }
        expect(!w.icon.isTurned, "the spider that stands in is not mirrored", "isTurned \(w.icon.isTurned)")
        await eventually("comes to rest") { !w.isPerforming }
        expect(!w.icon.isTurned, "nor afterwards", "isTurned \(w.icon.isTurned)")
        // Any later act waits for a load that is over, and must still play.
        c.prefs.change("Broken") { $0.poses["news"] = "news.png" }
        c.wardrobe.perform([.news], else: nil)
        await eventually("news still plays") { w.isPerforming }
    }

    private static func probeTurning() async throws {
        let c = try await cast("Tall"), w = c.iconWindow
        defer { finish(c) }
        c.wardrobe.become("Plain")
        await eventually("Tall leaves") { w.isLeaving }
        var flipped = false
        c.prefs.looksInward.toggle(); await pause(60); c.placeIcon()
        while w.isLeaving { flipped = flipped || w.icon.isTurned && !w.icon.isAway || (w.isLeaving && w.icon.isTurned); await pause(5) }
        expect(!flipped, "nobody turns on the way out")
        await eventually("Plain is there, mirrored") { !w.isPerforming && w.icon.isTurned }
    }

    private static func probeCartoon() async throws {
        let c = try await cast("Tall"), w = c.iconWindow
        defer { finish(c) }
        c.wardrobe.become("Flat")
        await eventually("Tall leaves") { w.isLeaving }
        for _ in 0..<6 { c.prefs.isCartoon.toggle(); await pause(100) }
        var back = false
        await eventually("Flat arrives") { back = back || !w.icon.isAway; return !w.isLeaving }
        expect(!back, "nobody comes back")
        await eventually("rests") { !w.isPerforming && w.icon.stance.height < 40 }
        // hidden in the middle, and quit in the middle
        c.wardrobe.become("Tall")
        await eventually("Flat leaves") { w.isLeaving }
        w.orderOut(nil)
        await eventually("Tall is there without a stage") { !w.isPerforming && w.icon.stance.height > 60 }
        w.orderFrontRegardless()
        c.wardrobe.become("Flat")
        await eventually("Tall leaves again") { w.isLeaving }
        c.stop()
        await pause(400)
        expect(w.icon.stance.height > 60, "nothing is loaded after stop")
    }

    /// Trying on an outfit in the middle of a change: the entrance is played to its end, then comes the gesture.
    private static func fitting(toggling: Bool?, _ name: String) async throws {
        let c = try await cast("Tall"), w = c.iconWindow, folder = c.store.home.icon, out = c.store.home.root.appending(path: "out", directoryHint: .isDirectory)
        defer { finish(c) }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = try Sheets.save(Sheets.draw(1, 1, count: 1, size: CGSize(width: 140, height: 160), backdrop: .clear), folder.appending(path: "Tall2.png"))
        c.prefs.add(Persona(name: "Dressed", file: "Tall2.png", poses: ["held": "held.png", "leaving": "leaving.png"]))
        c.wardrobe.tryOnTime = .seconds(1)
        c.wardrobe.become("Dressed")
        await pause(3500)
        let rest = out.appending(path: "CHRISTMAS_rest.png")
        try drawRest(to: rest)
        c.model.actions.usePose(.christmas, rest)
        await eventually("the gesture without a change", seconds: 15) { w.playing?.isGesture == true }
        await eventually("it comes off", seconds: 12) { !w.isPerforming && w.icon.outfitExtent == nil }
        c.notes.forEach(c.dismiss)
        c.wardrobe.tryOnTime = .seconds(8)
        guard let toggling else { return }
        c.wardrobe.become("Tall")
        await pause(3500)
        c.wardrobe.become("Dressed")
        await eventually("Tall leaves") { w.isLeaving }
        c.model.actions.tryFestival(.christmas)
        await pause(20)
        expect(w.isLeaving, "the outfit alone doesn’t stop the goodbye")
        if toggling { await pause(200); c.prefs.isCartoon.toggle() }
        await eventually("he arrives") { w.isPerforming && !w.isLeaving }
        let start = ContinuousClock.now, first = w.playing?.isGesture
        await eventually("the entrance is over") { !w.isPerforming || w.playing?.isGesture == true }
        let took = start.duration(to: .now)
        expect(first == false && took > .milliseconds(1000), "\(name) the entrance is played to its end", "\(took), gesture first: \(String(describing: first))")
        await eventually("\(name) then the gesture") { w.playing?.isGesture == true }
    }
    private static func probeFitting() async throws { try await fitting(toggling: false, "trying on:") }

    private static func probeLocked() async throws {
        let c = try await cast("Tall"), w = c.iconWindow
        defer { finish(c) }
        c.wardrobe.become("Flat")
        await eventually("Tall leaves") { w.isLeaving }
        c.lockChanged(true)
        await eventually("in the middle: Flat is there") { w.icon.stance.height < 40 }
        expect(!w.isPerforming, "without an entrance")
        c.wardrobe.become("Tall")
        var moved = false
        await eventually("Tall is there") { moved = moved || w.isPerforming; return w.icon.stance.height > 60 }
        expect(!moved, "at once")
        c.lockChanged(false)
        await pause(300)
        c.wardrobe.become("Flat")
        await eventually("again with a goodbye") { w.isLeaving }
    }

    /// Words right after choosing, with somebody who has drawings for speaking.
    private static func probeWords() async throws {
        let c = try await cast("Tall"), w = c.iconWindow
        defer { finish(c) }
        c.prefs.change("Flat") { $0.poses["speaking"] = "news.png" }
        c.wardrobe.become("Flat")
        c.say(SpeechNote(title: "Something was left out, and this is a sentence that takes him a while to say", text: "There is more to it than that, because every one of these words needs its time and he goes on for quite a while until all of them have been said, one after the other, and then some more.", lasts: 12))
        var left = false
        await eventually("don’t stop a goodbye") { left = left || w.isLeaving; return left && !w.isLeaving }
    }
}
