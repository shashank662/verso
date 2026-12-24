import Foundation
import Testing
@testable import VersoCore

/// Wednesday morning, 23 December 2026. Tasks have a person unless `people` is nil.
private func parser(_ people: [String]? = []) -> QuickParse {
    QuickParse(now: moment("2026-12-23 10:00"), calendar: calendar(), locale: Locale(identifier: "en_IN"), people: people)
}

/// "@anna" in a task, for those who switched it on.
@Suite struct Mentions {
    @Test(arguments: [
        ("Fix the login @anna", "Fix the login", "Anna"),
        ("@anna fix the login", "Fix the login", "Anna"),
        ("@Anna fix the login", "Fix the login", "Anna"),
        ("Fix the login @anna !high", "Fix the login", "Anna"),
        ("!high @anna fix the login", "Fix the login", "Anna"),
        ("Fix the login #auth @anna #web", "Fix the login", "Anna"),
        ("Fix the login @anna by friday", "Fix the login", "Anna"),
        ("Fix the login by friday @anna", "Fix the login", "Anna"),
        ("Fix the login @anna @ 5pm", "Fix the login", "Anna"),
        ("bug: @anna fix the login", "Fix the login", "Anna"),
        ("@anna bug: fix the login", "Fix the login", "Anna"),
        ("@anna: fix the login", "Fix the login", "Anna"),
        ("@anna, fix the login", "Fix the login", "Anna"),
        // Out of somebody's meeting notes
        ("- @anna: fix the login", "- fix the login", "Anna"),
        ("[ ] @anna: fix the login by friday", "[ ] fix the login", "Anna"),
        ("- @anna fix the login", "- fix the login", "Anna"),
        ("Fix the login (@anna)", "Fix the login", "Anna"),
        ("Fix the login (@anna by friday)", "Fix the login", "Anna"),
        ("Fix the login [@anna]", "Fix the login", "Anna"),
        ("Fix the login, @anna", "Fix the login", "Anna"),
        ("Fix the login - @anna", "Fix the login", "Anna"),
        ("Fix the login @anna.", "Fix the login.", "Anna"),
        ("Fix the login? @anna", "Fix the login?", "Anna"),
        ("Fix the login 🔥@anna", "Fix the login 🔥", "Anna"),
        ("Fix the login\n@anna", "Fix the login", "Anna"),
        ("Fix  the   login \t @anna  ", "Fix the login", "Anna"),
        // Names of all kinds
        ("Fix the login @\"Anna Berg\"", "Fix the login", "Anna Berg"),
        ("Fix the login @“Anna Berg” by friday", "Fix the login", "Anna Berg"),
        ("@\" anna  maria berg \" fix the login", "Fix the login", "Anna Maria Berg"),
        ("Fix the login @\"Berg, Anna (QA)\"", "Fix the login", "Berg, Anna (QA)"),
        ("Fix the login @anna_berg", "Fix the login", "Anna Berg"),
        ("Fix the login @jean-luc", "Fix the login", "Jean-Luc"),
        ("Fix the login @O'Sullivan", "Fix the login", "O'Sullivan"),
        ("Fix the login @D’Angelo", "Fix the login", "D’Angelo"),
        ("Fix the login @McDonald", "Fix the login", "McDonald"),
        ("Fix the login @QA", "Fix the login", "QA"),
        ("Fix the login @anna2", "Fix the login", "Anna2"),
        ("Fix the login @josé", "Fix the login", "José"),
        ("Fix the login @jose\u{301}", "Fix the login", "Jose\u{301}"),
        ("Fix the login @अनीता", "Fix the login", "अनीता"),
        ("Fix the login @王小明", "Fix the login", "王小明"),
        ("Fix the login @may", "Fix the login", "May"),
        ("Fix the login @\"Friday\"", "Fix the login", "Friday"),
        ("Fix the login @j", "Fix the login", "J"),
    ])
    func areFoundAnywhere(_ text: String, _ title: String, _ person: String) {
        let parsed = parser().issue(text)
        #expect(parsed.title == title)
        #expect(parsed.person == person)
    }

