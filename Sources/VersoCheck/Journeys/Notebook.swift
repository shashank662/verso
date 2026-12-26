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
        prefs.asks = true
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
                if name == "settings" || name == "clear" {
                    let button = name == "settings" ? "Clear unpinned copies…" : "Clear"
                    for _ in 0..<3 {
                        guard let row = await hands.waitFor(button, role: "AXButton"),
                              let list = hands.lists.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { break }
                        let delta = panel.frame.minY + 26 - row.frame.minY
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
            await hands.key("a", code: 0, .command)
            await hands.type(text)
            await hands.enter()
        }

        part = "notebook clipboard"
        expect(!desk.options.enabled && desk.watch.timer == nil, "keeping copies starts off")
        await look("off")
        expect(await hands.click("Keep what I copy", role: "AXButton"), "switch it on here")
        await eventually("macOS may ask") { desk.watch.state == .needsPermission }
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
        let command = "kubectl rollout restart deploy/api"
        board.clearContents()
        board.setString(command, forType: .string)
        desk.watch.poll()
        await desk.watch.pending?.value
        await desk.saving?.value
        expect(try await clips.list().first?.text == command, "a new copy is saved")
        board.clearContents()
        expect(await hands.click(command, role: "AXButton"), "click the copy")
        await eventually("copied again") { board.string(forType: .string) == command }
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
        RowButtonsForTests.areAlwaysMade = false
        part = "notebook books"
        await hands.click("Books", role: "AXButton")
        await look("no-books")
        await hands.click("New book")
        await enter("Deploy guide", replacing: "New book")
        await hands.click("Add chapter")
        await enter("Staging", replacing: "New chapter")
        await hands.click("Add page")
        await enter("Restart the web", replacing: "New page")
        guard let page = desk.pageID, let chapter = desk.chapterID, let book = desk.bookID else { return expect(false, "a new page in its book") }
        expect(try store.book(book)?.title == "Deploy guide" && store.chapter(chapter)?.title == "Staging" && store.page(page)?.title == "Restart the web", "titles save on Return")
        expect(await hands.click("Add text", role: "AXButton"), "add a text block")
        await enter("Only when the health check stays red for five minutes.", replacing: "")
        expect(await hands.click("Add code", role: "AXButton"), "add a code block")
        expect(await hands.ready(with: ""), "type code")
        await hands.type("kubectl rollout restart deploy/web")
        expect(await hands.sees("Shell"), "the language stays visible while editing")
        expect(await hands.sees("Add picture"), "a page accepts pictures")
        await eventually("the requested block scrolls into view just once") { desk.reveal == nil }
        await look("editing")
        controller.closePanel()
        expect(try store.blocks(of: page).last?.body == "kubectl rollout restart deploy/web", "closing saves an unfinished edit")
        controller.showPanel(.notebook)
        await eventually("the book opens again") { panel.isOpen && !panel.isTravelling }
        desk.finishEditing()
        if let code = try store.blocks(of: page).last {
            try store.editBlock(code.id, body: "kubectl rollout restart \\\n  deploy/web -n staging\nkubectl rollout status deploy/web")
            try store.setBlockPinned(code.id, true)
        }
        try store.addPage("Check the logs", to: chapter)
        let other = try store.addChapter("Production", to: book)
        try store.addPage("Before a release", to: other)
        try store.addPage("Roll back", to: other)
        expect(await hands.sees("Copy block"), "the editor gives way to the saved blocks")
        await look("books")
        await hands.click("Pin page")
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
        await look("clipboard")
        await hands.click("Preview picture")
        await look("preview")
        await hands.click("Back")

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
        await hands.key("f", code: 3, .command)
        await eventually("search everything") { model.isSearching }
        model.searchText = "kubctl restrat"
        expect(await hands.sees("Notebook  3"), "the notebook has its own group")
        await look("everything")

        part = "notebook settings"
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
        await hands.click("Show Notebook", role: "AXButton")
        expect(!model.tabs.contains(.notebook), "the tab can be hidden")
        model.show(.notebook)
        expect(model.tab == .notebook, "a hidden tab can still open")
    }
}
