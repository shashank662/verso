import AppKit
@testable import VersoCore
@testable import VersoUI

/// The questions of the first start.
extension Drive {
    private static let pages = ["Who should I be?", "How I fit in", "What do you want Verso for?", "What should I keep an eye on?", "Your calendars", "Anything else?", "Good to know"]

    /// Somebody on a new Mac, or wherever they were when they come back to the same `home`.
    private static func begin(at home: Home? = nil, _ prepare: (Controller) throws -> Void = { _ in }) async throws -> Controller {
        let controller = try await makeController(demo: false, at: home ?? Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory)), isNew: true)
        let screen = NSScreen.screens[0].frame
        controller.iconWindow.icon.displays = { [screen] }    // one display, whatever is plugged in
        try prepare(controller)
        controller.start()
        await pause(250)
        return controller
    }

    /// The page that somebody can see, counted from 1.
    private static func page(_ controller: Controller) -> Int? {
        guard let window = controller.welcome, window.isOpen else { return nil }
        let all = Hands(window: window).things()
        return pages.firstIndex { title in all.contains { $0.label == title || $0.value == title } }.map { $0 + 1 }
    }

    private static func turned(to number: Int, _ controller: Controller, _ what: String) async { await eventually(what, seconds: 3) { page(controller) == number } }

    private static func press(_ key: String, _ code: UInt16, _ controller: Controller) async { if let window = controller.welcome { await Hands(window: window).press(key, code: code) } }
    private static func enter(_ controller: Controller) async { await press("\r", 36, controller) }
    private static func escape(_ controller: Controller) async { await press("\u{1B}", 53, controller) }
    /// The switch itself, and not the words next to it.
    private static func flip(_ name: String, _ hands: Hands) async { expect(await hands.click(name, role: "AXCheckBox"), "there is a switch “\(name)”"); await pause(100) }
    private static func isOn(_ name: String, _ hands: Hands) -> Bool? { hands.find(name, role: "AXCheckBox").map { $0.value == "1" } }
    private static func click(_ name: String, _ controller: Controller) async { if let window = controller.welcome { expect(await Hands(window: window).click(name, role: "AXButton"), "there is a button “\(name)”") } }

    /// Next to him, whole, and never over him or what he says.
    private static func isInPlace(_ controller: Controller) -> Bool {
        guard let window = controller.welcome, window.isOpen, !window.isTravelling else { return false }
        return window.frame.size == WelcomeView.size && !window.frame.intersects(controller.iconWindow.pictureFrame) && NSScreen.screens[0].visibleFrame.contains(window.frame)
            && controller.bubble?.isVisible != true && controller.panel?.isOpen != true && controller.capture?.isOpen != true
    }

    static func welcome() async throws {
        // One part each, so that they can also be run alone: VERSO_PART=doors
        let only = ProcessInfo.processInfo.environment["VERSO_PART"]
        for (name, journey) in [("keys", welcomeByKeyboard), ("mouse", welcomeByMouse), ("choices", welcomeChoices), ("sizes", welcomeAtAnySize), ("early", welcomeLeftEarly), ("way", welcomeMakesWay), ("eye", welcomeConnects), ("more", welcomeOffersMore), ("again", welcomeAgain)] as [(String, () async throws -> Void)] where only == nil || only == name {
            try await journey()
            await eventually("nothing is left moving") { Motion.running == 0 }
        }
    }

    // MARK: Who sees it

    private static func welcomeByKeyboard() async throws {
        var controller = try await begin()
        let home = controller.store.home, notifier = controller.notifier as! FakeNotifier
        await eventually("the first start asks a few questions") { isInPlace(controller) && page(controller) == 1 }
        expect(controller.notes.isEmpty && controller.prefs.hasMet, "and that is all he has to say", "\(controller.notes.map(\.title))")
        weak let window = controller.welcome
        for number in 2...pages.count { await enter(controller); await turned(to: number, controller, "Return goes on to page \(number)") }
        if let window = controller.welcome { await Hands(window: window).key("[", code: 33, .command) }
        await turned(to: pages.count - 1, controller, "⌘[ goes back")
        await enter(controller); await turned(to: pages.count, controller, "(and on again)")
        await enter(controller)
        expect(controller.welcome == nil && window?.isOpen != true && controller.notes.isEmpty, "and on the last page it is done, without another word", "\(controller.notes.map(\.title))")
        expect(controller.model.startsAtLogin, "whoever says nothing else gets him back at login")
        expect(notifier.asked == 0, "nobody was asked for a permission")
        await eventually("its window is gone for good", seconds: 3) { window == nil }
        controller.stop(); controller.iconWindow.orderOut(nil)

        controller = try await begin(at: home)
        expect(controller.welcome == nil && controller.notes.isEmpty, "the second start asks nothing")
        finish(controller)

        // From an older version, with a picture of one's own
        let old = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory)), before = try Store(home: old)
        before.set("welcomed", "1"); before.set("icon.size", "90"); before.addIdea("From last year")
        controller = try await begin(at: old)
        expect(controller.welcome == nil && controller.notes.isEmpty && controller.prefs.iconSize == 90, "nor is somebody asked who comes from an older version")
        controller.stop(); controller.iconWindow.orderOut(nil)

        // Their data got damaged, and with it what Verso knew about them. There is no copy either.
        await eventually("(today’s copy has been made)", seconds: 20) { !old.backupFiles().isEmpty }
        try Data("not a database".utf8).write(to: old.database)
        for copy in old.backupFiles() { try FileManager.default.removeItem(at: copy) }
        for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: old.database.path + end) }
        controller = try await begin(at: old)
        expect(controller.welcome == nil && controller.notes.map(\.title) == ["Your data was repaired"] && controller.prefs.hasMet, "or whose data had to be repaired", "\(controller.notes.map(\.title))")
        finish(controller)
    }

    // MARK: Back and forth

    private static func welcomeByMouse() async throws {
        let controller = try await begin()
        await eventually("(it is there)") { isInPlace(controller) && page(controller) == 1 }
        guard let window = controller.welcome else { return finish(controller) }
        let hands = Hands(window: window)
        expect(hands.find("Character Spider", role: "AXButton") != nil && hands.find("Drop a folder of pictures on me to change who I am.") != nil, "even on his own the spider is there with the hint")
        var places: [String: Set<String>] = [:]
        func look() { for name in ["Skip", "Back", "Next", "Start"] { if let frame = hands.find(name, role: "AXButton")?.frame { places[name == "Start" ? "Next" : name, default: []].insert("\(frame)") } } }
        look()
        expect(hands.find("Back", role: "AXButton") == nil && hands.find("Page 1 of \(pages.count)") != nil, "there is nothing before the first page")
        for number in 2...pages.count { await click("Next", controller); await turned(to: number, controller, "Next goes on to page \(number)"); look() }
        expect(hands.find("Skip", role: "AXButton") == nil && hands.find("Start", role: "AXButton") != nil && hands.find("Page \(pages.count) of \(pages.count)") != nil, "nor anything after the last")
        for number in (1..<pages.count).reversed() { await click("Back", controller); await turned(to: number, controller, "Back goes back to page \(number)"); look() }
        expect(places.count == 3 && places.values.allSatisfy { $0.count == 1 }, "and the buttons never move", "\(places)")
        for number in 2...pages.count {
            await click("Next", controller)
            await turned(to: number, controller, "(on to page \(number))")
            if number == 5 {
                let portal = PretendPortal()
                controller.model.daysOff.source = portal
                await hands.click("Add a day off")
                await hands.click("Name of the day off")
                _ = await hands.ready(with: "")
                await hands.type("A long weekend")
                await hands.press("\r", code: 36)
                await eventually("Return saves the day without leaving the page") { page(controller) == 5 && controller.prefs.calendarChoices.daysOff.first?.title == "A long weekend" }
                await hands.click("Connect greytHR")
                await hands.click("Company address")
                _ = await hands.ready(with: "")
                await hands.type("example")
                await hands.press("\r", code: 36)
                await eventually("Return signs in without leaving the page") { page(controller) == 5 && portal.reads == 1 }
            }
        }
        // What is said there is how it is
        expect(await hands.sees("⌃⌥⌘N writes something down from any app."), "the shortcut is the one that is set")
        controller.prefs.shortcuts["capture"] = Shortcut(keyCode: 40, modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue)
        expect(await hands.sees("⌃⌥K writes something down from any app."), "also when it is another one")
        controller.model.refusedShortcuts = [.capture]
        expect(await hands.sees("⌃⌥K isn’t available."), "or one macOS refused")
        controller.prefs.shortcuts["capture"] = nil
        expect(await hands.sees("With a shortcut from Settings"), "or none")
        await click("Start", controller)
        expect(controller.welcome == nil && !window.isOpen && controller.notes.isEmpty, "Start is the end of it")
        finish(controller)
    }

    // MARK: What is chosen

    private static func welcomeChoices() async throws {
        let controller = try await begin { try drawSheets(in: $0.store.home.characters.appending(path: "Robin"), ["idle", "hello"]) }
        let prefs = controller.prefs, model = controller.model, icon = controller.iconWindow
        await eventually("the characters are in place") { isInPlace(controller) && page(controller) == 1 }
        guard let window = controller.welcome else { return finish(controller) }
        let hands = Hands(window: window), place = window.home
        await eventually("Robin is in the picker") { hands.find("Character Robin", role: "AXButton") != nil }
        await click("Character Robin", controller)
        await eventually("choosing somebody changes him right away", seconds: 20) { prefs.persona.name == "Robin" && !model.isDressing && icon.icon.stance.height > 20 }
        await eventually("the chosen character is visible at rest") { !(icon.icon.art is MascotLayer) && icon.icon.art.contents != nil }
        await eventually("the first theme previews the chosen character") {
            Look.shared.palette.title == "Robin" && hands.find("Theme Robin", role: "AXButton") != nil
        }
        expect(!icon.isPerforming && controller.notes.isEmpty && prefs.poses["hello"] != nil, "the greeting is available without an automatic introduction")
        expect(window.isOpen && window.home == place && page(controller) == 1 && model.remark == nil, "while the page stays as it is", "\(place) \(window.home)")

        await click("Next", controller); await turned(to: 2, controller, "(on)")
        expect(isOn("Start at login", hands) == true && !model.startsAtLogin, "starting at login is suggested, and not done yet")
        // The slider, with him in the corner where he starts
        if let slider = hands.find("Icon size") {
            await hands.click(CGRect(x: slider.frame.minX + slider.frame.width * 0.84, y: slider.frame.minY, width: 4, height: slider.frame.height))
            await eventually("he grows") { prefs.iconSize > 120 && abs(icon.pictureFrame.width - prefs.iconSize) < 1 }
            await eventually("and lifts the page up") { isInPlace(controller) && window.frame.minY > place.minY + 40 }
        } else { expect(false, "there is a slider for his size") }
        await click("macOS", controller)
        expect(!prefs.usesBubble && (controller.notifier as! FakeNotifier).asked == 0, "macOS can say the alerts, and is only asked once there is one")
        if let time = hands.things().first(where: { $0.role == "AXDateTimeArea" || $0.label == "Time" }) {
            await hands.click(CGRect(x: time.frame.minX + 14, y: time.frame.minY, width: 4, height: time.frame.height))
            await hands.press(String(UnicodeScalar(NSUpArrowFunctionKey)!), code: 126)
            await eventually("the question before leaving has its time") { prefs.wrapUpMinutes != WrapUp.standardMinutes }
        } else { expect(false, "there is a field for the time") }
        let minutes = prefs.wrapUpMinutes
        expect(!model.startsAtLogin, "nothing of that has signed him up for the login")
        await click("Back", controller); await turned(to: 1, controller, "(back)")
        expect(!model.startsAtLogin, "nor has going back")
        await enter(controller); await turned(to: 2, controller, "(on)")
        expect(hands.find("Character Robin") == nil && !icon.isPerforming, "the character remains at rest on later pages")
        await enter(controller); await turned(to: 3, controller, "(on)")
        expect(model.startsAtLogin, "Next has")

        // Switched off again, the same way
        await click("Back", controller); await turned(to: 2, controller, "(back)")
        await flip("Start at login", hands)
        expect(model.startsAtLogin && isOn("Start at login", hands) == false, "a switch alone changes nothing yet")
        await click("Next", controller); await turned(to: 3, controller, "(on)")
        expect(!model.startsAtLogin, "with Next it does")
        await click("Back", controller); await turned(to: 2, controller, "(back)")
        await flip("Before you leave", hands)
        await eventually("the question can be switched off") { !prefs.wrapsUp }
        await click("Verso", controller)
        await eventually("and Verso can say everything himself") { prefs.usesBubble }

        // macOS doesn't let him
        model.login.set = { _ in throw CheckProblem("The folder is locked") }
        await flip("Start at login", hands)
        await click("Next", controller); await turned(to: 3, controller, "nobody is stuck when that doesn’t work")
        expect(await hands.sees("I can’t start at login."), "and it is said", "\(String(describing: model.remark))")
        await click("Back", controller); await turned(to: 2, controller, "(back)")
        expect(model.remark == nil && isOn("Start at login", hands) == false, "the switch shows how it is")
        await escape(controller)
        prefs.flush()
        let again = Preferences(store: controller.store)
        expect(again.persona.name == "Robin" && again.iconSize == prefs.iconSize && again.iconSize > 120 && again.usesBubble && !again.wrapsUp && again.wrapUpMinutes == minutes && again.hasMet, "every answer is a setting", "\(again.persona.name) \(again.iconSize) \(again.usesBubble) \(again.wrapsUp) \(again.wrapUpMinutes)")
        finish(controller)
    }

    /// Wherever he is and however large: the page never covers him, and never slides away sideways under the hand on its slider.
    private static func welcomeAtAnySize() async throws {
        let controller = try await begin(), prefs = controller.prefs, icon = controller.iconWindow
        let screen = NSScreen.screens[0].visibleFrame, full = NSScreen.screens[0].frame
        for (x, y) in [(0.0, 0.0), (0.5, 0.0), (1.0, 0.0), (0.0, 0.5), (0.5, 0.5), (1.0, 0.5), (0.0, 1.0), (0.5, 1.0), (1.0, 1.0), (0.31, 0.27)] {
            prefs.iconSize = 76
            await eventually("(as usual)") { icon.pictureFrame.width == 76 }
            prefs.place = Placement.place(of: CGRect(x: full.minX + x * (full.width - 76), y: full.minY + y * (full.height - 76), width: 76, height: 76), on: (Placement.id(of: NSScreen.screens[0]), full))
            controller.placeIcon()
            controller.setUp()
            await eventually("wherever he is, there is a place next to him", seconds: 3) { isInPlace(controller) }
            guard let window = controller.welcome else { continue }
            let before = window.home.minX, isOver = window.home.minX < icon.pictureFrame.maxX && window.home.maxX > icon.pictureFrame.minX
            var isAlwaysThere = true, sideways = 0.0
            for size in Array(stride(from: 80.0, through: 160, by: 8)) + Array(stride(from: 150.0, through: 44, by: -10)) {
                prefs.iconSize = size
                await pause(12)
                isAlwaysThere = isAlwaysThere && window.isOpen
                if isOver { sideways = max(sideways, abs(window.home.minX - before)) }
                expect(screen.contains(window.home), "it stays on the screen", "\(size) at \(x), \(y): \(window.home)")
            }
            expect(isAlwaysThere && sideways <= 1, "the slider stays under the hand", "\(x), \(y): \(isAlwaysThere) \(sideways)")
            for size in [44.0, 160] {
                prefs.iconSize = size
                await eventually("at any size", seconds: 3) { icon.pictureFrame.width == size && !icon.icon.isHeld && isInPlace(controller) }
            }
        }
        finish(controller)
    }

    // MARK: Leaving in the middle

    private static func welcomeLeftEarly() async throws {
        for (name, leave) in [("Skip", { await click("Skip", $0) }), ("Escape", { await escape($0) })] as [(String, (Controller) async -> Void)] {
            var controller = try await begin()
            let home = controller.store.home
            await turned(to: 1, controller, "(it is there)")
            await enter(controller); await turned(to: 2, controller, "(on)")
            await click("macOS", controller)
            let window = controller.welcome
            await leave(controller)
            expect(controller.welcome == nil && window?.isOpen == false, "\(name) closes it")
            expect(controller.notes.map(\.title) == ["The rest is in Settings"] && controller.notes[0].lasts != nil && controller.bubble?.isVisible == true, "he says where the rest is, and that is not for long", "\(controller.notes.map(\.title))")
            expect(!controller.prefs.usesBubble && !controller.model.startsAtLogin, "what was chosen counts, and what was only looked at doesn’t")
            controller.notes.forEach(controller.dismiss)
            controller.setUp(); await turned(to: 1, controller, "(from Settings)")
            await leave(controller)
            expect(controller.welcome == nil && controller.notes.isEmpty, "he says it once", "\(controller.notes.map(\.title))")
            controller.stop(); controller.iconWindow.orderOut(nil)
            controller = try await begin(at: home)
            expect(controller.welcome == nil && controller.notes.isEmpty, "it doesn’t come back by itself")
            finish(controller)
        }
        // Somebody who has seen it all needs no directions
        let controller = try await begin()
        await turned(to: 1, controller, "(it is there)")
        for number in 2...pages.count { await enter(controller); await turned(to: number, controller, "(on to page \(number))") }
        await escape(controller)
        expect(controller.welcome == nil && controller.notes.isEmpty, "Escape on the last page is the same as Start", "\(controller.notes.map(\.title))")
        finish(controller)
    }

    // MARK: Something else needs the place

    private static func welcomeMakesWay() async throws {
        let controller = try await begin(), store = controller.store, model = controller.model, window = controller.iconWindow, icon = window.icon
        var now: Double { ProcessInfo.processInfo.systemUptime }
        controller.prefs.wrapsUp = false    // around seven it would join in
        await turned(to: 1, controller, "(it is there)")
        await enter(controller); await turned(to: 2, controller, "(on)")
        guard let setup = controller.welcome else { return finish(controller) }
        /// Page 2 is there again, as it was.
        func isBack() -> Bool { isInPlace(controller) && page(controller) == 2 }
        /// Who was given the keyboard, one after the other. Nobody really gets it here.
        var typing: [NSWindow] = []
        controller.giveKeyboard = { typing.append($0) }

        // Carried somewhere else, as the last page invites everybody to do
        await eventually("the questions have reached their place") { isBack() }
        let start = CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY), before = setup.frame
        icon.press(at: start, time: now)
        for i in 1...12 { icon.drag(to: CGPoint(x: start.x - Double(i) * 45, y: start.y + Double(i) * 30), at: now); await pause(8) }
        expect(!setup.isVisible && controller.welcome != nil, "it is out of the way while he is carried")
        await pause(120); icon.release(clicks: 1, at: now)
        await eventually("and next to him again where he was put") { isBack() }
        expect(typing == [setup], "with the keyboard, for whoever goes on with Return")
        expect(hypot(setup.frame.minX - before.minX, setup.frame.minY - before.minY) > 200, "which is somewhere else", "\(before) \(setup.frame)")
        /// Right-click, and the line with this name.
        func choose(_ title: String) { let menu = icon.makeMenu(); menu.items.firstIndex { $0.title == title }.map(menu.performActionForItem) }
        choose("Back to the corner")
        expect(!setup.isOpen, "it doesn’t fly along either")
        await eventually("but follows him to his corner") { isBack() && setup.home == before }

        // The panel, by a click on him
        icon.press(at: start); icon.release(clicks: 1)
        expect(controller.panel?.isOpen == true && !setup.isOpen, "a click opens the panel in its place")
        controller.announce([try await alert(controller, "While reading")])
        expect(controller.notes.isEmpty == false && !setup.isOpen, "there everything is as always")
        store.markAlertsSeen(); controller.notes.forEach(controller.dismiss)
        icon.press(at: start); icon.release(clicks: 1)
        await eventually("closed, the questions are back") { isBack() }
        expect(typing.last === controller.panel, "without taking the keyboard, which may be needed somewhere else by now")

        // Quick capture, which the last page tells everybody about
        controller.toggleCapture()
        expect(controller.capture?.isOpen == true && !setup.isOpen, "quick capture gets the place")
        await pause(300)
        if let capture = controller.capture { let hands = Hands(window: capture); await hands.type("Try this out"); await hands.enter() }
        await eventually("it works") { store.ideas.first?.body == "Try this out" }
        await eventually("and then the questions are back") { isBack() }
        expect(typing.suffix(2) == [controller.capture, setup], "with the keyboard, or the next Return would end up in another app", "\(typing.map(\.title))")
        typing = []

        // The recorder, without the microphone
        controller.voice.state = .recording(since: .now)
        await eventually("so does the recorder") { controller.pill?.isOpen == true && !setup.isOpen }
        controller.setUp()
        expect(controller.pill?.isOpen == true && !setup.isOpen, "also when the questions are asked for only then")
        controller.voice.state = .idle
        await eventually("which begin once it is done, in its place") { isInPlace(controller) && page(controller) == 1 && controller.pill?.isOpen != true }
        await enter(controller); await turned(to: 2, controller, "(on)")
        expect(typing.isEmpty, "nor does a recording end with taking the keyboard")

        // Gone for a while, a lid that closes, and another screen
        choose("Hide for an hour")
        expect(!window.isVisible && !setup.isVisible, "with him gone it isn’t left behind")
        // An app went full screen meanwhile, and macOS left both out of its space.
        try await Spaces.leaveOut(window)
        try await Spaces.leaveOut(setup)
        controller.unhide()
        await eventually("and comes back with him, where somebody can see it") { isBack() && window.isOnActiveSpace && setup.isOnActiveSpace }
        controller.sleep()
        await eventually("closing the lid changes nothing") { isBack() }
        controller.prefs.place = Placement.place(of: CGRect(x: 40, y: 500, width: 76, height: 76), on: (Placement.id(of: NSScreen.screens[0]), NSScreen.screens[0].frame))
        controller.placeIcon(); controller.unhide()    // what happens when a display is plugged in or out
        await eventually("with another screen it goes where he goes") { isBack() && abs(setup.frame.midX - before.midX) > 200 }
        controller.prefs.place = nil
        controller.placeIcon(); controller.unhide()
        await eventually("(home)") { isBack() && setup.home == before }

        // Alerts wait, so that nobody clicks on something that wasn't there a moment ago
        controller.announce([try await alert(controller, "The number changed", level: .warning)])
        controller.announce([try await alert(controller, "It passed", level: .good)])
        await pause(200)
        expect(isBack() && controller.bubble?.isVisible != true && model.notesWaiting == 2, "an alert waits until the questions are answered", "\(controller.notes.map(\.title)) \(model.notesWaiting)")
        let hands = Hands(window: setup)
        expect(await hands.sees("+2"), "and it says that there is more")

        // A reminder is about right now
        typing = []
        let due = Date.now.addingTimeInterval(-30)
        store.addReminder(title: "Take the bread out", due: Due(due, hasTime: true, calendar: store.calendar))
        controller.lookAtClock(now: due.addingTimeInterval(-120)); controller.lookAtClock()
        await pause(200)
        expect(!setup.isOpen && controller.bubble?.isVisible == true, "a reminder doesn’t wait")
        if let bubble = controller.bubble {
            let words = Hands(window: bubble)
            expect(await words.sees("Take the bread out"), "it is the reminder that is said, and not what has waited longer")
            await words.click("Done", role: "AXButton")
        }
        await eventually("answered, the questions are back") { isBack() && store.reminders.isEmpty }
        expect(typing == [setup], "the next Return belongs to the questions again")
        controller.wrapUp()
        expect(!setup.isOpen && controller.bubble?.isVisible == true && controller.notes.first?.isWrapUp == true, "nor does the question before leaving")
        controller.notes.first.map(controller.dismiss)
        await eventually("(and back)") { isBack() }

        // What he would have said in passing is written there
        controller.say(SpeechNote(title: "I can’t wear that", text: "It isn’t a picture", mood: .warn, lasts: 6))
        expect(await hands.sees("I can’t wear that. It isn’t a picture"), "a remark is written there")
        expect(isBack() && controller.notes.count == 2, "and nothing covers anything")
        await click("Dismiss", controller)
        expect(model.remark == nil, "it can be taken away")
        store.problem = "The disk is full."
        await eventually("so is what could not be saved") { hands.find("That didn’t work. The disk is full.") != nil }
        await enter(controller); await turned(to: 3, controller, "(on)")
        expect(model.remark == nil, "and it goes with its page")
        store.problem = nil
        controller.celebrate(now: Due(text: "2026-12-25")!.date(calendar: store.calendar))
        expect(controller.scenery == nil && controller.prefs.celebratedDay.isEmpty && controller.notes.count == 2, "a special day waits as well")

        // And afterwards
        for number in 4...pages.count { await enter(controller); await turned(to: number, controller, "(on)") }
        await click("Start", controller)
        await eventually("what has waited is said afterwards") { controller.bubble?.isVisible == true && controller.notes.map(\.title) == ["The number changed", "It passed"] }
        expect(!setup.isOpen, "in its place")
        controller.notes.forEach(controller.dismiss)

        // With Reduce Motion everything is simply there
        Motion.reducedForTests = true
        controller.setUp()
        expect(isInPlace(controller), "with Reduce Motion it is simply there")
        await escape(controller)
        Motion.reducedForTests = nil
        finish(controller)
    }

    // MARK: What is on this Mac

    private static func welcomeConnects() async throws {
        let controller = try await begin(), store = controller.store, model = controller.model
        func watchPage() async { await turned(to: 1, controller, "(it is there)"); await enter(controller); await turned(to: 2, controller, "(on)"); await enter(controller); await turned(to: 3, controller, "(on)"); await enter(controller); await turned(to: 4, controller, "(on)") }
        await watchPage()
        guard let window = controller.welcome else { return finish(controller) }
        var hands = Hands(window: window)
        await pause(200)
        expect(hands.find("Connect GitLab") == nil && hands.find("Connect GitHub") == nil && hands.find("Connect Wispr Flow") == nil, "without a sign-in or meeting notes nothing is offered")
        expect(hands.find("Whatever you like. Add it under Watch") != nil && WatchDraft.Kind.allCases.allSatisfy { ($0 == .wispr) == (hands.find($0.title) == nil) }, "but it says what there is")
        await escape(controller)
        controller.notes.forEach(controller.dismiss)

        model.gh = ({ ["code.example.com"] }, { [.init(server: "http://127.0.0.1:8", token: "pretend-gh")] })
        controller.setUp(); await watchPage()
        hands = Hands(window: controller.welcome ?? window)
        expect(await hands.sees("Connect GitHub"), "a sign-in with gh is offered")
        await click("Connect GitHub", controller)
        await eventually("it is connected right there") { hands.find("GitHub is connected") != nil && store.watches.first?.source == .github(server: "http://127.0.0.1:8") }
        expect(await model.headers(of: store.watches.first) == GitHub.headers("pretend-gh") && controller.notes.isEmpty && isInPlace(controller), "with the token saved and no interruption")
        await escape(controller)
        if let watch = store.watches.first { model.delete(watch) }
        model.gh = ({ [] }, { [] })

        // Signed in with glab, on a server where nobody answers
        let server = "http://127.0.0.1:9"
        model.glab = ({ ["git.example.com"] }, { try? await Task.sleep(for: .milliseconds(400)); return [] })
        controller.setUp(); await watchPage()
        hands = Hands(window: controller.welcome ?? window)
        expect(await hands.sees("Connect GitLab"), "GitLab is offered where its tool is signed in")
        expect(hands.find("Connect Wispr Flow") == nil && hands.find("Anything else can be added under Watch") != nil, "and only that")
        await click("Connect GitLab", controller)
        expect(hands.find("Connecting GitLab") != nil && store.watches.isEmpty, "asking takes a moment")
        expect(await hands.sees("I can’t find your GitLab sign-in."), "without a token it says what to do")
        expect(store.watches.isEmpty && isInPlace(controller) && controller.notes.isEmpty, "right there")
        model.glab.signIns = { [.init(server: server, token: "glpat-0123456789abcdef")] }
        await click("Connect GitLab", controller)
        await eventually("with one it is connected") { store.watches.map(\.source) == [.gitlab(server: server)] && hands.find("GitLab is connected") != nil }
        expect(controller.engine.secrets.headers(for: store.watches.first?.id ?? 0, at: server) == ["PRIVATE-TOKEN": "glpat-0123456789abcdef"], "with its token in the Keychain")
        expect(hands.find("Connect GitLab") == nil && model.remark?.title != "GitLab is connected" && controller.notes.isEmpty && isInPlace(controller) && !controller.iconWindow.isPerforming, "which can be seen, so nobody has to say it", "\(String(describing: model.remark?.title))")

        // Wispr Flow as well. Its notes come right away, and wait.
        let wispr = try PretendWispr(for: controller)
        try wispr.meet("a", "Planning", ago: 40, PretendWispr.planning)
        await click("Back", controller); await turned(to: 3, controller, "(back)")
        await click("Next", controller); await turned(to: 4, controller, "(on)")
        expect(await hands.sees("Connect Wispr Flow") && hands.find("GitLab is connected") != nil, "what comes along later is offered as well, and what is connected stays that way")
        await click("Connect Wispr Flow", controller)
        await eventually("both of them") { store.watches.count == 2 && hands.find("GitLab is connected") != nil && hands.find("Wispr Flow is connected") != nil }
        await eventually("the first meeting is there soon", seconds: 9) { store.alerts.count == 1 && controller.notes.count == 1 }
        expect(isInPlace(controller) && page(controller) == 4, "and disturbs nobody")
        for number in 5...pages.count { await enter(controller); await turned(to: number, controller, "(on)") }
        await enter(controller)
        await eventually("until all is said and done") { controller.welcome == nil && controller.bubble?.isVisible == true && controller.notes.first?.title == "Notes are ready: Planning" }
        finish(controller)
    }

    /// Calendars, and what not everybody needs.
    private static func welcomeOffersMore() async throws {
        let calendars = PretendCalendars(), controller = try await begin { controller in
            controller.model.calendars.source = calendars
        }
        await turned(to: 1, controller, "(it is there)")
        guard let window = controller.welcome else { return finish(controller) }
        let hands = Hands(window: window), prefs = controller.prefs
        for number in 2...5 { await enter(controller); await turned(to: number, controller, "(on)") }
        expect(await hands.sees("Connect calendars") && hands.find("Add a Google account…") != nil, "calendars can be connected, and accounts added")
        for number in 6...6 { await enter(controller); await turned(to: number, controller, "(on)") }
        expect(!prefs.hasPeople && isOn("Tasks have a person", hands) == false, "nobody is taken for a lead")
        expect(hands.find("For leads: who is on it.") != nil, "the same explanation as in Settings")
        await flip("Tasks have a person", hands)
        expect(prefs.hasPeople, "but can say so")
        let names = Assistant.allCases.map(\.title).formatted(.list(type: .and))
        expect(await hands.sees("\(names) can be asked from here once they are on this Mac.") && isOn("Ask assistants", hands) == nil,
               "without an assistant the page names them all and offers no switch")
        expect(isInPlace(controller), "(all of it is in its place)")
        await click("Set up the iPhone", controller)
        await eventually("the way to the iPhone leads into Settings") { controller.panel?.isOpen == true && controller.model.showsSettings && !window.isOpen }
        if let panel = controller.panel { expect(await Hands(window: panel).sees("Pushover on your iPhone"), "right to the place") }
        controller.closePanel()
        await eventually("and back again") { isInPlace(controller) && page(controller) == 6 }
        finish(controller)

        let other = try await makeController(demo: false, line: PretendLine([.claude, .t3code]), isNew: true)
        other.start()
        await turned(to: 1, other, "(it is there)")
        guard let window = other.welcome else { return finish(other) }
        let more = Hands(window: window)
        for number in 2...6 { await enter(other); await turned(to: number, other, "(on)") }
        expect(await more.sees("Claude and T3 Code, without opening them."), "those that are here are named")
        for _ in 0..<3 { await click("Back", other) }
        await flip("Ask", more)
        expect(!other.prefs.isOn(.ask) && !other.model.tabs.contains(.ask), "whoever doesn’t want them never sees their tab")
        finish(other)
    }

    // MARK: Once more

    private static func welcomeAgain() async throws {
        let (controller, hands) = try await open(.ideas), model = controller.model
        expect(controller.welcome == nil, "(somebody who knows him)")
        controller.prefs.usesBubble = true
        // Nobody has heard of this yet.
        controller.showCapture()
        controller.announce([try await alert(controller, "Waiting")])
        controller.showPanel(settings: true)
        await pause(300)
        expect(await hands.click("Set up again", role: "AXButton"), "it can be asked for in Settings")
        await eventually("which makes way for it") { controller.panel?.isOpen == false && isInPlace(controller) && page(controller) == 1 }
        expect(!model.showsSettings && controller.notes.count == 1 && controller.notes[0].isSaid == false, "with what is waiting still waiting, and not said to nobody in between")
        await enter(controller); await turned(to: 2, controller, "(on)")
        if let window = controller.welcome { expect(isOn("Start at login", Hands(window: window)) == false, "it shows what is set, and suggests nothing any more") }
        // Out of curiosity, in the middle of it
        controller.showPanel(settings: true)
        await pause(300)
        await hands.click("Set up again", role: "AXButton")
        await eventually("asked for once more it starts at the beginning") { isInPlace(controller) && page(controller) == 1 }
        for number in 2...pages.count { await enter(controller); await turned(to: number, controller, "(on to page \(number))") }
        await enter(controller)
        expect(controller.welcome == nil && !model.startsAtLogin && controller.notes.map(\.title) == ["Waiting"], "and at the end everything is as it was", "\(controller.notes.map(\.title))")
        // Settings and the questions say the same, also while Settings is open
        controller.showPanel(settings: true)
        await pause(300)
        // A switch just off the page can already be found, but the lazy list only updates it in view.
        if let login = await hands.waitFor("Start at login", role: "AXCheckBox") { hands.scroll(to: login.frame) }
        await eventually("Settings knows what was answered") {
            guard let login = hands.find("Start at login", role: "AXCheckBox") else { return false }
            return hands.window.frame.contains(login.frame) && login.value == "0"
        }
        try model.startAtLogin(true)
        await eventually("and hears about it right away") { isOn("Start at login", hands) == true }
        await flip("Start at login", hands)
        await eventually("the switch there works as always") { !model.startsAtLogin && isOn("Start at login", hands) == false }
        controller.closePanel()
        // With a menu for everything else, but not for this
        expect(!controller.iconWindow.icon.makeMenu().items.contains { $0.title.lowercased().contains("set up") }, "a right-click leads there only through Settings")
        finish(controller)
        await eventually("no window is left behind", seconds: 3) { !NSApp.windows.contains { $0.title == "Set up Verso" && $0.isVisible } }
    }

    // MARK: Pictures

    /// Every page, on its own and next to him.
    static func welcomePictures(_ controller: Controller, folder: String, theme: String) async throws {
        let model = controller.model, icon = controller.iconWindow
        /// What is on the screen, put together from pictures of the windows. The real screen is somebody else's business.
        func scene(_ name: String) {
            guard let window = controller.welcome, let screen = NSScreen.screens.first?.frame else { return }
            let area = window.frame.union(icon.frame).insetBy(dx: -20, dy: -20).intersection(screen)
            guard let page = CGContext(data: nil, width: Int(area.width * 2), height: Int(area.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            page.scaleBy(x: 2, y: 2)
            page.setFillColor(Theme.hex(theme == "dark" ? 0x3B4A6B : 0xB9C4D6).cgColor); page.fill(CGRect(origin: .zero, size: area.size))
            for shown in [icon, window] as [NSWindow] {
                guard let view = shown.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: picture)
                if let image = picture.cgImage { page.draw(image, in: shown.frame.offsetBy(dx: -area.minX, dy: -area.minY)) }
            }
            if let image = page.makeImage() { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(folder)/scene-\(name)-\(theme).png")) }
        }
        controller.showPanel(settings: true)
        await pause(300)
        func lists(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
        if let panel = controller.panel, let list = panel.contentView.map(lists)?.first {
            // Twice: what is further down gets its height once it is near.
            for _ in 0..<2 { list.contentView.scroll(to: CGPoint(x: 0, y: (list.documentView?.frame.height ?? 0) - list.contentSize.height)); list.reflectScrolledClipView(list.contentView); await pause(250) }
            Shell2.shoot(panel, "\(folder)/welcome-settings-\(theme).png")
        }
        controller.prefs.usesBubble = true
        for (name, size) in [("usual", 76), ("smallest", Preferences.sizes.lowerBound), ("largest", Preferences.sizes.upperBound)] {
            controller.prefs.iconSize = size
            controller.setUp(isFirst: true)
            guard let window = controller.welcome else { return }
            for page in pages.indices {
                await pause(450)
                if name == "usual" { Shell2.shoot(window, "\(folder)/welcome-\(page + 1)-\(theme).png") }
                scene("\(name)-\(page + 1)")
                if page + 1 < pages.count { await enter(controller) }
            }
        }
        // With both of them on the Mac, before and after
        model.glab = ({ ["git.example.com"] }, { [.init(server: "http://127.0.0.1:9", token: "glpat-0123456789abcdef")] })
        try PretendWispr(for: controller).meet("old", "Retro", ago: 5000, "Nothing to do.")
        controller.setUp()
        guard let window = controller.welcome else { return }
        for _ in 1...2 { await pause(300); await enter(controller) }
        await pause(300)
        Shell2.shoot(window, "\(folder)/welcome-3-both-\(theme).png")
        await click("Connect GitLab", controller); await pause(300)
        model.remark = SpeechNote(title: "I can’t find your GitLab sign-in", text: "Sign in with glab auth login, or add GitLab with a token of your own under Watch.", mood: .warn)
        if let alert = controller.store.alerts.first { controller.announce([alert]) }
        await pause(300)
        Shell2.shoot(window, "\(folder)/welcome-3-remark-\(theme).png")
    }
}