    /// A title with a hole in it has to be typed again.
    @Test(arguments: [
        ("Ask @anna about the login", "Ask Anna about the login"),
        ("Fix @anna's login", "Fix Anna's login"),
        ("@anna’s login is slow", "Anna’s login is slow"),
        ("@james' login is slow", "James' login is slow"),
        ("1:1 with @anna", "1:1 with Anna"),
        ("1:1 with @anna !high tomorrow at 5", "1:1 with Anna"),
        ("Talk to #team @anna by friday", "Talk to Anna"),
        ("Waiting for @anna.", "Waiting for Anna."),
        ("Plan the release (with @anna)", "Plan the release (with Anna)"),
        ("Fix the login by @anna by friday", "Fix the login by Anna"),
        ("Fix the login for @\"Anna Berg\"", "Fix the login for Anna Berg"),
        ("Call @anna", "Call Anna"),
        ("@anna to review the login", "Anna to review the login"),
        ("@anna by friday to review the login", "Anna to review the login"),
        ("!high @anna and Ben: review the login", "Anna and Ben: review the login"),
        ("@anna has no access", "Anna has no access"),
        ("bug: @anna reported a crash", "Anna reported a crash"),
        ("Find out who is @anna", "Find out who is Anna"),
        // These only end or begin like a word that needs somebody.
        ("Undo @anna", "Undo"),
        ("Fix the for-loop @anna", "Fix the for-loop"),
        ("@anna island page is slow", "Island page is slow"),
        ("@anna to-do list is slow", "To-do list is slow"),
    ])
    func stayInTheSentenceTheyAreNeededIn(_ text: String, _ title: String) {
        #expect(parser().issue(text).title == title)
        #expect(!parser().issue(text).person.isEmpty)
    }

    /// Nobody is found, and everything else is the same as without people.
    @Test(arguments: [
        "Mail anna@example.com", "a@b", "a@b.com", "x@anna y", "anna@", "git@github.com:x/y", "Standup @ 5pm", "Standup @5pm", "Standup @5", "Standup @10:15 tomorrow", "Lunch @noon", "Lunch @ noon friday", "Ship it @friday", "Lunch @home", "Meet @Office at 5",
        "Ship it @Tomorrow", "@", "@ ", " @ ", "@@", "@@anna", "Fix @", "@ anna", "@-anna", "@_anna", "@.anna", "@#anna", "@!high", "@2x icons", "@3rd floor", "read https://x.com/@anna", "https://x.com/@anna/1",
        "@types/node", "@anna/@ben", "@anna.berg", "@anna@example.com", "@example.com", "“@anna”", "\"@anna\"", "'@anna'", "`@anna` stays", "<@anna>", "=@anna", "100%@anna", "@\"\"", "@\"  \"", "@\"123\"", "@\"🔥\"",
        "@\"Anna Berg", "@\"Anna\nBerg\"", "@“”", "@(anna)", "@{anna}", "@/anna", "@\\anna", "@\u{301}anna", "@🔥", "@\u{200B}anna", "\u{200B}@anna", "＠anna", "@anna–ben", "@anna\u{200D}ben", "@" + String(repeating: "a", count: 61),
        "@\"" + String(repeating: "a b", count: 21) + "\"",
    ])
    func areNotJustAnyAt(_ text: String) {
        let parsed = parser(["Anna", "Ben"]).issue(text)
        #expect(parsed.person == "")
        #expect(parsed == parser(nil).issue(text))
    }

    @Test func areOnlyForTasks() {
        for text in ["Ask @anna", "@anna", "@\"Anna Berg\" said so"] {
            #expect(parser(["Anna"]).idea(text) == parser(nil).idea(text) && parser(["Anna"]).idea(text).title == text)
            #expect(parser(["Anna"]).reminder(text) == parser(nil).reminder(text) && parser(["Anna"]).reminder(text).title == text)
        }
    }

    /// Off is how it always was.
    @Test func meanNothingWhileTasksHaveNoPerson() {
        for text in ["Fix the login @anna", "@anna fix it", "Fix it @\"Anna Berg\"", "Ask @anna about it", "@anna"] {
            #expect(parser(nil).issue(text) == QuickParse.Parsed(title: text))
        }
        let parsed = parser(nil).issue("Fix login @anna !high #auth by friday")
        #expect((parsed.title, parsed.labels, parsed.priority, parsed.due, parsed.person) == ("Fix login @anna", ["auth"], .high, due("2026-12-25"), ""))
    }

    /// When a name was all there is, it is what was typed.
    @Test func leaveATitleBehind() {
        for text in ["@anna", "@anna !high", "@\"Anna Berg\" by friday #work", "bug: @anna", "@anna 5"] {
            #expect(parser().issue(text).title == text)
            #expect(parser().issue(text).person.hasPrefix("Anna"))
        }
    }

