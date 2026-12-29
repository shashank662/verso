import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func clipwindow() async throws {
        let controller = try await makeController(demo: false)
        let desk = controller.model.notebook, board = desk.board, picker = controller.clipboard
        let folder = ProcessInfo.processInfo.environment["VERSO_CLIPWINDOW"]
        controller.prefs.theme = .flexoki
        controller.prefs.accentFromIcon = false
        controller.prefs.opacity = 0.91
        desk.permission = { .alwaysAllow }
        var sent = 0, requests = 0, settings = 0, allowed = true, held = true
        let writer = PasteTarget(pid: 424242)
        picker.paster = Paster(front: { writer }, secure: { false }, permitted: { allowed }, modifiersHeld: { held },
            wait: { held = false }, key: { 47 }, post: { [weak picker] pid, key in
                expect(picker?.panel?.isVisible == false, "the window closed before sending")
                expect(board.string(forType: .string) == "Meeting notes for Friday", "the copy was ready before sending")
                expect(pid == writer.pid && key == 47 && !held, "the layout, original app and released modifiers")
                sent += 1
                return true
            }, request: { requests += 1 }, settings: { settings += 1 })
        // Not the real one, which somebody may be moving.
        var place = CGPoint(x: -5000, y: -5000)
        picker.pointer = { place }
        controller.start()
        controller.engine.stop()
        defer { finish(controller); board.releaseGlobally() }
        await desk.ready()
        guard let clips = desk.clips else { throw CheckProblem("Missing clipboard") }
        expect(controller.activeShortcuts["clipboard"] == nil, "off leaves the key alone")
        desk.change { $0.enabled = true; $0.readsPictures = false; $0.count = 1000 }
        await desk.pruning?.value
        expect(controller.activeShortcuts["clipboard"] != nil, "enabled registers the shortcut")
        for number in 0..<991 { try await clips.add(text: "Earlier copy \(number)") }
        let store = desk.store
        let pin = try store.addBlock(to: nil, body: "Thank you for the review. I’ll follow up tomorrow.")
        try store.namePin(pin, "Review follow-up")
        let book = try store.addBook("Weekends"), chapter = try store.addChapter("Travel", to: book)
        let page = try store.addPage("Packing", to: chapter)
        try store.addBlock(to: page, body: "A notebook and a pencil")
        for text in ["A note for later", "Send the final draft on Monday", "The garden is open until dusk.",
                     "Friday at 2 pm", "Lunch with Sam"] {
            try await clips.add(text: text, app: "Notes", bundleID: "com.apple.Notes")
        }
        let files = ["Map.pdf", "Tickets.pdf", "Weekend.txt"].map { store.home.root.appending(path: $0) }
        for url in files { try Data().write(to: url) }
        let file = try await clips.add(text: files.map(\.lastPathComponent).joined(separator: "\n"), app: "Finder",
                                       bundleID: "com.apple.finder", formats: .init(files: files))
        try await clips.add(kind: .link, text: "https://example.org/garden", app: "Safari", bundleID: "com.apple.Safari")
        let sample = Label("Field notes", systemImage: "leaf.fill").font(.largeTitle).foregroundStyle(.white)
            .frame(width: 440, height: 230).background(LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
        guard let image = ImageRenderer(content: sample).cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CheckProblem("Picture missing") }
        try await clips.add(kind: .image, app: "Preview", bundleID: "com.apple.Preview", picture: data,
                            width: image.width, height: image.height, words: "Field notes")
        let latest = try await clips.add(text: "Meeting notes for Friday", app: "TextEdit", bundleID: "com.apple.TextEdit")
        expect(picker.panel?.isVisible == false && picker.rows.isEmpty && picker.loaded == nil, "preparation leaves all private rows unloaded")
        // As far away as possible from the real pointer. It belongs to whoever works here, and would choose rows as well.
        if let area = NSScreen.main?.visibleFrame, ProcessInfo.processInfo.environment["VERSO_HOVER"] == nil {
            let real = NSEvent.mouseLocation, size = ClipPosition.size
            let corner = CGPoint(x: real.x < area.midX ? area.maxX - size.width : area.minX, y: real.y < area.midY ? area.maxY - size.height : area.minY)
            desk.change { $0.position = .last; $0.lastOrigin = corner }
        }
        let start = ContinuousClock.now
        controller.toggleClipboard()
        guard let panel = picker.panel else { throw CheckProblem("Missing clipboard window") }
        let hands = Hands(window: panel)
        func look(_ name: String, _ window: NSWindow? = nil) async throws {
            guard let folder else { return }
            for side in ["light", "dark"] {
                controller.prefs.appearance = side == "dark" ? .dark : .light
                await pause(180)
                try clipboardPictures(window ?? panel, folder: folder, name: name + "-" + side)
            }
        }
        panel.displayIfNeeded()
        let visible = ContinuousClock.now - start
        while picker.rows.isEmpty && ContinuousClock.now - start < .seconds(3) { await pause(1) }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        print("Clipboard with 1,000 copies: visible \(visible), list \(ContinuousClock.now - start)")
        expect(panel.isVisible && panel.styleMask.contains(.nonactivatingPanel) && panel.collectionBehavior.contains(.fullScreenAuxiliary), "nonactivating above full screen")
        expect(picker.rows.count == 1001 && picker.rows.first?.title == "Review follow-up" && picker.current?.id == .clip(latest.id), "pins then 1,000 copies, newest copy selected")
        expect(await hands.ready(with: ""), "always ready for search")
        await hands.press("\u{f700}", code: 126)
        await hands.press("k", code: 40, modifiers: .option)
        expect(picker.message == "Press a letter for this pin. ⌫ removes it.", "a pin can be given a shortcut")
        try await look("assign")
        await hands.press("b", code: 11)
        await eventually("the shortcut is visible without Command") { picker.current?.pinKey == "b" }
        expect(try picker.query.isEmpty && store.shortcuts()["b"]?.id == pin, "the letter never reached search")
        await hands.press("\u{f701}", code: 125)
        picker.message = nil
        try await look("list")
        picker.command = true
        expect(await hands.sees("⇧⌘3–5 take screenshots. Use ⇧↩ for plain text."), "screenshot shortcuts are reserved")
        try await look("command")
        picker.command = false
        await hands.press("\u{f701}", code: 125)
        await hands.press(" ", code: 49)
        expect(picker.preview, "Space previews a picture")
        try await look("preview")
        await hands.key("y", code: 16, .command)
        expect(!picker.preview, "Command Y returns to the list")
        await hands.press("\u{f701}", code: 125)
        await hands.press("\u{f701}", code: 125)
        expect(picker.current?.id == .clip(file.id), "file addresses form one row")
        try await look("files")
        // The pointer chooses too, once a hand moves it. Lying still while the list moves under it, it doesn't.
        // A window hears of the pointer only where the real one is, and nowhere behind the lock screen.
        var isDeaf = Presence.isLocked()
        func hover(_ row: Int, dx: CGFloat = 0) async {
            guard picker.rows.indices.contains(row), let frame = hands.find(picker.rows[row].spoken(at: row, of: picker.rows.count))?.frame else { return expect(false, "row \(row) is in sight") }
            place = CGPoint(x: frame.midX + dx, y: frame.midY)
            if isDeaf { picker.point(at: row, picker.rows[row].id) } else { hands.mouse(.mouseMoved, panel.convertPoint(fromScreen: place)) }
        }
        let kept = picker.selected
        picker.point(at: kept + 1, picker.rows[kept + 1].id)
        expect(picker.selected == kept, "a pointer that lies still chooses nothing")
        await hover(kept - 1)
        for _ in 0..<20 where !isDeaf && picker.selected != kept - 1 { await pause(25) }
        if picker.selected != kept - 1 {
            isDeaf = true
            await hover(kept - 1)
        }
        // SwiftUI only listens where the real pointer is, and that one can't be borrowed.
        if isDeaf { print("    NOT CHECKED: that the rows themselves notice a pointer. That takes VERSO_HOVER=1, an unlocked Mac, and a mouse that is left alone meanwhile") }
        await eventually("pointing chooses") { picker.selected == kept - 1 && picker.isPointed }
        await hover(kept - 3)
        await eventually("and follows the pointer") { picker.selected == kept - 3 }
        await hands.press("\u{f701}", code: 125)
        expect(picker.selected == kept - 2 && !picker.isPointed, "the arrow keys go on from there")
        picker.point(at: kept - 3, picker.rows[kept - 3].id)
        expect(picker.selected == kept - 2, "and the resting pointer doesn’t take it back")
        await hover(kept - 3, dx: 30)
        await eventually("until it is moved again") { picker.selected == kept - 3 }
        // Far down the list
        func inSight() -> Bool {
            hands.find(picker.current?.spoken(at: picker.selected, of: picker.rows.count) ?? "")?.frame.intersects(panel.frame.insetBy(dx: 0, dy: 50)) == true
        }
        /// The window hears of the wheel. The list is moved by hand, because AppKit animates that, and nothing moves on a display that sleeps.
        func wheel() {
            guard let list = hands.lists.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }),
                  let turn = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -37, wheel2: 0, wheel3: 0).flatMap(NSEvent.init) else { return expect(false, "a list to scroll") }
            panel.sendEvent(turn)
            list.contentView.scroll(to: CGPoint(x: 0, y: list.contentView.bounds.minY + 37))
            list.reflectScrolledClipView(list.contentView)
        }
        await hands.press("\u{f701}", code: 125)
        for _ in 0..<20 { wheel(); await pause(16) }
        await eventually("the wheel has moved the list") { picker.first > picker.selected + 9 }
        let under = picker.first + 4
        picker.point(at: under, picker.rows[under].id)
        expect(picker.selected == under, "after the wheel the row under a still pointer is chosen")
        await hands.key("y", code: 16, .command)
        await eventually("it is previewed") { picker.preview }
        await hands.key("y", code: 16, .command)
        await eventually("back from the preview the same row is chosen, and in sight") { !picker.preview && picker.selected == under && inSight() }
        picker.point(at: under - 2, picker.rows[under - 2].id)
        expect(picker.selected == under, "and the pointer lies still again")
        let early = picker.rows.indices.filter { picker.rows[$0].title.hasPrefix("Earlier copy 9") }
        guard early.count > 20 else { return expect(false, "copies to search") }
        picker.releasePointer()
        picker.point(at: early[15], picker.rows[early[15]].id)
        await hands.type("earlier copy")
        await eventually("typing starts with the best match, not with what the pointer lay on") { picker.loaded == "earlier copy" && picker.selected == 0 }
        picker.query = ""
        await eventually("the whole list again") { picker.loaded == "" && picker.rows.count > 900 }
        await hands.type("meetign")
        await eventually("typo finds a copy") { picker.current?.id == .clip(latest.id) && picker.correction != nil }
        try await look("search")
        await hands.press("\r", code: 36)
        await picker.action?.value
        expect(sent == 1 && !picker.open, "Return pastes once")
        // A character with a move for it acts it out, and is done before the next thought.
        let window = controller.iconWindow, wave = store.home.icon.appending(path: "wave.png")
        func drawn(_ step: Int) -> CGImage {
            let pen = CGContext(data: nil, width: 90, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pen.setFillColor(Theme.hex(0x5588FF).cgColor)
            pen.fill(CGRect(x: 30, y: 6, width: 28, height: 70)); pen.fill(CGRect(x: 50, y: 30 + step * 4, width: 30, height: 9))
            return pen.makeImage()!
        }
        try SpriteSheet.write([(drawn(0), 1)], to: store.home.icon.appending(path: "blue.rest.png"))
        try SpriteSheet.write((0..<7).map { (drawn($0), 0.15) }, to: wave)
        controller.prefs.add(Persona(name: "Blue", file: "blue.rest.png", poses: ["paste": "wave.png"]))
        controller.wardrobe.become("Blue")
        await eventually("(the new look is there)") { window.icon.art.contents != nil && !(window.icon.art is MascotLayer) }
        controller.notes.forEach(controller.dismiss)
        func pasteAgain() async {
            controller.toggleClipboard()
            await eventually("ready to paste") { picker.current != nil }
            held = true
            await hands.press("\r", code: 36)
            await picker.action?.value
        }
        await pasteAgain()
        await eventually("a paste is acted out") { sent == 2 && window.isPerforming }
        await eventually("for a moment", seconds: 2.5) { !window.isPerforming }
        desk.change { $0.quietPaste = true }
        await pasteAgain()
        await pause(400)
        expect(sent == 3 && !window.isPerforming, "or not, if somebody switches it off")
        desk.change { $0.quietPaste = nil }
        controller.say(SpeechNote(title: "Ready", text: "Here we go."))
        await pasteAgain()
        await pause(400)
        expect(sent == 4 && !window.isPerforming, "nor over something he is saying")
        controller.notes.forEach(controller.dismiss)
        let spot = CGPoint(x: window.pictureFrame.midX, y: window.pictureFrame.midY)
        window.icon.press(at: spot)
        window.icon.drag(to: CGPoint(x: spot.x - 20, y: spot.y), at: ProcessInfo.processInfo.systemUptime)
        controller.clipboard.onPasted()
        await pause(400)
        expect(window.icon.isHeld && !window.isPerforming, "nor in somebody's hand")
        window.icon.release(clicks: 1)
        await eventually("(put down)") { !window.icon.isHeld }
        sent = 1
        controller.toggleClipboard()
        picker.query = "meeting"
        await hands.key("b", code: 11, [.option, .command])
        await picker.action?.value
        expect(!picker.open && board.string(forType: .string)?.hasPrefix("Thank you") == true && sent == 1, "the pin wins over a pending search")
        allowed = false
        for i in 0..<2 {
            controller.toggleClipboard()
            await eventually("ready again") { picker.current != nil }
            await hands.press("\r", code: 36)
            await picker.action?.value
            expect(sent == 1 && requests == i && picker.notice?.isVisible == true, "missing access only copies and explains")
            if let notice = picker.notice, i == 0 { try await look("permission", notice) }
            picker.allow()
        }
        expect(requests == 1 && settings == 2, "only a deliberate click requests once")
        controller.toggleClipboard()
        await eventually("ready for pin") { picker.current != nil }
        await hands.key("p", code: 35, .command)
        await eventually("pin") { (try? store.pins().count) == 2 }
        await hands.press("\u{f729}", code: 115)
        await hands.key("\u{7f}", code: 51, .command)
        await eventually("delete loose pin") { (try? store.pins().count) == 1 }
        await hands.key("z", code: 6, .command)
        await eventually("undo") { (try? store.pins().count) == 2 }
        controller.lockChanged(true)
        expect(!panel.isVisible && picker.rows.isEmpty && controller.activeShortcuts["clipboard"] == nil, "lock hides and forgets the list")
        controller.lockChanged(false)
        controller.toggleClipboard()
        await hands.escapeKey()
        expect(!panel.isVisible, "Escape closes")
        // Nothing moves away from somebody who is about to click it.
        controller.toggleClipboard()
        await eventually("(the list is open)") { picker.loaded == "" && picker.rows.count > 900 }
        await pause(200)
        let aim = (picker.rows.firstIndex { !$0.pinned } ?? 0) + 3, chosen = picker.current?.id
        let label = picker.rows[aim].spoken(at: aim, of: picker.rows.count), before = hands.find(label)?.frame
        try await clips.add(text: "Copied meanwhile")
        await pause(400)
        expect(before != nil && hands.find(label)?.frame == before, "a new copy leaves every row where it is")
        expect(picker.current?.id == chosen, "and the same one chosen")
        controller.toggleClipboard()
        controller.toggleClipboard()
        await eventually("the next opening has it on top") { picker.current?.title == "Copied meanwhile" }
        // The last results stay in sight until the next ones are there.
        picker.query = "earlier"
        await eventually("(a search)") { picker.loaded == "earlier" && picker.selected == 0 }
        await pause(200)
        for _ in 0..<20 { wheel(); await pause(16) }
        await eventually("(scrolled)") { picker.first > 9 }
        var looks = 0, gaps = 0
        for letter in " copy 9" {
            picker.query.append(letter)
            for _ in 0..<12 {
                await pause(10)
                looks += 1
                if hands.lists.isEmpty { gaps += 1 }
            }
        }
        expect(gaps == 0, "the list stays while somebody types", "gone in \(gaps) of \(looks) looks")
        await eventually("the new results start at their top") {
            picker.loaded == "earlier copy 9" && picker.first == 0 && (hands.lists.first?.contentView.bounds.minY ?? 99) < 5
        }
        await hands.escapeKey()
        // An app went full screen in the meantime, and macOS left the hidden windows out of its space.
        try await Spaces.leaveOut(panel)
        controller.toggleClipboard()
        await eventually("the clipboard opens where somebody can see it") { panel.isVisible && panel.isOnActiveSpace }
        expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]), "and goes on being everywhere")
        controller.toggleClipboard()
        let icon = controller.iconWindow
        icon.orderOut(nil)
        try await Spaces.leaveOut(icon)
        controller.unhide()
        await eventually("and so does the figure") { icon.isVisible && icon.isOnActiveSpace }
        controller.showPanel()
        await eventually("(the panel is open)") { controller.panel?.isOpen == true && controller.panel?.isTravelling == false }
        if let large = controller.panel {
            large.orderOut(nil)
            try await Spaces.leaveOut(large)
            controller.showPanel()
            await eventually("and the panel") { controller.panel === large && large.isVisible && large.isOnActiveSpace }
            controller.closePanel()
        }
        for pin in try store.pins() { try store.delete(pin.id) }
        try await clips.clear()
        controller.toggleClipboard()
        await eventually("empty clipboard") { picker.loaded == "" && picker.rows.isEmpty }
        try await look("empty")
        controller.toggleClipboard()
        expect(!panel.isVisible, "second press closes")
        desk.pause()
        expect(controller.activeShortcuts["clipboard"] == nil, "pause gives the key back")
        desk.change { $0.enabled = false }
        await pause(100)
        picker.toggle(keyboard: controller.giveKeyboard)
        try await look("off")
    }

    /// Render only our hidden window. Compose it over invented backdrops without taking a screen recording.
    private static func clipboardPictures(_ window: NSWindow, folder: String, name: String) throws {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CheckProblem("Missing view") }
        window.displayIfNeeded()
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { throw CheckProblem("Missing rendering") }
        let frame = view.bounds
        for busy in [false, true] {
            let content = ZStack {
                Color.white
                if busy {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<22, id: \.self) { i in
                            HStack {
                                RoundedRectangle(cornerRadius: 3).fill(Color(hue: Double(i % 11) / 11, saturation: 0.8, brightness: 0.9))
                                    .frame(width: CGFloat(55 + i * 37 % 125), height: 14)
                                Text("An ordinary document, row \(i + 1)").font(.system(size: 13)).foregroundStyle(.black)
                            }
                        }
                    }
                }
                Image(decorative: image, scale: 1).resizable().frame(width: frame.width, height: frame.height)
            }.frame(width: frame.width + 40, height: frame.height + 40).clipped()
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let result = renderer.cgImage, let png = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else {
                throw CheckProblem("Missing clipboard picture")
            }
            try png.write(to: URL(filePath: folder).appending(path: "\(name)-\(busy ? "busy" : "white").png"))
        }
    }
}
