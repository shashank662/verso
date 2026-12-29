import AppKit
@testable import VersoCore
@testable import VersoUI

/// The one test that really takes the keyboard, for about ten seconds. It waits until nobody has touched the Mac for a
/// while, and gives up at once if somebody does.
@MainActor
enum RealKeys {
    static func idle() -> Double {
        [CGEventType.keyDown, .leftMouseDown, .mouseMoved, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    /// Asks macOS itself. What NSWorkspace says is out of date in a process that never becomes the active one. macOS now and then puts
    /// the test itself in front, which it never does with the app. That says nothing, so it doesn’t count.
    private static func lsappinfo(_ question: String...) -> String {
        let ask = Process(), answer = Pipe()
        ask.executableURL = URL(filePath: "/usr/bin/lsappinfo")
        (ask.arguments, ask.standardOutput) = (question, answer)
        guard (try? ask.run()) != nil else { return "" }
        return String(decoding: answer.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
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
        /// As fast as a quick hand. After every letter the window has to be there and to have the keyboard. All other tests only pretend that it has.
        func write(_ text: String, in name: String, _ window: @escaping () -> NSWindow?, _ isOpen: @escaping () -> Bool) async {
            let codes: [Character: UInt16] = ["a": 0, "g": 5, "t": 17, "w": 13, "r": 15, "b": 11, "d": 2, "e": 14, "i": 34, "k": 40, "l": 37, "m": 46, "n": 45, "o": 31, "v": 9, " ": 49]
            let place = window()?.frame
            for (count, letter) in text.enumerated() {
                await press(String(letter), codes[letter] ?? 0)
                await pause(110)
                guard isOpen(), window()?.isKeyWindow == true else {
                    Drive.expect(false, "\(name): stays, with the keyboard", "after “\(text.prefix(count + 1))”: open \(isOpen()), keyboard \(window()?.isKeyWindow == true)")
                    return
                }
            }
            Drive.expect(true, "\(name): stays, with the keyboard")
            Drive.expect(window()?.frame == place, "\(name): nothing moves", "\(place ?? .zero) → \(window()?.frame ?? .zero)")
        }
        if NSApp.isActive { NSApp.deactivate(); await pause(200) }
        let front = lsappinfo("front")
        let model = controller.model, own = lsappinfo("find", "pid=\(getpid())").prefix { $0 != "\"" }.dropLast() + ":"
        controller.showPanel(.ideas)
        await pause(250)
        Drive.expect(controller.panel?.isKeyWindow == true, "the panel really has the keyboard")
        // What counts is whose menus are up. Whoever has the keyboard also believes to be active for that time.
        Drive.expect([front, String(own)].contains(lsappinfo("front")), "and the app in front stays in front",
                     "in front before: \(front)")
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

        let store = controller.store
        func shown(_ window: NSWindow?) -> String { (window?.firstResponder as? NSTextView)?.string ?? "no cursor" }
        // The shortcut for doing something, left again with nothing done, and then the other windows. The cursor has to be in them.
        controller.toggleDoing(); await pause(500)
        await write("mo", in: "doing something", { controller.doing }, { controller.doing?.isOpen == true })
        await press("\u{1B}", 53); await pause(60)
        controller.toggleCapture(); await pause(700)
        await write("line one", in: "quick capture, right after doing something", { controller.capture }, { controller.capture?.isOpen == true })
        Drive.expect(shown(controller.capture) == "line one" && model.captureDraft == "line one", "the letters arrive", "\(shown(controller.capture)), \(model.captureDraft)")
        await press("z", 6, .command); await pause(200)
        Drive.expect(shown(controller.capture) == model.captureDraft, "⌘Z: what is shown is what is kept", "\(shown(controller.capture).debugDescription), \(model.captureDraft.debugDescription)")
        model.captureDraft = ""; await press("\u{1B}", 53); await pause(60)
        model.ideaDraft = ""; controller.showPanel(.ideas); await pause(500)
        await write("line two", in: "the main window, right after quick capture", { controller.panel }, { controller.panel?.isOpen == true })
        Drive.expect(shown(controller.panel) == "line two" && model.ideaDraft == "line two", "the letters arrive", "\(shown(controller.panel)), \(model.ideaDraft)")
        model.ideaDraft = ""; await press("\u{1B}", 53); await pause(500)
        controller.toggleCapture(); await pause(700)
        await write("line one", in: "quick capture", { controller.capture }, { controller.capture?.isOpen == true })
        await press("\r", 36); await pause(150)
        Drive.expect(store.ideas.contains { $0.body.lowercased() == "line one" } && controller.capture?.isOpen == false, "quick capture: Return saves and closes", "\(store.ideas.count)")

        _ = store.addIssue(title: "Milk in the blue bin", project: store.projects[0].id)
        controller.toggleDoing(); await pause(700)
        await write("gard", in: "doing something, for ⌘Z", { controller.doing }, { controller.doing?.isOpen == true })
        await press("z", 6, .command); await pause(200)
        Drive.expect(shown(controller.doing) == model.doing.text, "⌘Z: what is shown is what is kept", "\(shown(controller.doing).debugDescription), \(model.doing.text.debugDescription)")
        await press("\u{1B}", 53); await pause(500)
        controller.toggleDoing(); await pause(700)
        await write("done milk", in: "doing something", { controller.doing }, { controller.doing?.isOpen == true })
        Drive.expect(model.doing.verb == .done && model.doing.text == "milk", "doing something: the letters arrive", "\(model.doing.text)")
        await press("\r", 36); await pause(200)
        Drive.expect(store.issues.first { $0.title == "Milk in the blue bin" }?.completedAt != nil && controller.doing?.isOpen == false, "doing something: Return ticks it off")
        // From one of the windows straight into the next, as somebody does who took the wrong one.
        controller.showPanel(.ideas); await pause(250)
        controller.toggleDoing(); await pause(500)
        await write("move", in: "doing something after the main window", { controller.doing }, { controller.doing?.isOpen == true })
        await press("\u{1B}", 53); await pause(150)
        Drive.expect(controller.doing?.isOpen == false, "doing something: Escape closes it")

        await model.notebook.ready()
        model.notebook.change { $0.enabled = true; $0.readsPictures = false }
        try await model.notebook.clips?.add(text: "Bold plans for Friday", app: "Notes", bundleID: "com.apple.Notes")
        await pause(300)
        controller.toggleClipboard(); await pause(400)
        if controller.clipboard.open {
            await write("bold", in: "the clipboard", { controller.clipboard.panel }, { controller.clipboard.open })
            Drive.expect(controller.clipboard.query == "bold", "the clipboard: the letters arrive", controller.clipboard.query)
            await press("\u{1B}", 53); await pause(150)
            Drive.expect(!controller.clipboard.open, "the clipboard: Escape closes it")
        } else { print("the clipboard didn’t open, not tested") }
        Drive.expect(NSApp.keyWindow == nil && [front, String(own)].contains(lsappinfo("front")), "everything is as it was")
        controller.stop()
        try? FileManager.default.removeItem(at: controller.store.home.root)
        print("real keyboard: \(Drive.checks) checks, \(Drive.failures) failed")
    }
}
