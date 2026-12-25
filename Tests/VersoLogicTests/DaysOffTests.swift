import Foundation
import Testing
@testable import VersoCore

@Suite("Days off")
struct DaysOffTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ text: String) -> Due { Due(text: text)! }
    private func at(_ text: String) -> Date { day(text).date(calendar: calendar) }
    private func away(_ first: String, _ last: String? = nil, _ part: DayOff.Part = .whole) -> DayOff {
        DayOff(day(first), through: day(last ?? first), title: "Leave", part: part)!
    }

    @Test func backInJanuary() throws {
        var choices = CalendarChoices()
        choices.daysOff = [away("2026-12-24", "2027-01-01"), away("2027-01-04", nil, .first)]
        let back = at("2027-01-04T14:00")
        for time in ["2026-12-24T10:00", "2026-12-31T22:00", "2027-01-03T12:00", "2027-01-04T13:59"] {
            let now = at(time)
            #expect(choices.opens(.work, after: now, chosen: nil, calendar: calendar) == back)
            #expect(choices.restsUntil(at: now, calendar: calendar) == back)
            #expect(!Agenda([], choices, now: now, calendar: calendar).isWork(at: now))
        }
        #expect(choices.restsUntil(at: back, calendar: calendar) == nil)
        #expect(choices.restsUntil(at: at("2026-12-23T23:00"), calendar: calendar) == nil)
        choices.restsOnDaysOff = false
        #expect(choices.restsUntil(at: at("2026-12-25T13:00"), calendar: calendar) == nil)
        choices.forgetOldDays(at: at("2027-01-09"), calendar: calendar)
        #expect(choices.daysOff.count == 1)
        #expect(try JSONDecoder().decode(CalendarChoices.self, from: JSONEncoder().encode(choices)) == choices)
    }

    @Test func wallTime() {
        var choices = CalendarChoices()
        choices.from = 22 * 60; choices.until = 6 * 60
        choices.daysOff = [away("2026-12-24", nil, .second)]
        #expect(choices.hours(on: day("2026-12-24"), calendar) == at("2026-12-24T22:00")..<at("2026-12-25T02:00"))
        #expect(choices.restsUntil(at: at("2026-12-25T01:59"), calendar: calendar) == nil)
        #expect(choices.restsUntil(at: at("2026-12-25T02:00"), calendar: calendar) == at("2026-12-25T22:00"))
        choices.daysOff = [away("2026-12-24", nil, .first)]
        #expect(choices.restsUntil(at: at("2026-12-25T00:01"), calendar: calendar) == at("2026-12-25T02:00"))
        #expect(choices.opens(.work, after: at("2026-12-25T00:01"), chosen: nil, calendar: calendar) == at("2026-12-25T02:00"))
        choices.daysOff.append(away("2026-12-24", nil, .second))
        var moved = calendar
        moved.timeZone = TimeZone(identifier: "America/New_York")!
        #expect(choices.hours(on: day("2026-12-24"), moved) == nil)
        #expect(choices.restsUntil(at: day("2026-12-24T15:00").date(calendar: moved), calendar: moved) == day("2026-12-25T22:00").date(calendar: moved))
        choices.workdays = []
        #expect(choices.restsUntil(at: at("2026-12-24T15:00"), calendar: calendar) == at("2026-12-25T00:00"))
        #expect(choices.restsUntil(at: at("2026-12-25T15:00"), calendar: calendar) == nil)
    }

    @Test func onlyPlainTitles() {
        func read(_ title: String, all: Bool = true) -> DayOff? {
            DayOff(event: CalendarEvent(id: "", title: title, start: at("2026-12-23T00:00"), end: at("2026-12-25T00:00"), isAllDay: all, account: ""), calendar: calendar)
        }
        for word in ["Leave", "On leave", "ANNUAL LEAVE", " Vacation ", "pto", "OOO", "Out of office", "Day off", "Holiday: Republic Day"] {
            #expect(read(word)?.last == day("2026-12-24"))
            #expect(read(word, all: false) == nil)
        }
        for word in ["Priya on leave", "Raj OOO", "Leave for Goa", "Holiday:", "OOO - Alex", "Trip", "Office closed?"] { #expect(read(word) == nil) }
    }

    @Test func brokenSettings() throws {
        let old = try JSONDecoder().decode(CalendarChoices.self, from: Data(#"{"from":500}"#.utf8))
        #expect(old.from == 500 && old.restsOnDaysOff && old.daysOff.isEmpty)
        let data = Data(#"{"from":500,"daysOff":[null,{},{"first":"2026-12-24","last":"2026-12-24","source":"typed","title":"Leave","part":"All day"}],"restsOnDaysOff":"no"}"#.utf8)
        var choices = try JSONDecoder().decode(CalendarChoices.self, from: data)
        #expect(choices.from == 500 && choices.daysOff == [away("2026-12-24")] && choices.restsOnDaysOff)
        let incoming = (1...DayOff.limit).map { DayOff(day("2026-12-25"), through: day("2026-12-25"), title: "Day \($0)", source: .greytHR)! }
        let accepted = choices.replace(.greytHR, with: incoming)
        #expect(!accepted)
        #expect(choices.daysOff == [away("2026-12-24")])
    }
}
