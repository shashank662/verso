import Foundation
import Testing
@testable import VersoCore

@Suite struct Groups {
    private let now = moment("2026-12-23 10:00"), c = calendar()

    @Test(arguments: [
        (nil, nil, ReminderGroup.someday), ("2026-12-23T09:59", nil, .late), ("2026-12-23T10:00", nil, .late), ("2026-12-22", nil, .late), ("2026-12-23", nil, .today), ("2026-12-23T23:59", nil, .today),
        ("2026-12-24T00:00", nil, .upcoming),
        ("2026-12-24", nil, .upcoming), ("2026-12-20", "2026-12-23 11:00", .today), ("2026-12-20", "2026-12-24 11:00", .upcoming), (nil, "2026-12-23 09:00", .late), (nil, "2026-12-23 11:00", .today),
        ("2027-12-23", nil, .upcoming),
    ] as [(String?, String?, ReminderGroup)])
    func aReminderIsWhereItBelongs(_ day: String?, _ snoozed: String?, _ section: ReminderGroup) {
        let reminder = Reminder(id: 1, title: "x", due: day.map(due), snoozedUntil: snoozed.map { moment($0) })
        #expect(ReminderGroup.sections.filter { $0.contains(reminder, now: now, calendar: c) } == [section])
    }

    /// Never missing from the list and never in it twice, at any moment in any time zone.
    @Test(arguments: 0..<8)
    func everyReminderIsInExactlyOneSection(_ seed: Int) {
        var random = Seeded(seed)
        for _ in 0..<400 {
            let c = calendar(random.pick(["Asia/Kolkata", "America/New_York", "Australia/Lord_Howe", "Africa/Cairo", "America/Santiago", "Pacific/Chatham", "Pacific/Kiritimati"]))
            // Clock changes are where days have odd lengths, so half of the time it is one of those.
            let some = Date(timeIntervalSince1970: Double(random.number(1_790_000_000...1_850_000_000)))
            let now = random.oneIn(2) ? some : (c.timeZone.nextDaylightSavingTimeTransition(after: some) ?? some) + Double(random.pick([-86400, -3600, -1, 0, 1, 1800, 3600, 86400]))
            let near = Due(now + Double(random.number(-200_000...200_000)), hasTime: random.oneIn(2), calendar: c)
            let reminder = Reminder(id: 1, title: "x", due: random.oneIn(5) ? nil : near, repeats: random.pick([.never, .daily]), snoozedUntil: random.oneIn(3) ? now + Double(random.pick([-90_000, -1, 0, 1, 3600, 90_000])) : nil)
            #expect(ReminderGroup.sections.count { $0.contains(reminder, now: now, calendar: c) } == 1, "\(reminder) at \(wall(now, c))")
        }
    }

    @Test func repeatingIsAFilterAndNotASection() {
        #expect(!ReminderGroup.sections.contains(.repeating))
        #expect(ReminderGroup.repeating.contains(Reminder(id: 1, title: "x", due: due("2026-12-24"), repeats: .daily), now: now, calendar: c))
        #expect(!ReminderGroup.repeating.contains(Reminder(id: 1, title: "x", due: due("2026-12-24")), now: now, calendar: c))
    }

    private func issue(_ dueText: String?, _ kind: IssueKind = .task, _ priority: Priority = .medium, done: Bool = false) -> VersoCore.Issue {
        VersoCore.Issue(id: 1, projectID: 1, key: "ME-1", title: "x", details: "", kind: kind, priority: priority, columnID: 1, position: 0, labels: [], due: dueText.map(due), createdAt: now, completedAt: done ? now : nil, stepsDone: 0, stepsTotal: 0)
    }
    private func groups(_ issue: VersoCore.Issue) -> [IssueGroup] { IssueGroup.allCases.filter { $0.contains(issue, now: now, calendar: c) } }

