import Foundation
import Testing
@testable import VersoCore

/// Wednesday morning, 23 December 2026, unless a test says otherwise.
private func parser(at now: String = "2026-12-23 10:00", zone: String = "Asia/Kolkata", locale: String = "en_IN") -> QuickParse {
    let calendar = calendar(zone, locale)
    return QuickParse(now: moment(now, calendar), calendar: calendar, locale: Locale(identifier: locale))
}

@Suite struct Reminders {
    @Test(arguments: [
        ("meeting on monday 4 jan at 10am", "Meeting", "2027-01-04T10:00"),
        ("Exam on Monday, 18 January at 10am", "Exam", "2027-01-18T10:00"),
        ("submit report by friday 8 jan", "Submit report", "2027-01-08"),
        ("Your appointment is on Tuesday, January 5, 2027 at 3:30 PM", "Your appointment is", "2027-01-05T15:30"),
        ("webinar on wed 6 jan 5pm", "Webinar", "2027-01-06T17:00"),
        ("party fri 25/12/26", "Party", "2026-12-25"),
    ])
    func weekdayAndDate(_ text: String, _ title: String, _ date: String) {
        for parsed in [parser().reminder(text), parser().issue(text)] {
            #expect(parsed.title == title)
            #expect(parsed.due?.text == date)
        }
    }

    @Test(arguments: [
        "call the bank on 31st april", "birthday on 29th feb 2027", "renew by 30th feb",
        "call on 31/2 at noon",
        "call on feb 30 at 5pm", "call on 31st of next month at noon", "renew on 32nd at noon",
    ])
    func anImpossibleDateLeavesEvenTheTimeAlone(_ text: String) {
        let p = parser(at: "2027-01-10 10:00")
        #expect(p.reminder(text) == QuickParse.Parsed(title: text))
        #expect(p.issue(text) == QuickParse.Parsed(title: text))
    }

    @Test(arguments: ["fix 24/7 support", "order 1/2 kg", "install 1.2.30"])
    func aNumberInTheTitleDoesNotHideTheTime(_ text: String) {
        let p = parser()
        for parsed in [p.reminder(text + " at 5pm"), p.issue(text + " at 5pm")] {
            #expect(parsed.title.lowercased() == text)
            #expect(parsed.due == due("2026-12-23T17:00"))
        }
    }

    @Test(arguments: ["exam on Tuesday, 18 January at 10am", "file by friday 9 jan", "trip Monday 31 Feb at 6"])
    func conflictingDates(_ text: String) {
        #expect(parser().reminder(text) == QuickParse.Parsed(title: text))
        #expect(parser().issue(text) == QuickParse.Parsed(title: text))
    }

