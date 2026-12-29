import AppKit
@testable import VersoCore
@testable import VersoUI

@MainActor
enum Shots {
    static func run(folder: String, theme: String, only: String?, palette: String?) async throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let notion = PretendNotion()
        let line = PretendLine(), pushover = PretendPhone(), controller = try await makeController(pushover: pushover, line: line, notion: notion.client)
        controller.prefs.dressesUp = false    // the same pictures all year
        controller.start()
        let model = controller.model
        controller.prefs.appearance = theme == "dark" ? .dark : .light
        if let id = palette.flatMap(Palette.ID.init) { controller.prefs.theme = id }
        controller.prefs.opacity = 1    // glass only exists on a real screen
        // Every page in a window of this size, such as "440x380"
        if let size = ProcessInfo.processInfo.environment["VERSO_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            controller.prefs.panelSize = CGSize(width: size[0], height: size[1])
        }
        try? await Task.sleep(for: .milliseconds(150))
        func wanted(_ screen: String) -> Bool { only.map { $0.split(separator: ",").contains { screen.contains($0) } } ?? true }
        func shoot(_ screen: String, _ window: NSWindow?) async {
            guard wanted(screen) else { return }
            try? await Task.sleep(for: .milliseconds(400))
            for _ in 1...60 where (window as? FloatingPanel)?.isTravelling == true { try? await Task.sleep(for: .milliseconds(30)) }
            guard let window, window.isVisible else { print("no visible window for \(screen): \(window.map { "\($0.frame) number \($0.windowNumber)" } ?? "nil")"); return }
            if window.frame.height < 20 || window.frame.width < 20 { print("\(screen) has an odd size: \(window.frame)") }
            Shell2.shoot(window, "\(folder)/\(screen)-\(theme).png")
        }
        func panel(_ screen: String, _ tab: AppModel.Tab, _ change: () -> Void = {}) async {
            guard wanted(screen) else { return }
            model.openIssue = nil; model.openReminder = nil; model.editingWatch = nil; model.showsSettings = false; model.isSearching = false
            controller.showPanel(tab)
            change()
            await shoot(screen, controller.panel)
        }
        await panel("ideas", .ideas)
        await panel("tasks", .tasks)
        await panel("detail", .tasks) { model.openIssue = controller.store.issues.first { $0.kind == .bug && $0.completedAt == nil }?.id }
        await panel("reminders", .reminders) { model.reminderDraft = "book a table tomorrow at 8pm #family" }
        await panel("editor", .reminders) { model.reminderDraft = ""; model.openReminder = controller.store.reminders.first { $0.title.hasPrefix("Pay") }?.id }
        if ["empty", "usual", "full", "edit"].contains(where: { wanted("calendar-" + $0) }) {
            let mac = PretendCalendars()
            for (name, count) in [("empty", 0), ("usual", 6), ("full", 1000)] {
                mac.fill(model, count: count)
                if count == 1000 {
                    mac.entries[0].fields.title = String(repeating: "Reiseplanung 東京 ", count: 150)
                    mac.entries[0].fields.place = String(repeating: "南口 ", count: 300)
                }
                await model.calendars.look()
                await panel("calendar-" + name, .calendar)
            }
            if let event = mac.entries.dropFirst().first {
                model.events.open(event)
                await panel("calendar-edit", .calendar)
                model.events.edit = nil
            }
        }
        await panel("watch", .watch) { model.watchPage = .list }
        await panel("json", .watch) { var draft = WatchDraft(kind: .json); draft.target = "https://api.example.com/v1/build"; draft.ruleKind = .above; draft.amount = "90"; model.editingWatch = draft }
        await panel("moved", .watch) {
            var draft = WatchDraft(Watch(id: 1, name: "Build", source: .page(url: "https://ci.example.com/build"), rule: .contains("passed"), headerVersion: 1), headers: ["Authorization": "Bearer 1"])
            draft.target = "https://ci.example.org/build"; draft.addressChanged(); model.editingWatch = draft
        }
        await panel("gitlab", .watch) { var draft = WatchDraft(kind: .gitlab); draft.target = "https://gitlab.example.com"; draft.token = "glpat-0123456789abcdef"; model.editingWatch = draft }
        await panel("mail", .watch) { var draft = WatchDraft(kind: .mail); draft.target = "anna@gmail.com"; draft.token = "abcd efgh ijkl mnop"; model.editingWatch = draft }
        if wanted("notion") {
            var draft = WatchDraft(kind: .notion)
            draft.token = PretendNotion.token
            draft.found(try await notion.client.discover(token: draft.token).get())
            draft.databases = ["tasks"]
            await panel("notion-editor", .watch) { model.edit(draft) }
            guard await model.save(draft), let id = controller.store.watches.last?.id else { throw CheckProblem("Couldn’t make the sample Notion watch") }
            await Drive.eventually("the sample pages arrived") { controller.store.watches.last?.state.notion != nil }
            notion.assign()
            controller.engine.checkNow(id)
            await Drive.eventually("the sample assignment arrived") { controller.store.alerts.first?.watchID == id }
            await panel("notion-pages", .watch) { model.notionList = id }
            model.notionList = nil
            await panel("notion-alert", .watch) { model.watchPage = .alerts }
            notion.expire()
            controller.engine.checkNow(id)
            await Drive.eventually("the sample token expired") { controller.store.watches.last?.state.problem == Notion.expired }
            await panel("notion-expired", .watch) { model.notionList = id }
            model.notionList = nil
            controller.store.deleteWatch(id)
        }
        if wanted("pipelines") {
            // One on the list, as it looks after a while.
            var state = WatchState()
            (state.value, state.seenItems, state.gitlab) = ("1 running", [], GitLabMemory(account: "sam"))
            controller.engine.stop()
            if let id = controller.store.addWatch(name: "GitLab", source: .gitlab(server: "https://gitlab.example.com"), rule: .everything, every: 120, state: state) { controller.store.record(id, state: state, draft: nil, next: .now.addingTimeInterval(60)) }
        }
        await panel("pipelines", .watch) { model.watchPage = .list }
        if wanted("pins") {
            let git = PretendGitLab(), desk = try git.connect(controller)
            model.prefs.savePins(git.projects.indices.map(git.pin))
            desk.look()
            await panel("pins", .watch) { model.watchPage = .list }
            await panel("pins-picker", .watch) { model.pickPipeline() }
            if let account = desk.account(git.server) {
                let people = desk.authors(.init(account: account, page: .init()))
                if let anna = people.first(where: { $0.username == "anna" }) {
                    await panel("pins-author", .watch) { model.prefs.gitLabPages[git.server] = .init(author: .person(anna)) }
                }
                await panel("pins-requests", .watch) { model.prefs.gitLabPages[git.server] = .init(requests: true) }
                if let kim = people.first(where: { $0.username == "kim" }) {
                    await panel("pins-empty", .watch) { model.prefs.gitLabPages[git.server] = .init(requests: true, author: .person(kim)) }
                }
            }
            desk.picking = nil
            model.prefs.savePins([])
            if let watch = controller.store.watches.first(where: { $0.pinServer == git.server }) { controller.store.deleteWatch(watch.id) }
        }
        if ProcessInfo.processInfo.environment["VERSO_FIELDS"] != nil {
            func fields(in view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
            for field in controller.panel?.contentView.map(fields) ?? [] where field.isEditable {
                let prompt = field.placeholderAttributedString
                let color = prompt.flatMap { $0.length > 0 ? $0.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil }
                print("field “\(field.stringValue)” prompt “\(prompt?.string ?? field.placeholderString ?? "")” colour \(color.map { "\($0)" } ?? "none")")
            }
        }
        await panel("alerts", .watch) { model.watchPage = .alerts }
        if wanted("meeting") {
            controller.store.clearAlerts()
            let wispr = try PretendWispr(for: controller)
            try wispr.meet("a", "Quiz release planning", ago: 40, PretendWispr.planning)
            controller.closePanel()
            controller.prefs.usesBubble = true
            _ = await model.watchMeetings()
            controller.engine.start()
            for _ in 0..<60 where controller.store.alerts.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(3))
            await shoot("meeting-said", controller.bubble)
            if let alert = controller.store.alerts.first { model.addTasks(from: alert, [3]) }
            await panel("meeting-list", .watch) { model.watchPage = .alerts }
            await panel("meeting-form", .watch) { model.editingWatch = WatchDraft(kind: .wispr) }
        }
        if wanted("ask") {
            let store = controller.store, day = 86400.0
            func said(_ who: Assistant, _ question: String, _ answer: String, ago: Double, isUnread: Bool = false, place: String = "") {
                guard let new = store.ask(question, in: nil, begins: (who, place), now: .now.addingTimeInterval(-ago)) else { return }
                store.setAnswer(new.answer, in: new.chat, answer, .done, isUnread: isUnread, now: .now.addingTimeInterval(-ago))
            }
            said(.claude, "What does EXPLAIN tell me about an index?", "Look at `type` and `key`.", ago: 9 * day)
            said(.claude, "A kinder way to say “as per my last email”", "“Just to bring this back up…”", ago: day)
            said(.claude, "Which date is the second Monday of March 2027?", "**8 March 2027.**", ago: 4000, isUnread: true)
            said(.claude, "How do I undo the last commit but keep my changes?", """
                Use a soft reset. It takes the commit away and leaves **everything staged**:

                ```sh
                git reset --soft HEAD~1
                ```

                - To unstage it as well, leave out `--soft`.
                - If it was pushed already, use `git revert HEAD` instead. More in [the manual](https://git-scm.com/docs/git-reset).

                | You want | Use |
                | --- | --- |
                | keep changes staged | `--soft` |
                | throw them away | `--hard` |
                """, ago: 60)
            await panel("ask", .ask) { model.ask.show(nil) }
            await panel("ask-chat", .ask) { model.ask.show(store.chats.first?.id) }
            if let id = store.chats.first?.id {
                model.ask.reply("And if somebody has pulled it?")
                for _ in 0..<50 where line.calls.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
                line.calls.first?.say("Then don’t rewrite it. **Revert** makes a new commit that")
                await panel("ask-writing", .ask) { if model.ask.open != id { model.ask.show(id) } }
                line.calls.first?.end(.failed("You’ve hit your limit · resets 3 pm"))
                await panel("ask-trouble", .ask)
            }
            model.app = PretendLine.app
            line.threads = .success([
                AssistantThread(id: "a", title: "Preload the next question", link: "", isBusy: true, date: .now.addingTimeInterval(-90)),
                AssistantThread(id: "b", title: "Move the timer to the server’s end time", link: "", isBusy: false, date: .now.addingTimeInterval(-7000)),
                AssistantThread(id: "c", title: "Why is the nightly export slow since the last release of the reports service?", link: "", isBusy: false, date: .now.addingTimeInterval(-3 * day)),
            ])
            controller.prefs.asksWhom = .t3code
            await panel("ask-which", .ask) { model.ask.show(nil) }
            await panel("ask-threads", .ask) { model.ask.show(nil); model.ask.folder = "/Users/sam/work/quiz-platform" }
            controller.prefs.asksWhom = .claude
        }
        await panel("done", .done)
        await panel("search", .ideas) { model.isSearching = true; model.searchText = "quiz" }
        await panel("settings", .ideas) { model.showsSettings = true }
        if wanted("doing") {
            for (name, text) in [("start", ""), ("items", "move "), ("goal", "move spinner to "), ("whole", "done re")] {
                controller.showDoing()
                model.doing.text = text
                model.settleDoing()
                model.settleDoing()
                if name == "goal", model.doing.target == nil, let first = controller.store.issues.first(where: { $0.completedAt == nil }) {
                    _ = model.choose(.init(title: "", detail: "", effect: .target(.issue(first.id))))
                }
                await shoot("doing-" + name, controller.doing)
                controller.toggleDoing()
            }
        }
        if wanted("backup") {
            let desk = model.backups, folder = controller.store.home.root.deletingLastPathComponent().appending(path: "Backups \(UUID())", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            func backup(_ name: String, at row: String = "Restore a backup") async {
                controller.showPanel(.ideas)
                model.showsSettings = true
                guard let hands = controller.panel.map(Hands.init), let row = await hands.waitFor(row) else { return print("no backup rows") }
                hands.scroll(to: row.frame)
                await shoot(name, controller.panel)
            }
            await backup("backup-off")
            if let hands = controller.panel.map(Hands.init) {
                await hands.click("Turn on…", role: "AXButton")
                await backup("backup-new", at: "Use a password instead")
                await hands.click("Use a password instead", role: "AXButton")
                await backup("backup-password", at: "Choose a folder…")
                await hands.click("Cancel", role: "AXButton")
            }
            _ = desk.turnOn(.new(), in: folder)
            await desk.settle()
            await backup("backup-on")
            if let file = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first {
                desk.open(file)
                await backup("backup-found", at: "Restore and restart")
                desk.turnOff()
                desk.open(file)
                await backup("backup-code", at: "Enter your backup code")
                desk.cancel()
            }
        }
        if wanted("people") {
            // The board of somebody who leads a team, once with tasks that have a person and once without.
            Demo.staff(controller.store)
            await panel("people-off-board", .tasks)
            await panel("people-off-detail", .tasks) { model.openIssue = controller.store.issues.first { $0.kind == .bug && $0.completedAt == nil }?.id }
            model.hasPeople = true
            await panel("people-board", .tasks)
            await panel("people-typing", .tasks) { model.issueDraft = "Fix the export alert @priya !high #work by friday" }
            await panel("people-narrowed", .tasks) { model.issueDraft = ""; model.issueFilter.person = "Anna Berg" }
            await panel("people-detail", .tasks) { model.issueFilter = Filter(); model.openIssue = controller.store.issues.first { $0.kind == .bug && $0.completedAt == nil }?.id }
            await panel("people-done", .done)
            await panel("people-search", .ideas) { model.isSearching = true; model.searchText = "anna" }
            controller.showPanel(.ideas); model.isSearching = false; model.showsSettings = true
            if let hands = controller.panel.map(Hands.init), let row = await hands.waitFor("Tasks have a person") { hands.scroll(to: row.frame) }
            await shoot("people-settings", controller.panel)
            model.hasPeople = false
        }
        if wanted("phone") { await phone(controller, pushover, shoot) }
        if wanted("animations") {
            // Sheets or cut files named after their occasion, such as "bug.png", if a folder is given.
            if let folder = ProcessInfo.processInfo.environment["VERSO_SHEETS"] {
                for file in try FileManager.default.contentsOfDirectory(atPath: folder) {
                    if let pose = Pose(rawValue: String(file.prefix { $0.isLetter })) { controller.wardrobe.usePose(pose, URL(filePath: folder).appending(path: file)) }
                }
                try? await Task.sleep(for: .seconds(3))
            }
            controller.showPanel(.ideas)
            model.showsSettings = true
            try? await Task.sleep(for: .milliseconds(500))
            func lists(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
            if let list = controller.panel?.contentView.map(lists)?.first { list.contentView.scroll(to: CGPoint(x: 0, y: 250)); list.reflectScrolledClipView(list.contentView) }
            await shoot("animations", controller.panel)
        }
        if wanted("choices") {
            controller.showPanel(.ideas)
            model.showsSettings = true
            controller.prefs.opacity = 0.317
            controller.prefs.usesBubble = true
            func lists(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
            for y in stride(from: 0.0, to: 1300, by: 260) {
                if let list = controller.panel?.contentView.map(lists)?.first { list.contentView.scroll(to: CGPoint(x: 0, y: y)); list.reflectScrolledClipView(list.contentView) }
                try? await Task.sleep(for: .milliseconds(120))
            }
            controller.prefs.opacity = 1
            await shoot("choices", controller.panel)
        }
        if wanted("calendars") {
            // Every state of that part of the settings, and what is said from there. On a Saturday, when nothing has to wait.
            let mac = PretendCalendars(), desk = model.calendars, calendar = controller.store.calendar, saturday = Due(text: "2026-12-26T11:00")!.date(calendar: calendar), google = PretendCalendars.google, office = PretendCalendars.office
            (desk.source, desk.clock, desk.patience) = (mac, { saturday }, .milliseconds(20))
            func lists(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(lists) }
            func calendars(_ name: String, _ access: CalendarAccess = .full, _ accounts: [CalendarAccount] = [], further: CGFloat = 0) async {
                (mac.allowed, mac.accounts) = (access, accounts)
                controller.showPanel(.ideas)
                model.showsSettings = true
                await desk.look()
                try? await Task.sleep(for: .milliseconds(150))
                guard let panel = controller.panel, let list = panel.contentView.map(lists)?.first else { return }
                let hands = Hands(window: panel)
                func scroll(_ y: CGFloat) async { list.contentView.scroll(to: CGPoint(x: 0, y: y)); list.reflectScrolledClipView(list.contentView); try? await Task.sleep(for: .milliseconds(60)) }
                // The page is only built as far as it was scrolled. Then the title goes to the top.
                for y in stride(from: 0.0, to: 4000, by: 200) { if hands.find("Calendars", role: "AXStaticText") != nil { break }; await scroll(y) }
                for _ in 0..<2 { if let title = hands.find("Calendars", role: "AXStaticText") { await scroll(list.contentView.bounds.minY + panel.convertToScreen(list.convert(list.bounds, to: nil)).maxY - title.frame.maxY - 8) } }
                if further > 0 { await scroll(list.contentView.bounds.minY + further) }
                await shoot("calendars-\(name)", panel)
            }
            await calendars("unasked", .unasked)
            await calendars("refused", .refused)
            await calendars("addonly", .addOnly)
            await calendars("managed", .managed)
            await calendars("none")
            await calendars("new", .full, [google, office, PretendCalendars.contacts])
            controller.prefs.calendarChoices.accounts = ["g1": .init(google, .personal), "g2": .init(office, .work, saysEverything: true), "b": .init(PretendCalendars.contacts, .personal), "old": .init(CalendarAccount(id: "old", title: "iCloud", calendars: []), .personal)]
            // One that may be back, and one that certainly isn't
            let exchange = CalendarAccount(id: "e1", title: "Exchange", calendars: ["Calendar"]), set = controller.prefs.calendarChoices.accounts
            controller.prefs.calendarChoices.accounts = ["e1": .init(exchange, .work), "g1": .init(google, .personal)]
            await calendars("back", .full, [CalendarAccount(id: "e2", title: exchange.title, calendars: exchange.calendars)])
            controller.prefs.calendarChoices.accounts = set
            await calendars("set", .full, [google, office, PretendCalendars.contacts])
            await calendars("more", .full, [google, office, PretendCalendars.contacts], further: 330)
            await calendars("rest", .full, [google, office, PretendCalendars.contacts], further: 600)
            controller.closePanel()
            Motion.reducedForTests = true    // all of it is there at once
            func said(_ name: String, _ events: [(String, String)]) async {
                controller.notes.forEach(controller.dismiss)
                controller.prefs.heard = [:]
                controller.prefs.calendarChoices.accounts["g1"]?.saysEverything = true
                mac.events = events.map { PretendCalendars.event($0.0, $0.1, calendar: calendar) }
                await desk.look()
                await shoot("calendars-\(name)-said", controller.bubble)
            }
            await said("one", [("Priya's birthday", "2026-12-26")])
            await said("tomorrow", [("Anna & Ben's 10th wedding anniversary", "2026-12-27")])
            await said("several", [("Priya bday", "2026-12-26"), ("Anna & Ben anniversary", "2026-12-27"), ("Golden wedding anniversary of Mr and Mrs Longname-Otherwise", "2026-12-26")])
            await said("soon", [("Design review", "2026-12-26T11:05")])
            controller.notes.forEach(controller.dismiss)
            Motion.reducedForTests = nil
        }
        controller.closePanel()
        controller.iconWindow.endPerformance()
        await shoot("icon", controller.iconWindow)
        if wanted("capture") {
            controller.showCapture()
            model.captureDraft = "Fix the export alert !high #work by friday"
            await shoot("capture", controller.capture)
            controller.capture?.orderOut(nil)
        }
        if wanted("quick") {
            controller.showCapture(.ask)
            model.captureDraft = "Name three rivers that end in the Bay of Bengal"
            await shoot("quick", controller.capture)
            controller.capture?.orderOut(nil)
            model.captureDraft = ""
        }
        if wanted("answer") {
            controller.prefs.usesBubble = true
            model.ask.begin("How do I undo the last commit but keep my changes?", shows: false)
            for _ in 0..<50 where line.calls.last?.question.text.hasPrefix("How do I undo") != true { try? await Task.sleep(for: .milliseconds(20)) }
            line.calls.last?.say("Use a soft reset. It takes the commit away and leaves **everything staged**:\n\n```sh\ngit reset --soft HEAD~1\n```\n\nTo unstage it as well, leave out `--soft`.")
            line.calls.last?.end()
            try? await Task.sleep(for: .seconds(3.5))
            await shoot("answer", controller.bubble)
            controller.notes.forEach(controller.dismiss)
        }
        if wanted("welcome") { try await Drive.welcomePictures(controller, folder: folder, theme: theme) }
        if wanted("wrapup") {
            controller.wrapUp()
            await shoot("wrapup", controller.bubble)
            controller.notes.forEach(controller.dismiss)
        }
        if wanted("pipeline") {
            controller.prefs.usesBubble = true
            controller.say(SpeechNote(title: "quiz: deployed to staging", text: "Preload the next question while the student is still answering", details: [Detail("Branch", "staging"), Detail("Took", "6 min")], mood: .good,
                                      choices: [.init(title: "Open", isMain: true) {}, .init(title: "Details") {}]))
            try? await Task.sleep(for: .seconds(3))
            await shoot("pipeline", controller.bubble)
            controller.notes.forEach(controller.dismiss)
        }
        if wanted("bubble"), let alert = controller.store.alerts.first {
            controller.prefs.usesBubble = true
            controller.announce([alert])
            await shoot("bubble", controller.bubble)
        }
        controller.stop()
        try? FileManager.default.removeItem(at: controller.store.home.root)
    }
}
