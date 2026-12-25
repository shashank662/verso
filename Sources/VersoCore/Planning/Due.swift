import Foundation

/// When something is due: a day, and optionally a time on that day.
///
/// Stored as wall-clock time ("2026-12-24T17:00") instead of an instant, so a 9 am reminder still means
/// 9 am after a flight or a daylight-saving change.
public struct Due: Hashable, Sendable, Comparable {
    public var year: Int, month: Int, day: Int
    /// Minutes after midnight, or nil when only the day matters.
    public var minutes: Int?

    /// Reminders with a day but no time ring at this time of day.
    public static let defaultMinutes = 9 * 60

    public init(year: Int, month: Int, day: Int, minutes: Int? = nil) {
        (self.year, self.month, self.day, self.minutes) = (year, month, day, minutes)
    }

    public init(_ date: Date, hasTime: Bool, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!, minutes: hasTime ? c.hour! * 60 + c.minute! : nil)
    }

    public var hasTime: Bool { minutes != nil }

    public var text: String {
        let day = String(format: "%04d-%02d-%02d", year, month, self.day)
        guard let minutes else { return day }
        return day + String(format: "T%02d:%02d", minutes / 60, minutes % 60)
    }

    /// Only accepts days and times that exist. A date that was half understood would be worse than none.
    public init?(text: String) {
        guard let match = text.wholeMatch(of: /([0-9]{4,6})-([0-9]{1,2})-([0-9]{1,2})(?:T([0-9]{1,2}):([0-9]{1,2})(?::[0-9]{2})?)?/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
              DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day).isValidDate else { return nil }
        self.init(year: year, month: month, day: day)
        if let hours = match.4.flatMap({ Int($0) }), let rest = match.5.flatMap({ Int($0) }) {
            guard hours < 24, rest < 60 else { return nil }
            minutes = hours * 60 + rest
        }
    }

    /// The moment this comes due. A time skipped by a clock change resolves to the first valid moment after it.
    public func date(calendar: Calendar) -> Date {
        let m = minutes ?? Self.defaultMinutes
        let start = startOfDay(calendar: calendar)
        let date = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: start, matchingPolicy: .nextTime) ?? start
        func isThatDay(_ date: Date) -> Bool { calendar.isDate(date, inSameDayAs: start) }
        if isThatDay(date), Due(date, hasTime: true, calendar: calendar).minutes == m { return date }
        // Skipped. The system picks the next full hour, or the next day on Lord Howe Island. The change itself is the first valid moment.
        return calendar.timeZone.nextDaylightSavingTimeTransition(after: start - 1).flatMap { isThatDay($0) ? $0 : nil } ?? date
    }

    public func startOfDay(calendar: Calendar) -> Date { calendar.startOfDay(for: noon(calendar)) }

    /// Days are counted from noon to noon. Some countries change their clocks at midnight, so a day can start at 1 am and
    /// be too short to count as one.
    private func noon(_ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    /// Whole days from today: 0 is today, negative is in the past.
    public func daysAway(from now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: Due(now, hasTime: false, calendar: calendar).noon(calendar), to: noon(calendar)).day ?? 0
    }

    /// A day without a time is late only once that day is over.
    public func isLate(at now: Date, calendar: Calendar) -> Bool {
        hasTime ? date(calendar: calendar) <= now : daysAway(from: now, calendar: calendar) < 0
    }

    public func adding(days: Int, calendar: Calendar) -> Due {
        let moved = calendar.date(byAdding: .day, value: days, to: noon(calendar)) ?? .distantPast
        var result = Due(moved, hasTime: false, calendar: calendar)
        result.minutes = minutes
        return result
    }

    public static func < (a: Due, b: Due) -> Bool {
        // A day without a time goes first among equals, so that two different dates always have an order.
        (a.year, a.month, a.day, a.minutes ?? defaultMinutes, a.hasTime ? 1 : 0) < (b.year, b.month, b.day, b.minutes ?? defaultMinutes, b.hasTime ? 1 : 0)
    }

    /// "Today, 5:00 pm", "Tomorrow", "Fri, 9:00 am", "12 Jan", or "Late by 2 days".
    public func label(now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        if isLate(at: now, calendar: calendar) { return lateness(at: now, calendar) }
        let day = switch daysAway(from: now, calendar: calendar) {
        case 0: "Today"
        case 1: "Tomorrow"
        case 2...6: date(calendar: calendar).formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated))
        default: dayAndMonth(now: now, calendar: calendar, locale: locale)
        }
        return withClock(day, calendar: calendar, locale: locale)
    }

    /// The same without words like "Tomorrow", for what may be read days later: "12 Jan, 5:00 pm", or "12 Jan 2030" in another year.
    public func fixedLabel(now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        withClock(dayAndMonth(now: now, calendar: calendar, locale: locale), calendar: calendar, locale: locale)
    }

    private func dayAndMonth(now: Date, calendar: Calendar, locale: Locale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated)
        return date(calendar: calendar).formatted(year == calendar.component(.year, from: now) ? style : style.year())
    }

    private func withClock(_ day: String, calendar: Calendar, locale: Locale) -> String {
        hasTime ? day + ", " + Self.clock(date(calendar: calendar), calendar: calendar, locale: locale) : day
    }

    public static func clock(_ date: Date, calendar: Calendar, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    private func lateness(at now: Date, _ calendar: Calendar) -> String {
        // With a time, what counts is how long ago that was: ten past midnight is 20 minutes after ten to, not a day.
        let gone = hasTime ? calendar.dateComponents([.day, .hour, .minute], from: date(calendar: calendar), to: now)
                           : DateComponents(day: -daysAway(from: now, calendar: calendar))
        if let days = gone.day, days > 0 { return "Late by \(days) day\(days == 1 ? "" : "s")" }
        if let hours = gone.hour, hours > 0 { return "Late by \(hours) hr" }
        if let minutes = gone.minute, minutes > 0 { return "Late by \(minutes) min" }
        return "Due now"
    }
}

