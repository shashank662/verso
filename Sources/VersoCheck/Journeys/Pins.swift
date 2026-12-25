import AppKit
@testable import VersoCore
@testable import VersoUI

/// Only the watch itself asks the closed port. Pin requests go here, including those for the pictures.
@MainActor
final class PretendGitLab {
    let server = "http://127.0.0.1:9"
    var calls = 0, status = 200, fails = false
    var hold = false, waiting: CheckedContinuation<Void, Never>?
    var time = Date.now
    let projects = ["quiz", "reader", "library", "notes"]
    let refs = ["staging-temp", "main", "release-26-12-18", "preview"]
    func pin(_ i: Int) -> Pin { Pin(server: server, project: "books/" + projects[i], ref: refs[i]) }

    func connect(_ controller: Controller) throws -> PinDesk {
        let model = controller.model
        guard let id = controller.store.addWatch(name: "GitLab", source: .gitlab(server: server), rule: .everything, every: 120, paused: true, headerVersion: 1) else { throw CheckProblem("Couldn’t add the watch") }
        controller.engine.secrets.set(["PRIVATE-TOKEN": "pretend"], for: id, at: server)
        model.pickPipeline()
        guard let desk = model.pins else { throw CheckProblem("Couldn’t pick a pipeline") }
        desk.picking = nil
        desk.clock = { self.time }
        desk.get = { address, _ in await self.answer(address) }
        return desk
    }