    @Test func tasks() {
        #expect(groups(issue("2026-12-22")) == [.late, .tasks])
        #expect(groups(issue("2026-12-23", .bug, .urgent)) == [.soon, .important, .bugs])
        #expect(groups(issue("2026-12-23T09:00", .story, .high)) == [.late, .important, .stories])
        #expect(groups(issue("2027-02-01")) == [.tasks])
        #expect(groups(issue(nil, .task, .low)) == [.tasks])
        // Finished work is never late, due or important.
        #expect(groups(issue("2026-12-22", .bug, .urgent, done: true)) == [.bugs])
    }

    @Test func watches() {
        func watch(_ source: WatchSource, _ rule: WatchRule = .changes, paused: Bool = false, with change: (inout WatchState) -> Void = { _ in }) -> [WatchGroup] {
            var watch = Watch(id: 1, name: "x", source: source, rule: rule, paused: paused)
            change(&watch.state)
            return WatchGroup.allCases.filter { $0.contains(watch, now: now, calendar: c) }
        }
        #expect(watch(.price(symbol: "X")) == [.prices])
        #expect(watch(.page(url: "x"), with: { $0.problemReported = true }) == [.attention, .pages])
        #expect(watch(.page(url: "x"), with: { $0.failures = 1; $0.problem = "x" }) == [.pages])
        #expect(watch(.site(url: "x"), .outage, with: { $0.holds = true }) == [.attention, .sites])
        #expect(watch(.site(url: "x"), .outage, paused: true, with: { $0.holds = true }) == [.sites])
        #expect(watch(.json(url: "x", path: ""), .above(1), with: { $0.holds = true }) == [.values])
        #expect([WatchSource.feed(url: "x"), .gitlab(server: "x"), .command(line: "x", pick: ""), .file(path: "x", matching: ""), .hook(key: "x")].map { watch($0) } == [[.feeds], [.gitlab], [.commands], [.files], [.scripts]])
    }

    @Test func onlyWhatIsLateIsUrgent() {
        #expect(IssueGroup.allCases.filter(\.isUrgent) == [.late] && ReminderGroup.allCases.filter(\.isUrgent) == [.late] && WatchGroup.allCases.filter(\.isUrgent) == [.attention] && IdeaGroup.allCases.filter(\.isUrgent).isEmpty)
        let titles = [IdeaGroup.allCases.map(\.title), IssueGroup.allCases.map(\.title), ReminderGroup.allCases.map(\.title), WatchGroup.allCases.map(\.title)]
        for list in titles { #expect(Set(list).count == list.count && !list.contains("")) }
    }

    @Test func filters() {
        typealias Ideas = Filter<IdeaGroup>
        func idea(_ kind: Idea.Kind, pinned: Bool = false) -> Idea { Idea(id: 1, kind: kind, body: "x", duration: 0, peaks: [], transcript: .none, pinned: pinned, labels: [], createdAt: now) }
        #expect(!Ideas().isActive && Ideas().allows(idea(.text), labels: [], now: now, calendar: c))
        #expect(Ideas(group: .voice, labels: ["a"]).allows(idea(.voice), labels: ["a", "b"], now: now, calendar: c))
        #expect(!Ideas(group: .voice, labels: ["a"]).allows(idea(.text), labels: ["a"], now: now, calendar: c))
        #expect(!Ideas(group: .voice, labels: ["a", "c"]).allows(idea(.voice), labels: ["a"], now: now, calendar: c))
        // A filter that would show everything, or nothing, is not offered.
        #expect(Ideas.groups(in: [idea(.text), idea(.text, pinned: true)], now: now, calendar: c).map(\.group) == [.pinned])
        #expect(Ideas.groups(in: [], now: now, calendar: c).isEmpty)
        #expect(Filter<IssueGroup>.groups(in: [issue("2026-12-22")], now: now, calendar: c).map(\.group) == [.late])
        #expect(Ideas.labels(in: [["b", "a"], ["b"], ["c", "a"], ["b"]]).map { "\($0.label)\($0.count)" } == ["b3", "a2", "c1"])
    }
}
