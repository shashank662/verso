import Foundation

/// A day that is celebrated, in India and at the end of the year.
public enum Festival: String, CaseIterable, Identifiable, Sendable {
    case newyear, sankranti, republic, holi, eid, independence, rakhi, ganesh, dussehra, diwali, christmas
    public var id: Self { self }

    public var title: String {
        switch self {
        case .newyear: "New Year"
        case .sankranti: "Makar Sankranti"
        case .republic: "Republic Day"
        case .holi: "Holi"
        case .eid: "Eid"
        case .independence: "Independence Day"
        case .rakhi: "Raksha Bandhan"
        case .ganesh: "Ganesh Chaturthi"
        case .dussehra: "Dussehra"
        case .diwali: "Diwali"
        case .christmas: "Christmas"
        }
    }

    /// `day` is written as "2027-01-01", the way all dates are here. Should two fall on one day, he wishes both.
    public func greeting(on day: String, but skipped: Set<String> = []) -> (title: String, text: String) {
        let own = words(on: day), others = Self.allCases.filter { $0 != self && $0.falls(on: day) && !skipped.contains($0.rawValue) }.map { $0.words(on: day).title }
        return (own.title, others.isEmpty ? own.text : "And \(others.joined(separator: " And ")) \(own.text)")
    }

    private func words(on day: String) -> (title: String, text: String) {
        switch self {
        case .newyear: ("Happy New Year!", "Welcome to \(day.prefix(4)). A clean slate and an empty board.")
        case .sankranti: ("Happy Makar Sankranti!", "The wind is just right for kites today.")
        case .republic: ("Happy Republic Day!", "Here’s to the 26th of January, 1950.")
        case .holi: ("Happy Holi!", "Mind the keyboard, the colours get everywhere.")
        case .eid: ("Eid Mubarak!", "Good company, and something sweet to go with it.")
        case .independence: ("Happy Independence Day!", "Here’s to the 15th of August, 1947.")
        case .rakhi: ("Happy Raksha Bandhan!", "Somebody may be waiting for your call.")
        case .ganesh: ("Happy Ganesh Chaturthi!", "May whatever stands in your way step aside.")
        case .dussehra: ("Happy Dussehra!", "Today the good side wins.")
        case .diwali: ("Happy Diwali!", "May it be a bright year for you.")
        case .christmas where day.hasSuffix("-24"): ("It’s Christmas Eve", "I’ve brought the snow and a tree.")
        case .christmas: ("Merry Christmas!", "Snow, a tree and nothing urgent. Enjoy the day.")
        }
    }

    /// `skipped` are those that somebody doesn't celebrate.
    public static func on(_ day: String, but skipped: Set<String> = []) -> Festival? { allCases.first { $0.falls(on: day) && !skipped.contains($0.rawValue) } }

    /// Count back from Christmas Day, even though there is a greeting on the evening before as well.
    public static func outfit(on date: Date, calendar: Calendar, but skipped: Set<String> = []) -> Festival? {
        for ahead in 0...3 {
            guard let next = calendar.date(byAdding: .day, value: ahead, to: date) else { continue }
            let day = Due(next, hasTime: false, calendar: calendar).text
            if let festival = on(day, but: skipped), festival != .christmas || day.hasSuffix("-25") { return festival }
        }
        return nil
    }

    public func falls(on day: String) -> Bool {
        let date = String(day.dropFirst(5))
        switch self {
        case .newyear: return date == "01-01"
        case .republic: return date == "01-26"
        case .independence: return date == "08-15"
        case .christmas: return date == "12-24" || date == "12-25"
        // The sun enters Capricorn. Leap years pull that back, or it would come a day later all four years.
        case .sankranti: return date == ([0, 3].contains((Int(day.prefix(4)) ?? 1) % 4) ? "01-15" : "01-14")
        case .holi, .eid, .rakhi, .ganesh, .dussehra, .diwali: return Self.moon[self]?.contains(day) == true
        }
    }

    /// The next time it is celebrated, today included. nil when nobody has worked that out yet.
    public func next(from date: Date, calendar: Calendar) -> Date? {
        for ahead in 0..<800 {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: date) else { return nil }
            // Christmas is the 25th, whatever starts the evening before.
            if falls(on: Due(day, hasTime: false, calendar: calendar).text), self != .christmas || calendar.component(.day, from: day) == 25 { return day }
        }
        return nil
    }

    /// These follow the moon. Worked out from the positions of sun and moon over New Delhi, and up to 2031 the same as in
    /// published calendars. For Eid the new moon has to be seen, so it can turn out to be a day off.
    static let moon: [Festival: Set<String>] = [
        .holi: ["2027-03-22", "2028-03-11", "2029-03-01", "2030-03-20", "2031-03-09", "2032-03-27", "2033-03-16", "2034-03-05", "2035-03-24", "2036-03-12", "2037-03-02", "2038-03-21", "2039-03-11", "2040-03-29"],
        .eid: ["2027-03-10", "2028-02-27", "2029-02-15", "2030-02-05", "2031-01-25", "2032-01-15", "2033-01-04", "2033-12-24", "2034-12-13", "2035-12-02", "2036-11-20", "2037-11-10", "2038-10-30", "2039-10-20", "2040-10-08"],
        .rakhi: ["2027-08-17", "2028-08-05", "2029-08-23", "2030-08-13", "2031-08-02", "2032-08-20", "2033-08-10", "2034-08-29", "2035-08-18", "2036-08-06", "2037-08-25", "2038-08-14", "2039-08-04", "2040-08-22"],
        .ganesh: ["2027-09-04", "2028-08-23", "2029-09-11", "2030-09-01", "2031-09-20", "2032-09-08", "2033-08-28", "2034-09-16", "2035-09-05", "2036-08-24", "2037-09-12", "2038-09-02", "2039-08-23", "2040-09-10"],
        .dussehra: ["2027-10-09", "2028-09-27", "2029-10-16", "2030-10-06", "2031-10-25", "2032-10-14", "2033-10-03", "2034-10-22", "2035-10-11", "2036-09-29", "2037-10-18", "2038-10-07", "2039-10-26", "2040-10-15"],
        .diwali: ["2027-10-29", "2028-10-17", "2029-11-05", "2030-10-26", "2031-11-14", "2032-11-02", "2033-10-22", "2034-11-10", "2035-10-30", "2036-10-18", "2037-11-07", "2038-10-27", "2039-11-15", "2040-11-04"],
    ]
}
