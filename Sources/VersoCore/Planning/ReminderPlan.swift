import Foundation

/// One ring, as handed to macOS.
public struct PlannedRing: Hashable, Sendable {
    public var id: String
    public var reminderID: Int
    public var title: String
    public var body: String
    /// Wall-clock parts, so macOS keeps "9 am" at 9 am if the time zone changes.
    public var parts: DateComponents
    public var date: Date
}

public enum ReminderPlan {
    /// macOS only holds a limited number of pending notifications per app, so the soonest ones go first and the rest
    /// follow as those are used up.
    public static let limit = 60
    /// How far ahead a repeating reminder is booked. Enough to survive a two-week holiday with the lid closed.
    static let perReminder = 14

    /// Reminders for a day without a time ring at nine. One that is written down later on that same day would never ring, so
    /// it rings in the evening instead, or in an hour if it is evening already. nil when nine is still to come.
    /// A task keeps its deadline even when it is late. Give its reminder a first ring of its own.
    static func lateStart(of due: Due, now: Date, calendar: Calendar, forTask: Bool = false) -> Date? {
        if forTask, due.isLate(at: now, calendar: calendar) { return now.addingTimeInterval(10) }
        guard !due.hasTime, due.daysAway(from: now, calendar: calendar) == 0, due.date(calendar: calendar) <= now else { return nil }
        func today(at hour: Int, _ minute: Int = 0) -> Date { var time = due; time.minutes = hour * 60 + minute; return time.date(calendar: calendar) }
        if now < today(at: 17, 30) { return today(at: 18) }
        return max(now.addingTimeInterval(60), min(now.addingTimeInterval(3600), today(at: 23, 55)))
    }

    public static func rings(for reminders: [Reminder], now: Date, calendar: Calendar, limit: Int = limit) -> [PlannedRing] {
        var rings: [PlannedRing] = []
        for reminder in reminders {
            func add(_ date: Date) {
                var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                parts.calendar = calendar
                let stamp = String(format: "%04d%02d%02dT%02d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
                // The wording is part of the id, so an edited reminder replaces its old notification.
                let wording = WatchJudge.fingerprint(reminder.title + "\u{0}" + reminder.notes).prefix(8)
                rings.append(PlannedRing(id: "reminder-\(reminder.id)-\(stamp)-\(wording)", reminderID: reminder.id, title: reminder.title, body: reminder.notes, parts: parts, date: date))
            }
            if let snoozed = reminder.snoozedUntil {
                if snoozed > now { add(snoozed) }
                if reminder.repeats == .never { continue }
            }
            // A snoozed reminder stays quiet until the snooze is over, and only then goes back to its usual times.
            let quietUntil = max(now, reminder.snoozedUntil ?? now)
            var upcoming = reminder.due, booked = 0
            while booked < perReminder, let due = upcoming {
                let date = due.date(calendar: calendar)
                if date > quietUntil {
                    add(date)
                    booked += 1
                    upcoming = reminder.repeats.next(after: due, calendar: calendar)
                } else {
                    upcoming = reminder.repeats.next(after: due, now: quietUntil, calendar: calendar)
                }
            }
        }
        return Array(rings.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.prefix(max(0, limit)))
    }

    /// The next moment anything on screen has to change: a ring, a task becoming late, or a day rolling over.
    public static func nextChange(for reminders: [Reminder], issues: [Issue], now: Date, calendar: Calendar) -> Date {
        let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
        let rings = reminders.compactMap { $0.ringsAt(calendar: calendar) }
        // Without a time, a task only becomes late when its day is over, which midnight covers.
        let deadlines = issues.filter { $0.completedAt == nil && $0.due?.hasTime == true }.compactMap { $0.due?.date(calendar: calendar) }
        return min(midnight, (rings + deadlines).filter { $0 > now }.min() ?? midnight)
    }
}
