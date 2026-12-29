import Foundation

/// "Move ‹which task?› to ‹where?›": a sentence with blanks, filled in by typing a few letters and choosing.
///
/// Nothing in here changes anything. It only knows what fits the blank the cursor is in, and what the finished sentence means.
public struct Doing: Equatable, Sendable {
    public enum Verb: String, CaseIterable, Sendable {
        case done, move, snooze, open

        public var title: String { switch self { case .done: "Mark as done"; case .move: "Move"; case .snooze: "Snooze"; case .open: "Open" } }
        /// What somebody might type for it.
        var words: [String] {
            switch self {
            case .done: ["done", "finish", "complete", "tick"]
            case .move: ["move", "mark", "put"]
            case .snooze: ["snooze", "postpone", "delay"]
            case .open: ["open", "show", "find"]
            }
        }
        var hint: String { switch self { case .done: "a task, reminder or idea"; case .move: "a task to another column"; case .snooze: "a reminder"; case .open: "in Verso" } }
        public var hasGoal: Bool { self == .move || self == .snooze }
    }
    public enum Target: Hashable, Sendable { case issue(Int), reminder(Int), idea(Int) }
    public enum Action: Hashable, Sendable { case finish(Target), move(issue: Int, column: Int), snooze(reminder: Int, until: Date), open(Target) }
    /// What comes of choosing it: the sentence goes on, or it is finished.
    public enum Effect: Hashable, Sendable { case verb(Verb), target(Target), act(Action) }
    public struct Suggestion: Identifiable, Hashable, Sendable {
        public let title: String, detail: String, effect: Effect
        public init(title: String, detail: String, effect: Effect) { (self.title, self.detail, self.effect) = (title, detail, effect) }
        public var id: Effect { effect }
    }
    public enum Blank: Sendable { case start, target, goal }

    /// What there is to choose from. Whoever has a page turned off leaves its items out.
    public struct Stock {
        public var issues: [Issue], columns: [BoardColumn], reminders: [Reminder], ideas: [Idea]
        public var now: Date, calendar: Calendar
        /// The usual times to put a reminder off to.
        public var times: (Reminder) -> [(title: String, date: Date)]
        public init(issues: [Issue], columns: [BoardColumn], reminders: [Reminder], ideas: [Idea], now: Date, calendar: Calendar, times: @escaping (Reminder) -> [(title: String, date: Date)]) {
            (self.issues, self.columns, self.reminders, self.ideas, self.now, self.calendar, self.times) = (issues, columns, reminders, ideas, now, calendar, times)
        }
    }

    public private(set) var verb: Verb?
    public private(set) var target: Target?
    /// What is typed into the blank.
    public var text = ""
    static let most = 7

    public init() {}

    public var blank: Blank { target != nil ? .goal : verb != nil ? .target : .start }

    // MARK: Typing

    /// Takes a finished word out of the text and into the sentence: "move " or "login to " once only one task has login in it.
    public mutating func settle(_ stock: Stock) {
        if verb == nil, target == nil, let space = text.firstIndex(of: " "), let found = Verb.allCases.first(where: { $0.words.contains(Self.plain(text[..<space])) }) {
            verb = found
            text = String(text[text.index(after: space)...])
        }
        if target == nil, verb?.hasGoal == true, let end = Self.links.first(where: { text.lowercased().hasSuffix($0) }) {
            let words = String(text.dropLast(end.count)), found = items(words, stock)
            // A title can go on with that very word: "Write to the bank".
            if !words.isEmpty, found.count == 1, items(text, stock).isEmpty, case .target(let only) = found[0].effect { (target, text) = (only, "") }
        }
    }

    /// Backspace in an empty blank goes back to the one before. False when there is none.
    public mutating func goBack() -> Bool {
        guard text.isEmpty else { return false }
        if target != nil { target = nil; return true }
        if verb != nil { verb = nil; return true }
        return false
    }

    /// Returns what is to be done once the sentence is complete.
    public mutating func choose(_ suggestion: Suggestion) -> Action? {
        switch suggestion.effect {
        case .verb(let chosen): (verb, text) = (chosen, "")
        case .target(let chosen): (target, text) = (chosen, "")
        case .act(let action): return action
        }
        return nil
    }

