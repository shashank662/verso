import Foundation
import EventKit
import Testing
@testable import VersoCore
@testable import VersoUI

@Suite("Calendar days") @MainActor
struct EventTests {
    @Test func theLastDayBelongsToTheEvent() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        for (date, hours) in [("2026-03-08", 23), ("2026-11-01", 25)] {
            let first = try #require(Due(text: date))
            let start = first.startOfDay(calendar: cal)
            let parsed = QuickParse(now: start, calendar: cal).event("Train at 1:30am")
            let train = EventFields(parsed, into: "c", in: cal)
            #expect(train.end.timeIntervalSince(train.start) == 3600)
            var fields = EventFields(calendar: "c", title: "Trip", start: start, end: start, allDay: true)
            #expect(fields.until(cal).timeIntervalSince(start) == Double(hours * 3600))
            let days = (0..<5).map { first.adding(days: $0, calendar: cal).startOfDay(calendar: cal) }
            fields.end = days[2]
            fields.move(to: days[1], in: cal)
            #expect(fields.end == days[3])
            func visible() -> [Date] {
                let event = Occurrence(id: .init(item: "a", start: fields.start), account: "own", fields: fields)
                return CalendarView.group([event], on: days, calendar: cal).keys.sorted()
            }
            #expect(visible() == Array(days[1...3]))
            fields.setAllDay(false, in: cal)
            fields.start = days[1] - 1800
            fields.end = days[1]
            #expect(visible() == [days[0]])
            fields.end += 60
            #expect(visible() == Array(days[0...1]))
            fields.move(to: days[2], in: cal)
            #expect(fields.end == days[2] + 1860)
            fields.setAllDay(true, in: cal)
            #expect(fields.start == days[2] && fields.end == days[2])
        }
    }

    @Test func allDayAndBack() throws {
        let cal = Calendar.current.gregorian
        let start = try #require(Due(text: "2026-12-23T14:30")).date(calendar: cal)
        let fields = EventFields(calendar: "c", title: "Meeting", start: start, end: start + 1800)
        let edit = EventEdit(Occurrence(id: .init(item: "one", start: start), account: "own", fields: fields))
        edit.fields = edit.settingAllDay(true, in: cal)
        edit.fields = edit.settingAllDay(false, in: cal)
        #expect(!edit.dirty)
        edit.fields = edit.settingAllDay(true, in: cal)
        let tomorrow = try #require(cal.date(byAdding: .day, value: 1, to: start))
        edit.fields.move(to: tomorrow, in: cal)
        edit.fields = edit.settingAllDay(false, in: cal)
        #expect(edit.fields.start == tomorrow && edit.fields.end == tomorrow + 1800)
        let day = cal.startOfDay(for: start)
        let trip = EventFields(calendar: "c", title: "Trip", start: day, end: day, allDay: true)
        let whole = EventEdit(Occurrence(id: .init(item: "trip", start: day), account: "own", fields: trip))
        whole.fields = whole.settingAllDay(false, in: cal)
        #expect(whole.fields.start == Due(day, hasTime: false, calendar: cal).date(calendar: cal))
        #expect(whole.fields.end == whole.fields.start + 3600)
        // A party until two in the morning, cut to its first day.
        let night = EventEdit(Occurrence(id: .init(item: "party", start: start), account: "own", fields: EventFields(calendar: "c", title: "Party", start: start, end: start + 12 * 3600)))
        night.fields = night.settingAllDay(true, in: cal)
        night.fields.end = night.fields.start
        night.fields = night.settingAllDay(false, in: cal)
        #expect(night.fields.start == start && night.fields.end == start + 12 * 3600)
    }

    @Test func aConflictNeedsAnotherSave() {
        let now = Date.now
        let fields = EventFields(calendar: "c", title: "Coffee", start: now, end: now + 3600)
        var current = Occurrence(id: .init(item: "one", start: now), account: "own", fields: fields)
        let draft = EventEdit(current)
        draft.fields.title = "Tea"
        current.fields.place = "Garden"
        draft.failure = .changed(current)
        draft.review(current)
        #expect(draft.fields.title == "Tea" && draft.fields.place == "Garden")
        #expect(draft.original == current && draft.asks && draft.dirty)
    }

    @Test func calendarRules() throws {
        let cal = Calendar.current.gregorian
        let monday = try #require(Due(text: "2026-12-21T14:30")).date(calendar: cal)
        for repeatChoice in EventRepeat.allCases where repeatChoice != .other {
            let rules = SystemCalendars.rule(repeatChoice).map { [$0] }
            #expect(SystemCalendars.rhythm(rules, at: monday, in: cal) == repeatChoice)
        }
        let weekly = named(.weekly, weekdays: [.monday])
        #expect(SystemCalendars.rhythm([weekly], at: monday, in: cal) == .weekly)
        let monthly = named(.monthly, day: 21)
        #expect(SystemCalendars.rhythm([monthly], at: monday, in: cal) == .monthly)
        for rule in [named(.weekly, weekdays: [.tuesday]), named(.monthly, day: 22),
                     named(.weekly, weekdays: [.monday, .tuesday]), named(.weekly, weekdays: [.monday], count: 3)] {
            #expect(SystemCalendars.rhythm([rule], at: monday, in: cal) == .other)
        }
        #expect(SystemCalendars.rhythm([weekly, weekly], at: monday, in: cal) == .other)
    }

    private func named(_ frequency: EKRecurrenceFrequency, weekdays: [EKWeekday]? = nil, day: Int? = nil, count: Int? = nil) -> EKRecurrenceRule {
        EKRecurrenceRule(recurrenceWith: frequency, interval: 1, daysOfTheWeek: weekdays?.map { EKRecurrenceDayOfWeek($0) },
                         daysOfTheMonth: day.map { [NSNumber(value: $0)] }, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                         setPositions: nil, end: count.map { EKRecurrenceEnd(occurrenceCount: $0) })
    }

    @Test func calendarAlerts() {
        #expect(SystemCalendars.alarm(nil) == .none)
        let ten = EKAlarm(relativeOffset: -600)
        #expect(SystemCalendars.alarm([ten]) == .ten)
        #expect(SystemCalendars.alarm([ten, ten]) == .other)
        #expect(SystemCalendars.alarm([EKAlarm(absoluteDate: .now)]) == .other)
        for seconds in [60.0, -61, -120] {
            #expect(SystemCalendars.alarm([EKAlarm(relativeOffset: seconds)]) == .other)
        }
    }

    @Test func movingARecurringMeeting() throws {
        let cal = Calendar.current.gregorian
        let monday = try #require(Due(text: "2026-12-21T14:30")).date(calendar: cal)
        let tuesday = try #require(cal.date(byAdding: .day, value: 1, to: monday))
        func moving(_ rule: EKRecurrenceRule, to day: Date, span: EventSpan = .following) throws -> [EKRecurrenceRule]? {
            let old = EventFields(calendar: "office", title: "Meeting", start: monday, end: monday + 900,
                                  repeats: SystemCalendars.rhythm([rule], at: monday, in: cal))
            var next = old
            next.move(to: day, in: cal)
            return try SystemCalendars.replacement([rule], from: old, to: next, span: span, in: cal)
        }
        let weekly = try moving(named(.weekly, weekdays: [.monday]), to: tuesday)
        #expect(weekly?.first?.daysOfTheWeek?.map(\.dayOfTheWeek) == [.tuesday])
        let monthly = try moving(named(.monthly, day: 21), to: tuesday)
        #expect(monthly?.first?.daysOfTheMonth == [22])
        for rule in [named(.weekly, weekdays: [.monday, .tuesday]), named(.weekly, weekdays: [.monday], count: 3),
                     named(.monthly, day: 22), named(.weekly, weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])] {
            #expect(throws: EventProblem.fixedDays) { try moving(rule, to: tuesday) }
            #expect(try moving(rule, to: monday + 900) == nil)
            #expect(try moving(rule, to: tuesday, span: .one) == nil)
        }
        // Whoever chooses another rhythm has replaced the old days.
        let old = EventFields(calendar: "office", title: "Standup", start: monday, end: monday + 900, repeats: .weekdays)
        for (rhythm, count) in [(EventRepeat.weekly, 1), (.never, 0)] {
            var next = old
            next.move(to: tuesday, in: cal)
            next.repeats = rhythm
            let rules = try SystemCalendars.replacement([named(.weekly, weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])], from: old, to: next, span: .following, in: cal)
            #expect(rules?.count == count && rules?.first?.daysOfTheWeek == nil)
        }
    }

    /// A rule counts its days in the event’s time zone, and an all-day event has none.
    @Test func allDayFromAnotherTimeZone() throws {
        let cal = Calendar.current.gregorian
        let monday = try #require(Due(text: "2026-12-21T06:30")).date(calendar: cal)
        for (hours, day, days) in [(-5, EKWeekday.monday, nil), (-8, .sunday, [.monday])] as [(Int, EKWeekday, [EKWeekday]?)] {
            var there = cal
            there.timeZone = try #require(TimeZone(secondsFromGMT: cal.timeZone.secondsFromGMT(for: monday) + hours * 3600))
            let rule = named(.weekly, weekdays: [day])
            let old = EventFields(calendar: "office", title: "Meeting", start: monday, end: monday + 1800, repeats: SystemCalendars.rhythm([rule], at: monday, in: there))
            var next = old
            next.setAllDay(true, in: cal)
            let rules = try SystemCalendars.replacement([rule], from: old, to: next, span: .following, in: there)
            #expect(old.repeats == .weekly && rules?.first?.daysOfTheWeek?.map(\.dayOfTheWeek) == days, "\(hours) hours")
        }
    }

    @Test func writingOnlyWhatChanged() throws {
        let start = Date.now
        let old = EventFields(calendar: "office", title: "Meeting", start: start, end: start + 900, repeats: .weekly, alert: .other)
        let occurrence = Occurrence(id: .init(item: "meeting", start: start), account: "work", fields: old)
        try occurrence.check(occurrence)
        var latest = occurrence
        latest.fields.notes = "Bring sketches"
        #expect(throws: EventProblem.changed(latest)) { try occurrence.check(latest) }
        #expect(throws: EventProblem.changed(nil)) { try occurrence.check(nil) }
        var next = latest.fields
        let changes = EventChanges(next, replacing: old)
        #expect(changes.notes && !changes.calendar && !changes.title && !changes.link && !changes.place)
        #expect(!changes.dates && !changes.alert && !changes.repeats)
        next.calendar = "team"
        #expect(occurrence.requiresFollowing(next))
        next.repeats = .never
        let clear = try SystemCalendars.replacement(nil, from: old, to: next, span: .following, in: .current)
        #expect(clear?.isEmpty == true)
        let add = EventChanges(next, replacing: nil)
        #expect(add.calendar && add.title && add.place && add.link && add.notes && add.dates && add.repeats && !add.alert)
        #expect(EventProblem.rejected.message != EventProblem.refused.message)
    }

    @Test func theFutureComesFirstInSearch() {
        let now = Date.now, range = DateInterval(start: now - 7200, end: now + 7200)
        let windows = EventPage.windows(range, searching: true, now: now)
        #expect(windows == [DateInterval(start: now, end: range.end), DateInterval(start: range.start, end: now)])
        #expect(EventPage.windows(range, searching: false, now: now) == [range])
        var page = EventPage(events: [-60.0, 60, -120, 0, 120].map { offset in
            let time = now + offset
            return Occurrence(id: .init(item: "event", start: time), account: "work",
                              fields: EventFields(calendar: "c", title: "Meeting", start: time, end: time + 1))
        })
        let cal = Calendar.current.gregorian, today = cal.startOfDay(for: now)
        // On now, and an all-day one today: both began before now, and neither is over.
        for (id, start, end, allDay) in [("on", now - 90, now + 90, false), ("birthday", today, today, true)] {
            page.events.append(Occurrence(id: .init(item: id, start: start), account: "work",
                                          fields: EventFields(calendar: "c", title: "Meeting", start: start, end: end, allDay: allDay)))
        }
        page.order(searching: true, now: now, calendar: cal)
        #expect(page.events.map(\.id.item) == ["birthday", "on"] + Array(repeating: "event", count: 5))
        #expect(page.events.suffix(5).map { $0.id.start.timeIntervalSince(now) } == [0, 60, 120, -60, -120])
    }

    @Test func linksAndLimits() {
        var fields = EventFields(calendar: "one", title: "旅行", start: .now, end: .now)
        for bad in ["file:///tmp/x", "javascript:alert(1)", "ical://event", "https://user:password@example.com", ""] {
            fields.link = bad
            #expect(fields.webLink == nil)
        }
        fields.link = "https://example.com"
        #expect(fields.webLink != nil)
        fields.place = String(repeating: "नमस्ते", count: 10_000)
        #expect(!Store.fits(fields.place) && fields.place.rowPreview.unicodeScalars.count <= 1501)
        var event = Occurrence(id: .init(item: "one", start: fields.start), account: "own", fields: fields)
        #expect(event.editable)
        event.invitation = "Host"
        #expect(!event.editable)
        event.invitation = nil
        event.readOnly = true
        #expect(!event.editable)
        event.readOnly = false
        event.shortened = true
        #expect(!event.editable)
    }
}
