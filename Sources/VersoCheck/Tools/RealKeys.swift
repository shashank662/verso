import AppKit
@testable import VersoCore
@testable import VersoUI

/// The one test that really takes the keyboard, for about two seconds. It waits until nobody has touched the Mac for a
/// while, and gives up at once if somebody does.
@MainActor
enum RealKeys {
    static func idle() -> Double {
        [CGEventType.keyDown, .leftMouseDown, .mouseMoved, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    static func run(minutes: Double) async throws {
        let controller = try await makeController(demo: false)
        controller.giveKeyboard = { $0.makeKey() }
        controller.start()
        let end = Date.now.addingTimeInterval(minutes * 60)
        while idle() < 25 || !Presence.isHere() {
            guard Date.now < end else { print("nobody was away long enough, not tested"); return }
            try await Task.sleep(for: .seconds(2))
        }
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func press(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async {
            guard idle() > 5, let window = NSApp.keyWindow else { return }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) { NSApp.postEvent(event, atStart: false) }
            }
            await pause(25)
        }
        if NSApp.isActive { NSApp.deactivate(); await pause(200) }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let model = controller.model
        controller.showPanel(.ideas)
        await pause(250)
        Drive.expect(controller.panel?.isKeyWindow == true, "the panel really has the keyboard")
        // What counts is whose menus are up. Whoever has the keyboard also believes to be active for that time.
        Drive.expect(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front, "and the app in front stays in front",
                     "in front before: \(front ?? "none"), now: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
        for (character, code) in [("h", 4), ("i", 34)] as [(String, UInt16)] { await press(character, code) }
        Drive.expect(model.ideaDraft == "hi", "real keys arrive", model.ideaDraft)
        await press("a", 0, .command); await press("y", 16)
        Drive.expect(model.ideaDraft == "y", "⌘A selects everything", model.ideaDraft)
        await press("\r", 36)
        await pause(80)
        Drive.expect(controller.store.ideas.first?.body.lowercased() == "y", "Return saves")
        for character in ["o", "k"] { await press(character, 31) }
        controller.closePanel()
        // While it still shrinks back into the figure, whatever is typed belongs to the app in front again.
        Drive.expect(NSApp.keyWindow == nil && controller.panel?.isVisible == true, "closing gives the keyboard back at once")
        await pause(60)
        controller.showPanel(); await pause(250)
        await press("!", 18)
        Drive.expect(model.ideaDraft == "ok!", "reopening continues behind the unfinished text", model.ideaDraft)
        await press("3", 20, .command); await pause(60)
        Drive.expect(model.tab == .reminders, "⌘3 switches tabs")
        await press("\u{1B}", 53); await pause(80)
        Drive.expect(controller.panel?.isOpen == false, "Escape closes the panel")
        Drive.expect(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front, "everything is as it was")
        controller.stop()
        try? FileManager.default.removeItem(at: controller.store.home.root)
        print("real keyboard: \(Drive.checks) checks, \(Drive.failures) failed")
    }
}
