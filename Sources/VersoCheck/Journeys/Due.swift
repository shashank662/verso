import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// What is due is really seen, whatever else is going on.
    static func due() async throws {
        func fresh(_ home: Home? = nil) async throws -> Controller {
            let controller = try await makeController(demo: false, at: home)
            controller.prefs.usesBubble = true
            if home == nil { controller.prefs.wrapsUp = false }
            controller.start()
            await controller.refreshPermission()
            return controller
        }
        var minutes = 0.0
        func ring(_ controller: Controller, _ title: String) async -> Bool {
            minutes += 2
            let soon = Date.now.addingTimeInterval(minutes * 60)
            controller.store.addReminder(title: title, due: Due(soon, hasTime: true, calendar: controller.store.calendar))
            controller.lookAtClock(now: soon.addingTimeInterval(1))
            await pause(500)
            guard let bubble = controller.bubble, bubble.isVisible else { return false }
            return Hands(window: bubble).find(title) != nil
        }

        var controller = try await fresh()
        controller.toggleCapture(); await pause(400)
        if let window = controller.capture { await Hands(window: window).type("Half a thought") }
        expect(await !ring(controller, "Take the bread out"), "whoever is typing isn’t interrupted")
        controller.hasKeyboard = { _ in false }
        _ = await ring(controller, "Water the plants")
        expect(controller.bubble?.isVisible == true && controller.capture?.isOpen == false, "left open for something else, it makes way for a reminder")
        expect(controller.notes.map(\.title) == ["Take the bread out", "Water the plants"], "and the one that waited comes first", "\(controller.notes.map(\.title))")
        controller.toggleCapture(); await pause(400)
        expect(controller.model.captureDraft == "Half a thought", "and keeps what was written", controller.model.captureDraft)
        finish(controller)

        // Due in the middle of a word, and then somebody goes on somewhere else.
        controller = try await fresh()
        controller.toggleCapture(); await pause(400)
        expect(await !ring(controller, "Take the bread out"), "(waiting)")
        controller.hasKeyboard = { _ in false }
        controller.model.isChoosing = true
        controller.capture?.onResignKey?()
        await pause(400)
        expect(controller.capture?.isOpen == true, "its own dialog may have the keyboard")
        controller.model.isChoosing = false
        await eventually("it comes when the dialog is gone and nobody is back") { controller.bubble?.isVisible == true && controller.capture?.isOpen == false }
        controller.notes.forEach(controller.dismiss)
        controller.hasKeyboard = { _ in true }
        controller.toggleCapture(); await pause(400)
        expect(await !ring(controller, "Water the plants"), "(waiting again)")
        controller.hasKeyboard = { _ in false }
        controller.capture?.onResignKey?()
        await eventually("it comes as soon as they are gone") { controller.bubble?.isVisible == true && controller.capture?.isOpen == false }
        finish(controller)

        // A voice note is running and a reminder is waiting. The keyboard only comes with the shortcut.
        controller = try await fresh()
        var key: NSWindow?
        controller.giveKeyboard = { key = $0 }
        controller.hasKeyboard = { key === $0 }
        controller.voice.state = .recording(since: .now); controller.voice.onChange(true)
        await pause(300)
        _ = await ring(controller, "Take the bread out")
        controller.toggleCapture(); await pause(400)
        expect(controller.capture?.isOpen == true, "quick capture opens while something is recorded and something is due")
        key = nil
        controller.capture?.onResignKey?(); await pause(300)
        expect(controller.capture?.isOpen == true, "and doesn’t make way for the recorder")
        controller.voice.state = .idle; controller.voice.onChange(false)
        await eventually("but for the reminder, once that has ended") { controller.capture?.isOpen == false && controller.bubble?.isVisible == true }
        controller.voice.cancel(); finish(controller)

        controller = try await fresh()
        controller.announce([controller.store.happen("Something from this morning", .warning)])
        await pause(300)
        expect(await ring(controller, "Call Anna"), "a reminder goes in front of old news")
        expect(controller.notes.count == 2, "which waits behind it", "\(controller.notes.map(\.title))")
        controller.say(SpeechNote(title: "Voice note saved", lasts: 60))
        _ = await ring(controller, "Water the plants")
        expect(controller.notes.map(\.title) == ["Voice note saved", "Call Anna", "Water the plants", "Something from this morning"], "a passing remark isn’t put off", "\(controller.notes.map(\.title))")
        finish(controller)

        // The question of the evening.
        func asks(_ controller: Controller) -> Bool { controller.notes.contains(where: \.isWrapUp) }
        func half(_ controller: Controller) {
            let project = controller.store.projects[0].id
            _ = controller.store.addIssue(title: "Half done", project: project, column: controller.store.columns(of: project)[1].id)
        }
        let calendar = controller.store.calendar
        func at(_ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: hour, minute: minute))! }
        controller = try await fresh()
        (controller.prefs.wrapsUp, controller.prefs.wrapUpMinutes) = (true, 19 * 60)
        half(controller)
        controller.wrapUp(now: at(15))
        controller.lookAtClock(now: at(15, 1))
        expect(asks(controller), "somebody can wrap up in the afternoon")
        controller.notes.first(where: \.isWrapUp)?.choices.first?.press { controller.notes.first(where: \.isWrapUp).map(controller.dismiss) }
        controller.lookAtClock(now: at(19))
        expect(!asks(controller), "and be done for today")
        controller.prefs.wrappedUpDay = ""
        controller.wrapUp(now: at(15))
        controller.notes.first(where: \.isWrapUp).map(controller.dismiss)
        controller.lookAtClock(now: at(19))
        expect(asks(controller), "or only look, and is asked in the evening all the same")
        controller.notes.first(where: \.isWrapUp).map(controller.dismiss)
        // Put off at three, nothing open at a quarter past, and something again at four.
        controller.prefs.wrappedUpDay = ""
        for item in controller.model.openToday(at: at(15)) { controller.model.finish(item) }
        controller.prefs.wrapUpSnooze = at(15, 15)
        controller.lookAtClock(now: at(15, 15))
        expect(!asks(controller) && controller.wrapUpSnooze == nil, "nothing to ask in the afternoon")
        half(controller)
        controller.lookAtClock(now: at(19))
        expect(asks(controller), "doesn’t settle the evening")
        controller.notes.first(where: \.isWrapUp).map(controller.dismiss)
        controller.lookAtClock(now: at(19, 5))
        expect(!asks(controller), "once")
        controller.wrapUp(now: at(20))
        controller.lookAtClock(now: at(23, 59).addingTimeInterval(120))
        expect(!asks(controller), "and not into the next day")
        finish(controller)

        // Put off on a Saturday, with the lock screen in use. Somebody asked for it, but the screen isn’t lit for it.
        controller = try await fresh()
        var lit = 0
        controller.lightUp = { lit += 1 }
        (controller.prefs.wrapsUp, controller.prefs.tellsWhenLocked, controller.prefs.wrapUpMinutes) = (true, true, 19 * 60)
        half(controller)
        let saturday = at(20).addingTimeInterval(3 * 86400)
        controller.prefs.wrapUpSnooze = saturday
        controller.lookAtClock(now: saturday)
        expect(asks(controller) && lit == 0, "what was put off comes on a day off too, and leaves the screen dark", "\(lit)")
        finish(controller)

        // Before its time and after it: put off, or not answered yet, and then Verso is updated.
        for minutes in [23 * 60 + 59, 0] {
            for isPutOff in [true, false] where isPutOff || minutes == 0 {
                controller = try await fresh()
                (controller.prefs.wrapsUp, controller.prefs.wrapUpMinutes) = (true, minutes)
                half(controller)
                controller.wrapUp()
                if isPutOff { controller.notes.first(where: \.isWrapUp)?.choices.last?.press { controller.notes.first(where: \.isWrapUp).map(controller.dismiss) } }
                expect(asks(controller) != isPutOff, "it can be put off")
                let home = controller.store.home, until = controller.wrapUpSnooze ?? .now
                controller.stop()
                for window in [controller.iconWindow, controller.bubble].compactMap({ $0 }) { window.orderOut(nil) }
                controller = try await fresh(home)
                // Right after midnight it takes a few minutes.
                let time = isPutOff ? until : controller.wrapUpSnooze ?? until
                if isPutOff { controller.lookAtClock(now: time.addingTimeInterval(-60)); expect(!asks(controller), "not before the time") }
                controller.lookAtClock(now: time.addingTimeInterval(1))
                expect(asks(controller) == calendar.isDate(time.addingTimeInterval(1), inSameDayAs: .now), "and then it is back, evening at \(minutes), put off \(isPutOff)")
                finish(controller)
            }
        }
        // It can be there for hours. What comes due meanwhile goes first.
        controller = try await fresh()
        half(controller)
        controller.wrapUp()
        expect(await ring(controller, "Call Anna") && asks(controller), "a reminder doesn’t wait behind the question")
        finish(controller)

        let (panel, hands) = try await open(.ideas)
        panel.store.addIdea("A garden with a pond")
        for number in 1...60 { panel.store.addIdea("Thought \(number)") }
        await pause(300)
        expect(await hands.click("Today"), "a section can be folded")
        await eventually("(it is)") { hands.find("Thought 60") == nil }
        panel.model.findIdea = panel.store.ideas.first { $0.body.hasPrefix("A garden") }?.id
        await eventually("what is looked for is unfolded, and in sight") { hands.find("A garden with a pond").map { hands.window.frame.contains($0.frame) } == true }
        finish(panel)
    }
}
