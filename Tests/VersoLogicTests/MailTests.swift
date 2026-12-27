import Foundation
import Testing
@testable import VersoCore

private let home = "anna@example.com", inbox = "https://mail.google.com/mail/?authuser=anna%40example%2Ecom"
private func mail(_ id: Int, _ sender: String, _ subject: String, thread: Int? = nil, daysAgo: Double = 0) -> Mail { Mail(id: "\(id)", thread: "\(thread ?? id)", sender: sender, subject: subject, date: .now.addingTimeInterval(-daysAgo * 86400)) }

@Suite("New mail")
struct MailTests {
    private let picks = MailPicks(people: ["Ben"], profile: .personal)
    private func watch(_ state: WatchState = WatchState(), _ picks: MailPicks? = nil) -> Watch { Watch(id: 1, name: home, source: .mail(address: home, picks: picks ?? self.picks), rule: .everything, state: state) }
    /// One look after the other, the way the engine does it: what is known has no words any more.
    private func look(_ state: WatchState, _ all: [Mail], unread: Set<Int> = []) -> (WatchState, AlertDraft?) {
        let known = state.seenItems.map(Set.init), new = known.map { known in all.filter { !known.contains($0.id) && !unread.contains(Int($0.id) ?? 0) } } ?? Array(all.prefix(1))
        return WatchJudge.judge(watch(state), .found(Mail.finding(MailLook(ids: all.map(\.id), mails: new), home, picks, known: state)), now: .now)
    }

    @Test func onlyWhatComesAfterTheFirstLookIsTold() throws {
        let old = [mail(3, "Shop", "Sale"), mail(2, "Ben", "Lunch?")]
        var (state, alert) = look(WatchState(), old)
        #expect(alert == nil && state.value == "2 important mails" && state.seenItems == ["3", "2"])
        (state, alert) = look(state, old)
        #expect(alert == nil)
        (state, alert) = look(state, [mail(255, "Anna Schmidt", "Contract for signature")] + old)
        #expect(alert == AlertDraft(title: "Anna Schmidt", body: "Contract for signature", details: [Detail("In", home)], link: inbox + "#all/ff"), "who, what about, which account, and a way there")
        (state, alert) = look(state, [mail(255, "Anna Schmidt", "Contract for signature")] + old)
        #expect(alert == nil, "once")
        // Read over there, and marked as unread again
        (state, alert) = look(state, old)
        #expect(alert == nil && state.value == "2 important mails")
        (state, alert) = look(state, [mail(255, "Anna Schmidt", "Contract for signature")] + old)
        #expect(alert == nil, "not again either")
        (state, alert) = look(state, [])
        #expect(alert == nil && state.value == "Nothing new")
    }

    @Test func severalAtOnce() throws {
        let state = look(WatchState(), []).0
        #expect(state.seenItems == [], "an empty inbox was looked at as well")
        var alert = try #require(look(state, [mail(12, "Ben", "Re: Lunch?", thread: 10), mail(11, "Ben", "Lunch?", thread: 10)]).1)
        #expect(alert.title == "Ben" && alert.body == "Re: Lunch?" && alert.link == inbox + "#all/a", "a conversation counts once, with the last that was said in it")
        alert = try #require(look(state, (0..<6).map { mail(40 - $0, "Person \($0)", "Matter \($0)") }).1)
        #expect(alert.title == "6 new mails" && alert.link == inbox)
        #expect(alert.body == "Person 0: Matter 0\nPerson 1: Matter 1\nPerson 2: Matter 2\nPerson 3: Matter 3\nand 2 more")
        #expect(alert.details == [Detail("In", home), Detail("Person 4", "Matter 4"), Detail("Person 5", "Matter 5")])
        // More than could be read
        alert = try #require(look(state, (0..<60).map { mail(100 - $0, "P\($0)", "M") }, unread: Set(41...50)).1)
        #expect(alert.title == "60 new mails" && alert.body.hasSuffix("and 56 more") && alert.details.count == 13)
        #expect(look(state, [mail(1, "A", "B")], unread: [1]).1 == nil, "nothing is said about one that nobody knows anything about")
    }

