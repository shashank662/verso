import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// From page to page without a pointer.
    static func keys() async throws {
        let controller = try await makeController(line: PretendLine()), model = controller.model
        defer { finish(controller) }
        model.setFeature(.notebook, on: true)
        controller.start()
        controller.showPanel(.tasks); await pause(500)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), look = ProcessInfo.processInfo.environment["VERSO_LOOK"]
        func hold(_ keys: NSEvent.ModifierFlags) {
            if let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55) { panel.sendEvent(event) }
        }
        func press(_ tab: AppModel.Tab) async {
            guard let i = model.tabs.firstIndex(of: tab) else { return expect(false, "\(tab) is there") }
            await hands.key("\(i + 1)", code: [18, 19, 20, 21, 23, 22, 26, 28][i], .command)
        }
        hold(.command); await pause(100); hold([])
        await pause(400)
        expect(!model.showsKeys, "a quick ⌘C shows nothing")
        hold([.command, .shift]); await pause(450)
        expect(!model.showsKeys, "nor does another combination")
        hold(.command)
        await eventually("holding ⌘ shows the numbers") { model.showsKeys }
        await pause(150)
        if let look { Shell2.shoot(panel, look + "/keys-tasks.png") }
        // The first press leads to a page as it was left, and the next ones through its parts
        await press(.notebook)
        expect(model.tab == .notebook && !model.notebook.inBooks, "⌘ and the number open the notebook")
        await pause(200)
        if let look { Shell2.shoot(panel, look + "/keys-notebook.png") }
        await press(.notebook)
        expect(model.notebook.inBooks, "once more leads to the books")
        await press(.notebook)
        expect(!model.notebook.inBooks, "and once more back")
        await press(.notebook); await press(.tasks); await press(.notebook)
        expect(model.notebook.inBooks, "coming back, it is as it was left")
        await press(.watch)
        expect(model.tab == .watch && model.watchPage == .list, "Watch")
        var pages: [AppModel.WatchPage] = []
        for _ in 0..<3 { await press(.watch); pages.append(model.watchPage) }
        expect(pages == [.alerts, .mac, .list], "all three pages of Watch, and round again", "\(pages)")
        await press(.watch); await pause(200)
        if let look { Shell2.shoot(panel, look + "/keys-watch.png") }
        model.prefs.watchesMac = false; model.watchPage = .alerts
        await press(.watch)
        expect(model.watchPage == .list, "without This Mac there are two")
        await press(.ask)
        expect(model.tab == .ask && !model.ask.sessions.isShown, "Ask")
        await press(.ask)
        expect(model.ask.sessions.isShown, "and the sessions on this Mac")
        await press(.tasks); await press(.tasks)
        expect(model.tab == .tasks, "a page without parts stays")
        // Settings and the search are in front of a page, so the number only leads back to it
        model.show(.notebook); model.notebook.inBooks = false
        model.showsSettings = true; await pause(100)
        await press(.notebook)
        expect(!model.showsSettings && model.tab == .notebook && !model.notebook.inBooks, "from Settings it leads back to the page")
        // Half a sentence is saved on the way
        let page = try model.notebook.newPage(in: nil, book: nil)
        model.notebook.finishEditing(); await pause(300)
        model.notebook.add(to: page, code: false); await pause(300)
        await hands.type("Half a sentence")
        await press(.notebook)
        let saved = try model.store.blocks(of: page).first?.body
        expect(!model.notebook.inBooks && saved == "Half a sentence", "what is being typed is saved")
        hold([])
        await eventually("letting go hides them") { !model.showsKeys }
        hold(.command)
        await eventually("(again)") { model.showsKeys }
        controller.closePanel()
        expect(!model.showsKeys, "and so does closing")
    }
}
