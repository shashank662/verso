import AppKit
@testable import VersoCore
@testable import VersoUI

/// An inbox in memory, with somebody who writes when a test wants it.
final class PretendMail: MailLine, @unchecked Sendable {
    private let lock = NSLock()
    private var mails: [Mail] = [], trouble: MailTrouble?, all: [(address: String, password: String, picks: MailPicks, isFirst: Bool)] = []
    var problem: MailTrouble? { get { lock.withLock { trouble } } set { lock.withLock { trouble = newValue } } }
    var looks: [(address: String, password: String, picks: MailPicks, isFirst: Bool)] { lock.withLock { all } }

    func arrive(_ sender: String, _ subject: String) {
        lock.withLock { let id = "\(mails.count + 10)"; mails.insert(Mail(id: id, thread: id, sender: sender, subject: subject, date: .now), at: 0) }
    }
    func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook {
        let (mails, trouble) = lock.withLock { all.append((address, password, picks, known == nil)); return (self.mails, self.trouble) }
        if let trouble { throw trouble }
        return MailLook(ids: mails.map(\.id), mails: known.map { known in mails.filter { !known.contains($0.id) } } ?? Array(mails.prefix(1)))
    }
}

extension Drive {
    /// Important mail, at the right time of day.
    static func mail() async throws {
        let line = PretendMail(), controller = try await makeController(demo: false, mail: line), store = controller.store, model = controller.model, prefs = controller.prefs
        (prefs.usesBubble, prefs.wrapsUp) = (true, false)
        prefs.panelSizes = ["watch": CGSize(width: 440, height: 380)]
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
        model.visit = { visited.append($0.absoluteString) }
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
        expect(await hands.sees("Work is Sun to Sat, 12:00 AM to 11:59 PM. You can change that in Settings, under Calendars.") || model.workHours != nil, "(it says when that is)")
        await hands.click("Start watching", role: "AXButton")
        await eventually("it is on the list") { store.watches.first?.source == .mail(address: "anna@gmail.com", picks: MailPicks(people: ["Ben Miller", "Cleo"], profile: .personal)) }
        guard let id = store.watches.first?.id else { return finish(controller) }
        await eventually("and was looked at right away") { store.watches[0].state.value == "1 important mail" }
        expect(line.looks.last.map { $0.address == "anna@gmail.com" && $0.password == "abcdefghijklmnop" && $0.isFirst } == true, "with the password from the Keychain", "\(line.looks.count) looks")
        expect(controller.notes.isEmpty && store.alerts.isEmpty, "nothing is said about what was there before")
        sees = await hands.sees("Important mail, after work · every 2 minutes"); expect(sees, "the list says what it does")
        // The hours can be changed without any calendars, and the icon knows about them.
        expect(controller.iconWindow.icon.makeMenu().items.contains { $0.title == "Profile" }, "the menu of the icon has the two profiles")
        controller.showPanel(settings: true)
        await pause(300)
        sees = await hands.sees("Personal things wait until it’s over. Work ones wait until it starts."); expect(sees, "the settings have the hours")
        expect(hands.find("From when on personal things are said.") == nil, "and nothing about calendars that aren’t there")
        controller.closePanel()

        // A new one
        line.arrive("Ben Miller", "Contract for signature")
        controller.engine.checkNow(id, byHand: false)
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
        controller.engine.checkNow(id, byHand: false)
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
        controller.notes.filter { $0.title == "Something about work" }.forEach(controller.dismiss)
        await pause(200)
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
        turn(.work)
        controller.announce([private_])
        await pause(200)
        expect(controller.bubble?.isVisible != true && controller.notes.map(\.title) == ["Mum"], "one that comes at the wrong time waits without a word")

        // Changed, and removed
        if let watch = store.watches.first { model.edit(watch) }
        expect(model.editingWatch.map { $0.token == "abcdefghijklmnop" && $0.people == "Ben Miller, Cleo" && $0.time == .personal && !$0.takesAll && $0.missing == nil } == true, "the form knows what was chosen", "\(String(describing: model.editingWatch?.people))")
        model.editingWatch?.takesAll = true
        model.editingWatch?.time = nil
        if let draft = model.editingWatch { model.save(draft) }
        await eventually("other wishes begin anew, and say nothing about what is there") { store.watches[0].state.value == "4 unread mails" }
        expect(store.watches[0].summary == "All new mail · every 2 minutes" && line.looks.last?.isFirst == true, "(at any time)", store.watches[0].summary)
        expect(!controller.iconWindow.icon.makeMenu().items.contains { $0.title == "Profile" }, "nobody cares about the profile any more")
        if let watch = store.watches.first { model.delete(watch) }
        expect(store.watches.map(\.id) == [scripts] && controller.engine.secrets.headers(for: id, at: "https://imap.gmail.com") == [:], "without the watch, its password is gone as well")
        finish(controller)
    }
}
