import AppKit
@testable import VersoCore
@testable import VersoUI

/// An inbox in memory, with somebody who writes when a test wants it.
final class PretendMail: MailLine, @unchecked Sendable {
    private let lock = NSLock()
    private var mails: [Mail] = [], trouble: MailTrouble?, all: [(address: String, password: String, picks: MailPicks, isFirst: Bool)] = []
    private var waiting: String?
    var problem: MailTrouble? { get { lock.withLock { trouble } } set { lock.withLock { trouble = newValue } } }
    /// The address of an inbox that never answers.
    var slow: String? { get { lock.withLock { waiting } } set { lock.withLock { waiting = newValue } } }
    var looks: [(address: String, password: String, picks: MailPicks, isFirst: Bool)] { lock.withLock { all } }

    func arrive(_ sender: String, _ subject: String) {
        lock.withLock { let id = "\(mails.count + 10)"; mails.insert(Mail(id: id, thread: id, sender: sender, subject: subject, date: .now), at: 0) }
    }
    func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook {
        let (mails, trouble) = lock.withLock { all.append((address, password, picks, known == nil)); return (self.mails, self.trouble) }
        if address == slow { try? await Task.sleep(for: .seconds(60)) }
        if let trouble { throw trouble }
        return MailLook(ids: mails.map(\.id), mails: known.map { known in mails.filter { !known.contains($0.id) } } ?? Array(mails.prefix(1)))
    }
}

extension Drive {
    /// Important mail, at the right time of day.
    static func mail() async throws {
        let line = PretendMail(), controller = try await makeController(demo: false, mail: line), store = controller.store, model = controller.model, prefs = controller.prefs
        (prefs.usesBubble, prefs.wrapsUp) = (true, false)
        prefs.panelSize = Preferences.smallestPanel
        // There is work all day long, every day, so it doesn't matter when this runs. Whose time it is gets picked by hand.
        (prefs.calendarChoices.workdays, prefs.calendarChoices.from, prefs.calendarChoices.until) = (Set(1...7), 0, 1439)
        func turn(_ profile: Profile?) { model.calendars.chosen = profile }
        turn(.personal)
        controller.start()
        controller.showPanel(.watch)
        await pause(400)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel)
        var visited: [String] = []
        model.browse = { visited.append($0.absoluteString) }
        line.arrive("Shop", "Your receipt")

