import AppKit
import EventKit
import VersoCore

extension SystemCalendars: EventSource {
    private static func writable(_ calendar: EKCalendar) -> Bool {
        calendar.allowsContentModifications && !calendar.isSubscribed && calendar.type != .birthday && calendar.type != .subscription
    }

    func destinations() -> [EventCalendar] {
        switch access() {
        case .addOnly:
            // With write-only access macOS supplies a virtual default, and no list to choose from.
            guard open(.writeOnly).defaultCalendarForNewEvents != nil else { return [] }
            return [EventCalendar(id: EventCalendar.system, account: "", title: "Default", preferred: true)]
        case .full:
            let store = open(.fullAccess), preferred = store.defaultCalendarForNewEvents?.calendarIdentifier
            return store.calendars(for: .event).prefix(1000).compactMap { calendar in
                guard let account = calendar.source?.sourceIdentifier, !account.isEmpty, !calendar.calendarIdentifier.isEmpty else { return nil }
                var item = EventCalendar(id: calendar.calendarIdentifier, account: account, title: calendar.title.cut(to: 120),
                                         writable: Self.writable(calendar), preferred: calendar.calendarIdentifier == preferred)
                if let color = calendar.color?.usingColorSpace(.sRGB) {
                    (item.red, item.green, item.blue) = (color.redComponent, color.greenComponent, color.blueComponent)
                }
                return item
            }
        default: return []
        }
    }

