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

        controller = try await fresh()
        controller.announce([controller.store.happen("Something from this morning", .warning)])
        await pause(300)
        expect(await ring(controller, "Call Anna"), "a reminder goes in front of old news")
        expect(controller.notes.count == 2, "which waits behind it", "\(controller.notes.map(\.title))")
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
        controller.notes.first(where: \.isWrapUp).map(controller.dismiss)
        controller.lookAtClock(now: at(19))
        expect(asks(controller), "and is asked in the evening all the same")
        controller.notes.first(where: \.isWrapUp).map(controller.dismiss)
        controller.lookAtClock(now: at(19, 5))
        expect(!asks(controller), "once")
        controller.wrapUp(now: at(20))
        controller.lookAtClock(now: at(23, 59).addingTimeInterval(120))
        expect(!asks(controller), "and not into the next day")
        finish(controller)

        // Put off, and then Verso is updated.
        controller = try await fresh()
        controller.prefs.wrapsUp = true
        half(controller)
        controller.wrapUp()
        controller.notes.first(where: \.isWrapUp)?.choices.last?.press { controller.notes.first(where: \.isWrapUp).map(controller.dismiss) }
        let until = controller.wrapUpSnooze, home = controller.store.home
        expect(until != nil && !asks(controller), "it can be put off")
        controller.stop()
        for window in [controller.iconWindow, controller.bubble].compactMap({ $0 }) { window.orderOut(nil) }
        controller = try await fresh(home)
        expect(controller.wrapUpSnooze.map { abs($0.timeIntervalSince(until ?? .distantPast)) < 1 } == true, "which survives a restart")
        if let until, calendar.isDate(until, inSameDayAs: .now), calendar.isWorkday(.now) {
            controller.lookAtClock(now: until.addingTimeInterval(1))
            expect(asks(controller), "and then it is back")
        }
        finish(controller)

        let (panel, hands) = try await open(.ideas)
        panel.store.addIdea("A garden with a pond")
        await pause(300)
        expect(await hands.click("Today"), "a section can be folded")
        await eventually("(it is)") { hands.find("A garden with a pond") == nil }
        panel.model.findIdea = panel.store.ideas.first?.id
        await eventually("what is looked for is unfolded") { hands.find("A garden with a pond") != nil }
        finish(panel)
    }
}
