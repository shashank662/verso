import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// The clipboard window beside Verso's own ones, and what is chosen goes to where somebody was typing.
    static func both() async throws {
        let controller = try await makeController(demo: false), model = controller.model, picker = controller.clipboard, board = model.notebook.board, store = controller.store
        defer { finish(controller) }
        model.setFeature(.notebook, on: true)
        controller.start()
        await model.notebook.ready()
        model.notebook.change { $0.enabled = true; $0.readsPictures = false }
        guard let clips = model.notebook.clips else { return expect(false, "the clipboard is kept") }
        // Nobody in a test has the real keyboard.
        var key: NSWindow?
        controller.giveKeyboard = { key = $0 }
        controller.hasKeyboard = { $0 === key }
        var sent = 0
        picker.paster = Paster(front: { key == nil || key === picker.panel ? PasteTarget(pid: 1) : nil }, secure: { false }, permitted: { true }, key: { 9 }, post: { _, _ in sent += 1; return true })
        try await clips.add(text: "two lines\nof text")
        try await clips.add(text: "milk and eggs")
        func choose(_ text: String) async {
            controller.toggleClipboard()
            await eventually("(the clipboard is open)") { picker.open && picker.loaded == "" && picker.rows.contains { $0.title == text } }
            guard let i = picker.rows.firstIndex(where: { $0.title == text }) else { return }
            picker.choose(i, [])
            await picker.action?.value
        }
        controller.showPanel(.tasks); await pause(500)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel)
        await eventually("(the cursor is in the field)") { panel.firstResponder is NSTextView }
        await hands.type("Buy ")
        controller.toggleClipboard()
        await eventually("the clipboard opens") { picker.open && picker.panel?.isVisible == true }
        expect(panel.isOpen && panel.isVisible && key === picker.panel, "and Verso stays")
        if let list = picker.panel { await Hands(window: list).escapeKey() }
        expect(!picker.open && panel.isOpen && key === panel, "Escape closes only the clipboard, and the keyboard goes back")
        await choose("milk and eggs")
        await eventually("what is chosen goes into the field") { model.issueDraft == "Buy milk and eggs" }
        expect(!picker.open && panel.isOpen && key === panel && sent == 0, "and not to the app behind it")
        model.issueDraft = ""
        // A paragraph in a book keeps its lines, and stays open meanwhile
        let page = try model.notebook.newPage(in: nil, book: nil)
        model.notebook.finishEditing(); await pause(300)
        model.notebook.add(to: page, code: false); await pause(400)
        await hands.type("From the mail: ")
        await choose("two lines\nof text")
        expect((panel.firstResponder as? NSTextView)?.string == "From the mail: two lines\nof text" && model.notebook.editing != nil, "into a block of text, with its lines", (panel.firstResponder as? NSTextView)?.string ?? "nil")
        await hands.enter()
        await eventually("where it is saved") { (try? model.store.blocks(of: page).first?.body) == "From the mail: two lines\nof text" }
        // Nothing has the cursor
        panel.makeFirstResponder(nil)
        await choose("milk and eggs")
        expect(board.string(forType: .string) == "milk and eggs" && picker.notice != nil && panel.isOpen, "without a field it is copied, and says so")
        picker.close()
        // The small window from any app
        controller.closePanel(); await pause(300)
        controller.showCapture(); await pause(500)
        if let capture = controller.capture {
            await Hands(window: capture).type("Remember ")
            await choose("milk and eggs")
            await eventually("it works for a quick note as well") { model.captureDraft == "Remember milk and eggs" && capture.isOpen }
        }
        controller.toggleCapture(); await pause(300)
        // An idea that is open to edit, right behind a space and a new line
        if let idea = store.addIdea("Buy **milk**") {
            controller.showCard(.idea(idea), isNew: false); await pause(600)
            if let card = controller.capture, let field = card.firstResponder as? NSTextView {
                field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
                await Hands(window: card).type(" and ")
                await choose("milk and eggs")
                await pause(800)
                expect(store.ideas.first { $0.id == idea }?.body == "Buy **milk** and milk and eggs", "the space before it stays", store.ideas.first { $0.id == idea }?.body ?? "nil")
                await Hands(window: card).press("\r", code: 36, modifiers: .shift)
                await choose("milk and eggs")
                await pause(800)
                expect(store.ideas.first { $0.id == idea }?.body == "Buy **milk** and milk and eggs\nmilk and eggs", "and so does a new line", store.ideas.first { $0.id == idea }?.body ?? "nil")
            } else { expect(false, "the idea is open") }
            controller.capture?.onCancel(); await pause(300)
        }
        // What Verso copies itself is a copy like any other
        func isListed(_ text: String) async -> Bool {
            for _ in 0..<40 { if (try? await clips.list().contains { $0.text == text }) == true { return true }; await pause(50) }
            return false
        }
        let words = try model.store.addBlock(to: page, body: "Copied from a page")
        try await model.notebook.copy(.item(.block(words)))
        expect(await isListed("Copied from a page"), "a block of a page is in the list")
        model.copy("Copied from anywhere else")
        expect(await isListed("Copied from anywhere else"), "and so is what any other copy button copies")
        try await model.notebook.copy(.item(.block(words)))
        await pause(1200)
        let twice = try await clips.list().filter { $0.text == "Copied from a page" }
        expect(twice.count == 1 && twice.first?.app == "Verso", "once, and it says where it is from", "\(twice.map(\.app))")
        model.copyPrivately("a-made-up-secret")
        await pause(1300)
        expect(await isListed("a-made-up-secret"), "also a key or a code")
        expect(try await clips.list().first { $0.text == "a-made-up-secret" }?.app == "Verso", "which says where it is from")
        let pinned = try model.store.addBlock(to: nil, body: "A pin", pinned: true)
        try await model.notebook.copy(.item(.block(pinned)))
        await pause(1300)
        expect(try await !clips.list().contains { $0.text == "A pin" }, "nor a pin, which is in the list already")
        // The clipboard stays open beside Verso, and shows what is copied there
        controller.showPanel(.notebook); await pause(400)
        controller.toggleClipboard()
        await eventually("(beside the notebook)") { picker.open && picker.loaded == "" && !picker.rows.isEmpty }
        func top() -> String? { picker.rows.first { !$0.pinned }?.title }
        let marked = picker.current?.id, known = picker.rows.count
        model.copy("Copied while it is open")
        await eventually("a copy from Verso shows up at once") { top() == "Copied while it is open" }
        expect(picker.rows.count == known + 1 && picker.current?.id == marked, "without a change of what is chosen")
        if let index = picker.rows.firstIndex(where: { $0.title == "Copied while it is open" }) {
            let now = Date.now
            picker.clock = { now }
            model.copy("And one more")
            await eventually("(the rows make room)") { top() == "And one more" }
            picker.click(index, picker.rows[index].id, []); picker.chooseWhenReady(2, [])
            expect(picker.open && picker.action == nil, "a click or a number at that very moment chooses nothing by mistake")
            picker.clock = { .now }
        }
        try await model.notebook.copy(.item(.block(words)))
        await eventually("a block of a page too, and only once") { top() == "Copied from a page" && picker.rows.count { $0.title == "Copied from a page" } == 1 }
        // ⌘C in one of Verso's fields, as the menu does it
        NotificationCenter.default.post(name: NSMenu.willSendActionNotification, object: nil)
        let field = NSTextView(); field.isRichText = true; field.string = "Selected in a field"; field.selectAll(nil)
        board.clearContents()
        expect(field.writeSelection(to: board, types: field.writablePasteboardTypes), "(⌘C)")
        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: nil)
        await eventually("and what is copied with ⌘C") { top() == "Selected in a field" }
        expect(try await clips.list().first { $0.text == "Selected in a field" }?.app == "Verso", "which says where it is from")
        picker.query = "one more"
        await eventually("(a search)") { picker.loaded == "one more" && !picker.rows.isEmpty }
        model.copy("Yet one more thing")
        await eventually("a search takes it in as well") { picker.rows.contains { $0.title == "Yet one more thing" } }
        if let list = picker.panel { await Hands(window: list).escapeKey() }
        expect(!picker.open && panel.isOpen, "(closed)")
        // Verso is open, but somebody works in another app
        model.isPinned = true
        controller.showPanel(.tasks); await pause(400)
        key = nil
        await choose("milk and eggs")
        expect(sent == 1 && panel.isOpen && model.issueDraft.isEmpty, "with the keyboard in another app it goes there, as always", "\(sent)")
    }
}