    /// With its type, or the compiler tries out every kind of list.
    private static let written: [(String, String, String)] = [
        ("meeting 24th at 5pm", "Meeting", "2026-12-24T17:00"),
        ("dentist 28th at 11", "Dentist", "2026-12-28T11:00"),
        ("take 1/2 tablet at 9pm", "Take 1/2 tablet", "2026-12-23T21:00"),
        ("mix 1/3 water on 25/12", "Mix 1/3 water", "2026-12-25"),
        ("on 4/3 collect keys", "Collect keys", "2027-03-04"),
        ("5pm 4/3 collect keys", "Collect keys", "2027-03-04T17:00"),
        ("4/3 at 5 collect keys", "Collect keys", "2027-03-04T17:00"),
        ("call mom tomorrow morning 10", "Call mom", "2026-12-24T10:00"),
        ("meet raj today evening 7", "Meet raj", "2026-12-23T19:00"),
        ("practice evening 7", "Practice", "2026-12-23T19:00"),
        ("dinner tonight 9", "Dinner", "2026-12-23T21:00"),
        ("call bob at half past 5pm", "Call bob", "2026-12-23T17:30"),
        ("call bob at 10 past 5pm", "Call bob", "2026-12-23T17:10"),
        ("call at 6 30 pm", "Call", "2026-12-23T18:30"),
        ("train tomorrow at quarter past 7", "Train", "2026-12-24T07:15"),
        ("send monthly report tomorrow", "Send monthly report", "2026-12-24"),
        ("cancel yearly subscription tomorrow at 10", "Cancel yearly subscription", "2026-12-24T10:00"),
        ("submit weekly status report by friday 5pm", "Submit weekly status report", "2026-12-25T17:00"),
        ("read daily news at 8am", "Read daily news", "2026-12-24T08:00"),
        ("call mom tomorrow at 6", "Call mom", "2026-12-24T18:00"),
        ("remind me tomorrow to call the bank", "Call the bank", "2026-12-24"),
        ("remind me to call mom in 5 minutes", "Call mom", "2026-12-23T10:05"),
        ("remind me about the meeting tomorrow", "The meeting", "2026-12-24"),
        ("please remind me at 4 to join the call", "Join the call", "2026-12-23T16:00"),
        ("reminder: pay rent on 5 jan", "Pay rent", "2027-01-05"),
        ("in 20 minutes check the oven", "Check the oven", "2026-12-23T10:20"),
        ("in half an hour", "in half an hour", "2026-12-23T10:30"),
        ("in an hour and a half call bob", "Call bob", "2026-12-23T11:30"),
        ("in 1 hour 30 minutes call bob", "Call bob", "2026-12-23T11:30"),
        ("in 1h30m call bob", "Call bob", "2026-12-23T11:30"),
        ("in 1.5 hours call bob", "Call bob", "2026-12-23T11:30"),
        ("in two hours call bob", "Call bob", "2026-12-23T12:00"),
        ("check oven 20 minutes from now", "Check oven", "2026-12-23T10:20"),
        ("follow up w/ sam in a week", "Follow up w/ sam", "2026-12-30"),
        ("in a couple of days", "in a couple of days", "2026-12-25"),
        ("in 2 days at 5pm call bob", "Call bob", "2026-12-25T17:00"),
        ("in 3 months renew visa", "Renew visa", "2027-03-23"),
        ("submit report by friday 5pm", "Submit report", "2026-12-25T17:00"),
        ("dentist 25 dec 4:30 pm", "Dentist", "2026-12-25T16:30"),
        ("tonight", "tonight", "2026-12-23T20:00"),
        ("next friday", "next friday", "2027-01-01"),
        ("next week", "next week", "2026-12-30"),
        ("return books next month", "Return books", "2027-01-23"),
        ("day after tomorrow", "day after tomorrow", "2026-12-25"),
        ("call mom the day after tomorrow", "Call mom", "2026-12-25"),
        ("17:30", "17:30", "2026-12-23T17:30"),
        ("noon", "noon", "2026-12-23T12:00"),
        ("lunch at 12 noon", "Lunch", "2026-12-23T12:00"),
        ("meeting at noon tomorrow", "Meeting", "2026-12-24T12:00"),
        ("tomorrow: call the bank", "Call the bank", "2026-12-24"),
        ("tomorrow, call the bank", "Call the bank", "2026-12-24"),
        ("friday - call the bank", "Call the bank", "2026-12-25"),
        ("call mom (tomorrow at 6)", "Call mom", "2026-12-24T18:00"),
        ("call mom, tomorrow, about the trip", "Call mom, about the trip", "2026-12-24"),
        ("dentist - tomorrow - bring reports", "Dentist - bring reports", "2026-12-24"),
        ("CALL MOM TOMORROW", "CALL MOM", "2026-12-24"),
        ("call mom tommorow", "Call mom", "2026-12-24"),
        ("party tomorrow🎉", "Party 🎉", "2026-12-24"),
        ("dentist appt friday @ 3", "Dentist appt", "2026-12-25T15:00"),
        ("standup @10:15", "Standup", "2026-12-23T10:15"),
        ("meeting at 10.30", "Meeting", "2026-12-23T10:30"),
        ("doctor on 27/12/26 at 10.30 am", "Doctor", "2026-12-27T10:30"),
        ("Renew insurance on 24/7/2027 at 5pm", "Renew insurance", "2027-07-24T17:00"),
        ("train on 24/7/27", "Train", "2027-07-24"),
        ("train at 17:30 hrs", "Train", "2026-12-23T17:30"),
        ("call bank after 5pm", "Call bank", "2026-12-23T17:00"),
        ("wake me at 5 o'clock", "Wake me", "2026-12-23T17:00"),
        ("call 5 in the evening", "Call", "2026-12-23T17:00"),
        ("9 at night take medicine", "Take medicine", "2026-12-23T21:00"),
        ("movie night friday", "Movie night", "2026-12-25"),
        ("friday night movie", "Movie", "2026-12-25T21:00"),
        ("order night cream tomorrow", "Order night cream", "2026-12-24"),
        ("read book over the weekend", "Read book", "2026-12-26"),
        ("next weekend trip", "Trip", "2027-01-02"),
        ("call bob next week monday", "Call bob", "2026-12-28"),
        ("party friday next week", "Party", "2027-01-01"),
        ("in 2 weeks time call bob", "Call bob", "2027-01-06"),
        ("start diet from monday", "Start diet", "2026-12-28"),
        ("buy gift for sunday and wrap it", "Buy gift and wrap it", "2026-12-27"),
        ("buy groceries for the weekend", "Buy groceries", "2026-12-26"),
        ("order cake for the 25th dec", "Order cake", "2026-12-25"),
        ("tickets for sunday at 5pm", "Tickets", "2026-12-27T17:00"),
        ("pay the 28th of this month", "Pay", "2026-12-28"),
        ("submit on the 28th", "Submit", "2026-12-28"),
        ("mom coming friday", "Mom coming", "2026-12-25"),
        ("coming over this coming friday", "Coming over", "2026-12-25"),
        ("lunch sat 1pm", "Lunch", "2026-12-26T13:00"),
        ("lunch with sam fri", "Lunch with sam", "2026-12-25"),
        ("pay emi 7th", "Pay emi", "2027-01-07"),
        ("pay emi on 5th of next month", "Pay emi", "2027-01-05"),
        ("call mom at 6 about the 9:30 flight", "Call mom about the 9:30 flight", "2026-12-23T18:00"),
        ("tomorrow 5pm discuss meeting at 3", "Discuss meeting at 3", "2026-12-24T17:00"),
        ("discuss sunday plan on friday", "Discuss sunday plan", "2026-12-25"),
        ("buy tickets for 25/12 on 24/12", "Buy tickets for 25/12", "2026-12-24"),
        ("today plan Friday 8 Jan", "Plan Friday 8 Jan", "2026-12-23"),
        ("today get slides ready for friday", "Get slides ready for friday", "2026-12-23"),
        ("deploy v2.3.1 on monday 8pm", "Deploy v2.3.1", "2026-12-28T20:00"),
        ("review PR #123 tomorrow", "Review PR #123", "2026-12-24"),
        ("call 10 people tomorrow", "Call 10 people", "2026-12-24"),
        ("30 min workout at 7am", "30 min workout", "2026-12-24T07:00"),
    ]

    @Test(arguments: written)
    func understands(_ text: String, _ title: String, _ date: String) {
        let parsed = parser().reminder(text)
        #expect(parsed.title == title)
        #expect(parsed.due?.text == date)
        #expect(parsed.repeats == .never)
    }

    @Test(arguments: [
        ("standup every weekday at 10:30am", "Standup", "2026-12-23T10:30", Repeat.weekdays),
        ("standup every weekday at 9", "Standup", "2026-12-24T09:00", .weekdays),
        ("gym mon-fri 6am", "Gym", "2026-12-24T06:00", .weekdays),
        ("gym every monday to friday at 7", "Gym", "2026-12-24T07:00", .weekdays),
        ("rent every year on 18 January", "Rent", "2027-01-18", .yearly(month: 1, day: 18)),
        ("file weekly on monday", "File", "2026-12-28", .weekly),
        ("take pills daily starting tomorrow", "Take pills", "2026-12-24", .daily),
        ("run daily at 6am", "Run", "2026-12-24T06:00", .daily),
        ("pay sip on 10 every month", "Pay sip", "2027-01-10", .monthly(day: 10)),
        ("pay rent every month on 10", "Pay rent", "2027-01-10", .monthly(day: 10)),
        ("pick kids from school every monday", "Pick kids from school", "2026-12-28", .weekly),
        ("every monday from 4 jan swim", "Swim", "2027-01-04", .weekly),
        ("class every monday from 4 jan", "Class", "2027-01-04", .weekly),
        ("class every monday from 4 jan at 10am", "Class", "2027-01-04T10:00", .weekly),
        ("class every day starting 4 jan", "Class", "2027-01-04", .daily),
        ("pay rent on the 1st every month", "Pay rent", "2027-01-01", .monthly(day: 1)),
        ("pay rent on the 1st of every month", "Pay rent", "2027-01-01", .monthly(day: 1)),
        ("pay rent every month on the 1st", "Pay rent", "2027-01-01", .monthly(day: 1)),
        ("pay rent monthly on the 1st", "Pay rent", "2027-01-01", .monthly(day: 1)),
        ("every 5th of the month pay emi", "Pay emi", "2027-01-05", .monthly(day: 5)),
        ("water plants every morning", "Water plants", "2026-12-24T09:00", .daily),
        ("water plants daily", "Water plants", "2026-12-23", .daily),
        ("take pills everyday at 9", "Take pills", "2026-12-24T09:00", .daily),
        ("every day at 9:30pm read", "Read", "2026-12-23T21:30", .daily),
        ("read every night", "Read", "2026-12-23T21:00", .daily),
        ("1:1 with manager every tuesday 4pm", "1:1 with manager", "2026-12-29T16:00", .weekly),
        ("team sync mondays at 10", "Team sync", "2026-12-28T10:00", .weekly),
        ("every wednesday at 9am sync", "Sync", "2026-12-30T09:00", .weekly),
        ("every wednesday at 11am sync", "Sync", "2026-12-23T11:00", .weekly),
        ("mom's bday 14 feb every year", "Mom's bday", "2027-02-14", .yearly(month: 2, day: 14)),
    ])
    func understandsRepeats(_ text: String, _ title: String, _ date: String, _ repeats: Repeat) {
        let parsed = parser().reminder(text)
        #expect(parsed.title == title)
        #expect(parsed.due?.text == date)
        #expect(parsed.repeats == repeats)
    }

