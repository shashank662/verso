import Foundation
import VersoCore

/// Only values travel between the windows and EventKit. Even a series is opened at one particular start.
struct EventCalendar: Identifiable, Equatable, Sendable {
    static let system = "system-default"
    var id: String, account: String, title: String
    var red = 0.25, green = 0.55, blue = 0.85
    var writable = true, preferred = false
}

enum EventRepeat: String, CaseIterable, Sendable {
    case never = "Never", daily = "Every day", weekdays = "Weekdays", weekly = "Every week"
    case monthly = "Every month", yearly = "Every year", other = "Repeats"

    init(_ rule: Repeat) {
        self = switch rule {
        case .never: .never
        case .daily: .daily
        case .weekdays: .weekdays
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
    }
}

enum EventAlert: Int, CaseIterable, Sendable {
    case none = -1, now = 0, five = 5, ten = 10, quarter = 15, half = 30, hour = 60, day = 1440, other = -2
    var title: String {
        switch self {
        case .none: "None"
        case .now: "At the start"
        case .hour: "1 hour before"
        case .day: "1 day before"
        case .other: "Custom alert"
        default: "\(rawValue) min before"
        }
    }
}

struct EventFields: Equatable, Sendable {
    var calendar: String, title: String, start: Date, end: Date
    var allDay = false, place = "", link = "", notes = ""
    var repeats = EventRepeat.never, alert = EventAlert.none

    var webLink: URL? { Fetcher.webLink(link) }
    /// Count days on the local calendar. Midnight after a short day may be only 23 hours away.
    func until(_ calendar: Calendar) -> Date {
        allDay ? calendar.dateInterval(of: .day, for: end)?.end ?? end : end
    }

    mutating func move(to date: Date, in cal: Calendar) {
        if allDay {
            let days = cal.dateComponents([.day], from: start, to: end).day ?? 0
            start = cal.startOfDay(for: date)
            end = cal.date(byAdding: .day, value: max(0, days), to: start) ?? start
        } else {
            end = date + max(60, end.timeIntervalSince(start))
            start = date
        }
    }

    mutating func setAllDay(_ yes: Bool, in cal: Calendar, restoring times: (start: Date, end: Date)? = nil) {
        guard yes != allDay else { return }
        allDay = yes
        if yes {
            start = cal.startOfDay(for: start)
            end = max(start, cal.startOfDay(for: end - 1))
        } else if let times {
            func restore(_ time: Date, on day: Date) -> Date {
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: time), to: day).day ?? 0
                return cal.date(byAdding: .day, value: days, to: time) ?? time
            }
            start = restore(times.start, on: start)
            let midnight = times.end == cal.startOfDay(for: times.end)
            end = restore(times.end, on: midnight ? cal.date(byAdding: .day, value: 1, to: end) ?? end : end)
            // A night cut to one day would end before it starts.
            if end <= start { end = start + times.end.timeIntervalSince(times.start) }
        } else {
            start = Due(start, hasTime: false, calendar: cal).date(calendar: cal)
            end = Due(end, hasTime: false, calendar: cal).date(calendar: cal) + 3600
        }
    }
}

/// The same differences drive a save and a review after a sync conflict.
struct EventChanges {
    let calendar, title, place, link, notes, dates, repeats, alert: Bool

    init(_ fields: EventFields, replacing old: EventFields?) {
        calendar = old?.calendar != fields.calendar
        title = old?.title != fields.title
        place = old?.place != fields.place
        link = old?.link != fields.link
        notes = old?.notes != fields.notes
        dates = old?.start != fields.start || old?.end != fields.end || old?.allDay != fields.allDay
        repeats = old?.repeats != fields.repeats && fields.repeats != .other
        alert = old?.alert != fields.alert && fields.alert != .other
    }
}

extension EventFields {
    init(_ event: QuickParse.Event, into target: String, in cal: Calendar) {
        func date(_ day: Due) -> Date { day.hasTime ? day.date(calendar: cal) : day.startOfDay(calendar: cal) }
        let start = date(event.start), end = event.elapsedMinutes.map { start + Double($0) * 60 } ?? date(event.end)
        self.init(calendar: target, title: event.title, start: start, end: end,
                  allDay: !event.start.hasTime, place: event.place, repeats: EventRepeat(event.repeats))
    }
}

struct Occurrence: Identifiable, Equatable, Sendable {
    struct ID: Hashable, Sendable { var item: String, start: Date }
    var id: ID
    var account: String, fields: EventFields
    var zone: TimeZone?
    var invitation: String?, guests = false, readOnly = false, shortened = false, detached = false
    var editable: Bool { !readOnly && invitation == nil && !shortened }
    var series: Bool { fields.repeats != .never || detached }

    func requiresFollowing(_ next: EventFields) -> Bool {
        fields.repeats != next.repeats || series && fields.calendar != next.calendar
    }

    func check(_ current: Occurrence?) throws(EventProblem) {
        guard editable, !id.item.isEmpty, !fields.calendar.isEmpty, id.start == fields.start, self == current else { throw .changed(current) }
    }
}

enum EventSpan: Sendable { case one, following }

enum EventProblem: Error, Equatable {
    case changed(Occurrence?), refused, rejected, fixedDays, missingCalendar, tooMany
    var message: String {
        switch self {
        case .changed: "The event changed elsewhere. Check Calendar before trying again."
        case .refused: "Calendar couldn’t make that change. Check access in System Settings and try again."
        case .rejected: "Calendar didn’t accept this change. Try it in Calendar itself."
        case .fixedDays: "This repeats on certain days. Change them in Calendar."
        case .missingCalendar: "That calendar isn’t available. Choose another one."
        case .tooMany: "Too many events to show at once. Try a shorter time or a more specific search."
        }
    }
}

struct EventPage: Sendable {
    var events: [Occurrence] = []
    var incomplete = false
    static let limit = 4000

    /// Read what is on now and still to come first, so a busy past cannot use up the whole allowance.
    static func windows(_ range: DateInterval, searching: Bool, now: Date) -> [DateInterval] {
        guard searching, range.start < now, now < range.end else { return [range] }
        return [DateInterval(start: now, end: range.end), DateInterval(start: range.start, end: now)]
    }

    /// In a search, today’s birthday comes before next year’s, and the last meeting before the one a month ago.
    mutating func order(searching: Bool, now: Date, calendar: Calendar = .current.gregorian) {
        events.sort {
            let a = $0.id.start, b = $1.id.start
            if !searching { return a < b }
            let over = $0.fields.until(calendar) <= now
            if over != ($1.fields.until(calendar) <= now) { return !over }
            return over ? a > b : a < b
        }
    }
}

/// The stand-in and the Mac both check the original before making a change.
protocol EventSource: CalendarSource {
    func destinations() async -> [EventCalendar]
    func page(_ range: DateInterval, matching text: String, accounts: Set<String>) async -> EventPage
    func add(_ fields: EventFields) async throws(EventProblem)
    func change(_ original: Occurrence, to fields: EventFields, span: EventSpan) async throws(EventProblem) -> Occurrence
    func remove(_ original: Occurrence, span: EventSpan) async throws(EventProblem)
}
