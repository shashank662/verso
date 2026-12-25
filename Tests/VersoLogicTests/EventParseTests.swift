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
            ("Dinner at Mum's on Friday", "Dinner", "2026-12-25", "2026-12-25", "Mum's"),
            ("Lunch at Cafe Zoe tomorrow", "Lunch", tomorrow, tomorrow, "Cafe Zoe"),
            ("Lunch at 1pm at Cafe Zoe tomorrow", "Lunch", tomorrow+"T13:00", tomorrow+"T14:00", "Cafe Zoe"),
            ("Lunch at Cafe Zoe tomorrow 1pm", "Lunch", tomorrow+"T13:00", tomorrow+"T14:00", "Cafe Zoe"),
            ("Lunch at Cafe Zoe at 1pm tomorrow", "Lunch", tomorrow+"T13:00", tomorrow+"T14:00", "Cafe Zoe"),
            ("Lunch 1pm tomorrow at Cafe Zoe for 2 hours", "Lunch", tomorrow+"T13:00", tomorrow+"T15:00", "Cafe Zoe"),
            ("Meet 5 to 6pm at Library tomorrow", "Meet", tomorrow+"T17:00", tomorrow+"T18:00", "Library"),
            ("Dinner at Taj 27 dec", "Dinner", "2026-12-27", "2026-12-27", "Taj"),
            ("Dinner at TGI Friday's tomorrow", "Dinner", tomorrow, tomorrow, "TGI Friday's"),
            ("Lunch at TGI Friday's", "Lunch", today, today, "TGI Friday's"),
            ("Meet Sam at 5th Avenue tomorrow at 6pm", "Meet Sam", tomorrow+"T18:00", tomorrow+"T19:00", "5th Avenue"),
            ("Gig at Studio 54 tomorrow 9pm", "Gig", tomorrow+"T21:00", tomorrow+"T22:00", "Studio 54"),
            ("Yoga at The Morning Room", "Yoga", today, today, "The Morning Room"),
            ("Lunch at Cafe Zoe today", "Lunch", today, today, "Cafe Zoe"),
            ("Talk at Friday Hall monday", "Talk", "2026-12-28", "2026-12-28", "Friday Hall"),
            ("Talk at Main Hall tomorrow morning", "Talk", tomorrow+"T09:00", tomorrow+"T10:00", "Main Hall"),
            ("Talk at Main Hall tomorrow 5 to 6pm", "Talk", tomorrow+"T17:00", tomorrow+"T18:00", "Main Hall"),
            ("Trip at Lake House from friday to sunday", "Trip", "2026-12-25", "2026-12-27", "Lake House"),
            ("Trip at Studio 54 Dec 25 to Dec 27", "Trip", "2026-12-25", "2026-12-27", "Studio 54"),
            ("Talk at Cafe Zoe tomorrow, 1pm", "Talk", tomorrow+"T13:00", tomorrow+"T14:00", "Cafe Zoe"),
            ("Meeting at Cafe Zoe 31 feb", "Meeting", today, today, "Cafe Zoe 31 feb"),
            ("Talk at The 5pm Club tomorrow", "Talk", tomorrow, tomorrow, "The 5pm Club"),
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
            ("Read pages 3-5 tomorrow 6-8pm", "Read pages 3-5", tomorrow+"T18:00", tomorrow+"T20:00", ""),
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
        let recurring: [(String, String, String, String, String, Repeat)] = [
            ("Party at Anna's every friday", "Party", "2026-12-25", "2026-12-25", "Anna's", .weekly),
            ("Class every monday at Library 5 to 6pm until 5 jan", "Class until 5 jan", "2026-12-28T17:00", "2026-12-28T18:00", "Library", .weekly),
            ("Gym every monday until 5 jan", "Gym until 5 jan", "2026-12-28", "2026-12-28", "", .weekly),
            ("Standup every weekday 10-10:15am until 5 jan", "Standup until 5 jan", tomorrow+"T10:00", tomorrow+"T10:15", "", .weekdays),
            ("Course every monday for 3 weeks", "Course for 3 weeks", "2026-12-28", "2026-12-28", "", .weekly),
            ("Yoga every day for 2 weeks at 7am", "Yoga for 2 weeks", tomorrow+"T07:00", tomorrow+"T08:00", "", .daily),
            ("Class every monday at 1pm for 45 min", "Class", "2026-12-28T13:00", "2026-12-28T13:45", "", .weekly),
            ("Walk every friday 4pm until 6pm", "Walk", "2026-12-25T16:00", "2026-12-25T18:00", "", .weekly),
            ("Walk mon-fri 6am", "Walk", tomorrow+"T06:00", tomorrow+"T07:00", "", .weekdays),
            ("Class weekly for 3 weeks", "Class for 3 weeks", today, today, "", .weekly),
            ("Yoga every day for 48 hours", "Yoga for 48 hours", today, today, "", .daily),
            ("Run every day for 3 days until 5 jan", "Run for 3 days until 5 jan", today, today, "", .daily)
        ]
        let untouched = ["Office", "Look at houses", "Good at chess", "Meet at least twice", "Laugh at jokes", "Not at all", "Write to a@b.com", "Talk about Monday.com",
                         "Read pages 3-5", "Level 3", "Go to 5", "Check 24/7", "Study midnight blue", "The tomorrow page", "Black Friday", "Sunday Times",
                         "Trip 31 to 32 dec", "Trip 28 to 25 dec", "Talk 3-4:99pm", "Talk at 25:00", "Ask for 3 tickets", "Wait for 0 min", "Call at", "Check @", "Go at once"]
        let once = cases + untouched.map { ($0, $0, today, today, "") }
        for (line, title, from, until, place, repeats) in once.map({ ($0.0, $0.1, $0.2, $0.3, $0.4, Repeat.never) }) + recurring {
            let event = parser.event(line)
            #expect([event.title, event.start.text, event.end.text, event.place] == [title, from, until, place], "\(line)")
            #expect(event.repeats == repeats, "\(line)")
        }
        #expect(parser.event("Walk every weekday at 8am").repeats == .weekdays)
    }
}