    /// Somebody with hundreds of unread mails reads a few, and older ones come into sight. Or marks one from last week as unread.
    @Test func whatWasThereBeforeIsNotNew() throws {
        var (state, alert) = look(WatchState(), (1...200).reversed().map { mail($0 + 1000, "Old", "Mail", daysAgo: 3) })
        #expect(alert == nil && state.lookedAt.map { abs($0.timeIntervalSinceNow) < 5 * slowness } == true)
        let older = (1...60).reversed().map { mail($0, "Older", "Mail", daysAgo: 5) }
        (state, alert) = look(state, [mail(2000, "Ben", "Lunch?")] + older, unread: Set(1...11))
        #expect(alert?.title == "Ben" && alert?.body == "Lunch?", "only the one that has just come: \(alert?.title ?? "none")")
        #expect(state.seenItems?.contains("1") == true, "the others are known from then on")
        #expect(look(state, older).1 == nil)
        // After a few days without a look, all that came in between is new.
        state.lookedAt = .now.addingTimeInterval(-3 * 86400)
        #expect(look(state, [mail(3001, "A", "1", daysAgo: 0.5), mail(3000, "B", "2", daysAgo: 2.9)] + older).1?.title == "2 new mails")
        // The clock of this Mac was a week ahead.
        state.lookedAt = .now.addingTimeInterval(7 * 86400)
        #expect(look(state, [mail(4000, "C", "3")]).1?.title == "C")
    }

    @Test func unreadAgain() throws {
        let now = Date.now, order = MailOrder(validity: 3, next: 101)
        func check(_ known: WatchState, _ mails: [Mail], _ uids: [String: UInt32], opening: MailOrder? = nil) -> (WatchState, AlertDraft?) {
            var look = MailLook(ids: uids.keys.sorted(by: >), mails: mails)
            (look.order, look.uids) = (opening, uids)
            return WatchJudge.judge(watch(known), .found(Mail.finding(look, home, picks, known: known, now: now)), now: now)
        }
        // Already read when the inbox was opened. An hour later it is marked as unread.
        var state = check(WatchState(), [], [:], opening: order).0
        state.lookedAt = now - 3600
        let old = mail(1, "Old", "Read", daysAgo: 0.1), new = mail(3, "New", "Hello")
        let (next, alert) = check(state, [new, old], ["3": 101, "2": 100, "1": 99], opening: order)
        #expect(alert?.title == "New" && next.seenItems == ["3", "2", "1"], "even one without headers has a UID")
        #expect(check(state, [old], ["1": 99], opening: order).1 == nil)
        #expect(check(state, [new], ["3": 102, "2": 101], opening: order).1?.title == "2 new mails")
        #expect(check(state, [mail(4, "Back", "Moved", daysAgo: 2)], ["4": 102], opening: order).1 == nil)
        for hours in [-9, 9] {
            #expect(check(state, [mail(3, "New", "Hello", daysAgo: Double(hours) / 24)], ["3": 101], opening: order).1?.title == "New")
        }
        // A message arrived after opening, before the search. Another with a smaller UID only shows up next time.
        let during = check(state, [new], ["3": 103], opening: order)
        #expect(during.1?.title == "New" && during.0.mailOrder == order)
        let later = check(during.0, [new, mail(2, "Also new", "Hello")], ["3": 103, "2": 102], opening: MailOrder(validity: 3, next: 104))
        #expect(later.1?.title == "Also new" && later.0.mailOrder?.next == 104)
        let reset = MailOrder(validity: 4, next: 2)
        #expect(check(state, [old], ["1": 1], opening: reset).1?.title == "Old")
        let silent = check(state, [old], ["1": 1])
        #expect(silent.1?.title == "Old" && silent.0.mailOrder == nil)
        let previous = #"{"failures":0,"problemReported":false,"recentAlerts":[],"seenItems":[],"lookedAt":123}"#
        let older = try JSONDecoder().decode(WatchState.self, from: Data(previous.utf8))
        #expect(older.mailOrder == nil && check(older, [old], ["1": 1], opening: order).1?.title == "Old")
        for trouble in [CheckResult.unreadable("No"), .offline, .down("Busy")] {
            let failed = WatchJudge.judge(watch(state), trouble, now: now).0
            #expect(failed.mailOrder == order && failed.lookedAt == state.lookedAt && failed.seenItems == [])
        }
    }

