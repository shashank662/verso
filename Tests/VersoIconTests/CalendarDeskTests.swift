import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

/// Two accounts, one personal and one for work, and what is in them.
private actor Source: CalendarSource {
    static let own = CalendarAccount(id: "own", title: "Google", calendars: ["a@example.com"]), job = CalendarAccount(id: "job", title: "Google", calendars: ["b@example.com"])
    private var accounts = [own, job], events: [CalendarEvent] = []
    func put(_ events: [CalendarEvent], in accounts: [CalendarAccount] = [own, job]) { (self.events, self.accounts) = (events, accounts) }
    func access() -> CalendarAccess { .full }
    func ask() {}
    func look(in windows: [DateInterval]) -> (accounts: [CalendarAccount], events: [CalendarEvent]) { (accounts, events.filter { event in windows.contains { $0.start <= event.start && event.start < $0.end } }) }
    func follow(_ changed: @escaping @MainActor @Sendable () -> Void) {}
}

/// The same numbers every time, so that a failure can be looked at again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func pick<T>(_ options: [T]) -> T { options[Int.random(in: 0..<options.count, using: &self)] }
}

/// When the clock is looked at again. Too late, and something personal stays on screen at work. Always at once, and it never stops.
@Suite("Looking at the calendars") @MainActor final class CalendarDeskTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-desk-\(UUID().uuidString)", directoryHint: .isDirectory))
    private let store: Store, prefs: Preferences, desk: CalendarDesk, source = Source()
    private var now = Date.now, shown: [[Mention]] = []

    init() throws {
        store = try Store(home: home)
        prefs = Preferences(store: store)
        desk = CalendarDesk(store: store, prefs: prefs)
        prefs.calendarChoices.accounts = ["own": .init(Source.own, .personal, saysEverything: true), "job": .init(Source.job, .work, saysEverything: true)]
        (desk.source, desk.clock) = (source, { [unowned self] in now })
    }
    isolated deinit { desk.stop(); try? FileManager.default.removeItem(at: home.root) }

    private func at(_ time: String) -> Date { Due(text: time)!.date(calendar: store.calendar) }
    private func event(_ title: String, _ when: String, in account: CalendarAccount = Source.own) -> CalendarEvent {
        let due = Due(text: when)!
        return CalendarEvent(id: "\(account.id) \(title)", title: title, start: due.hasTime ? due.date(calendar: store.calendar) : due.startOfDay(calendar: store.calendar), isAllDay: !due.hasTime, account: account.id)
    }
    /// What the controller does each time.
    private func look() { let (kept, new) = desk.update(shown); shown = kept.filter { !$0.isEmpty } + Mention.bundles(new) }
    private var words: [String] { shown.flatMap { $0 }.map(\.words) }
    /// Seconds until the next look. The desk answers with a moment of the real clock, which has gone on a little by now.
    private var wait: Double { desk.next(showing: shown.flatMap { $0 }).timeIntervalSinceNow }
    private var isNow: Bool { wait <= 0 }

    @Test func workDaysCanBeDismissed() async throws {
        now = at("2026-12-22T10:00")
        let privateDays = Array(repeating: event("Leave", "2026-12-22"), count: DayOff.limit + 1)
        await source.put(privateDays + [event("PTO", "2026-12-23", in: Source.job)])
        await desk.look()
        let off = try #require(prefs.calendarChoices.daysOff.first)
        #expect(prefs.calendarChoices.daysOff == [off] && off.title == "PTO")
        desk.claim([Source.job], .personal)
        #expect(prefs.calendarChoices.daysOff.isEmpty)
        desk.claim([Source.job], .work)
        #expect(prefs.calendarChoices.daysOff == [off])
        desk.remove(off)
        await desk.look()
        #expect(prefs.calendarChoices.daysOff.isEmpty)
        let again = Preferences(store: store)
        #expect(again.calendarChoices.dismissedDays == [off] && again.calendarChoices.daysOff.isEmpty)
        try store.db.run("CREATE TRIGGER fail BEFORE INSERT ON settings BEGIN SELECT RAISE(ABORT,'full'); END")
        #expect(!desk.add(off) && prefs.calendarChoices.daysOff.isEmpty && store.problem != nil)
    }

    @Test func evenings() throws {
        var choices = CalendarChoices()
        let day = try #require(Due(text: "2026-12-23"))
        choices.daysOff = [try #require(DayOff(day, through: day, title: "Leave", part: .second))]
        func asks(_ date: String) -> Bool {
            WrapUp.isTime(now: at(date), minutes: 19 * 60, handled: "", snoozedUntil: nil, calendar: store.calendar, choices: choices)
        }
        #expect(asks("2026-12-22T19:00") && !asks("2026-12-23T19:00") && asks("2026-12-24T19:00"))
        #expect(WrapUp.next(after: at("2026-12-22T20:00"), minutes: 19 * 60, handled: "", snoozedUntil: nil, calendar: store.calendar, choices: choices) == at("2026-12-24T19:00"))
        choices.daysOff = [try #require(DayOff(day, through: day, title: "Leave", part: .first))]
        #expect(asks("2026-12-23T19:00"))
    }

    @Test func itWaitsForExactlyWhatChanges() async {
        // Nothing at all for work, so whatever has to go leaves nothing in its place. 22 December is a Tuesday.
        await source.put([event("Om bday", "2026-12-22"), event("Physio", "2026-12-22T09:35")])
        now = at("2026-12-22T09:26")
        await desk.look()
        #expect(isNow, "there is something to say")
        look(); #expect(words == ["Physio"] && abs(wait - 4 * 60) < 5, "until work starts")
        now = at("2026-12-22T09:30"); #expect(isNow, "which is when it has to go")
        look(); #expect(words.isEmpty && abs(wait - 9.25 * 3600) < 5, "until work is over")
        now = at("2026-12-22T18:45"); #expect(isNow)
        look(); #expect(words == ["Om’s birthday"] && !isNow)
        desk.chosen = .work; #expect(isNow, "picked by hand")
        look(); #expect(words.isEmpty && !isNow)
        desk.chosen = nil; #expect(isNow)
        look(); #expect(words == ["Om’s birthday"] && !isNow)
        now = at("2026-12-22T17:00"); #expect(isNow, "the clock was set back, and it is work again")
        look(); #expect(words.isEmpty && !isNow)

        // One in place of the other
        await source.put([event("Om bday", "2026-12-22"), event("Ben bday", "2026-12-22", in: Source.job)])
        await desk.look(); look(); #expect(words == ["Ben’s birthday"] && !isNow)
        // Asked in between, by the iPhone for example, nothing changes for the dialogs.
        #expect(desk.due().map(\.words) == ["Ben’s birthday"] && !isNow)
        now = at("2026-12-22T19:00"); #expect(isNow)
        look(); #expect(words == ["Om’s birthday"] && !isNow)
        desk.settle(shown[0]); shown = []; #expect(!isNow, "closed, and nothing else to do")
        now = at("2026-12-22T17:00"); look(); #expect(words == ["Ben’s birthday"])
        now = at("2026-12-22T19:00"); look(); #expect(words.isEmpty && !isNow, "what was closed stays closed")
        desk.stop(); #expect(desk.due().isEmpty && wait > 1e9)
    }

    /// A new account may be one from before, and whoever chooses for it knows. Changing one that is known says nothing about others.
    @Test func onlyANewAccountClearsAwayWhatIsGone() async {
        func account(_ id: String, _ calendar: String = "Calendar") -> CalendarAccount { CalendarAccount(id: id, title: "Google", calendars: [calendar]) }
        let known = account("known"), new = account("new", "a@example.com")
        prefs.calendarChoices.accounts = ["known": .init(known, .work), "gone": .init(account("gone"), .personal), "off": .init(account("off"), nil), "other": .init(account("other", "b@example.com"), .personal)]
        await source.put([], in: [known, new])
        await desk.look()
        #expect(desk.newAccounts == [new] && desk.goneAccounts.map(\.id) == ["gone", "other"], "what was off isn't missed")
        desk.claim([known], .personal)
        #expect(desk.goneAccounts.map(\.id) == ["gone", "other"] && prefs.calendarChoices.accounts["known"]?.profile == .personal)
        desk.claim([new], .work)
        #expect(prefs.calendarChoices.accounts.keys.sorted() == ["known", "new", "other"], "with another address it is certainly another one")
    }

    /// Whatever happens, it is time to look exactly when the dialogs aren't what they should be, and one look puts that right.
    @Test(arguments: 1...3) func itNeverLooksForever(_ seed: UInt64) async {
        var random = Seeded(state: seed)
        for round in 0..<12 {
            let events = (0..<random.pick(Array(1...12))).map { _ in
                let day = "2026-12-\(random.pick(Array(21...27)))", time = random.pick(["", String(format: "T%02d:%02d", random.pick(Array(0...23)), random.pick(Array(0...59)))])
                return event(random.pick(["Priya bday", "Priya Sharma’s birthday", "Ben bday", "Review", "Physio", "Release day", "My birthday", "Anna & Ben anniversary"]), day + time, in: random.pick([Source.own, Source.job]))
            }
            await source.put(events)
            now = at("2026-12-21T00:00")
            await desk.look()
            for step in 0..<40 {
                switch random.pick(Array(0...6)) {
                case 0: desk.chosen = random.pick([nil, .work, .personal])
                case 1: now -= .random(in: 0...90_000, using: &random)
                case 2: if let first = shown.first { desk.settle(first); shown.removeFirst() }
                case 3: prefs.calendarChoices.from = random.pick(Array(0...1439))
                default: now += .random(in: 0...30_000, using: &random)
                }
                var isRight: Bool { Set(shown.flatMap { $0 }) == Set(desk.due()) }
                #expect(isNow != isRight, "round \(round), step \(step), \(now): \(words) and \(desk.due().map(\.words))")
                look()
                #expect(isRight && !isNow, "round \(round), step \(step), \(now): \(words) and \(desk.due().map(\.words))")
            }
            (shown, prefs.heard) = ([], [:])
        }
    }
}
