import AppKit
import EventKit
import Observation
import VersoCore

/// What Verso may see of the user's calendars.
enum CalendarAccess: Sendable {
    /// The user was never asked.
    case unasked
    case refused
    /// macOS can also let an app add events without showing it any.
    case addOnly
    /// Whoever manages this Mac doesn't allow it, and the user can't change that.
    case managed
    case full
}

/// Where accounts and their events come from. All it has to know is that: whose calendar is whose, when something may be said and
/// what has been said already is decided elsewhere, and stays as it is should there ever be another source next to this one. Its
/// accounts would only need ids that no other source uses. Tests use a stand-in, since the real one knows somebody's life.
protocol CalendarSource: Sendable {
    func access() async -> CalendarAccess
    /// Lets macOS ask the user. Only ever called because they pressed the button for it.
    func ask() async
    func look(in windows: [DateInterval]) async -> (accounts: [CalendarAccount], events: [CalendarEvent])
    /// Calls back whenever something may be different: an event, an account, or what Verso is allowed to see.
    func follow(_ changed: @escaping @MainActor @Sendable () -> Void) async
}

/// Follows the user's calendars, as far as they want that: what there is to say right now, and what has been said.
@MainActor @Observable
final class CalendarDesk {
    private(set) var access = CalendarAccess.unasked
    /// The question is on screen.
    private(set) var isAsking = false
    /// Everything that is on this Mac now, also what is switched off or new.
    private(set) var accounts: [CalendarAccount] = []

    private(set) var calendars: [EventCalendar] = []
    private(set) var revision = 0
    var lastCalendar: String? { didSet { store.set("calendar.last", lastCalendar) } }
    var events: (any EventSource)? { prefs.isOn(.calendar) ? source as? any EventSource : nil }

    /// nil in tests, so that none of them ever looks into the calendars of whoever runs it.
    @ObservationIgnored var source: (any CalendarSource)?
    /// There may be something to say, or to take back.
    @ObservationIgnored var changed: () -> Void = {}
    /// Verso may not read them any more, although somebody counts on it.
    @ObservationIgnored var lost: () -> Void = {}
    /// Tests have a time of their own.
    @ObservationIgnored var clock: () -> Date = { .now }
    /// Adding an account means dozens of changes in a row. They are looked at once.
    @ObservationIgnored var patience = Duration.seconds(2)

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private var holidays: [String: [DayOff]] = [:]
    @ObservationIgnored private var occasions: [Occasion] = []
    /// The day and the time zone they were read for. nil when they have to be read again in any case.
    @ObservationIgnored private var readFor: String?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var wait = Duration.zero
    @ObservationIgnored private var readAt = ContinuousClock.now
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var isStopped = false

    init(store: Store, prefs: Preferences) {
        (self.store, self.prefs) = (store, prefs)
        lastCalendar = store.setting("calendar.last")
    }

    // MARK: Reading

    /// Never asks for anything by itself.
    func start() {
        guard prefs.isOn(.calendar) else { return }
        isStopped = false
        isAsleep = false
        guard let source else { return }
        Task { [weak self] in
            guard self?.isStopped == false else { return }
            await source.follow { self?.lookSoon() }
            await self?.look()
        }
    }

    func stop() {
        isStopped = true
        occasions = []
        readFor = nil
        round += 1
        pause?.cancel()
        pause = nil
        if let system = source as? SystemCalendars { Task { await system.unfollow() } }
    }

    /// The lid is closed. Whatever changes now is read on waking up.
    func sleep() {
        isAsleep = true
        pause?.cancel()
        (pause, readFor) = (nil, nil)
    }

    /// The user has pressed the button.
    func connect() async {
        guard prefs.isOn(.calendar), let source, !isAsking else { return }
        isAsking = true
        await source.ask()
        isAsking = false
        await look()
    }

    /// Opening the page should neither re-read birthdays nor prompt for access.
    func checkAccess() async {
        guard prefs.isOn(.calendar), let source, !isStopped, !isAsleep else { return }
        let status = await source.access()
        if !Task.isCancelled, !isAsleep, status != access || revision == 0 { await look() }
    }

