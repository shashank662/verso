import Foundation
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
