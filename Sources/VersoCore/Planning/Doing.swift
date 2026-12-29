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
    /// Worked out only when it is chosen, so "1 hour" is an hour from then.
    public enum When: Hashable, Sendable { case usual(String), typed(String) }
    public enum Action: Hashable, Sendable { case finish(Target), move(issue: Int, column: Int), snooze(reminder: Int, When), open(Target) }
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
        public let issues: [Issue], columns: [BoardColumn], reminders: [Reminder], ideas: [Idea]
        public var now: Date, calendar: Calendar
        /// The usual times to put a reminder off to, as they would be right now.
        public var times: (Reminder) -> [(title: String, date: Date)]
        /// Folded once, and no longer than anybody types: a voice note can be one line of ten thousand letters.
        fileprivate let entries: [Entry]
        fileprivate struct Entry { let target: Target, title: String, plain: String, key: String }

        public init(issues: [Issue], columns: [BoardColumn], reminders: [Reminder], ideas: [Idea], now: Date, calendar: Calendar, times: @escaping (Reminder) -> [(title: String, date: Date)]) {
            (self.issues, self.columns, self.reminders, self.ideas, self.now, self.calendar, self.times) = (issues, columns, reminders, ideas, now, calendar, times)
            func entry(_ target: Target, _ title: some StringProtocol, _ key: String = "") -> Entry {
                let short = String(title.prefix(200))
                return Entry(target: target, title: short, plain: Doing.plain(short), key: Doing.plain(key))
            }
            entries = issues.map { entry(.issue($0.id), $0.title, $0.key) } + reminders.map { entry(.reminder($0.id), $0.title) }
                + ideas.filter { !$0.body.isEmpty }.map { entry(.idea($0.id), $0.body.prefix { !$0.isNewline }) }
        }
        public func isSame(_ issues: [Issue], _ columns: [BoardColumn], _ reminders: [Reminder], _ ideas: [Idea]) -> Bool {
            self.issues == issues && self.columns == columns && self.reminders == reminders && self.ideas == ideas
        }
    }

    public private(set) var verb: Verb?
    public private(set) var target: Target?
    /// What is typed into the blank.
    public var text = ""
    /// "Mark" goes on with "as done", which is another verb.
    private var saidMark = false
    static let most = 7

    public init() {}

    public var blank: Blank { target != nil ? .goal : verb != nil ? .target : .start }
    /// Whether Return may take the first line of the list. Not before anybody has said anything: that Return may be one too many.
    public var picksFirst: Bool { !Self.plain(text).isEmpty || blank == .goal && verb != nil }

    // MARK: Typing

    /// Takes a finished word out of the text and into the sentence: "move " or "login to " once only one task has login in it.
    public mutating func settle(_ stock: Stock) {
        if verb == nil, target == nil {
            let words = text.drop(while: \.isWhitespace)
            if let space = words.firstIndex(where: \.isWhitespace) {
                let word = Self.plain(words[..<space]).trimmingCharacters(in: .punctuationCharacters)
                if let found = Verb.allCases.first(where: { $0.words.contains(word) }) {
                    (verb, saidMark, text) = (found, word == "mark", String(words[words.index(after: space)...]))
                }
            }
        }
        if verb == .move, saidMark, target == nil, let done = ["as done ", "done "].first(where: { text.lowercased().hasPrefix($0) }) {
            (verb, text) = (.done, String(text.dropFirst(done.count)))
        }
        if target == nil, verb?.hasGoal == true, text.last?.isWhitespace == true, let space = text.dropLast().lastIndex(where: \.isWhitespace),
           Self.links.contains(Self.plain(text[space...])) {
            let words = String(text[..<space]), found = items(words, stock)
            // A title can go on with that very word: "Write to the bank".
            if !Self.plain(words).isEmpty, found.count == 1, items(text, stock).isEmpty, case .target(let only) = found[0].effect { (target, text) = (only, "") }
        }
    }

    /// Backspace in an empty blank goes back to the one before. False when there is none.
    public mutating func goBack() -> Bool {
        guard text.isEmpty else { return false }
        if target != nil { target = nil; return true }
        if verb != nil { (verb, saidMark) = (nil, false); return true }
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
        case .start: verbs(stock) + items(text, stock)
        case .target: whole(stock).found + items(text, stock)
        case .goal: target.map { goals(of: $0, text, stock) } ?? []
        }
        var seen: Set<Effect> = []
        return Array(all.filter { seen.insert($0.effect).inserted }.prefix(Self.most))
    }

    /// Said when there is nothing to choose.
    public func hint(_ stock: Stock) -> String {
        if let target {
            guard isThere(target, stock) else { return "That one is gone. Backspace goes back." }
            if case .issue(let id) = target, let column = column(of: id, stock), Self.plain(column.name) == Self.plain(text) { return "It’s there already." }
            return "Nothing like that here. Backspace goes back."
        }
        if stock.entries.isEmpty { return "There is nothing open." }
        return whole(stock).isThereAlready ? "It’s there already." : "Nothing open fits that."
    }

    private func isThere(_ target: Target, _ stock: Stock) -> Bool { stock.entries.contains { $0.target == target } }
    private func column(of issue: Int, _ stock: Stock) -> BoardColumn? {
        stock.issues.first { $0.id == issue }.flatMap { issue in stock.columns.first { $0.id == issue.columnID } }
    }

    private func verbs(_ stock: Stock) -> [Suggestion] {
        let typed = Self.plain(text)
        return Verb.allCases.filter { verb in
            guard !stock.entries.isEmpty, verb != .snooze || !stock.reminders.isEmpty, verb != .move || !stock.issues.isEmpty || !stock.reminders.isEmpty else { return false }
            return typed.isEmpty || verb.words.contains { $0.hasPrefix(typed) }
        }.map { Suggestion(title: $0.title, detail: $0.hint, effect: .verb($0)) }
    }

    /// Which of them fit, the best first. With a verb that needs nothing more, choosing one finishes the sentence.
    private func items(_ words: String, _ stock: Stock) -> [Suggestion] {
        let typed = Self.plain(words), issues = Dictionary(uniqueKeysWithValues: stock.issues.map { ($0.id, $0) }), reminders = Dictionary(uniqueKeysWithValues: stock.reminders.map { ($0.id, $0) })
        var found: [(rank: Int, entry: Stock.Entry)] = []
        for entry in stock.entries {
            var isOver = false
            switch entry.target {
            case .issue(let id):
                isOver = issues[id]?.completedAt != nil
                if verb == .snooze || isOver && verb != .move && verb != .open { continue }
            case .reminder(let id):
                guard let reminder = reminders[id] else { continue }
                if verb == .snooze { if reminder.ringsAt(calendar: stock.calendar) == nil { continue } }
                // Its task is in the list already, under the same name, and takes the reminder along.
                else if verb != .open, reminder.repeats == .never, let task = reminder.issueID.flatMap({ issues[$0] }), task.completedAt == nil,
                        entry.plain == Self.plain(task.title) || entry.plain == Self.plain("\(task.key) \(task.title)") { continue }
            case .idea: if verb == .snooze { continue }
            }
            if let rank = Self.rank(typed, entry.plain, entry.key) { found.append((rank + (isOver ? 10 : 0), entry)) }
        }
        // As they came otherwise: that is the order of the pages.
        let best = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.prefix(Self.most).map(\.element.entry)
        return best.map { entry in
            let detail = switch entry.target {
            case .issue(let id): "\(issues[id]?.key ?? "") · \(column(of: id, stock)?.name ?? "")"
            case .reminder(let id): reminders[id]?.due.map { "Reminder · \($0.label(now: stock.now, calendar: stock.calendar))" } ?? "Reminder"
            case .idea: "Idea"
            }
            return Suggestion(title: entry.title, detail: detail, effect: verb == .done ? .act(.finish(entry.target)) : verb == .open ? .act(.open(entry.target)) : .target(entry.target))
        }
    }

    /// The rest of the sentence typed in one go: "login to in progress", "anna tomorrow 9am".
    ///
    /// It could end after any word, so each is tried. A title can have a "to" in it, and so can a column. The full name of a column
    /// counts more than anything else, also when the task is there already: "to do" must never be taken for the beginning of "done".
    private func whole(_ stock: Stock) -> (found: [Suggestion], isThereAlready: Bool) {
        guard let verb, verb.hasGoal else { return ([], false) }
        let names = Set(stock.columns.map { Self.plain($0.name) }), spaces = text.indices.filter { text[$0].isWhitespace }.suffix(12)
        var others: [Suggestion] = [], exact: [Suggestion] = [], isExact = false
        for space in spaces.reversed() {
            let before = String(text[..<space]), rest = String(text[text.index(after: space)...])
            guard !Self.plain(before).isEmpty, !Self.plain(rest).isEmpty else { continue }
            let parts = rest.split(maxSplits: 1, whereSeparator: \.isWhitespace), isLinked = parts.count == 2 && Self.links.contains(Self.plain(parts[0]))
            let goal = isLinked ? String(parts[1]) : rest, isName = verb == .move && (names.contains(Self.plain(rest)) || names.contains(Self.plain(goal)))
            guard isName || isLinked || verb == .snooze else { continue }
            if !isName, isExact || !others.isEmpty { continue }
            let words = names.contains(Self.plain(goal)) ? goal : isName ? rest : goal
            for item in items(before, stock) {
                guard case .target(let target) = item.effect else { continue }
                // Only a column of its own project, by its full name.
                let place = if case .issue(let id) = target { stock.issues.first { $0.id == id } } else { VersoCore.Issue?.none }
                let own = isName ? stock.columns.first { $0.projectID == place?.projectID && Self.plain($0.name) == Self.plain(words) } : nil
                if own != nil { isExact = true }
                let fitting = goals(of: target, words, stock).filter { goal in
                    guard let own else { return true }
                    if case .act(.move(_, let column)) = goal.effect { return column == own.id }
                    if case .act(.finish) = goal.effect { return own.isDone }
                    return false
                }
                let lines = fitting.prefix(1).map { Suggestion(title: item.title, detail: "→ \($0.title)", effect: $0.effect) }
                if own != nil { exact += lines } else if isLinked || verb == .snooze { others += lines }
            }
        }
        return isExact ? (exact, exact.isEmpty) : (others, false)
    }

    /// Where it can go. Without a verb this is everything that can be done with it.
    private func goals(of target: Target, _ words: String, _ stock: Stock) -> [Suggestion] {
        guard isThere(target, stock) else { return [] }
        let typed = Self.plain(words), isFree = verb == nil
        // The beginning of a word, and not just any letters in it.
        func fits(_ names: String...) -> Bool { typed.isEmpty || names.contains { Self.rank(typed, Self.plain($0), "").map { $0 < 3 } == true } }
        let isDone = fits("Done", "Mark as done", "Finished", "Completed")
        var result: [Suggestion] = []
        switch target {
        case .issue(let id):
            guard let issue = stock.issues.first(where: { $0.id == id }) else { return [] }
            let isOver = issue.completedAt != nil, columns = stock.columns.filter { $0.projectID == issue.projectID }.sorted { $0.position < $1.position }, end = columns.first(where: \.isDone)
            if isFree, !isOver, isDone { result.append(Suggestion(title: Verb.done.title, detail: "", effect: .act(.finish(target)))) }
            if verb != .snooze {
                // On its way through the columns a task comes to the end last. A Return too many shouldn't tick it off.
                for column in columns where column.id != issue.columnID {
                    if column.id == end?.id, !isOver {
                        // The tick knows best where on that column it belongs.
                        if !isFree, isDone || fits(column.name) { result.append(Suggestion(title: column.name, detail: "", effect: .act(.finish(target)))) }
                    } else if fits(column.name, "Move to \(column.name)") {
                        result.append(Suggestion(title: isFree ? "Move to \(column.name)" : column.name, detail: "", effect: .act(.move(issue: id, column: column.id))))
                    }
                }
            }
        case .reminder(let id):
            guard let reminder = stock.reminders.first(where: { $0.id == id }) else { return [] }
            if verb != .snooze, isDone { result.append(Suggestion(title: isFree ? Verb.done.title : "Done", detail: "", effect: .act(.finish(target)))) }
            guard reminder.ringsAt(calendar: stock.calendar) != nil else { break }
            func label(_ date: Date) -> String { Due(date, hasTime: true, calendar: stock.calendar).label(now: stock.now, calendar: stock.calendar) }
            func snooze(_ title: String, _ detail: String, _ time: When) { result.append(Suggestion(title: isFree ? "Snooze: \(title)" : title, detail: detail, effect: .act(.snooze(reminder: id, time)))) }
            let times = stock.times(reminder)
            for time in times where fits(time.title, "Snooze") { snooze(time.title, label(time.date), .usual(time.title)) }
            if !times.contains(where: { Self.plain($0.title) == typed }), let date = Self.date(words, now: stock.now, stock.calendar) { snooze(label(date), "", .typed(typed)) }
        case .idea: if verb != .snooze, isDone { result.append(Suggestion(title: isFree ? Verb.done.title : "Done", detail: "", effect: .act(.finish(target)))) }
        }
        if isFree, fits(Verb.open.title) { result.append(Suggestion(title: Verb.open.title, detail: "in Verso", effect: .act(.open(target)))) }
        return result
    }

    // MARK: Words

    private static let links: Set = ["to", "as", "until", "till", "for"]

    /// "tomorrow 9am" or "2 hours", when all of it is about time and it is still to come.
    public static func date(_ words: String, now: Date, _ calendar: Calendar) -> Date? {
        guard !plain(words).isEmpty else { return nil }
        for line in [words, "in " + words] {
            let parsed = QuickParse(now: now, calendar: calendar).reminder("x " + line)
            if plain(parsed.title) == "x", parsed.repeats == .never, let date = parsed.due?.date(calendar: calendar), date > now { return date }
        }
        return nil
    }

    fileprivate static func plain(_ text: some StringProtocol) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Every word has to be in it somewhere. All of it counts most, then its beginning, then the beginning of a word. All three are folded.
    private static func rank(_ typed: String, _ title: String, _ key: String) -> Int? {
        if typed.isEmpty || title == typed || !key.isEmpty && (key == typed || key.hasSuffix("-" + typed)) { return 0 }
        if title.hasPrefix(typed) { return 1 }
        let parts = typed.split(whereSeparator: \.isWhitespace), begins = title.split { !$0.isLetter && !$0.isNumber }
        if parts.allSatisfy({ part in begins.contains { $0.hasPrefix(part) } }) { return 2 }
        return parts.allSatisfy { title.contains($0) || key.contains($0) } ? 3 : nil
    }
}