    func look() async {
        guard prefs.isOn(.calendar), let source, !isStopped else { return }
        // Somebody is there, or it wouldn't be asked to. Not every sleep that is announced happens.
        isAsleep = false
        round += 1
        let mine = round, now = clock(), calendar = store.calendar, place = place
        let access = await source.access()
        guard mine == round, !isStopped, !isAsleep else { return }
        let found = access == .full ? await source.look(in: Occasion.windows(from: now, calendar: calendar)) : ([], [])
        guard mine == round, !isStopped, !isAsleep else { return }
        let destinations = access == .full || access == .addOnly ? await events?.destinations() ?? [] : []
        let events = found.1
        let (occasions, days) = await Task.detached(priority: .utility) {
            let end = Occasion.windows(from: now, calendar: calendar).first?.end ?? now
            // Keep the limit per account. A full personal calendar must never hide a work holiday.
            var days = [String: [DayOff]]()
            for event in events where event.start < end && days[event.account, default: []].count <= DayOff.limit {
                if let day = DayOff(event: event, calendar: calendar) { days[event.account, default: []].append(day) }
            }
            return (Occasion.all(in: events, now: now, calendar: calendar), days)
        }.value
        // Something newer is on its way, or it is read again later.
        guard mine == round, !isStopped, !isAsleep else { return }
        guard place == self.place else { lookSoon(); return }
        (readFor, readAt) = (place, .now)
        holidays = days
        if calendars != destinations { calendars = destinations }
        revision += 1
        var choices = prefs.calendarChoices
        if access == .full { choices.recognise(found.0) }
        save(choices)
        let isLost = access != .full && prefs.readsCalendars && prefs.calendarChoices.accounts.values.contains { $0.profile != nil }
        prefs.readsCalendars = access == .full
        if access != self.access || found.0 != accounts || occasions != self.occasions {
            (self.access, accounts, self.occasions) = (access, found.0, occasions)
            changed()
        }
        // Once. Otherwise birthdays would simply stop, and nobody would know why.
        if isLost { lost() }
    }

    func lookSoon() {
        guard pause == nil, !isStopped, !isAsleep else { return }
        // Calendars that never come to rest, as while an account is read for the first time, are looked at less and less often.
        wait = ContinuousClock.now - readAt < patience * 2 ? min(max(wait, patience) * 2, patience * 16) : patience
        pause = Task { [weak self, wait] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.pause = nil
            await self?.look()
        }
    }

    private var place: String { "\(WrapUp.day(clock(), store.calendar)) \(store.calendar.timeZone.identifier)" }

    /// Every day has its own week ahead, and a day in a calendar starts at another moment somewhere else.
    private func keepUp() { if access == .full, readFor != place { lookSoon() } }

    // MARK: Whose is whose

    /// Those the user hasn't had a look at yet. Nothing is said about them until then.
    var newAccounts: [CalendarAccount] { accounts.filter { prefs.calendarChoices.accounts[$0.id] == nil } }

    /// Those that were in use and aren't on this Mac any more.
    var goneAccounts: [(id: String, choice: CalendarChoices.Account)] {
        guard access == .full else { return [] }
        return prefs.calendarChoices.accounts.filter { id, choice in choice.profile != nil && !accounts.contains { $0.id == id } }.map { ($0.key, $0.value) }.sorted { ($0.choice.title, $0.id) < ($1.choice.title, $1.id) }
    }

    /// Puts accounts into a profile. nil switches them off.
    func claim(_ claimed: [CalendarAccount], _ profile: Profile?) {
        var all = prefs.calendarChoices.accounts
        for account in claimed {
            // A new one may be one from before, and then that isn't missed any more.
            if all[account.id] == nil { all = all.filter { id, choice in accounts.contains { $0.id == id } || !choice.mayBe(account) } }
            all[account.id] = .init(account, profile, saysEverything: all[account.id]?.saysEverything ?? false)
        }
        var choices = prefs.calendarChoices
        choices.accounts = all
        save(choices)
    }

    func forget(_ id: String) {
        var choices = prefs.calendarChoices
        choices.accounts[id] = nil
        save(choices)
    }

