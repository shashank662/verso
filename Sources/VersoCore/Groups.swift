import Foundation

/// A ready-made way to narrow a list. Every tab offers its own, next to the user's labels.
public protocol Grouping: Hashable, CaseIterable, Sendable {
    associatedtype Item
    var title: String { get }
    /// Drawn in a warning colour when it has anything in it.
    var isUrgent: Bool { get }
    func contains(_ item: Item, now: Date, calendar: Calendar) -> Bool
}

public extension Grouping {
    var isUrgent: Bool { false }
}

public enum IdeaGroup: Grouping {
    case pinned, typed, voice
    public var title: String { switch self { case .pinned: "Pinned"; case .typed: "Typed"; case .voice: "Voice" } }
    public func contains(_ idea: Idea, now: Date, calendar: Calendar) -> Bool {
        switch self {
        case .pinned: idea.pinned
        case .typed: idea.kind == .text
        case .voice: idea.kind == .voice
        }
    }
}

public enum IssueGroup: Grouping {
    case late, soon, important, bugs, stories, tasks
    public var title: String {
        switch self {
        case .late: "Late"
        case .soon: "Due this week"
        case .important: "High priority"
        case .bugs: "Bugs"
        case .stories: "Stories"
        case .tasks: "Tasks"
        }
    }
    public var isUrgent: Bool { self == .late }
    public func contains(_ issue: Issue, now: Date, calendar: Calendar) -> Bool {
        let isOpen = issue.completedAt == nil
        return switch self {
        case .late: isOpen && issue.due?.isLate(at: now, calendar: calendar) == true
        case .soon: isOpen && issue.due.map { !$0.isLate(at: now, calendar: calendar) && $0.daysAway(from: now, calendar: calendar) <= 7 } == true
        case .important: isOpen && issue.priority >= .high
        case .bugs: issue.kind == .bug
        case .stories: issue.kind == .story
        case .tasks: issue.kind == .task
        }
    }
}

public enum ReminderGroup: Grouping {
    case late, today, upcoming, someday, repeating
    public var title: String {
        switch self {
        case .late: "Late"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .someday: "No date"
        case .repeating: "Repeating"
        }
    }
    public var isUrgent: Bool { self == .late }

    /// The sections of the list. Every reminder is in exactly one of them.
    public static let sections: [ReminderGroup] = [.late, .today, .upcoming, .someday]

    public func contains(_ reminder: Reminder, now: Date, calendar: Calendar) -> Bool {
        switch self {
        case .repeating: reminder.repeats != .never
        case .someday: reminder.due == nil && reminder.snoozedUntil == nil
        case .late: reminder.isLate(at: now, calendar: calendar)
        case .today, .upcoming:
            if reminder.isLate(at: now, calendar: calendar) { false }
            else if let rings = reminder.ringsAt(calendar: calendar) { calendar.isDate(rings, inSameDayAs: now) == (self == .today) }
            else { false }
        }
    }
}

public enum WatchGroup: Grouping {
    case attention, mail, prices, sites, pages, values, feeds, gitlab, github, notion, meetings, commands, files, scripts
    public var title: String {
        switch self {
        case .attention: "Needs attention"
        case .mail: "Mail"
        case .prices: "Prices"
        case .sites: "Sites"
        case .pages: "Pages"
        case .values: "JSON values"
        case .feeds: "Feeds"
        case .gitlab: "GitLab"
        case .github: "GitHub"
        case .notion: "Notion"
        case .meetings: "Meetings"
        case .commands: "Commands"
        case .files: "Files"
        case .scripts: "Scripts"
        }
    }
    public var isUrgent: Bool { self == .attention }
    public func contains(_ watch: Watch, now: Date, calendar: Calendar) -> Bool {
        switch (self, watch.source) {
        case (.attention, _): !watch.paused && (watch.state.problemReported || (watch.rule == .outage && watch.state.holds == true))
        case (.prices, .price), (.sites, .site), (.pages, .page), (.values, .json), (.feeds, .feed), (.mail, .mail), (.gitlab, .gitlab), (.github, .github), (.notion, .notion), (.meetings, .wispr), (.commands, .command), (.files, .file), (.scripts, .hook): true
        default: false
        }
    }
}

/// Most used first, then alphabetically. A selected person stays visible even with no tasks.
func mostUsed(_ names: some Sequence<String>, keeping selected: String? = nil, total: Int? = nil) -> [(String, Int)] {
    var counts: [String: Int] = [:]
    for name in names where !name.isEmpty { counts[name, default: 0] += 1 }
    if let total, counts.count == 1, counts.values.first == total, counts.keys.first != selected { counts.removeAll() }
    if let selected, counts[selected] == nil { counts[selected] = 0 }
    return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { ($0.key, $0.value) }
}

/// What a list is currently narrowed to. Everything chosen has to match.
public struct Filter<Group: Grouping>: Hashable, Sendable {
    public var group: Group?
    public var labels: Set<String> = []
    /// Only tasks have somebody. A task has one person, so there is nobody else to match at the same time.
    public var person: String?
    public init(group: Group? = nil, labels: Set<String> = []) { (self.group, self.labels) = (group, labels) }

    public var isActive: Bool { group != nil || !labels.isEmpty || person != nil }

    public func allows(_ item: Group.Item, labels itemLabels: [String], person itemPerson: String = "", now: Date, calendar: Calendar) -> Bool {
        labels.isSubset(of: itemLabels) && (person == nil || person == itemPerson) && (group?.contains(item, now: now, calendar: calendar) ?? true)
    }

    /// Groups that have something in them, with how much. One that covers everything is left out, since it narrows nothing.
    public static func groups(in items: [Group.Item], now: Date, calendar: Calendar, keeping chosen: Group? = nil) -> [(group: Group, count: Int)] {
        Group.allCases.map { group in (group, items.count { group.contains($0, now: now, calendar: calendar) }) }
            .filter { $0.0 == chosen || ($0.1 > 0 && ($0.1 < items.count || $0.0.isUrgent)) }
    }

    /// Labels in use with how often, most used first.
    public static func labels(in lists: [[String]]) -> [(label: String, count: Int)] {
        mostUsed(lists.joined())
    }

    /// Who has something to do and how much, most first. `names` are those on each item, empty ones included. One who has all of it
    /// is left out, since that narrows nothing. Whoever is chosen always stays.
    public func people(in names: [String]) -> [(person: String, count: Int)] {
        mostUsed(names, keeping: person, total: names.count)
    }
}