    /// One task, one person. Whoever else is in there stays where they were typed.
    @Test func onlyOneOfThem() {
        func read(_ text: String, _ people: [String] = []) -> [String] { let parsed = parser(people).issue(text); return [parsed.person, parsed.title] }
        #expect(read("Fix it @anna @ben") == ["Anna", "Fix it @ben"])
        #expect(read("Fix it @ben, @anna") == ["Ben", "Fix it, @anna"])
        #expect(read("Fix it @anna @ben", ["Ben"]) == ["Ben", "Fix it @anna"], "somebody known, before one who may not be a person at all")
        #expect(read("Remove @MainActor from the store @anna", ["Anna Berg"]) == ["Anna Berg", "Remove @MainActor from the store"])
        #expect(read("Handover from @anna to @ben", ["Anna", "Ben"]) == ["Anna", "Handover from Anna to @ben"])
        #expect(read("Fix it @anna by friday @ben") == ["Anna", "Fix it @ben"] && read("@anna @ben fix it") == ["Anna", "@ben fix it"])
        #expect(read("Fix it @anna_berg #web @\"Ben O.\" @anna") == ["Anna Berg", "Fix it @\"Ben O.\" @anna"], "as typed, with quotes and all")
    }

    // MARK: Known in another spelling

    @Test(arguments: [
        (["Anna Berg"], "@anna", "Anna Berg"), (["Anna Berg"], "@ANNA", "Anna Berg"), (["Anna"], "@anna", "Anna"), (["Ben", "Anna Berg", "Priya"], "@anna", "Anna Berg"),
        // Written out, with and without quotes
        (["Anna Berg"], "@anna berg", "Anna Berg"), (["Anna Berg"], "@\"anna berg\"", "Anna Berg"), (["Anna Berg"], "@anna_berg", "Anna Berg"), (["Anna Berg", "Anna Berg Lund"], "@anna berg lund", "Anna Berg Lund"),
        // The whole name counts more than the beginning of a longer one, and of two that start the same it is neither.
        (["Anna", "Anna Berg"], "@anna", "Anna"), (["Anna", "Anna Berg"], "@anna berg", "Anna Berg"), (["Anna Berg", "Anna Lind"], "@anna", "Anna"), (["Anna Berg", "Anna Lind"], "@anna lind", "Anna Lind"),
        (["José Ruiz"], "@jose", "José Ruiz"), (["Zoe"], "@Zoë", "Zoe"), (["McDonald"], "@mcdonald", "McDonald"), (["Anna-Lena Berg"], "@anna", "Anna-Lena Berg"), (["Anna-Lena Berg"], "@anna-lena", "Anna-Lena Berg"),
        (["Łukasz"], "@łukasz", "Łukasz"), (["अनीता शर्मा"], "@अनीता", "अनीता शर्मा"), (["Noon"], "@noon", "Noon"), (["Sunday Ade"], "@sunday", "Sunday Ade"),
        // Somebody else after all
        (["Anna Berg"], "@berg", "Berg"), (["Anna Berg"], "@ann", "Ann"), (["Anna"], "@anna-lena", "Anna-Lena"), (["Anna"], "@annabel", "Annabel"), (["Anna"], "@\"anna berg\"", "Anna Berg"),
    ])
    func becomesWhoeverIsMeant(_ people: [String], _ typed: String, _ person: String) {
        for (text, title) in [("Fix it \(typed)", "Fix it"), ("\(typed) fix it", "Fix it"), ("Fix it \(typed) by friday", "Fix it"), ("Fix it, \(typed)!", "Fix it!")] {
            let parsed = parser(people).issue(text)
            #expect(parsed.person == person && parsed.title == title, "\(text) → \(parsed.person), “\(parsed.title)”")
        }
    }

    @Test func aLongerNameIsNotTheShorterOneWithSomethingLeftOver() {
        #expect(parser(["Anna Berg"]).issue("Fix it @anna bergen").title == "Fix it Anna bergen", "nothing that was typed is lost")
        #expect(parser(["Anna Berg"]).issue("@anna berg-lund fix it").title == "Berg-lund fix it")
        #expect(parser(["Anna Berg"]).issue("Fix @anna berg's login").title == "Fix Anna Berg's login")
    }

    // MARK: Next to everything else

    /// Whatever is understood around a label is understood around a person as well.
    @Test(arguments: [
        "Ship it friday *", "Ship it * friday", "Ship it friday * at 5pm", "Ship it friday, *, 5pm", "* ship it friday 5pm", "Ship it by friday, *", "Ship it * by friday, then deploy", "Ship it by 6pm * on friday and rest",
        "Ship it !high * friday", "* story: ship it !low", "Ship * page by friday", "Ship it in 2 weeks *", "* !!! ship it before 31st march", "Ship it @ 5pm *", "Ship it *…", "Fix login\n*\nby friday",
    ])
    func aPersonIsNeverInTheWay(_ text: String) {
        let label = parser().issue(text.replacing("*", with: "#Anna")), person = parser().issue(text.replacing("*", with: "@Anna"))
        #expect(person.person == "Anna" && label.labels == ["anna"])
        #expect((person.title, person.due, person.kind, person.priority) == (label.title, label.due, label.kind, label.priority))
    }