    private func save(_ new: CalendarChoices) {
        var choices = new
        let today = Due(clock(), hasTime: false, calendar: store.calendar)
        choices.forgetOldDays(at: clock(), calendar: store.calendar)
        let past = choices.daysOff.filter { $0.source == .calendar && $0.last < today }
        let days = holidays.keys.sorted().filter { choices.accounts[$0]?.profile == .work }.flatMap { holidays[$0] ?? [] }
        guard days.count <= DayOff.limit, choices.replace(.calendar, with: past + days) else {
            store.problem = "There are too many days off to read. Verso can keep \(DayOff.limit)."
            return
        }
        prefs.saveCalendar(choices)
    }

    func add(_ day: DayOff) -> Bool {
        var choices = prefs.calendarChoices
        choices.forgetOldDays(at: clock(), calendar: store.calendar)
        if !choices.daysOff.contains(day) { choices.daysOff.append(day) }
        return prefs.saveCalendar(choices)
    }

    func remove(_ day: DayOff) {
        var choices = prefs.calendarChoices
        choices.daysOff.removeAll { $0 == day }
        if day.source == .calendar && !choices.dismissedDays.contains(day) { choices.dismissedDays.append(day) }
        prefs.saveCalendar(choices)
    }

    // MARK: What to say

    /// Picked by hand, for the rest of the day. nil goes by the clock.
    var chosen: Profile? {
        get { prefs.dayProfile.flatMap { $0.day == WrapUp.day(clock(), store.calendar) ? $0.profile : nil } }
        set { prefs.dayProfile = newValue.map { .init(profile: $0, day: WrapUp.day(clock(), store.calendar)) } }
    }

    private func agenda(at now: Date) -> Agenda { Agenda(occasions, prefs.calendarChoices, chosen: chosen, now: now, calendar: store.calendar) }

    /// What may be seen and heard right now, unless somebody has closed it already. Nothing else is for any dialog or the iPhone.
    func due() -> [Mention] {
        let now = clock()
        return isStopped ? [] : unheard(agenda(at: now).due(at: now))
    }
    private func unheard(_ mentions: [Mention]) -> [Mention] { mentions.filter { !$0.keys.contains { prefs.heard[$0] != nil } } }

    /// How the dialogs go on, one entry for each, and what none of them says yet. `next` only waits while they are like that.
    func update(_ dialogs: [[Mention]]) -> (kept: [[Mention]], new: [Mention]) {
        isAsleep = false
        keepUp()
        return Mention.share(due(), among: dialogs)
    }

    /// Somebody has closed the dialog about these. That settles it, whatever happens to Verso, the Mac or its clock.
    func settle(_ mentions: [Mention]) {
        guard !mentions.isEmpty else { return }
        let today = WrapUp.day(clock(), store.calendar), old = WrapUp.day(clock().addingTimeInterval(-30 * 86400), store.calendar)
        prefs.heard = prefs.heard.filter { $0.value >= old }.merging(mentions.flatMap(\.keys).map { ($0, today) }) { $1 }
    }

    /// When to look at the clock again, if `shown` is what all the dialogs say right now.
    func next(showing shown: [Mention]) -> Date {
        guard !isStopped, access == .full else { return .distantFuture }
        keepUp()
        // One moment for all of it, or what changes in between would be missed.
        let now = clock(), agenda = agenda(at: now)
        // At once if they aren't what they should be, for example because the clock was changed. `update` makes them exactly that, so
        // this can't go on and on.
        guard Set(shown) == Set(unheard(agenda.due(at: now))) else { return .now }
        return .now.addingTimeInterval(agenda.next(after: now).timeIntervalSince(now))
    }

    func note(about mentions: [Mention]) -> SpeechNote {
        let said = Mention.text(for: mentions, calendar: store.calendar)
        return SpeechNote(title: said.title, text: said.text, details: said.lines, mentions: mentions)
    }

    /// Which profile it is, for the menu of the icon. Without calendars, and without anything else that `cares`, there is nothing to
    /// choose from.
    func menuItem(cares: Bool) -> NSMenuItem? {
        guard cares || prefs.isOn(.calendar) && access == .full && !accounts.isEmpty else { return nil }
        let item = NSMenuItem(title: "Profile", action: nil, keyEquivalent: ""), choices = NSMenu()
        for (title, profile) in [("By the clock", nil), ("Work", .work), ("Personal", .personal)] as [(String, Profile?)] {
            let choice = MenuAction.item(title, keys: nil) { [weak self] in self?.chosen = profile }
            choice.state = chosen == profile ? .on : .off
            choices.addItem(choice)
        }
        item.submenu = choices
        return item
    }
}

