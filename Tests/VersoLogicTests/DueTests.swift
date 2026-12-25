import Foundation
import Testing
@testable import VersoCore

@Suite struct DueText {
    @Test func comesBackTheSame() {
        for minute in 0..<1440 { #expect(due(Due(year: 2026, month: 12, day: 24, minutes: minute).text).minutes == minute) }
        var random = Seeded(1), day = Due(year: 2019, month: 12, day: 28)
        for _ in 0..<800 {
            day = day.adding(days: random.number(1...20), calendar: calendar())
            day.minutes = random.oneIn(3) ? nil : random.number(0...1439)
            #expect(Due(text: day.text) == day)
        }
        #expect(Due(year: 2026, month: 1, day: 5).text == "2026-01-05")
        #expect(Due(year: 2026, month: 1, day: 5, minutes: 65).text == "2026-01-05T01:05")
        #expect(due("2026-1-5") == Due(year: 2026, month: 1, day: 5))
        #expect(due("2026-12-24T17:00:00") == Due(year: 2026, month: 12, day: 24, minutes: 1020))
        #expect(due("2028-02-29").day == 29)
    }

    @Test(arguments: [
        "", " ", "T", "T09:00", "tomorrow", "2026", "2026-12", "2026-12-24T", "2026-12-24T9", "2026-12-24T17:xx:00", "2026-12-24T17", "2026-12-24T17:30Z", "2026-12-24 17:30", " 2026-12-24", "2026-12-24T24:00",
        "2026-12-24T12:60", "2026-12-24T-1:00",
        "2026-12-xx-24", "2026-00-10", "2026-13-01", "2026-12-00", "2026-12-32", "2026-02-29", "2026-02-30", "2026-04-31", "-2026-12-24", "2026-+1-05", "26-12-24", "99999999999999999999-01-01",
        "2026-12-24T17:30T18:30", "２０２６-12-24", "2026-12-24\u{0}",
    ])
    func rejectsWhatIsNoDate(_ text: String) { #expect(Due(text: text) == nil) }

    @Test func survivesAnything() {
        var random = Seeded(2)
        for _ in 0..<3000 {
            let text = random.oneIn(2) ? Nasty.text(&random, pieces: 0...4) : String((0..<random.number(0...20)).map { _ in random.pick(Array("0123456789-T: ")) })
            if let due = Due(text: text) { #expect(Due(text: due.text) == due) }
            #expect(Repeat(text: Repeat(text: text).text) == Repeat(text: text))
        }
    }
}

@Suite struct DueMoments {
    @Test func skippedTimesRingWhenTheClockHasMoved() {
        let newYork = calendar("America/New_York", "en_US")    // 2:00 → 3:00 on 14 March 2027
        for (text, expected) in [("01:59", "01:59"), ("02:00", "03:00"), ("02:30", "03:00"), ("02:59", "03:00"), ("03:00", "03:00"), ("03:01", "03:01")] {
            #expect(wall(due("2027-03-14T" + text).date(calendar: newYork), newYork) == "2027-03-14 \(expected):00")
        }
        let lordHowe = calendar("Australia/Lord_Howe", "en_AU")    // 2:00 → 2:30 on 3 October 2027
        for (text, expected) in [("01:59", "01:59"), ("02:00", "02:30"), ("02:15", "02:30"), ("02:30", "02:30"), ("02:31", "02:31")] {
            #expect(wall(due("2027-10-03T" + text).date(calendar: lordHowe), lordHowe) == "2027-10-03 \(expected):00")
        }
        let cairo = calendar("Africa/Cairo")    // 0:00 → 1:00 on 30 April 2027
        #expect(wall(due("2027-04-30T00:00").date(calendar: cairo), cairo) == "2027-04-30 01:00:00")
    }

    @Test func repeatedTimesRingTheFirstTime() {
        let newYork = calendar("America/New_York", "en_US")    // 2:00 → 1:00 on 7 November 2027
        let first = due("2027-11-07T01:30").date(calendar: newYork)
        #expect(newYork.timeZone.isDaylightSavingTime(for: first))
        #expect(due("2027-11-07T02:00").date(calendar: newYork).timeIntervalSince(first) == 90 * 60)
        let lordHowe = calendar("Australia/Lord_Howe", "en_AU")    // 2:00 → 1:30 on 4 April 2027
        #expect(due("2027-04-04T02:00").date(calendar: lordHowe).timeIntervalSince(due("2027-04-04T01:45").date(calendar: lordHowe)) == 45 * 60)
    }

    /// Around every clock change of three years, against the answer found by simply walking through the day.
    @Test(arguments: ["America/New_York", "Australia/Lord_Howe", "Africa/Cairo", "Asia/Beirut", "America/Havana", "America/Santiago", "Europe/London",
                      "Europe/Dublin", "Africa/Casablanca", "Antarctica/Troll", "America/St_Johns", "Pacific/Chatham", "Asia/Tehran", "Asia/Kolkata"])
    func matchesAWalkThroughTheDay(_ zone: String) {
        let calendar = calendar(zone)
        var change = moment("2026-01-01 00:00", calendar)
        while let next = calendar.timeZone.nextDaylightSavingTimeTransition(after: change), next < moment("2029-01-01 00:00", calendar) {
            change = next
            for near in [-7200.0, 7200] {
                let day = Due(change + near, hasTime: false, calendar: calendar)
                let start = day.startOfDay(calendar: calendar)
                // What the clock shows in each of the minutes from the start of the day, one hour past its end.
                let shown = (0..<25 * 60).map { minute -> (date: Date, minutes: Int)? in
                    let date = start + Double(minute) * 60, c = calendar.dateComponents([.day, .hour, .minute], from: date)
                    return c.day == day.day ? (date, c.hour! * 60 + c.minute!) : nil
                }
                for asked in stride(from: 0, to: 360, by: 5) {
                    guard let expected = shown.first(where: { $0.map { $0.minutes >= asked } ?? false }), let expected else { continue }
                    #expect(Due(year: day.year, month: day.month, day: day.day, minutes: asked).date(calendar: calendar) == expected.date, "\(day.text) at \(asked) min in \(zone)")
                }
            }
        }
    }

    /// In every time zone there is: a day is a day long, whatever happens at midnight.
    @Test func countsDaysEverywhere() {
        var random = Seeded(3)
        for zone in TimeZone.knownTimeZoneIdentifiers {
            let calendar = calendar(zone)
            var days = (0..<3).map { _ in Due(year: random.number(2025...2035), month: random.number(1...12), day: random.number(1...28), minutes: random.number(0...1439)) }
            if let change = calendar.timeZone.nextDaylightSavingTimeTransition(after: Date(timeIntervalSince1970: 1_800_000_000)) { days.append(Due(change, hasTime: true, calendar: calendar)) }
            for day in days {
                #expect(Due(day.date(calendar: calendar), hasTime: false, calendar: calendar).text == day.text.prefix(10), "\(day.text) in \(zone)")
                for n in [-366, -31, -2, -1, 0, 1, 2, 6, 7, 40, 365] {
                    let other = day.adding(days: n, calendar: calendar)
                    #expect(other.daysAway(from: day.date(calendar: calendar), calendar: calendar) == n, "\(n) days from \(day.text) in \(zone)")
                    #expect(other.minutes == day.minutes)
                }
            }
        }
    }

    @Test func leapDaysAndYearEnds() {
        let c = calendar()
        #expect(due("2028-02-28").adding(days: 1, calendar: c) == due("2028-02-29"))
        #expect(due("2028-02-29T08:00").adding(days: 1, calendar: c) == due("2028-03-01T08:00"))
        #expect(due("2027-02-28").adding(days: 1, calendar: c) == due("2027-03-01"))
        #expect(due("2026-12-31").adding(days: 1, calendar: c) == due("2027-01-01"))
        #expect(due("2027-01-01").adding(days: -1, calendar: c) == due("2026-12-31"))
        #expect(due("2028-02-29").adding(days: 1461, calendar: c) == due("2032-02-29"))
    }

    @Test func sortsLikeTheClock() {
        var random = Seeded(4)
        let c = calendar(), dues = (0..<400).map { _ in Due(year: 2026, month: 12, day: random.number(20...23), minutes: random.oneIn(4) ? nil : random.pick([0, 539, 540, 541, 1439])) }
        for (a, b) in zip(dues, dues.dropFirst()) {
            if a.date(calendar: c) != b.date(calendar: c) { #expect((a < b) == (a.date(calendar: c) < b.date(calendar: c))) }
            // Exactly one of the three, or sorting is not reliable.
            #expect([a < b, a == b, b < a].count { $0 } == 1, "\(a.text) and \(b.text)")
        }
    }

    @Test func aDayWithoutATimeIsLateOnceItIsOver() {
        let c = calendar()
        #expect(!due("2026-12-23").isLate(at: moment("2026-12-23 00:00"), calendar: c))
        #expect(!due("2026-12-23").isLate(at: moment("2026-12-23 23:59:59"), calendar: c))
        #expect(due("2026-12-23").isLate(at: moment("2026-12-24 00:00"), calendar: c))
        #expect(!due("2026-12-23T10:00").isLate(at: moment("2026-12-23 09:59:59"), calendar: c))
        #expect(due("2026-12-23T10:00").isLate(at: moment("2026-12-23 10:00"), calendar: c))
    }
}

@Suite struct DueLabels {
    private func label(_ text: String, at now: String, _ locale: String = "en_IN", zone: String = "Asia/Kolkata") -> String {
        let calendar = calendar(zone, locale)
        // Which space and which case "pm" has is up to the system.
        return due(text).label(now: moment(now, calendar), calendar: calendar, locale: Locale(identifier: locale)).replacing("\u{202F}", with: " ").replacing("\u{A0}", with: " ").replacing("AM", with: "am").replacing("PM", with: "pm")
    }

    @Test(arguments: [
        ("2026-12-23T09:59", "Late by 1 min"), ("2026-12-23T10:00", "Due now"), ("2026-12-23T09:25", "Late by 35 min"), ("2026-12-23T09:01", "Late by 59 min"), ("2026-12-23T09:00", "Late by 1 hr"),
        ("2026-12-23T07:01", "Late by 2 hr"),
        ("2026-12-22T23:50", "Late by 10 hr"), ("2026-12-22T10:01", "Late by 23 hr"), ("2026-12-22T10:00", "Late by 1 day"), ("2026-12-21T10:00", "Late by 2 days"), ("2026-12-21T09:00", "Late by 2 days"),
        ("2026-12-22", "Late by 1 day"), ("2026-12-21", "Late by 2 days"), ("2025-12-23", "Late by 365 days"),
        ("2026-12-23", "Today"), ("2026-12-23T17:00", "Today, 5:00 pm"), ("2026-12-24", "Tomorrow"), ("2026-12-24T00:00", "Tomorrow, 12:00 am"), ("2026-12-25T09:00", "Fri, 9:00 am"), ("2026-12-29", "Tue"),
        ("2026-12-30", "30 Dec"), ("2027-01-12", "12 Jan 2027"),
    ])
    func onAWednesdayMorning(_ text: String, _ expected: String) { #expect(label(text, at: "2026-12-23 10:00") == expected) }

    @Test func tenPastMidnightIsNotADayLate() {
        #expect(label("2026-12-22T23:50", at: "2026-12-23 00:10") == "Late by 20 min")
        #expect(label("2026-12-31T23:59", at: "2027-01-01 00:00") == "Late by 1 min")
        #expect(label("2026-12-22", at: "2026-12-23 00:10") == "Late by 1 day")
        #expect(label("2026-12-23T10:00", at: "2026-12-23 10:00:59") == "Due now")
    }

    @Test func aDayIsADayWhenTheClockChanges() {
        #expect(label("2027-03-13T09:00", at: "2027-03-14 09:00", "en_US", zone: "America/New_York") == "Late by 1 day")
        #expect(label("2027-11-06T09:00", at: "2027-11-07 09:00", "en_US", zone: "America/New_York") == "Late by 1 day")
        // The clocks in Cairo change at midnight, so the 30th starts at 1 am.
        #expect(label("2027-05-01", at: "2027-04-30 10:00", zone: "Africa/Cairo") == "Tomorrow")
        #expect(label("2027-04-30", at: "2027-04-29 10:00", zone: "Africa/Cairo") == "Tomorrow")
    }

    @Test func whatMayBeReadLaterNamesTheDay() {
        let calendar = calendar("Asia/Kolkata", "en_IN"), now = moment("2026-12-23 10:00", calendar)
        func fixed(_ text: String) -> String { due(text).fixedLabel(now: now, calendar: calendar, locale: Locale(identifier: "en_IN")) }
        #expect(fixed("2026-12-22") == "22 Dec" && fixed("2026-12-24") == "24 Dec" && fixed("2030-02-01") == "1 Feb 2030")
        #expect(fixed("2026-12-24T17:00").hasPrefix("24 Dec, 5:00"))
    }

    @Test func followsTheCountry() {
        #expect(label("2026-12-30", at: "2026-12-23 10:00", "en_US") == "Dec 30")
        #expect(label("2026-12-23T17:00", at: "2026-12-23 10:00", "en_GB") == "Today, 17:00")
    }
}

@Suite struct Repeats {
    @Test func textComesBackTheSame() {
        for repeats in [Repeat.never, .daily, .weekdays, .weekly, .monthly(day: 1), .monthly(day: 31), .yearly(month: 2, day: 29), .yearly(month: 12, day: 31)] { #expect(Repeat(text: repeats.text) == repeats) }
        #expect(Repeat.yearly(month: 2, day: 29).text == "yearly:2:29")
        for text in ["", ":", "monthly", "monthly:", "monthly:0", "monthly:32", "monthly:-3", "monthly:x", "monthly:x:5", "monthly:5:x", "yearly:2", "yearly:13:5", "yearly:0:5", "yearly:2:29:1", "daily:9", "Daily", "weekly ", "hourly"] {
            #expect(Repeat(text: text) == .never, "\(text)")
        }
    }

    @Test func sayWhatTheyAre() {
        #expect([Repeat.never, .daily, .weekdays, .weekly, .monthly(day: 3), .yearly(month: 1, day: 3)].map(\.label) == ["Does not repeat", "Every day", "Every weekday", "Every week", "Every month", "Every year"])
    }

    private func walk(_ repeats: Repeat, from start: String, _ steps: Int, _ calendar: Calendar = calendar()) -> [String] {
        var due = due(start)
        return (0..<steps).map { _ in due = repeats.next(after: due, calendar: calendar)!; return due.text }
    }

    @Test func monthEndsComeBack() {
        #expect(walk(.monthly(day: 31), from: "2026-12-31T09:00", 5) == ["2027-01-31T09:00", "2027-02-28T09:00", "2027-03-31T09:00", "2027-04-30T09:00", "2027-05-31T09:00"])
        #expect(walk(.monthly(day: 30), from: "2028-01-30", 3) == ["2028-02-29", "2028-03-30", "2028-04-30"])
        #expect(walk(.yearly(month: 2, day: 29), from: "2028-02-29", 4) == ["2029-02-28", "2030-02-28", "2031-02-28", "2032-02-29"])
        #expect(walk(.weekly, from: "2026-12-28T08:00", 2) == ["2027-01-04T08:00", "2027-01-11T08:00"])
        #expect(walk(.daily, from: "2027-02-28", 1) == ["2027-03-01"])
        #expect(Repeat.never.next(after: due("2026-12-23"), calendar: calendar()) == nil)
    }

    @Test(arguments: ["en_IN", "en_US", "ar_EG", "he_IL"])
    func weekdaysSkipSaturdayAndSunday(_ locale: String) {
        let c = calendar("Asia/Kolkata", locale)
        #expect(walk(.weekdays, from: "2026-12-23T09:00", 4, c) == ["2026-12-24T09:00", "2026-12-25T09:00", "2026-12-28T09:00", "2026-12-29T09:00"])
        #expect((21...27).map { c.isWorkday(moment("2026-12-\($0) 12:00", c)) } == [true, true, true, true, true, false, false])
    }

    /// Finishing late lands on the first one still to come, exactly as if each missed one had been ticked off in turn.
    @Test func missedOnesAreSkipped() {
        var random = Seeded(5)
        for _ in 0..<300 {
            let c = calendar(random.pick(["Asia/Kolkata", "America/New_York", "Africa/Cairo"]))
            let due = Due(year: 2026, month: random.number(1...12), day: random.number(1...28), minutes: random.oneIn(3) ? nil : random.number(0...1439))
            let repeats = random.pick([Repeat.daily, .weekdays, .weekly, .monthly(day: random.number(1...31)), .yearly(month: due.month, day: due.day)])
            let now = due.date(calendar: c) + Double(random.number(-10...200) * 86400 + random.number(0...86399))
            var expected = repeats.next(after: due, calendar: c)!
            while expected.isLate(at: now, calendar: c) { expected = repeats.next(after: expected, calendar: c)! }
            #expect(repeats.next(after: due, now: now, calendar: c) == expected, "\(repeats.text) from \(due.text), done at \(wall(now, c))")
        }
    }

    @Test func centuriesOfMissedDaysTakeNoTime() {
        expectQuick {
            for repeats in [Repeat.daily, .weekdays, .weekly, .monthly(day: 31), .yearly(month: 2, day: 29)] {
                #expect(repeats.next(after: due("0001-01-01T09:00"), now: moment("2026-12-23 10:00"), calendar: calendar())!.year >= 2026)
            }
        }
    }
}
