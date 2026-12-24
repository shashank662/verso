import Foundation
import Testing
@testable import VersoCore

@Suite("Special days")
struct FestivalTests {
    private var calendar: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return calendar }
    private func date(_ day: String) -> Date { Due(text: day)!.date(calendar: calendar).addingTimeInterval(12 * 3600) }

    @Test func dressedForTheNearestDay() {
        func outfit(_ day: String, skip: Set<String> = []) -> Festival? { Festival.outfit(on: date(day), calendar: calendar, but: skip) }
        #expect(outfit("2026-12-21") == nil)
        for day in 22...25 { #expect(outfit("2026-12-\(day)") == .christmas) }
        #expect(outfit("2026-12-24", skip: ["christmas"]) == nil)
        #expect(outfit("2026-12-26") == nil && outfit("2026-12-28") == nil)
        #expect(outfit("2026-12-29") == .newyear && outfit("2027-01-01") == .newyear && outfit("2027-01-02") == nil)
        #expect(outfit("2027-08-14") == .independence && outfit("2027-08-16") == .rakhi)
        #expect(outfit("2027-08-14", skip: ["independence"]) == .rakhi)
        #expect(outfit("2033-12-24") == .eid && outfit("2033-12-24", skip: ["eid"]) == .christmas)
        #expect(outfit("2032-01-15") == .sankranti && outfit("2032-01-15", skip: ["sankranti"]) == .eid)
    }

    @Test func theFixedOnes() {
        for (day, festival) in [("2027-01-01", Festival.newyear), ("2027-01-26", .republic), ("2027-08-15", .independence), ("2026-12-25", .christmas), ("2026-12-24", .christmas)] { #expect(Festival.on(day) == festival) }
        for day in ["2026-12-23", "2026-12-26", "2026-12-31", "2027-01-02", "2027-08-14", "2027-01-25", ""] { #expect(Festival.on(day) == nil, "\(day)") }
    }

    /// As in published calendars.
    @Test func theOnesThatMove() {
        let known: [(Festival, [String])] = [
            (.diwali, ["2027-10-29", "2028-10-17", "2029-11-05", "2030-10-26", "2031-11-14"]), (.holi, ["2027-03-22", "2028-03-11", "2029-03-01", "2030-03-20", "2031-03-09"]),
            (.rakhi, ["2027-08-17", "2028-08-05", "2029-08-23", "2030-08-13", "2031-08-02"]), (.ganesh, ["2027-09-04", "2028-08-23", "2029-09-11", "2030-09-01", "2031-09-20"]),
            (.dussehra, ["2027-10-09", "2028-09-27", "2029-10-16", "2030-10-06", "2031-10-25"]), (.sankranti, ["2027-01-15", "2028-01-15", "2029-01-14", "2030-01-14", "2031-01-15"]),
        ]
        for (festival, days) in known { for day in days { #expect(Festival.on(day) == festival, "\(day)") } }
        #expect(Festival.on("2027-01-14") == nil && Festival.on("2029-01-15") == nil)
    }

    /// Nothing is missing, twice, or in a season it doesn't belong to, for as long as the list goes.
    @Test func theListIsComplete() throws {
        let seasons: [Festival: ClosedRange<String>] = [.holi: "02-26"..."03-30", .rakhi: "08-01"..."08-31", .ganesh: "08-20"..."09-21", .dussehra: "09-25"..."10-27", .diwali: "10-15"..."11-16"]
        for (festival, days) in Festival.moon {
            for day in days { let due = try #require(Due(text: day)); #expect(due.text == day) }
            for year in 2027...2040 {
                let own = days.filter { $0.hasPrefix("\(year)-") }
                #expect(festival == .eid ? (1...2).contains(own.count) : own.count == 1, "\(festival) in \(year): \(own)")
                if let season = seasons[festival], let day = own.first { #expect(season.contains(String(day.dropFirst(5))), "\(festival) on \(day)") }
            }
        }
        // Diwali comes twenty days after Dussehra, give or take one, and Eid eleven days earlier every year.
        for year in 2027...2040 {
            func first(_ festival: Festival) -> Date? { Festival.moon[festival]?.filter { $0.hasPrefix("\(year)-") }.min().map(date) }
            let between = try #require(first(.dussehra)).distance(to: try #require(first(.diwali))) / 86400
            #expect((18...21).contains(between.rounded()), "\(year): \(between)")
        }
        let eids = try #require(Festival.moon[.eid]).sorted().map(date)
        for (a, b) in zip(eids, eids.dropFirst()) { #expect((353...356).contains((a.distance(to: b) / 86400).rounded())) }
    }

    /// Eid wanders through the whole year and meets the others now and then.
    @Test func whenTwoMeetHeWishesBoth() {
        var shared: [String] = []
        for year in 2026...2040 { for month in 1...12 { for number in 1...31 {
            let day = String(format: "%04d-%02d-%02d", year, month, number)
            if Festival.allCases.count(where: { $0.falls(on: day) }) > 1 { shared.append(day) }
        } } }
        #expect(shared == ["2032-01-15", "2033-12-24"])
        let first = Festival.on("2032-01-15")?.greeting(on: "2032-01-15"), second = Festival.on("2033-12-24")?.greeting(on: "2033-12-24")
        #expect(first?.title == "Happy Makar Sankranti!" && first?.text.hasPrefix("And Eid Mubarak!") == true, "\(first?.text ?? "")")
        #expect(second?.title == "Eid Mubarak!" && second?.text.contains("Christmas Eve") == true, "\(second?.text ?? "")")
    }

    @Test func whenItComesNext() {
        let today = date("2026-12-24")
        func next(_ festival: Festival, _ from: Date) -> String? { festival.next(from: from, calendar: calendar).map { Due($0, hasTime: false, calendar: calendar).text } }
        #expect(next(.christmas, today) == "2026-12-25" && next(.christmas, date("2026-12-25")) == "2026-12-25" && next(.christmas, date("2026-12-26")) == "2027-12-25")
        #expect(next(.newyear, today) == "2027-01-01" && next(.diwali, today) == "2027-10-29" && next(.sankranti, today) == "2027-01-15" && next(.eid, date("2033-01-05")) == "2033-12-24")
        // After the last one on the list there is nothing to promise.
        #expect(next(.diwali, date("2041-06-01")) == nil && next(.newyear, date("2041-06-01")) == "2042-01-01")
    }

    @Test func thereIsAlwaysSomethingToSay() {
        for festival in Festival.allCases { let words = festival.greeting(on: "2027-05-05"); #expect(!words.title.isEmpty && !words.text.isEmpty && words.title.count < 34 && words.text.count < 80 && !festival.title.isEmpty) }
        #expect(Festival.christmas.greeting(on: "2026-12-24").title != Festival.christmas.greeting(on: "2026-12-25").title)
        #expect(Festival.newyear.greeting(on: "2028-01-01").text.contains("2028"))
    }
}
