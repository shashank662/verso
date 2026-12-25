import Foundation
import Testing
@testable import VersoCore

@Suite struct Rings {
    private let c = calendar()
    private let now = moment("2026-12-23 10:00")
    private func rings(_ reminders: Reminder..., now: Date? = nil, limit: Int = ReminderPlan.limit) -> [PlannedRing] {
        ReminderPlan.rings(for: reminders, now: now ?? self.now, calendar: c, limit: limit)
    }
    private func times(_ rings: [PlannedRing]) -> [String] { rings.map { String(wall($0.date, c).dropLast(3)) } }

    @Test func soonestFirstAndNeverInThePast() {
        let list = rings(Reminder(id: 1, title: "later", due: due("2026-12-25T09:00")), Reminder(id: 2, title: "past", due: due("2026-12-23T09:59")), Reminder(id: 3, title: "now", due: due("2026-12-23T10:00")),
                         Reminder(id: 4, title: "soon", notes: "n", due: due("2026-12-23T10:01")), Reminder(id: 5, title: "someday"), Reminder(id: 6, title: "all day", due: due("2026-12-24")), Reminder(id: 7, title: "all day, too late", due: due("2026-12-23")))
        #expect(list.map(\.reminderID) == [4, 6, 1])
        #expect(times(list) == ["2026-12-23 10:01", "2026-12-24 09:00", "2026-12-25 09:00"])
        #expect((list[0].title, list[0].body) == ("soon", "n"))
    }

    @Test func holdsAtMostTheLimit() {
        let many = (1...100).map { Reminder(id: $0, title: "r\($0)", due: due("2027-01-01T09:00").adding(days: 100 - $0, calendar: c)) }
        #expect(ReminderPlan.rings(for: many, now: now, calendar: c).map(\.reminderID) == Array((41...100).reversed()))
        #expect(rings(many[0], many[1], limit: 1).map(\.reminderID) == [2])
        #expect(rings(many[0], limit: 0).isEmpty)
        #expect(rings(many[0], limit: -5).isEmpty)
    }

    /// macOS replaces a notification that has the same id, so the id has to say everything that matters and nothing else.
    @Test func idsChangeOnlyWithTheReminder() {
        let reminder = Reminder(id: 1, title: "call mom", notes: "about the trip", due: due("2026-12-24T18:00"), labels: ["family"])
        let id = rings(reminder)[0].id
        #expect(rings(reminder, now: now + 3600)[0].id == id)
        #expect(rings(Reminder(id: 9, title: "x", due: due("2026-12-24")), reminder)[1].id == id)
        var same = reminder
        (same.labels, same.createdAt) = ([], .distantPast)
        #expect(rings(same)[0].id == id)
        for edit in [{ $0.title = "call dad" }, { $0.notes = "" }, { $0.due = due("2026-12-24T18:01") }, { $0.snoozedUntil = moment("2026-12-24 18:30") }] as [(inout Reminder) -> Void] {
            var edited = reminder
            edit(&edited)
            #expect(rings(edited)[0].id != id)
        }
        // The boundary between title and notes counts too.
        #expect(rings(Reminder(id: 1, title: "ab", notes: "c", due: due("2026-12-24")))[0].id != rings(Reminder(id: 1, title: "a", notes: "bc", due: due("2026-12-24")))[0].id)
    }

    @Test func repeatingOnesAreBookedAhead() {
        let daily = rings(Reminder(id: 1, title: "x", due: due("2026-12-23T18:00"), repeats: .daily))
        #expect(daily.count == 14)
        #expect(times(daily).prefix(2) == ["2026-12-23 18:00", "2026-12-24 18:00"])
        #expect(Set(daily.map(\.id)).count == 14)
        // Overdue ones survive a two-week holiday just as well.
        let overdue = rings(Reminder(id: 1, title: "x", due: due("2026-11-01T09:00"), repeats: .daily))
        #expect(overdue.count == 14)
        #expect(times(overdue).first == "2026-12-24 09:00")
        #expect(times(rings(Reminder(id: 1, title: "x", due: due("2026-12-25T09:00"), repeats: .weekdays))).prefix(3) == ["2026-12-25 09:00", "2026-12-28 09:00", "2026-12-29 09:00"])
        #expect(times(rings(Reminder(id: 1, title: "x", due: due("2026-12-31"), repeats: .monthly(day: 31)))).prefix(3) == ["2026-12-31 09:00", "2027-01-31 09:00", "2027-02-28 09:00"])
        // Without a time it already rang at 9 this morning.
        #expect(times(rings(Reminder(id: 1, title: "x", due: due("2026-12-23"), repeats: .daily))).first == "2026-12-24 09:00")
    }

