import AppKit
@testable import VersoCore
@testable import VersoUI

/// Stands in for the calendars of a Mac: its accounts, what is in them, and whether Verso may see any of it.
@MainActor
final class PretendCalendars: CalendarSource {
    var allowed = CalendarAccess.unasked
    /// What somebody presses when macOS asks, and whether they are still thinking about it.
    var answer = CalendarAccess.full, isThinking = false
    private(set) var asked = 0, looks = 0
    var accounts: [CalendarAccount] = []
    var events: [CalendarEvent] = []
    private var changed: () -> Void = {}

    func access() async -> CalendarAccess { allowed }
    func ask() async {
        asked += 1
        while isThinking { try? await Task.sleep(for: .milliseconds(20)) }
        allowed = answer
    }
    func look(in windows: [DateInterval]) async -> (accounts: [CalendarAccount], events: [CalendarEvent]) {
        looks += 1
        return (accounts, events.filter { event in accounts.contains { $0.id == event.account } && windows.contains { $0.start <= event.start && event.start < $0.end } })
    }
    func follow(_ changed: @escaping @MainActor @Sendable () -> Void) async { self.changed = changed }

    /// macOS says that something is different, but not what.
    func change(_ what: () -> Void) { what(); changed() }

    static let google = CalendarAccount(id: "g1", title: "Google", calendars: ["Family", "sam@example.com"]), office = CalendarAccount(id: "g2", title: "Google", calendars: ["Holidays in India", "sam@office.example"])
    static let contacts = CalendarAccount(id: "b", title: "Contacts", calendars: ["Birthdays"])

    /// “2026-12-22” is a whole day, and “2026-12-22T15:00” starts at a time.
    static func event(_ title: String, _ when: String, in account: CalendarAccount = google, id: String? = nil, calendar: Calendar) -> CalendarEvent {
        let due = Due(text: when)!
        return CalendarEvent(id: id ?? "\(account.id) \(title)", title: title, start: due.hasTime ? due.date(calendar: calendar) : due.startOfDay(calendar: calendar), isAllDay: !due.hasTime, account: account.id, calendar: account.calendars.last ?? "")
    }
}

extension Drive {
    /// Somebody connects their calendars, sorts them into work and personal, and lives with that for a few days.
    static func calendars() async throws {
        let mac = PretendCalendars(), google = PretendCalendars.google, office = PretendCalendars.office
        /// A clock that can be set, and runs on from there.
        var ahead = 0.0
        func open(at home: Home? = nil) async throws -> Controller {
            let controller = try await makeController(demo: false, at: home), desk = controller.model.calendars
            controller.prefs.wrapsUp = false
            expect(desk.source == nil, "a test never sees the calendars of whoever runs it")
            (desk.source, desk.clock, desk.patience) = (mac, { .now.addingTimeInterval(ahead) }, .milliseconds(60))
            controller.start()
            await pause(150)
            return controller
        }
        var controller = try await open()
        let home = controller.store.home, calendar = controller.store.calendar
        var model: AppModel { controller.model }
        var desk: CalendarDesk { controller.model.calendars }
        var titles: [String] { controller.notes.filter { !$0.mentions.isEmpty }.map(\.title) }
        func set(_ time: String, _ seconds: Double = 0) { ahead = Due(text: time)!.date(calendar: calendar).addingTimeInterval(seconds).timeIntervalSinceNow }
        /// Later, with the lid open: whatever the clock leads to has happened.
        func go(_ time: String) async { set(time); controller.lookAtClock(); await pause(180) }
        func event(_ title: String, _ when: String, in account: CalendarAccount = PretendCalendars.google, id: String? = nil) -> CalendarEvent { PretendCalendars.event(title, when, in: account, id: id, calendar: calendar) }
        func change(_ what: () -> Void) async { mac.change(what); await pause(220) }
        func answerAll() { controller.notes.forEach(controller.dismiss) }
        func profiles() -> [NSMenuItem] { controller.iconWindow.icon.makeMenu().items.first { $0.title == "Profile" }?.submenu?.items ?? [] }
        func pick(_ title: String) async { if let item = profiles().first(where: { $0.title == title }) { _ = item.target?.perform(item.action, with: item) }; await pause(100) }

        // Not connected. 21 December 2026 is a Monday.
        set("2026-12-21T19:00")
        mac.accounts = [google]
        mac.events = [event("Priya's birthday", "2026-12-21")]
        controller.showPanel(.ideas)
        model.showsSettings = true
        await pause(300)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel)
        expect(await hands.sees("Connect calendars"), "the settings offer to connect them")
        expect(mac.asked == 0 && mac.looks == 0 && titles.isEmpty && profiles().isEmpty, "and until then nobody is asked, and nothing is read or said")

