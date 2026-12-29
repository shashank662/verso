import AppKit
@testable import VersoCore
@testable import VersoUI

/// A manual check of the private calls. One invisible point, never the figure or any other app window.
@MainActor
func sky() throws {
    typealias Destroy = @convention(c) (Int32, UInt64) -> Int32
    guard let sky = SkyLight.shared, let destroy = SkyLight.symbol("SLSSpaceDestroy", as: Destroy.self) else { throw CheckProblem("SkyLight unavailable") }
    let point = FloatingPanel(size: CGSize(width: 1, height: 1))
    point.takesKeys = false
    point.alphaValue = 0
    point.ignoresMouseEvents = true
    point.canBecomeVisibleWithoutLogin = true
    point.orderFrontRegardless()
    defer {
        point.close()
        if sky.space != 0 { _ = destroy(sky.connection, sky.space) }
    }
    guard sky.lift(point) else { throw CheckProblem("The window isn’t above the lock screen") }
    print("sky: the window is above the lock screen")
}

extension Drive {
    static func locked() async throws {
        try await lockedNotes()
        try await interruptedDrags()
        let controller = try await makeController(demo: false), prefs = controller.prefs, home = controller.store.home
        let original = controller.iconWindow, icon = original.icon, screen = NSScreen.screens[0]
        let lock = controller.lockScreen, workspace = NotificationCenter()
        defer { Motion.reducedForTests = nil; finish(controller) }
        Motion.reducedForTests = false
        // Keep even the wake messages inside this one test.
        lock.workspace = workspace
        lock.isLocked = { true }
        var lifted: [IconWindow] = []
        lock.lift = { window in
            expect(window !== original && window.isVisible && window.windowNumber > 0, "only a numbered double is lifted")
            lifted.append(window)
            return true
        }
        func visible() -> [IconWindow] { NSApp.windows.compactMap { $0 as? IconWindow }.filter { $0 !== original && $0.isVisible } }
        func badge(_ view: IconView) -> CALayer? { view.layer?.sublayers?.first { $0.sublayers?.first is CATextLayer } }
        func day(_ n: Int) -> Date { Due(text: "2026-12-\(n)")!.date(calendar: controller.store.calendar) }
        func drawing(_ height: CGFloat) -> CGImage { Sheets.draw(1, 1, count: 1, size: CGSize(width: 140, height: 160), backdrop: .clear, tall: height) }
        try FileManager.default.createDirectory(at: home.icon, withIntermediateDirectories: true)
        try SpriteSheet.write([(drawing(0.7), 1)], to: home.icon.appending(path: "blue.rest.png"))
        try SpriteSheet.write([(drawing(0.8), 1)], to: home.icon.appending(path: "hat.png"))
        prefs.add(Persona(name: "Blue", file: "blue.rest.png", poses: ["christmas": "hat.png"]))
        prefs.become("Blue")
        prefs.iconOpacity = 0.53
        prefs.wrapsUp = false
        prefs.panelSize = Preferences.smallestPanel
        controller.start(now: day(18))
        prefs.iconSize = 88
        await eventually("the sheet faces in from the right") { icon.size == 88 && icon.isTurned && original.frame.midX > screen.frame.midX }
        controller.lockChanged(true)
        expect(!prefs.staysWhenLocked && lifted.isEmpty && visible().isEmpty, "off to start with")
        if SkyLight.shared != nil {
            controller.showPanel(.ideas, settings: true)
            guard let panel = controller.panel else { return expect(false, "Settings opened") }
            await eventually("Settings at its smallest") { !panel.isTravelling && panel.frame.size == Preferences.smallestPanel }
            let hands = Hands(window: panel)
            await hands.click("On the lock screen", role: "AXCheckBox")
            await eventually("the switch turns it on") { prefs.staysWhenLocked }
            controller.closePanel()
        } else { prefs.staysWhenLocked = true }

        for n in 1...3 { _ = try await alert(controller, "Private \(n)") }
        await eventually("three alerts on the original") { controller.model.waiting == 3 && badge(icon)?.isHidden == false }
        icon.setListening(true)
        original.perform(try Act.load(home.icon.appending(path: "hat.png"), size: icon.size, scale: 2, takingOverFrom: icon.stance), rounds: nil)
        original.speak(for: 1)
        expect(original.isPerforming && icon.isAway && icon.isTalking, "the original is busy speaking on stage")
        controller.lockChanged(true)
        controller.lockChanged(true)
        guard let copy = lifted.first else { return expect(false, "a double comes up") }
        let other = copy.icon
        func samePicture() -> Bool { icon.art.contents != nil && (icon.art.contents as AnyObject?) === (other.art.contents as AnyObject?) && other.art !== icon.art }
        expect(lifted.count == 1 && visible() == [copy] && original.isVisible, "a second lock still leaves just one double")
        expect(copy.pictureFrame == original.anchor && other.size == 88 && other.isTurned && samePicture(), "the same sheet at the same place, size and turn")
        expect(other.currentOpacity == 0.53 && other.turn.superlayer?.opacity == other.currentOpacity, "the chosen opacity reaches the picture")
        expect(Shell2.passesClicks[ObjectIdentifier(copy)] == true && copy.canBecomeVisibleWithoutLogin && !copy.takesKeys, "clicks go through and it never asks for keys")
        expect(copy.title.isEmpty && !copy.isAccessibilityElement() && !other.isAccessibilityElement(), "no title or accessible button")
        expect(badge(other)?.isHidden == true && other.layer?.sublayers?.contains { $0 is CAShapeLayer && !$0.isHidden } == false, "neither a number nor a recording ring")
        expect(!copy.isPerforming && !other.isAway && !other.isTalking && (copy.childWindows ?? []).isEmpty, "only the resting figure")
        original.endPerformance()
        icon.setListening(false)

        func breathes() -> Bool { other.art.animation(forKey: "frames") != nil && other.art.animation(forKey: "weight") != nil }
        // The real display may be off by now.
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        expect(breathes(), "Always breathes, even in an invisible test window")
        for choice in [Preferences.Motion.never, .hover] {
            prefs.motion = choice
            await eventually("holds still with \(choice)") { other.art.animationKeys()?.isEmpty != false }
            prefs.motion = .always
            await eventually("Always breathes again") { breathes() }
        }
        Motion.reducedForTests = true
        workspace.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        expect(other.art.animationKeys()?.isEmpty != false, "Reduce Motion stops it")
        Motion.reducedForTests = false
        workspace.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        expect(breathes(), "movement returns")
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        expect(!breathes(), "no movement with the display off")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        expect(breathes() && copy.isVisible, "waking to the lock screen")

        prefs.persona.isReversed = true
        await eventually("follows a turn in place") { !icon.isTurned && !other.isTurned }
        prefs.place = IconPlace(display: Placement.id(of: screen), fromRight: false, fromTop: false, x: 70, y: 120)
        let before = copy.frame
        controller.placeIcon()
        expect(copy.frame != before && copy.frame == original.frame && other.isTurned == icon.isTurned, "follows the desktop after a display change")
        controller.celebrate(now: day(23))
        await eventually("midnight brings the same outfit") { icon.outfitExtent != nil && other.outfitExtent == icon.outfitExtent && samePicture() && copy.figure == original.figure }
        controller.wardrobe.chooseSpider()
        func pins(_ layer: CALayer) -> Int { (layer.contents == nil ? 0 : 1) + (layer.sublayers ?? []).reduce(0) { $0 + pins($1) } }
        expect(icon.art is MascotLayer && other.art is MascotLayer && pins(icon.art) > 0 && pins(other.art) == pins(icon.art), "the spider takes over wearing the same pin")
        expect(!other.isTurned && other.currentOpacity == 0.53 && copy.frame == original.frame && lifted.count == 1, "still in place, with the spider’s own facing")

        var closed = false
        let token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: copy, queue: .main) { _ in
            MainActor.assumeIsolated { closed = true }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        controller.lockChanged(false)
        await pause(550)
        expect(copy.isVisible && !closed, "stays through the fade")
        await pause(300)
        expect(closed && !copy.isVisible && visible().isEmpty, "closed after seven tenths of a second")
        original.orderOut(nil)
        controller.lockChanged(true)
        expect(lifted.count == 1 && visible().isEmpty, "no stand-in for a hidden icon")
        controller.unhide()
        icon.displays = { [screen.frame] }
        let start = CGPoint(x: original.frame.midX, y: original.frame.midY)
        icon.press(at: start, time: 1)
        icon.drag(to: CGPoint(x: start.x + 80, y: start.y), at: 1.04)
        icon.release(clicks: 1, at: 1.041)
        controller.lockChanged(true)
        guard let flying = lifted.last else { return expect(false, "a double in flight") }
        expect(icon.destination != nil && original.pictureFrame != original.anchor && abs(flying.pictureFrame.minX - original.anchor.minX) <= 0.5 && flying.pictureFrame.minY == original.anchor.minY, "during a throw it stands where he will land")
        expect(flying.icon.art is MascotLayer && pins(flying.icon.art) > 0 && flying.icon.currentOpacity == 0.53, "a fresh double of the dressed spider")
        icon.land()
        controller.lockChanged(false)
        await pause(100)
        controller.lockChanged(true)
        await pause(760)
        expect(lifted.count == 2 && visible() == [flying], "locking again cancels the departure without a second window")

        let actions: [(String, () -> Void)] = [
            ("hover", { icon.point(at: true); icon.point(at: false) }),
            ("click", { icon.onClick() }),
            ("drag", { icon.onDragStart(); icon.onMoved() }),
            ("display wake", { workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil) }),
            ("wake", { workspace.post(name: NSWorkspace.didWakeNotification, object: nil) }),
            ("active session", { workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil) }),
        ]
        for (name, action) in actions {
            lock.isLocked = { true }
            controller.lockChanged(true)
            action()
            expect(visible().count == 1, "\(name) leaves the locked figure alone")
            lock.isLocked = { false }
            action()
            expect(visible().isEmpty, "\(name) catches a lost unlock")
        }
        lock.isLocked = { true }
        let lift = lock.lift, count = lifted.count
        lock.lift = { _ = lift($0); return false }
        controller.lockChanged(true)
        expect(lifted.count == count + 1 && lifted.last?.isVisible == false && visible().isEmpty && original.isVisible, "a failed lift takes only the double away")
        lock.lift = lift
        controller.lockChanged(true)
        expect(visible().count == 1, "the next lock tries again")
        prefs.staysWhenLocked = false
        await eventually("turning the switch off closes a double left behind") { visible().isEmpty }
        prefs.staysWhenLocked = true
        controller.lockChanged(true)
        expect(visible().count == 1, "on again for the next lock")
        controller.stop()
        expect(visible().isEmpty, "quitting takes it away")
        controller.lockChanged(true)
        expect(visible().isEmpty && lifted.count == count + 3, "no late lock can bring it back")
        original.orderOut(nil)
        let again = try await makeController(demo: false, at: home)
        expect(again.prefs.staysWhenLocked && again.store.setting("icon.locked") == "1", "the switch stays on across a restart")
        again.stop()
    }
    private static func lockedNotes() async throws {
        let controller = try await makeController(demo: false), prefs = controller.prefs, store = controller.store
        defer { finish(controller) }
        guard let notifier = controller.notifier as? FakeNotifier else { return expect(false, "a stand-in for macOS") }
        prefs.usesBubble = true
        prefs.wrapsUp = false
        controller.start()
        await controller.refreshPermission()
        controller.lockChanged(true)
        let off = SpeechNote(title: "Off")
        controller.say(off)
        expect(!prefs.tellsWhenLocked && notifier.locked.isEmpty, "nothing on the lock screen by default")
        controller.dismiss(off)
        prefs.tellsWhenLocked = true
        var sounds: [String] = []
        controller.playSound = { sounds.append($0) }
        let watch = store.addWatch(name: "Build", source: .hook(key: "build"), rule: .everything, paused: true) ?? 0
        guard let alert = store.record(watch, state: WatchState(), draft: AlertDraft(title: "Build done", body: "All clear", link: "")) else { return expect(false, "an alert") }
        controller.announce([alert])
        let later = Date.now.addingTimeInterval(120)
        store.addReminder(title: "Call Anna", due: Due(later, hasTime: true, calendar: store.calendar), notes: "Ask about lunch")
        controller.lookAtClock(now: later)
        controller.lookAtClock(now: later)
        expect(notifier.locked.map(\.title) == ["Build done", "Call Anna"] && notifier.locked.map(\.body) == ["All clear", "Ask about lunch"], "one copy of each, with the words from the bubble")
        expect(sounds.isEmpty && notifier.locked.allSatisfy(\.sound), "only macOS makes the sound")
        let passing = SpeechNote(title: "Saved", lasts: 3)
        controller.say(passing)
        expect(notifier.locked.count == 2, "passing remarks stay on the desktop")
        controller.dismiss(passing)
        controller.model.calendars.chosen = .work
        let mailbox = store.addWatch(name: "Mail", source: .mail(address: "anna@gmail.com", picks: MailPicks(profile: .personal)), rule: .everything, paused: true) ?? 0
        guard let letter = store.record(mailbox, state: WatchState(), draft: AlertDraft(title: "Mum", body: "Call me", link: "https://mail.google.com/mail/")) else { return expect(false, "a letter") }
        controller.announce([letter])
        expect(controller.model.isHeldBack(letter) && notifier.locked.count == 2, "no private mail at work")
        controller.model.calendars.chosen = .personal
        await eventually("private mail gets its turn while locked") { notifier.locked.last?.title == "Mum" }
        controller.lookAtClock(now: later)
        expect(notifier.locked.count == 3, "the next look does not repeat the letter")
        controller.lockChanged(false)
        expect(notifier.locked.isEmpty && controller.bubble?.isVisible == true && controller.notes.first?.title == "Build done", "unlocking leaves the original bubble")
        controller.say(SpeechNote(title: "At the desk"))
        expect(notifier.locked.isEmpty, "no copies while unlocked")
        controller.lockChanged(true)
        prefs.usesBubble = false
        controller.say(SpeechNote(title: "macOS already tells me"))
        expect(notifier.locked.isEmpty, "no extra copy when macOS tells you")
        prefs.usesBubble = true
        notifier.allowed = false
        await controller.refreshPermission()
        controller.say(SpeechNote(title: "No permission"))
        expect(notifier.locked.isEmpty, "no copies without permission")
        notifier.allowed = true
        await controller.refreshPermission()
        controller.say(SpeechNote(title: "Before sleep"))
        expect(notifier.locked.count == 1, "new notes return with permission")
        controller.sleep()
        expect(notifier.locked.count == 1, "they are still there for whoever opens the lid")
        controller.wake()
        controller.lockChanged(false)
        expect(notifier.locked.isEmpty, "until the Mac is unlocked")
        controller.lockChanged(true)
        controller.say(SpeechNote(title: "Before quitting"))
        expect(notifier.locked.count == 1, "and it goes on after waking")
        controller.stop()
        expect(notifier.locked.isEmpty, "quitting clears lock screen notifications")
    }

    private static func interruptedDrags() async throws {
        let controller = try await makeController(demo: false), icon = controller.iconWindow.icon
        defer { finish(controller) }
        controller.prefs.wrapsUp = false
        controller.start()
        let start = CGPoint(x: controller.iconWindow.pictureFrame.midX, y: controller.iconWindow.pictureFrame.midY)
        icon.press(at: start)
        icon.drag(to: CGPoint(x: start.x - 120, y: start.y + 60), at: ProcessInfo.processInfo.systemUptime)
        controller.lockChanged(true); controller.lockChanged(false)
        controller.sleep(); controller.welcomeBack()
        controller.say(SpeechNote(title: "Saved to Ideas", lasts: 1))
        guard let bubble = controller.bubble, let note = controller.notes.first else { return expect(false, "he can speak again") }
        expect(!icon.isHeld && bubble.isVisible, "losing a mouse-up doesn’t silence the figure")
        controller.bubbleDragged(note, isOver: false, hand: start)
        controller.bubbleDragged(note, isOver: false, hand: CGPoint(x: start.x - 100, y: start.y))
        controller.lockChanged(true); controller.lockChanged(false)
        expect(!bubble.isDragging && !controller.notes.isEmpty, "a lost mouse-up lets go without a flick")
        await eventually("the timer still takes the message away") { controller.notes.isEmpty }
    }

}