    /// Numbers and words that look a bit like dates. Nothing may be found, and nothing may be missing from the title.
    @Test(arguments: [
        "Exams start jan 2nd week", "exams start jan 2nd week at 5pm", "visit 1st week of jan at 7",
        "give 10/10 rating to plumber", "visit 12/3 residency road", "mix 1/3 water", "take 1/2 tablet", "28/12 call mom",
        "pay rent every month end", "meeting first monday of every month", "take vitamin every day till 5 jan", "gym every alternate monday",
        "gym every second monday at 9", "meeting every week on monday and thursday at 9",
        "gym every monday and thursday at 7", "gym every monday, thursday at 7", "class every monday from 5 jan", "water every 2 days at 6",
        "take pills daily at 8 until friday", "class every monday from 31 feb", "class every day from 31 feb", "pay on 32 every month", "meet every month on the first monday",
        "buy 2 shirts", "read chapter 5", "fix bug 404", "sat on the chair", "march to work", "may the force be with you", "update to 5.2", "update to 5.2.26", "pay 500",
        "call 9876543210", "call 1800 202 6161", "second draft", "2 may be enough", "fix 24/7 support", "buy 1/2 kg paneer", "pay 1/2 of the bill", "read page 3/4", "score was 30/40", "party 31/2",
        "call tomorrow morning 99", "call tonight at 15pm",
        "watch clip at 45:30", "mount 10.0.0.0/24", "meet on the 2nd floor", "call bank for the 2nd time", "notes for 10th class", "wait for 3rd party", "look at 3 flats", "meet at 5 star hotel",
        "read https://x.com/2026/12/25", "read https://x.com/today", "fix monday.com integration", "open friday.txt", "read usatoday", "renew india today subscription", "check black friday deals",
        "notes from last monday", "invoice since last friday", "gym every other friday", "on 2nd saturday visit bank", "prepare the friday report", "prepare for tomorrow's meeting", "move demo to friday",
        "reschedule call to 5pm",
        "\"tomorrow\" is a word", "buy midnight blue paint", "buy sun cream", "mon standup notes", "check in 2 hours before flight", "buy everyday shoes", "drink water every hour", "every 2 days water plants",
        "order cake for the 25th dec party", "prepare slides for monday meeting", "prepare slides for tomorrow meeting", "pack for the weekend trip", "prepare for the 2nd interview", "walk march 5 miles",
        "gym 25-30pm", "send 5 invoices by 5", "run today()", "email me@5pm.com", "5", "!", "...",
        // Debatable. The Sunday Times is a newspaper, and leaving it alone keeps its name whole.
        "sunday times subscription",
    ])
    func leavesAlone(_ text: String) {
        let parsed = parser().reminder(text)
        #expect(parsed.title == text)
        #expect(parsed.due == nil)
        #expect(parsed.repeats == .never)
    }

    /// The end of a range has nowhere to go but the title, and the reminder must not wait for it.
    @Test(arguments: [
        ("meeting tomorrow 3-4pm", "Meeting 3-4pm", "2026-12-24T15:00"),
        ("meeting tomorrow 5pm-6pm", "Meeting 5pm-6pm", "2026-12-24T17:00"),
        ("meeting tomorrow from 5 to 6pm", "Meeting from 5 to 6pm", "2026-12-24T17:00"),
        ("meeting tomorrow 11-1pm", "Meeting 11-1pm", "2026-12-24T11:00"),
        ("meeting tomorrow 11:30am to 1pm", "Meeting 11:30am to 1pm", "2026-12-24T11:30"),
        ("meeting tomorrow 14:00-15:30", "Meeting 14:00-15:30", "2026-12-24T14:00"),
        ("trip 25 dec to 2 jan", "trip 25 dec to 2 jan", "2026-12-25"),
        ("leave from monday to friday", "leave from monday to friday", "2026-12-28"),
        ("on leave tomorrow to friday", "on leave tomorrow to friday", "2026-12-24"),
        ("meeting tomorrow 9:00-10:00", "Meeting 9:00-10:00", "2026-12-24T09:00"),
        ("meeting tomorrow 5:00 to 6:00", "Meeting 5:00 to 6:00", "2026-12-24T17:00"),
    ])
    func startsWhereARangeStarts(_ text: String, _ title: String, _ date: String) {
        let parsed = parser().reminder(text)
        #expect(parsed.title == title)
        #expect(parsed.due?.text == date)
    }

    @Test(arguments: [
        ("remind me 10 minutes before 5pm to leave", "Leave", "2026-12-23T16:50"),
        ("remind me 10 minutes before the 5pm meeting", "Meeting", "2026-12-23T16:50"),
        ("a month before 25 mar renew visa", "Renew visa", "2027-02-25"),
        ("half an hour before noon tomorrow call bob", "Call bob", "2026-12-24T11:30"),
        ("remind me 2 days before 28 dec to buy cake", "Buy cake", "2026-12-26"),
        ("book cab the day before 28 dec", "Book cab", "2026-12-27"),
        ("wake up 2 hours before flight", "wake up 2 hours before flight", nil),
        ("remind me an hour before the evening to cook", "Cook", "2026-12-23T17:00"),
    ])
    func ringsAheadOfTime(_ text: String, _ title: String, _ date: String?) {
        let parsed = parser().reminder(text)
        #expect(parsed.title == title)
        #expect(parsed.due?.text == date)
    }