        // Macs that say no, each in its own way
        for (answer, sentence) in [(CalendarAccess.refused, "Verso isn’t allowed to see your calendars. Switch it on"), (.addOnly, "Verso may only add events, not read them. Choose Full Access"), (.managed, "This Mac keeps its calendars from apps. Whoever manages it")] {
            (mac.allowed, mac.answer) = (.unasked, answer)
            await desk.look()
            await hands.click("Connect calendars")
            expect(await hands.sees(sentence), "\(answer) is explained, with what to do")
            let offersSettings = hands.find("Open System Settings", role: "AXButton") != nil
            expect(offersSettings == (answer != .managed) && mac.looks == 0 && desk.accounts.isEmpty && profiles().isEmpty, "\(answer): the way to the right page, if there is one, and nothing is read")
        }
        expect(mac.asked == 3, "macOS asked when the button was pressed, and only then", "\(mac.asked)")
        controller.closePanel()
        (mac.allowed, mac.answer) = (.addOnly, .full)
        await pause(80)
        controller.showPanel()
        await eventually("whoever comes back from System Settings sees what has changed there") { desk.access == .addOnly }

        // The question is on screen
        (mac.allowed, mac.answer, mac.isThinking) = (.unasked, .full, true)
        await desk.look()
        await hands.click("Connect calendars")
        expect(await hands.sees("Waiting for you…"), "it waits for the answer")
        expect(model.isChoosing && panel.isVisible, "and the settings stay open while somebody clicks on macOS’s question")
        mac.isThinking = false
        await eventually("allowed, the account shows up") { desk.accounts == [google] }
        expect(!model.isChoosing, "(clicks count again)")
        expect(await hands.sees("Personal or work? Until you choose"), "and it is asked whose it is")
        expect(await hands.sees("Add a Google account…"), "with the way to another one")

        // New accounts are offered, and kept quiet about
        await pause(200)
        controller.lookAtClock()
        expect(titles.isEmpty && desk.newAccounts == [google], "nothing is said about an account nobody has put anywhere, although Priya’s birthday is today")
        await hands.click("Personal, Google, Family")
        await eventually("claimed, it is") { titles == ["Priya’s birthday is today"] }
        expect(controller.prefs.calendarChoices.accounts["g1"] == .init(google, .personal) && desk.newAccounts.isEmpty, "by default only birthdays and anniversaries")
        expect((controller.notifier as! FakeNotifier).posted.isEmpty && controller.bubble?.isVisible == true && controller.notes[0].lasts == nil && controller.notes[0].choices.isEmpty, "Verso says it himself, and waits until it is closed")

        // Another one is added in System Settings. Nobody starts anything again.
        let looks = mac.looks
        mac.change { mac.accounts = [google, office] }
        for i in 1...20 { mac.change { mac.events.append(event("Meeting \(i)", "2026-12-22T1\(i % 10):00", in: office)) }; await pause(2) }
        await eventually("an account that was just added shows up by itself") { desk.accounts == [google, office] && desk.newAccounts == [office] }
        await pause(200)
        expect(mac.looks - looks <= 2, "many changes in a row are read together", "\(mac.looks - looks)")
        mac.change { mac.events.append(event("Ben's birthday", "2026-12-21", in: office)) }
        await pause(220)
        await pick("Work")
        expect(titles == ["Priya’s birthday is today"], "nothing is said about it either until it has a profile", "\(titles)")
        await pick("By the clock")
        await hands.click("Work, Google, Holidays in India")
        await eventually("which is one click") { desk.newAccounts.isEmpty && controller.prefs.calendarChoices.accounts["g2"]?.profile == .work }
        controller.lookAtClock()
        expect(titles.count == 1, "work is over by now, so Ben has to wait")
        controller.closePanel()
        answerAll()
        await pause(100)

