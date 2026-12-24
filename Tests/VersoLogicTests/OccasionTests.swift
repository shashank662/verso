import Foundation
import Testing
@testable import VersoCore

/// An event on a day ("2026-12-25"), or at a time ("2026-12-25 10:00").
private func event(_ title: String, _ when: String = "2026-12-25", yearly: Bool = false, id: String? = nil, in account: String = "own", _ calendar: String = "Home", isFromBirthdays: Bool = false, by c: Calendar = calendar()) -> CalendarEvent {
    let isAllDay = !when.contains(":")
    return CalendarEvent(id: id ?? "\(account)/\(title)", title: title, start: moment(isAllDay ? when + " 00:00" : when, c), isAllDay: isAllDay, isYearly: yearly, account: account, calendar: calendar, isFromBirthdays: isFromBirthdays)
}

private func read(_ title: String, _ when: String = "2026-12-25", yearly: Bool = false, in calendar: String = "Home", isFromBirthdays: Bool = false) -> Occasion {
    Occasion(event(title, when, yearly: yearly, calendar, isFromBirthdays: isFromBirthdays), calendar: VersoLogicTests.calendar())
}

/// Accounts "own" and "job", as somebody would set them up.
private func choices(everything: Bool = false, ahead: Int = 1, _ change: (inout CalendarChoices) -> Void = { _ in }) -> CalendarChoices {
    var choices = CalendarChoices()
    choices.accounts = ["own": .init(CalendarAccount(id: "own", title: "Google", calendars: ["a@example.com"]), .personal, saysEverything: everything), "job": .init(CalendarAccount(id: "job", title: "Google", calendars: ["b@example.com"]), .work, saysEverything: everything)]
    choices.ahead = ahead
    change(&choices)
    return choices
}