        // Setting it up
        await hands.click("Gmail", role: "AXButton")
        await eventually("it is offered") { model.editingWatch?.kind == .mail && model.editingWatch?.missing == "Enter your Gmail address" }
        await hands.click("name@gmail.com")
        _ = await hands.ready(with: "")
        await hands.type("Anna@Example.com")
        await eventually("(the address)") { model.editingWatch?.missing == "Enter an app password" }
        await hands.click("Get one…", role: "AXButton")
        await eventually("a click leads to where Google makes them, in the right account") { visited == ["https://myaccount.google.com/apppasswords?authuser=anna%40example%2Ecom"] }
        if let field = hands.find("App password", role: "AXTextField") { await hands.click(field.frame) } else { expect(false, "there is a field for it") }
        _ = await hands.ready(with: "")
        await hands.type("hunter2!")
        await eventually("one’s usual password isn’t taken") { model.editingWatch?.missing == "An app password has 16 letters" }
        model.editingWatch?.token = ""
        await pause(100)
        await hands.type("abcd efgh ijkl mnop")
        await eventually("nothing is missing any more") { model.editingWatch?.missing == nil && model.editingWatch?.token == "abcd efgh ijkl mnop" }
        expect(model.editingWatch?.time == nil, "an address at work counts at any time")
        model.editingWatch?.target = "anna@gmail.com"
        expect(model.editingWatch?.time == .personal, "a private one after work, unless somebody says otherwise")
        line.problem = .refused("Gmail doesn’t accept this app password.")
        await hands.click("Test", role: "AXButton")
        var sees = await hands.sees("Gmail doesn’t accept this app password."); expect(sees, "Test says what is wrong")
        line.problem = nil
        await hands.click("Test", role: "AXButton")
        sees = await hands.sees("1 important mail"); expect(sees, "or what it finds")
        sees = await hands.sees("Latest: Shop: Your receipt"); expect(sees, "so one can see that it is the right inbox")
        /// The bar at the bottom covers a part of the page.
        func show(_ text: String) async { if let thing = await hands.waitFor(text) { hands.scroll(to: thing.frame); await pause(250) } }
        await show("Anna Schmidt, boss@example.com")
        await hands.click("Anna Schmidt, boss@example.com")
        _ = await hands.ready(with: "")
        await hands.type("Ben Miller, , ben miller; Cleo")
        await show("After work")
        await hands.click("After work", role: "AXButton")
        turn(.work)
        await pause(200)
        await show("Test")
        await hands.click("Test", role: "AXButton")
        sees = await hands.sees("It works"); expect(sees, "during work, Test only says that much")
        expect(hands.find("Latest: Shop: Your receipt") == nil && hands.find("1 important mail") == nil, "and not what is in a private inbox")
        turn(.personal)
        await pause(200)
        expect(await hands.sees("Work is Sun to Sat, 12:00 AM to 11:59 PM. You can change that in Settings, under Calendars.") || model.workHours != nil, "(it says when that is)")
        await hands.click("Start watching", role: "AXButton")
        await eventually("it is on the list") { store.watches.first?.source == .mail(address: "anna@gmail.com", picks: MailPicks(people: ["Ben Miller", "Cleo"], profile: .personal)) }
        guard let id = store.watches.first?.id else { return finish(controller) }
        await eventually("and was looked at right away") { store.watches[0].state.value == "1 important mail" }
        expect(line.looks.last.map { $0.address == "anna@gmail.com" && $0.password == "abcdefghijklmnop" && $0.isFirst } == true, "with the password from the Keychain", "\(line.looks.count) looks")
        expect(controller.notes.isEmpty && store.alerts.isEmpty, "nothing is said about what was there before")
        await eventually("from now on he looks at the clock when one part of the day is over") { model.nextTurn < .distantFuture && controller.ringTimer.map { $0.fireDate <= model.nextTurn + 1 } == true }
        sees = await hands.sees("Important mail, after work · every 2 minutes"); expect(sees, "the list says what it does")
        model.searchText = store.watches[0].name
        model.isSearching = true
        func showsCount() -> Bool { hands.things().contains { $0.label.contains("1 important mail") || $0.value.contains("1 important mail") } }
        await eventually("search shows the inbox count in personal time", showsCount)
        turn(.work)
        await pause()
        expect(hands.find(store.watches[0].name) != nil && !showsCount(), "search hides the private count during work")
        model.isSearching = false
        turn(.personal)
        // The hours can be changed without any calendars, and the icon knows about them.
        expect(controller.iconWindow.icon.makeMenu().items.contains { $0.title == "Profile" }, "the menu of the icon has the two profiles")
        controller.showPanel(settings: true)
        await pause(300)
        sees = await hands.sees("Personal alerts wait until it’s over. Work alerts wait until it starts."); expect(sees, "the settings have the hours")
        // Private mail waits on days off, too, whether there are calendars or not.
        expect(hands.find("The earliest time for personal alerts.") != nil, "and the time on days off")
        controller.closePanel()

        // A new one
        line.arrive("Ben Miller", "Contract for signature")
        controller.engine.checkNow(id)
        await eventually("he says who wrote and what about") { controller.notes.first.map { $0.title == "Ben Miller" && $0.text == "Contract for signature" && $0.details == [Detail("In", "anna@gmail.com")] && $0.lasts == 20 } ?? false }
        expect(model.waiting == 1 && controller.bubble?.isVisible == true, "and it counts as new")
        expect(controller.notes.first?.choices.map(\.title) == ["Open", "Details"], "with a way to it", "\(controller.notes.first?.choices.map(\.title) ?? [])")
        expect(store.alerts.first?.link == "https://mail.google.com/mail/?authuser=anna%40gmail%2Ecom#all/b" && store.alerts.first?.link.flatMap(AppModel.destination).map(AppModel.invitation) == "Open in Gmail", "in the right account", store.alerts.first?.link ?? "none")
        controller.notes.forEach(controller.dismiss)
        store.markAlertsSeen()

        // At work, nothing private
        turn(.work)
        await pause(200)
        line.arrive("Mum", "Sunday?")
        line.arrive("Cleo", "Photos")
        let before = line.looks.count
        controller.engine.checkNow(id)
        controller.engine.hoursChanged()
        await pause(400)
        expect(line.looks.count == before && controller.notes.isEmpty && model.waiting == 0, "nobody even looks", "\(line.looks.count - before)")
        turn(nil)
        await pause(200)
        expect(line.looks.count == before, "the same goes for the clock")
        store.record(id, state: store.watches[0].state, draft: nil, next: .now)
        turn(.personal)
        await eventually("once it is over, all of it comes in one piece") { controller.notes.first.map { $0.title == "2 new mails" && $0.text == "Cleo: Photos\nMum: Sunday?" } ?? false }