    @Test func oddOnes() {
        let state = look(WatchState(), []).0
        #expect(look(state, [mail(1, "", "")]).1.map { $0.title == "Somebody" && $0.body == "(no subject)" } == true)
        #expect(look(state, [Mail(id: "x", thread: "not a number", sender: "A", subject: "B", date: .now)]).1?.link == inbox, "at least to the inbox")
        #expect(Mail.link(to: "18446744073709551615", in: home) == inbox + "#all/ffffffffffffffff" && Mail.link(to: "-1", in: home) == inbox)
        #expect(Mail.link(in: "a+b&c=d#e@x.com") == "https://mail.google.com/mail/?authuser=a%2Bb%26c%3Dd%23e%40x%2Ecom")
        #expect(Fetcher.webURL(inbox + "#all/ff")?.absoluteString == inbox + "#all/ff", "it is a link that Verso opens")
        for count in [0, 1, 2] { #expect(Mail.finding(MailLook(ids: (0..<count).map(String.init), mails: []), home, MailPicks(isAll: true), known: WatchState()).value == ["Nothing new", "1 unread mail", "2 unread mails"][count]) }
        #expect(Mail.finding(MailLook(ids: ["1"], mails: [mail(1, "A", "B")]), home, picks, known: WatchState()).details == [Detail("Latest", "A: B")], "so that one can see that it works")
    }

    @Test func whatIsTyped() {
        for (typed, address) in [(" Anna@Example.com ", home), ("a.b+c@mail.example.co.in", "a.b+c@mail.example.co.in"), ("o'neil@x.org", "o'neil@x.org")] { #expect(Mail.address(typed) == address) }
        for wrong in ["", "anna", "anna@", "@x.com", "anna@x", "a b@x.com", "a@b@c.com", "anna@x.com\r\nLOGOUT", "änna@x.com", "a\"b@x.com", "https://x.com", String(repeating: "a", count: 260) + "@x.com"] { #expect(Mail.address(wrong) == nil, "\(wrong)") }
        #expect(Mail.password("abcd efgh ijkl mnop") == "abcdefghijklmnop" && Mail.password(" abcdefghijklmnop\n") == "abcdefghijklmnop")
        for wrong in ["", "abcd efgh ijkl", "hunter2", "my real pass-word!", "abcdéfghijklmnop"] { #expect(Mail.password(wrong) == nil, "\(wrong)") }
        #expect(Mail.passwords(for: home).absoluteString == "https://myaccount.google.com/apppasswords?authuser=anna%40example%2Ecom" && Mail.passwords(for: nil).absoluteString == "https://myaccount.google.com/apppasswords")
    }

    /// It is kept in the database, so what is written today has to be readable tomorrow.
    @Test func howItIsKept() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let source = WatchSource.mail(address: home, picks: picks), text = #"{"mail":{"address":"anna@example.com","picks":{"isAll":false,"people":["Ben"],"profile":"personal"}}}"#
        #expect(String(decoding: try encoder.encode(source), as: UTF8.self) == text)
        #expect(try JSONDecoder().decode(WatchSource.self, from: Data(text.utf8)) == source)
        #expect(source.usesHeaders && !source.isInstant && source.address == "https://imap.gmail.com" && source.link == inbox)
    }

    private struct Line: MailLine {
        let answer: Result<MailLook, MailTrouble>
        func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook { try answer.get() }
    }

    @Test func trouble() async {
        // Something that answers when the checker wants to know whether this Mac is online would need a server. This address has none.
        func check(_ answer: Result<MailLook, MailTrouble>, _ headers: [String: String] = ["app-password": "x"]) async -> CheckResult {
            await Checker(fetcher: Fetcher(silence: 1, total: 1), onlineProbe: "http://127.0.0.1:1/", mail: Line(answer: answer)).check(.mail(address: home, picks: picks), headers: headers)
        }
        #expect(await check(.failure(.refused("Make a new one."))) == .unreadable("Make a new one."))
        #expect(await check(.failure(.offline)) == .offline)
        #expect(await check(.failure(.failed("It dropped"))) == .offline, "when this Mac isn’t online either, Gmail is not to blame")
        #expect(await check(.success(MailLook(ids: [], mails: [])), [:]) == .unreadable("It needs an app password"))
        if case .found(let seen) = await check(.success(MailLook(ids: ["1"], mails: [mail(1, "A", "B")]))) { #expect(seen.details == [Detail("Latest", "A: B")]) } else { Issue.record("it was found") }
        // A password that is not accepted is tried less and less often, so nobody gets locked out.
        var state = WatchState(), waits: [Double] = []
        let watch = Watch(id: 1, name: home, source: .mail(address: home, picks: picks), rule: .everything, every: 120)
        for _ in 0..<8 { state = WatchJudge.judge(Watch(id: 1, name: home, source: watch.source, rule: .everything, every: 120, state: state), .unreadable("No"), now: .now).0; waits.append(WatchJudge.delay(after: .unreadable("No"), for: watch, state: state)) }
        #expect(waits == [240, 480, 960, 1920, 3840, 3840, 3840, 3840] && state.problemReported)
    }
}

@Suite("Whose time it is")
struct TurnTests {
    private let india = calendar(), usual = CalendarChoices()
    private func opens(_ profile: Profile, _ now: String, _ choices: CalendarChoices? = nil, chosen: Profile? = nil) -> String? {
        (choices ?? usual).opens(profile, after: moment(now, india), chosen: chosen, calendar: india).map { String(wall($0, india).dropLast(3)) }
    }

    @Test func aUsualWeek() {
        #expect(opens(.personal, "2026-12-24 10:00") == "2026-12-24 18:45" && opens(.work, "2026-12-24 10:00") == nil, "a Thursday")
        #expect(opens(.personal, "2026-12-24 09:29") == nil && opens(.work, "2026-12-24 09:29") == "2026-12-24 09:30")
        #expect(opens(.personal, "2026-12-24 09:30") == "2026-12-24 18:45" && opens(.work, "2026-12-24 09:30") == nil, "to the minute")
        #expect(opens(.personal, "2026-12-24 18:45") == nil && opens(.work, "2026-12-24 18:45") == "2026-12-25 09:30")
        #expect(opens(.work, "2026-12-25 20:00") == "2026-12-28 09:30", "over the weekend")
        #expect(opens(.personal, "2026-12-26 11:00") == nil && opens(.work, "2026-12-26 11:00") == "2026-12-28 09:30")
    }

    @Test func otherHours() {
        var night = CalendarChoices(); (night.from, night.until) = (22 * 60, 6 * 60)
        #expect(opens(.personal, "2026-12-24 23:00", night) == "2026-12-25 06:00" && opens(.personal, "2026-12-25 05:59", night) == "2026-12-25 06:00" && opens(.work, "2026-12-25 05:59", night) == nil)
        #expect(opens(.work, "2026-12-26 07:00", night) == "2026-12-28 22:00", "Friday’s ends on Saturday")
        var rare = CalendarChoices(); rare.workdays = [2]
        #expect(opens(.work, "2026-12-28 20:00", rare) == "2027-01-04 09:30", "a week later")
        var never = CalendarChoices(); never.workdays = []
        #expect(opens(.work, "2026-12-24 10:00", never) == nil && opens(.personal, "2026-12-24 10:00", never) == nil, "without work, nothing has to wait")
        #expect(opens(.personal, "2026-12-24 10:00", chosen: .personal) == nil && opens(.work, "2026-12-24 10:00", chosen: .personal) == "2026-12-25 00:00", "picked by hand, until midnight")
        #expect(opens(.personal, "2026-12-26 10:00", chosen: .work) == "2026-12-27 00:00")
    }

    /// Whatever the hours, one of the two is always on, and each comes on exactly when it says.
    @Test func neverBothAndNeverNeither() {
        var random = Seeded(7)
        for zone in ["Asia/Kolkata", "America/New_York", "Australia/Lord_Howe"] {
            let calendar = calendar(zone)
            for _ in 0..<250 {
                var choices = CalendarChoices()
                (choices.from, choices.until) = (random.number(0...1439), random.number(0...1439))
                choices.workdays = Set((1...7).filter { _ in random.oneIn(2) })
                // Around the days on which the clocks change there
                let start = moment(["2026-03-06 00:00", "2026-10-30 00:00", "2026-04-03 00:00", "2026-10-02 00:00"][random.number(0...3)], calendar), now = start.addingTimeInterval(Double(random.number(0...5 * 86400)))
                let work = choices.opens(.work, after: now, chosen: nil, calendar: calendar), personal = choices.opens(.personal, after: now, chosen: nil, calendar: calendar)
                guard choices.hasWork else { #expect(work == nil && personal == nil); continue }
                #expect((work == nil) != (personal == nil), "\(choices.from) to \(choices.until), \(choices.workdays), \(wall(now, calendar))")
                guard let next = work ?? personal else { continue }
                let profile: Profile = work == nil ? .personal : .work
                #expect(next > now && next.timeIntervalSince(now) < 9 * 86400)
                #expect(choices.opens(profile, after: next, chosen: nil, calendar: calendar) == nil && choices.opens(profile, after: next.addingTimeInterval(-1), chosen: nil, calendar: calendar) == next)
            }
        }
    }
}