@Suite("Whose birthday it is") struct OccasionTitles {
    /// All of them on a day, once, in an ordinary calendar.
    @Test func manyWaysToWriteIt() {
        let titles: [(String, String)] = [
            ("Priya's birthday", "Priya’s birthday"), ("Priya’s Birthday", "Priya’s birthday"), ("Priya`s BIRTHDAY", "Priya’s birthday"), ("PRIYA'S BIRTHDAY", "Priya’s birthday"), ("priya's birthday", "Priya’s birthday"),
            ("Birthday of Priya", "Priya’s birthday"), ("Happy birthday Priya!", "Priya’s birthday"), ("Happy Birthday, Priya", "Priya’s birthday"), ("Happy birthday! Priya", "Priya’s birthday"), ("Happy birthday to Priya 🎉", "Priya’s birthday"),
            ("Happy birthday dear Priya", "Priya’s birthday"), ("HBD Priya", "Priya’s birthday"), ("Priya bday", "Priya’s birthday"), ("priya bday", "Priya’s birthday"), ("Priya b'day 🎂", "Priya’s birthday"), ("Priya B-Day", "Priya’s birthday"),
            ("Priya's b.day", "Priya’s birthday"), ("Priya birth day", "Priya’s birthday"), ("Priya 's birthday", "Priya’s birthday"), ("🎂 Priya", "Priya’s birthday"), ("Priya 🎂🎈", "Priya’s birthday"), ("Priya 🎂 birthday 🎂", "Priya’s birthday"), ("🎂🎂 Priya 🎂", "Priya’s birthday"), ("Happy 30th Birthday Priya!!", "Priya’s 30th birthday"), ("Birthday: Priya & Ben", "Priya and Ben’s birthday"), ("Dad's 60th 🎂", "Dad’s 60th birthday"),
            ("Birthday - Priya", "Priya’s birthday"), ("Birthday: Priya Sharma", "Priya Sharma’s birthday"), ("Birthday (Priya)", "Priya’s birthday"), ("Priya (birthday)", "Priya’s birthday"), ("Priya – Birthday", "Priya’s birthday"), ("[Birthday] Priya", "Priya’s birthday"),
            ("Priya | Birthday", "Priya’s birthday"), ("Birthday - Ben Carter (Design)", "Ben Carter’s birthday"), ("Priya (Pihu) birthday", "Priya’s birthday"),
            ("Priya's 30th birthday", "Priya’s 30th birthday"), ("Priya turns 30", "Priya’s 30th birthday"), ("Priya is turning 31!", "Priya’s 31st birthday"), ("Priya's birthday (1990)", "Priya’s birthday"), ("Priya 1990 birthday", "Priya’s birthday"), ("Priya's 1st Birthday", "Priya’s 1st birthday"),
            ("Wish Priya a happy birthday", "Priya’s birthday"), ("Call Priya - birthday", "Priya’s birthday"), ("Reminder: Priya's birthday", "Priya’s birthday"), ("Don't forget Priya's birthday!!", "Priya’s birthday"), ("It’s Priya’s birthday today", "Priya’s birthday"),
            ("Priya's birthday - call before 6", "Priya’s birthday"), ("Priya's birthday\nBuy flowers", "Priya’s birthday"), ("  Priya's   birthday ", "Priya’s birthday"),
            ("Chris' birthday", "Chris’ birthday"), ("Chris birthday", "Chris’ birthday"), ("James's birthday", "James’ birthday"), ("Ryan D'Souza's birthday", "Ryan D’Souza’s birthday"), ("A. R. Rahman's birthday", "A. R. Rahman’s birthday"),
            ("A R Rahman's birthday", "A R Rahman’s birthday"), ("Dr. Priya's birthday", "Dr. Priya’s birthday"), ("Anne-Marie birthday", "Anne-Marie’s birthday"), ("Larry Page's birthday", "Larry Page’s birthday"), ("SK birthday", "SK’s birthday"), ("José’s birthday", "José’s birthday"), ("प्रिया birthday", "प्रिया’s birthday"),
            ("My birthday", "your birthday"), ("my bday", "your birthday"), ("Happy birthday!", "your birthday"), ("Happy birthday to me", "your birthday"), ("My wife's birthday", "your wife’s birthday"), ("Mera janamdin", "your birthday"),
            ("Priya ka janamdin", "Priya’s birthday"), ("Priya ka janam din", "Priya’s birthday"), ("Janamdin mubarak Priya", "Priya’s birthday"), ("Janamdin mubarak ho Priya!", "Priya’s birthday"), ("priya ka janmdin", "Priya’s birthday"),
        ]
        for (title, words) in titles { let found = read(title); #expect(found.kind == .birthday && found.words == words && found.isPhrase, "\(title) → \(found.kind) \(found.words)") }
    }

    @Test func anniversariesToo() {
        let titles: [(String, String)] = [
            ("Anna and Ben's anniversary", "Anna and Ben’s anniversary"), ("Anna & Ben anniversary", "Anna and Ben’s anniversary"), ("Anna/Ben Anniversary", "Anna and Ben’s anniversary"), ("Anna's and Ben's anniversary", "Anna and Ben’s anniversary"),
            ("Anniversary of Anna and Ben", "Anna and Ben’s anniversary"), ("Happy Anniversary Anna & Ben!", "Anna and Ben’s anniversary"), ("Anna & Ben's wedding anniversary", "Anna and Ben’s anniversary"), ("Wedding anniversary - Anna + Ben", "Anna and Ben’s anniversary"),
            ("Anna & Ben 10th wedding anniversary", "Anna and Ben’s 10th anniversary"), ("mom and dad anniversary", "Mom and Dad’s anniversary"), ("Mummy Papa ki anniversary", "Mummy Papa’s anniversary"), ("Mummy Papa ki shaadi ki saalgirah", "Mummy Papa’s anniversary"),
            ("Anna, Ben and Clara's anniversary", "Anna, Ben and Clara’s anniversary"), ("The Sharmas' anniversary", "The Sharmas’ anniversary"), ("Our anniversary", "your anniversary"), ("Our wedding anniversary ❤️", "your anniversary"), ("Our 5th anniversary", "your 5th anniversary"),
            ("Meri shaadi ki saalgirah", "your anniversary"), ("Marriage Anniversary: Anna and Ben", "Anna and Ben’s anniversary"),
        ]
        for (title, words) in titles { let found = read(title); #expect(found.kind == .anniversary && found.words == words && found.isPhrase, "\(title) → \(found.kind) \(found.words)") }
        for (title, words) in [("Ben Carter: 5 Year Work Anniversary", "Ben Carter’s 5th work anniversary"), ("Work Anniversary - Ben Carter (5 years)", "Ben Carter’s work anniversary"), ("Ben's 3rd workiversary", "Ben’s 3rd work anniversary")] {
            let found = read(title); #expect(found.kind == .workAnniversary && found.words == words, "\(title) → \(found.words)")
        }
    }

    /// What should not be put into other words stays as somebody wrote it.
    @Test func saidAsWritten() {
        let titles: [(String, Occasion.Kind)] = [
            ("Grandpa's death anniversary", .remembrance), ("Nana ji ki punyatithi", .remembrance), ("Barsi - Dadi", .remembrance), ("Birth anniversary of Grandpa", .anniversary), ("Late Grandpa's birthday", .remembrance),
            ("प्रिया का जन्मदिन", .birthday), ("जन्मदिन मुबारक प्रिया", .birthday), ("मम्मी पापा की शादी की सालगिरह", .anniversary), ("Birthday", .birthday), ("Wedding anniversary", .anniversary), ("5 year anniversary", .anniversary), ("Work anniversary", .workAnniversary),
            ("Birthday Feature Freeze", .birthday), ("🎂", .birthday), ("HBD", .birthday), ("Priya's birthday weekend", .birthday), ("Priya's half birthday", .birthday), ("Priya's first birthday", .birthday), ("Priya and Ben's birthdays", .birthday), ("Mom's birthday / Anna & Ben's anniversary", .birthday), ("Golden wedding anniversary of Mom and Dad", .anniversary),
        ]
        for (title, kind) in titles { let found = read(title); #expect(found.kind == kind && found.words == title && !found.isPhrase, "\(title) → \(found.kind) \(found.words)") }
    }

    /// At three in the afternoon, once. Here only the plainest wording counts.
    @Test func falseFriends() {
        let work = ["Birthday party planning meeting", "Anniversary sale", "Birthday feature sync", "Birthday widget", "Anniversary campaign review", "Birthday budget", "Priya's birthday party", "Priya's birthday dinner", "Birthday lunch with Ben", "Buy birthday gift for Priya",
                    "Birthday leave", "Birthday", "Anniversary", "Birthday - planning", "Priya's birthday at Olive", "Birthday Priya", "Party: Priya's birthday", "The whole design team birthday", "Rebirth day", "Turns", "Turnaround", "Quarterly review", "Plan B day", "", "🎂 tasting with Ben and the others"]
        for title in work { #expect(read(title, "2026-12-22 15:00", in: "Work").kind == .event, "\(title) → \(read(title, "2026-12-22 15:00", in: "Work").words)") }
        for title in ["Priya's birthday", "Happy birthday Priya", "Birthday of Priya", "Priya bday", "Anna & Ben anniversary", "Priya's birthday 7pm", "Priya ka janamdin", "प्रिया का जन्मदिन", "Our anniversary"] where title != "Priya's birthday 7pm" { #expect(read(title, "2026-12-22 19:00").isSpecial, "\(title)") }
        // All day, but still not the day itself.
        for title in ["Flipkart anniversary sale", "Buy birthday gift for Priya", "Birthday party @ Priya", "Priya birthday leave", "Team birthday celebration", "Priya's birthday treat", "Order cake for Priya’s birthday"] { #expect(read(title).kind == .event, "\(title) → \(read(title).words)") }
        // What somebody lets come back every year is meant.
        #expect(read("Buy birthday gift for Priya", yearly: true).isSpecial && read("Buy birthday gift for Priya", yearly: true).words == "Buy birthday gift for Priya")
        #expect(read("Priya bday", "2026-12-25 09:00", yearly: true).words == "Priya’s birthday")
        // “King's Birthday” is a day off.
        for calendar in ["Holidays in India", "UK Holidays", "India holidays"] { #expect(read("King’s Birthday", yearly: true, in: calendar).kind == .event) }
    }

    @Test func aCalendarCalledBirthdays() {
        #expect(read("Priya", in: "Birthdays").words == "Priya’s birthday" && read("Priya Sharma", in: "Family birthdays").words == "Priya Sharma’s birthday" && read("Anna & Ben", in: "Anniversaries").words == "Anna and Ben’s anniversary")
        #expect(read("Anna & Ben", in: "Birthdays & Anniversaries").words == "Anna & Ben" && read("Anna & Ben", in: "Birthdays & Anniversaries").isSpecial, "it could be either")
        #expect(read("Priya", in: "Birthday party ideas").kind == .event && read("Priya").kind == .event)
        #expect(read("Priya", in: "Holidays & Birthdays").words == "Priya’s birthday", "a calendar with more than holidays in it")
        // macOS's own, in any language, with the age it has worked out
        #expect(read("Priya Sharma’s 30th Birthday", yearly: true, in: "Birthdays", isFromBirthdays: true).words == "Priya Sharma’s 30th birthday")
        #expect(read("Geburtstag von Priya", yearly: true, in: "Geburtstage", isFromBirthdays: true).words == "Geburtstag von Priya" && read("Geburtstag von Priya", yearly: true, in: "Geburtstage", isFromBirthdays: true).kind == .birthday)
        // Somebody's own entry says the age of the year it was made in.
        #expect(read("Priya turns 30", yearly: true).words == "Priya’s birthday" && read("Priya's 30th birthday", yearly: true).words == "Priya’s birthday")
    }

    /// Whatever is in a title, nothing breaks and nothing is made up.
    @Test func anythingAtAll() {
        var random = Seeded(7)
        let bits = Nasty.bits + Nasty.words + ["birthday", "bday", "Priya", "Priya's", "happy", "anniversary", "&", "and", "of", "turns", "30", "30th", "'s", "🎂", "ki", "जन्मदिन", "wedding", "my", "🎉", ":", " - ", "(", "party", "B", "Day"]
        for _ in 0..<4000 {
            let title = (0..<random.number(0...8)).map { _ in random.pick(bits) + (random.oneIn(4) ? "" : " ") }.joined()
            for (when, yearly, calendar) in [("2026-12-25", true, "Home"), ("2026-12-25 15:00", false, "Birthdays"), ("2026-12-25", false, "Holidays")] {
                let found = read(title, when, yearly: yearly, in: calendar)
                #expect(!found.words.isEmpty && found.words.count <= 100 && !found.words.contains("\n"), "\(title)")
                #expect(!found.isPhrase || (found.isSpecial && found.words.hasSuffix(found.kind == .birthday ? "birthday" : "anniversary")), "\(title) → \(found.words)")
            }
        }
        expectQuick { _ = read(String(repeating: "birthday ", count: 20_000)) }
    }
}

@Suite("When it is said") struct OccasionTimes {
    private let c = calendar()
    // 21 December 2026 is a Monday, 26 a Saturday.
    private let priya = event("Priya's birthday", "2026-12-22", yearly: true), ben = event("Ben's birthday", "2026-12-22", yearly: true, in: "job")

    private func agenda(_ events: [CalendarEvent], _ now: String, _ choices: CalendarChoices = choices(), chosen: Profile? = nil, by calendar: Calendar = calendar()) -> Agenda {
        let now = moment(now, calendar)
        return Agenda(Occasion.all(in: events, now: now, calendar: calendar), choices, chosen: chosen, now: now, calendar: calendar)
    }
    private func said(_ events: [CalendarEvent], _ now: String, _ choices: CalendarChoices = choices(), chosen: Profile? = nil, by calendar: Calendar = calendar()) -> [String] {
        agenda(events, now, choices, chosen: chosen, by: calendar).due(at: moment(now, calendar)).map(\.sentence)
    }
    private func next(_ events: [CalendarEvent], _ now: String, _ choices: CalendarChoices = choices(), chosen: Profile? = nil, by calendar: Calendar = calendar()) -> String {
        wall(agenda(events, now, choices, chosen: chosen, by: calendar).next(after: moment(now, calendar)), calendar)
    }

    @Test func personalThingsWaitUntilWorkIsOver() {
        for quiet in ["00:00", "08:00", "09:30", "11:00", "18:44:59"] { #expect(said([priya], "2026-12-22 \(quiet)").isEmpty, "\(quiet)") }
        for loud in ["18:45", "19:00", "23:59:59"] { #expect(said([priya], "2026-12-22 \(loud)") == ["Priya’s birthday is today"], "\(loud)") }
        #expect(said([priya], "2026-12-23 00:00").isEmpty, "its day is over")
        #expect(next([priya], "2026-12-22 08:00") == "2026-12-22 18:45:00" && next([priya], "2026-12-22 18:45") == "2026-12-23 00:00:00")
        #expect(next([], "2026-12-22 08:00") == "2026-12-23 00:00:00", "with nothing to say there is nothing to wake up for")
        #expect(agenda([priya], "2026-12-22 11:00").isWork(at: moment("2026-12-22 11:00")) && !agenda([priya], "2026-12-22 11:00").isWork(at: moment("2026-12-22 18:45")))
    }

    @Test func workThingsAreForWork() {
        #expect(said([ben], "2026-12-22 09:29").isEmpty && said([ben], "2026-12-22 09:30") == ["Ben’s birthday is today"] && said([ben], "2026-12-22 18:44") == ["Ben’s birthday is today"] && said([ben], "2026-12-22 18:45").isEmpty)
        #expect(next([ben, priya], "2026-12-22 08:00") == "2026-12-22 09:30:00" && next([ben, priya], "2026-12-22 10:00") == "2026-12-22 18:45:00")
        let saturday = event("Ben's birthday", "2026-12-26", yearly: true, in: "job")
        for hour in 0..<24 { #expect(said([saturday], "2026-12-26 \(hour):00").isEmpty) }
        #expect(said([saturday], "2026-12-25 10:00") == ["Tomorrow: Ben’s birthday"], "but it is said on Friday")
    }

    @Test func daysWithoutWork() {
        let sunday = event("Priya's birthday", "2026-12-27", yearly: true)
        #expect(said([sunday], "2026-12-27 09:59").isEmpty && said([sunday], "2026-12-27 10:00") == ["Priya’s birthday is today"] && next([sunday], "2026-12-27 07:00") == "2026-12-27 10:00:00")
        #expect(said([sunday], "2026-12-27 11:00", choices { $0.free = 12 * 60 }).isEmpty)
        #expect(said([sunday], "2026-12-27 11:00", choices { $0.workdays = [1] }).isEmpty && said([sunday], "2026-12-27 18:45", choices { $0.workdays = [1] }).count == 1, "for somebody who works on Sundays")
        // Nobody has to work.
        for never in [choices { $0.workdays = [] }, choices { $0.until = $0.from }] { #expect(said([priya], "2026-12-22 10:00", never).count == 1 && said([ben], "2026-12-22 10:00", never).isEmpty) }
    }

    @Test func aheadOfTheDay() {
        let sentences = ["In a week: Priya’s birthday", "Tomorrow: Priya’s birthday", "Priya’s birthday is today"]
        for (ahead, wanted) in [(0, [2]), (1, [1, 2]), (7, [0, 1, 2])] {
            for (i, day) in ["2026-12-15", "2026-12-21", "2026-12-22"].enumerated() { #expect(said([priya], "\(day) 20:00", choices(ahead: ahead)) == (wanted.contains(i) ? [sentences[i]] : []), "\(ahead) \(day)") }
        }
        for day in 9...31 where ![15, 21, 22].contains(day) { #expect(said([priya], "2026-12-\(day) 20:00", choices(ahead: 7)).isEmpty, "\(day)") }
    }

    @Test func chosenByHand() {
        #expect(said([priya, ben], "2026-12-22 11:00", chosen: .personal) == ["Priya’s birthday is today"] && said([priya, ben], "2026-12-22 20:00", chosen: .work) == ["Ben’s birthday is today"])
        #expect(next([priya, ben], "2026-12-22 11:00", chosen: .work) == "2026-12-23 00:00:00", "nothing changes before the day ends")
        let dinner = event("Dinner", "2026-12-22 15:00"), all = choices(everything: true)
        #expect(said([dinner], "2026-12-22 14:55", all).isEmpty && said([dinner], "2026-12-22 14:55", all, chosen: .personal) == ["Dinner"])
    }

    @Test func eventsWithATime() {
        let all = choices(everything: true), review = event("Design review", "2026-12-22 15:00", in: "job"), dinner = event("Dinner", "2026-12-22 20:00")
        #expect(said([review, dinner], "2026-12-22 14:55").isEmpty, "only if everything was asked for")
        #expect(said([review], "2026-12-22 14:49:59", all).isEmpty && said([review], "2026-12-22 14:50", all) == ["Design review"] && said([review], "2026-12-22 15:04:59", all) == ["Design review"] && said([review], "2026-12-22 15:05", all).isEmpty)
        #expect(next([review], "2026-12-22 10:00", all) == "2026-12-22 14:50:00" && next([review], "2026-12-22 14:55", all) == "2026-12-22 15:05:00")
        #expect(said([dinner], "2026-12-22 19:50", all) == ["Dinner"] && said([event("Dentist", "2026-12-22 08:00")], "2026-12-22 07:50", all) == ["Dentist"], "outside of work, also before it")
        #expect(said([event("Dentist", "2026-12-22 14:00")], "2026-12-22 13:55", all).isEmpty && said([event("Train", "2026-12-26 08:00")], "2026-12-26 07:55", all) == ["Train"], "a train on Saturday doesn’t wait until ten")
        #expect(said([event("Late call", "2026-12-22 21:00", in: "job")], "2026-12-22 20:55", all).isEmpty)
        // At the very start of work it has waited for it, and at the end the last one is still said.
        let standup = event("Standup", "2026-12-22 09:30", in: "job")
        #expect(said([standup], "2026-12-22 09:25", all).isEmpty && said([standup], "2026-12-22 09:30", all) == ["Standup"] && next([standup], "2026-12-22 09:00", all) == "2026-12-22 09:30:00")
        #expect(said([event("Handover", "2026-12-22 18:50", in: "job")], "2026-12-22 18:40", all) == ["Handover"])
        #expect(said([review], "2026-12-22 14:35", choices(everything: true) { $0.lead = 30 }) == ["Design review"] && said([review], "2026-12-22 14:59", choices(everything: true) { $0.lead = 0 }).isEmpty)
        // Around midnight
        let call = event("Call", "2026-12-23 00:05")
        #expect(said([call], "2026-12-22 23:55", all) == ["Call"] && said([call], "2026-12-23 00:09", all) == ["Call"] && next([call], "2026-12-22 23:00", all) == "2026-12-22 23:55:00")
        #expect(agenda([call], "2026-12-22 23:56", all).mentions[0].keys == agenda([call], "2026-12-23 00:01", all).mentions[0].keys)
    }

    @Test func eventsThatTakeAllDay() {
        let all = choices(everything: true), release = event("Release day", "2026-12-22", in: "job"), trip = event("Goa", "2026-12-26")
        #expect(said([release], "2026-12-22 09:30", all) == ["Today: Release day"] && said([release], "2026-12-21 12:00", all).isEmpty && said([release], "2026-12-23 12:00", all).isEmpty && said([release], "2026-12-22 12:00").isEmpty)
        #expect(said([trip], "2026-12-26 10:00", all) == ["Today: Goa"] && said([trip], "2026-12-27 10:00", all).isEmpty, "once, on the first of its days")
    }

    @Test func newAccountsAreLeftAlone() {
        let new = event("Priya's birthday", "2026-12-22", in: "new"), off = choices { $0.accounts["own"]?.profile = nil }
        #expect(said([new], "2026-12-22 20:00").isEmpty && said([new], "2026-12-22 20:00", chosen: .personal).isEmpty && said([priya], "2026-12-22 20:00", off).isEmpty)
        #expect(next([new], "2026-12-22 08:00") == "2026-12-23 00:00:00")
    }

    @Test func theSameInTwoCalendars() {
        let twin = event("Happy birthday Priya!", "2026-12-22", in: "job"), full = event("Priya Sharma’s 30th Birthday", "2026-12-22", yearly: true, "Birthdays", isFromBirthdays: true)
        let both = agenda([priya, twin], "2026-12-22 20:00").mentions
        #expect(both.count == 2 && Set(both.map(\.profile)) == [.personal, .work] && both.allSatisfy { $0.keys.count == 3 && $0.keys == both[0].keys }, "one for each, with one memory: \(both)")
        #expect(said([priya, twin], "2026-12-22 10:00").count == 1 && said([priya, twin], "2026-12-22 20:00").count == 1, "whoever is on may say it")
        #expect(said([priya, full], "2026-12-22 20:00") == ["Priya Sharma’s 30th birthday is today"] && said([full, priya], "2026-12-22 20:00") == ["Priya Sharma’s 30th birthday is today"])
        #expect(said([priya, event("Priyanka's birthday", "2026-12-22"), event("Priya's anniversary", "2026-12-22")], "2026-12-22 20:00").count == 3, "these are different")
        #expect(said([event("My birthday", "2026-12-22"), event("My wife's birthday", "2026-12-22")], "2026-12-22 20:00") == ["Happy birthday!", "Your wife’s birthday is today"], "and so are these")
        #expect(said([priya, event("Priya's birthday", "2026-12-23")], "2026-12-22 20:00") == ["Priya’s birthday is today", "Tomorrow: Priya’s birthday"])
        let all = choices(everything: true), call = event("Call", "2026-12-26 12:00"), again = event("call", "2026-12-26 12:00", id: "another")
        #expect(agenda([call, again], "2026-12-26 11:55", all).mentions.count == 1 && agenda([call, event("Call", "2026-12-26 13:00")], "2026-12-26 11:55", all).mentions.count == 2)
        #expect(agenda([event("🎉", "2026-12-26"), event("🏖", "2026-12-26")], "2026-12-26 11:55", all).mentions.count == 2)
    }

    /// What somebody has written down about a friend is nobody's business at work, not even as the fuller wording of the same birthday.
    @Test func eachProfileHasItsOwnWords() {
        let full = event("Priya Sharma’s 30th Birthday", "2026-12-22"), short = event("Priya bday", "2026-12-22", in: "job"), fullAtWork = event("Priya Sharma’s 30th Birthday", "2026-12-22", in: "job")
        for order in [[full, short], [short, full], [short, full, priya]] {
            #expect(said(order, "2026-12-22 11:00") == ["Priya’s birthday is today"] && said(order, "2026-12-22 19:00") == ["Priya Sharma’s 30th birthday is today"])
            #expect(said(order, "2026-12-22 11:00", chosen: .personal) == ["Priya Sharma’s 30th birthday is today"] && said(order, "2026-12-22 19:00", chosen: .work) == ["Priya’s birthday is today"], "also by hand")
        }
        #expect(said([fullAtWork, priya], "2026-12-22 11:00") == ["Priya Sharma’s 30th birthday is today"] && said([fullAtWork, priya], "2026-12-22 19:00") == ["Priya’s birthday is today"], "and the other way round")
        // An invitation that is in both, under names of their own
        let all = choices(everything: true), mine = event("Physio, tell nobody", "2026-12-22 15:00", id: "x"), theirs = event("Busy", "2026-12-22 15:00", id: "x", in: "job")
        #expect(said([mine, theirs], "2026-12-22 14:55", all) == ["Busy"] && said([mine, theirs], "2026-12-22 14:55", all, chosen: .personal) == ["Physio, tell nobody"])
        let little = choices(everything: true) { $0.accounts["job"]?.saysEverything = false }
        #expect(said([mine, theirs], "2026-12-22 14:55", little).isEmpty, "at work only what was asked for there")
        // Whoever has closed it at work isn't told again in the evening, and the other way round.
        let atWork = agenda([full, short, priya], "2026-12-22 11:00").due(at: moment("2026-12-22 11:00"))[0], after = agenda([full, short, priya], "2026-12-22 19:00").due(at: moment("2026-12-22 19:00"))[0]
        #expect(atWork.isSame(as: after) && atWork.keys == after.keys && atWork.words != after.words)
        #expect(atWork.isSame(as: agenda([full], "2026-12-22 19:00").mentions[0]), "even if one of them is deleted meanwhile")
    }

    /// Two people with one first name. Guessing which of them is meant could cost the other one her birthday.
    @Test func twoOfTheSameName() {
        let sharma = event("Priya Sharma bday", "2026-12-22"), kapoor = event("Priya Kapoor bday", "2026-12-22"), some = event("Priya bday", "2026-12-22", in: "job")
        let atWork = agenda([sharma, kapoor, some], "2026-12-22 11:00").due(at: moment("2026-12-22 11:00")), after = agenda([sharma, kapoor, some], "2026-12-22 19:00").due(at: moment("2026-12-22 19:00"))
        #expect(atWork.map(\.words) == ["Priya’s birthday"] && after.map(\.words) == ["Priya Kapoor’s birthday", "Priya Sharma’s birthday"])
        #expect(!after.contains { $0.isSame(as: atWork[0]) }, "both are still said in the evening")
        #expect(said([sharma, kapoor, priya], "2026-12-22 19:00").count == 2, "in one calendar the short one adds nothing")
        // The same event under two names, each of which has another event as well: all of it is one.
        let bridge = [event("Anna Berg bday", "2026-12-22", id: "x"), event("Anne Berg bday", "2026-12-22", id: "y"), event("Anne Berg bday", "2026-12-22", id: "x", in: "job")]
        #expect(agenda(bridge, "2026-12-22 19:00").due(at: moment("2026-12-22 19:00")).count == 1)
    }

    /// What it is remembered by survives everything that doesn't make it something new.
    @Test func whatHasBeenSaidIsKnownAgain() {
        func only(_ event: CalendarEvent, _ now: String = "2026-12-22 20:00") -> Mention { agenda([event], now, choices(everything: true)).mentions[0] }
        let first = only(priya)
        #expect(first.isSame(as: only(event("Priya's birthday", "2026-12-22", id: "another"))), "the account was added again, with new ids")
        #expect(first.isSame(as: only(event("Priya S.'s birthday", "2026-12-22", id: priya.id))), "it was renamed")
        #expect(!first.isSame(as: only(priya, "2026-12-21 20:00")), "tomorrow is one thing and today another")
        #expect(!first.isSame(as: only(event("Priya's birthday", "2027-12-22", yearly: true), "2027-12-22 20:00")), "and next year it is said again")
        let review = event("Review", "2026-12-26 15:00", id: "r"), moved = event("Review", "2026-12-26 17:00", id: "r")
        #expect(!only(review, "2026-12-26 14:55").isSame(as: only(moved, "2026-12-26 16:55")), "a meeting that was moved is announced for its new time")
        #expect(only(event("Untitled", "2026-12-26", id: ""), "2026-12-26 12:00").keys.count == 1, "no id is not an id")
    }

    @Test func nightShifts() {
        // Monday to Friday, 22:00 to 6:00
        let night = choices { ($0.from, $0.until) = (22 * 60, 6 * 60) }
        for (time, count) in [("03:00", 0), ("06:00", 0), ("10:00", 1), ("21:59", 1), ("22:00", 0), ("23:00", 0)] { #expect(said([priya], "2026-12-22 \(time)", night).count == count, "\(time)") }
        for (time, count) in [("03:00", 1), ("06:00", 0), ("12:00", 0), ("22:00", 1)] { #expect(said([ben], "2026-12-22 \(time)", night).count == count, "\(time)") }
        // Until midnight, and all day long: personal things are said before instead of never.
        let late = choices { ($0.from, $0.until) = (15 * 60, 0) }, long = choices { ($0.from, $0.until) = (8 * 60, 2 * 60) }
        #expect(said([priya], "2026-12-22 09:00", late).isEmpty && said([priya], "2026-12-22 10:00", late).count == 1 && said([priya], "2026-12-22 15:00", late).isEmpty)
        #expect(said([priya], "2026-12-22 01:00", long).isEmpty && said([priya], "2026-12-22 02:00", long).count == 1 && said([priya], "2026-12-22 07:59", long).count == 1 && said([priya], "2026-12-22 08:00", long).isEmpty)
        #expect(next([priya], "2026-12-22 01:00", long) == "2026-12-22 02:00:00")
    }

    /// A day in a calendar is a day, wherever the clock stands. The clock on the wall decides when it is said.
    @Test func timeZonesAndClockChanges() {
        for zone in ["Asia/Kolkata", "America/New_York", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Australia/Lord_Howe", "Africa/Cairo", "Europe/London"] {
            let c = calendar(zone), own = event("Priya's birthday", "2026-12-22", by: c)
            #expect(said([own], "2026-12-22 18:44", by: c).isEmpty && said([own], "2026-12-22 18:45", by: c).count == 1 && said([own], "2026-12-22 23:59", by: c).count == 1, "\(zone)")
        }
        // The day was read in Kolkata. In London it is still the 22nd.
        let london = calendar("Europe/London"), read = Occasion(priya, calendar: c)
        let there = Agenda([read], choices(), now: moment("2026-12-22 19:00", london), calendar: london)
        #expect(there.due(at: moment("2026-12-22 19:00", london)).count == 1 && there.due(at: moment("2026-12-22 18:00", london)).isEmpty)
        // New York skips 2:00 to 3:00 on 14 March 2027, a Sunday, and has 1:00 to 2:00 twice on 7 November.
        let york = calendar("America/New_York", "en_US"), spring = event("Priya's birthday", "2027-03-14", by: york), autumn = event("Priya's birthday", "2027-11-07", by: york)
        #expect(said([spring], "2027-03-14 09:59", by: york).isEmpty && said([spring], "2027-03-14 10:00", by: york).count == 1 && said([spring], "2027-03-13 20:00", by: york) == ["Tomorrow: Priya’s birthday"])
        #expect(said([autumn], "2027-11-07 10:00", by: york).count == 1 && next([autumn], "2027-11-07 00:30", by: york) == "2027-11-07 10:00:00" && said([autumn], "2027-11-06 20:00", by: york).count == 1 && said([autumn], "2027-10-31 20:00", choices(ahead: 7), by: york).count == 1)
        // Work that begins and ends in the hour that isn't there
        let odd = choices { ($0.workdays, $0.from, $0.until) = ([1], 2 * 60 + 10, 2 * 60 + 50) }
        #expect(said([spring], "2027-03-14 10:00", odd, by: york).count == 1)
        // In Cairo the day of the change starts at one.
        let cairo = calendar("Africa/Cairo"), april = event("Priya's birthday", "2027-04-30 01:00", by: cairo), day = CalendarEvent(id: "x", title: "Priya's birthday", start: april.start, isAllDay: true, account: "own")
        #expect(said([day], "2027-04-30 20:00", by: cairo).count == 1 && said([day], "2027-04-29 20:00", by: cairo) == ["Tomorrow: Priya’s birthday"])
    }

    @Test func the29thOfFebruary() {
        func find(_ events: [CalendarEvent], _ now: String, ahead: Int = 7) -> [String] {
            // As a calendar would answer: only what is in the windows.
            let windows = Occasion.windows(from: moment(now), calendar: c)
            return said(events.filter { event in windows.contains { $0.contains(event.start) && event.start < $0.end } }, now, choices(ahead: ahead))
        }
        let leap = event("Leela's birthday", "2028-02-29", yearly: true), once = event("Leap day party", "2028-02-29"), standup = event("Standup", "2028-02-29 10:00")
        // Every four years as it should be. 29 February 2028 is a Tuesday.
        #expect(find([leap], "2028-02-29 20:00") == ["Leela’s birthday is today"] && find([leap], "2028-02-28 20:00") == ["Tomorrow: Leela’s birthday"] && find([leap], "2028-02-22 20:00") == ["In a week: Leela’s birthday"] && find([leap], "2028-03-01 20:00").isEmpty)
        // And in the years between, on the 28th.
        #expect(find([leap, once, standup], "2027-02-28 12:00") == ["Leela’s birthday is today"] && find([leap], "2027-02-27 12:00") == ["Tomorrow: Leela’s birthday"] && find([leap], "2027-02-21 12:00") == ["In a week: Leela’s birthday"] && find([leap], "2027-03-01 20:00").isEmpty)
        // Unless the calendar has a day for it in such years: Google takes the last of February.
        let google = event("Leela's birthday", "2027-02-28", yearly: true), first = event("Leela's birthday", "2027-03-01", yearly: true)
        #expect(find([leap, google], "2027-02-28 12:00") == ["Leela’s birthday is today"] && find([leap, first], "2027-02-28 12:00") == ["Tomorrow: Leela’s birthday"] && find([leap, first], "2027-02-21 12:00").isEmpty)
        // A calendar for work has no say in what the personal ones leave out. 28 February 2027 is a Sunday, so nobody would hear of her.
        let atWork = event("Leela's birthday", "2027-02-28", yearly: true, in: "job"), later = event("Leela's birthday", "2027-03-01", yearly: true, in: "job")
        #expect(find([leap, atWork], "2027-02-28 12:00") == ["Leela’s birthday is today"] && find([leap, later], "2027-02-28 12:00") == ["Leela’s birthday is today"])
        // An age that belongs to the other year isn't said.
        let aged = event("Leela’s 32nd Birthday", "2028-02-29", yearly: true, "Birthdays", isFromBirthdays: true)
        #expect(find([aged], "2027-02-28 12:00") == ["Leela’s birthday is today"] && find([aged], "2028-02-29 20:00") == ["Leela’s 32nd birthday is today"])
        #expect(Occasion.windows(from: moment("2027-02-10 12:00"), calendar: c).count == 1 && Occasion.windows(from: moment("2027-02-25 12:00"), calendar: c).map { wall($0.start, c) } == ["2027-02-25 00:00:00", "2028-02-29 00:00:00"])
        #expect(Occasion.windows(from: moment("2097-02-25 12:00"), calendar: c).last.map { wall($0.start, c) } == "2104-02-29 00:00:00", "2100 has none either")
        #expect(Occasion.windows(from: moment("2026-12-22 15:00"), calendar: c).map { wall($0.end, c) } == ["2026-12-31 00:00:00"])
    }

    /// Any mixture of events and choices, moment by moment through a few days: everything is said once, when it is allowed to.
    @Test(arguments: 0..<8) func holdsForAnyDays(_ seed: Int) {
        var random = Seeded(seed)
        for _ in 0..<6 {
            let c = calendar(random.pick(["Asia/Kolkata", "America/New_York", "Australia/Lord_Howe", "Africa/Cairo"])), first = Due(year: 2027, month: random.pick([3, 4, 10, 11]), day: random.number(1...28))
            let events = (0..<random.number(1...14)).map { i -> CalendarEvent in
                let day = first.adding(days: random.number(0...12), calendar: c), isAllDay = random.oneIn(2)
                let title = random.pick(["Priya's birthday", "Priya Sharma bday", "Priya Kapoor’s birthday", "Ben bday", "Anna & Ben anniversary", "Review", "Call", "Trip \(i)", "🎂 Clara"])
                return CalendarEvent(id: random.oneIn(4) ? "same" : "\(i)", title: title, start: isAllDay ? day.startOfDay(calendar: c) : day.at(random.number(0...1439), c), isAllDay: isAllDay, isYearly: random.oneIn(2), account: random.pick(["own", "job", "new"]))
            }
            let choices = choices(everything: random.oneIn(2), ahead: random.pick([0, 1, 7])) { $0.from = random.number(0...1439); $0.until = random.number(0...1439); $0.free = random.number(0...1439); $0.workdays = Set((1...7).filter { _ in random.oneIn(2) }) }
            var now = first.startOfDay(calendar: c), heard: Set<String> = [], looks = 0
            let end = first.adding(days: 6, calendar: c).startOfDay(calendar: c)
            while now < end {
                let agenda = Agenda(Occasion.all(in: events, now: now, calendar: c), choices, now: now, calendar: c), due = agenda.due(at: now), next = agenda.next(after: now)
                #expect(next > now && next.timeIntervalSince(now) <= 25 * 3600, "it always looks ahead, and never for long")
                #expect(Set(due.flatMap(\.keys)).count == due.reduce(0) { $0 + $1.keys.count }, "nothing is there twice")
                for mention in due where heard.isDisjoint(with: mention.keys) {
                    let profile = agenda.isWork(at: now) ? Profile.work : .personal
                    #expect(mention.profile == profile, "\(mention.words)")
                    #expect(events.contains { choices.accounts[$0.account]?.profile == profile && Occasion($0, calendar: c).words == mention.words }, "in the words of one of its own calendars: \(mention.words)")
                    // Said right when it was allowed for the first time, not somewhere on the way.
                    #expect(!Agenda(Occasion.all(in: events, now: now - 1, calendar: c), choices, now: now - 1, calendar: c).due(at: now - 1).contains { $0.isSame(as: mention) } || now == first.startOfDay(calendar: c), "\(mention.words) at \(wall(now, c))")
                    heard.formUnion(mention.keys)
                }
                now = next
                looks += 1
            }
            #expect(looks < 200)
        }
    }
}

/// What stands in the dialogs, whatever happens to the clock, the profile and the calendars.
@Suite("What is on screen") struct OccasionDialogs {
    private func mention(_ title: String, _ id: String, ahead: Int = 0) -> Mention {
        let c = calendar(), now = moment("2026-12-26 12:00")
        return Agenda([Occasion(event(title, ahead == 0 ? "2026-12-26" : "2026-12-27", id: id), calendar: c)], choices(), now: now, calendar: c).due(at: now)[0]
    }

    @Test func eachThingIsInOneOfThem() {
        let anna = mention("Anna Berg bday", "a"), ben = mention("Ben bday", "b"), clara = mention("Clara bday", "c", ahead: 1), renamed = mention("Anne Berg bday", "a")
        func share(_ due: [Mention], _ shown: [[Mention]]) -> [[String]] { let (kept, new) = Mention.share(due, among: shown); return kept.map { $0.map(\.words) } + [new.map(\.words)] }
        #expect(share([anna, ben], []) == [["Anna Berg’s birthday", "Ben’s birthday"]] && share([], [[anna], [], [ben]]) == [[], [], [], []])
        #expect(share([ben, clara], [[anna, ben], []]) == [["Ben’s birthday"], [], ["Clara’s birthday"]], "one is over, and one is new")
        #expect(share([renamed], [[anna]]) == [["Anne Berg’s birthday"], []], "in the words it has by now")
        // Two dialogs about what turned out to be one, and the other way round
        var both = anna; both.keys.formUnion(ben.keys)
        #expect(share([both], [[anna], [ben]]) == [["Anna Berg’s birthday"], [], []] && share([anna, ben], [[both]]) == [["Anna Berg’s birthday", "Ben’s birthday"], []])
        // A dialog has three lines. The rest gets one of its own instead of being cut off.
        var all = anna; all.keys.formUnion(ben.keys.union(clara.keys).union(mention("Dev bday", "d").keys))
        #expect(share([anna, ben, clara, mention("Dev bday", "d")], [[all]]).map(\.count) == [3, 1])
    }

    /// Any calendars, with a clock that jumps, profiles picked by hand, and somebody who closes a dialog now and then.
    @Test(arguments: 0..<8) func theyShowExactlyWhatIsDue(_ seed: Int) {
        var random = Seeded(seed + 50)
        for _ in 0..<12 {
            let c = calendar(random.pick(["Asia/Kolkata", "America/New_York", "Africa/Cairo"])), first = Due(year: 2027, month: random.pick([3, 4, 11]), day: random.number(1...28))
            var choices = choices(everything: random.oneIn(2), ahead: random.pick([0, 1, 7])) { $0.from = random.number(0...1439); $0.until = random.number(0...1439); $0.workdays = Set((1...7).filter { _ in !random.oneIn(3) }) }
            func some(_ i: Int) -> CalendarEvent {
                let day = first.adding(days: random.number(0...5), calendar: c), isAllDay = !random.oneIn(3)
                return CalendarEvent(id: "\(random.number(0...9))", title: random.pick(["Priya bday", "Priya Sharma’s birthday", "Ben's 30th birthday", "Ben bday", "Review", "Physio", "My birthday"]), start: isAllDay ? day.startOfDay(calendar: c) : day.at(random.number(0...1439), c), isAllDay: isAllDay, account: random.pick(["own", "job"]))
            }
            var events = (0..<random.number(1...12)).map(some), shown: [[Mention]] = [], heard: Set<String> = [], chosen: Profile?, now = first.startOfDay(calendar: c)
            for _ in 0..<60 {
                switch random.number(0...9) {
                case 0: chosen = random.pick([nil, .work, .personal])
                case 1: now -= Double(random.number(0...200_000))
                case 2: if !events.isEmpty { events.remove(at: random.number(0...events.count - 1)) }
                case 3: events.append(some(99))
                case 4: choices.accounts["own"]?.profile = random.pick([.personal, .work, nil])
                case 5, 6: if !shown.isEmpty { heard.formUnion(shown.remove(at: random.number(0...shown.count - 1)).flatMap(\.keys)) }
                default: now += Double(random.number(0...40_000))
                }
                let agenda = Agenda(Occasion.all(in: events, now: now, calendar: c), choices, chosen: chosen, now: now, calendar: c), due = agenda.due(at: now).filter { heard.isDisjoint(with: $0.keys) }
                let (kept, new) = Mention.share(due, among: shown)
                shown = kept.filter { !$0.isEmpty } + Mention.bundles(new)
                let all = shown.flatMap { $0 }
                #expect(Set(all) == Set(due) && all.count == due.count, "all of it, once, and nothing else")
                #expect(all.allSatisfy { $0.profile == (agenda.isWork(at: now) ? .work : .personal) && heard.isDisjoint(with: $0.keys) } && shown.allSatisfy { $0.count <= Mention.most })
                // Nothing left to do: another look at the same moment changes nothing.
                let again = Mention.share(due, among: shown)
                #expect(again.kept == shown && again.new.isEmpty)
            }
        }
    }
}

@Suite("How it is said") struct OccasionWords {
    private let c = calendar(), locale = Locale(identifier: "en_GB")
    private func mentions(_ events: [CalendarEvent], _ now: String, ahead: Int = 7) -> [Mention] {
        Agenda(Occasion.all(in: events, now: moment(now), calendar: c), choices(everything: true, ahead: ahead), now: moment(now), calendar: c).mentions
    }

    @Test func oneIsASentence() {
        func say(_ title: String, _ when: String, _ now: String = "2026-12-26 12:00") -> [String] { let text = Mention.text(for: mentions([event(title, when)], now), calendar: c, locale: locale); return [text.title, text.text] + text.lines.map(\.value) }
        #expect(say("Priya bday", "2026-12-26") == ["Priya’s birthday is today", ""] && say("Anna & Ben anniversary", "2026-12-27") == ["Tomorrow: Anna and Ben’s anniversary", ""])
        #expect(say("Priya bday", "2027-01-02") == ["In a week: Priya’s birthday", "Saturday 2 January"], "\(say("Priya bday", "2027-01-02"))")
        #expect(say("Release day", "2026-12-26") == ["Today: Release day", ""] && say("Grandpa's death anniversary", "2026-12-27") == ["Tomorrow: Grandpa's death anniversary", ""])
        #expect(say("My birthday", "2026-12-26") == ["Happy birthday!", ""] && say("My birthday", "2026-12-27") == ["Tomorrow: your birthday", ""] && say("Our anniversary", "2026-12-26") == ["Your anniversary is today", ""])
        #expect(say("Dentist", "2026-12-26 12:05") == ["Dentist", "Starts at 12:05"] && say("", "2026-12-26 12:05")[0] == "Something without a title")
    }

    @Test func severalGetALineEach() {
        let events = [event("Priya bday", "2026-12-26"), event("Anna & Ben anniversary", "2026-12-27"), event("Clara bday", "2026-12-26"), event("My birthday", "2027-01-02"), event("Lunch", "2026-12-26 12:05"), event("Call", "2026-12-26 12:00")]
        let bundles = Mention.bundles(mentions(events, "2026-12-26 11:58")), texts = bundles.map { Mention.text(for: $0, calendar: c, locale: locale) }
        #expect(bundles.map(\.count) == [3, 1, 2], "no more than can be read at a glance, and none is left out")
        #expect(texts[0].title == "3 things to remember" && texts[0].lines == [Detail("Today", "Clara’s birthday"), Detail("Today", "Priya’s birthday"), Detail("Tomorrow", "Anna and Ben’s anniversary")] && texts[0].text.isEmpty)
        #expect(texts[1].title == "In a week: your birthday" && texts[2].title == "Coming up" && texts[2].lines == [Detail("12:00", "Call"), Detail("12:05", "Lunch")])
        #expect(Mention.text(for: mentions([events[0], events[2]], "2026-12-26 11:58"), calendar: c).title == "2 birthdays")
        #expect(Mention.bundles([]).isEmpty)
    }

    /// macOS sometimes gives an account another id. Whose it is has been decided, as long as it is clearly the same.
    @Test func accountsAreKnownAgain() {
        func account(_ id: String, _ title: String = "Google", _ calendars: String...) -> CalendarAccount { CalendarAccount(id: id, title: title, calendars: calendars) }
        let own = account("1", "Google", "Family", "a@example.com"), job = account("2", "Google", "b@example.com")
        var choices = CalendarChoices()
        choices.accounts = ["1": .init(own, .personal), "2": .init(job, .work, saysEverything: true)]
        let before = choices
        choices.recognise([own, job]); #expect(choices == before)
        choices.recognise([]); #expect(choices == before, "gone for a moment is not forgotten")
        choices.recognise([own, account("9", "Google", "b@example.com")])
        #expect(choices.accounts.keys.sorted() == ["1", "9"] && choices.accounts["9"]?.profile == .work && choices.accounts["9"]?.saysEverything == true)
        choices = before
        choices.recognise([own, account("9", "Google", "c@example.com")]); #expect(choices == before, "somebody else’s account is new, whatever it is called")
        // Nearly every account is called “Google” and has a “Calendar”. Only an address says whose it is.
        for (title, calendars) in [("Google", ["Calendar"]), ("Google", ["Family", "Holidays"]), ("Exchange", ["Calendar", "me@home"]), ("iCloud @ home", ["Work @ the office", "a@b"]), ("Google", ["abc123@group.calendar.google.com"]), ("Google", [])] {
            var unclear = CalendarChoices()
            let gone = CalendarAccount(id: "1", title: title, calendars: calendars), back = CalendarAccount(id: "2", title: title, calendars: calendars)
            unclear.accounts = ["1": .init(gone, .personal, saysEverything: true)]
            unclear.recognise([back]); #expect(unclear.accounts.keys.sorted() == ["1"], "\(title) \(calendars)")
        }
        // Two people who show each other their calendars have the same ones in both accounts.
        var shared = CalendarChoices()
        shared.accounts = ["1": .init(account("1", "Google", "a@example.com", "b@example.com"), .personal)]
        shared.recognise([account("2", "Google", "a@example.com", "b@example.com")]); #expect(shared.accounts["2"] == nil)
        for title in ["b@example.com", "Google (B@Example.com)"] {
            shared.accounts = ["1": .init(account("1", title, "a@example.com", "b@example.com"), .work)]
            shared.recognise([account("2", title, "a@example.com", "b@example.com")]); #expect(shared.accounts.keys.sorted() == ["2"] && shared.accounts["2"]?.profile == .work, "with an address of its own it is clear: \(title)")
        }
        choices.recognise([account("9", "Google", "b@example.com"), account("8", "Google", "b@example.com")]); #expect(choices == before, "two of the same can’t be told apart")
        choices.accounts["3"] = .init(account("3", "Google", "b@example.com"), .personal)
        choices.recognise([account("9", "Google", "b@example.com")]); #expect(choices.accounts["9"] == nil, "nor whose it was, if there were two")
        choices = before
        choices.recognise([account("1", "Mine", "Family", "Trips", "a@example.com")])
        #expect(choices.accounts["1"]?.title == "Mine" && choices.accounts["1"]?.calendars.count == 3 && choices.accounts["1"]?.profile == .personal, "it keeps up with new names")
    }

    /// Good for a hint, and for clearing away the old one once somebody has chosen for the new one.
    @Test func someMayBeBack() {
        func account(_ title: String, _ calendars: String...) -> CalendarAccount { CalendarAccount(id: "1", title: title, calendars: calendars) }
        func mayBe(_ gone: CalendarAccount, _ new: CalendarAccount) -> Bool { CalendarChoices.Account(gone, .personal).mayBe(new) }
        let plain = account("Google", "Calendar"), own = account("Google", "a@example.com"), job = account("Google", "b@example.com")
        #expect(mayBe(plain, plain) && mayBe(plain, account("Google", "Family")) && mayBe(own, own) && mayBe(own, account("Google", "a@example.com", "Trips")))
        #expect(mayBe(plain, own) && mayBe(own, plain), "with only one address nobody can say")
        #expect(!mayBe(own, job) && !mayBe(plain, account("iCloud", "Calendar")), "two addresses, or two names, are two accounts")
    }

    /// Kept as text in the settings. Whatever can't be read there is as usual.
    @Test func choicesSurviveAnything() throws {
        var own = choices(everything: true, ahead: 7) { ($0.from, $0.until, $0.free, $0.lead, $0.workdays) = (480, 990, 700, 30, [1, 7]) }
        own.accounts["off"] = .init(CalendarAccount(id: "off", title: "Old", calendars: []), nil)
        #expect(try JSONDecoder().decode(CalendarChoices.self, from: JSONEncoder().encode(own)) == own)
        func decode(_ text: String) throws -> CalendarChoices { try JSONDecoder().decode(CalendarChoices.self, from: Data(text.utf8)) }
        #expect(try decode("{}") == CalendarChoices() && decode(#"{"from":-5,"until":"x","free":1440,"ahead":3,"lead":-1,"workdays":[0,9],"accounts":7,"new":true}"#) == CalendarChoices())
        #expect(try decode(#"{"from":600}"#).from == 600)
        let usual = CalendarChoices()
        #expect(usual.workdays == [2, 3, 4, 5, 6] && usual.from == 570 && usual.until == 1125 && usual.free == 600 && usual.ahead == 1 && usual.lead == 10 && usual.accounts.isEmpty)
    }
}