        // A Tuesday. Nothing personal before work is over, and then at once and by itself.
        mac.events = [event("Priya's birthday", "2026-12-21"), event("Clara bday", "2026-12-22"), event("Ben's birthday", "2026-12-22", in: office)]
        mac.change {}
        await go("2026-12-22T08:00"); expect(titles.isEmpty, "quiet before work", "\(titles)")
        await go("2026-12-22T09:30"); expect(titles == ["Ben’s birthday is today"], "work starts with what is about work", "\(titles)")
        answerAll()
        for time in ["11:00", "15:30", "18:40"] { await go("2026-12-22T\(time)"); expect(titles.isEmpty, "and stays quiet about anything personal at \(time)", "\(titles)") }
        set("2026-12-22T18:45", -0.7)
        controller.planReminders()
        expect(titles.isEmpty, "until the last second")
        await eventually("work is over, and it is said without anybody doing anything", seconds: 3) { titles == ["Clara’s birthday is today"] }
        await eventually("(and seen)") { controller.bubble?.isVisible == true }
        if let bubble = controller.bubble {
            await Hands(window: bubble).click("Dismiss")
            await eventually("closing it is all there is to do") { controller.notes.isEmpty }
        }
        controller.lookAtClock()
        expect(titles.isEmpty, "it is not said again")
        for time in ["2026-12-22T12:00", "2026-12-22T19:00", "2026-12-21T19:00", "2026-12-22T20:00"] { await go(time) }
        expect(titles == [], "nor when the clock is set back and forth", "\(titles)")

        // Starting again
        controller.stop(); controller.iconWindow.orderOut(nil)
        controller = try await open(at: home)
        controller.lookAtClock()
        await pause(200)
        expect(desk.accounts.count == 2 && titles.isEmpty, "a restart says nothing twice", "\(titles)")
        await change { mac.events.append(event("Anna & Ben's anniversary", "2026-12-23")) }
        expect(titles == ["Tomorrow: Anna and Ben’s anniversary"], "an anniversary is announced the evening before", "\(titles)")
        controller.engine.stop(); desk.stop(); controller.bubble?.orderOut(nil); controller.iconWindow.orderOut(nil)    // as if it had crashed
        controller = try await open(at: home)
        await eventually("what nobody has answered is still there after a crash") { titles == ["Tomorrow: Anna and Ben’s anniversary"] }
        controller.lookAtClock()
        expect(titles.count == 1, "once")
        await go("2026-12-23T00:00")
        expect(titles.isEmpty, "and gone when that is not true any more", "\(titles)")

        // The weekend. 26 December is a Saturday.
        mac.events = [event("Leela's birthday", "2026-12-26"), event("Leela’s 30th Birthday", "2026-12-26", in: office), event("Zoe bday", "2026-12-27"), event("Team offsite", "2026-12-26", in: office)]
        await go("2026-12-26T09:59"); expect(titles.isEmpty, "on a Saturday it lets everybody sleep", "\(titles)")
        await go("2026-12-26T10:00")
        expect(titles == ["2 things to remember"] || titles == ["2 birthdays"], "from ten on it says all there is in one go", "\(titles)")
        expect(controller.notes.first?.details == [Detail("Today", "Leela’s 30th birthday"), Detail("Tomorrow", "Zoe’s birthday")], "a line each, and somebody in two accounts only once", "\(controller.notes.first?.details ?? [])")
        await pause(100)
        if let bubble = controller.bubble { expect(await Hands(window: bubble).sees("Tomorrow  Zoe’s birthday"), "as it stands in the dialog") }

        // Something is deleted while it is being said
        let id = controller.notes.first?.id
        await change { mac.events.removeAll { $0.title == "Zoe bday" } }
        expect(titles == ["Leela’s 30th birthday is today"] && controller.notes.first?.id == id && controller.notes.first?.isSaid == true, "what is deleted meanwhile leaves the dialog, without all of it being said again", "\(titles)")
        await change { mac.events = [event("Ravi bday", "2026-12-26")] }
        expect(titles == ["Ravi’s birthday is today"], "and the dialog goes with the last of it", "\(titles)")
        await change { mac.events = [] }
        expect(titles.isEmpty && controller.bubble?.isVisible != true, "until nothing is left to say")
        await change { mac.events = [event("Nobody's birthday", "2026-12-29")] }
        await change { mac.events = [] }
        await go("2026-12-29T19:00"); expect(titles.isEmpty, "an event that was deleted before its day is never mentioned")