// MARK: macOS

/// The calendars that macOS knows, with every account the user has added in System Settings. So there is nothing to sign in to here,
/// and nothing to look after.
actor SystemCalendars: CalendarSource {
    /// EventKit keeps whoever asks it waiting, so it gets a queue of its own.
    private let queue = DispatchSerialQueue(label: "local.verso.calendars", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    /// Only there once it is needed. It is made for one time zone, which is where its days start, and for what is allowed at that
    /// time: one from before may stay empty.
    private var opened: (store: EKEventStore, zone: TimeZone, status: EKAuthorizationStatus)?
    private var token: (any NSObjectProtocol)?

    isolated deinit { if let token { NotificationCenter.default.removeObserver(token) } }

    func open(_ status: EKAuthorizationStatus) -> EKEventStore {
        if let opened, opened.zone == .current, opened.status == status { return opened.store }
        let store = EKEventStore()
        opened = (store, .current, status)
        return store
    }

    func access() -> CalendarAccess {
        let status = EKEventStore.authorizationStatus(for: .event)
        // macOS only tells somebody with a store when that changes. Before anybody was asked there is nothing to wait for.
        if status != .notDetermined { _ = open(status) }
        return switch status {
        case .notDetermined: .unasked
        case .fullAccess: .full
        case .writeOnly: .addOnly
        case .restricted: .managed
        default: .refused
        }
    }

    func ask() async {
        let store = EKEventStore()
        await withCheckedContinuation { answer in store.requestFullAccessToEvents { _, _ in answer.resume() } }
        // It has to be there for as long as the question is on screen.
        withExtendedLifetime(store) {}
    }

    func unfollow() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        opened = nil
    }

    func follow(_ changed: @escaping @MainActor @Sendable () -> Void) {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in MainActor.assumeIsolated { changed() } }
    }

    func look(in windows: [DateInterval]) -> (accounts: [CalendarAccount], events: [CalendarEvent]) {
        let store = open(.fullAccess)
        let accounts = Dictionary(grouping: store.calendars(for: .event)) { $0.source?.sourceIdentifier ?? "" }.compactMap { id, calendars -> (rank: Int, account: CalendarAccount)? in
            guard !id.isEmpty, let source = calendars.first?.source else { return nil }
            // macOS has no telling name for where these two come from. The ones somebody has signed in to come first.
            let kinds = Set(calendars.map(\.type)), isContacts = kinds == [.birthday], isFeeds = kinds == [.subscription]
            let title = isContacts ? "Contacts" : isFeeds ? "Subscriptions" : source.title.isEmpty ? "An account without a name" : source.title
            return (isFeeds ? 3 : isContacts ? 2 : source.sourceType == .local ? 1 : 0, CalendarAccount(id: id, title: title, calendars: calendars.map(\.title).sorted()))
        }
        let events = windows.flatMap { store.events(matching: store.predicateForEvents(withStart: $0.start, end: $0.end, calendars: nil)) }.compactMap(Self.event)
        return (accounts.sorted { ($0.rank, $0.account.title, $0.account.id) < ($1.rank, $1.account.title, $1.account.id) }.map(\.account), events)
    }

    /// Hints, search and the page all skip cancelled and declined invitations.
    static func includes(_ event: EKEvent) -> Bool {
        guard event.status != .canceled else { return false }
        return !event.hasAttendees || event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
    }

    private static func event(_ event: EKEvent) -> CalendarEvent? {
        guard includes(event), let start = event.startDate, let calendar = event.calendar, let account = calendar.source?.sourceIdentifier else { return nil }
        return CalendarEvent(id: event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? "", title: event.title ?? "", start: start, end: event.endDate, isAllDay: event.isAllDay,
                             isYearly: event.hasRecurrenceRules && event.recurrenceRules?.contains { $0.frequency == .yearly && $0.interval == 1 } == true,
                             account: account, calendar: calendar.title, isFromBirthdays: calendar.type == .birthday)
    }
}