        // Still there when work begins
        turn(.work)
        await eventually("what nobody has answered by then steps back") { controller.bubble?.isVisible == false && model.waiting == 0 }
        expect(controller.notes.count == 1, "without being forgotten")
        controller.say(SpeechNote(title: "Something about work", lasts: 6))
        await eventually("it keeps nothing else waiting") { controller.bubble?.isVisible == true && model.notesWaiting == 0 }
        controller.say(SpeechNote(title: "One more thing about work"))
        if let bubble = controller.bubble { await Hands(window: bubble).click("Clear all 2") }
        await eventually("clearing all of it doesn’t touch what nobody knows about") { controller.notes.map(\.title) == ["2 new mails"] && controller.bubble?.isVisible == false && store.alerts.contains { !$0.seen } }

        // Nor does the panel say a word about it
        model.show(.ideas)
        model.watchPage = .list
        controller.showPanel()
        expect(model.tab == .ideas && model.watchPage == .list, "a click on him doesn’t lead there")
        controller.showPanel(.watch)
        guard let page = controller.panel.map(Hands.init) else { return expect(false, "(the panel)") }
        await pause(600)    // it changes its size
        let midnight = Due(.now, hasTime: false, calendar: store.calendar).adding(days: 1, calendar: store.calendar).startOfDay(calendar: store.calendar)
        sees = await page.sees("Rests until tomorrow, \(Due.clock(midnight, calendar: store.calendar))"); expect(sees, "the watch says how long it rests")
        expect(store.watches[0].state.value == "4 important mails" && page.find("4 important mails") == nil && controller.engine.waits(store.watches[0]) != nil, "and nothing else", store.watches[0].state.value ?? "")
        let fine = store.watches[0].state
        var broken = fine
        (broken.failures, broken.problem) = (3, "Gmail doesn’t accept this app password")
        store.record(id, state: broken, draft: nil, next: .now + 3600)
        sees = await page.sees("Gmail doesn’t accept this app password"); expect(sees, "unless it needs somebody")
        expect(page.find("4 important mails") == nil && controller.engine.waits(store.watches[0]) == nil, "then it can be tried again, and still says nothing about the mail")
        store.record(id, state: fine, draft: nil, next: .now + 3600)
        model.watchPage = .alerts
        sees = await page.sees("All quiet"); expect(sees, "the list is empty")
        expect(page.find("2 new mails") == nil && page.find("Clear", role: "AXButton") == nil && model.waiting == 0, "for all one can tell")
        _ = store.happen("Build done")
        sees = await page.sees("Build done"); expect(sees, "what is about work is there")
        await eventually("and counts as read") { store.alerts.filter { !$0.seen }.map(\.title) == ["2 new mails"] }
        await page.click("Clear", role: "AXButton")
        await eventually("clearing takes only what could be seen") { store.alerts.map(\.title) == ["2 new mails", "Ben Miller"] && !store.alerts[0].seen }
        controller.closePanel()
        await pause(200)
        expect(controller.notes.count == 1 && controller.bubble?.isVisible != true, "he still keeps it to himself")
        turn(.personal)
        await eventually("and is back after it") { controller.bubble?.isVisible == true && controller.notes.first?.title == "2 new mails" && model.waiting == 1 }
        controller.notes.forEach(controller.dismiss)

        // Mail is never summed up with other things: it may have to wait, and they don't.
        store.markAlertsSeen()
        let scripts = store.addWatch(name: "Scripts", source: .hook(key: "x"), rule: .everything) ?? 0, others = (1...4).compactMap { store.record(scripts, state: WatchState(), draft: AlertDraft(title: "Thing \($0)", body: "")) }
        guard let private_ = store.record(id, state: store.watches[0].state, draft: AlertDraft(title: "Mum", body: "Call me", link: "https://mail.google.com/mail/")) else { return expect(false, "(an alert)") }
        controller.announce(others + [private_])
        expect(controller.notes.map(\.title) == ["4 things happened", "Mum"], "mail has a dialog of its own", "\(controller.notes.map(\.title))")
        controller.notes.forEach(controller.dismiss)
        var heard: [String] = []
        controller.announceToVoiceOver = { heard.append($0) }
        turn(.work)
        controller.announce([private_])
        await pause(200)
        expect(controller.bubble?.isVisible != true && controller.notes.map(\.title) == ["Mum"], "one that comes at the wrong time waits without a word")
        expect(heard.isEmpty && controller.iconWindow.icon.makeMenu().item(withTitle: "Message") == nil, "no private mail in VoiceOver or the menu during work")
        store.clearAlerts()
        controller.say(SpeechNote(title: "Something about work", lasts: 6))
        controller.notes.filter { $0.title == "Something about work" }.forEach(controller.dismiss)
        expect(controller.notes.isEmpty && controller.bubble?.isVisible != true, "what isn’t there any more is never said", "\(controller.notes.map(\.title))")