    @Test func snoozedOnesWaitAndThenGoOn() {
        let daily = Reminder(id: 1, title: "x", due: due("2026-12-23T09:00"), repeats: .daily, snoozedUntil: moment("2026-12-23 10:30"))
        #expect(times(rings(daily)).prefix(3) == ["2026-12-23 10:30", "2026-12-24 09:00", "2026-12-25 09:00"])
        // Nothing rings before the snooze is over, not even the next regular time.
        var long = daily
        long.snoozedUntil = moment("2026-12-24 12:00")
        #expect(times(rings(long)).prefix(2) == ["2026-12-24 12:00", "2026-12-25 09:00"])
        // Snoozed to exactly the next regular time, it rings once.
        long.snoozedUntil = moment("2026-12-24 09:00")
        #expect(times(rings(long)).prefix(2) == ["2026-12-24 09:00", "2026-12-25 09:00"])
        // A snooze that is over changes nothing.
        long.snoozedUntil = moment("2026-12-23 09:30")
        #expect(times(rings(long)).first == "2026-12-24 09:00")
        // Snoozed ahead of time, the regular time still counts.
        #expect(times(rings(Reminder(id: 1, title: "x", due: due("2026-12-24T09:00"), repeats: .daily, snoozedUntil: moment("2026-12-23 11:00")))).prefix(2) == ["2026-12-23 11:00", "2026-12-24 09:00"])
        #expect(times(rings(Reminder(id: 1, title: "x", due: due("2026-12-23T09:00"), snoozedUntil: moment("2026-12-23 11:00")))) == ["2026-12-23 11:00"])
        #expect(times(rings(Reminder(id: 1, title: "x", snoozedUntil: moment("2026-12-23 11:00")))) == ["2026-12-23 11:00"])
    }

    @Test func ringsOnceOnTheDayTheClockChanges() {
        let c = calendar("America/New_York", "en_US")
        let list = ReminderPlan.rings(for: [Reminder(id: 1, title: "x", due: due("2027-03-13T02:30"), repeats: .daily)], now: moment("2027-03-12 12:00", c), calendar: c)
        #expect(list.prefix(3).map { wall($0.date, c) } == ["2027-03-13 02:30:00", "2027-03-14 03:00:00", "2027-03-15 02:30:00"])
    }