    // MARK: Suggestions

    public func suggestions(_ stock: Stock) -> [Suggestion] {
        let all = switch blank {
        case .start: verbs() + items(text, stock)
        case .target: whole(stock) + items(text, stock)
        case .goal: target.map { goals(of: $0, text, stock) } ?? []
        }
        var seen: Set<Effect> = []
        return Array(all.filter { seen.insert($0.effect).inserted }.prefix(Self.most))
    }

    private func verbs() -> [Suggestion] {
        let typed = Self.plain(text)
        return Verb.allCases.filter { verb in typed.isEmpty || verb.words.contains { $0.hasPrefix(typed) } }.map { verb in
            Suggestion(title: verb.title, detail: verb.hint, effect: .verb(verb))
        }
    }

    /// Which of them fit, the best first. With a verb that needs nothing more, choosing one finishes the sentence.
    private func items(_ words: String, _ stock: Stock) -> [Suggestion] {
        func effect(_ target: Target) -> Effect { verb == .done ? .act(.finish(target)) : verb == .open ? .act(.open(target)) : .target(target) }
        var found: [(rank: Int, suggestion: Suggestion)] = []
        func add(_ title: String, _ detail: String, _ target: Target, also other: String = "", behind: Bool = false) {
            guard let rank = Self.rank(words, title, other) else { return }
            found.append((rank + (behind ? 10 : 0), Suggestion(title: title, detail: detail, effect: effect(target))))
        }
        if verb != .snooze {
            for issue in stock.issues where issue.completedAt == nil || verb == .move || verb == .open {
                add(issue.title, "\(issue.key) · \(stock.columns.first { $0.id == issue.columnID }?.name ?? "")", .issue(issue.id), also: issue.key, behind: issue.completedAt != nil)
            }
        }
        let open = Set(stock.issues.filter { $0.completedAt == nil }.map(\.id))
        for reminder in stock.reminders {
            // Its task is in the list already, and takes the reminder along.
            if verb != .snooze, verb != .open, let issue = reminder.issueID, open.contains(issue) { continue }
            if verb == .snooze, reminder.ringsAt(calendar: stock.calendar) == nil { continue }
            add(reminder.title, reminder.due.map { "Reminder · \($0.label(now: stock.now, calendar: stock.calendar))" } ?? "Reminder", .reminder(reminder.id))
        }
        if verb != .snooze {
            for idea in stock.ideas where !idea.body.isEmpty { add(String(idea.body.prefix { !$0.isNewline }), "Idea", .idea(idea.id)) }
        }
        // As they came otherwise: that is the order of the pages.
        return found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.suggestion)
    }

    /// The rest of the sentence typed in one go: "login to in progress". A title can have a "to" in it as well, so each is tried.
    private func whole(_ stock: Stock) -> [Suggestion] {
        guard verb?.hasGoal == true else { return [] }
        let lower = text.lowercased()
        // Lowercasing can change how many letters there are. Then there is only the slow way.
        guard lower.count == text.count else { return [] }
        var places: [(before: String, after: String)] = []
        for link in Self.links {
            var from = lower.startIndex
            while let range = lower.range(of: link, range: from..<lower.endIndex) {
                let start = lower.distance(from: lower.startIndex, to: range.lowerBound), end = lower.distance(from: lower.startIndex, to: range.upperBound)
                places.append((String(text.prefix(start)), String(text.dropFirst(end))))
                from = lower.index(after: range.lowerBound)
            }
        }
        for (before, after) in places.sorted(by: { $0.before.count > $1.before.count }) where !before.isEmpty && !after.trimmingCharacters(in: .whitespaces).isEmpty {
            let found = items(before, stock).prefix(5).flatMap { item -> [Suggestion] in
                guard case .target(let target) = item.effect else { return [] }
                return goals(of: target, after, stock).prefix(2).map { Suggestion(title: item.title, detail: "→ \($0.title)", effect: $0.effect) }
            }
            if !found.isEmpty { return found }
        }
        return []
    }

    /// Where it can go. Without a verb this is everything that can be done with it.
    private func goals(of target: Target, _ words: String, _ stock: Stock) -> [Suggestion] {
        let typed = Self.plain(words), isFree = verb == nil
        func fits(_ names: String...) -> Bool { typed.isEmpty || names.contains { Self.rank(words, $0, "") != nil } }
        var result: [Suggestion] = []
        let isOver = if case .issue(let id) = target { stock.issues.first { $0.id == id }?.completedAt != nil } else { false }
        let isIssue = if case .issue = target { true } else { false }
        // On its way through the columns a task comes to it last. A Return too many shouldn't tick it off.
        if verb != .snooze, !isOver, isFree || !isIssue, fits("Done", "Mark as done", "Finished", "Completed") {
            result.append(Suggestion(title: isFree ? Verb.done.title : "Done", detail: "", effect: .act(.finish(target))))
        }
        if verb != .snooze, case .issue(let id) = target, let issue = stock.issues.first(where: { $0.id == id }) {
            for column in stock.columns.filter({ $0.projectID == issue.projectID && $0.id != issue.columnID }).sorted(by: { $0.position < $1.position }) {
                // The tick knows best where on that column it belongs, and it is there already.
                if column.isDone, !isOver, column.id == stock.columns.first(where: { $0.projectID == issue.projectID && $0.isDone })?.id {
                    if fits(column.name, "Done", "Finished", "Completed"), !result.contains(where: { $0.effect == .act(.finish(target)) }) { result.append(Suggestion(title: column.name, detail: "", effect: .act(.finish(target)))) }
                    continue
                }
                if fits(column.name, "Move to \(column.name)") { result.append(Suggestion(title: isFree ? "Move to \(column.name)" : column.name, detail: "", effect: .act(.move(issue: id, column: column.id)))) }
            }
        }
        if case .reminder(let id) = target, let reminder = stock.reminders.first(where: { $0.id == id }), reminder.ringsAt(calendar: stock.calendar) != nil {
            func snooze(_ title: String, _ detail: String, _ date: Date) { result.append(Suggestion(title: isFree ? "Snooze: \(title)" : title, detail: detail, effect: .act(.snooze(reminder: id, until: date)))) }
            func label(_ date: Date) -> String { Due(date, hasTime: true, calendar: stock.calendar).label(now: stock.now, calendar: stock.calendar) }
            if let date = Self.time(words, stock) { snooze(label(date), "", date) }
            for time in stock.times(reminder) where fits(time.title, "Snooze") { snooze(time.title, label(time.date), time.date) }
        }
        if isFree, fits(Verb.open.title) { result.append(Suggestion(title: Verb.open.title, detail: "in Verso", effect: .act(.open(target)))) }
        return result
    }

    // MARK: Words

    private static let links = [" to ", " as ", " until ", " till "]

    /// "tomorrow 9am", when all of it is about time and it is still to come.
    private static func time(_ words: String, _ stock: Stock) -> Date? {
        guard !plain(words).isEmpty else { return nil }
        let parsed = QuickParse(now: stock.now, calendar: stock.calendar).reminder("x " + words)
        guard plain(parsed.title) == "x", parsed.repeats == .never, let date = parsed.due?.date(calendar: stock.calendar), date > stock.now else { return nil }
        return date
    }

    private static func plain(_ text: some StringProtocol) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Every word has to be in it somewhere. The beginning counts most, then the beginning of a word.
    private static func rank(_ words: String, _ title: String, _ other: String) -> Int? {
        let typed = plain(words), title = plain(title), other = plain(other)
        if typed.isEmpty { return 0 }
        if title.hasPrefix(typed) || other == typed || other.hasSuffix("-" + typed) { return 0 }
        let parts = typed.split(whereSeparator: \.isWhitespace), begins = title.split { !$0.isLetter && !$0.isNumber }
        if parts.allSatisfy({ part in begins.contains { $0.hasPrefix(part) } }) { return 1 }
        return parts.allSatisfy { title.contains($0) || other.contains($0) } ? 2 : nil
    }
}
