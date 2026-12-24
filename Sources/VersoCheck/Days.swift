import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Christmas, Diwali and the others.
    static func days() async throws {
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