    func page(_ range: DateInterval, matching text: String, accounts: Set<String>) -> EventPage {
        guard !accounts.isEmpty, access() == .full else { return EventPage() }
        let store = open(.fullAccess)
        let calendars = store.calendars(for: .event).prefix(1000).filter { accounts.contains($0.source?.sourceIdentifier ?? "") }
        guard !calendars.isEmpty else { return EventPage() }
        let now = Date.now, searching = !text.isEmpty
        var page = EventPage(), seen = Set<Occurrence.ID>(), remaining = 16_000_000, scanned = 0
        for window in EventPage.windows(range, searching: searching, now: now) {
            let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: calendars)
            store.enumerateEvents(matching: predicate) { event, stop in
                scanned += 1
                if Task.isCancelled || scanned > 100_000 { page.incomplete = true; stop.pointee = true; return }
                guard let entry = Self.value(event), seen.insert(entry.id).inserted else { return }
                let fields = entry.fields
                guard text.isEmpty || fields.title.localizedCaseInsensitiveContains(text) || fields.place.localizedCaseInsensitiveContains(text) else { return }
                remaining -= fields.title.utf8.count + fields.place.utf8.count + fields.link.utf8.count + fields.notes.utf8.count
                guard remaining >= 0, page.events.count < EventPage.limit else { page.incomplete = true; stop.pointee = true; return }
                page.events.append(entry)
            }
            if page.incomplete { break }
        }
        page.order(searching: searching, now: now)
        return page
    }

    private static func value(_ event: EKEvent) -> Occurrence? {
        guard let calendar = event.calendar, let account = calendar.source?.sourceIdentifier, !account.isEmpty,
              let start = event.startDate, let end = event.endDate, !event.calendarItemIdentifier.isEmpty, includes(event) else { return nil }
        let cal = Calendar.current.gregorian
        var shortened = false
        func bounded(_ value: String?) -> String {
            let text = value ?? ""
            if Store.fits(text) { return text }
            shortened = true
            return text.rowPreview
        }
        // Some accounts return the last second, some the midnight just beyond it.
        let last = event.isAllDay ? cal.startOfDay(for: max(start, end - 1)) : end
        let fields = EventFields(calendar: calendar.calendarIdentifier, title: bounded(event.title), start: start, end: last, allDay: event.isAllDay,
                                 place: bounded(event.location), link: bounded(event.url?.absoluteString), notes: bounded(event.notes),
                                 repeats: rhythm(event.recurrenceRules, at: start, in: Self.calendar(event.timeZone)), alert: alarm(event.alarms))
        let from = event.organizer.flatMap { $0.isCurrentUser ? nil : ($0.name ?? "Organizer").cut(to: 150) }
        let unknown = event.hasAttendees && event.organizer == nil
        return Occurrence(id: .init(item: event.calendarItemIdentifier, start: start), account: account, fields: fields,
                          zone: event.timeZone, invitation: from, guests: event.hasAttendees && from == nil,
                          readOnly: !writable(calendar) || unknown, shortened: shortened, detached: event.isDetached)
    }

    /// The first event with this identifier can be years away. Never fall back to it.
    private func checked(_ old: Occurrence, in store: EKEventStore) throws(EventProblem) -> EKEvent {
        guard !old.id.item.isEmpty, !old.fields.calendar.isEmpty,
              let day = Calendar.current.gregorian.dateInterval(of: .day, for: old.id.start),
              let calendar = store.calendar(withIdentifier: old.fields.calendar), Self.writable(calendar) else { throw .changed(nil) }
        let predicate = store.predicateForEvents(withStart: day.start, end: day.end, calendars: [calendar])
        var found: EKEvent?, count = 0
        store.enumerateEvents(matching: predicate) { event, stop in
            count += 1
            if count > EventPage.limit { stop.pointee = true; return }
            if event.calendarItemIdentifier == old.id.item, event.startDate == old.id.start {
                found = event
                stop.pointee = true
            }
        }
        guard let event = found, event.refresh(), let current = Self.value(event) else {
            // A single event may have been moved to another day. For comparison only, never for writing.
            if !old.series, let moved = store.calendarItem(withIdentifier: old.id.item) as? EKEvent, !moved.hasRecurrenceRules {
                throw .changed(Self.value(moved))
            }
            throw .changed(nil)
        }
        // Sync can change lastModifiedDate after our own save. Compare the actual contents.
        try old.check(current)
        return event
    }

    func remove(_ original: Occurrence, span: EventSpan) throws(EventProblem) {
        guard access() == .full else { throw .refused }
        let store = open(.fullAccess), event = try checked(original, in: store)
        do { try store.remove(event, span: span == .one ? .thisEvent : .futureEvents) }
        catch { store.reset(); throw access() == .full ? .rejected : .refused }
    }

    func add(_ fields: EventFields) throws(EventProblem) {
        let permission = access()
        guard permission == .full || permission == .addOnly else { throw .refused }
        let store = open(permission == .full ? .fullAccess : .writeOnly)
        let event = EKEvent(eventStore: store)
        try save(fields, replacing: nil, event: event, store: store, span: .one, onlyDefault: permission == .addOnly)
    }

    func change(_ original: Occurrence, to fields: EventFields, span: EventSpan) throws(EventProblem) -> Occurrence {
        guard access() == .full else { throw .refused }
        let store = open(.fullAccess), event = try checked(original, in: store)
        try save(fields, replacing: original, event: event, store: store, span: span, onlyDefault: false)
        guard let value = Self.value(event) else { throw .changed(nil) }
        return value
    }

    private func save(_ fields: EventFields, replacing original: Occurrence?, event: EKEvent, store: EKEventStore, span: EventSpan, onlyDefault: Bool) throws(EventProblem) {
        guard !fields.calendar.isEmpty, !onlyDefault || fields.calendar == EventCalendar.system,
              let target = onlyDefault ? store.defaultCalendarForNewEvents : store.calendar(withIdentifier: fields.calendar),
              onlyDefault || Self.writable(target) else { throw .missingCalendar }
        let old = original?.fields, changes = EventChanges(fields, replacing: old)
        guard fields.until(.current.gregorian) > fields.start, fields.link.isEmpty || !changes.link || fields.webLink != nil,
              span == .following || original?.requiresFollowing(fields) != true else { throw .rejected }
        let zone = event.timeZone
        let rules = try Self.replacement(event.recurrenceRules, from: old, to: fields, span: span, in: Self.calendar(zone))
        if changes.calendar { event.calendar = target }
        if changes.title { event.title = fields.title }
        if changes.place { event.location = fields.place.isEmpty ? nil : fields.place }
        if changes.link { event.url = fields.webLink }
        if changes.notes { event.notes = fields.notes.isEmpty ? nil : fields.notes }
        if changes.dates {
            event.isAllDay = fields.allDay
            event.timeZone = fields.allDay ? nil : old == nil || old?.allDay == true ? .current : zone
            event.startDate = fields.start
            event.endDate = fields.allDay ? fields.until(.current.gregorian) - 1 : fields.end
        }
        // Leaving these properties alone also keeps exceptions, multiple alarms and unfamiliar rules intact.
        if let rules { event.recurrenceRules = rules.isEmpty ? nil : rules }
        if changes.alert {
            event.alarms = fields.alert == .none ? nil : [EKAlarm(relativeOffset: -Double(fields.alert.rawValue) * 60)]
        }
        do { try store.save(event, span: span == .one ? .thisEvent : .futureEvents) }
        catch {
            store.reset()
            let permission = access()
            throw permission == .full || onlyDefault && permission == .addOnly ? .rejected : .refused
        }
    }

    private static func calendar(_ zone: TimeZone?) -> Calendar {
        var cal = Calendar.current.gregorian
        if let zone { cal.timeZone = zone }
        return cal
    }

    static func alarm(_ alerts: [EKAlarm]?) -> EventAlert {
        guard let alerts, let first = alerts.first else { return .none }
        guard alerts.count == 1, first.type == .display, first.absoluteDate == nil, first.structuredLocation == nil,
              let minutes = Int(exactly: -first.relativeOffset / 60), minutes >= 0 else { return .other }
        return EventAlert(rawValue: minutes) ?? .other
    }

    static func rhythm(_ rules: [EKRecurrenceRule]?, at start: Date, in cal: Calendar) -> EventRepeat {
        guard let rules, let rule = rules.first else { return .never }
        guard rules.count == 1, rule.interval == 1, rule.recurrenceEnd == nil, rule.daysOfTheYear == nil,
              rule.weeksOfTheYear == nil, rule.monthsOfTheYear == nil, rule.setPositions == nil else { return .other }
        if let days = rule.daysOfTheWeek, !days.isEmpty {
            guard rule.frequency == .weekly, rule.daysOfTheMonth == nil, days.allSatisfy({ $0.weekNumber == 0 }) else { return .other }
            let numbers = days.map { $0.dayOfTheWeek.rawValue }.sorted()
            if numbers == [cal.component(.weekday, from: start)] { return .weekly }
            return numbers == [2, 3, 4, 5, 6] ? .weekdays : .other
        }
        if let days = rule.daysOfTheMonth, !days.isEmpty {
            return rule.frequency == .monthly && days == [NSNumber(value: cal.component(.day, from: start))] ? .monthly : .other
        }
        switch rule.frequency {
        case .daily: return .daily
        case .weekly: return .weekly
        case .monthly: return .monthly
        case .yearly: return .yearly
        @unknown default: return .other
        }
    }

    /// nil leaves the provider’s rule alone. An empty list explicitly ends the repeat.
    static func replacement(_ rules: [EKRecurrenceRule]?, from old: EventFields?, to fields: EventFields, span: EventSpan,
                            in cal: Calendar) throws(EventProblem) -> [EKRecurrenceRule]? {
        let changes = EventChanges(fields, replacing: old)
        // A new rhythm replaces the old one, days and all.
        if let old, span == .following, !changes.repeats {
            // An all-day event has no time zone. 9:00 in London stays on its Monday, but Monday evening in New York is already Tuesday here.
            let next = fields.allDay || old.allDay ? Calendar.current.gregorian : cal
            let parts: Set<Calendar.Component> = [.year, .month, .day]
            guard cal.dateComponents(parts, from: old.start) != next.dateComponents(parts, from: fields.start) else { return nil }
            let rhythm = rhythm(rules, at: old.start, in: cal)
            guard rhythm != .other && rhythm != .weekdays else { throw .fixedDays }
            if let rule = rules?.first {
                if rhythm == .weekly, rule.daysOfTheWeek?.isEmpty == false,
                   let day = EKWeekday(rawValue: next.component(.weekday, from: fields.start)) {
                    return [named(.weekly, weekdays: [day])]
                }
                if rhythm == .monthly, rule.daysOfTheMonth?.isEmpty == false {
                    return [named(.monthly, day: next.component(.day, from: fields.start))]
                }
            }
        }
        guard changes.repeats else { return nil }
        return rule(fields.repeats).map { [$0] } ?? []
    }

    private static func named(_ frequency: EKRecurrenceFrequency, weekdays: [EKWeekday]? = nil, day: Int? = nil) -> EKRecurrenceRule {
        EKRecurrenceRule(recurrenceWith: frequency, interval: 1, daysOfTheWeek: weekdays?.map { EKRecurrenceDayOfWeek($0) },
                         daysOfTheMonth: day.map { [NSNumber(value: $0)] }, monthsOfTheYear: nil, weeksOfTheYear: nil,
                         daysOfTheYear: nil, setPositions: nil, end: nil)
    }

    static func rule(_ rhythm: EventRepeat) -> EKRecurrenceRule? {
        let frequency: EKRecurrenceFrequency
        switch rhythm {
        case .never, .other: return nil
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        case .weekdays:
            return named(.weekly, weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)
    }
}