    private func answer(_ address: String) async -> FetchReply {
        calls += 1
        let query = URLComponents(string: address)?.queryItems?.first?.value ?? ""
        let failed = fails
        if hold {
            hold = false
            await withCheckedContinuation { waiting = $0 }
        }
        func reply(_ text: String) -> FetchReply { FetchReply(status: status, body: Data("{\"data\":{\(text)}}".utf8)) }
        let people = [#"{"username":"anna","name":"Anna Berg"}"#, #"{"username":"sam","name":"Sam Reed"}"#, #"{"username":"jo","name":"Jo Park"}"#, #"{"username":"kim","name":"Kim Fox"}"#]
        if query.contains("user { username name }") {
            let runs = people.map { #"{"user":\#($0)}"# }.joined(separator: ",")
            return reply(#""currentUser":\#(people[1]),"recent":{"nodes":[{"pipelines":{"nodes":[\#(runs)]}}]}"#)
        }
        if query.contains("mergeRequest(iid:") { return reply(#""project":{"mergeRequest":{"sourceBranch":"staging-temp"}}"#) }
        let titles = ["Keep the timer on screen", "Remember the last page", "Add a shelf", "Sort by date"]
        let states = ["SUCCESS", "RUNNING", "FAILED", "MANUAL"]
        if query.contains("mergeRequests(") || query.contains("authoredMergeRequests(") {
            let requests = projects.indices.map { i in
                let project = "books/" + projects[i], date = Date.now.addingTimeInterval(-Double(180 + i * 360)).formatted(.iso8601)
                return #"{"iid":"\#(12+i)","title":"\#(titles[i])","draft":\#(i == 3),"conflicts":false,"webPath":"/\#(project)/-/merge_requests/\#(12+i)","sourceBranch":"\#(refs[i])","targetBranch":"main","updatedAt":"\#(date)","author":\#(people[i]),"project":{"name":"\#(projects[i])","fullPath":"\#(project)"},"sourceProject":{"fullPath":"\#(project)"},"headPipeline":{"id":"gid://gitlab/Ci::Pipeline/\#(23+i)","status":"\#(states[i])","path":"/\#(project)/-/pipelines/\#(23+i)"}}"#
            }
            if query.contains("authoredMergeRequests(") {
                let me = query.contains("currentUser")
                let rows = query.contains("kim") ? "" : requests[me ? 1 : 0]
                return reply(#""\#(me ? "currentUser" : "user")":{"authoredMergeRequests":{"nodes":[\#(rows)]}}"#)
            }
            let rows = query.contains("search:") ? "" : requests.joined(separator: ",")
            return reply(#""recent":{"nodes":[{"mergeRequests":{"nodes":[\#(rows)]}}]}"#)
        }
        if query.contains("pipelines(username:") {
            let rows = projects.indices.map { i in
                let date = Date.now.addingTimeInterval(-Double(180 + i * 360)).formatted(.iso8601)
                let ref = i == 0 ? "refs/merge-requests/12/head" : refs[i]
                let mr = i == 0 ? #","mergeRequest":{"iid":"12","sourceBranch":"staging-temp"}"# : ""
                return #"{"fullPath":"books/\#(projects[i])","pipelines":{"nodes":[{"id":"gid://gitlab/Ci::Pipeline/\#(23+i)","status":"\#(states[i])","ref":"\#(ref)","createdAt":"\#(date)","path":"/books/\#(projects[i])/-/pipelines/\#(23+i)","commit":{"title":"\#(titles[i])"}\#(mr)}]}}"#
            }
            return reply(#""recent":{"nodes":[\#(rows.joined(separator: ","))]}"#)
        }
        if query.contains("recent:") {
            if query.contains("search:") {
                let name = query.contains("\"old\"") ? "old" : "new"
                return reply(#""recent":{"nodes":[{"fullPath":"books/\#(name)"}]}"#)
            }
            let rows = projects.indices.map { i in
                let other = i == 2 ? #",{"ref":"release-26-12-15"}"# : ""
                return #"{"fullPath":"books/\#(projects[i])","pipelines":{"nodes":[{"ref":"\#(refs[i])"}\#(other)]}}"#
            }
            return reply(#""recent":{"nodes":[\#(rows.joined(separator: ","))]}"#)
        }
        if query.contains(" { ref }") { return reply(#""project":{"pipeline":{"ref":"main"}}"#) }
        let aliases = query.matches(of: /p(\d+): project\(fullPath: "books\/([^"]+)"\) \{ name (pipeline|pipelines)\(/).map { match in
            let name = String(match.2), i = projects.firstIndex(of: name) ?? 0
            let state = [failed ? "FAILED" : "SUCCESS", "RUNNING", "FAILED", "MANUAL"][i]
            let job = ["staging_deploy", "deploy_qa", "pre-prod-deploy", "deploy_preview"][i]
            let title = titles[i]
            let date = Date.now.addingTimeInterval(-Double([300, 120, 780, 3600][i])).formatted(.iso8601)
            let pipeline = #"{"id":"gid://gitlab/Ci::Pipeline/\#(23+i)","ref":"\#(refs[i])","status":"SUCCESS","createdAt":"\#(date)","path":"/books/\#(name)/-/pipelines/23","commit":{"title":"\#(title)"},"jobs":{"nodes":[{"name":"\#(job)","status":"\#(state)","startedAt":"\#(date)","finishedAt":"\#(date)"}]}}"#
            let field = match.3 == "pipeline" ? #""pipeline":\#(pipeline)"# : #""pipelines":{"nodes":[\#(pipeline)]}"#
            return #""p\#(match.1)":{"name":"\#(name)",\#(field)}"#
        }
        return reply(aliases.joined(separator: ","))
    }
}

extension Drive {
    static func author(_ name: String, _ hands: Hands) async { await choose(name, in: "Author: ", hands) }

    /// Picks from the very menu that SwiftUI has made for a button.
    static func choose(_ name: String, in button: String, _ hands: Hands) async {
        (MenuHand.wanted, MenuHand.titles) = (name, [])
        defer { MenuHand.wanted = nil }
        expect(await hands.click(button), "open the \(button) menu")
        await eventually("“\(name)” is in it") { MenuHand.titles.contains(name) }
        await pause()
    }

    private static func interruptedConnection() async throws {
        let (controller, hands) = try await open(.watch)
        defer { finish(controller) }
        let model = controller.model, git = PretendGitLab()
        _ = try git.connect(controller)
        model.start(.json)
        model.editingWatch?.target = "https://api.example.com/v1/build"
        model.editingWatch?.headerText = "Accept: application/json"
        let original = model.editingWatch
        controller.closePanel()
        controller.showPanel(.watch)
        model.pickPipeline(git.server)
        await choose("Connection…", in: "More for GitLab", hands)
        await eventually("the connection leaves the unfinished watch waiting") { model.editingWatch?.kind == .gitlab && model.interruptedWatch == original }
        model.editingWatch?.name = "New name"
        model.showAlerts()
        expect(model.interruptedWatch?.name == "New name" && model.toast?.undo != nil, "a second interruption offers Undo")
        model.undo()
        model.continueWatch()
        expect(model.editingWatch == original, "Undo brings back the address and the headers")
        model.cancelWatch()
        expect(model.toast?.undo != nil, "the original form still knows it has changes")
    }

    private static func visiblePins() async throws {
        let (controller, hands) = try await open(.watch)
        defer { finish(controller) }
        let model = controller.model, git = PretendGitLab(), desk = try git.connect(controller)
        controller.engine.stop()
        let pin = git.pin(0)
        model.prefs.savePins([pin])
        desk.look()
        await eventually("a first look") { desk.state(pin) != nil && !desk.asking }
        func hidden(_ page: String) async {
            await pause()
            let before = git.calls
            for _ in 0..<4 { git.time += 31; model.now += 31; await pause(100) }
            expect(git.calls == before && hands.find("Unpin") == nil, "no pin requests on " + page)
        }
        model.watchPage = .alerts
        await hidden("Alerts")
        model.watchPage = .list
        model.edit(WatchDraft(kind: .price))
        await hidden("a form")
        model.editingWatch = nil
        model.isSearching = true
        await hidden("Search")
        let before = git.calls
        model.isSearching = false
        await eventually("the pins are checked on return") { git.calls > before && !desk.asking }
        let seen = git.calls
        git.time += 31
        model.now += 31
        await eventually("the list stays current") { git.calls > seen }
    }

    static func pins() async throws {
        let only = ProcessInfo.processInfo.environment["VERSO_PART"]
        if only == nil || only == "gitlab" { try await visiblePins(); try await interruptedConnection(); try await gitLabPins() }
        if only == nil || only == "github" { try await gitHubPins() }
    }

    private static func gitLabPins() async throws {
        let (controller, hands) = try await open(.watch)
        defer { finish(controller) }
        let model = controller.model, store = controller.store, git = PretendGitLab()
        let desk = try git.connect(controller), pin = git.pin(0)
        hands.window.setContentSize(Preferences.smallestPanel)
        func menu() -> NSMenu { controller.iconWindow.icon.makeMenu() }
        func done() async { await eventually("the look ends", seconds: 2) { !desk.asking } }
        // The offer itself needs no connection.
        let offer = "Pin a pipeline and see here if it’s deployed"
        expect(await hands.sees(offer), "the page says that it can be done")
        desk.look()
        await pause()
        expect(menu().items.first?.title.hasPrefix("Write something down") == true && git.calls == 0, "without pins there is nothing else to ask", "\(menu().items.first?.title ?? "none"), \(git.calls)")
        model.watchPage = .alerts
        let figure = menu()
        guard let entry = figure.items.firstIndex(where: { $0.title == "GitLab pipelines…" }) else { return expect(false, "the figure’s menu offers it as well") }
        figure.performActionForItem(at: entry)
        expect(desk.picking == git.server && model.isOpen && model.tab == .watch && model.watchPage == .list, "the figure’s menu leads there from any page")
        await eventually("it finds out what there is on opening") { desk.state(git.pin(2)) != nil && git.calls == 3 + Pin.likely / Pin.branchesPerQuestion }
        let asked = git.calls
        await hands.click("Back")

        // Connected once is connected. Whoever clicks on GitLab sees what is going on there, and never the question for a token.
        model.start(.gitlab)
        expect(desk.picking == git.server && model.editingWatch == nil, "choosing GitLab again opens the pipelines")
        expect(await hands.sees("Pin books/quiz, staging-temp") && hands.find("Access token") == nil, "with everything in it, and nothing to fill in")
        await hands.click("Back")
        await hands.click("GitLab", role: "AXStaticText")
        expect(desk.picking == git.server && model.editingWatch == nil, "so does a click on the watch itself")
        await hands.click("Back")
        if let watch = store.watches.first(where: { $0.pinServer != nil }) {
            await model.edit(watch)
            expect(await hands.sees("Saved in your Keychain") && hands.find("Access token", role: "AXTextField") == nil, "its settings don’t ask for the token either")
            model.editingWatch?.name = "Ours"
            await hands.click("Save")
            let after = store.watches.first { $0.id == watch.id }
            expect(await model.headers(of: after)?.values.first == "pretend" && after?.name == "Ours" && after?.headerVersion == watch.headerVersion, "and leave it as it is")
            if let after { await model.edit(after) }
            await hands.click("Replace…")
            expect(model.editingWatch?.token == "" && hands.find("Saved in your Keychain") == nil, "unless somebody wants to enter another one")
            await hands.click("Cancel")
            expect(await model.headers(of: store.watches.first { $0.id == watch.id })?.values.first == "pretend", "which only counts once it is saved")
        }
        await hands.click(offer)
        let row = await hands.waitFor("Pin books/quiz, staging-temp")
        expect(row?.value == "Deployed" && git.calls == asked, "the list is there at once, and says how each is doing", "\(row?.value ?? "none"), \(git.calls - asked) more")
        await hands.enter()
        expect(model.prefs.pins.isEmpty, "Return in the empty field pins nothing")
        var visited: URL?
        model.browse = { visited = $0 }
        expect(await hands.click("Open quiz, staging-temp: Deployed"), "the branch can be opened")
        expect(visited?.path() == "/books/quiz/-/pipelines/23" && desk.visible.isEmpty, "opening the pipeline leaves the pins alone")
        expect(await hands.click("Merge requests"), "choose merge requests")
        expect(await hands.click("Open Keep the timer on screen"), "open the first request")
        expect(visited?.absoluteString == git.server + "/books/quiz/-/merge_requests/12" && desk.visible.isEmpty, "the request opens without pinning")
        visited = nil
        expect(await hands.click("Pin books/quiz, staging-temp"), "pin the source branch")
        await done()
        expect(desk.visible == [pin] && visited == nil, "the pin has its own button")
        await hands.click("Unpin books/quiz, staging-temp")
        let controls = ["Pipelines", "Merge requests", "Author: Everyone", "Open Keep the timer", "Pin books/quiz"].compactMap { hands.find($0)?.frame }
        expect(controls.count == 5 && controls.allSatisfy { hands.window.frame.contains($0) }, "the controls fit the smallest panel", "\(controls)")
        await hands.click("Project, or a link from GitLab")
        let beforeSearch = git.calls
        await hands.type("!13")
        expect(hands.find("Open Remember the last") != nil && hands.find("Open Keep the timer") == nil && git.calls == beforeSearch, "a number filters the requests at once")
        await eventually("and GitLab looks for matching projects") { git.calls == beforeSearch + 1 }
        await hands.key("a", code: 0, .command)
        (hands.window.firstResponder as? NSTextView)?.deleteBackward(nil)
        await pause(100)
        git.hold = true
        await author("Me", hands)
        await eventually("my requests are on their way", seconds: 2) { git.waiting != nil }
        await author("Anna Berg", hands)
        expect(await hands.sees("Author: Anna Berg"), "the chosen name is on the menu")
        git.waiting?.resume(); git.waiting = nil
        await pause()
        expect(hands.find("Open Keep the timer") != nil && hands.find("Open Remember the last") == nil, "an earlier choice cannot replace the new one")
        let requests = git.calls
        git.time.addTimeInterval(59)
        model.now = .now
        await pause()
        expect(git.calls == requests, "the list stays fresh for a minute")
        git.status = 503
        git.time.addTimeInterval(2)
        model.now = .now
        expect(await hands.sees("Couldn’t ask GitLab") && hands.find("Open Keep the timer") != nil && git.calls == requests + 1, "a failed refresh keeps the list and explains why")
        git.status = 200
        let saved = Preferences(store: store).gitLabPages[git.server]
        expect(saved?.requests == true && saved?.author.name == "Anna Berg", "the page and author are remembered for this server")
        controller.closePanel()
        let shut = git.calls
        git.time.addTimeInterval(301)
        model.now = .now
        await pause()
        expect(git.calls == shut, "the panel has to be open too")
        controller.showPanel(.watch)
        await eventually("the list and people are asked again on opening") { git.calls == shut + 2 }
        await hands.click("Back")
        let closed = git.calls
        git.time.addTimeInterval(301)
        model.now = .now
        await pause()
        expect(git.calls == closed, "no list or people when the page is closed")
        await hands.click("Ours", role: "AXStaticText")
        expect(await hands.sees("Open Keep the timer") && hands.find("Author: Anna Berg") != nil, "the watch returns to the same page")
        await hands.click("Back")
        await hands.click(offer)
        expect(await hands.sees("Open quiz, !12: Deployed") && hands.find("Author: Anna Berg") != nil, "the offer leads to pipelines and keeps the author")
        await hands.click("Project, or a link from GitLab")
        let filtered = git.calls
        await hands.type("shelf")
        await pause(500)
        expect(hands.find("Open library") != nil && hands.find("Open quiz") == nil && git.calls == filtered, "the commit title filters here")
        await hands.key("a", code: 0, .command)
        (hands.window.firstResponder as? NSTextView)?.deleteBackward(nil)
        await pause(100)
        await author("Everyone", hands)
        expect(await hands.sees("Author: Everyone"), "back to every branch")
        expect(await hands.click("Pin books/quiz, staging-temp"), "pin from the list")
        await done()
        expect(desk.state(pin)?.word == "Deployed" && store.watches.first?.paused == true, "a paused watch still lends its sign-in")
        expect(await hands.click("Pin books/library, release-*"), "follow each new release")
        await done()
        expect(desk.visible.last.flatMap(desk.state)?.ref == git.refs[2], "the pattern shows the branch it found")
        await hands.click("Project, or a link from GitLab")
        let calls = git.calls
        git.hold = true
        await hands.type("old")
        expect(git.calls == calls, "typing waits a moment before asking")
        await eventually("the search started", seconds: 2) { git.waiting != nil }
        await hands.key("a", code: 0, .command)
        await hands.type("new")
        expect(await hands.sees("Pin books/new"), "the newer search comes in")
        git.waiting?.resume(); git.waiting = nil
        await pause()
        expect(hands.find("Pin books/old") == nil && hands.find("Pin books/new") != nil, "the earlier search can’t put its results back")
        expect(await hands.click("Open new, Any branch") && visited?.absoluteString == git.server + "/books/new/-/pipelines", "a branch without a reading opens its pipelines")
        await hands.click("Project, or a link from GitLab")
        await hands.key("a", code: 0, .command)
        await hands.type(git.server + "/books/reader/-/pipelines/85")
        expect(await hands.sees("Pin books/reader, main"), "a pipeline link leads to its branch")
        await hands.enter()
        await done()
        expect(desk.visible.last == git.pin(1), "Return pins the first result")
        await hands.escapeKey()
        expect(desk.picking == nil && model.isOpen, "Escape returns to Watching")
        if desk.picking != nil { desk.picking = nil }
        visited = nil
        expect(await hands.click("Open quiz, staging-temp: Deployed to staging"), "the row says what happened and where")
        expect(visited?.absoluteString == git.server + "/books/quiz/-/pipelines/23", "the click opens the pipeline")
        // The watch itself also has a “Pipelines of …” button, even without a pointer.
        expect(hands.find("Pipelines", role: "AXStaticText") != nil, "the pinned section has a heading")
        model.watchFilter.group = .gitlab
        await eventually("a filter hides the pins") {
            hands.find("Pipelines", role: "AXStaticText") == nil && hands.find("Open quiz, staging-temp") == nil
        }
        model.watchFilter = Filter()
        expect(await hands.click("All pipelines…"), "the plus opens the picker")
        expect(await hands.click("Unpin books/quiz, staging-temp") && !desk.visible.contains(pin), "unpin")
        expect(await hands.click("Undo") && desk.visible.first == pin, "undo puts it back in place")
        await hands.click("Back")
        expect(desk.picking == nil, "Done returns to the list")
        await done()
        // Leave one branch so each look is a single question.
        expect(hands.find(offer) == nil, "with pins there is no need for the offer")
        for other in desk.visible.dropFirst() { desk.toggle(other, model: model) }
        await done()
        model.show(.ideas)
        await pause()
        let before = git.calls
        git.time.addTimeInterval(31)
        git.hold = true
        git.fails = true
        let open = menu(), first = open.items.first
        expect(first?.title == "quiz  staging-temp" && first?.subtitle?.hasPrefix("Deployed to staging") == true && open.items[1].isSeparatorItem, "the menu opens with what was known")
        await eventually("the menu asks once", seconds: 2) { git.waiting != nil }
        model.show(.watch)
        await pause()
        git.waiting?.resume(); git.waiting = nil
        await done()
        expect(first?.subtitle?.hasPrefix("Deploy failed") == true && git.calls == before + 1, "the same item changes and the tab doesn’t ask twice", "\(first?.subtitle ?? "none"), \(git.calls - before) requests")
        visited = nil
        open.performActionForItem(at: 0)
        expect(visited?.path() == "/books/quiz/-/pipelines/23", "the menu opens the same pipeline")
        model.show(.ideas)
        await pause()
        git.time.addTimeInterval(31)
        model.show(.watch)
        await eventually("opening the tab asks again after 30 seconds", seconds: 2) { git.calls == before + 2 }
        await done()
        model.now = .now
        await pause()
        expect(git.calls == before + 2, "nothing new is needed yet")
        git.status = 503
        git.time.addTimeInterval(31)
        model.now = .now
        await eventually("what’s known stays when the server goes away", seconds: 2) { desk.problem(now: .now)?.contains("Last checked") == true && desk.state(pin)?.word == "Deploy failed" }
        expect(first?.subtitle?.contains("seen ") == true && PinLabel(pin, desk).symbol == "clock", "the menu marks the last known result")
        git.status = 403
        desk.look(); await done()
        expect(desk.problem(now: .now)?.contains("token") == true, "a refused token is explained")
        git.time.addTimeInterval(400)
        model.pickPipeline()
        expect(await hands.sees("GitLab doesn’t accept its token"), "only then the page has something to say about it")
        await hands.click("Enter a new token…")
        expect(desk.picking == nil && model.editingWatch?.kind == .gitlab, "and leads to where another one can be entered")
        await hands.click("Cancel")
        git.status = 200
        git.hold = true
        desk.look()
        await eventually("an old answer is on its way", seconds: 2) { git.waiting != nil }
        controller.sleep()
        let asleep = git.calls
        desk.look()
        await pause()
        expect(!desk.asking && git.calls == asleep, "nothing while asleep")
        desk.wake()
        git.fails = false
        desk.look(); await done()
        git.waiting?.resume(); git.waiting = nil
        await pause()
        expect(desk.state(pin)?.word == "Deployed" && desk.problem(now: .now) == nil, "a late answer from before sleep cannot replace a newer one")
        git.hold = true
        desk.look()
        await eventually("another request started", seconds: 2) { git.waiting != nil }
        desk.toggle(pin, model: model)
        git.waiting?.resume(); git.waiting = nil
        await pause()
        expect(!desk.asking && desk.visible.isEmpty, "unpinning drops answers still on their way")
        model.undo(); await done()
        for i in 1...8 {
            desk.toggle(Pin(server: git.server, project: "books/" + String(repeating: "long-name", count: 12) + "\(i)", ref: pin.ref), model: model)
        }
        await done()
        expect(desk.visible.count == 8 && model.toast?.text.contains("eight") == true, "the ninth is refused")
        expect(Preferences(store: store).pins == desk.visible, "all eight survive in order")
        let rows = await hands.thingsOnPage().filter { $0.label.hasPrefix("Open long-name") }
        expect(!rows.isEmpty && rows.allSatisfy { $0.frame.width <= 440 && $0.frame.height < 50 }, "long rows stay inside the small window", "\(rows.first?.frame ?? .zero), \(rows.count)")
        expect(model.waiting == 0 && store.alerts.isEmpty && controller.notes.isEmpty, "pins stay quiet")
        if var watch = store.watches.first {
            controller.engine.wake()
            let calls = git.calls
            watch.paused = false
            store.updateWatch(watch)
            controller.engine.checkNow(watch.id)
            await eventually("finishing the watch checks the pins") { git.calls > calls && !controller.engine.isChecking(watch.id) }
            await done()
            store.deleteWatch(watch.id)
            let gone = git.calls
            desk.look()
            await pause()
            expect(git.calls == gone && desk.visible.isEmpty && model.prefs.pins.count == 8 && hands.find("Pipelines") == nil, "forgetting the watch hides its pins and keeps them")
        }
    }
}