    @Test func withEverythingAtOnce() {
        let parsed = parser(["Anna Berg"]).issue("bug: login fails on Safari #auth !urgent @anna #web by friday 5pm")
        #expect((parsed.title, parsed.person, parsed.labels, parsed.kind, parsed.priority, parsed.due) == ("Login fails on Safari", "Anna Berg", ["auth", "web"], .bug, .urgent, due("2026-12-25T17:00")))
        let middle = parser().issue("Try #swift with @anna for #work")
        #expect((middle.title, middle.person, middle.labels) == ("Try swift with Anna for", "Anna", ["swift", "work"]), "every word goes back to its own place")
    }

    // MARK: Under stress

    @Test(arguments: 0..<16)
    func survivesAnything(_ seed: Int) {
        var random = Seeded(seed)
        let names = ["Anna", "Anna Berg", "José Ruiz", "O’Brien", "अनीता शर्मा", "Noon", "QA", "🔥"]
        let mentions = ["@", "@anna", "@Anna Berg", "@\"anna berg\"", "@\"", "@jose's", "@noon", "@ben", "@\"Ben", "“@anna”", "@o’brien’s", "@anna_", "(@anna)", "@a@b", "with @anna", "@QA:", "@अनीता"]
        for _ in 0..<150 {
            let text = (0..<random.number(1...4)).map { _ in Nasty.text(&random, pieces: 0...4) + random.pick(mentions) + (random.oneIn(3) ? "" : " ") }.joined()
            let known = names.filter { _ in random.oneIn(2) }, parsed = parser(known).issue(text), off = parser(nil).issue(text)
            #expect(off.person.isEmpty)
            #expect(parsed.person == People.clean(parsed.person) || known.contains(parsed.person), "\(text.debugDescription) is for \(parsed.person.debugDescription)")
            #expect(!(parsed.title + parsed.person).contains { "\u{1}\u{2}\u{3}".contains($0) }, "\(text.debugDescription) became \(parsed.title.debugDescription)")
            // Nothing is made up, and something is always left.
            func letters(_ text: String) -> [Unicode.Scalar] { People.words(text).joined().unicodeScalars.filter(\.properties.isAlphabetic) }
            #expect(parsed.title.isEmpty == off.title.isEmpty && isSubsequence(letters(parsed.title), of: letters(text)), "\(text.debugDescription) became \(parsed.title.debugDescription)")
        }
    }

    private func isSubsequence(_ short: [Unicode.Scalar], of long: [Unicode.Scalar]) -> Bool {
        var rest = long[...]
        for c in short { guard let i = rest.firstIndex(of: c) else { return false }; rest = rest[(i + 1)...] }
        return true
    }

    @Test(arguments: ["@a ", "@", "@@", "@\"", "@\"a\" ", "@\"a ", "@a'a", "@a-", "@a_", "@a’s ", "with @a ", "@anna berg ", "@anna-", "(@a) ", "@5 ", "@\u{301}", "@a\u{301}", "to "])
    func staysQuick(_ piece: String) {
        let text = String(repeating: piece, count: 20_000 / piece.utf8.count), people = (0..<60).map { "Anna Berg \($0)" }
        expectQuick { _ = parser(people).issue("x " + text) }
        expectQuick { _ = parser(people).issue(text + "@anna") }
    }
}

@Suite struct Names {
    @Test(arguments: [
        ("anna", "Anna"), ("  anna \n berg ", "Anna Berg"), ("anna_berg", "Anna Berg"), ("ANNA", "ANNA"), ("McDonald", "McDonald"), ("van Gogh", "van Gogh"), ("o'brien", "O'brien"), ("jean-luc", "Jean-Luc"), ("अनीता", "अनीता"),
        ("", ""), (" \t\n", ""), ("___", ""), ("🔥", "🔥"), (String(repeating: "ab ", count: 40), String(String(repeating: "Ab ", count: 20).dropLast())),
    ])
    func areTidied(_ typed: String, _ name: String) {
        #expect(People.clean(typed) == name)
        #expect(People.clean(name) == name, "and stay as they are from then on")
    }

