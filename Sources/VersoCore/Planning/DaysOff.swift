import Foundation

/// A date on the wall calendar stays put on a flight. Both ends count.
public struct DayOff: Hashable, Codable, Sendable {
    public enum Source: String, Codable, Sendable { case typed, calendar, greytHR }
    public enum Part: String, Codable, CaseIterable, Sendable { case whole = "All day", first = "First half", second = "Second half" }
    public static let limit = 200, titleLimit = 100
    public let first: Due, last: Due, title: String, source: Source, part: Part
    /// A holiday can itself be named “Leave”. Only the history page can withdraw a leave request.
    public let isLeave: Bool

    public init?(_ start: Due, through end: Due, title: String, source: Source = .typed, part: Part = .whole, isLeave: Bool = false) {
        guard title.utf8.count <= 4 * Self.titleLimit else { return nil }
        let words = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.count <= Self.titleLimit, !words.contains(where: \.isNewline),
              start <= end, !start.hasTime, !end.hasTime, (start == end || part == .whole),
              Due(text: start.text) == start, Due(text: end.text) == end else { return nil }
        self.isLeave = source == .greytHR && isLeave
        (first, last, self.title, self.source, self.part) = (start, end, words, source, part)
    }

    public func includes(_ day: Due) -> Bool { first <= day && day <= last }

    private enum Key: CodingKey { case first, last, title, source, part, isLeave }
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        let title = try fields.decode(String.self, forKey: .title)
        guard let first = Due(text: try fields.decode(String.self, forKey: .first)),
              let last = Due(text: try fields.decode(String.self, forKey: .last)),
              let day = try DayOff(first, through: last, title: title,
                                   source: fields.decode(Source.self, forKey: .source), part: fields.decode(Part.self, forKey: .part),
                                   isLeave: fields.decodeIfPresent(Bool.self, forKey: .isLeave) ?? (title == "Leave"))
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid day off")) }
        self = day
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Key.self)
        try fields.encode(first.text, forKey: .first)
        try fields.encode(last.text, forKey: .last)
        try fields.encode(title, forKey: .title)
        try fields.encode(source, forKey: .source)
        try fields.encode(part, forKey: .part)
        if source == .greytHR { try fields.encode(isLeave, forKey: .isLeave) }
    }

    /// An exact title, never a search for a word in somebody else's plans.
    public init?(event: CalendarEvent, calendar: Calendar) {
        guard event.isAllDay, event.title.utf8.count <= 4 * Self.titleLimit else { return nil }
        let words = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String
        if ["leave", "on leave", "annual leave", "vacation", "pto", "ooo", "out of office", "day off"].contains(words.lowercased()) {
            title = words
        } else if words.lowercased().hasPrefix("holiday: ") {
            title = String(words.dropFirst("holiday: ".count))
        } else { return nil }
        let first = Due(event.start, hasTime: false, calendar: calendar)
        let last = event.end.map { Due($0.addingTimeInterval(-1), hasTime: false, calendar: calendar) } ?? first
        self.init(first, through: last, title: title, source: .calendar)
    }
}

extension CalendarChoices {
    public mutating func forgetOldDays(at now: Date, calendar: Calendar) {
        let oldest = Due(now, hasTime: false, calendar: calendar).adding(days: -7, calendar: calendar)
        daysOff.removeAll { $0.last < oldest }
        dismissedDays.removeAll { $0.last < oldest }
    }

    /// Replacing one source can never evict another, especially a date somebody typed.
    @discardableResult public mutating func replace(_ source: DayOff.Source, with days: [DayOff]) -> Bool {
        let kept = daysOff.filter { $0.source != source }
        var seen = Set(dismissedDays)
        let incoming = days.filter { $0.source == source && seen.insert($0).inserted }
        guard kept.count + incoming.count <= DayOff.limit else { return false }
        daysOff = kept + incoming
        return true
    }

    public func off(on day: Due) -> DayOff.Part? {
        var part: DayOff.Part?
        for entry in daysOff where entry.includes(day) {
            if entry.part == .whole || part != nil && part != entry.part { return .whole }
            part = entry.part
        }
        return part
    }

    /// The midpoint in local time, even on the night the clocks change.
    private var middle: Int { ((from + until + (until < from ? 1440 : 0) + 30) / 60) * 30 }

    /// A night shift belongs to the day it starts on, just like Friday night going into Saturday.
    public func hours(on day: Due, _ calendar: Calendar) -> Range<Date>? {
        guard hasWork, workdays.contains(calendar.component(.weekday, from: day.startOfDay(calendar: calendar))) else { return nil }
        let part = off(on: day)
        guard part != .whole else { return nil }
        func time(_ minutes: Int) -> Date { (minutes < 1440 ? day : day.adding(days: 1, calendar: calendar)).at(minutes % 1440, calendar) }
        let start = time(part == .first ? max(from, middle) : from)
        let end = time(part == .second ? middle : until + (until < from ? 1440 : 0))
        return start < end ? start..<end : nil
    }

    /// Jump over whole stretches of leave. A fixed week ahead can miss the next shift altogether.
    public func nextShift(after now: Date, calendar: Calendar) -> Date? {
        guard hasWork else { return nil }
        var day = Due(now, hasTime: false, calendar: calendar)
        // The working half of last night's shift may start after midnight.
        if until < from, let night = hours(on: day.adding(days: -1, calendar: calendar), calendar), night.lowerBound > now {
            return night.lowerBound
        }
        for _ in 0..<(daysOff.count + 2) * 8 {
            if let hours = hours(on: day, calendar), hours.lowerBound > now { return hours.lowerBound }
            let end = daysOff.first { $0.part == .whole && $0.includes(day) }?.last ?? day
            day = end.adding(days: 1, calendar: calendar)
        }
        return nil
    }

    /// Ordinary evenings still get build results. Once leave starts, stay quiet through the weekend until work resumes.
    public func restsUntil(at now: Date, calendar: Calendar) -> Date? {
        guard restsOnDaysOff, !daysOff.isEmpty else { return nil }
        let today = Due(now, hasTime: false, calendar: calendar)
        var day = today
        for _ in 0...7 {
            let shift = hours(on: day, calendar)
            if let part = off(on: day) {
                if part == .first, let shift, now >= shift.lowerBound { return nil }
                if part != .second || now >= (shift?.upperBound ?? now) {
                    return nextShift(after: now, calendar: calendar) ?? today.adding(days: 1, calendar: calendar).startOfDay(calendar: calendar)
                }
            }
            if let shift, shift.lowerBound <= now { return nil }
            if !hasWork { return nil }
            day = day.adding(days: -1, calendar: calendar)
        }
        return nil
    }
}
