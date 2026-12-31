import Synchronization
import AppKit
@testable import VersoCore
@testable import VersoUI

/// Assistants that say what a test wants, when it wants it.
final class PretendLine: AssistantLine, @unchecked Sendable {
    /// One question, and the way to answer it.
    final class Call: @unchecked Sendable {
        let question: AssistantQuestion, run: String?, heard: Heard
        private let lock = NSLock()
        private var isOver = false
        private(set) var wasStopped = false
        init(_ question: AssistantQuestion, run: String?, heard: @escaping Heard) { (self.question, self.run, self.heard) = (question, run, heard) }

        func say(_ text: String, session: String = "s-1", run: String = "", link: String = "") { heard(.began(session: session, run: run, link: link)); heard(.text(text)) }
        func end(_ event: AssistantEvent = .done) { heard(event); lock.withLock { isOver = true } }
        fileprivate func wait() async {
            while !lock.withLock({ isOver }) { if Task.isCancelled { wasStopped = true; return }; try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    private let lock = NSLock()
    private var all: [Call] = [], here: Set<Assistant>, list: Result<[AssistantThread], CheckProblem> = .success([]), words: [AssistantThread.Said]?, place = AssistantFind.nowhere, wanted: [AssistantQuestion] = []
    /// Where a question is that nothing was heard of, and which ones were looked for.
    var found: AssistantFind { get { lock.withLock { place } } set { lock.withLock { place = newValue } } }
    var searches: [AssistantQuestion] { lock.withLock { wanted } }
    func find(_ question: AssistantQuestion, since: Date, known: Set<String>) async -> AssistantFind { lock.withLock { wanted.append(question); return place } }

    private var away: Set<Assistant> = [], checked: [Assistant] = []
    var signedOut: Set<Assistant> { get { lock.withLock { away } } set { lock.withLock { away = newValue } } }
    var looks: [Assistant] { lock.withLock { checked } }
    func isSignedIn(_ assistant: Assistant) async -> Bool? {
        lock.withLock { checked.append(assistant); return assistant == .t3code ? nil : !away.contains(assistant) }
    }

    private var there = AssistantSessions(), sought: [[String]] = [], isHeld = false
    /// What is in the apps already, how often somebody looked and for which projects, and whether a look takes for ever.
    var already: AssistantSessions { get { lock.withLock { there } } set { lock.withLock { there = newValue } } }
    var sessionLooks: [[String]] { lock.withLock { sought } }
    var holdsSessions: Bool { get { lock.withLock { isHeld } } set { lock.withLock { isHeld = newValue } } }
    func sessions(in places: [String]) -> AsyncStream<AssistantSessions> {
        lock.withLock { sought.append(places) }
        return AsyncStream { mouth in
            Task.detached {
                // Goes on even when nobody waits any more, as something slow would.
                while self.holdsSessions { try? await Task.sleep(for: .milliseconds(5)) }
                mouth.yield(self.already)
                mouth.finish()
            }
        }
    }

    var calls: [Call] { lock.withLock { all } }
    var threads: Result<[AssistantThread], CheckProblem> { get { lock.withLock { list } } set { lock.withLock { list = newValue } } }
    var said: [AssistantThread.Said]? { get { lock.withLock { words } } set { lock.withLock { words = newValue } } }

    init(_ here: Set<Assistant> = Set(Assistant.allCases)) { self.here = here }
    /// Their apps, as macOS would name them.
    static func app(_ link: URL) -> (place: URL, id: String)? {
        ["claude": "com.anthropic.claude", "codex": "com.openai.chat", "t3code": "com.t3tools.t3code"][link.scheme ?? ""].map { (URL(filePath: "/Applications/\($0).app"), $0) }
    }
    func isHere(_ assistant: Assistant) -> Bool { lock.withLock { here.contains(assistant) } }
    private func take(_ question: AssistantQuestion, _ run: String?, _ heard: @escaping Heard) async {
        let call = Call(question, run: run, heard: heard)
        lock.withLock { all.append(call) }
        await call.wait()
    }
    func ask(_ question: AssistantQuestion, heard: @escaping Heard) async { await take(question, nil, heard) }
    func follow(_ session: String, run: String, heard: @escaping Heard) async { await take(.init(.t3code, "", session: session), run, heard) }
    func threads(in place: String) async -> Result<[AssistantThread], CheckProblem> { threads }
    func said(in session: String) async -> [AssistantThread.Said]? { said }
}

/// The real assistants, for trying out by hand whether they still answer the way Verso expects.
enum Asking {
    static func ask(_ name: String, _ question: String, session: String) async {
        guard let assistant = Assistant(rawValue: name), assistant != .t3code else { return print("Choose claude, chatgpt or antigravity. A thread in T3 Code would do real work.") }
        let room = FileManager.default.temporaryDirectory.appending(path: "verso-ask-\(UUID().uuidString)", directoryHint: .isDirectory), start = ContinuousClock.now
        defer { try? FileManager.default.removeItem(at: room) }
        await AssistantTools(room: room).ask(.init(assistant, question, session: session, retold: "(told again) " + question)) { event in
            print("\((ContinuousClock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2)))): \(event)".replacing("\n", with: "⏎"))
        }
    }

    /// The prompt that one of them really makes of a request.
    static func prompt(_ name: String, _ request: String) async {
        guard let assistant = Assistant(rawValue: name), assistant != .t3code else { return print("Choose claude, chatgpt or antigravity.") }
        let room = FileManager.default.temporaryDirectory.appending(path: "verso-ask-\(UUID().uuidString)", directoryHint: .isDirectory), start = ContinuousClock.now
        defer { try? FileManager.default.removeItem(at: room) }
        let text = Mutex(""), end = Mutex("")
        await AssistantTools(room: room).ask(.prompt(for: request, by: assistant)) { event in
            switch event { case .text(let words): text.withLock { $0 = words }; case .failed(let problem): end.withLock { $0 = "failed: " + problem }; default: break }
        }
        print("\(end.withLock { $0 })\(PromptMaker.clean(text.withLock { $0 }))\n-- \(assistant.title), \((ContinuousClock.now - start).formatted(.units(allowed: [.seconds])))")
    }

    /// What there is in the real folders. Only counts and times, nothing of what is in them.
    static func sessions() async {
        let tools = AssistantTools(home: Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-none", directoryHint: .isDirectory)))
        var start = ContinuousClock.now
        let files = await Task.detached(priority: .utility) { tools.files?.look().sessions.count ?? 0 }.value
        print("the files alone: \(files) sessions, \(ContinuousClock.now - start)")
        start = .now
        var found = AssistantSessions()
        for await one in tools.sessions(in: []) {
            found = one
            print("\(one.isComplete ? "with T3 Code" : "without it"): \(one.all.count) sessions, \(ContinuousClock.now - start)")
        }
        func count(_ who: Assistant) -> Int { found.all.count { $0.assistant == who } }
        print("Claude Code \(count(.claude)), Codex \(count(.chatgpt)), T3 Code \(count(.t3code)), without a title \(found.all.count { $0.title == SessionFiles.untitled }), without a folder \(found.all.count { $0.folder.isEmpty }), folders left out \(found.leftOut), problem \(found.problem ?? "none")")
    }

    /// Only counts and times, nothing of what is in them.
    static func threads(_ project: String, _ thread: String?) async {
        let tools = AssistantTools(room: FileManager.default.temporaryDirectory), start = ContinuousClock.now
        switch await tools.threads(in: project) {
        case .success(let all): print("\(all.count) threads, \(all.count(where: \.isBusy)) at work, \(all.count { $0.date > .distantPast }) with a date, \(all.count { !Assistant.t3code.links(session: $0.id, link: $0.link, question: "").isEmpty }) with a link, \(ContinuousClock.now - start)")
        case .failure(let problem): print("failed: \(problem.message)")
        }
        guard let thread else { return }
        let said = await tools.said(in: thread)
        print("said: \(said.map { $0.map { "\($0.isMine ? "question" : "answer") of \($0.text.count)" }.joined(separator: ", ") } ?? "nothing")")
        guard let run = said?.last(where: { !$0.run.isEmpty })?.run else { return print("No run to follow.") }
        await tools.follow(thread, run: run) { event in
            if case .text(let text) = event { print("text of \(text.count)") } else if case .began(let session, let run, let link) = event { print("began: session \(session == thread), run \(!run.isEmpty), link \(link.prefix(28))…") } else { print(event) }
        }
    }
}

extension Drive {
    /// Questions and answers, with the panel open and closed.
    static func asking() async throws {
        try await signingIn()
        let line = PretendLine(), controller = try await makeController(demo: false, line: line)
        line.signedOut = [.antigravity]
        controller.prefs.usesBubble = true
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.start()
        controller.showPanel(.ask)
        await pause(400)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), model = controller.model, desk = model.ask, store = controller.store
        var visited: [URL] = []
        model.visitIn = { link, app in if app.lastPathComponent == "com.anthropic.claude.app" { visited.append(link) } }
        model.app = PretendLine.app

        // The first question
        await hands.type("What is **a monad**?")
        expect(store.setting("drafts") == nil, "typing alone writes nothing")
        model.saveDrafts()
        expect(store.setting("drafts")?.contains("monad") == true, "the question is saved for later")
        await hands.enter()
        await eventually("Return asks") { line.calls.count == 1 }
        guard line.calls.count == 1 else { return finish(controller) }
        expect(line.calls[0].question == .init(.claude, "What is **a monad**?"), "whoever is chosen, in the words that were typed", "\(line.calls[0].question)")
        expect(desk.drafts.isEmpty && desk.open == store.chats.first?.id, "the field is empty and the chat is open")
        expect(store.setting("drafts") == nil, "a sent question stays out of the field even after a crash")
        let sees = await hands.sees("Thinking…"); expect(sees, "it says that it is on its way")
        line.calls[0].say("A **mon")
        await eventually("the first words are there at once") { desk.live.values.contains("A **mon") }
        for i in 1...60 { line.calls[0].heard(.text("A **monoid** in the category" + String(repeating: " x", count: i))) }
        line.calls[0].heard(.text("A **monoid** in the category of endofunctors.\n\n- one\n- two"))
        let formatted = await hands.sees("A monoid in the category of endofunctors."); expect(formatted, "what it says is shown as it is meant")
        line.calls[0].end()
        await eventually("the answer is kept") { store.messages(of: store.chats[0].id).last.map { $0.state == .done && $0.body.hasSuffix("- two") } ?? false }
        expect(desk.live.isEmpty && !store.chats[0].isUnread && controller.notes.isEmpty && model.waiting == 0, "nobody is told about what they are looking at")
        expect(store.chats[0].session == "s-1" && store.chats[0].title == "What is **a monad**?", "the chat has a name to go on with")

        // Going on, stopping and once more
        await hands.type("And in one word?")
        model.ideaDraft = "Keep this"
        model.saveDrafts()
        await hands.enter()
        await eventually("a reply goes to the same chat") { line.calls.count == 2 && line.calls[1].question.session == "s-1" && line.calls[1].question.retold.contains("Me: What is **a monad**?") }
        expect(store.setting("drafts")?.contains("Keep this") == true && store.setting("drafts")?.contains("one word") == false, "sending a reply keeps only the other drafts")
        await hands.type("too early")
        await hands.enter()
        await pause(150)
        expect(line.calls.count == 2 && desk.drafts[store.chats[0].id] == "too early", "one after the other, and the words stay", "\(desk.drafts)")
        line.calls[1].say("Half an")
        let hasStop = await hands.click("Stop"); expect(hasStop, "an answer can be stopped")
        await eventually("which ends the tool") { line.calls[1].wasStopped && !desk.isBusy(store.chats[0].id) }
        expect(store.messages(of: store.chats[0].id).last.map { $0.body == "Half an" && $0.state == .failed && $0.problem == "Stopped." } == true, "and keeps what was said", "\(store.messages(of: store.chats[0].id))")
        expect(controller.notes.isEmpty, "without a word about it")
        await hands.click("Try again")
        await eventually("it can be asked again") { line.calls.count == 3 && line.calls[2].question.text == "And in one word?" }
        line.calls[2].say("Burrito"); line.calls[2].end()
        await eventually("and answers in the same place") { store.messages(of: store.chats[0].id).map(\.body).suffix(2) == ["And in one word?", "Burrito"] && store.messages(of: store.chats[0].id).count == 4 }
        await hands.click("Open in Claude")
        await eventually("the app itself is one click away") { visited.last?.absoluteString.hasPrefix("claude://claude.ai/new?q=And%20in") == true }
        expect(desk.drafts[store.chats[0].id] == "too early", "half-written words wait")
        model.app = { _ in (URL(filePath: "/Applications/Other.app"), "com.example.other") }
        await hands.click("Open in Claude")
        await eventually("an app that has taken these links over meanwhile doesn’t get the question") { model.toast?.text.hasPrefix("Claude can’t be opened") == true && visited.count == 1 }
        expect(!model.canVisit(store.chats[0]), "and is not offered any more")
        model.app = PretendLine.app

        // Back to the list
        await hands.escape()
        await eventually("Escape leads back to the list, not out of the panel") { desk.open == nil && panel.isOpen }
        let listed = await hands.sees("What is **a monad**?"); expect(listed, "where the chat is")
        desk.show(store.chats[0].id)
        await pause(100)
        await hands.click("Ask", role: "AXButton")
        await eventually("so does a click on the tab that is open") { desk.open == nil && model.tab == .ask }
        await hands.click("ChatGPT")
        await eventually("somebody else can be asked") { desk.current == .chatgpt && desk.entries.isEmpty }
        await hands.click("Antigravity")
        await eventually("it says how to sign in, but asking is still possible") { hands.find(Assistant.antigravity.signedOut) != nil }
        await hands.click("Ask Antigravity…")
        _ = await hands.ready(with: "")
        await hands.type("Name a planet")
        await hands.enter()
        await eventually("and one more") { line.calls.count == 4 && line.calls[3].question == .init(.antigravity, "Name a planet") }
        guard line.calls.count == 4 else { return finish(controller) }
        // The connection broke, and it began again.
        line.calls[3].say("Mar", session: "c-1")
        await eventually("(it begins)") { desk.live.values.contains("Mar") }
        line.calls[3].heard(.text(""))
        await eventually("what broke off is gone") { desk.live.values.contains("") }
        expect(await hands.sees("Thinking…"), "and it is on its way again")
        line.calls[3].heard(.text("Mars.")); line.calls[3].end()
        await eventually("until it is all there") { store.chats[0].session == "c-1" && store.messages(of: store.chats[0].id).last.map { $0.state == .done && $0.body == "Mars." } == true }
        expect(await hands.sees("Mars.") && hands.find("Open in Antigravity") == nil && hands.find("Antigravity") != nil, "its app can’t show a chat, so there is no way there")
        model.deleteChat(store.chats[0].id)
        await eventually("(back in the list)") { desk.open == nil && desk.entries.isEmpty }
        await eventually("an answer means it is signed in after all") { hands.find("Ask Antigravity…") != nil && hands.find(Assistant.antigravity.signedOut) == nil }
        await hands.click("Claude")
        await hands.click("What is **a monad**?")
        await eventually("a click opens a chat again") { desk.open == store.chats[0].id && desk.messages.count == 4 }

        // With the panel closed
        desk.show(nil)
        controller.closePanel()
        controller.showCapture()
        await pause(250)
        guard let capture = controller.capture else { expect(false, "quick capture opens"); return finish(controller) }
        let quick = Hands(window: capture)
        for _ in model.captureKinds.prefix(while: { $0 != .ask }) { await quick.tab() }
        expect(model.captureKind == .ask, "Tab gets to asking", "\(model.captureKind)")
        await quick.click("ChatGPT")
        await quick.click("Ask ChatGPT…")
        _ = await quick.ready(with: "")
        await quick.type("Name a river")
        await quick.enter()
        await eventually("asked from anywhere") { line.calls.count == 5 && line.calls[4].question == .init(.chatgpt, "Name a river") && !capture.isOpen }
        guard line.calls.count == 5 else { return finish(controller) }
        line.calls[4].say("The **Ganga**.\n\nIt is long.", session: UUID().uuidString)
        await pause(200)
        expect(controller.notes.isEmpty, "nothing is said before it is complete")
        line.calls[4].end()
        await eventually("he says that the answer is there") { controller.notes.first.map { $0.title == "Name a river" && $0.text == "The Ganga.\nIt is long." && $0.choices.map(\.title) == ["Show", "Copy"] } ?? false }
        expect(store.chats[0].isUnread && model.waiting == 1 && model.count(of: .ask) == 1, "and it counts as new")
        controller.notes.first?.choices.first?.action()
        await pause(300)
        expect(controller.panel?.isOpen == true && model.tab == .ask && desk.open == store.chats[0].id && model.waiting == 0, "Show opens it, and then it isn’t new any more")
        controller.closePanel()

        // Trouble
        desk.current = .claude
        desk.begin("Hello?", shows: false)
        await eventually("(asked)") { line.calls.count == 6 }
        line.calls[5].end(.failed("Claude isn’t signed in on this Mac. Open Terminal, type claude and sign in there."))
        await eventually("he says why there is no answer") { controller.notes.first?.title == "Claude couldn’t answer" && controller.notes.first?.text.contains("sign in") == true }
        expect(store.messages(of: store.chats[0].id).last?.state == .failed && store.chats[0].isUnread, "and it can be looked at")
        controller.notes.forEach(controller.dismiss)
        desk.show(store.chats[0].id)
        if let failed = desk.messages.last { desk.retry(failed) }
        await eventually("asking again begins anew where nothing ever began") { line.calls.count == 7 && line.calls[6].question == .init(.claude, "Hello?") }
        line.calls[6].say("Hi", session: "s-9"); line.calls[6].end()
        await eventually("(answered)") { store.chats.first?.session == "s-9" }

        try store.db.execute("CREATE TRIGGER full BEFORE INSERT ON messages BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        controller.showPanel(.ask)
        desk.show(nil)
        await pause(250)
        let again = Hands(window: controller.panel ?? panel)
        _ = await again.ready()
        await again.type("Precious words")
        await again.enter()
        await pause(200)
        expect(desk.drafts[0] == "Precious words" && line.calls.count == 7 && store.problem != nil, "words that can’t be saved stay in the field and are not sent", "\(desk.drafts) \(line.calls.count)")
        try store.db.execute("DROP TRIGGER full")
        store.problem = nil

        // Away and back
        let count = store.chats.count, first = store.chats[0].id
        model.deleteChat(first)
        expect(store.chats.count == count - 1, "a chat can be deleted")
        model.undo()
        expect(store.chats.count == count, "and brought back")
        model.isSearching = true; model.searchText = "ganga"
        let found = await again.sees("Name a river"); expect(found, "search looks into answers")
        model.isSearching = false; model.searchText = ""
        controller.model.setFeature(.ask, on: false)
        desk.show(first)
        expect(!desk.begin("New?", shows: false), "a new question stays here while Ask is off")
        if let answer = desk.messages.last { desk.retry(answer) }
        expect(!desk.isBusy(first), "retry stays here too")
        desk.show(store.chats.last?.id)
        expect(!desk.reply("More?"), "a reply stays here too")
        expect(desk.drafts[0] == "Precious words", "the question stays where it was typed")
        finish(controller)

        // Without anybody to ask there is nothing to see of it
        let alone = try await makeController(demo: false, line: PretendLine([]))
        alone.start(); alone.showPanel(.ideas)
        expect(!alone.model.tabs.contains(.ask) && !alone.model.captureKinds.contains(.ask) && !alone.iconWindow.icon.makeMenu().items.contains { $0.title.contains("assistant") }, "nobody there, nothing to press")
        expect(alone.activeShortcuts["ask"] == nil, "there is no shortcut without an assistant")
        finish(alone)
    }

    private static func signingIn() async throws {
        let line = PretendLine(), controller = try await makeController(demo: false, line: line)
        defer { finish(controller) }
        line.signedOut = [.antigravity]
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.start()
        let model = controller.model, desk = model.ask
        model.show(.ask)
        controller.preparePanel()
        await pause()
        expect(line.looks.isEmpty, "neither starting nor preparing the panel checks a sign-in")
        controller.showPanel()
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), warning = "Antigravity isn’t signed in on this Mac. Open Terminal, type agy login and sign in there."
        await eventually("only the chosen assistant is checked") { line.looks == [.claude] }
        controller.closePanel()
        desk.current = .antigravity
        await pause()
        expect(line.looks == [.claude], "choosing while the panel is closed checks nothing")
        let keys = controller.prefs.shortcuts, active = controller.activeShortcuts
        model.arrange([.reminders, .ask] + model.tabs.filter { $0 != .reminders && $0 != .ask })
        controller.model.setFeature(.ask, on: false)
        await eventually("the hidden page gives way even with the panel closed") { model.tab == .reminders }
        controller.showPanel(.ask)
        await pause()
        expect(line.looks == [.claude], "nothing is checked when asking is off")
        expect(model.tab == .reminders, "turning off Ask leaves the first visible tab open")
        expect(controller.activeShortcuts["ask"] == nil && controller.prefs.shortcuts == keys, "the Ask shortcut is free but remembered")
        controller.model.setFeature(.ask, on: true)
        expect(controller.activeShortcuts["ask"] == keys["ask"] && controller.activeShortcuts == active, "the saved combination comes back")
        model.show(.ask)
        await eventually("the list says what to do") { hands.find(warning) != nil }
        desk.current = .claude
        await eventually("the warning belongs to just one assistant") { hands.find("Ask Claude…") != nil && hands.find(warning) == nil }
        desk.current = .antigravity
        await eventually("the warning is remembered too") { hands.find(warning) != nil }
        expect(line.looks == [.claude, .antigravity], "switching straight back checks neither one again")

        model.showsSettings = true
        guard await hands.sees("Assistants"), let row = await hands.waitFor("T3 Code") else { return expect(false, "the assistants are in Settings") }
        hands.scroll(to: row.frame)
        await eventually("Settings checks the others and explains what is missing") {
            line.looks.contains(.chatgpt) && hands.find("Sign in first") != nil && hands.find("Ready") != nil && hands.find(Assistant.antigravity.howToSignIn) != nil
        }
        // The list may still be scrolling. Measure the space between the two names.
        func rowHeight() -> CGFloat? {
            guard let one = hands.find("Antigravity"), let next = hands.find("T3 Code") else { return nil }
            return one.frame.minY - next.frame.minY
        }
        let before = rowHeight()
        line.signedOut = []
        await pause(3100)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: panel)
        await eventually("back from signing in, Settings knows it too") { hands.find("Sign in first") == nil && hands.find("Antigravity") != nil }
        expect(before != nil && rowHeight() == before, "the row keeps its height at the smallest size")
        model.showsSettings = false
        desk.current = .antigravity
        await eventually("the list has lost the warning too") { hands.find("Ask Antigravity…") != nil && hands.find(warning) == nil }
        expect(line.looks.count(where: { $0 == .claude }) == 1 && line.looks.count(where: { $0 == .chatgpt }) == 1, "signed-in assistants are left alone")
        desk.current = .claude
        if desk.begin("A question", shows: true), let chat = desk.open {
            model.setFeature(.ask, on: false)
            expect(model.store.messages(of: chat).last?.problem.contains("Ask was turned off") == true, "the interruption says what actually stopped the answer")
        } else { expect(false, "a question can begin") }
    }

    /// Threads in T3 Code: they belong to a project, and go on whether or not Verso runs.
    static func threads() async throws {
        let line = PretendLine(), controller = try await makeController(demo: false, line: line)
        controller.prefs.usesBubble = true
        controller.prefs.asksWhom = .t3code
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.start()
        controller.showPanel(.ask)
        await pause(400)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), model = controller.model, desk = model.ask, store = controller.store, link = "https://app.t3.codes/threads/e/t-1"
        model.app = PretendLine.app
        var visited: [URL] = [], hasChosen = false
        model.visitIn = { link, _ in visited.append(link) }
        model.actions.chooseFolder = { hasChosen = true }

        let asksWhich = await hands.sees("Which project?"); expect(asksWhich, "it needs to know the project")
        await hands.type("Fix it")
        await hands.enter()
        await pause(150)
        expect(line.calls.isEmpty && desk.drafts[0] == "Fix it" && store.chats.isEmpty, "until then nothing is sent, and the words wait")
        await hands.click("Choose a project…", role: "AXButton")
        expect(hasChosen, "it can be chosen")
        line.threads = .failure(CheckProblem("T3 Code isn’t running. Open it and try again."))
        desk.folder = "/Users/somebody/shop"
        let says = await hands.sees("T3 Code isn’t running. Open it and try again."); expect(says, "it says what is wrong")
        line.threads = .success([AssistantThread(id: "t-7", title: "Older work", link: "https://app.t3.codes/threads/e/t-7", isBusy: false, date: .now.addingTimeInterval(-86400 * 3))])
        desk.lookForThreads()
        let older = await hands.sees("Older work"); expect(older, "the threads of the project are listed")

        model.focusRequest += 1
        _ = await hands.ready(with: "Fix it")
        await hands.enter()
        await eventually("a question becomes a thread in the project") { line.calls.count == 1 && line.calls[0].question == .init(.t3code, "Fix it", place: "/Users/somebody/shop") }
        guard line.calls.count == 1 else { return finish(controller) }
        line.calls[0].say("Looking", session: "t-1", run: "r-1", link: link)
        let works = await hands.sees("Looking"); expect(works, "what it is doing right now")
        await eventually("the thread can be found again") { store.chats[0].session == "t-1" && store.chats[0].link == link && store.messages(of: store.chats[0].id).last?.run == "r-1" }
        await hands.click("Open in T3 Code")
        await eventually("in the app itself") { visited.last?.absoluteString == "t3code://threads/e/t-1" }

        // One that was begun over there
        line.said = [.init(isMine: true, run: "r-0", text: "Tidy up"), .init(isMine: false, run: "r-0", text: "Tidied")]
        desk.show(nil)
        await hands.click("Older work")
        let tidied = await hands.sees("Tidied"); expect(tidied, "shows what was said in it")
        expect(desk.chat?.session == "t-7" && store.messages(of: desk.open ?? 0).isEmpty, "without copying it")
        await hands.type("Once more")
        await hands.enter()
        await eventually("a reply goes on with it") { line.calls.count == 2 && line.calls[1].question.session == "t-7" && line.calls[1].question.text == "Once more" }
        line.calls[1].say("Which half?", session: "t-7", run: "r-8"); line.calls[1].end(.asks)
        let waits = await hands.sees("It waits for your answer."); expect(waits, "it can ask back")

        // Verso is closed while one is still at work
        controller.stop(); controller.closePanel(); controller.releasePanel(); controller.iconWindow.orderOut(nil)
        await eventually("nobody waits for it now") { line.calls[0].wasStopped }
        expect(store.unfinishedAnswers().map(\.answer.run) == ["r-1"], "it is still open")
        _ = store.ask("A question in between", in: nil, begins: (.claude, ""))
        let later = PretendLine(), back = try await makeController(demo: false, at: store.home, line: later)
        back.prefs.usesBubble = true
        back.start()
        await eventually("after a restart it goes on waiting") { later.calls.count == 1 && later.calls[0].question.session == "t-1" && later.calls[0].run == "r-1" }
        expect(back.store.messages(of: back.store.chats.first { $0.assistant == .claude }?.id ?? 0).last.map { $0.state == .failed && $0.problem.contains("closed") } == true, "the others can’t, and say so")
        if let call = later.calls.first { call.say("Fixed.", session: "t-1", run: "r-1"); call.end() }
        await eventually("and hears the end of it") { back.notes.contains { $0.title == "Fix it" && $0.text == "Fixed." } }

        // Not waiting any more is not the same as stopping it
        let chat = back.store.chats.first { $0.session == "t-1" }?.id ?? 0
        back.model.ask.show(chat)
        back.model.ask.reply("And the tests")
        await eventually("(asked)") { later.calls.count == 2 }
        later.calls[1].say("On it", session: "t-1", run: "r-2")
        await eventually("(begun)") { back.model.ask.messages.last?.run == "r-2" }
        back.model.ask.stop(chat)
        await eventually("(stopped)") { !back.model.ask.isBusy(chat) }
        if let answer = back.model.ask.messages.last { back.model.ask.retry(answer) }
        await eventually("so looking again never has it done twice") { later.calls.count == 3 && later.calls[2].run == "r-2" && later.calls[2].question.text.isEmpty }
        finish(back)
        finish(controller)
        try await doubts()
    }