    @Test(arguments: [
        ("submit form 16/17 by 3 jan", "Submit form 16/17", "2027-01-03"),
        ("check 31 june numbers by friday", "Check 31 june numbers", "2027-01-01"),
        ("mark 45 march attendance by friday", "Mark 45 march attendance", "2027-01-01"),
        ("check 31st April and 32 May by friday", "Check 31st April and 32 May", "2027-01-01"),
        ("check 31st april numbers tomorrow", "Check 31st april numbers", "2026-12-26"),
        ("deploy at 5pm on 32 dec", "deploy at 5pm on 32 dec", nil),
        ("renew by 2026-02-30 5pm", "renew by 2026-02-30 5pm", nil),
        ("meet on 5/13 at 5pm", "meet on 5/13 at 5pm", nil),
        ("birthday on 29th feb 2027 at 5pm", "birthday on 29th feb 2027 at 5pm", nil),
        ("submit report 2 days before friday", "Submit report", "2026-12-30"),
        ("send slides an hour before 5pm", "Send slides", "2026-12-25T16:00"),
        ("finish draft a week before 31 jan", "Finish draft", "2027-01-24"),
        ("send slides the day before friday", "Send slides", "2026-12-31"),
        ("party saturday 3rd at 8pm", "party saturday 3rd at 8pm", nil),
        ("party friday 13th", "party friday 13th", nil),
        ("tea sunday 27th", "Tea", "2026-12-27"),
        ("party sunday 3rd at 8pm", "Party", "2027-01-03T20:00"),
        ("party on friday the 1st", "Party", "2027-01-01"),
        ("party monday 1st feb", "Party", "2027-02-01"),
    ])
    func tasksAndRemindersAgree(_ text: String, _ title: String, _ date: String?) {
        let p = parser(at: "2026-12-25 15:20")
        for parsed in [p.issue(text), p.reminder(text)] {
            #expect(parsed.title == title)
            #expect(parsed.due?.text == date)
        }
    }

    @Test(arguments: ["daily", "on weekdays", "mon-fri", "mondays", "weekly", "everyday", "monthly", "annually"])
    func aRepeatingTimeIsNotADeadline(_ repeatWord: String) {
        let p = parser(), text = "yoga \(repeatWord) at 6:30am"
        #expect(p.reminder(text).repeats != .never)
        #expect(p.issue(text) == QuickParse.Parsed(title: text))
    }

    @Test func aWordDescribingTheNewsIsNotARepeat() {
        #expect(parser().issue("read daily news at 8am").due == due("2026-12-24T08:00"))
    }

    @Test func readsDatesTheLocalWay() {
        #expect(parser().reminder("party 3/1").due == due("2027-01-03"))
        #expect(parser(locale: "en_US").reminder("party 3/1").due == due("2027-03-01"))
        #expect(parser(locale: "en_US").reminder("dentist 12/25/2026 4:30 pm").due == due("2026-12-25T16:30"))
        #expect(parser().reminder("party 25/12/27").due == due("2027-12-25"))
        #expect(parser().reminder("party 25-12-2026").due == due("2026-12-25"))
        #expect(parser(locale: "en_US").reminder("party 25/12").title == "party 25/12")
        // Written out, the order is clear everywhere.
        for locale in ["en_IN", "en_US", "en_GB", "ja_JP"] {
            for text in ["party 5 jan", "party jan 5", "party january 5th", "party 5th of january", "party on the 5th of january", "party 2027-01-05", "party 5-jan-2027"] {
                let parsed = parser(locale: locale).reminder(text)
                #expect(parsed.due == due("2027-01-05"), "\(text) in \(locale)")
                #expect(parsed.title == "Party", "\(text) in \(locale)")
            }
        }
    }

    @Test func picksTheNextTimeADateComesRound() {
        #expect(parser().reminder("x 23 dec").due == due("2026-12-23"))
        #expect(parser().reminder("x 22 dec").due == due("2027-12-22"))
        #expect(parser().reminder("x 29 feb").due == due("2028-02-29"))
        #expect(parser(at: "2097-03-01 10:00").reminder("x 29 feb").due == due("2104-02-29"))
        #expect(parser(at: "2027-01-31 10:00").reminder("x on the 30th").due == due("2027-03-30"))
        #expect(parser(at: "2026-12-31 23:59").reminder("x tomorrow").due == due("2027-01-01"))
        #expect(parser(at: "2027-01-31 10:00").reminder("x next month").due == due("2027-02-28"))
        // A monthly reminder uses the last day of a short month, so the first one does as well.
        let rent = parser(at: "2027-02-10 10:00").reminder("rent on the 31st of every month")
        #expect(rent.due == due("2027-02-28"))
        #expect(rent.repeats == .monthly(day: 31))
        // Said on the day itself but too late for the time, it starts with the next one.
        #expect(parser(at: "2027-02-01 10:00").reminder("rent on the 1st of every month at 9am").due == due("2027-03-01T09:00"))
    }

    // MARK: Morning or evening

