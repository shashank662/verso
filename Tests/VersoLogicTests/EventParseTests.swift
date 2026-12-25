import Foundation
import Testing
@testable import VersoCore

@Suite("Writing events")
struct EventParseTests {
    @Test func aLineAtATime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let now = try #require(Due(text: "2026-12-23T10:00")).date(calendar: calendar)
        let parser = QuickParse(now: now, calendar: calendar, locale: Locale(identifier: "en_IN"))
        let today = "2026-12-23", tomorrow = "2026-12-24"
        let cases: [(String, String, String, String, String)] = [
            ("Lunch with Anna tomorrow 1pm at Cafe Zoe", "Lunch with Anna", tomorrow+"T13:00", tomorrow+"T14:00", "Cafe Zoe"),
            ("Talk 3-4:30pm", "Talk", today+"T15:00", today+"T16:30", ""),
            ("Talk from 3 to 5", "Talk", today+"T15:00", today+"T17:00", ""),
            ("Talk from 3 to 5 tomorrow", "Talk", tomorrow+"T15:00", tomorrow+"T17:00", ""),
            ("Talk 2pm till 6", "Talk", today+"T14:00", today+"T18:00", ""),
            ("Talk till 6", "Talk", today+"T10:00", today+"T18:00", ""),
            ("Talk for 45 min", "Talk", today+"T10:00", today+"T10:45", ""),
            ("Talk 1pm for 45 min", "Talk", today+"T13:00", today+"T13:45", ""),
            ("Talk 11-1pm", "Talk", today+"T11:00", today+"T13:00", ""),
            ("Talk 11pm-1am", "Talk", today+"T23:00", tomorrow+"T01:00", ""),
            ("Talk 23:30–00:30", "Talk", today+"T23:30", tomorrow+"T00:30", ""),
            ("Talk 11pm until 1", "Talk", today+"T23:00", tomorrow+"T01:00", ""),
            ("Talk at 16:15 for 1h30m", "Talk", today+"T16:15", today+"T17:45", ""),
            ("Talk 11am for an hour and a half", "Talk", today+"T11:00", today+"T12:30", ""),
            ("Talk 4pm until 6pm @ Station", "Talk", today+"T16:00", today+"T18:00", "Station"),
            ("Trip to Goa tomorrow for 3 days", "Trip to Goa", tomorrow, "2026-12-26", ""),
            ("Conference monday for 2 days", "Conference", "2026-12-28", "2026-12-29", ""),
            ("Holiday from 28 dec for a week", "Holiday", "2026-12-28", "2027-01-03", ""),
            ("Offsite tomorrow 9am for 3 days", "Offsite", tomorrow+"T09:00", "2026-12-27T09:00", ""),
            ("Read pages 3-5 tomorrow at 6pm", "Read pages 3-5", tomorrow+"T18:00", tomorrow+"T19:00", ""),
            ("Discuss items 2 to 4 on friday 3pm", "Discuss items 2 to 4", "2026-12-25T15:00", "2026-12-25T16:00", ""),
            ("Leave until 5 jan", "Leave", today, "2027-01-05", ""),
            ("Leave tomorrow until 5 jan", "Leave", tomorrow, "2027-01-05", ""),
            ("Vacation from friday to sunday", "Vacation", "2026-12-25", "2026-12-27", ""),
            ("Trip Dec 25 to Dec 27", "Trip", "2026-12-25", "2026-12-27", ""),
            ("Conference Jan 5-10", "Conference", "2027-01-05", "2027-01-10", ""),
            ("Wait for 0 min tomorrow", "Wait for 0 min", tomorrow, tomorrow, ""),
            ("Trip 28 to 25 dec tomorrow", "Trip 28 to 25 dec", tomorrow, tomorrow, ""),
            ("Gym every monday until 5 jan", "Gym until 5 jan", "2026-12-28", "2026-12-28", ""),
            ("Standup every weekday 10-10:15am until 5 jan", "Standup until 5 jan", tomorrow+"T10:00", tomorrow+"T10:15", ""),
            ("Course every monday for 3 weeks", "Course for 3 weeks", "2026-12-28", "2026-12-28", ""),
            ("Yoga every day for 2 weeks at 7am", "Yoga for 2 weeks", tomorrow+"T07:00", tomorrow+"T08:00", ""),
            ("Class every monday at 1pm for 45 min", "Class", "2026-12-28T13:00", "2026-12-28T13:45", ""),
            ("Walk every friday 4pm until 6pm", "Walk", "2026-12-25T16:00", "2026-12-25T18:00", ""),
            ("Walk mon-fri 6am", "Walk", tomorrow+"T06:00", tomorrow+"T07:00", ""),
            ("Trip 25 to 27 dec", "Trip", "2026-12-25", "2026-12-27", ""),
            ("Trip 25–27 december at Goa", "Trip", "2026-12-25", "2026-12-27", "Goa"),
            ("Trip from 25 Dec to 2 Jan", "Trip", "2026-12-25", "2027-01-02", ""),
            ("Trip 1st to 3rd January 2027", "Trip", "2027-01-01", "2027-01-03", ""),
            ("Talk at 8am", "Talk", tomorrow+"T08:00", tomorrow+"T09:00", ""),
            ("Talk at 8", "Talk", today+"T20:00", today+"T21:00", ""),
            ("Talk at noon", "Talk", today+"T12:00", today+"T13:00", ""),
            ("Talk at midnight", "Talk", tomorrow+"T00:00", tomorrow+"T01:00", ""),
            ("Talk @5pm", "Talk", today+"T17:00", today+"T18:00", ""),
            ("Talk @ 11", "Talk", today+"T11:00", today+"T12:00", ""),
            ("Talk @Library", "Talk", today, today, "Library"),
            ("Talk at São Paulo", "Talk", today, today, "São Paulo"),
            ("映画 tomorrow at 東京", "映画", tomorrow, tomorrow, "東京"),
            ("Talk today", "Talk", today, today, ""),
            ("Talk tomorrow", "Talk", tomorrow, tomorrow, ""),
            ("Talk day after tomorrow", "Talk", "2026-12-25", "2026-12-25", ""),
            ("Talk friday", "Talk", "2026-12-25", "2026-12-25", ""),
            ("Talk next monday", "Talk", "2026-12-28", "2026-12-28", ""),
            ("Talk 1 Jan", "Talk", "2027-01-01", "2027-01-01", ""),
            ("Talk Jan 2", "Talk", "2027-01-02", "2027-01-02", ""),
            ("Talk 31/12", "Talk", "2026-12-31", "2026-12-31", ""),
            ("Talk 2027-02-12", "Talk", "2027-02-12", "2027-02-12", ""),
            ("Talk in 20 minutes", "Talk", today+"T10:20", today+"T11:20", ""),
            ("Talk in two days", "Talk", "2026-12-25", "2026-12-25", ""),
            ("Talk tomorrow morning", "Talk", tomorrow+"T09:00", tomorrow+"T10:00", ""),
            ("Talk tonight", "Talk", today+"T20:00", today+"T21:00", ""),
            ("Talk tomorrow at 8", "Talk", tomorrow+"T08:00", tomorrow+"T09:00", ""),
            ("Talk at 11am at North Hall", "Talk", today+"T11:00", today+"T12:00", "North Hall"),
            ("Talk 23:40", "Talk", today+"T23:40", tomorrow+"T00:40", "")
        ]
        let untouched = ["Office", "Look at houses", "Good at chess", "Meet at least twice", "Laugh at jokes", "Not at all", "Write to a@b.com", "Talk about Monday.com",
                         "Read pages 3-5", "Level 3", "Go to 5", "Check 24/7", "Study midnight blue", "The tomorrow page", "Black Friday", "Sunday Times",
                         "Trip 31 to 32 dec", "Trip 28 to 25 dec", "Talk 3-4:99pm", "Talk at 25:00", "Ask for 3 tickets", "Wait for 0 min", "Call at", "Check @", "Go at once"]
        for (line, title, from, until, place) in cases + untouched.map({ ($0, $0, today, today, "") }) {
            let event = parser.event(line)
            #expect([event.title, event.start.text, event.end.text, event.place] == [title, from, until, place], "\(line)")
        }
        #expect(parser.event("Gym every monday until 5 jan").repeats == .weekly)
        #expect(parser.event("Standup every weekday 10-10:15am until 5 jan").repeats == .weekdays)
        #expect(parser.event("Course every monday for 3 weeks").repeats == .weekly)
        #expect(parser.event("Yoga every day for 2 weeks at 7am").repeats == .daily)
        #expect(parser.event("Class every monday at 1pm for 45 min").repeats == .weekly)
        #expect(parser.event("Walk every friday 4pm until 6pm").repeats == .weekly)
        #expect(parser.event("Walk mon-fri 6am").repeats == .weekdays)
        #expect(parser.event("Walk every weekday at 8am").repeats == .weekdays)
    }
}