    /// When nobody knows whether a question has arrived, or an answer can't be saved.
    private static func doubts() async throws {
        let line = PretendLine(), controller = try await makeController(demo: false, line: line)
        (controller.prefs.asksWhom, controller.prefs.askFolder) = (.t3code, "/Users/somebody/shop")
        controller.start()
        let desk = controller.model.ask, store = controller.store
        func last() -> ChatMessage? { desk.open.flatMap { store.messages(of: $0).last } }
        desk.begin("Fix the login", shows: true)
        expect(last()?.run == AskDesk.Mark.unsure, "it is written down before the question goes out")
        await eventually("(asked)") { line.calls.count == 1 }
        line.calls[0].end(.lost("T3 Code didn’t answer."))
        await eventually("nobody can say whether it has arrived") { last().map { $0.state == .failed && $0.problem.hasPrefix("I can’t tell") && $0.run == AskDesk.Mark.unsure } ?? false }
        // It is there: then it is only waited for.
        line.found = .there(session: "t-1", run: "r-1", link: "https://app.t3.codes/threads/e/t-1")
        if let answer = desk.messages.last { desk.retry(answer) }
        await eventually("it is looked for before anything is sent again") { line.searches.map(\.text) == ["Fix the login"] && line.calls.count == 2 && line.calls[1].run == "r-1" }
        line.calls[1].say("Done", session: "t-1", run: "r-1"); line.calls[1].end()
        await eventually("and its answer comes") { last().map { $0.state == .done && $0.body == "Done" } ?? false }

        // It isn't: then it can be sent.
        desk.reply("And the tests")
        await eventually("(asked)") { line.calls.count == 3 }
        line.calls[2].end(.lost("T3 Code didn’t answer."))
        await eventually("(lost)") { !desk.isBusy(desk.open ?? 0) }
        line.found = .unknown("T3 Code isn’t running.")
        if let answer = desk.messages.last { desk.retry(answer) }
        await eventually("as long as nobody knows, nothing is sent") { line.searches.count == 2 && !desk.isBusy(desk.open ?? 0) }
        expect(line.calls.count == 3 && last()?.run == AskDesk.Mark.unsure, "however often it is tried", "\(line.calls.count)")
        line.found = .nowhere
        if let answer = desk.messages.last { desk.retry(answer) }
        await eventually("once it certainly isn’t there, it goes out") { line.calls.count == 4 && line.calls[3].question == line.searches.last }
        expect(line.calls[3].question.text == "And the tests" && line.calls[3].question.session == "t-1" && line.calls[3].question.known == ["r-1"] && line.calls[3].question.answers == nil, "the previous run has its own answer")
        // An answer that says it is over, from a tool that takes its time to end
        line.calls[3].heard(.failed("No credits left"))
        await eventually("(failed)") { last()?.problem == "No credits left" && last()?.run == "" }
        try store.db.execute("CREATE TRIGGER full BEFORE UPDATE OF run ON messages BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        if let answer = desk.messages.last { desk.retry(answer) }
        await pause(150)
        expect(line.calls.count == 4 && last().map { $0.state == .failed && $0.problem == "No credits left" } == true && !desk.isBusy(desk.open ?? 0), "nothing goes out when it can’t be written down that it may have", "\(line.calls.count) \(String(describing: last()))")
        try store.db.execute("DROP TRIGGER full")
        store.problem = nil
        if let answer = desk.messages.last { desk.retry(answer) }
        await eventually("(asked again)") { line.calls.count == 5 }
        line.calls[3].end()
        await pause(150)
        expect(desk.isBusy(desk.open ?? 0) && last()?.state == .running, "the end of an old attempt does not end the new one")
        line.calls[4].say("Tested", session: "t-1", run: "r-5")

        // The disk is full just then
        try store.db.execute("CREATE TRIGGER full BEFORE UPDATE ON messages BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        line.calls[4].end()
        await eventually("(over)") { !desk.isBusy(desk.open ?? 0) }
        expect(store.problem != nil && last()?.state == .running, "(it could not be saved)")
        let chat = desk.open
        desk.show(nil); desk.show(chat)
        expect(desk.messages.last.map { $0.body == "Tested" && $0.state == .done } == true, "an answer that can’t be saved can still be read", "\(String(describing: desk.messages.last))")
        try store.db.execute("DROP TRIGGER full")
        store.problem = nil
        desk.show(nil)
        expect(store.messages(of: chat ?? 0).last.map { $0.body == "Tested" && $0.state == .done } == true, "and is saved as soon as that works")
        expect(store.chats.first { $0.id == chat }?.isUnread == true, "nobody was at the Mac when it came, so it is still new")
        try await answersToQuestions(line, controller)

        // Closed before anything was heard
        desk.begin("One more thing", shows: false)
        await eventually("(asked)") { line.calls.last?.question.text == "One more thing" }
        controller.stop(); controller.iconWindow.orderOut(nil)
        let later = PretendLine(), back = try await makeController(demo: false, at: store.home, line: later)
        back.start()
        await eventually("after a restart it is looked for, and never sent by itself") { later.searches.map(\.text) == ["One more thing"] && back.store.unfinishedAnswers().isEmpty }
        expect(later.calls.isEmpty && back.store.messages(of: back.store.chats[0].id).last?.problem.contains("closed") == true, "it says that it didn’t get through")
        // Words that were on the way to somebody else
        back.model.ask.drafts[0] = "Half a thou"
        back.model.askAbout("Buy milk")
        expect(back.model.ask.drafts[0] == "Buy milk\n\nHalf a thou", "half-written words are not replaced", "\(back.model.ask.drafts)")
        finish(back)
        finish(controller)
    }

    /// T3 Code has a question of its own. What answers it gets no name from the tool.
    private static func answersToQuestions(_ line: PretendLine, _ controller: Controller) async throws {
        let desk = controller.model.ask, store = controller.store, calls = line.calls.count
        desk.begin("Tidy up", shows: true)
        await eventually("(asked)") { line.calls.count == calls + 1 }
        line.calls[calls].say("Which half?", session: "t-3", run: "r-1"); line.calls[calls].end(.asks)
        await eventually("(it asks)") { desk.messages.last?.state == .asks }
        guard let chat = desk.open else { return expect(false, "(open)") }
        func last() -> ChatMessage? { store.messages(of: chat).last }
        desk.reply("The left one")
        await eventually("(answered)") { line.calls.count == calls + 2 }
        let asked = AssistantQuestion.Asked(run: "r-1", words: "Which half?")
        expect(line.calls[calls + 1].question.answers == asked && line.calls[calls + 1].question.known.contains("r-1"), "it remembers which run asked and what it said")
        line.calls[calls + 1].heard(.began(session: "t-3", run: "", link: ""))
        await eventually("it has arrived, even without a name") { last()?.run == AskDesk.Mark.unnamed }
        line.calls[calls + 1].heard(.began(session: "t-3", run: "r-1", link: ""))
        line.calls[calls + 1].heard(.text("Which half?"))
        await eventually("(named)") { last()?.run == "r-1" }
        expect(desk.live.isEmpty, "what it said before is not said again", "\(desk.live)")
        line.calls[calls + 1].heard(.began(session: "t-3", run: "", link: ""))
        line.calls[calls + 1].end()
        await eventually("and when it has nothing to add, it is simply done") { last().map { $0.state == .done && $0.body == "Done." && $0.run == "r-1" } ?? false }

        // Verso ended before the answer had a name, and meanwhile something else was asked over there.
        guard let answer = last()?.id else { return }
        func interrupt(asks: Bool, run: String = AskDesk.Mark.unnamed) throws {
            try store.db.run("UPDATE messages SET state = 'running', body = '', run = ? WHERE id = ?", run, answer)
            try store.db.run("UPDATE messages SET state = ? WHERE id = (SELECT MAX(id) FROM messages WHERE chat_id = ? AND is_mine = 0 AND id < ?)", asks ? "asks" : "done", chat, answer)
        }
        desk.show(nil)
        try interrupt(asks: true)
        desk.pickUp()
        await eventually("after that it goes on with what had asked, and not with whatever is the latest") { line.calls.count == calls + 3 && line.calls[calls + 2].run == "r-1" }
        line.calls[calls + 2].say("Tidied", session: "t-3", run: "r-1"); line.calls[calls + 2].end()
        await eventually("(tidied)") { last()?.body == "Tidied" }
        let searches = line.searches.count
        line.found = .nowhere
        try interrupt(asks: false)
        desk.pickUp()
        await eventually("without that it is looked for") { line.searches.count == searches + 1 && last().map { $0.state == .failed && $0.problem.hasPrefix("It has arrived") } ?? false }
        desk.show(chat)
        if let answer = desk.messages.last { desk.retry(answer) }
        await eventually("(looked again)") { line.searches.count == searches + 2 && !desk.isBusy(chat) }
        expect(line.calls.count == calls + 3 && last()?.run == AskDesk.Mark.unnamed, "but never sent again, because it has arrived", "\(line.calls.count - calls)")
        // The reply may have arrived before the tool could say so.
        desk.show(nil)
        try interrupt(asks: true, run: AskDesk.Mark.unsure)
        line.found = .unknown("Try later.")
        desk.pickUp()
        await eventually("(looked after restarting)") { line.searches.count == searches + 3 && !desk.isBusy(chat) }
        expect(line.searches.last?.answers == asked && last()?.run == AskDesk.Mark.unsure, "even a restart remembers what it asked")
        desk.show(chat)
        line.found = .there(session: "t-3", run: "r-1", link: "")
        if let reply = desk.messages.last { desk.retry(reply) }
        await eventually("(found the reply)") { line.calls.count == calls + 4 }
        expect(line.searches.last?.answers == asked && line.calls.last?.run == "r-1", "Try again finds the reply on the run that asked")
        line.calls.last?.end()
        await eventually("(done)") { !desk.isBusy(chat) }

        // A match without a run proves arrival, but cannot name an answer.
        try interrupt(asks: false, run: AskDesk.Mark.unsure)
        desk.show(chat)
        line.found = .there(session: "t-3", run: "", link: "")
        if let reply = desk.messages.last { desk.retry(reply) }
        await eventually("(looked for its name)") { line.searches.count == searches + 5 && (!desk.isBusy(chat) || line.calls.count > calls + 4) }
        expect(line.calls.count == calls + 4 && last()?.run == AskDesk.Mark.unnamed && last()?.problem.hasPrefix("It has arrived") == true, "it neither follows a guess nor sends the reply again")
        desk.show(nil)
    }

    /// The tabs in any order.
    static func arranging() async throws {
        let controller = try await makeController(demo: true, line: PretendLine())
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.start()
        controller.showPanel(.ideas)
        await pause(500)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), model = controller.model, usual = AppModel.Tab.allCases
        func frame(_ tab: AppModel.Tab) -> CGRect { hands.find(model.count(of: tab) > 0 ? "\(tab.title), \(model.count(of: tab))" : tab.title, role: "AXButton")?.frame ?? .zero }
        func shown() -> [AppModel.Tab] { usual.sorted { frame($0).minX < frame($1).minX } }
        expect(model.tabs == usual && shown() == usual, "at first in the usual order", "\(shown())")

        // The one in the hand is always under the pointer, and the others make way.
        let from = frame(.reminders), to = CGPoint(x: frame(.ideas).minX + 2, y: frame(.ideas).midY)
        var strays: [CGFloat] = []
        await hands.drag(from, to: to) { step in
            await pause(20)
            let pointer = from.midX + (to.x - from.midX) * CGFloat(step) / 12, left = frame(.ideas).minX - 1
            // It stops at the end of the row.
            strays.append(abs(frame(.reminders).midX - max(pointer, min(left, frame(.reminders).minX) + from.width / 2)))
            if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { Shell2.shoot(panel, "\(folder)/drag-\(step).png") }
        }
        expect(strays.allSatisfy { $0 < 3 }, "a dragged tab sticks to the pointer", "\(strays.map { Int($0) })")
        await eventually("Reminders dragged to the front is first") { model.tabs == [.reminders, .ideas, .tasks, .calendar, .watch, .notebook, .done, .ask] }
        await pause(500)
        expect(shown() == model.tabs, "and is shown there", "\(shown())")
        expect(model.tab == .ideas, "moving a tab doesn’t open it")
        let spans = model.tabs.map(frame)
        expect(zip(spans, spans.dropFirst()).allSatisfy { abs($0.maxX - $1.minX) < 0.6 }, "without gaps", "\(spans)")

        await hands.drag(frame(.ideas), to: CGPoint(x: panel.frame.maxX + 60, y: frame(.ideas).midY))
        await eventually("the open one can be moved as well, and no further than the end") { model.tabs == [.reminders, .tasks, .calendar, .watch, .notebook, .done, .ask, .ideas] && model.tab == .ideas }
        await pause(500)
        await hands.drag(frame(.watch), to: CGPoint(x: frame(.watch).midX + 3, y: frame(.watch).midY))
        expect(model.tabs == [.reminders, .tasks, .calendar, .watch, .notebook, .done, .ask, .ideas], "a shaky hand moves nothing", "\(model.tabs)")
        await pause(300)
        await hands.click(frame(.tasks))
        await eventually("a click still opens a tab") { model.tab == .tasks }
        await pause(500)

        await hands.key("1", code: 18, .command)
        await eventually("⌘1 is the first one, whichever that is") { model.tab == .reminders }
        let menu = controller.iconWindow.icon.makeMenu().items.map(\.title).filter { title in usual.contains { $0.title == title } }
        expect(menu == model.tabs.map(\.title), "the menu has the same order", "\(menu)")

        // Closing a panel in the middle of a drag can swallow the end of the gesture.
        let first = frame(.reminders), start = panel.convertPoint(fromScreen: CGPoint(x: first.midX, y: first.midY))
        hands.mouse(.leftMouseDown, start)
        await pause(60)
        for i in 1...10 { hands.mouse(.leftMouseDragged, CGPoint(x: start.x + Double(i) * 9, y: start.y)); await pause(16) }
        await pause(100)
        expect(frame(.reminders).minX > first.minX + 60, "the tab is in hand")
        controller.closePanel()
        hands.mouse(.leftMouseUp, CGPoint(x: start.x + 90, y: start.y))
        await pause(700)
        controller.showPanel(.reminders)
        await pause(900)
        let reopened = model.tabs.map(frame)
        expect(shown() == model.tabs && zip(reopened, reopened.dropFirst()).allSatisfy { abs($0.maxX - $1.minX) < 0.6 }, "the tabs reopen in their saved places")

        // After a restart
        controller.closePanel()
        let again = try await makeController(demo: false, at: controller.store.home, line: PretendLine())
        expect(again.model.tabs == model.tabs && again.model.tab == .reminders, "the order is kept, and the first one opens first", "\(again.model.tabs)")
        again.model.arrange(usual)
        expect(again.prefs.tabs.isEmpty && again.model.tabs == usual, "and back again")
        again.prefs.tabs = ["done", "nonsense", "done", "tasks"]
        expect(again.model.tabs == [.done, .tasks, .ideas, .reminders, .calendar, .watch, .notebook, .ask], "odd leftovers do no harm", "\(again.model.tabs)")
        // While asking is switched off, its place is not lost to the others
        again.model.setFeature(.ask, on: false)
        expect(again.model.tabs == [.done, .tasks, .ideas, .reminders, .calendar, .watch, .notebook], "one that is hidden is left out")
        again.store.db.close()
        finish(controller)
    }
}
