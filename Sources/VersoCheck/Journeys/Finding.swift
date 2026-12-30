import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Looking for a setting by what somebody wants from it, in the smallest window.
    static func finding() async throws {
        let controller = try await makeController(demo: false)
        let model = controller.model, prefs = controller.prefs
        prefs.panelSize = Preferences.smallestPanel
        controller.start()
        controller.showPanel(.ideas)
        guard let panel = controller.panel else { throw CheckProblem("The panel didn’t open.") }
        let hands = Hands(window: panel)
        await eventually("the panel is there") { panel.isOpen && !panel.isTravelling }
        let folder = ProcessInfo.processInfo.environment["VERSO_PAGES"], size = panel.frame
        func look(_ name: String) async {
            guard let folder else { return }
            await pause(250)
            Shell2.shoot(panel, "\(folder)/finding-\(name).png")
        }
        /// The page that keeps its place, and the results on top of it.
        func pageOffset() -> CGFloat? { hands.lists.first?.contentView.bounds.minY }
        func sees(_ text: String, _ role: String? = nil) -> Bool { hands.find(text, role: role) != nil }
        func write(_ text: String) async {
            await hands.key("f", code: 3, .command)
            _ = await hands.ready(with: model.settingsText)
            await hands.key("a", code: 0, .command)
            await hands.type(text)
        }

        // Everywhere else it is what it was.
        await hands.key("f", code: 3, .command)
        await eventually("⌘F searches everything on a page") { model.isSearching && !model.showsSettings }
        expect(sees("Search everything (⌘F)", "AXButton"), "and the button says so")
        await hands.key(",", code: 43, .command)
        await eventually("⌘, opens the whole page") { model.showsSettings && !model.isSearching && sees("Search settings") && sees("Features") }
        expect(sees("Search settings (⌘F)", "AXButton") && !sees("Search everything (⌘F)"), "in Settings the button searches the settings")

        // Somewhere down the page
        await pause(400)
        expect(!(panel.firstResponder is NSTextView), "the field waits until somebody asks for it")
        guard let list = hands.lists.first else { return expect(false, "there is a page") }
        list.contentView.scroll(to: CGPoint(x: 0, y: 700)); list.reflectScrolledClipView(list.contentView)
        await pause(400)
        let place = pageOffset(), field = hands.find("Search settings", role: "AXTextField")?.frame
        expect(field.map(size.contains) == true, "the field stays in reach")
        await hands.click("Search settings (⌘F)", role: "AXButton")
        expect(await hands.ready(with: ""), "the button leads into the field")
        expect(model.showsSettings && !model.isSearching, "and not to the notes")

        await hands.type("quiet")
        await eventually("typing narrows the page") { sees("Sound", "AXCheckBox") && !sees("Features") && !sees("Character") }
        expect(sees("Alerts and reminders"), "a setting stands under the title of its section")
        // It makes room for the cross at its end, and for a moment its line counts as higher, around the same middle.
        let after = hands.find("Search settings", role: "AXTextField")?.frame
        expect(panel.frame == size && after?.minX == field?.minX && after?.midY == field?.midY, "the window and the field stay where they are", "\(size) → \(panel.frame), \(String(describing: field)) → \(String(describing: after))")
        await look("quiet")
        let sound = prefs.hasSound
        await hands.click("Sound", role: "AXCheckBox")
        await eventually("the switch works right there") { prefs.hasSound != sound }
        expect(sees("Sound", "AXCheckBox") && model.settingsText == "quiet", "and stays")
        await hands.click("Sound", role: "AXCheckBox")

        await hands.escape()
        await eventually("Escape brings the whole page back") { model.settingsText.isEmpty && model.showsSettings && !model.isFindingSettings }
        await pause(200)
        expect(pageOffset() == place, "where it was", "\(String(describing: place)) → \(String(describing: pageOffset()))")
        expect(panel.isOpen, "and closes nothing")

        // Not the first word that comes to mind
        await write("trasnparent")
        await eventually("a small mistake is forgiven") { sees("Icon opacity", "AXSlider") && sees("Match macOS") }
        await write("dark mode")
        await eventually("new words take the place of the old ones") { sees("Light or dark") && !sees("Icon opacity") }
        await hands.click("Dark", role: "AXButton")
        await eventually("dark it is") { prefs.appearance == .dark }
        await look("dark")
        prefs.appearance = .system
        await write("size")
        await eventually("the best comes first in its section") { sees("Icon size", "AXSlider") }

        // What has to be switched on first
        prefs.celebrates = false
        await write("costume")
        await eventually("what has to be chosen first is shown instead") { sees("Celebrate special days", "AXCheckBox") && !sees("Dress up", "AXCheckBox") }
        let before = hands.find("Celebrate special days", role: "AXCheckBox")?.frame
        await hands.click("Celebrate special days", role: "AXCheckBox")
        await eventually("then it is there") { sees("Dress up", "AXCheckBox") }
        await pause(300)
        expect(hands.find("Celebrate special days", role: "AXCheckBox")?.frame == before, "and nothing moves under the pointer")

        // A page that is off
        model.setFeature(.notebook, on: false)
        await write("paste right")
        await eventually("a page that is off offers itself") { hands.things().contains { ($0.label + $0.value).contains("Off. Turn on to see 1 setting.") } }
        expect(!sees("Paste right away"), "what comes with it isn’t there yet")
        await look("off")
        let offer = hands.find("Notebook", role: "AXCheckBox")?.frame
        await hands.click("Notebook", role: "AXCheckBox")
        await eventually("one click later it is") { prefs.isOn(.notebook) && sees("Paste right away", "AXCheckBox") }
        await pause(300)
        expect(hands.find("Notebook", role: "AXCheckBox")?.frame == offer, "and the switch stays under the pointer")

        // Typing into a setting that was found
        await write("regex")
        guard await hands.click("Regular expression") else { return expect(false, "the field of a setting is there") }
        await pause(150)
        await hands.type("^sec")
        model.notebook.change { $0.readsPictures.toggle() }
        await pause(150)
        expect(await hands.ready(with: "^sec"), "what is half typed stays while something else in the section changes")
        await hands.type("ret")
        await hands.enter()
        await eventually("a field works as well") { model.notebook.options.patterns == ["^secret"] }

        // Something that opens below
        await write("backup")
        await hands.click("Turn on…", role: "AXButton")
        expect(await hands.sees("Keep this backup code outside this Mac"), "a card opens among the results")
        await hands.click("Cancel", role: "AXButton")

        // Nothing
        await write("xylophone")
        await eventually("nothing found is said, with a word to try") { sees("Nothing found") && sees("Try another word, such as “sound”.") }
        expect(panel.frame == size, "the window keeps its size")
        await look("nothing")
        await hands.click("Clear search", role: "AXButton")
        await eventually("the cross brings the page back too") { model.settingsText.isEmpty && sees("Features") || !model.isFindingSettings }

        // A shortcut that waits for its keys
        await write("hotkey")
        await hands.click("⌃⌥⌘N", role: "AXButton")
        expect(model.recordingShortcut == .capture, "a shortcut can be recorded among the results")
        let keys = prefs.shortcuts
        await hands.click("Search settings", role: "AXTextField")
        await eventually("a click into the field ends that") { model.recordingShortcut == nil && panel.firstResponder is NSTextView }
        // Without the real keyboard macOS makes no letters of keys, but Backspace arrives.
        await hands.stroke("\u{7F}", code: 51)
        expect(model.settingsText == "hotke", "and the next key goes to the search", model.settingsText)
        expect(prefs.shortcuts == keys, "no shortcut has changed")
        await write("hotkey")
        await hands.click("⌃⌥⌘N", role: "AXButton")
        expect(model.recordingShortcut == .capture, "(it waits for keys again)")
        await hands.stroke("f", code: 3, .command)
        expect(prefs.shortcuts == keys && model.recordingShortcut == nil, "⌘F is no shortcut for every app", prefs.shortcuts["capture"]?.label ?? "nil")
        await eventually("it leads to the search, as always") { panel.firstResponder is NSTextView }
        for (key, code) in [("a", 0), ("c", 8), ("z", 6), ("1", 18), ("&", 18)] as [(String, UInt16)] {
            await write("hotkey")
            await hands.click("⌃⌥⌘N", role: "AXButton")
            await hands.stroke(key, code: code, .command)
            expect(prefs.shortcuts == keys && model.recordingShortcut == nil, "⌘\(key) keeps its meaning in every app", prefs.shortcuts["capture"]?.label ?? "nil")
            if !model.showsSettings { controller.showPanel(settings: true); await pause(300) }
        }
        await write("work")
        await hands.click("⌃⌥⌘N", role: "AXButton")
        if let time = Self.timeField(in: panel) {
            panel.makeFirstResponder(time)
            await hands.stroke("9", code: 25)
            expect(model.recordingShortcut == nil && prefs.shortcuts == keys, "going on in a time ends it as well")
        } else { expect(false, "there is a time") }
        await write("hotkey")
        await hands.click("⌃⌥⌘N", role: "AXButton")
        await hands.stroke("k", code: 40, [.control, .command])
        await eventually("other keys still become one") { prefs.shortcuts["capture"]?.keyCode == 40 }
        prefs.shortcuts = keys

        // The order of the tabs can't be seen among the results.
        await write("clipboard")
        let order = model.tabOrder
        if let row = await hands.waitFor("Notebook", role: "AXCheckBox")?.frame {
            await hands.drag(row.offsetBy(dx: -180, dy: 0), to: CGPoint(x: row.midX - 180, y: row.midY + 70))
            expect(model.tabOrder == order, "dragging a feature that was found moves no tab")
            model.arrange(order)
        } else { expect(false, "the feature is found") }

        // Something that switches itself off
        let safe = FileManager.default.temporaryDirectory.appending(path: "verso-safe-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: safe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: safe) }
        expect(model.backups.turnOn(RecoveryCode.new(), in: safe), "(backups are on)")
        await model.backups.settle()
        await write("turn off backups stop")
        await hands.click("Turn off…", role: "AXButton")
        await hands.click("Turn off", role: "AXButton")
        await eventually("backups can be turned off among the results") { !model.backups.isOn }
        await eventually("which doesn’t leave an empty page") { sees("Back up everything") }

        // Off to a page in the browser, and back after a while
        var opened = 0
        model.phone.browse = { _ in opened += 1 }
        await write("pushover")
        await hands.click("Open pushover.net/clients/ios", role: "AXButton")
        expect(opened == 1, "(the page opens)")
        controller.closePanel(); controller.releasePanel()
        controller.showPanel()
        guard let again = controller.panel else { return expect(false, "the panel comes back") }
        let back = Hands(window: again)
        await eventually("what was searched for is still there, and so is its field") {
            !again.isTravelling && model.settingsText == "pushover" && back.find("Search settings", role: "AXTextField") != nil
        }
        controller.closePanel(); controller.releasePanel()
        model.settingsText = ""
        controller.showPanel(settings: true)
        try await measureTyping(controller)
        finish(controller)
    }

    private static func timeField(in window: NSWindow) -> NSView? {
        func find(_ view: NSView) -> NSView? { view is NSDatePicker ? view : view.subviews.lazy.compactMap(find).first }
        return window.contentView.flatMap(find)
    }

    private static func measureTyping(_ controller: Controller) async throws {
        guard let panel = controller.panel else { return expect(false, "the panel is there") }
        let model = controller.model, hands = Hands(window: panel)
        func sees(_ text: String) -> Bool { hands.find(text) != nil }
        func write(_ text: String) async {
            await hands.key("f", code: 3, .command)
            _ = await hands.ready(with: model.settingsText)
            await hands.key("a", code: 0, .command)
            await hands.type(text)
        }
        await eventually("(it is open)") { !panel.isTravelling }
        let size = panel.frame
        await write("sound")

        // How long typing keeps the window busy
        let meter = Stutter()
        await hands.key("a", code: 0, .command)
        var times: [Int] = []
        for letter in "animations" {
            meter.start()
            await hands.type(String(letter))
            meter.stop()
            times.append(Int(meter.longest))
        }
        print("    typing “animations” keeps the window busy for \(times.map(String.init).joined(separator: ", ")) ms")
        await hands.key("a", code: 0, .command)
        await hands.type("sound")

        await hands.escapeKey()
        await eventually("Escape also works without the field") { model.settingsText.isEmpty && model.showsSettings }
        await hands.escape()
        await eventually("once more leaves Settings, as before") { !model.showsSettings && panel.isOpen }
        await hands.key("f", code: 3, .command)
        await eventually("and ⌘F searches everything again") { model.isSearching }

        // Coming back
        await hands.key(",", code: 43, .command)
        await eventually("(Settings again)") { model.showsSettings }
        await write("sound")
        await hands.key(",", code: 43, .command)
        await hands.key(",", code: 43, .command)
        await eventually("Settings opens with all of it the next time") { model.showsSettings && model.settingsText.isEmpty && sees("Features") }
        expect(panel.frame == size, "all the while the window kept its size")
    }
}