        // Somebody has macOS say everything. That would keep private things in its own list.
        let notifier = controller.notifier as! FakeNotifier
        turn(.personal)
        await pause(200)
        prefs.usesBubble = false
        guard let fresh = store.record(id, state: store.watches[0].state, draft: AlertDraft(title: "Mum", body: "Call me back")) else { return expect(false, "(another alert)") }
        controller.announce([store.happen("Build done"), fresh])
        expect(notifier.posted.map(\.title) == ["Build done"] && controller.notes.map(\.title) == ["Mum"], "private mail is only ever said by himself", "\(notifier.posted.map(\.title)), \(controller.notes.map(\.title))")
        turn(.work)
        await eventually("and steps back when work begins") { controller.bubble?.isVisible == false }
        prefs.usesBubble = true

        // Changed, and removed
        if let watch = store.watches.first { await model.edit(watch) }
        expect(model.editingWatch.map { $0.token == "abcdefghijklmnop" && $0.people == "Ben Miller, Cleo" && $0.time == .personal && !$0.takesAll && $0.missing == nil } == true, "the form knows what was chosen", "\(String(describing: model.editingWatch?.people))")
        model.editingWatch?.takesAll = true
        model.editingWatch?.time = nil
        if let draft = model.editingWatch { await model.save(draft) }
        await eventually("other wishes begin anew, and say nothing about what is there") { store.watches[0].state.value == "4 unread mails" }
        expect(store.watches[0].summary == "All new mail · every 2 minutes" && line.looks.last?.isFirst == true, "(at any time)", store.watches[0].summary)
        expect(!controller.iconWindow.icon.makeMenu().items.contains { $0.title == "Profile" }, "nobody cares about the profile any more")
        if let watch = store.watches.first { model.delete(watch) }
        expect(store.watches.map(\.id) == [scripts], "the watch is gone")
        model.say("Next")
        await eventually("when Undo goes away, so does the password") { controller.engine.secrets.headers(for: id, at: "https://imap.gmail.com") == [:] }
        await eventually("and so is what it had to say") { controller.notes.isEmpty && controller.bubble?.isVisible != true }
        finish(controller)
        try await mailWhileQuitting()
    }

    /// It has found something, waits for another inbox to answer so that all of it can be told together, and is closed.
    private static func mailWhileQuitting() async throws {
        let line = PretendMail(), secrets = MemorySecrets(), controller = try await makeController(demo: false, secrets: secrets, mail: line), store = controller.store
        (controller.prefs.usesBubble, controller.prefs.wrapsUp) = (true, false)
        controller.start()
        let ids = ["a@example.com", "b@example.com"].compactMap { address -> Int? in
            let source = WatchSource.mail(address: address, picks: MailPicks()), id = store.addWatch(name: address, source: source, rule: .everything, every: 3600, paused: true, headerVersion: 1)
            if let id { secrets.set(["app-password": "abcdefghijklmnop"], for: id, at: source.address ?? "") }
            return id
        }
        for var watch in store.watches { watch.paused = false; store.updateWatch(watch) }
        await eventually("(both have had their first look)") { store.watches.count == 2 && store.watches.allSatisfy { $0.state.seenItems != nil } }
        line.slow = "b@example.com"
        line.arrive("Ben Miller", "Contract for signature")
        ids.reversed().forEach(controller.engine.checkNow)
        await eventually("(found, but not said yet)") { store.alerts.count == 1 }
        expect(controller.notes.isEmpty, "(it waits for the other one)")
        controller.stop(); controller.iconWindow.orderOut(nil)
        expect(controller.bubble?.isVisible != true, "nothing comes up while it closes")
        let later = try await makeController(demo: false, at: store.home, secrets: secrets, mail: line)
        later.start()
        expect(later.notes.map(\.title) == ["Ben Miller"], "it is said after the next start", "\(later.notes.map(\.title))")
        finish(later)
    }
}
