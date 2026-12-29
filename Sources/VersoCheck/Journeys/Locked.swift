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
        try await lockedAtSeven()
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
    /// While the Mac is locked, the lock screen shows just what is waiting right now.
    private static func lockedNotes() async throws {
        let controller = try await makeController(demo: false), prefs = controller.prefs, store = controller.store
        defer { finish(controller) }
        guard let notifier = controller.notifier as? FakeNotifier else { return expect(false, "a stand-in for macOS") }
        func shown() -> [String] { notifier.locked.map(\.title) }
        func alert(_ title: String, _ body: String, from watch: Int) -> Alert? { store.record(watch, state: WatchState(), draft: AlertDraft(title: title, body: body, link: "")) }
        prefs.usesBubble = true
        prefs.wrapsUp = false
        controller.idleTime = { 0 }
        controller.start()
        await controller.refreshPermission()
        controller.lockChanged(true)
        controller.say(SpeechNote(title: "Off"))
        expect(!prefs.tellsWhenLocked && shown().isEmpty, "nothing on the lock screen by default")
        controller.lockChanged(false)
        prefs.tellsWhenLocked = true
        controller.lockChanged(true)
        expect(shown().isEmpty, "what was in sight before isn’t told again")
        controller.notes.forEach(controller.dismiss)
        var sounds: [String] = []
        controller.playSound = { sounds.append($0) }

        let build = store.addWatch(name: "Build", source: .hook(key: "build"), rule: .everything, paused: true) ?? 0
        guard let done = alert("Build done", "All clear", from: build) else { return expect(false, "an alert") }
        controller.announce([done])
        /// Every look at the clock is some minutes after the one before.
        func at(_ minutes: Double) -> Date { Date.now.addingTimeInterval(minutes * 60) }
        func due(_ minutes: Double) -> Due { Due(at(minutes), hasTime: true, calendar: store.calendar) }
        let later = at(5)
        let anna = store.addReminder(title: "Call Anna", due: due(4), notes: "Ask about lunch") ?? 0
        controller.lookAtClock(now: later)
        controller.lookAtClock(now: later)
        expect(shown() == ["Call Anna", "Build done"] && notifier.locked.map(\.body) == ["Ask about lunch", "All clear"] && notifier.lockedNews == 2, "one copy of each, with the words from the bubble")
        expect(sounds == ["Pop", "Glass"], "with Verso’s own sound, once each", "\(sounds)")
        controller.say(SpeechNote(title: "Saved", lasts: 3))
        expect(shown().count == 2, "passing remarks stay on the desktop")
        // Ticked off on the iPhone or by a script.
        store.completeReminder(anna)
        await eventually("what is dealt with elsewhere goes from there too") { shown() == ["Build done"] }
        let three = (1...4).compactMap { store.addReminder(title: "Thing \($0)", due: due(9)) }
        sounds = []
        controller.lookAtClock(now: at(10))
        expect(shown().first == "4 reminders are due" && sounds == ["Glass"], "several at once are one, with one sound", "\(shown()) \(sounds)")
        let words = notifier.locked.first?.body
        store.completeReminder(three[0])
        await eventually("and its words follow") { shown().first == "3 reminders are due" && notifier.locked.first?.body != words && shown().count == 2 }
        three.dropFirst().forEach { store.completeReminder($0) }
        await eventually("(done)") { shown() == ["Build done"] }

        controller.model.calendars.chosen = .work
        let mailbox = store.addWatch(name: "Mail", source: .mail(address: "anna@gmail.com", picks: MailPicks(profile: .personal)), rule: .everything, paused: true) ?? 0
        guard let letter = alert("Mum", "Call me", from: mailbox) else { return expect(false, "a letter") }
        controller.announce([letter])
        expect(controller.model.isHeldBack(letter) && shown() == ["Build done"], "no private mail during work")
        controller.model.calendars.chosen = .personal
        await eventually("it gets its turn after work, still locked") { shown() == ["Build done", "Mum"] }
        controller.model.calendars.chosen = .work
        await eventually("and is taken away again when work begins") { shown() == ["Build done"] }
        controller.model.calendars.chosen = .personal
        await eventually("(after work)") { shown().contains("Mum") }

        // An assistant may be waiting for an answer.
        controller.say(SpeechNote(title: "Claude has a question", lasts: 30, answer: 1))
        controller.say(SpeechNote(title: "That didn’t work", lasts: 6))
        expect(shown() == ["Claude has a question", "Build done", "Mum"], "no passing remark takes an answer away", "\(shown())")
        controller.notes.filter { $0.answer != nil }.forEach(controller.dismiss)
        controller.say(SpeechNote(title: "Three", text: "of them", details: [Detail("A", "1"), Detail("B", "2"), Detail("C", "3")]))
        expect(notifier.locked.last?.body == "of them\nA: 1\nB: 2\nC: 3", "with the details from the bubble")
        controller.notes.filter { $0.title == "Three" }.forEach(controller.dismiss)

        controller.sleep()
        expect(shown() == ["Build done"], "asleep, only what has no hours stays for whoever opens the lid", "\(shown())")
        // A new day or a changed clock can be reported before the Mac has said that it is awake.
        store.addReminder(title: "While asleep", due: due(14))
        controller.lookAtClock(now: at(15))
        expect(shown().contains("While asleep"), "what comes due during sleep is there as well")
        controller.isScreenLocked = { true }
        controller.wake()
        expect(shown().contains("Mum"), "and the rest is back on waking")
        // Unlocked before the wake is reported, while macOS still says that it is locked.
        controller.sleep()
        controller.lockChanged(false)
        controller.wake()
        controller.say(SpeechNote(title: "Right after unlocking"))
        expect(shown().isEmpty && controller.model.notebook.present() == controller.isHere(), "whoever unlocks is believed, whatever macOS says in that moment")
        controller.say(SpeechNote(title: "Claude has an answer", lasts: 30, answer: 2))
        controller.say(SpeechNote(title: "Hello", lasts: 6))
        expect(controller.notes.contains { $0.answer == 2 }, "and the first hello takes no answer away")
        controller.notes.filter { $0.answer != nil || $0.title == "Hello" }.forEach(controller.dismiss)
        controller.isScreenLocked = nil
        await eventually("unlocking leaves the bubble") { controller.notes.contains { $0.title == "Mum" } && controller.bubble?.isVisible == true }
        // The unlock message can get lost, especially across sleep.
        controller.lockChanged(true)
        controller.say(SpeechNote(title: "Lost"))
        controller.sleep()
        controller.isScreenLocked = { false }
        controller.wake()
        expect(shown().isEmpty, "a lost unlock is noticed on waking")
        controller.say(SpeechNote(title: "At the desk"))
        expect(shown().isEmpty, "no copies while somebody can see him")

        // The lid closes before macOS says that the Mac is locked.
        controller.sleep()
        store.addReminder(title: "Lid closed", due: due(19))
        // A changed clock can be reported even before the wake.
        controller.lookAtClock(now: at(20))
        controller.isScreenLocked = { true }
        controller.wake()
        controller.lockChanged(true)
        expect(shown() == ["Lid closed"], "a lock that is reported late loses nothing", "\(shown())")
        controller.isScreenLocked = nil

        // Somebody has walked away, and the Mac locks itself a while later.
        controller.lockChanged(false)
        controller.notes.forEach(controller.dismiss)
        controller.say(SpeechNote(title: "Read at the desk"))
        /// The last key or click was now. From here on nobody touches anything.
        func walkAway() async { let touched = Date.now; controller.idleTime = { Date.now.timeIntervalSince(touched) }; await pause(1200) }
        await walkAway()
        controller.say(SpeechNote(title: "Said to an empty chair"))
        controller.lockChanged(true)
        expect(shown() == ["Said to an empty chair"], "what nobody was there for is told", "\(shown())")
        // The same for a letter that came during work, and had its turn when nobody was there any more.
        controller.lockChanged(false)
        controller.notes.forEach(controller.dismiss)
        controller.idleTime = { 0 }
        controller.model.calendars.chosen = .work
        guard let second = alert("Dad", "Dinner?", from: mailbox) else { return expect(false, "a letter") }
        controller.announce([second])
        await walkAway()
        controller.model.calendars.chosen = .personal
        await eventually("(its turn)") { controller.bubble?.isVisible == true && controller.notes.first?.title == "Dad" }
        controller.lockChanged(true)
        expect(shown() == ["Dad"], "a letter that had to wait is told as well", "\(shown())")

        prefs.usesBubble = false
        controller.say(SpeechNote(title: "macOS already tells me"))
        expect(shown().isEmpty, "no extra copy when macOS tells you anyway")
        prefs.usesBubble = true
        notifier.allowed = false
        await controller.refreshPermission()
        controller.say(SpeechNote(title: "No permission"))
        expect(shown().isEmpty, "none without permission")
        notifier.allowed = true
        await controller.refreshPermission()
        expect(shown().contains("No permission"), "and everything that is waiting once there is one")
        store.addReminder(title: "Before the crash", due: due(24))
        controller.lookAtClock(now: at(25))
        expect(shown().contains("Before the crash"), "(one more)")
        let home = store.home
        controller.stop()
        expect(shown().isEmpty, "quitting leaves nothing behind")

        // Verso is started again, by macOS after a crash for example, and the Mac is still locked.
        let again = try await makeController(demo: false, at: home)
        defer { finish(again) }
        guard let next = again.notifier as? FakeNotifier else { return expect(false, "(a stand-in)") }
        again.isScreenLocked = { true }
        again.start()
        await again.refreshPermission()
        await eventually("after a restart while locked it all comes back") { next.locked.contains { $0.title == "Before the crash" } }
    }

    /// Seven o’clock, and the Mac is locked, dark or asleep.
    private static func lockedAtSeven() async throws {
        let controller = try await makeController(demo: false), prefs = controller.prefs, store = controller.store, calendar = store.calendar
        defer { finish(controller) }
        guard let notifier = controller.notifier as? FakeNotifier else { return expect(false, "a stand-in for macOS") }
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
        var asks: Bool { controller.notes.contains(where: \.isWrapUp) }
        var shown: Bool { notifier.locked.contains { $0.title == "Logging out?" } }
        var here = true
        controller.isHere = { here }
        controller.idleTime = { 0 }
        prefs.usesBubble = true
        controller.start(now: at(23, 12))
        await controller.refreshPermission()
        let project = store.projects[0].id
        guard let task = store.addIssue(title: "Half done", project: project, column: store.columns(of: project)[1].id), let half = store.issue(task) else { return expect(false, "a task") }

        var lit = 0
        controller.lightUp = { lit += 1 }

        // Without the switch it is as before.
        here = false
        controller.lockChanged(true)
        controller.lookAtClock(now: at(23, 19))
        expect(!asks && !shown && lit == 0, "a locked Mac isn’t asked by default")
        prefs.tellsWhenLocked = true
        controller.lookAtClock(now: at(23, 19, 1))
        expect(asks && shown && lit == 1, "with the switch it is there at seven, and the screen goes on", "\(lit)")
        expect(!notifier.locked.contains { ($0.title + $0.body).contains("Half done") }, "and doesn’t say which tasks")
        controller.lookAtClock(now: at(23, 21))
        expect(asks && shown && controller.notes.count(where: \.isWrapUp) == 1, "two hours later it still is, once")
        here = true
        controller.lockChanged(false)
        expect(asks && !shown, "after unlocking the bubble asks")
        here = false
        controller.lockChanged(true)
        expect(shown && lit == 1, "locked again without an answer, it is back, although it was in sight", "\(lit)")
        controller.sleep()
        expect(asks && shown, "closing the lid doesn’t take it away")
        controller.wake()
        controller.lookAtClock(now: at(23, 23, 50))
        expect(asks && shown, "nor does opening it late")
        controller.lookAtClock(now: at(24, 0, 5))
        expect(!asks && !shown, "it is over with the day")

        // Asleep at seven, and opened at half past nine.
        controller.sleep()
        controller.lookAtClock(now: at(24, 19))
        expect(!asks, "nobody is asked while the lid is closed")
        controller.wake()
        controller.lookAtClock(now: at(24, 21, 30))
        expect(asks && shown, "but as soon as it opens")
        func press(_ title: String) { controller.notes.first(where: \.isWrapUp)?.choices.first { $0.title == title }?.press { controller.notes.first(where: \.isWrapUp).map(controller.dismiss) } }
        press("In 15 minutes")
        expect(!asks && !shown && controller.wrapUpSnooze != nil, "put off, it goes")
        controller.wrapUp(now: at(24, 21, 45), automatic: true)
        expect(asks && shown && controller.wrapUpSnooze == nil, "(asked again)")
        press("I’m done for today")
        controller.lookAtClock(now: at(24, 22))
        expect(!asks, "answered is answered")

        // The last one is ticked off while the question is there, and nobody closes the bubble.
        prefs.wrappedUpDay = ""
        controller.lookAtClock(now: at(24, 22, 5))
        expect(asks && shown, "(asked once more)")
        controller.lockChanged(false)
        let open = controller.model.openToday(at: .now)
        store.finishIssue(task)
        controller.lockChanged(true)
        expect(!open.isEmpty && controller.model.openToday(at: .now).isEmpty && !shown, "with everything closed out the lock screen has nothing to ask")
        store.unfinishIssue(half)
        controller.notes.forEach(controller.dismiss)

        // The screen goes dark before it locks.
        controller.lockChanged(false)
        prefs.wrappedUpDay = ""
        controller.lookAtClock(now: at(25, 19))
        expect(asks, "a dark screen doesn’t stop it")
        controller.lockChanged(true)
        expect(shown, "and it is there once it has locked")
        controller.lockChanged(false)
        store.finishIssue(task)
        prefs.wrappedUpDay = ""
        controller.notes.forEach(controller.dismiss)
        controller.lookAtClock(now: at(28, 19))
        expect(!asks, "with nothing open there is still nothing to ask")

        // Unless somebody wants to be reminded on every working day.
        prefs.wrapsUpEveryDay = true
        prefs.wrappedUpDay = ""
        let before = lit
        controller.lockChanged(true)
        controller.lookAtClock(now: at(26, 19))
        expect(!asks, "not on a Saturday")
        let holiday = Due(year: 2026, month: 12, day: 28)
        prefs.calendarChoices.daysOff = [DayOff(holiday, through: holiday, title: "Holiday")].compactMap { $0 }
        controller.lookAtClock(now: at(28, 19))
        expect(!asks && lit == before, "nor on a holiday")
        controller.lookAtClock(now: at(29, 19))
        expect(asks && shown && lit == before + 1, "but on any other day, with nothing open")
        expect(notifier.locked.contains { $0.body == "Time to call it a day." }, "in words that fit", "\(notifier.locked.map(\.body))")
        controller.lookAtClock(now: at(29, 20))
        expect(asks && controller.notes.first(where: \.isWrapUp)?.choices.count == 2, "and it waits for an answer")
        controller.notes.forEach(controller.dismiss)
        controller.lockChanged(false)
        controller.wrapUp(now: at(29, 20, 5))
        expect(controller.notes.first?.title == "Nothing left open", "asked for by hand it only says so")
        controller.notes.forEach(controller.dismiss)
        prefs.wrappedUpDay = ""
        controller.wrapUp(now: at(30, 17))
        controller.notes.forEach(controller.dismiss)
        controller.lookAtClock(now: at(30, 19))
        expect(asks, "and that isn’t the answer for the evening")

        // The switches take it away again.
        prefs.wrapsUpEveryDay = false
        await eventually("turned off, with nothing open, it goes") { !asks }
        prefs.wrapsUpEveryDay = true
        prefs.wrappedUpDay = ""
        controller.lookAtClock(now: at(30, 19, 5))
        expect(asks, "(asked again)")
        let on = [Feature.tasks, .reminders].filter(prefs.isOn)
        for feature in on { controller.model.setFeature(feature, on: false) }
        await eventually("without tasks and reminders there is no such question") { !asks }
        for feature in on { controller.model.setFeature(feature, on: true) }

        // Notifications are switched off in macOS.
        controller.notes.forEach(controller.dismiss)
        let allowed = notifier.allowed
        notifier.allowed = false
        await controller.refreshPermission()
        controller.lockChanged(true)
        prefs.wrappedUpDay = ""
        let dark = lit
        controller.lookAtClock(now: at(31, 19))
        expect(asks && !shown && lit == dark, "then nothing lights up, because there is nothing to see")
        notifier.allowed = allowed
        await controller.refreshPermission()
        controller.notes.forEach(controller.dismiss)
        controller.lockChanged(false)
        prefs.wrapsUpEveryDay = false

        // Verso is updated in the evening, before anybody has answered.
        store.unfinishIssue(half)
        controller.lockChanged(true)
        controller.wrapUp(automatic: true)
        expect(asks && shown, "(asked today)")
        prefs.litDay = WrapUp.day(.now, calendar)
        controller.stop()
        let again = try await makeController(demo: false, at: store.home)
        defer { finish(again) }
        again.isHere = { false }
        var litAgain = 0
        again.lightUp = { litAgain += 1 }
        again.isScreenLocked = { true }
        again.prefs.wrapUpMinutes = 0
        again.start()
        await again.refreshPermission()
        expect(again.wrapUpSnooze != nil, "after a restart it hasn’t been answered")
        // Only a test has to look for itself.
        again.lookAtClock(now: max(.now, again.wrapUpSnooze ?? .now))
        expect(again.notes.contains(where: \.isWrapUp) && litAgain == 0, "so it is back, and the screen stays as it is", "\(litAgain)")
        again.stop()
        // The same when it was only looked at by hand before: then the screen hasn’t been lit that day.
        again.prefs.litDay = ""
        let third = try await makeController(demo: false, at: store.home)
        defer { finish(third) }
        third.isHere = { false }
        third.isScreenLocked = { true }
        var litLater = 0
        third.lightUp = { litLater += 1 }
        third.start()
        await third.refreshPermission()
        third.lookAtClock(now: max(.now, third.wrapUpSnooze ?? .now))
        expect(litLater == (calendar.isWorkday(.now) ? 1 : 0), "it goes on for one that never had it", "\(litLater)")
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