    @Test func areRecognised() {
        let people = ["Anna Berg", "Ben", "BEN OKAFOR", "🔥", "☂️"]
        #expect(People.same("anna  berg", among: people) == "Anna Berg" && People.same("anna", among: people) == nil && People.same("Ben Okafor", among: people) == "BEN OKAFOR")
        #expect(People.meant(by: "anna", among: people) == "Anna Berg" && People.meant(by: "ben", among: people) == "Ben" && People.meant(by: "ann", among: people) == nil)
        #expect(People.same("🔥", among: people) == "🔥" && People.same("💧", among: people) == nil && People.meant(by: "💧", among: people) == nil, "two without letters are not the same")
        #expect(People.same("", among: people) == nil && People.meant(by: "", among: people) == nil && People.meant(by: "x", among: []) == nil)
        #expect(People.same("ben", among: ["BEN", "ben"]) == "ben", "written exactly like that comes first")
    }

    /// On a chip there is only room for the first name, and that must still be one person.
    @Test func areShortWhereThatIsEnough() {
        let people = ["Anna Berg", "Ben Okafor", "Ben Lind", "Priya", "Jean-Luc Picard", "Dr. Berg", "Berg, Anna", "अनीता शर्मा", "QA 2", "🔥 Team"]
        #expect(people.map { People.short($0, among: people) } == ["Anna", "Ben Okafor", "Ben Lind", "Priya", "Jean-Luc", "Dr. Berg", "Berg, Anna", "अनीता", "QA", "🔥 Team"])
        #expect(People.short("Anna Berg", among: ["Anna Berg", "ANNA"]) == "Anna Berg" && People.short("Anna-Lena Berg", among: ["Anna"]) == "Anna-Lena Berg")
        // What it says there is what can be typed.
        for person in people where People.short(person, among: people) != person { #expect(People.meant(by: People.short(person, among: people), among: people) == person) }
    }

    @Test(arguments: [
        ("Anna Berg", "AB"), ("Anna", "A"), ("Anna Maria Berg", "AB"), ("anna berg", "AB"), ("Jean-Luc Picard", "JP"), ("Anna (QA)", "AQ"), ("Speaker 2", "S2"), ("Berg, Anna", "BA"), ("José", "J"), ("éric", "É"), ("王小明", "王"),
        ("अनीता शर्मा", "अश"), ("🔥", "🔥"), ("- Anna", "A"), ("", ""),
    ])
    func haveInitials(_ name: String, _ initials: String) { #expect(People.initials(of: name) == initials) }
}

@Suite struct WhoHasWhat {
    private typealias Tasks = Filter<IssueGroup>
    private func offered(_ names: [String], _ chosen: String? = nil) -> [String] {
        var filter = Tasks()
        filter.person = chosen
        return filter.people(in: names).map { "\($0.person) \($0.count)" }
    }

    @Test func onlyWhatNarrowsTheListIsOffered() {
        #expect(offered(["Anna", "Ben", "Anna", ""]) == ["Anna 2", "Ben 1"], "whoever has most comes first")
        #expect(offered(["Ben", "Anna"]) == ["Anna 1", "Ben 1"])
        #expect(offered(["Anna", "", ""]) == ["Anna 1"], "one, and tasks that nobody has")
        #expect(offered(["Anna", "Anna"]).isEmpty && offered(["", ""]).isEmpty && offered([]).isEmpty, "all or nothing is no choice")
        // Whoever was chosen can be let go of again.
        #expect(offered(["Anna", "Anna"], "Anna") == ["Anna 2"] && offered(["Ben", ""], "Anna") == ["Ben 1", "Anna 0"] && offered([], "Anna") == ["Anna 0"])
    }

    @Test func narrowing() {
        func allows(_ filter: Tasks, _ person: String, _ labels: [String] = []) -> Bool {
            let issue = VersoCore.Issue(id: 1, projectID: 1, key: "ME-1", title: "x", details: "", kind: .bug, priority: .medium, columnID: 1, position: 0, labels: labels, createdAt: .now, stepsDone: 0, stepsTotal: 0, person: person)
            return filter.allows(issue, labels: labels, person: person, now: .now, calendar: calendar())
        }
        var filter = Tasks()
        #expect(allows(filter, "Anna") && allows(filter, "") && !filter.isActive)
        filter.person = "Anna"
        #expect(allows(filter, "Anna") && !allows(filter, "Anna Berg") && !allows(filter, "") && filter.isActive)
        (filter.labels, filter.group) = (["web"], .bugs)
        #expect(allows(filter, "Anna", ["web"]) && !allows(filter, "Anna"), "everything chosen has to match")
        filter.group = .stories
        #expect(!allows(filter, "Anna", ["web"]))
    }
}
