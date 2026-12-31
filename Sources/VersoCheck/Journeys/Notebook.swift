import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func notebook() async throws {
        let folder = ProcessInfo.processInfo.environment["VERSO_PAGES"]
        for width in folder == nil ? [440] : [440, 509] {
            try await notebook(width, folder)
        }
    }

    private static func notebook(_ width: Int, _ folder: String?) async throws {
        let controller = try await makeController(demo: false, line: PretendLine())
        let model = controller.model, store = model.store, desk = model.notebook, board = desk.board
        let prefs = model.prefs
        prefs.theme = .flexoki
        prefs.opacity = 1
        prefs.accentFromIcon = false
        model.setFeature(.ask, on: true)
        prefs.asksWhom = .claude
        prefs.panelSize = CGSize(width: width, height: 380)
        RowButtonsForTests.areAlwaysMade = false
        defer { RowButtonsForTests.areAlwaysMade = true; finish(controller); board.releaseGlobally() }
        desk.permission = { .ask }
        controller.start()
        controller.engine.stop()
        controller.showPanel(.notebook)
        guard let panel = controller.panel else { throw CheckProblem("The panel didn’t open.") }
        await eventually("the notebook opens") { panel.isOpen && !panel.isTravelling }
        let hands = Hands(window: panel)
        await desk.ready()
        guard let clips = desk.clips else { throw CheckProblem("The clipboard didn’t open.") }
        func look(_ name: String) async {
            if ["off", "permission", "denied", "empty", "paused"].contains(name) {
                await eventually("search leaves the keyboard alone when \(name)") { !(panel.firstResponder is NSTextView) }
            }
            guard let folder else { return }
            model.clearNotice()
            for side in ["dark", "light"] {
                prefs.appearance = side == "dark" ? .dark : .light
                await pause(320)
                // Switching the appearance can lay out the long settings list again.
                if name.hasPrefix("maccy"), let row = await hands.waitFor("Bring over…", role: "AXButton") {
                    hands.scroll(to: row.frame)
                    await pause(200)
                }
                if name == "settings" || name == "clear" {
                    let button = name == "settings" ? "Clear unpinned copies…" : "Clear"
                    for _ in 0..<3 {
                        guard let row = await hands.waitFor(button, role: "AXButton"),
                              let list = hands.lists.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { break }
                        // At 440 the privacy note wraps onto a second line. Keep the heading in view.
                        let margin: CGFloat = width == 440 ? 12 : 26
                        let delta = panel.frame.minY + margin - row.frame.minY
                        if abs(delta) < 2 { break }
                        let clip = list.contentView
                        clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + delta))
                        list.reflectScrolledClipView(clip)
                        await pause(200)
                    }
                }
                Shell2.shoot(panel, "\(folder)/\(name)-\(width)-\(side).png")
            }
        }
        func enter(_ text: String, replacing previous: String) async {
            guard await hands.ready(with: previous) else { return expect(false, "ready to edit \(previous)") }
            await hands.type(text)
            await hands.enter()
        }

        func doubleClick(_ name: String) async {
            guard let button = await hands.waitFor(name, role: "AXButton") else { return expect(false, "find \(name)") }
            await twice(hands, button.frame)
        }

        part = "notebook clipboard"
        expect(!desk.options.enabled && desk.watch.timer == nil, "keeping copies starts off")
        await look("off")
        expect(await hands.click("Keep what I copy", role: "AXButton"), "switch it on here")
        expect(await hands.sees("Choose Always Allow for Verso under Paste from Other Apps."), "Ask every time needs a settings change")
        expect(await hands.sees("System Settings…"), "permission explains where to allow paste")
        await look("permission")
        desk.permission = { .alwaysDeny }
        desk.watch.refresh()
        expect(await hands.sees("macOS doesn't let me see copies."), "a way back after denying access")
        await look("denied")
        desk.permission = { .alwaysAllow }
        desk.watch.refresh()
        await look("empty")
        await hands.click("Pause", role: "AXButton")
        expect(await hands.sees("Paused until"), "pauses for an hour")
        await look("paused")
        await hands.click("Resume", role: "AXButton")
        await eventually("watching again") { desk.watch.state == .watching }
        board.clearContents()
        board.setData(Data(count: Copied.pictureLimit + 1), forType: .png)
        desk.watch.poll()
        await desk.watch.pending?.value
        expect(await hands.sees("That picture was too large to keep."), "a skipped picture gets a quiet explanation")
        await look("too-large")
        let command = "kubectl rollout restart deploy/api"
        board.clearContents()
        board.setString(command, forType: .string)
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        expect(try await clips.list().first?.text == command, "a new copy is saved")
        let otherCopy = try await clips.add(text: "the next row")
        expect(await hands.sees("the next row"), "a second copy above the first")
        board.clearContents()
        await doubleClick(command)
        expect(board.string(forType: .string) == command, "the second click does not copy the row that moved underneath")
        try await clips.delete(otherCopy.id)
        await desk.watch.pending?.value
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        expect(try await clips.list().count == 1, "the app’s own copy is skipped")
        RowButtonsForTests.areAlwaysMade = true
        model.show(.ideas)
        await pause(100)
        model.show(.notebook)
        await hands.click("To book…", role: "AXButton")
        expect(await hands.sees("Choose New page"), "filing explains how to start")
        expect(hands.find("Recent pages") == nil, "no empty heading")
        await look("filing-empty")
        await hands.click("Cancel")
        await hands.click("Pin", role: "AXButton")
        await eventually("pin goes to the notebook") { (try? store.pins().count) == 1 }
        expect(try await clips.list().isEmpty, "the clipboard lets it go")
        MenuHand.titles = []
        await hands.click("More for this copy")
        expect(MenuHand.titles.contains("Shortcut"), "the pin has its own shortcut submenu")
        RowButtonsForTests.areAlwaysMade = false
        part = "notebook books"
        await hands.click("Books", role: "AXButton")
        await look("no-books")
        await doubleClick("New book")
        await enter("Deploy guide", replacing: "")
        await doubleClick("Add chapter")
        await enter("Staging", replacing: "")
        await doubleClick("Add page")
        await enter("Restart the web", replacing: "")
        guard let page = desk.pageID, let chapter = desk.chapterID, let book = desk.bookID else { return expect(false, "a new page in its book") }
        expect(try store.books().count == 1 && store.chapters(of: book).count == 1 && store.pages(of: chapter).count == 1, "double clicks add one of each")
        expect(try store.book(book)?.title == "Deploy guide" && store.chapter(chapter)?.title == "Staging" && store.page(page)?.title == "Restart the web", "titles save on Return")
        await doubleClick("Add text")
        await enter("Only when the health check stays red for five minutes.", replacing: "")
        // More than one line, with the real key
        await doubleClick("Add text")
        expect(await hands.ready(with: ""), "(another one)")
        await hands.type("Call Ravi first.")
        await hands.press("\r", code: 36, modifiers: .shift)
        await hands.key("\r", code: 36, .command)
        await hands.type("Then look at the logs.")
        expect((panel.firstResponder as? NSTextView)?.string == "Call Ravi first.\n\nThen look at the logs.", "⇧Return and ⌘Return start a new line", (panel.firstResponder as? NSTextView)?.string ?? "nil")
        await look("paragraph")
        await hands.escape()
        await eventually("Escape keeps a paragraph") { (try? store.blocks(of: page).last?.body) == "Call Ravi first.\n\nThen look at the logs." && desk.editing == nil }
        if let block = try store.blocks(of: page).last {
            desk.edit(.block(block.id))
            expect(await hands.ready(with: block.body), "(open again)")
            await hands.type(" Slowly.")
            await hands.enter()
            await eventually("Return saves it") { (try? store.block(block.id)?.body) == block.body + " Slowly." && desk.editing == nil }
            try store.delete(.block(block.id))
        }
        await doubleClick("Add code")
        expect(await hands.ready(with: ""), "type code")
        await hands.type("kubectl rollout restart deploy/web")
        expect(await hands.sees("Shell"), "the language stays visible while editing")
        expect(await hands.sees("Add picture"), "a page accepts pictures")
        await eventually("the requested block scrolls into view just once") { desk.reveal == nil }
        await look("editing")
        controller.closePanel()
        expect(try store.blocks(of: page).count == 2, "a double click adds just one block")
        expect(try store.blocks(of: page).last?.body == "kubectl rollout restart deploy/web", "closing saves an unfinished edit")
        controller.showPanel(.notebook)
        await eventually("the book opens again") { panel.isOpen && !panel.isTravelling }
        desk.finishEditing()
        if let code = try store.blocks(of: page).last {
            try store.editBlock(code.id, body: "kubectl rollout restart \\\n  deploy/web -n staging\nkubectl rollout status deploy/web")
            await doubleClick("Pin block")
            expect(try store.block(code.id)?.pinned == true, "a double click pins the code once")
            try store.setPinKey(code.id, "r")
        }
        try store.addPage("Check the logs", to: chapter)
        let other = try store.addChapter("Production", to: book)
        try store.addPage("Before a release", to: other)
        try store.addPage("Roll back", to: other)
        expect(await hands.sees("Copy block"), "the editor gives way to the saved blocks")
        await look("books")
        await doubleClick("Pin page")
        await eventually("the menu shows a page") { controller.iconWindow.icon.makeMenu().items.contains { $0.title == "Open Restart the web" } }
        controller.lockChanged(true)
        expect(desk.watch.timer == nil, "no watching while locked")
        expect(!controller.iconWindow.icon.makeMenu().items.contains { $0.title.contains("Restart the web") || $0.title.contains("kubectl") }, "no pins on the lock screen")
        controller.lockChanged(false)
        expect(desk.watch.state == .watching, "watching resumes after unlocking")
        try store.setPagePinned(page, false)
        let worker = try await clips.add(kind: .code, text: "kubectl rollout restart deploy/worker", language: "shell", app: "Terminal")
        let sample = VStack(alignment: .leading, spacing: 14) {
            Label("Build failed", systemImage: "xmark.circle.fill").font(.system(size: 29, weight: .semibold))
            Text("Missing key in settings").font(.system(size: 20, design: .monospaced))
        }
        .foregroundStyle(.white).frame(width: 540, height: 300)
        .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
        guard let image = ImageRenderer(content: sample).cgImage else { throw CheckProblem("Picture missing.") }
        let picture = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try await clips.add(kind: .image, app: "Preview", picture: picture, width: image.width, height: image.height, words: "Build failed")
        await hands.click("Clipboard", role: "AXButton")
        expect(await hands.sees("Preview picture"), "pictures have previews")
        expect(await hands.sees("Command R"), "the pin's shortcut is available to VoiceOver")
        await look("clipboard")
        await hands.click("Preview picture")
        await look("preview")
        try desk.open(.page(page))
        expect(desk.preview == nil && desk.inBooks, "opening a page dismisses the preview")
        await hands.click("Clipboard", role: "AXButton")

        desk.destination = .clip(worker.id)
        expect(await hands.sees("Check the logs"), "filing finds existing pages")
        expect(await hands.sees("Recent pages"), "filing offers recent pages")
        await look("filing")
        await hands.click("Cancel", role: "AXButton")

        part = "notebook search"
        await hands.click("Search the notebook", role: "AXTextField")
        await hands.type("kubctl restrat")
        expect(await hands.sees("Showing results for"), "typos are explained")
        await look("search")
        await hands.press("\u{f701}", code: 125)
        expect(desk.search.selected == 1, "Down selects the next result")
        let expected = desk.search.hits.dropFirst().first?.id
        let selectedText: String?
        if case .item(.block(let id)) = expected { selectedText = try store.block(id)?.body } else { selectedText = nil }
        board.clearContents()
        await hands.enter()
        await eventually("Return copies the selection") { selectedText != nil && board.string(forType: .string) == selectedText }
        let oldVersion = clips.version
        await hands.press("\u{f701}", code: 125)
        await hands.enter()
        await eventually("Return copies the clipboard hit") { board.string(forType: .string) == worker.text }
        await eventually("the search refreshed in place") { clips.version > oldVersion && desk.search.completed == desk.request(desk.query) }
        board.clearContents()
        await hands.enter()
        await eventually("Return copies the same item after refresh") { board.string(forType: .string) == worker.text }
        func doubleClickResult() async {
            await eventually("ready to click the result") { desk.search.completed == desk.request(desk.query) || model.isSearching }
            let version = clips.version
            await doubleClick(worker.text)
            expect(clips.version == version + 1, "a double click copies one search result once")
        }
        await doubleClickResult()
        await hands.key("f", code: 3, .command)
        await eventually("search everything") { model.isSearching }
        model.searchText = "kubctl restrat"
        expect(await hands.sees("Notebook  3"), "the notebook has its own group")
        await look("everything")
        await doubleClickResult()

        if let idea = store.addIdea("Cypress checklist"), store.finishIdea(idea) {
            model.searchText = "cypress"
            let heading = await hands.waitFor("Done  1")?.frame
            let extra = try store.addBlock(to: nil, body: "Cypress notes")
            expect(await hands.sees("Notebook  1"), "new notebook matches arrive")
            expect(heading != nil && hands.find("Done  1")?.frame == heading, "the Done row stays under the pointer")
            try store.delete(.block(extra))
        } else { expect(false, "a finished idea for search") }

        part = "notebook settings"
        let source = desk.library.appending(path: "Application Support/Maccy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let db = try Database(path: source.appending(path: "Storage.sqlite").path)
        try db.execute("""
            CREATE TABLE ZHISTORYITEM (Z_PK INTEGER PRIMARY KEY, ZFIRSTCOPIEDAT TIMESTAMP, ZLASTCOPIEDAT TIMESTAMP,
                                       ZAPPLICATION VARCHAR, ZPIN VARCHAR, ZTITLE VARCHAR);
            CREATE TABLE ZHISTORYITEMCONTENT (Z_PK INTEGER PRIMARY KEY, ZITEM INTEGER, ZTYPE VARCHAR, ZVALUE BLOB);
            """)
        let date = (Date.now - 40 * 86400).timeIntervalSinceReferenceDate
        for i in 1...3 {
            try db.run("INSERT INTO ZHISTORYITEM VALUES (?, ?, ?, ?, ?, ?)", i, date, date, i == 3 ? "com.apple.Passwords" : "", i == 2 ? "b" : "", "Welcome")
            try db.run("INSERT INTO ZHISTORYITEMCONTENT VALUES (?, ?, ?, ?)", i, i, "public.utf8-plain-text", Data("Book list \(i)".utf8))
        }
        db.close()
        let (go, resume) = AsyncStream<Void>.makeStream()
        desk.maccy.open = { folders in
            for await _ in go { break }
            return try await MaccyReader.open(folders)
        }
        controller.showPanel(settings: true)
        expect(await hands.sees("Keep what I copy"), "settings include the clipboard")
        if let row = await hands.waitFor("Clear unpinned copies…", role: "AXButton") {
            hands.scroll(to: row.frame)
            await pause(300)
        }
        await hands.click("Clear unpinned copies…", role: "AXButton")
        expect(try await clips.list().count == 2 && desk.clearing, "clearing asks first")
        await hands.click("Cancel", role: "AXButton")
        expect(try await clips.list().count == 2 && !desk.clearing, "cancel keeps the copies")
        await look("settings")
        await hands.click("Clear unpinned copies…", role: "AXButton")
        await eventually("clear confirmation is visible") { desk.clearing }
        await look("clear")
        await hands.click("Clear", role: "AXButton")
        await eventually("a clear finishes") { model.toast?.text == "Cleared unpinned copies" }
        expect(try await clips.list().isEmpty && store.pins().count == 2, "only unpinned copies go")
        expect(await hands.sees("Copies from Maccy"), "only a local Maccy folder reveals the import")
        await look("maccy-before")
        expect(await hands.click("Bring over…", role: "AXButton"), "import is an explicit choice")
        expect(await hands.sees("Looking for copies…"), "the panel still answers during access")
        await look("maccy-during")
        resume.finish()
        await desk.maccy.task?.value
        expect(await hands.sees("Brought over 2 copies and 1 pin."), "the result stays beside the button")
        expect(try await clips.list().count == 2 && store.pins().count == 3 && desk.options.days == 0, "a copy from Passwords comes over too")
        await look("maccy-after")
        // With a second app there is a choice.
        try FileManager.default.createDirectory(at: desk.library.appending(path: "Application Support/com.raycast.macos"), withIntermediateDirectories: true)
        let list = desk.library.appending(path: "Application Support/Jumpcut/JCEngine.save")
        try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["jcList": [["Contents": "From Jumpcut"]]], format: .xml, options: 0).write(to: list)
        await desk.maccy.find(in: desk.library)
        expect(await hands.sees("Copies from another app"), "several apps share one row")
        desk.maccy.choose(.jumpcut)
        expect(await hands.sees("Quit Jumpcut first, so that it saves its latest copies."), "and each says what it needs")
        await look("maccy-choice")
        await hands.click("Bring over…", role: "AXButton")
        await desk.maccy.task?.value
        expect(await hands.sees("Brought over 1 copy and 0 pins."), "another app comes over as well")
        desk.maccy.choose(.raycast)
        var asked = false
        model.presentPicker = { _, answer in asked = true; answer(.cancel) }
        await hands.click("Choose file…", role: "AXButton")
        expect(asked && desk.maccy.task == nil, "Raycast wants a file, and cancelling does nothing")
        await hands.click("Notebook", role: "AXCheckBox")
        expect(!model.tabs.contains(.notebook), "the tab can be hidden")
        model.show(.notebook)
        expect(model.tab != .notebook && !desk.running, "the page and clipboard stop together")
        model.setFeature(.notebook, on: true)
        model.show(.notebook)
        desk.query = ""
        for index in 0..<29 { try store.addBlock(to: nil, body: "Another pin \(index)") }
        await eventually("a partial list of pins has no misleading count") {
            hands.find("Pinned", role: "AXButton")?.label == "Pinned"
        }
    }
}
