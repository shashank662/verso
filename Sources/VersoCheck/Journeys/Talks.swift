import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    static func comments() async throws {
        let (controller, hands) = try await open(.watch)
        defer { finish(controller) }
        let model = controller.model, store = controller.store, git = PretendGitLab()
        let desk = try git.connect(controller)
        controller.prefs.usesBubble = true
        controller.prefs.appearance = .dark
        controller.prefs.theme = .catppuccin
        controller.prefs.opacity = 1
        controller.prefs.panelSize = Preferences.smallestPanel
        hands.window.setContentSize(Preferences.smallestPanel)
        var visited: URL?
        model.browse = { visited = $0 }
        func picture(_ name: String, _ window: NSWindow) async {
            guard let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] else { return }
            await pause(window === controller.bubble ? 2900 : 500)
            Shell2.shoot(window, "\(folder)/\(name).png")
        }

        let link = git.server + "/books/reader/-/merge_requests/13"
        let key = Store.requestKey(URL(string: link)!)!
        let request = Talk.Request(key: key, title: "Remember the last page", project: "reader", number: "!13", link: link)
        let start = Date.now - 1200
        func check(_ seconds: Double, _ count: Int, approved: Bool = false) {
            let watch = store.watches[0], now = start + seconds
            let words = ["Could we save the page on close?", "What if the book has changed?", "Let’s add a test for that."]
            let notes = (0..<count).map { i in
                Remark(id: i + 1, who: i == 2 ? "Meera" : "Ravi", text: words[i], date: start + Double(i + 1), link: link + "#note_\(i + 1)", isMine: false)
            }
            var found = Finding(value: "All quiet")
            found.gitlab = GitLabMemory(account: "sam", askedAt: now, talks: watch.state.gitlab?.talks ?? [:])
            found.news = []
            found.conversations = [.init(request: request, remarks: notes, approvals: approved ? [.init(user: "ravi", name: "Ravi")] : [],
                                         created: start, since: watch.state.gitlab?.askedAt, served: now)]
            let (state, draft) = WatchJudge.judge(watch, .found(found), now: now, opened: store.openedRequests)
            if let alert = store.record(watch.id, state: state, draft: draft, now: now) { controller.announce([alert]) }
        }

        check(0, 0)
        check(10, 1)
        guard let bubble = controller.bubble else { return expect(false, "the first comment opens a balloon") }
        let speech = Hands(window: bubble)
        expect(await speech.sees("Ravi commented on “Remember the last page”"), "the first comment is said at once")
        await speech.click("Dismiss")
        check(120, 3)
        expect(store.alerts.count == 1, "the next two wait")
        check(610, 3)
        expect(await speech.sees("2 comments on “Remember the last page”"), "the two are said together")
        expect(controller.notes.first?.text.hasSuffix("I’ll stay quiet about this one until you open it from here, or until tomorrow.") == true, "and it says what happens now")
        await picture("comments", bubble)
        check(620, 3, approved: true)
        expect(controller.notes.last?.title == "Ravi approved “Remember the last page”", "approval gets through while quiet")
        model.prefs.gitLabPages[git.server] = .init(requests: true)
        model.pickPipeline()
        await eventually("the list shows how many and that the bell is off") { hands.find("Open Remember the last")?.label.contains("3 new, quiet") == true }
        await picture("requests", hands.window)
        await speech.click("Open", role: "AXButton")
        expect(visited?.absoluteString == link + "#note_2", "Open goes to the first of those two comments")
        let talk = store.watches[0].state.gitlab?.talks?[key]
        expect(talk?.unread == 0 && talk?.quiet == nil, "opening it ends the quiet")
        await eventually("the count goes away") { hands.find("Open Remember the last")?.label.contains("3 new") == false }
        controller.closePanel()
        expect(await speech.sees("Ravi approved “Remember the last page”"), "approval has its own balloon")
        await picture("approval", bubble)
        await speech.click("Dismiss")
        desk.picking = nil
        controller.showPanel(.watch)
        await model.edit(store.watches[0])
        await eventually("the editor reaches its size") { controller.panel?.isTravelling == false }
        let label = "Comments and approvals"
        expect(await hands.waitFor(label, role: "AXCheckBox")?.value == "1", "the switch is on at first")
        expect(hands.window.frame.size == Preferences.smallestPanel, "the switch fits the smallest panel")
        await picture("switch", hands.window)
        await hands.click(label, role: "AXCheckBox")
        await hands.click("Save", role: "AXButton")
        expect(store.watches[0].source == .gitlab(server: git.server, comments: false) && store.watches[0].state.gitlab?.talks == nil, "switching off forgets the conversation")
    }
}