public extension Calendar {
    /// Stored dates use Gregorian years and months. Keep the Mac’s language, week and time zone,
    /// even when its own calendar counts years differently.
    var gregorian: Calendar {
        guard identifier != .gregorian else { return self }
        var result = Calendar(identifier: .gregorian)
        result.locale = locale
        result.timeZone = timeZone
        result.firstWeekday = firstWeekday
        result.minimumDaysInFirstWeek = minimumDaysInFirstWeek
        return result
    }

    /// Monday to Friday, whatever the region calls a weekend. (In India the system only counts Sunday.)
    func isWorkday(_ date: Date) -> Bool { (2...6).contains(component(.weekday, from: date)) }
}

/// How a reminder comes back after it is done.
public enum Repeat: Hashable, Sendable {
    case never, daily, weekdays, weekly
    /// Remembers the day asked for, so "the 31st" goes back to the 31st after a short month.
    case monthly(day: Int)
    case yearly(month: Int, day: Int)

    public var text: String {
        switch self {
        case .never: "never"
        case .daily: "daily"
        case .weekdays: "weekdays"
        case .weekly: "weekly"
        case .monthly(let day): "monthly:\(day)"
        case .yearly(let month, let day): "yearly:\(month):\(day)"
        }
    }

    public init(text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let numbers = parts.dropFirst().map { Int($0) ?? 0 }
        switch (parts[0], numbers.count) {
        case ("daily", 0): self = .daily
        case ("weekdays", 0): self = .weekdays
        case ("weekly", 0): self = .weekly
        case ("monthly", 1) where (1...31).contains(numbers[0]): self = .monthly(day: numbers[0])
        case ("yearly", 2) where (1...12).contains(numbers[0]) && (1...31).contains(numbers[1]): self = .yearly(month: numbers[0], day: numbers[1])
        default: self = .never
        }
    }

    public var label: String {
        switch self {
        case .never: "Does not repeat"
        case .daily: "Every day"
        case .weekdays: "Every weekday"
        case .weekly: "Every week"
        case .monthly: "Every month"
        case .yearly: "Every year"
        }
    }

    /// A repeat chosen for this date in the editor. A short month can put the tick on a different
    /// day from the one we remember for the next month.
    public func starting(on day: Due) -> Repeat {
        switch self {
        case .monthly: .monthly(day: day.day)
        case .yearly: .yearly(month: day.month, day: day.day)
        default: self
        }
    }

    /// The occurrence that follows `due`, or nil when it does not repeat.
    public func next(after due: Due, calendar: Calendar) -> Due? {
        switch self {
        case .never: return nil
        case .daily: return due.adding(days: 1, calendar: calendar)
        case .weekly: return due.adding(days: 7, calendar: calendar)
        case .weekdays:
            var next = due.adding(days: 1, calendar: calendar)
            while !calendar.isWorkday(next.startOfDay(calendar: calendar)) { next = next.adding(days: 1, calendar: calendar) }
            return next
        case .monthly(let day):
            let month = due.month == 12 ? 1 : due.month + 1
            let year = due.month == 12 ? due.year + 1 : due.year
            return Due(year: year, month: month, day: min(day, Self.length(month, year, calendar)), minutes: due.minutes)
        case .yearly(let month, let day):
            return Due(year: due.year + 1, month: month, day: min(day, Self.length(month, due.year + 1, calendar)), minutes: due.minutes)
        }
    }

    /// The first occurrence after `now`, skipping any that were missed, so finishing late never leaves a backlog.
    public func next(after due: Due, now: Date, calendar: Calendar) -> Due? {
        guard var next = next(after: skippingWeeks(from: due, now: now, calendar), calendar: calendar) else { return nil }
        while next.isLate(at: now, calendar: calendar), let later = self.next(after: next, calendar: calendar) { next = later }
        return next
    }

    /// Jumps over whole weeks that were missed. That keeps daily, weekday and weekly reminders in step, and years go by in one go.
    private func skippingWeeks(from due: Due, now: Date, _ calendar: Calendar) -> Due {
        guard self == .daily || self == .weekdays || self == .weekly else { return due }
        let weeks = -due.daysAway(from: now, calendar: calendar) / 7 - 1
        return weeks > 0 ? due.adding(days: weeks * 7, calendar: calendar) : due
    }

    private static func length(_ month: Int, _ year: Int, _ calendar: Calendar) -> Int {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? .distantPast
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 28
    }
}