    @Test func aBareHourIsWhicheverComesNext() {
        for (now, text, expected) in [
            ("08:00", "at 9", "2026-12-23T09:00"), ("09:00", "at 9", "2026-12-23T21:00"), ("10:00", "at 9", "2026-12-23T21:00"), ("21:30", "at 9", "2026-12-24T09:00"),
            ("05:00", "at 6", "2026-12-23T06:00"), ("10:00", "at 6", "2026-12-23T18:00"), ("22:00", "at 6", "2026-12-24T06:00"),
            ("10:00", "at 12", "2026-12-23T12:00"), ("13:00", "at 12", "2026-12-24T00:00"), ("22:00", "at 6:30", "2026-12-24T06:30"),
            ("22:00", "at 09:30", "2026-12-24T09:30"), ("10:00", "at 0:30", "2026-12-24T00:30"), ("22:00", "today at 6", "2026-12-23T18:00"),
        ] { #expect(parser(at: "2026-12-23 " + now).reminder("call " + text).due == due(expected), "\(text) said at \(now)") }
    }

    @Test func anotherDayHasUsualHours() {
        for hour in 1...12 {
            let expected = hour <= 6 ? hour + 12 : hour
            for text in ["call mom tomorrow at \(hour)", "at \(hour) tomorrow call mom", "call mom tomorrow by \(hour)", "call mom tomorrow at \(hour):00", "call mom at \(hour) tomorrow"] {
                #expect(parser().reminder(text).due?.minutes == expected * 60, "\(text)")
            }
        }
        // However late it is, a daily reminder means the same thing.
        for hour in 0...23 {
            let now = String(format: "2026-12-23 %02d:30", hour)
            #expect(parser(at: now).reminder("standup every weekday at 10").due?.minutes == 600, "said at \(now)")
            #expect(parser(at: now).reminder("walk every day at 6").due?.minutes == 1080, "said at \(now)")
        }
    }

    /// "Morning" and "evening" settle it, whatever the time is while typing.
    @Test(arguments: [
        ("tomorrow morning at 6", 360), ("tomorrow morning 6:30", 390), ("tomorrow at 6:30 in the morning", 390), ("tomorrow at 8:30 in the evening", 1230), ("at 8 tomorrow evening", 1200),
        ("every morning at 6", 360), ("every evening at 7", 1140), ("every night at 10", 1320), ("every night at 12", 0), ("every friday morning at 8:30", 510), ("tomorrow afternoon at 12", 720),
        ("tomorrow afternoon at 1", 780),
        ("friday night at 9", 1260), ("tomorrow 6:30 in the morning", 390), ("tomorrow at 9 at night", 1260),
    ])
    func partOfTheDayDecides(_ text: String, _ minutes: Int) {
        for hour in stride(from: 0, through: 23, by: 1) {
            let now = String(format: "2026-12-23 %02d:15", hour)
            let parsed = parser(at: now).reminder("gym " + text)
            #expect(parsed.due?.minutes == minutes, "\(text) said at \(now)")
            #expect(parsed.title == "Gym", "\(text)")
        }
    }

    @Test func smallHoursToday() {
        for text in ["call dad today at 12am", "wish raj today 12 am"] {
            #expect(parser().reminder(text).due == due("2026-12-24T00:00"))
        }
        #expect(parser().reminder("fast ends today 1am").due == due("2026-12-24T01:00"))
        #expect(parser().issue("send today at 04:30").due == due("2026-12-24T04:30"))
        #expect(parser(at: "2026-12-23 00:30").reminder("call today 1am").due == due("2026-12-23T01:00"))
        #expect(parser().reminder("call today 5am").due == due("2026-12-23T05:00"))
        #expect(parser().reminder("call 23 dec 1am").due == due("2026-12-23T01:00"))
    }

    @Test func tonight() {
        for hour in 5...20 { #expect(parser(at: String(format: "2026-12-23 %02d:45", hour)).reminder("call dad tonight at 9").due == due("2026-12-23T21:00")) }
        for text in ["tonight at midnight", "tonight at 12", "tonight 12am", "today at midnight", "at midnight"] { #expect(parser().reminder("call dad " + text).due == due("2026-12-24T00:00"), "\(text)") }
        #expect(parser().reminder("tonight at 1 check the server").due == due("2026-12-24T01:00"))
        #expect(parser(at: "2026-12-23 00:30").reminder("tonight at 1 check the server").due == due("2026-12-23T01:00"))
        // The end of the day, or New Year would be celebrated a day early.
        #expect(parser().reminder("party 31 dec midnight").due == due("2027-01-01T00:00"))
        // Said when its usual hour has gone by, it is an hour away, never already late.
        for minute in stride(from: 20 * 60, to: 24 * 60, by: 7) {
            let p = parser(at: String(format: "2026-12-23 %02d:%02d", minute / 60, minute % 60))
            let date = p.reminder("take out the trash tonight").due!.date(calendar: p.calendar)
            #expect(date == p.now + 3600)
        }
    }

    @Test func thisAfternoonIsToday() {
        #expect(parser(at: "2026-12-23 10:00").reminder("call bob this afternoon").due == due("2026-12-23T14:00"))
        #expect(parser(at: "2026-12-23 14:30").reminder("call bob this afternoon").due == due("2026-12-23T15:30"))
        #expect(parser(at: "2026-12-23 19:30").reminder("today evening call bob").due == due("2026-12-23T20:30"))
        #expect(parser(at: "2026-12-23 19:30").reminder("call bob in the evening").due == due("2026-12-24T18:00"))
        #expect(parser(at: "2026-12-23 11:20").reminder("call bob this morning").due == due("2026-12-23T12:20"))
        #expect(parser(at: "2026-12-23 15:00").reminder("call bob this morning").due == due("2026-12-24T09:00"))
    }

    @Test func theWeekendIsNow() {
        #expect(parser(at: "2026-12-25 10:00").reminder("clean garage this weekend").due == due("2026-12-26"))
        #expect(parser(at: "2026-12-26 10:00").reminder("clean garage this weekend").due == due("2026-12-26"))
        #expect(parser(at: "2026-12-27 10:00").reminder("clean garage this weekend").due == due("2026-12-27"))
    }

    /// In India the system only counts Sunday as weekend, in Egypt Friday and Saturday. A weekday is Monday to Friday all the same.
    @Test(arguments: ["en_IN", "en_US", "ar_EG"])
    func weekdaysAreMondayToFriday(_ locale: String) {
        for day in 21...27 {    // Monday to Sunday
            let p = parser(at: "2026-12-\(day) 08:00", locale: locale)
            let expected = day <= 25 ? "2026-12-\(day)T10:30" : "2026-12-28T10:30"
            #expect(p.reminder("standup every weekday at 10:30am").due == due(expected), "\(locale), said on the \(day)th")
        }
    }

    @Test func neverRingsTooSoonAfterRounding() {
        for second in 0..<60 {
            let p = parser(at: String(format: "2026-12-23 10:00:%02d", second))
            let wait = p.reminder("in 1 minute check the oven").due!.date(calendar: p.calendar).timeIntervalSince(p.now)
            #expect((30...90).contains(wait), "\(wait) s when said at second \(second)")
        }
    }
}

@Suite struct Tasks {
    @Test(arguments: [
        ("Fix login !high #auth by friday", "Fix login", "2026-12-25"),
        ("Ship it friday", "Ship it", "2026-12-25"),
        ("Ship it friday 5pm", "Ship it", "2026-12-25T17:00"),
        ("Ship it friday at 5pm", "Ship it", "2026-12-25T17:00"),
        ("Ship it 24th at 5pm", "Ship it", "2026-12-24T17:00"),
        ("Ship it tomorrow morning 10", "Ship it", "2026-12-24T10:00"),
        ("Ship it by tonight 9", "Ship it", "2026-12-23T21:00"),
        ("Ship it at half past 5pm", "Ship it", "2026-12-23T17:30"),
        ("Ship it tomorrow morning", "Ship it", "2026-12-24T09:00"),
        ("Ship it 25 dec 4:30pm", "Ship it", "2026-12-25T16:30"),
        ("Ship it fri", "Ship it", "2026-12-25"),
        ("Ship it (by friday)", "Ship it", "2026-12-25"),
        ("Ship it friday #release at 5pm", "Ship it", "2026-12-25T17:00"),
        ("Ship it friday !high #release", "Ship it", "2026-12-25"),
        ("Fix login by friday, then deploy", "Fix login, then deploy", "2026-12-25"),
        ("Fix login by friday.", "Fix login.", "2026-12-25"),
        ("Fix it by 5pm", "Fix it", "2026-12-23T17:00"),
        ("Ship it tomorrow by 6pm", "Ship it", "2026-12-24T18:00"),
        ("Ship it friday by 6pm and tell QA", "Ship it and tell QA", "2026-12-25T18:00"),
        ("Ship it by 6pm on friday and tell QA", "Ship it and tell QA", "2026-12-25T18:00"),
        ("Show friday banner by 6pm", "Show friday banner", "2026-12-23T18:00"),
        ("Fix it by tonight", "Fix it", "2026-12-23T20:00"),
        ("Fix it in 2 weeks", "Fix it", "2027-01-06"),
        ("Submit report due friday", "Submit report", "2026-12-25"),
        ("Add night mode by friday", "Add night mode", "2026-12-25"),
        ("bug: page shows 10:30 by friday", "Page shows 10:30", "2026-12-25"),
        ("Migrate DB before 31st march", "Migrate DB", "2027-03-31"),
        ("Call client at 5pm friday", "Call client", "2026-12-25T17:00"),
        ("Send job at 5pm", "Send job", "2026-12-23T17:00"),
    ])
    func dueWhenItSaysByOrEndsWithTheDate(_ text: String, _ title: String, _ date: String) {
        let parsed = parser().issue(text)
        #expect(parsed.title == title)
        #expect(parsed.due?.text == date)
    }

    @Test(arguments: [
        "Gym every monday and thursday at 7", "Class every monday from 4 jan", "Take vitamin every day till 5 jan", "Standup every weekday at 10:30am",
        "Fix the tomorrow page", "Show banner on friday for all users", "Crash from friday build", "Standup at 9 fails to load", "Show due today badge", "Back up database every night", "Sync data every friday",
        "Email digest every week", "Login blocked by 3rd party cookies", "Session expires after 30 minutes of inactivity", "Session expires in 30 minutes", "Retry failed jobs after 5 minutes",
        "Standup moved to 10:30",
        "Reschedule demo to monday", "Regression since friday", "Render the sun", "Fix layout at 320px", "Reduce size by 10%", "Handle 31/2", "Release 24/7 support page", "Set width !important", "upgrade to 5.2.26",
    ])
    func notDueWhenADayIsOnlyMentioned(_ text: String) {
        let parsed = parser().issue(text)
        #expect(parsed.title == text)
        #expect(parsed.due == nil)
    }

    @Test(arguments: [
        ("bug: crash on launch", "Crash on launch", IssueKind.bug, Priority.medium), ("Story: export to CSV !low", "Export to CSV", .story, .low), ("TASK : write docs", "Write docs", .task, .medium),
        ("#auth bug: login fails", "Login fails", .bug, .medium), ("bug bounty program", "bug bounty program", .task, .medium), ("server down !!!", "Server down", .task, .urgent),
        ("fix this !!", "Fix this", .task, .high),
        ("!urgent server down", "Server down", .task, .urgent), ("Fix !med thing", "Fix thing", .task, .medium), ("Wow!! great", "Wow!! great", .task, .medium), ("task: ", "task:", .task, .medium),
        ("!high", "!high", .task, .high),
    ])
    func kindAndPriority(_ text: String, _ title: String, _ kind: IssueKind, _ priority: Priority) {
        let parsed = parser().issue(text)
        #expect(parsed.title == title)
        #expect(parsed.kind == kind)
        #expect(parsed.priority == priority)
    }
}

@Suite struct Labels {
    @Test func goAtTheEndsAndLeaveTheirWordInTheMiddle() {
        for (text, title, labels) in [
            ("buy milk #work", "Buy milk", ["work"]), ("#work buy milk", "Buy milk", ["work"]), ("#a #b buy milk #c", "Buy milk", ["a", "b", "c"]), ("try #swift here", "try swift here", ["swift"]),
            ("buy milk #work.", "Buy milk.", ["work"]), ("#work, call bob", "Call bob", ["work"]), ("#mom's birthday", "mom's birthday", ["mom"]), ("use #node.js", "use node.js", ["node"]),
            ("#Work and #work", "And", ["work"]),
            ("#work-life balance", "Balance", ["work-life"]), ("#घर call mom", "Call mom", ["घर"]), ("fix tests #e2e #b2b", "Fix tests", ["e2e", "b2b"]), ("one\n#work\ntwo", "one\nwork\ntwo", ["work"]),
            ("one\n\ntwo\n#work", "One\n\ntwo", ["work"]),
        ] {
            let parsed = parser().idea(text)
            #expect(parsed.title == title, "\(text)")
            #expect(parsed.labels == labels, "\(text)")
        }
    }

    /// What counts is what is left once dates and priorities are gone.
    @Test func dontCountAsTheMiddleNextToADate() {
        let task = parser().issue("Fix login !high #auth by friday")
        #expect((task.title, task.labels, task.priority, task.due) == ("Fix login", ["auth"], .high, due("2026-12-25")))
        let reminder = parser().reminder("call mom #family tomorrow at 6")
        #expect((reminder.title, reminder.labels, reminder.due) == ("Call mom", ["family"], due("2026-12-24T18:00")))
        #expect(parser().reminder("tomorrow #work call bob").title == "Call bob")
        #expect(parser().reminder("#work tomorrow to call bob").title == "Call bob")
        #expect(parser().reminder("call mom at #family 6 tomorrow").labels == ["family"])
        #expect(parser().issue("!high #auth Fix login by friday").title == "Fix login")
        #expect(parser().issue("Fix #login page by friday").title == "Fix login page")
        #expect(parser().reminder("try #swift here tomorrow").title == "Try swift here")
    }

    /// A task has no repeat. Its schedule stays in the title, but one that is only mentioned doesn't cost it its deadline.
    @Test func aRepeatInATask() {
        for text in ["standup every weekday at 10:30am", "pay rent every month on the 1st", "rent on the 1st of every month at 9am", "gym every monday to friday at 7", "gym every monday and thursday at 7",
                     "gym every alternate monday", "every day at 8 till friday drink water", "class every monday from 4 jan at 10am", "water plants every 2 days at 6", "take vitamin every day till 5 jan",
                     "visit first monday of every month at 7", "rent every year on 18 January"] {
            let task = parser().issue(text)
            #expect(task.due == nil && task.title == text, "\(text) → \(task.title), \(task.due?.text ?? "never")")
        }
        for (text, title) in [("check that every day adds up by friday", "Check that every day adds up"), ("Fix every week view and each month page by friday", "Fix every week view and each month page"),
                              ("each morning report looks wrong, due friday", "Each morning report looks wrong")] {
            let task = parser().issue(text)
            #expect(task.due == due("2026-12-25") && task.title == title, "\(text) → \(task.title), \(task.due?.text ?? "never")")
        }
    }

    @Test(arguments: ["C# is nice", "issue #123", "colour #ff8800 is wrong", "colour #fff", "#FF880080", "see https://x.com/a#section", "a#b", "(#work)", "# heading", "#", "##", "#-", "#_x"])
    func areNotJustAnyHash(_ text: String) {
        #expect(parser().idea(text) == QuickParse.Parsed(title: text))
        #expect(parser().issue(text).labels.isEmpty)
        #expect(parser().reminder(text).labels.isEmpty)
    }

    @Test func areNeverReadAsDates() {
        let parsed = parser().reminder("plan #friday release")
        #expect(parsed.due == nil)
        #expect(parsed.title == "plan friday release")
        #expect(parsed.labels == ["friday"])
    }
}

@Suite struct Titles {
    /// An idea is kept as typed. Only labels are taken out.
    @Test(arguments: [
        "add .env support", "what if ... we did ?", "let x = 5;", "first\n\n  - second\n      - third\n\nlast", "a  b\t\tc", "call mom tomorrow at 6", "line\r\nline", "iPhone", "\u{202E}rtl",
    ])
    func ideasStayAsTyped(_ text: String) { #expect(parser().idea(text) == QuickParse.Parsed(title: text)) }

    @Test func keepTheirOwnSpelling() {
        #expect(parser().reminder("add .env to gitignore tomorrow").title == "Add .env to gitignore")
        #expect(parser().reminder("run ./build.sh tomorrow").title == "Run ./build.sh")
        #expect(parser().reminder("tomorrow .env cleanup").title == ".env cleanup")
        #expect(parser().reminder("iPhone case tomorrow").title == "iPhone case")
        #expect(parser().reminder("https://zoom.us/j/123 tomorrow at 5").title == "https://zoom.us/j/123")
        #expect(parser().reminder("to-do list review tomorrow").title == "To-do list review")
        #expect(parser().reminder("that book tomorrow").title == "That book")
        #expect(parser().reminder("émilie anrufen tomorrow").title == "Émilie anrufen")
    }

    @Test func keepTheirLines() {
        #expect(parser().reminder("call mom\ntomorrow at 6\nabout the trip").title == "Call mom\nabout the trip")
        #expect(parser().reminder("call mom tomorrow\nabout the trip").title == "Call mom\nabout the trip")
        #expect(parser().reminder("call mom\r\nabout the trip tomorrow").title == "Call mom\r\nabout the trip")
    }

    /// When everything was understood there is nothing left for a title, so it is what was typed.
    @Test func areNeverEmpty() {
        for text in ["#work", "#work #home", "a", "9"] { #expect(parser().idea(text).title == text) }
        for text in ["#work", "tomorrow", "tomorrow #work", "remind me", "remind me to", "remind me tomorrow", "in 5 minutes", "5pm", "at 5", "to", "every day", "friday 6"] { #expect(parser().reminder(text).title == text) }
        #expect(parser().reminder("112 tomorrow").title == "112")
        #expect(parser().idea("9876543210 #raj").title == "9876543210")
        for text in ["#work", "tomorrow", "by tomorrow #work", "bug:", "!high", "bug: !high #work by friday", "at 5"] { #expect(parser().issue(text).title == text) }
    }
}

/// Titles, days and times in every order, so that no combination depends on having been thought of.
@Suite struct EveryOrder {
    static let days = [
        ("tomorrow", "2026-12-24"), ("today", "2026-12-23"), ("day after tomorrow", "2026-12-25"), ("the day after tomorrow", "2026-12-25"), ("friday", "2026-12-25"), ("on friday", "2026-12-25"),
        ("by friday", "2026-12-25"), ("this friday", "2026-12-25"),
        ("next friday", "2027-01-01"), ("on fri", "2026-12-25"), ("28 dec", "2026-12-28"), ("on dec 28th", "2026-12-28"), ("on the 28th", "2026-12-28"), ("28/12", "2026-12-28"), ("28/12/26", "2026-12-28"), ("on 28/12/2026", "2026-12-28"),
        ("2026-12-28", "2026-12-28"), ("in 3 days", "2026-12-26"), ("next week", "2026-12-30"),
    ]
    static let times: [(String, Int?)] = [
        ("", nil), ("at 5pm", 1020), ("5pm", 1020), ("5:30 pm", 1050), ("at 17:30", 1050), ("17:30", 1050), ("at 10.30am", 630), ("by 6 pm", 1080), ("before 11 a.m.", 660), ("at noon", 720), ("at 5 o'clock", 1020),
        ("around 11:45 am", 705), ("at 4", 960), ("@ 4", 960), ("in the evening", 1080),
    ]
    static let titles = ["call mom", "buy 2 shirts", "fix bug 404", "pay ₹500 to raj", "read chapter 5 of dune", "book table for 4", "submit v2.3 to QA"]

    @Test(arguments: days)
    func meansTheSame(_ day: String, _ date: String) {
        let p = parser()
        for (i, (time, minutes)) in Self.times.enumerated() {
            for title in [Self.titles[i % 7], Self.titles[(i + 3) % 7]] {
                var expected = due(date)
                expected.minutes = minutes
                let name = title.prefix(1).uppercased() + title.dropFirst()
                for parts in [[title, day, time], [title, time, day], [day, time, title], [day, title, time], [time, day, title], [time, title, day]] {
                    for gap in [" ", ", "] {
                        let text = parts.filter { !$0.isEmpty }.joined(separator: gap)
                        // A yearless fraction followed by the title needs a time directly beside it.
                        if day == "28/12", text.hasPrefix(day + gap + title) {
                            let parsed = p.reminder(text)
                            #expect(parsed.title == day + gap + title)
                            #expect(parsed.due == p.reminder(title + gap + time).due)
                            continue
                        }
                        let parsed = p.reminder(text)
                        #expect(parsed.due == expected && parsed.title == name, "\(text) → \(parsed.title), \(parsed.due?.text ?? "never")")
                    }
                }
                // A task has to end with it. "Page shows 10:30 by friday" is only due on friday, so there the time has to come second.
                for text in ["\(title) \(day) \(time)"] + (day.hasPrefix("by") || time.hasPrefix("in") ? [] : ["\(title) \(time) \(day)"]) {
                    let parsed = p.issue(text)
                    #expect(parsed.due == expected && parsed.title == name, "task: \(text) → \(parsed.title), \(parsed.due?.text ?? "never")")
                }
            }
        }
    }
}

@Suite struct ParserUnderStress {
    /// Random mixtures of words the parser knows and text that breaks parsers.
    @Test(arguments: 0..<16)
    func survivesAnything(_ seed: Int) {
        var random = Seeded(seed)
        for _ in 0..<150 {
            let text = Nasty.text(&random)
            let calendar = calendar(random.pick(["Asia/Kolkata", "America/New_York", "Australia/Lord_Howe", "Africa/Cairo"]), random.pick(["en_IN", "en_US", "ar_EG", "ja_JP"]))
            let p = QuickParse(now: Date(timeIntervalSince1970: Double(random.number(1_700_000_000...1_900_000_000))), calendar: calendar, locale: calendar.locale!)
            let typed = text.filter { $0.isLetter || $0.isNumber }
            for parsed in [p.idea(text), p.reminder(text), p.issue(text)] {
                let title = parsed.title.filter { $0.isLetter || $0.isNumber }
                #expect(title.isEmpty == typed.isEmpty, "\(text.debugDescription) became \(parsed.title.debugDescription)")
                #expect(isSubsequence(title.lowercased(), of: typed.lowercased()), "\(text.debugDescription) became \(parsed.title.debugDescription)")
                if let due = parsed.due {
                    #expect(Due(text: due.text) == due, "\(text.debugDescription) is due \(due)")
                    #expect(parsed.repeats == .never || !due.isLate(at: p.now, calendar: calendar), "\(text.debugDescription) repeats from \(due)")
                } else { #expect(parsed.repeats == .never) }
                #expect(Repeat(text: parsed.repeats.text) == parsed.repeats)
                #expect(parsed.labels == Store.cleanLabels(parsed.labels))
            }
        }
    }

    private func isSubsequence(_ short: String, of long: String) -> Bool {
        var rest = Substring(long)
        for c in short {
            guard let i = rest.firstIndex(of: c) else { return false }
            rest = rest[rest.index(after: i)...]
        }
        return true
    }

    /// Without labels, an idea comes back exactly as it was typed.
    @Test func neverChangesAnIdea() {
        var random = Seeded(99)
        for _ in 0..<500 {
            let text = Nasty.text(&random).filter { !"#\u{1}\u{2}\u{3}".contains($0) }
            #expect(parser().idea(text).title == text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Each of these made an earlier version hang, or is built to.
    @Test(arguments: [
        "for ", "by ", "due by this ", "every ", "tomorrow ", "today.", "#abc ", "#a#", "# ", "!", " !", "1", "1/", "12:", "9 ", "at 9 ", "at ", "in 5 ", "(", "(tomorrow) ", "-", " ", "\t", "\n", ",", "\u{301}",
        "👨‍👩‍👧‍👦", "to ", "mon to ", "3-", "a", "#mom's ", "tomorrow -", "remind me ",
    ])
    func staysQuick(_ piece: String) {
        let text = String(repeating: piece, count: 20_000 / piece.utf8.count)
        expectQuick { _ = parser().idea(text) }
        expectQuick { _ = parser().reminder(text + "x") }
        expectQuick { _ = parser().issue("x" + text) }
        expectQuick { _ = parser().event("x" + text) }
    }

    @Test func readsTheEndsOfALongPaste() {
        let p = QuickParse(now: moment("2026-12-23 10:00"), calendar: calendar(), people: ["Anna Berg"])
        let middle = "details  #inside @other by monday\n" + String(repeating: "more details\n", count: 100)
        let pasted = "check #top\n" + middle + "last line @anna #end by friday"
        let task = p.issue(pasted)
        #expect(task.title == "Check top\n" + middle + "last line")
        #expect(task.person == "Anna Berg" && task.labels == ["top", "end"] && task.due == due("2026-12-25"))
        #expect(p.issue("check by friday\n" + middle + "last line").due == due("2026-12-25"))
        #expect(p.reminder(pasted).due == due("2026-12-25"))
        #expect(p.idea(pasted).labels == ["top", "end"])
        expectQuick {
            let event = p.event("meet\n" + middle + "last line friday 1pm at Library")
            #expect(event.title == "Meet\n" + middle + "last line")
            #expect(event.place == "Library" && event.start == due("2026-12-25T13:00"))
        }
        let uninterrupted = String(repeating: "a", count: 48_000)
        #expect(p.issue(uninterrupted).title == uninterrupted)
        let short = "check\n" + String(repeating: "a", count: 220) + " @anna #inside by friday " + String(repeating: "b", count: 220)
        let parsed = p.issue(short)
        #expect(parsed.labels == ["inside"] && parsed.person == "Anna Berg" && parsed.due == due("2026-12-25"))
    }

    @Test func pastingMoreTextCostsAtMostProportionallyMoreTime() {
        let p = parser(), clock = ContinuousClock()
        func fastest(_ count: Int) -> Duration {
            let text = String(repeating: "every day ", count: count)
            // Leave out the first call (compiling patterns) and pauses while other tests are running.
            _ = p.issue(text)
            return (0..<3).map { _ in clock.measure { _ = p.issue(text) } }.min() ?? .zero
        }
        let short = fastest(400), long = fastest(4800)
        #expect(long <= short * 12)
    }

    @Test func takesALongPaste() {
        let line = "The quick brown fox jumps over the lazy dog, then calls mom tomorrow about the #garden project.\n"
        let text = String(repeating: line, count: 200_000 / line.utf8.count)
        var parsed: QuickParse.Parsed?
        expectQuick { parsed = parser().idea(text) }
        #expect(parsed?.labels == ["garden"])
        #expect(parsed?.title.split(separator: "\n").count == text.split(separator: "\n").count)
    }
}
