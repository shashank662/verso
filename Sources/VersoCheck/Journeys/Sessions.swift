import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// All invented. Every title and every folder has this in it, so that it can be looked for on the disk.
    private static let mark = "Quokka"

    private static func invented(in folder: URL) -> [AssistantSession] {
        let garden = folder.appending(path: "\(mark) garden").path, now = Date.now
        func one(_ who: Assistant, _ title: String, _ place: String, _ hours: Double) -> AssistantSession {
            let id = UUID().uuidString.lowercased()
            return AssistantSession(who, id, title: "\(title) \(mark)", folder: place, date: now.addingTimeInterval(-hours * 3600), link: who == .t3code ? "https://app.t3.codes/threads/e/\(id)" : "")
        }
        let first = [
            one(.claude, "Plan the pond for the", garden, 0.1), one(.t3code, "Opening hours of the", "/Users/anna/\(mark) cafe", 0.4), one(.chatgpt, "A logo with a", "/Users/anna/\(mark) cafe", 1),
            one(.claude, "Why does the watering stop as soon as it rains, although the sensor is dry and nobody has touched the settings of the", garden, 26),
            one(.t3code, "Menu in three languages for the", "/Users/anna/the-really-very-long-name-of-a-folder-that-nobody-could-ever-fit-into-one-line-\(mark)-cafe", 30),
            one(.claude, "Sort the photos of the", "/Users/anna/gone \(mark)", 50),
        ]
        return first + (1...18).map { one([.claude, .chatgpt, .t3code][$0 % 3], "Older work \($0) on the", "/Users/anna/\(mark) cafe", 60 + Double($0) * 20) }
    }

    /// What there is in Claude Code, Codex and T3 Code already, and the way there.
    static func sessions() async throws {
        let line = PretendLine(), controller = try await makeController(demo: false, line: line)
        let place = controller.store.home.root.deletingLastPathComponent().appending(path: "verso-place-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: place) }
        let all = invented(in: place), model = controller.model, desk = model.ask.sessions
        try FileManager.default.createDirectory(atPath: all[0].folder, withIntermediateDirectories: true)
        line.already = AssistantSessions(all)
        controller.prefs.askFolders = ["/Users/anna/shop"]
        controller.prefs.panelSize = Preferences.smallestPanel
        var visited: [String] = [], browsed: [URL] = []
        model.app = PretendLine.app
        // Nothing else may be used for a session: `visit` writes down where it went.
        model.visitIn = { link, _ in expect(false, "a session is opened another way", "\(link)") }
        model.browse = { expect(false, "a session is opened another way", "\($0)") }
        var works = true
        model.launch = { link, app in
            if let app { visited.append("\(app.lastPathComponent) \(link.absoluteString)") } else { browsed.append(link) }
            return works
        }
        desk.scripts = place.appending(path: "Terminal", directoryHint: .isDirectory)
        desk.scriptAge = .seconds(1)
        model.tool = { _ in "/opt/tools/claude" }
        model.ask.begin("My own chat", shows: false)
        await eventually("(asked)") { line.calls.count == 1 }
        line.calls[0].say("Yes"); line.calls[0].end()

        // When it looks
        expect(desk.patience >= .seconds(10), "not in the first seconds")
        desk.patience = .milliseconds(400)
        controller.start()
        await pause(150)
        expect(line.sessionLooks.isEmpty && !desk.isLooking, "the start itself waits for nothing")
        await eventually("a while later it looks") { desk.all.count == all.count }
        controller.wake()
        controller.showPanel(.ask)
        await pause(700)
        expect(line.sessionLooks == [["/Users/anna/shop"]], "once, and not again for waking up or opening the page", "\(line.sessionLooks)")
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel)

        // The page
        expect(await hands.sees("My own chat"), "Verso’s own chats come first")
        expect(hands.find("On this Mac") != nil && hands.find(all[0].title) == nil, "the others are one click away")
        await hands.click("On this Mac")
        expect(await hands.sees(all[0].title), "and here they are")
        await pause(300)
        let rows = hands.things().filter { thing in thing.role == "AXButton" && all.contains { $0.title == thing.label } }.sorted { $0.frame.maxY > $1.frame.maxY }
        expect(rows.prefix(3).map(\.label) == all.prefix(3).map(\.title), "the latest first", "\(rows.map(\.label))")
        expect(rows.count { panel.frame.contains($0.frame) } >= 3, "several fit into the smallest window", "\(rows.map(\.frame)) in \(panel.frame)")
        expect(rows.allSatisfy { $0.frame.minX >= panel.frame.minX && $0.frame.maxX <= panel.frame.maxX && $0.frame.height == rows[0].frame.height }, "long words make no row wider or higher")
        expect(rows.first?.value.contains("\(mark) garden · Claude Code") == true, "with its folder and app", "\(rows.first?.value ?? "")")
        if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] {
            Shell2.shoot(panel, "\(folder)/sessions-small.png")
            for (name, look) in [("light", Preferences.Appearance.light), ("dark", .dark)] {
                controller.prefs.appearance = look
                await pause(500)
                Shell2.shoot(panel, "\(folder)/sessions-\(name).png")
            }
        }

        // Finding one
        await hands.click("Title or folder")
        _ = await hands.ready(with: "")
        await hands.type("CAFE logo")
        await eventually("words are looked for in titles and folders") { desk.shown.map(\.id) == [all[2].id] }
        expect(await hands.sees(all[2].title) && hands.find(all[0].title) == nil, "and the rest is gone")
        await hands.type(" nowhere")
        expect(await hands.sees("Nothing found"), "it says when there is nothing")
        await hands.escape()
        await eventually("Escape empties the field and leaves the page open") { desk.text.isEmpty && panel.isOpen && desk.isShown }
        desk.app = .t3code
        expect(desk.shown.count == all.count { $0.assistant == .t3code } && desk.shown.allSatisfy { $0.assistant == .t3code }, "only those of one app")
        desk.app = nil
        await pause(200)

        try await opening(all, hands, controller, line, visited: { visited }, browsed: { browsed }, works: { works = $0 })
        try staysInMemory(controller, all)

        // Somebody aims at a row while T3 Code answers. Here the pointer is only said to be there: a hidden window has none.
        func row(_ title: String) -> CGRect? { hands.things().first { $0.role == "AXButton" && $0.label == title }?.frame }
        let newcomer = AssistantSession(.t3code, "new", title: "Just begun \(mark)", folder: "/Users/anna/\(mark) cafe", date: .now)
        let before = row(all[0].title)
        desk.isAimedAt = true
        line.already = AssistantSessions([newcomer] + all)
        desk.look()
        await eventually("(looked)") { line.sessionLooks.count == 2 && !desk.isLooking }
        await pause(150)
        expect(before != nil && row(all[0].title) == before && hands.find(newcomer.title) == nil, "nothing moves under the pointer")
        controller.closePanel()
        await eventually("a panel that closes under the pointer doesn’t hold it back for ever") { desk.all.first?.id == newcomer.id }
        controller.showPanel(.ask)
        await eventually("(open again)") { panel.isOpen && !panel.isTravelling }

        // Looking by hand, and what comes too late
        line.already = AssistantSessions([all[0]], problem: "T3 Code isn’t running. Open it and try again.", leftOut: 2, beyond: 1)
        await hands.click("Look again")
        let threads = all.filter { $0.assistant == .t3code }
        await eventually("a button looks again, and the threads from before are still there") { desk.all.count == 2 + threads.count && line.sessionLooks.count == 3 && !desk.isLooking }
        expect(await hands.sees("Threads from 2 folders may be missing. T3 Code couldn’t say which project they belong to."), "nothing is left out in silence")
        expect(await hands.sees("I ask about 12 projects besides those you chose. Threads from 1 folder are left out. Choose their projects under Chats, T3 Code."), "and the limit has a sentence of its own")
        expect(await hands.sees("T3 Code isn’t running. Open it and try again."), "it says what is missing")
        await hands.click("Chats")
        await eventually("(back to the chats)") { !desk.isShown }
        line.holdsSessions = true
        await hands.click("On this Mac")
        await eventually("coming back to the page asks once more, because something was missing") { line.sessionLooks.count == 4 && desk.isLooking }
        expect(desk.all.count == 2 + threads.count, "meanwhile the old ones stay")

        // Switched off
        model.showsSettings = true
        guard let toggle = await hands.waitFor("Sessions on this Mac", role: "AXCheckBox") else { return expect(false, "there is a switch in Settings") }
        hands.scroll(to: toggle.frame)
        await pause(200)
        if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { Shell2.shoot(panel, "\(folder)/sessions-settings.png") }
        await hands.click("Sessions on this Mac", role: "AXCheckBox")
        await eventually("which forgets them all") { !controller.prefs.findsSessions && desk.all.isEmpty && !desk.isShown }
        line.holdsSessions = false
        await pause(200)
        expect(desk.all.isEmpty && !desk.isLooking, "a look that was on its way brings nothing back")
        model.showsSettings = false
        expect(await hands.sees("My own chat"), "Ask is what it was")
        expect(hands.find("On this Mac") == nil, "without a trace of the others")
        desk.lookDaily(); desk.look()
        await pause(500)
        expect(line.sessionLooks.count == 4, "off means that nobody looks")
        expect(Preferences(store: controller.store).findsSessions == false, "and stays off after a restart")
        desk.turn(on: true)
        await eventually("on again, it looks at once") { desk.all.count == 1 && line.sessionLooks.count == 5 && !desk.isLooking }
        line.already = AssistantSessions(places: ["~/.claude/projects", "~/.codex/sessions", "T3 Code"])
        desk.look()
        await eventually("(nothing there)") { desk.all.isEmpty && !desk.isLooking }
        await hands.click("On this Mac")
        expect(await hands.sees("I looked in ~/.claude/projects, ~/.codex/sessions, and T3 Code."), "an empty list says where it has looked")
        if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { await pause(300); Shell2.shoot(panel, "\(folder)/sessions-empty.png") }
        model.setFeature(.ask, on: false)
        expect(desk.all.isEmpty && !desk.isOn, "without Ask there are none either")
        finish(controller)

        // With nothing but Antigravity there is nothing to list.
        let alone = try await makeController(demo: false, line: PretendLine([.antigravity]))
        expect(alone.model.ask.isAvailable && !alone.model.ask.offersSessions, "no empty list for somebody who has none of the three")
        alone.store.db.close()
    }

    /// A test that forgets its stand-ins, and uses every way out.
    static func shut() async throws {
        let controller = try await makeController(demo: false), model = controller.model
        let page = "https://example.com/verso-\(UUID().uuidString)"
        guard let link = URL(string: page) else { return expect(false, "(a link)") }
        func stays(_ what: String, _ way: () async -> Void) async {
            await way()
            await pause(60)
            expect(wentOut.isEmpty, "\(what) stays shut in a test", "\(wentOut)")
            wentOut = []
        }
        await stays("a page") { model.browse(link) }
        await stays("a page that is remembered") { model.visit(link) }
        await stays("a link for one app") { model.visitIn(link, URL(filePath: "/Applications/Nothing.app")) }
        await stays("a session in its app") { let opened = await model.launch(link, URL(filePath: "/Applications/Nothing.app")); expect(!opened, "and says so") }
        await stays("a session in the usual app") { let opened = await model.launch(link, nil); expect(!opened, "and says so") }
        // The apps are said to be there, and only the last step is what a test has by itself.
        model.app = PretendLine.app
        for one in invented(in: controller.store.home.root) where one.assistant != .claude { await stays("a click on a session of \(one.app)") { model.open(one) } }
        model.app = { _ in nil }
        model.tool = { _ in "/opt/tools/claude" }
        model.ask.sessions.scripts = controller.store.home.root.appending(path: "Terminal", directoryHint: .isDirectory)
        await stays("the terminal") { model.open(AssistantSession(.claude, UUID().uuidString, title: "x", folder: controller.store.home.root.path, date: .now)); await pause(200) }
        await stays("an alert with a page") { model.open(Alert(id: 1, watchID: nil, title: "x", body: "", details: [], link: page, level: .info, createdAt: .now, seen: true)) }
        await stays("the Finder") { Outside.show([controller.store.home.database]) }
        for one in [SystemSettings.microphone, .notifications, .calendars, .accounts] { await stays("System Settings") { SystemSettings.open(one) } }
        await stays("the phone’s setup") { model.phone.browse(link) }
        expect(!Outside.isOpen, "only the installed app opens the door")
        // And should something go past the door, the net holds.
        NSWorkspace.shared.open(link)
        NSWorkspace.shared.activateFileViewerSelecting([controller.store.home.database])
        _ = try? await NSWorkspace.shared.open(link, configuration: .init())
        _ = try? await NSWorkspace.shared.open([link], withApplicationAt: URL(filePath: "/Applications/Nothing.app"), configuration: .init())
        _ = try? await NSWorkspace.shared.openApplication(at: URL(filePath: "/Applications/Nothing.app"), configuration: .init())
        expect(wentOut.count == 5, "every other way ends in the net", "\(wentOut)")
        wentOut = []
        finish(controller)
    }

    private static func opening(_ all: [AssistantSession], _ hands: Hands, _ controller: Controller, _ line: PretendLine, visited: () -> [String], browsed: () -> [URL], works: (Bool) -> Void) async throws {
        let model = controller.model, claude = all[0], thread = all[1], codex = all[2], chats = controller.store.chats.count
        await hands.click(claude.title)
        await eventually("Claude Code opens in its app") { visited().last == "com.anthropic.claude.app claude://resume?session=\(claude.session)" }
        await hands.click(thread.title)
        await eventually("a thread in T3 Code") { visited().last == "com.t3tools.t3code.app t3code://threads/e/\(thread.session)" }
        await hands.click(codex.title)
        await eventually("and one of Codex in ChatGPT") { visited().last == "com.openai.chat.app codex://threads/\(codex.session)" }
        expect(visited().count == 3 && browsed().isEmpty && line.calls.count == 1 && controller.store.chats.count == chats, "Verso itself asks nothing and begins no chat")

        // A double click, and the folder is gone
        await pause(Int(NSEvent.doubleClickInterval * 1000) + 50)
        model.open(codex); model.open(codex)
        await eventually("(opened again)") { visited().count == 4 }
        model.open(all[5])
        await eventually("it says when the folder is gone") { model.toast?.text.contains("isn’t there any more") == true }
        // Without the apps, or with another one that has taken over their links
        model.app = { link in link.scheme == "https" ? (URL(filePath: "/Applications/Safari.app"), "com.apple.Safari") : link.scheme == "codex" ? (URL(filePath: "/Applications/Other.app"), "com.example.other") : nil }
        await pause(Int(NSEvent.doubleClickInterval * 1000) + 50)
        model.open(codex)
        await eventually("and when the app is") { model.toast?.text == "ChatGPT can’t be opened. Is its app still there?" }
        model.open(thread)
        await eventually("a thread can be seen on the web instead") { browsed().last?.absoluteString == thread.link }
        model.open(claude)
        await eventually("and Claude Code in a terminal") { browsed().last?.pathExtension == "command" }
        if let file = browsed().last, file.isFileURL {
            let script = (try? String(contentsOf: file, encoding: .utf8)) ?? "", rights = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            expect(script == claude.script("/opt/tools/claude") && !script.contains(claude.title) && rights == 0o700, "for nobody else to read, and without its title", "\(script) \(rights ?? 0)")
            await eventually("what no terminal has opened is gone after a while") { !FileManager.default.fileExists(atPath: file.path) }
        }
        model.tool = { _ in nil }
        await pause(Int(NSEvent.doubleClickInterval * 1000) + 50)
        model.open(claude)
        await eventually("without the tool it says so") { model.toast?.text == "Claude Code can’t be opened. Is it still on this Mac?" }
        expect(visited().count == 4 && browsed().count == 2, "a double click opens it once, and nothing else was opened", "\(visited())")

        // When macOS can't open it
        works(false)
        model.tool = { _ in "/opt/tools/claude" }
        await pause(Int(NSEvent.doubleClickInterval * 1000) + 50)
        model.open(claude)
        await eventually("a terminal that doesn’t open is no secret") { model.toast?.text.hasPrefix("The terminal didn’t open") == true }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: model.ask.sessions.scripts.path)) ?? ["?"]
        expect(left.isEmpty, "and its file is gone at once", "\(left.count)")
        model.app = PretendLine.app
        await pause(Int(NSEvent.doubleClickInterval * 1000) + 50)
        model.open(codex)
        await eventually("nor is an app") { model.toast?.text == "Codex didn’t open. Try again in a moment." }
        works(true)

        model.copyCommand(claude)
        let board = model.notebook.board
        expect(board.string(forType: .string) == "cd '\(claude.folder)' && claude --resume \(claude.session)", "the command can be copied", "\(board.string(forType: .string) ?? "")")
        expect(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true, "and other clipboard managers leave it out")
        model.app = PretendLine.app
    }

    /// The database with the settings, its backup, and whatever else Verso writes.
    private static func staysInMemory(_ controller: Controller, _ all: [AssistantSession]) throws {
        let store = controller.store, home = store.home
        controller.model.saveDrafts()
        controller.prefs.flush()
        try home.backUp(now: .now.addingTimeInterval(86_400), calendar: store.calendar)
        var files: Set<String> = [], found: [String] = []
        for case let file as URL in FileManager.default.enumerator(at: home.root, includingPropertiesForKeys: nil) ?? .init() {
            guard let data = try? Data(contentsOf: file) else { continue }
            files.insert(file.lastPathComponent)
            // Its own names, and what the tools call them
            if data.range(of: Data(mark.utf8)) != nil || all.contains(where: { data.range(of: Data($0.session.utf8)) != nil }) { found.append(file.lastPathComponent) }
        }
        expect(files.contains("verso.sqlite") && files.contains(where: { $0.hasPrefix("verso-") }) && found.isEmpty, "nothing of it is on the disk, nor in a backup", "\(files), \(found)")
        let hits = store.search(mark, corrections: [:])
        expect(hits.map { $0.ideas.isEmpty && $0.issues.isEmpty && $0.reminders.isEmpty } ?? true && store.chats(containing: mark).isEmpty, "and the search knows nothing of it")
    }
}