        // By hand
        mac.events = [event("Priya's birthday", "2026-12-30"), event("Ben's birthday", "2026-12-30", in: office)]
        await go("2026-12-30T11:00")
        expect(titles == ["Ben’s birthday is today"], "(a Wednesday at eleven)", "\(titles)")
        answerAll()
        expect(profiles().map(\.title) == ["By the clock", "Work", "Personal"] && profiles().map(\.state) == [.on, .off, .off], "the icon’s menu shows the profile")
        await pick("Personal")
        expect(titles == ["Priya’s birthday is today"] && profiles().map(\.state) == [.off, .off, .on], "Personal says it at once, whatever the time", "\(titles)")
        answerAll()
        await pick("Work")
        await change { mac.events.append(event("Zoe bday", "2026-12-30")) }
        await go("2026-12-30T20:00")
        expect(titles.isEmpty, "with Work, personal things stay quiet even in the evening", "\(titles)")
        await pick("By the clock")
        expect(titles == ["Zoe’s birthday is today"], "until it goes by the clock again", "\(titles)")
        answerAll()
        await pick("Work")
        await go("2026-12-31T20:00")
        expect(desk.chosen == nil && profiles().first?.state == .on, "or until the day is over")

        // Asleep
        await change { mac.events = [event("Om bday", "2027-01-04"), event("Pia bday", "2027-01-05"), event("Raj bday", "2027-01-06")] }
        await go("2027-01-04T17:00")
        controller.sleep()
        let asleep = mac.looks
        mac.change { mac.events.append(event("Ira bday", "2027-01-04")) }
        set("2027-01-04T21:00")
        await pause(250)
        expect(mac.looks == asleep && titles.isEmpty, "nothing is read while the lid is closed")
        controller.lookAtClock()    // what waking up does
        await eventually("opened again in the evening, it has caught up") { Set(controller.notes.flatMap(\.mentions).map(\.words)) == ["Om’s birthday", "Pia’s birthday", "Ira’s birthday"] }
        controller.sleep()
        await go("2027-01-06T08:00")
        expect(titles.isEmpty, "what was on a day that was slept through is not brought up afterwards", "\(titles)")
        await go("2027-01-06T19:00"); expect(titles == ["Raj’s birthday is today"], "(and on it goes)", "\(titles)")
        answerAll()

        // Everything, and not only birthdays. 7 January is a Thursday.
        controller.prefs.calendarChoices.accounts["g2"]?.saysEverything = true
        mac.events = [event("Design review", "2027-01-07T15:00", in: office), event("Release day", "2027-01-07", in: office), event("Dentist", "2027-01-07T14:00"), event("Dinner", "2027-01-07T20:00")]
        await go("2027-01-07T09:30"); expect(titles == ["Today: Release day"], "a day has its own event", "\(titles)")
        await go("2027-01-07T14:49"); expect(titles.count == 1, "nobody asked for everything personal", "\(titles)")
        await go("2027-01-07T14:50")
        expect(titles == ["Design review", "Today: Release day"] && controller.notes[0].text.hasPrefix("Starts at 3:00"), "ten minutes before a meeting it is said, in front of what can wait", "\(titles)")
        await change { mac.events[0] = event("Design review", "2027-01-07T16:00", in: office) }
        expect(titles == ["Today: Release day"], "moved, it isn’t about to start any more", "\(titles)")
        await go("2027-01-07T15:50"); expect(titles.first == "Design review", "and is said again for its new time")
        set("2027-01-07T16:05", -0.6)
        controller.planReminders()
        await eventually("once it has begun it leaves by itself", seconds: 3) { titles == ["Today: Release day"] }
        answerAll()

        // A full disk forgets nothing before the next start
        await change { mac.events = [event("Tara bday", "2027-01-07")] }
        await go("2027-01-07T19:00")
        try controller.store.db.run("PRAGMA query_only = 1")
        answerAll()
        controller.lookAtClock()
        expect(titles.isEmpty && controller.store.problem != nil, "what could not be saved is still not said twice", "\(titles)")
        try controller.store.db.run("PRAGMA query_only = 0")
        controller.store.problem = nil