    /// Any mixture of reminders at any time and place.
    @Test(arguments: 0..<8)
    func holdsForAnyList(_ seed: Int) {
        var random = Seeded(seed)
        for _ in 0..<25 {
            let c = calendar(random.pick(["Asia/Kolkata", "America/New_York", "Australia/Lord_Howe", "Africa/Cairo"]))
            let now = Date(timeIntervalSince1970: Double(random.number(1_800_000_000...1_830_000_000)))
            let reminders = (1...random.number(1...12)).map { id -> Reminder in
                let day = Due(now, hasTime: false, calendar: c).adding(days: random.number(-40...40), calendar: c)
                let due = random.oneIn(6) ? nil : Due(year: day.year, month: day.month, day: day.day, minutes: random.oneIn(3) ? nil : random.number(0...1439))
                let repeats = random.pick([Repeat.never, .daily, .weekdays, .weekly, .monthly(day: random.number(1...31)), .yearly(month: day.month, day: day.day)])
                return Reminder(id: id, title: "r\(id)", due: due, repeats: due == nil ? .never : repeats, snoozedUntil: random.oneIn(4) ? now + Double(random.number(-90_000...200_000)) : nil)
            }
            let rings = ReminderPlan.rings(for: reminders, now: now, calendar: c)
            #expect(rings.count <= ReminderPlan.limit)
            #expect(rings.allSatisfy { $0.date > now })
            #expect(rings.map(\.date) == rings.map(\.date).sorted())
            #expect(Set(rings.map(\.id)).count == rings.count)
            #expect(rings == ReminderPlan.rings(for: reminders.shuffled(using: &random), now: now, calendar: c))
            for reminder in reminders {
                let own = rings.filter { $0.reminderID == reminder.id }
                if let next = reminder.ringsAt(calendar: c), next > now, rings.count < ReminderPlan.limit { #expect(own.first?.date == next, "the first ring is what the list shows") }
                if let snoozed = reminder.snoozedUntil { #expect(own.allSatisfy { $0.date >= snoozed }) }
                if reminder.repeats == .never { #expect(own.count <= 1) }
            }
            for ring in rings {
                // macOS is given only the parts, and has to arrive at the same moment.
                #expect(ring.parts.timeZone == nil && ring.parts.calendar?.identifier == .gregorian)
                // Only a snooze into the second of two equal hours can't be told apart from the first.
                let isSecond = [1800.0, 3600].contains { wall(ring.date - $0, c) == wall(ring.date, c) }
                #expect(c.date(from: ring.parts).map { abs($0.timeIntervalSince(ring.date)) < 1 } == true || isSecond)
            }
        }
    }
}

/// Written down for today, without a time, when nine o'clock has passed.
@Suite struct LateStarts {
    private let calendar = VersoLogicTests.calendar()
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 23) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
    private let today = Due(year: 2026, month: 12, day: 23)

    @Test func theEveningStandsIn() {
        func start(_ now: Date, _ due: Due? = nil) -> Date? { ReminderPlan.lateStart(of: due ?? today, now: now, calendar: calendar) }
        #expect(start(at(8, 59)) == nil, "nine is still to come")
        #expect(start(at(9)) == at(18) && start(at(12)) == at(18) && start(at(17, 29)) == at(18))
        #expect(start(at(17, 30)) == at(18, 30) && start(at(21, 10)) == at(22, 10), "in an hour")
        #expect(start(at(23, 10)) == at(23, 55) && start(at(23, 59)) == at(0, 0, day: 24), "but never much later than today")
        #expect(start(at(12), Due(year: 2026, month: 12, day: 24)) == nil && start(at(12), Due(year: 2026, month: 12, day: 22)) == nil, "only today")
        #expect(start(at(12), Due(year: 2026, month: 12, day: 23, minutes: 8 * 60)) == nil, "a time that was given is meant")
    }

    @Test func itRingsOnceTodayAndThenAsUsual() {
        let now = at(12), evening = ReminderPlan.lateStart(of: today, now: now, calendar: calendar)
        let once = Reminder(id: 1, title: "Call mom", due: today, snoozedUntil: evening)
        #expect(ReminderPlan.rings(for: [once], now: now, calendar: calendar).map(\.date) == [at(18)])
        let daily = Reminder(id: 2, title: "Stretch", due: today, repeats: .daily, snoozedUntil: evening)
        #expect(ReminderPlan.rings(for: [daily], now: now, calendar: calendar).prefix(3).map(\.date) == [at(18), at(9, day: 24), at(9, day: 25)])
    }
}

@Suite struct NextChange {
    private func next(_ reminders: [Reminder] = [], _ issues: [VersoCore.Issue] = [], at now: String, zone: String = "Asia/Kolkata") -> String {
        let c = calendar(zone)
        return wall(ReminderPlan.nextChange(for: reminders, issues: issues, now: moment(now, c), calendar: c), c)
    }
    private func issue(_ dueText: String?, done: Bool = false) -> VersoCore.Issue {
        VersoCore.Issue(id: 1, projectID: 1, key: "ME-1", title: "x", details: "", kind: .task, priority: .medium, columnID: 1, position: 0, labels: [], due: dueText.map(due), createdAt: .now, completedAt: done ? .now : nil, stepsDone: 0, stepsTotal: 0)
    }

    @Test func isMidnightAtTheLatest() {
        #expect(next(at: "2026-12-23 10:00") == "2026-12-24 00:00:00")
        #expect(next(at: "2026-12-24 00:00") == "2026-12-25 00:00:00")
        #expect(next(at: "2027-04-29 10:00", zone: "Africa/Cairo") == "2027-04-30 01:00:00")
    }

    @Test func isTheNextRing() {
        #expect(next([Reminder(id: 1, title: "x", due: due("2026-12-23T09:00")), Reminder(id: 2, title: "x", due: due("2026-12-23T17:00")), Reminder(id: 3, title: "x", due: due("2026-12-23T16:00"))], at: "2026-12-23 10:00") == "2026-12-23 16:00:00")
        #expect(next([Reminder(id: 1, title: "x", due: due("2026-12-23T16:00"), snoozedUntil: moment("2026-12-23 15:00"))], at: "2026-12-23 10:00") == "2026-12-23 15:00:00")
        #expect(next([Reminder(id: 1, title: "x", due: due("2026-12-25T16:00"))], at: "2026-12-23 10:00") == "2026-12-24 00:00:00")
    }

    /// A card turns late at its due time, not at the next midnight.
    @Test func isWhenATaskBecomesLate() {
        #expect(next([], [issue("2026-12-23T17:00"), issue("2026-12-23T18:00")], at: "2026-12-23 10:00") == "2026-12-23 17:00:00")
        #expect(next([], [issue("2026-12-23T17:00", done: true), issue("2026-12-23T09:00"), issue("2026-12-23"), issue(nil)], at: "2026-12-23 10:00") == "2026-12-24 00:00:00")
    }
}
