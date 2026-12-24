import AppKit
@testable import VersoCore
@testable import VersoUI

/// Nothing goes to GitHub, not even while the editor is being tried out.
@MainActor
final class PretendGitHub {
    let server = "https://github.com", token = "github_pat_pretend"
    var refused = false, time = Date.now
    var calls = [String: Int]()
    let projects = ["atlas", "compass", "routes"]
    let refs = ["labels", "preview", "paths"]
    let titles = ["Keep labels in view", "Remember north", "Mark the way home"]
    var pin: Pin { Pin(server: server, project: "maps/atlas", ref: "labels") }

    func answer(_ address: String, _ headers: [String: String]) -> FetchReply {
        func reply(_ text: String) -> FetchReply { FetchReply(status: 200, body: Data(text.utf8)) }
        guard !refused, GitHub.token(in: headers) == token else { return FetchReply(status: 401, body: Data()) }
        let parts = URLComponents(string: address), path = parts?.path ?? ""
        calls[address, default: 0] += 1
        if path == "/user" { return reply(#"{"login":"sam"}"#) }
        if path == "/user/repos" { return reply("[" + projects.map { #"{"full_name":"maps/\#($0)"}"# }.joined(separator: ",") + "]") }
        if path == "/search/issues" {
            let hits = address.contains("author:jo") ? [2] : [0, 1]
            let issues = hits.map { i in #"{"number":\#(12+i),"html_url":"https://github.com/maps/\#(projects[i])/pull/\#(12+i)"}"# }
            return reply(#"{"items":[\#(issues.joined(separator: ","))]}"#)
        }
        guard let i = projects.firstIndex(where: { path.hasPrefix("/repos/maps/" + $0 + "/") }) else { return FetchReply(status: 404, body: Data()) }
        let repo = #"{"full_name":"maps/\#(projects[i])"}"#, author = i == 2 ? "jo" : "sam"
        let date = time.addingTimeInterval(-Double(120 + 240 * i)).formatted(.iso8601)
        if path.hasSuffix("/pulls") {
            return reply(#"[{"number":\#(12+i),"title":"\#(titles[i])","user":{"login":"\#(author)"},"updated_at":"\#(date)","head":{"ref":"\#(refs[i])","sha":"abc\#(i)","repo":\#(repo)},"base":{"ref":"main","repo":\#(repo)}}]"#)
        }
        if path.hasSuffix("/pulls/12") { return reply(#"{"head":{"ref":"labels"}}"#) }
        let status = ["completed", "in_progress", "completed"][i], conclusion = i == 2 ? "failure" : "success"
        if path.hasSuffix("/jobs") {
            return reply(#"{"jobs":[{"name":"deploy_preview","status":"\#(status)","conclusion":"\#(conclusion)","started_at":"\#(date)","completed_at":"\#(date)"}]}"#)
        }
        if path.hasSuffix("/actions/runs") {
            if let actor = parts?.queryItems?.first(where: { $0.name == "actor" })?.value, actor != author { return reply(#"{"workflow_runs":[]}"#) }
            return reply(#"{"workflow_runs":[{"id":\#(41+i),"head_branch":"\#(refs[i])","head_sha":"abc\#(i)","status":"\#(status)","conclusion":"\#(conclusion)","display_title":"\#(titles[i])","created_at":"\#(date)","actor":{"login":"\#(author)"}}]}"#)
        }
        return FetchReply(status: 404, body: Data())
    }

    func conversation(_ watch: Watch, in store: Store) {
        let link = server + "/maps/atlas/pull/12", key = Store.requestKey(URL(string: link)!)!
        let request = Talk.Request(key: key, title: titles[0], project: "atlas", number: "#12", link: link)
        let notes = (1...3).map { Remark(id: $0, who: "Jo", text: "A comment", date: time - 20, link: link, isMine: false) }
        let (talk, _) = Talk.check(request, before: nil, remarks: notes, approvals: [.init(user: "jo", name: "Jo")], since: time - 60,
                                   created: nil, opened: nil, now: time, calendar: .current)
        var state = watch.state
        state.github = GitHubMemory(account: "sam", talks: [key: talk])
        store.record(watch.id, state: state, draft: nil)
    }
}

extension Drive {
    static func gitHubPins() async throws {
        let (controller, hands) = try await open(.watch)
        defer { finish(controller) }
        let model = controller.model, store = controller.store, prefs = controller.prefs, hub = PretendGitHub()
        controller.engine.sleep()
        prefs.panelSize = Preferences.smallestPanel
        hands.window.setContentSize(Preferences.smallestPanel)
        prefs.opacity = 1
        prefs.appearance = .light
        model.pickPipeline()
        guard let desk = model.pins else { throw CheckProblem("No page for pins") }
        desk.get = { address, headers in await hub.answer(address, headers) }
        desk.clock = { hub.time }
        var visited: URL?
        model.browse = { visited = $0 }
        let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"]
        func picture(_ name: String) async {
            guard let folder else { return }
            for appearance in [Preferences.Appearance.light, .dark] {
                prefs.appearance = appearance
                await pause(350)
                Shell2.shoot(hands.window, "\(folder)/github-\(name)-\(appearance.rawValue).png")
            }
        }

        model.gh.servers = { ["github.com"] }
        model.ghToken = { $0 == "github.com" ? "from-gh" : nil }
        model.start(.github)
        expect(await hands.sees("Use gh’s") && model.editingWatch?.target == hub.server, "the editor starts on github.com and knows about gh")
        await picture("editor")
        if folder != nil, let labels = await hands.waitFor("Labels") {
            hands.scroll(to: labels.frame)
            await picture("interval")
            if let server = hands.find("Your GitHub server") { hands.scroll(to: server.frame) }
        }
        await hands.click("Get one…")
        expect(visited == model.editingWatch?.newToken && visited?.host() == "github.com", "Get one leads to the filled-in form")
        await hands.click("Use gh’s")
        expect(model.editingWatch?.headers == GitHub.headers("from-gh"), "the editor can use gh’s token")
        await hands.click("Access token", role: "AXTextField")
        await hands.key("a", code: 0, .command)
        await hands.type(hub.token)
        expect(model.editingWatch?.headers == GitHub.headers(hub.token), "a token of one’s own can be typed in")
        await hands.click("Start watching")
        guard let watch = store.watches.first else { return expect(false, "the token was saved") }
        expect(model.headers(of: watch) == GitHub.headers(hub.token) && watch.source == .github(server: hub.server) && !watch.paused, "GitHub gets the token from the Keychain")
        expect(desk.picking == hub.server && prefs.gitLabPages[hub.server] == .init(requests: true, author: .me), "the page opens on my pull requests")
        hub.conversation(watch, in: store)
        await eventually("approval, number, comments and the silent bell") {
            guard let row = hands.find("Open Keep labels in view") else { return false }
            return row.label.contains("Approved") && row.label.contains("#12") && row.label.contains("3 new, quiet")
        }
        await eventually("the author menu knows the people") { hub.calls.keys.contains { $0.contains("per_page=15") } }
        expect(hub.calls.values.allSatisfy { $0 == 1 }, "the page and the menu share their questions", "\(hub.calls.filter { $0.value > 1 })")
        await picture("requests")
        prefs.appearance = .dark
        await hands.click("Open Keep labels in view")
        expect(visited?.absoluteString == hub.server + "/maps/atlas/pull/12" && !store.openedRequests.isEmpty, "opening it leads to the pull request and counts as a visit")
        await hands.click("Done pinning")
        expect(await hands.sees("Pin a workflow and see here if it’s deployed"), "the offer speaks of workflows")
        model.start(.github)
        expect(desk.picking == hub.server && model.editingWatch == nil, "another visit needs no token")
        await hands.click("Workflows")
        expect(await hands.sees("Open atlas, labels: Deployed"), "the workflows include their jobs")
        let controls = ["Workflows", "Pull requests", "Author: Me", "Open atlas", "Pin maps/atlas"].compactMap { hands.find($0)?.frame }
        expect(hands.window.frame.size == Preferences.smallestPanel && controls.count == 5 && controls.allSatisfy { hands.window.frame.contains($0) }, "everything fits the small panel")
        await picture("workflows")
        await author("jo", hands)
        expect(await hands.sees("Open routes, paths") && hands.find("Open atlas") == nil, "choose another author")
        await hands.click("Pull requests")
        expect(await hands.sees("Open Mark the way home"), "the same author’s pull requests")
        await author("Everyone", hands)
        let field = "Repository, or a link from GitHub"
        await hands.click(field)
        await hands.type("#12")
        expect(hands.find("Open Keep labels") != nil && hands.find("Open Mark the way") == nil, "search by number")
        await hands.key("a", code: 0, .command)
        await hands.type(hub.server + "/maps/atlas/pull/12")
        expect(await hands.sees("Open atlas, labels"), "a pasted link finds its branch")
        await hands.enter()
        await eventually("the branch is pinned") { desk.visible == [hub.pin] && desk.state(hub.pin)?.word == "Deployed" }
        await hands.click("Done pinning")
        await hands.click("Open atlas, labels")
        expect(visited?.absoluteString == hub.server + "/maps/atlas/actions/runs/41", "a pin opens the right run")

        let lab = PretendGitLab()
        _ = try lab.connect(controller)
        desk.clock = { hub.time }
        let gitlab = desk.get
        desk.get = { address, headers in
            if address.hasPrefix("https://api.github.com/") { return await hub.answer(address, headers) }
            return try await gitlab(address, headers)
        }
        model.start(.github)
        let menu = controller.iconWindow.icon.makeMenu()
        expect(menu.items.contains { $0.title == "GitLab pipelines…" } && menu.items.contains { $0.title == "GitHub workflows…" }, "both pages are in the figure’s menu")
        await picture("title")
        await choose("GitLab", in: "Server: GitHub", hands, picture: folder.map { $0 + "/github-servers.png" })
        expect(desk.picking == lab.server && hands.find("Pipelines") != nil, "the title leads to GitLab")
        await hands.click("Pin books/quiz, staging-temp")
        await eventually("both kinds are pinned") { desk.visible == [hub.pin, lab.pin(0)] && !desk.asking }
        await hands.click("Done pinning")
        expect(await hands.sees("Open atlas, labels") && hands.find("Open quiz, staging-temp") != nil, "they stand together under Watch")
        await picture("pins")
        await hands.click("All pins…")
        expect(desk.picking == lab.server && Preferences(store: store).pinServer == lab.server, "the last server is remembered")
        await choose("GitHub", in: "Server: GitLab", hands)
        expect(desk.picking == hub.server && Preferences(store: store).pinServer == hub.server, "and back to GitHub")
        hub.refused = true
        hub.time.addTimeInterval(400)
        model.now = .now
        expect(await hands.sees("GitHub doesn’t accept its token"), "a refused token is explained")
        await picture("refused")
        await hands.click("Enter a new token…")
        expect(await hands.sees("Saved in your Keychain") && model.editingWatch?.kind == .github, "the saved token isn’t shown")
        await picture("saved")
        await hands.click("Replace…")
        expect(model.editingWatch?.token == "" && hands.find("Get one…") != nil, "there is a way to another token")
        await hands.click("Cancel")

        await controller.connectGitHub()
        expect(controller.notes.contains { $0.title == "I can’t find your GitHub sign-in" && $0.text.contains("gh auth login") }, "without gh there are directions")
        model.gh.signIns = { [.init(server: "https://github.com", token: "another-token")] }
        await controller.connectGitHub()
        let choice = controller.notes.first { $0.title == "GitHub is connected" }?.choices.first
        expect(choice?.title == "Show my pull requests" && store.watches.count == 2 && model.headers(of: store.watches[0]) == GitHub.headers("another-token"), "gh reconnects without a second watch")
        choice?.action()
        expect(desk.picking == hub.server && prefs.gitLabPages[hub.server] == .init(requests: true, author: .me), "the invitation goes to my pull requests")
        let other = "https://code.example.com"
        expect(model.watch(.github, server: other, token: "pretend") && desk.title(other) == "code.example.com" && desk.title(hub.server) == "github.com" && desk.title(lab.server) == "GitLab", "two servers of one kind go by their hosts")
        desk.picking = other
        desk.picking = nil
        let figure = controller.iconWindow.icon.makeMenu()
        if let entry = figure.items.firstIndex(where: { $0.title == "GitHub workflows…" }) { figure.performActionForItem(at: entry) }
        expect(desk.picking == other, "the figure remembers which GitHub")
    }
}