        // An account goes, and then all of them
        await change { mac.events = [event("Uma bday", "2027-01-08")] }
        expect(titles == ["Tomorrow: Uma’s birthday"], "(something is being said)", "\(titles)")
        controller.showPanel(.ideas)
        model.showsSettings = true
        await pause(300)
        guard let again = controller.panel.map(Hands.init) else { return expect(false, "the panel opens again") }
        await change { mac.accounts = [office]; mac.events = [] }
        expect(titles.isEmpty, "without its account there is nothing to say")
        expect(await again.sees("“Google” is no longer on this Mac. Add it again, or forget it."), "an account that is gone is explained")
        await again.click("Forget Google", role: "AXButton")
        await eventually("and can be forgotten") { controller.prefs.calendarChoices.accounts.keys.sorted() == ["g2"] && desk.goneAccounts.isEmpty }
        await change { mac.accounts = [] }
        expect(await again.sees("There are no calendars on this Mac yet. Add an account, and they show up here by themselves."), "without any, it says how to get one")
        expect(profiles().isEmpty, "and there is no profile to choose")
        await change { mac.accounts = [CalendarAccount(id: "g3", title: office.title, calendars: office.calendars)] }
        expect(desk.newAccounts.isEmpty && controller.prefs.calendarChoices.accounts["g3"]?.profile == .work && controller.prefs.calendarChoices.accounts["g3"]?.saysEverything == true && controller.prefs.calendarChoices.accounts.count == 1, "signed in to again, it is known although macOS gives it another id")
        await change { mac.accounts = [CalendarAccount(id: "g4", title: "Google", calendars: ["kim@example.com"]), google, PretendCalendars.contacts] }
        expect(desk.newAccounts.count == 3 && desk.goneAccounts.map(\.id) == ["g3"], "and somebody else’s is new, whatever it is called")
        await again.click("All personal")
        await eventually("several new ones can all be taken as they are offered") { desk.newAccounts.isEmpty && desk.goneAccounts.isEmpty && controller.prefs.calendarChoices.accounts.values.allSatisfy { $0.profile == .personal } }

        // Hours that can be changed
        await again.click("Saturday")
        await again.click("Also a week before")
        await eventually("days and how early can be chosen") { controller.prefs.calendarChoices.workdays == [2, 3, 4, 5, 6, 7] && controller.prefs.calendarChoices.ahead == 7 }
        controller.prefs.calendarChoices.workdays = []
        expect(await again.sees("Without any time for it, nothing is said from work calendars."), "without work there is nothing to wait for")
        controller.prefs.calendarChoices.workdays = [2, 3, 4, 5, 6, 7]
        controller.prefs.calendarChoices.until = 16 * 60
        await change { mac.events = [event("Vik bday", "2027-01-16")] }
        await go("2027-01-09T15:59"); expect(titles.isEmpty, "now Saturday is a day with work")
        await go("2027-01-09T16:00"); expect(titles == ["In a week: Vik’s birthday"] && controller.notes[0].text.contains("16"), "which ends earlier", "\(titles)")
        expect(Preferences(store: controller.store).calendarChoices == controller.prefs.calendarChoices && Preferences(store: controller.store).calendarChoices.until == 960, "all of it is remembered")

        // Not allowed any more
        await change { mac.allowed = .refused }
        expect(titles.isEmpty && desk.accounts.isEmpty && profiles().isEmpty, "when the permission is taken back, nothing is left to be seen", "\(titles)")
        expect(await again.sees("Verso isn’t allowed to see your calendars."), "the settings say so")
        var complaints: Int { controller.notes.count { $0.title == "I can’t see your calendars any more" } }
        expect(complaints == 1, "and so does Verso, or birthdays would simply stop")
        answerAll()
        await change { mac.allowed = .addOnly }
        await desk.look()
        expect(complaints == 0, "once")
        await change { mac.allowed = .full }
        expect(desk.accounts.count == 3 && desk.newAccounts.isEmpty && titles == ["In a week: Vik’s birthday"], "given again, everything is as it was", "\(titles)")
        expect(mac.asked == 4, "and in all this time macOS only asked when the button was pressed", "\(mac.asked)")

        // Calendars that never come to rest. At the usual pace it would be 25 times.
        let busy = mac.looks, end = Date.now.addingTimeInterval(1.5)
        while .now < end { mac.change {}; await pause(8) }
        expect(mac.looks - busy <= 12, "are read less and less often", "\(mac.looks - busy) times")
        finish(controller)
        mac.change { mac.events = [] }
        let last = mac.looks
        await pause(200)
        expect(mac.looks == last, "nothing goes on after it has ended")
    }
}
