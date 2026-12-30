import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func smooth() async throws {
        let controller = try await makeController(demo: false), window = controller.iconWindow, prefs = controller.prefs
        defer { finish(controller) }
        let home = controller.store.home, icon = window.icon, manager = FileManager.default
        let worker = Smoothing()
        controller.wardrobe.smoothing = worker
        var launches = 0, previous: Process?
        worker.configure = { child in
            expect(previous?.isRunning != true, "only one helper at a time")
            previous = child
            launches += 1
        }
        func shape(_ arm: Int, hat: Bool = false) -> CGImage {
            let pen = CGContext(data: nil, width: 184, height: 210, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pen.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1))
            pen.fill(CGRect(x: 35, y: 10, width: 92, height: 146))
            pen.fill(CGRect(x: 126, y: 52 + 7 * arm, width: 45, height: 18))
            if hat { pen.fill(CGRect(x: 52, y: 155, width: 60, height: 30)) }
            return pen.makeImage()!
        }
        let drawings = (0..<7).map { shape($0) }
        try SpriteSheet.write([(shape(0), 1)], to: home.icon.appending(path: "blue.rest.png"))
        try SpriteSheet.write([(shape(3), 1)], to: home.icon.appending(path: "other.png"))
        try SpriteSheet.write(SpriteSheet.sequence(drawings, for: .done), to: home.icon.appending(path: "wave.png"))
        try SpriteSheet.write(drawings.map { ($0, 0.6) }, to: home.icon.appending(path: "long.png"))
        try SpriteSheet.write(SpriteSheet.restingSequence((0..<7).map { shape($0, hat: true) }), to: home.icon.appending(path: "hat.rest.png"))
        try SpriteSheet.write([(shape(2, hat: true), 1)], to: home.icon.appending(path: "cap.png"))
        func originals() throws -> [String: Data] {
            let files = try manager.contentsOfDirectory(at: home.icon, includingPropertiesForKeys: nil)
            return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        let before = try originals()
        prefs.add(Persona(name: "Blue", file: "blue.rest.png", poses: ["done": "wave.png", "leaving": "long.png", "held": "wave.png", "diwali": "wave.png"]))
        prefs.add(Persona(name: "Other", file: "other.png", poses: ["done": "wave.png"]))
        prefs.become("Blue")
        prefs.wrapsUp = false
        let day = Due(text: "2026-12-23")!.date(calendar: controller.store.calendar)
        controller.start(now: day)
        icon.setMoving(true)
        await eventually("the resting figure is ready") { icon.art.contents != nil && icon.art.animation(forKey: "frames") != nil }
        func job(_ pose: Pose?, outfit: String? = nil) -> SmoothJob {
            SmoothJob(root: home.root, idle: prefs.iconFile!, outfit: outfit, move: pose.flatMap { prefs.poses[$0.rawValue] }, pose: pose?.rawValue, size: prefs.iconSize, cartoon: false, background: "keep")
        }
        let wave = job(.done), leaving = job(.leaving), held = job(.held)
        let trash = home.ready.appending(path: String(repeating: "c", count: 64) + ".plist"), keep = home.ready.appending(path: "somebody.plist")
        try manager.createDirectory(at: home.ready, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for file in [trash, keep] {
            try Data([1]).write(to: file)
            try manager.setAttributes([.modificationDate: Date.now.addingTimeInterval(-4 * 86400)], ofItemAtPath: file.path)
        }
        func play() async -> Double {
            let start = ContinuousClock.now
            controller.wardrobe.perform([.done], else: nil)
            while !window.isPerforming && ContinuousClock.now - start < .seconds(2) { await pause(1) }
            window.stage?.displayIfNeeded()
            CATransaction.flush()
            return Double((ContinuousClock.now - start) / .microseconds(1)) / 1000
        }
        let old = await play()
        expect(window.playing != nil && window.playing?.smooth == nil && !wave.exists, "the first move starts without waiting for the helper")
        window.endPerformance()
        guard !Motion.isReduced, !ProcessInfo.processInfo.isLowPowerModeEnabled else { print("    skipped smoothing because motion or power is reduced"); return }
        await eventually("a result or a failure note", seconds: 12) { wave.exists || (launches > 0 && worker.process == nil) }
        guard wave.exists else {
            if !Between.supported { print("    skipped interpolation on this Mac"); return }
            return expect(false, "the helper produced a move")
        }
        await eventually("the work ahead includes leaving and held", seconds: 60) { leaving.exists && held.exists && worker.process == nil }
        expect(!job(.diwali).exists, "a celebration waits for its day")
        expect(!manager.fileExists(atPath: trash.path) && manager.fileExists(atPath: keep.path), "only old files of our own are removed")
        let mode = try manager.attributesOfItem(atPath: wave.file.path)[.posixPermissions] as? Int
        let folderMode = try manager.attributesOfItem(atPath: home.ready.path)[.posixPermissions] as? Int
        expect(mode == 0o600 && folderMode == 0o700, "pictures are private")
        let start = footprint
        var peak = start, times = [Double]()
        for i in 0..<10 {
            times.append(await play())
            expect(window.playing?.smooth != nil, "the next time is smooth")
            if i == 0 {
                window.face(true, animated: true)
                window.speak(for: 0.2)
                expect(icon.isTurned && window.isPerforming, "turning and talking keep the same act")
            }
            await pause(70)
            peak = max(peak, footprint)
            #if DEBUG
            if i != 9 { window.endPerformance() }
            #endif
            await window.performance?.value
            expect(window.playing == nil && window.stage == nil, "the pictures are released after each performance")
            await pause(40)
        }
        await pause(300)
        print(String(format: "    ten moves, footprint in MiB before %.1f, peak %.1f, after %.1f. First picture in ms, original %.1f, ready median %.1f", start, peak, footprint, old, times.sorted()[5]))
        try Data().write(to: wave.file)
        _ = await play()
        expect(window.playing != nil && window.playing?.smooth == nil, "a broken file still lets the move play")
        window.endPerformance()
        await eventually("the damaged file is replaced") { wave.exists && worker.process == nil }
        controller.wardrobe.perform([.leaving], else: nil)
        await eventually("a long goodbye") { window.playing?.smooth != nil }
        if let picture = window.stage?.picture, let first = picture.animation(forKey: "act"), let end = picture.animation(forKey: "end"), let body = picture.animation(forKey: "body") {
            expect(picture.animation(forKey: "again") == nil && body.repeatCount == 1, "nobody goes home twice")
            expect(abs(end.beginTime + end.duration - first.beginTime - 3.4) < 0.001, "the whole goodbye fits into 3.4 seconds")
        } else { expect(false, "all parts are handed over together") }
        window.endPerformance()
        icon.press(at: CGPoint(x: 400, y: 300), time: ProcessInfo.processInfo.systemUptime)
        var way = 0.0
        while window.playing?.smooth == nil, way < 200 {
            way += 1
            icon.drag(to: CGPoint(x: 400 + way.truncatingRemainder(dividingBy: 100) * 2, y: 300 + way), at: ProcessInfo.processInfo.systemUptime)
            await pause(12)
        }
        expect(window.playing?.smooth != nil, "held starts with the movement")
        expect(window.performance == nil, "held goes on while he is on the way")
        if let line = window.playing?.smooth?.timeline {
            let out = line.first.filter { $0.picture.from == 0 && $0.picture.sixteenth > 0 }, seconds = out.map(\.seconds).reduce(0, +)
            expect(out.count >= 7 && (0.1...0.3).contains(seconds), "his arms and legs take their time to get there", "\(out.count) pictures in \(seconds) s")
        }
        func carry(_ steps: Int) async {
            for _ in 0..<steps {
                way += 1
                icon.drag(to: CGPoint(x: 400 + way.truncatingRemainder(dividingBy: 100) * 2, y: 300 + way), at: ProcessInfo.processInfo.systemUptime)
                await pause(12)
            }
        }
        await carry(35)
        icon.release(clicks: 1, at: 3)
        icon.land()
        await eventually("release ends the loop in the middle") { !window.isPerforming }
        expect(window.isSettling && icon.isAway && window.stage?.picture.animation(forKey: "end") != nil && window.stage?.picture.animation(forKey: "again") == nil, "and he goes back the way he came")
        // Taken again at that moment
        let stage = window.stage
        icon.press(at: CGPoint(x: 400, y: 300), time: ProcessInfo.processInfo.systemUptime)
        way = 0
        while !window.isPerforming, way < 200 {
            way += 1
            icon.drag(to: CGPoint(x: 400 + way.truncatingRemainder(dividingBy: 100) * 2, y: 300 + way), at: ProcessInfo.processInfo.systemUptime)
            await pause(12)
        }
        expect(window.isPerforming && !window.isSettling && window.stage != nil, "taken again meanwhile, he flies again", "the same stage: \(window.stage === stage)")
        icon.release(clicks: 1, at: 3)
        icon.land()
        await eventually("then he stands there") { window.stage == nil && !icon.isAway && !window.isSettling }
        // Something to say when he lands. The room he takes in the air is no reason to keep away from him.
        controller.say(SpeechNote(title: "Hello", text: "There", lasts: 60))
        await eventually("he says it") { controller.bubble?.isVisible == true }
        await pause(100)
        func away() -> CGPoint { controller.bubble.map { CGPoint(x: $0.frame.midX - window.frame.midX, y: $0.frame.minY - window.frame.minY) } ?? .zero }
        let usual = away()
        let here = CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY)
        icon.press(at: here, time: ProcessInfo.processInfo.systemUptime)
        var turn = 0.0
        while !window.isPerforming || turn < 60, turn < 200 {
            turn += 1
            icon.drag(to: CGPoint(x: here.x + sin(turn / 10) * 60, y: here.y + 8), at: ProcessInfo.processInfo.systemUptime)
            await pause(12)
        }
        icon.drag(to: CGPoint(x: here.x, y: here.y), at: ProcessInfo.processInfo.systemUptime)
        icon.release(clicks: 1, at: ProcessInfo.processInfo.systemUptime + 1)
        await eventually("he says it again once he is down") { !icon.isHeld && controller.bubble?.isVisible == true }
        await eventually("(and stands)") { window.stage == nil }
        await pause(100)
        expect(abs(away().y - usual.y) < 12, "as close to him as before", "\(usual) and \(away())")
        controller.dismissAll()
        worker.delay = .milliseconds(80)
        prefs.iconSize += 8
        let larger = job(.done)
        await eventually("a new size gets new pictures", seconds: 12) { larger.exists }
        expect(wave.exists && larger.name != wave.name, "the old size is still there")
        controller.wardrobe.become("Other")
        let other = job(.done)
        await eventually("the new character has its own return", seconds: 12) { other.exists }
        expect(other.name != larger.name, "the resting figure matters")
        worker.delay = .seconds(20)
        prefs.poses["christmas.rest"] = "hat.rest.png"
        func breathes() -> Bool { abs((icon.art.animation(forKey: "frames")?.duration ?? 0) - Resting.length) < 0.01 }
        await eventually("the outfit starts with breathing") { icon.outfitExtent != nil && breathes() }
        let hat = job(nil, outfit: "hat.rest.png"), dressed = icon.art
        func news(_ title: String) async {
            controller.announce([controller.store.happen(title)])
            await eventually(title) { window.isPerforming }
        }
        await eventually("the new character has come in") { !window.isPerforming }
        func drawn() -> Bool {
            guard let act = window.playing else { return false }
            return act.smooth == nil && act.frames.durations == Resting.gesture.map(\.seconds) && Set(act.frames.images.map(ObjectIdentifier.init)).count == 4
        }
        await news("Before the helper has finished")
        expect(drawn(), "four drawings play without waiting")
        let hold = try Act.load(home.icon.appending(path: "wave.png"), pose: .held, size: prefs.iconSize, scale: 2, takingOverFrom: icon.stance)
        window.perform(hold, rounds: nil)
        await eventually("the festive gesture is ready", seconds: 14) { hat.exists && worker.process == nil }
        expect(window.playing?.frames.images.first === hold.frames.images.first && breathes(), "finishing changes neither the move nor the loop")
        window.endPerformance()
        await news("After the helper has finished")
        let layer = window.stage?.picture
        expect(window.playing?.smooth?.timeline == .gesture && layer?.animation(forKey: "act")?.repeatCount == 1 && layer?.animation(forKey: "body") == nil, "the film plays once without a hop")
        if let act = window.playing {
            expect(act.frame == icon.art.frame && act.foot == CGPoint(x: icon.stance.middle - icon.size / 2, y: icon.stance.bottom - icon.size / 2), "the film stands where the outfit stood")
        }
        await window.performance?.value
        expect(window.playing == nil && breathes(), "the film goes away and the breaths stay")
        try Data().write(to: hat.file)
        await news("A damaged gesture")
        expect(drawn(), "the drawings take over for one performance")
        window.endPerformance()
        await eventually("the helper replaces the damaged gesture", seconds: 14) { hat.exists && worker.process == nil && hat.read()?.smooth != nil }
        worker.delay = .milliseconds(80)
        prefs.poses.removeValue(forKey: "christmas.rest")
        prefs.poses["christmas"] = "cap.png"
        await eventually("an outfit without a gesture just breathes") { icon.art !== dressed && icon.outfitExtent != nil && breathes() }
        expect(!job(nil, outfit: "cap.png").exists, "no gesture invented")
        prefs.motion = .never
        await pause(200)
        await eventually("turning motion off stops work") { worker.process == nil }
        let worker2 = Smoothing()
        var attempts = 0
        worker2.configure = { child in
            attempts += 1
            child.executableURL = URL(filePath: "/bin/sleep")
            child.arguments = ["20"]
        }
        var failure = other
        failure.size = 137
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home.ready.path)
        worker2.request(failure)
        await pause(150)
        expect(attempts == 0, "an unwritable folder never starts a helper")
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.ready.path)
        worker2.request(failure)
        await eventually("the test helper is running") { worker2.process?.isRunning == true }
        if let child = worker2.process { kill(child.processIdentifier, SIGKILL) }
        await eventually("a killed helper leaves a note") { worker2.process == nil && manager.fileExists(atPath: failure.note.path) }
        worker2.request(failure)
        await pause(150)
        expect(attempts == 1, "no crash loop")
        failure.size += 1
        worker2.timeout = .milliseconds(200)
        worker2.request(failure)
        await eventually("a hung helper is killed") { attempts == 2 && worker2.process == nil && manager.fileExists(atPath: failure.note.path) }
        failure.size += 1
        worker2.configure = { child in
            child.executableURL = URL(filePath: "/bin/sh")
            child.arguments = ["-c", "kill -KILL $$"]
        }
        worker2.request(failure)
        await eventually("a helper that dies on its own also leaves a note") { worker2.process == nil && manager.fileExists(atPath: failure.note.path) }
        expect(!manager.fileExists(atPath: failure.crash.path), "being stopped is not a crash")
        failure.size += 1
        worker2.configure = { child in
            attempts += 1
            child.executableURL = URL(filePath: "/bin/sh")
            // Ends it like a crash, but leaves no report on this Mac.
            child.arguments = ["-c", "kill -USR1 $$"]
        }
        worker2.request(failure)
        await eventually("a crash is noted for all of them") { worker2.process == nil && manager.fileExists(atPath: failure.crash.path) }
        let crashed = attempts
        for _ in 0..<3 { failure.size += 1; worker2.request(failure) }
        await pause(300)
        expect(attempts == crashed && worker2.process == nil, "so the others are not even started")
        try manager.removeItem(at: failure.crash)
        failure.size += 1
        worker.configure = { child in child.executableURL = URL(filePath: "/bin/sleep"); child.arguments = ["20"] }
        worker.request(failure)
        await eventually("working at quit") { worker.process?.isRunning == true }
        controller.stop()
        await eventually("quit leaves no child and allows a later try") { worker.process == nil && !manager.fileExists(atPath: failure.note.path) }
        expect(try originals() == before, "every original is unchanged")
    }
}
