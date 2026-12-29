import AppKit
import IOKit.pwr_mgt
import VersoCore
import SwiftUI

/// The question at the end of a working day: "Logging out? Check and close out your tasks before leaving."
///
/// Only decides when to ask. Pure, so every odd case can be tested.
enum WrapUp {
    static let standardMinutes = 19 * 60
    /// Somebody who opens the lid again later in the evening is not on their way out, so it stops asking after this.
    static let patience: TimeInterval = 45 * 60
    /// Who wants to see things on the lock screen wants to see this one as well, however late it gets. It is over with the day.
    static let allEvening: TimeInterval = 24 * 60 * 60
    /// While the Mac is locked at the set time, it looks again this often until patience runs out.
    static let lookAgain: TimeInterval = 3 * 60

    /// "In 15 minutes".
    static let later: TimeInterval = 15 * 60
    /// It is about the day somebody pressed it on. Left over from another, it must not stand in the way of today's question.
    static func isFromToday(_ snoozedUntil: Date, now: Date, calendar: Calendar) -> Bool { calendar.isDate(snoozedUntil.addingTimeInterval(-later), inSameDayAs: now) }

    static func start(on day: Date, minutes: Int, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day, matchingPolicy: .nextTime) ?? day
    }

    static func day(_ date: Date, _ calendar: Calendar) -> String { Due(date, hasTime: false, calendar: calendar).text }

    static func skips(_ date: Date, _ calendar: Calendar, _ choices: CalendarChoices) -> Bool {
        let part = choices.off(on: Due(date, hasTime: false, calendar: calendar))
        return part == .whole || part == .second
    }

    /// `handled` is the last day it was asked or answered.
    static func isTime(now: Date, minutes: Int, handled: String, snoozedUntil: Date?, calendar: Calendar, choices: CalendarChoices = .init(), patience: TimeInterval = patience) -> Bool {
        if let snoozedUntil, isFromToday(snoozedUntil, now: now, calendar: calendar), now < snoozedUntil.addingTimeInterval(patience) { return now >= snoozedUntil }
        guard calendar.isWorkday(now), !skips(now, calendar, choices) else { return false }
        let start = start(on: now, minutes: minutes, calendar: calendar)
        return handled != day(now, calendar) && now >= start && now < start.addingTimeInterval(patience)
    }

    /// When to look next. Never in the past.
    static func next(after now: Date, minutes: Int, handled: String, snoozedUntil: Date?, calendar: Calendar, choices: CalendarChoices = .init(), patience: TimeInterval = patience) -> Date {
        if let snoozedUntil, snoozedUntil > now { return snoozedUntil }
        if isTime(now: now, minutes: minutes, handled: handled, snoozedUntil: snoozedUntil, calendar: calendar, choices: choices, patience: patience) { return now.addingTimeInterval(lookAgain) }
        for ahead in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: now) else { continue }
            let start = start(on: day, minutes: minutes, calendar: calendar)
            if start > now, calendar.isWorkday(start), !skips(start, calendar, choices), handled != self.day(start, calendar) { return start }
        }
        return now.addingTimeInterval(86400)
    }
}

/// Whether somebody is at the Mac.
enum Presence {
    /// Turns a dark screen on, as a key would. It goes dark again after its usual time. A Mac that is asleep stays asleep.
    static func lightUp() {
        guard CGDisplayIsAsleep(CGMainDisplayID()) != 0 else { return }
        // macOS lets go of it by itself when the screen would have gone dark again.
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Verso asks whether you are logging out" as CFString, kIOPMUserActiveLocal, &id)
    }

    /// Not while somebody else is using the Mac with their own account.
    static func isOnConsole() -> Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?[kCGSessionOnConsoleKey as String] as? Bool != false }

    static func isLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    static func isHere() -> Bool {
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool != true && session[kCGSessionOnConsoleKey as String] as? Bool != false
    }
}

/// One thing that is still open today.
enum OpenItem: Identifiable, Hashable {
    case issue(Issue), reminder(Reminder)
    var id: String { switch self { case .issue(let issue): "issue-\(issue.id)"; case .reminder(let reminder): "reminder-\(reminder.id)" } }
    var title: String { switch self { case .issue(let issue): issue.title; case .reminder(let reminder): reminder.title } }
}

extension AppModel {
    /// What should not be left hanging at the end of the day: tasks that were started, and anything due today or late.
    /// The backlog is not included, or the list would never be empty.
    func openToday(at now: Date) -> [OpenItem] {
        let first = Dictionary(grouping: store.columns, by: \.projectID).compactMapValues { $0.min { $0.position < $1.position }?.id }
        let issues = (prefs.isOn(.tasks) ? store.issues : []).filter { issue in
            issue.completedAt == nil && (issue.columnID != first[issue.projectID] || issue.due.map { $0.daysAway(from: now, calendar: calendar) <= 0 } == true)
        }
        let shown = Set(issues.map(\.id))
        let reminders = (prefs.isOn(.reminders) ? store.reminders : []).filter { reminder in
            // One attached to a task that is already listed would only say the same thing twice.
            guard !(reminder.issueID.map(shown.contains) ?? false), let rings = reminder.ringsAt(calendar: calendar) else { return false }
            return rings <= now || calendar.isDate(rings, inSameDayAs: now)
        }
        // Late and due first, then what is merely in progress.
        func rank(_ issue: Issue) -> Int { issue.due.map { $0.daysAway(from: now, calendar: calendar) } ?? 1 }
        return issues.sorted { (rank($0), -$0.priority.rawValue, $0.id) < (rank($1), -$1.priority.rawValue, $1.id) }.map(OpenItem.issue) + reminders.map(OpenItem.reminder)
    }

    func finish(_ item: OpenItem) {
        switch item {
        case .issue(let issue): finish(issue)
        case .reminder(let reminder): finish(reminder)
        }
    }
}

/// The open items, ready to be ticked off right in the speech bubble.
struct WrapUpList: View {
    let model: AppModel
    let showAll: () -> Void
    private let shown = 6

    var body: some View {
        let items = model.openToday(at: model.now)
        VStack(alignment: .leading, spacing: 2) {
            if items.isEmpty { Text("All closed out. Have a good evening!").font(Theme.strong).foregroundStyle(Theme.good).padding(.vertical, 4) }
            ForEach(items.prefix(shown)) { item in
                HStack(alignment: .top, spacing: 4) {
                    TickButton(name: "Mark “\(item.title)” as done") { model.finish(item) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(Theme.body).lineLimit(2)
                        detail(item).font(Theme.small)
                    }
                    .padding(.top, 4)
                    Spacer(minLength: 0)
                }
            }
            if items.count > shown { Button("\(items.count - shown) more", action: showAll).buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(model.accent.color).padding(.leading, 30).padding(.top, 4) }
        }
    }

    @ViewBuilder private func detail(_ item: OpenItem) -> some View {
        switch item {
        case .issue(let issue):
            let column = model.store.columns.first { $0.id == issue.columnID }?.name ?? ""
            HStack(spacing: 5) {
                Text(issue.key).foregroundStyle(Theme.ink3)
                if let due = issue.due { Text(due.label(now: model.now, calendar: model.calendar)).foregroundStyle(due.isLate(at: model.now, calendar: model.calendar) ? Theme.late : Theme.ink2) }
                else { Text(column).foregroundStyle(Theme.ink2) }
            }
        case .reminder(let reminder):
            if let due = reminder.due { Text(due.label(now: model.now, calendar: model.calendar)).foregroundStyle(reminder.isLate(at: model.now, calendar: model.calendar) ? Theme.late : Theme.ink2) }
        }
    }
}
