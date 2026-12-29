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
        fileprivate struct Entry { let target: Target, title: String, plain: String, key: String, words: [Substring] }

        public init(issues: [Issue], columns: [BoardColumn], reminders: [Reminder], ideas: [Idea], now: Date, calendar: Calendar, times: @escaping (Reminder) -> [(title: String, date: Date)]) {
            (self.issues, self.columns, self.reminders, self.ideas, self.now, self.calendar, self.times) = (issues, columns, reminders, ideas, now, calendar, times)
            func entry(_ target: Target, _ title: some StringProtocol, _ key: String = "") -> Entry {
                let short = String(title.prefix(200))
                let plain = Doing.plain(short)
                return Entry(target: target, title: short, plain: plain, key: Doing.plain(key), words: Doing.words(plain))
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
            if !Self.plain(words).isEmpty, found.count == 1, items(text, stock).isEmpty, case .target(let only) = found[0].line.effect { (target, text) = (only, "") }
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
        case .start: verbs(stock) + items(text, stock).map(\.line)
        case .target: sentence(stock)
        case .goal: target.map { goals(of: $0, stock) } ?? []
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

    /// A title somebody has typed in full is what they mean. Then comes "… to …", then what else has these words in it, and last a
    /// sentence without that "to".
    private func sentence(_ stock: Stock) -> [Suggestion] {
        let typed = Self.plain(text)
        // On the way to "mark as done …".
        if saidMark, typed == "done" || typed.count > 1 && "as done".hasPrefix(typed) { return [Suggestion(title: Verb.done.title, detail: Verb.done.hint, effect: .verb(.done))] }
        let items = items(text, stock), whole = whole(stock)
        guard !typed.isEmpty else { return items.map(\.line) }
        return items.filter { $0.rank == 0 }.map(\.line) + whole.linked + items.filter { $0.rank > 0 }.map(\.line) + whole.others
    }

    /// In the second blank. Its own little word may be said once more: "to 5pm".
    private func goals(of target: Target, _ stock: Stock) -> [Suggestion] {
        let found = goals(of: target, text, stock), parts = text.split(maxSplits: 1, whereSeparator: \.isWhitespace), typed = Self.plain(text)
        // Unless it is the beginning of a column, which may be the one it is in: "to do".
        let isName = stock.columns.contains { Self.plain($0.name).hasPrefix(typed) }
        return found.isEmpty && !isName && parts.count == 2 && Self.links.contains(Self.plain(parts[0])) ? goals(of: target, String(parts[1]), stock) : found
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
    private func items(_ words: String, _ stock: Stock) -> [(rank: Int, line: Suggestion)] {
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
            if let rank = Self.rank(typed, entry.plain, entry.words, entry.key) { found.append((rank + (isOver ? 10 : 0), entry)) }
        }
        // As they came otherwise: that is the order of the pages.
        let best = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.prefix(Self.most).map(\.element)
        return best.map { rank, entry in
            let detail = switch entry.target {
            case .issue(let id): "\(issues[id]?.key ?? "") · \(column(of: id, stock)?.name ?? "")"
            case .reminder(let id): reminders[id]?.due.map { "Reminder · \($0.label(now: stock.now, calendar: stock.calendar))" } ?? "Reminder"
            case .idea: "Idea"
            }
            return (rank, Suggestion(title: entry.title, detail: detail, effect: verb == .done ? .act(.finish(entry.target)) : verb == .open ? .act(.open(entry.target)) : .target(entry.target)))
        }
    }

    /// The rest of the sentence typed in one go: "login to in progress", "anna tomorrow 9am".
    ///
    /// It could end after any word, so each is tried. A title can have a "to" in it, and so can a column. The full name of a column
    /// counts more than anything else, also when the task is there already: "to do" must never be taken for the beginning of "done".
    private func whole(_ stock: Stock) -> (linked: [Suggestion], others: [Suggestion], isThereAlready: Bool) {
        guard let verb, verb.hasGoal else { return ([], [], false) }
        let ends = Set(stock.columns.filter(\.isDone).map { Self.plain($0.name) }).union(["done"]), names = ends.union(stock.columns.map { Self.plain($0.name) })
        var linked: [Suggestion] = [], others: [Suggestion] = [], exact: [Suggestion] = [], isExact = false, hasLink = false
        for space in text.indices.filter({ text[$0].isWhitespace }).suffix(12).reversed() {
            let before = String(text[..<space]), rest = String(text[text.index(after: space)...])
            guard !Self.plain(before).isEmpty, !Self.plain(rest).isEmpty else { continue }
            let parts = rest.split(maxSplits: 1, whereSeparator: \.isWhitespace), isLinked = parts.count == 2 && Self.links.contains(Self.plain(parts[0]))
            let goal = isLinked ? String(parts[1]) : rest, isName = verb == .move && (names.contains(Self.plain(rest)) || names.contains(Self.plain(goal)))
            guard isName || isLinked || verb == .snooze, isName || !isExact else { continue }
            if !isName, isLinked ? !linked.isEmpty : !others.isEmpty { continue }
            let words = names.contains(Self.plain(goal)) ? goal : isName ? rest : goal, name = Self.plain(words)
            // Who has typed a title in full means that one, also when it can't go there.
            let found = items(before, stock), full = found.filter { $0.rank == 0 }
            for item in full.isEmpty ? found : full {
                guard case .target(let target) = item.line.effect else { continue }
                // Only a column of its own project, by its full name. Whatever has no columns can still be done.
                let project = if case .issue(let id) = target { stock.issues.first { $0.id == id }?.projectID } else { Int?.none }
                let own = project.flatMap { project in stock.columns.first { $0.projectID == project && Self.plain($0.name) == name } }
                let isOwn = isName && (own != nil || ends.contains(name) && (project == nil || name == "done"))
                if isOwn { isExact = true; hasLink = hasLink || isLinked }
                let fitting = goals(of: target, words, stock).filter { goal in
                    if isOwn {
                        if case .act(.move(_, let column)) = goal.effect { return column == own?.id }
                        if case .act(.finish) = goal.effect { return own?.isDone ?? true }
                        return false
                    }
                    // Without the "to", a letter or two are the rest of a title and not the beginning of a time.
                    return isLinked || Self.plain(goal.title) == name || Self.date(words, now: stock.now, stock.calendar) != nil
                }
                let lines = fitting.prefix(1).map { Suggestion(title: item.line.title, detail: "→ \($0.title)", effect: $0.effect) }
                if isOwn { exact += lines } else if isLinked { linked += lines } else if verb == .snooze { others += lines }
            }
        }
        guard isExact else { return (linked, others, false) }
        return hasLink ? (exact, [], exact.isEmpty) : ([], exact, exact.isEmpty)
    }

    /// Where it can go, the full name first. Without a verb this is everything that can be done with it.
    private func goals(of target: Target, _ words: String, _ stock: Stock) -> [Suggestion] {
        guard isThere(target, stock) else { return [] }
        let typed = Self.plain(words), isFree = verb == nil
        var result: [(rank: Int, line: Suggestion)] = []
        /// The beginning of a word counts, and not just any letters in it.
        func add(_ title: String, _ action: Action, detail: String = "", as names: String..., behind: Bool = false) {
            guard let rank = typed.isEmpty ? 0 : ([title] + names).compactMap({ Self.rank(typed, Self.plain($0), Self.words(Self.plain($0)), "") }).min(), rank < 3 else { return }
            result.append((rank * 2 + (behind && !typed.isEmpty ? 1 : 0), Suggestion(title: title, detail: detail, effect: .act(action))))
        }
        // "to do" is in "Move to done" as well, and means another column.
        let isMove = isFree && typed.hasPrefix("move")
        func addDone(_ title: String) { add(title, .finish(target), as: "Done", "Mark as done", "Finished", "Completed", isMove ? "Move to Done" : "Done", behind: isFree) }
        switch target {
        case .issue(let id):
            guard let issue = stock.issues.first(where: { $0.id == id }) else { return [] }
            let isOver = issue.completedAt != nil, columns = stock.columns.filter { $0.projectID == issue.projectID }.sorted { $0.position < $1.position }, end = columns.first(where: \.isDone)
            if isFree, !isOver { addDone(Verb.done.title) }
            if verb != .snooze {
                // On its way through the columns a task comes to the end last. A Return too many shouldn't tick it off.
                for column in columns where column.id != issue.columnID {
                    // The tick knows best where on that column it belongs.
                    if column.id == end?.id, !isOver { if !isFree { addDone(column.name) } }
                    else { add(isFree ? "Move to \(column.name)" : column.name, .move(issue: id, column: column.id), as: column.name) }
                }
            }
        case .reminder(let id):
            guard let reminder = stock.reminders.first(where: { $0.id == id }) else { return [] }
            if verb != .snooze { addDone(isFree ? Verb.done.title : "Done") }
            guard reminder.ringsAt(calendar: stock.calendar) != nil else { break }
            func label(_ date: Date) -> String { Due(date, hasTime: true, calendar: stock.calendar).label(now: stock.now, calendar: stock.calendar) }
            let times = stock.times(reminder)
            for time in times { add(isFree ? "Snooze: \(time.title)" : time.title, .snooze(reminder: id, .usual(time.title)), detail: label(time.date), as: time.title) }
            if !times.contains(where: { Self.plain($0.title) == typed }), let date = Self.date(words, now: stock.now, stock.calendar) {
                add(isFree ? "Snooze: \(label(date))" : label(date), .snooze(reminder: id, .typed(typed)), as: words)
            }
        case .idea: if verb != .snooze { addDone(isFree ? Verb.done.title : "Done") }
        }
        if isFree { add(Verb.open.title, .open(target), detail: "in Verso") }
        return result.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.line)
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

    fileprivate static func words(_ plain: String) -> [Substring] { plain.split { !$0.isLetter && !$0.isNumber } }

    /// Every word has to be in it somewhere. All of it counts most, then its beginning, then the beginning of a word. All of them are folded.
    private static func rank(_ typed: String, _ title: String, _ words: [Substring], _ key: String) -> Int? {
        if typed.isEmpty || title == typed || !key.isEmpty && (key == typed || key.hasSuffix("-" + typed)) { return 0 }
        if title.hasPrefix(typed) { return 1 }
        let parts = typed.split(whereSeparator: \.isWhitespace)
        if parts.allSatisfy({ part in words.contains { $0.hasPrefix(part) } }) { return 2 }
        return parts.allSatisfy { title.contains($0) || key.contains($0) } ? 3 : nil
    }
}
