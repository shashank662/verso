import Foundation

/// "Move ‹which task?› to ‹where?›": a sentence with blanks, filled in by typing a few letters and choosing.
///
/// Nothing in here changes anything. It only knows what fits the blank the cursor is in, and what the finished sentence means.
public struct Doing: Equatable, Sendable {
    public enum Verb: String, CaseIterable, Sendable {
        case add, done, edit, move, snooze, open, delete

        public var title: String { switch self { case .add: "Add"; case .done: "Mark as done"; case .edit: "Edit"; case .move: "Move"; case .snooze: "Snooze"; case .open: "Open"; case .delete: "Delete" } }
        /// What somebody might type for it.
        var words: [String] {
            switch self {
            case .add: ["add", "new", "create"]
            case .done: ["done", "finish", "complete", "tick"]
            case .edit: ["edit", "change", "rename"]
            case .move: ["move", "mark", "put"]
            case .snooze: ["snooze", "postpone", "delay"]
            case .open: ["open", "show", "find"]
            case .delete: ["delete", "remove"]
            }
        }
        var hint: String { switch self { case .add, .done, .edit, .delete: "a task, reminder or idea"; case .move: "a task to another column"; case .snooze: "a reminder"; case .open: "in Verso" } }
        public var hasGoal: Bool { self == .move || self == .snooze }
    }
    /// What can be added.
    public enum Kind: String, CaseIterable, Sendable {
        case task, reminder, idea
        public var title: String { rawValue.capitalized }
    }
    public enum Target: Hashable, Sendable { case issue(Int), reminder(Int), idea(Int) }
    /// Worked out only when it is chosen, so "1 hour" is an hour from then.
    public enum When: Hashable, Sendable { case usual(String), typed(String) }
    public enum Action: Hashable, Sendable {
        case finish(Target), move(issue: Int, column: Int), snooze(reminder: Int, When), open(Target), edit(Target), delete(Target)
        /// A task goes to a project, and nothing else does.
        case add(Kind, String, project: Int?)
    }
    /// What comes of choosing it: the sentence goes on, or it is finished.
    public enum Effect: Hashable, Sendable { case verb(Verb), kind(Kind), target(Target), act(Action) }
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
        /// What can be added, and who a task can go to.
        public var kinds = Kind.allCases, people: [String]?
        /// The one on the page for tasks comes first.
        public var projects: [Project] = []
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
    /// What is being added, once that has been chosen from the list.
    public private(set) var kind: Kind?
    /// What is typed into the blank.
    public var text = ""
    /// The word that was typed for the verb. "Mark" goes on with "as done", which is another verb.
    private var said = ""
    private var saidMark: Bool { said == "mark" }
    public static let most = 7

    public init() {}

    /// Words for something new, which exist nowhere else.
    public var isUnfinished: Bool { verb == .add && !Self.plain(text).isEmpty }
    /// Nobody types that much, and looking through a pasted file would keep the window busy at every letter.
    private var isTooLong: Bool { !Store.fits(text) }

    public var blank: Blank { target != nil ? .goal : verb != nil ? .target : .start }
    /// Whether Return may take the first line of the list. Not before anybody has said anything: that Return may be one too many.
    public var picksFirst: Bool { !Self.plain(text).isEmpty || blank == .goal && verb != nil }

    // MARK: Typing

    /// Takes a finished word out of the text and into the sentence: "move " or "login to " once only one task has login in it.
    public mutating func settle(_ stock: Stock) {
        guard !isTooLong else { return }
        if verb == nil, target == nil {
            let words = text.drop(while: \.isWhitespace)
            if let space = words.firstIndex(where: \.isWhitespace) {
                let word = Self.plain(words[..<space]).trimmingCharacters(in: .punctuationCharacters)
                if let found = Verb.allCases.first(where: { $0.words.contains(word) }) {
                    (verb, said, text) = (found, word, String(words[words.index(after: space)...]))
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
            // And "as" can be in the middle of one: "customer as to do" ends with "as", and its goal is "to do".
            let last = words.split(whereSeparator: \.isWhitespace).last.map { Self.plain($0) } ?? ""
            if !Self.plain(words).isEmpty, !Self.links.contains(last), found.count == 1, items(text, stock).isEmpty, case .target(let only) = found[0].line.effect { (target, text) = (only, "") }
        }
    }

    /// Backspace in an empty blank goes back to the one before. False when there is none.
    public mutating func goBack() -> Bool {
        guard text.isEmpty else { return false }
        if target != nil { target = nil; return true }
        if kind != nil { kind = nil; return true }
        if verb != nil { (verb, said) = (nil, ""); return true }
        return false
    }

    /// Returns what is to be done once the sentence is complete.
    public mutating func choose(_ suggestion: Suggestion) -> Action? {
        switch suggestion.effect {
        case .verb(let chosen): (verb, text) = (chosen, "")
        case .kind(let chosen): (kind, text) = (chosen, "")
        case .target(let chosen):
            // Found by a title that begins with that very word, so it wasn't meant as a verb.
            if verb == .add || verb == .delete { (verb, said) = (nil, "") }
            (target, text) = (chosen, "")
        case .act(let action): return action
        }
        return nil
    }

    // MARK: Suggestions

    public func suggestions(_ stock: Stock) -> [Suggestion] {
        guard !isTooLong else { return [] }
        let all = switch blank {
        case .start: verbs(stock) + items(text, stock).map(\.line)
        case .target: verb == .add ? additions(stock) : verb == .delete ? titles(stock).map(\.line) + sentence(stock) : sentence(stock)
        case .goal: target.map { goals(of: $0, stock) } ?? []
        }
        var seen: Set<Effect> = []
        // The projects have the last line while something is added.
        return Array(all.filter { seen.insert($0.effect).inserted }.prefix(verb == .add ? Self.most - 1 : Self.most))
    }

    /// Said when there is nothing to choose.
    public func hint(_ stock: Stock) -> String {
        if isTooLong { return "That’s too long for here." }
        if let target {
            guard isThere(target, stock) else { return "That one is gone. Backspace goes back." }
            if case .issue(let id) = target, let name = column(of: id, stock).map({ Self.plain($0.name) }), Self.plain(text) == name || Self.plain(text).hasSuffix(" " + name) { return "It’s there already." }
            return "Nothing like that here. Backspace goes back."
        }
        if let kind, !stock.kinds.contains(kind) { return "\(kind.title)s are turned off." }
        if verb == .add { return "Type what to write down." }
        if stock.entries.isEmpty { return verb == nil && !stock.kinds.isEmpty ? "There is nothing open. Begin with “add” to write it down." : "There is nothing open." }
        return whole(stock).isThereAlready ? "It’s there already." : verb == nil ? "Nothing open fits that. Begin with “add” to write it down." : "Nothing open fits that."
    }

    /// What is sure comes first: a title in full, then "… to …" with a whole column or time at its end. Then the titles that go on like
    /// this, because choosing one of them changes nothing yet. Only then what a few letters could also mean.
    private func sentence(_ stock: Stock) -> [Suggestion] {
        let typed = Self.plain(text)
        // On the way to "mark as done …".
        if saidMark, typed == "done" || typed.count > 1 && "as done".hasPrefix(typed) { return [Suggestion(title: Verb.done.title, detail: Verb.done.hint, effect: .verb(.done))] }
        let items = items(text, stock), whole = whole(stock)
        guard !typed.isEmpty else { return items.map(\.line) }
        // "delete login in work" is about Work first, unless that is a whole title. Then the titles that go on like this, and nothing else.
        if verb?.hasGoal == false, let (words, project) = Self.placed(text, stock) { return (items.filter(\.isFull) + self.items(words, stock, in: project.id) + items.filter { $0.isStart && !$0.isFull }).map(\.line) }
        return items.filter(\.isFull).map(\.line) + whole.sure + items.filter { !$0.isFull }.map(\.line) + whole.others
    }

    // MARK: Adding

    /// Where a new task goes: to the project on the page, unless another one was chosen.
    private var chosen: Int?
    /// The name of the project something is in, when there are several.
    private func place(of target: Target, _ stock: Stock) -> String? {
        guard stock.projects.count > 1, case .issue(let id) = target, let project = stock.issues.first(where: { $0.id == id })?.projectID else { return nil }
        return stock.projects.first { $0.id == project }.map { WatchJudge.clip($0.name, to: 18) }
    }
    private func place(_ stock: Stock) -> Project? { stock.projects.first { $0.id == chosen } ?? stock.projects.first }

    /// The projects to choose from while a task may be what is being added, and the one it goes to with this line.
    public func places(_ stock: Stock, line: Effect?) -> (all: [Project], here: Int)? {
        guard verb == .add, kind == nil || kind == .task, stock.kinds.contains(.task), stock.projects.count > 1, let here = place(stock) else { return nil }
        if case .act(.add(.task, _, let project?)) = line { return (stock.projects, project) }
        return (stock.projects, here.id)
    }

    /// Clicked, which counts more than what the words say. Their "in work" goes if the highlighted line took it for a project, and stays
    /// if it is part of a title. Returns the line for that project.
    public mutating func choose(place: Int, _ stock: Stock, line: Effect?) -> Effect? {
        let isTitle = if case .act(.add(_, let words, _)) = line { Self.plain(text).hasSuffix(Self.plain(words)) } else { false }
        if !isTitle, let found = Self.placed(text, stock) { text = found.words }
        chosen = place
        return suggestions(stock).first { if case .act(.add(.task, _, place)) = $0.effect { true } else { false } }?.effect
    }

    /// The same words as each thing they can become. What is said outright comes first: "add task buy milk", "add call anna at 5".
    private func additions(_ stock: Stock) -> [Suggestion] {
        func choice(_ kind: Kind) -> Suggestion { Suggestion(title: kind.title, detail: kind == .task ? place(stock)?.name ?? "" : "", effect: .kind(kind)) }
        guard !Self.plain(text).isEmpty else { return kind == nil ? stock.kinds.map(choice) : [] }
        // Its page can have been turned off meanwhile.
        if let kind { return stock.kinds.contains(kind) ? places(kind, text) : [] }
        /// "Buy milk in work" goes there and is called "Buy milk". All of it can be the title as well.
        func places(_ kind: Kind, _ words: String) -> [Suggestion] {
            guard kind == .task else { return [addition(kind, words, stock)] }
            let named = Self.placed(words, stock).map { [addition(kind, $0.words, stock, $0.project)] } ?? []
            let usual = [addition(kind, words, stock, place(stock))]
            return chosen == nil ? named + usual : usual + named
        }
        var lines: [Suggestion] = [], later: [Suggestion] = [], clicked: [Suggestion] = []
        let named = Self.named(text).flatMap { stock.kinds.contains($0.0) ? $0 : nil }
        // Whoever has clicked a project wants a task there, whatever else the words could be, and also after the next letter.
        if chosen != nil, stock.kinds.contains(.task), named?.1.isEmpty != true { clicked = places(.task, named?.1 ?? text) }
        if let (kind, words) = named { lines += words.isEmpty ? [choice(kind)] : places(kind, words) }
        // A project is a reason for a task, also with a time. But whoever says "remind me" means that first.
        else if stock.kinds.contains(.task), Self.placed(text, stock) != nil {
            if Self.plain(text).hasPrefix("remind") { later = places(.task, text) } else { lines += places(.task, text) }
        }
        let isReminder = Self.plain(text).hasPrefix("remind") || Self.read(.reminder, text, now: stock.now, stock.calendar).due?.hasTime == true
        for kind in stock.kinds.filter({ $0 == .reminder && isReminder }) + stock.kinds.filter({ $0 != .reminder || !isReminder }) {
            let line = addition(kind, text, stock, kind == .task ? place(stock) : nil)
            // A date or a label that was taken out can leave a capital letter behind.
            if !(clicked + lines).contains(where: { Self.plain($0.title) == Self.plain(line.title) && $0.detail == line.detail }) { lines.append(line) }
        }
        let titles = titles(stock)
        return clicked + titles.filter(\.isFull).map(\.line) + lines + later + titles.filter { !$0.isFull }.map(\.line)
    }

    /// What is there already and is called like this, verb included: "New laptop", "Delete old branches".
    private func titles(_ stock: Stock) -> [Item] {
        guard !said.isEmpty, kind == nil, !Self.plain(text).isEmpty else { return [] }
        var other = self
        other.verb = nil
        return other.items(said + " " + text.drop(while: \.isWhitespace), stock).filter(\.isStart)
    }

    private func addition(_ kind: Kind, _ words: String, _ stock: Stock, _ project: Project? = nil) -> Suggestion {
        let parsed = Self.read(kind, words, now: stock.now, stock.calendar, people: stock.people)
        var facts = [kind == .task ? parsed.kind.label : kind.title]
        if let project { facts.append(WatchJudge.clip(project.name, to: 18)) }
        if let due = parsed.due { facts.append(due.label(now: stock.now, calendar: stock.calendar)) } else if kind == .reminder { facts.append("no date") }
        if parsed.repeats != .never { facts.append(parsed.repeats.label) }
        if parsed.priority != .medium { facts.append(parsed.priority.label) }
        facts += parsed.labels.map { "#" + $0 }
        if !parsed.person.isEmpty { facts.append("@" + parsed.person) }
        return Suggestion(title: String(parsed.title.prefix(200)), detail: facts.joined(separator: " · "), effect: .act(.add(kind, words, project: project?.id)))
    }

    /// Read the same way as in the window for writing something down.
    public static func read(_ kind: Kind, _ words: String, now: Date, _ calendar: Calendar, people: [String]? = nil) -> QuickParse.Parsed {
        let parser = QuickParse(now: now, calendar: calendar, people: people)
        return switch kind { case .task: parser.issue(words); case .reminder: parser.reminder(words); case .idea: parser.idea(words) }
    }

    /// "buy milk in work", once the whole name is there.
    private static func placed(_ text: String, _ stock: Stock) -> (words: String, project: Project)? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let found = stock.projects.compactMap { project in
            text.range(of: " in " + project.name, options: [.backwards, .anchored, .caseInsensitive, .diacriticInsensitive, .widthInsensitive]).map { (String(text[..<$0.lowerBound]), project) }
        }
        return found.filter { !plain($0.0).isEmpty }.min { $0.0.count < $1.0.count }
    }

    /// "a task to buy milk" says what it is, and then the rest. A "to do list" keeps its "to".
    private static func named(_ text: String) -> (Kind, String)? {
        var words = text[...]
        func next() -> String {
            words = words.drop(while: \.isWhitespace)
            let word = words.prefix { !$0.isWhitespace }
            words = words[word.endIndex...].drop(while: \.isWhitespace)
            return plain(word).trimmingCharacters(in: .punctuationCharacters)
        }
        var word = next()
        if word == "a" || word == "an" { word = next() }
        guard let kind = Kind(rawValue: word == "todo" ? "task" : word) else { return nil }
        let rest = words
        guard kind != .idea, next() == "to", !words.isEmpty, !plain(words).hasPrefix("do list") else { return (kind, String(rest)) }
        return (kind, String(words))
    }

    /// In the second blank, or once the item has been chosen. "Move" and "to" may be said once more.
    private func goals(of target: Target, _ stock: Stock) -> [Suggestion] {
        var words = text[...].drop(while: \.isWhitespace), tries = [String(words)]
        while let space = words.firstIndex(where: \.isWhitespace), Self.links.contains(Self.plain(words[..<space])) || verb == nil && Self.plain(words[..<space]) == "move" {
            words = words[space...].drop(while: \.isWhitespace)
            tries.append(String(words))
        }
        // The full name of a column decides, also of the one it is in: "to do" is not the beginning of "done".
        // A reminder has no columns, and it still isn't done because of one.
        let project = if case .issue(let id) = target { stock.issues.first { $0.id == id }?.projectID } else { Int?.none }
        // The "to" has gone into the sentence already, and nobody writes it twice: "move login to do".
        for words in tries + (verb == .snooze ? [] : ["to " + tries[0]]) where verb != .snooze && !(project == nil && Self.date(words, now: stock.now, stock.calendar) != nil) {
            guard let column = stock.columns.first(where: { (project == nil || $0.projectID == project) && Self.plain($0.name) == Self.plain(words) }) else { continue }
            return goals(of: target, words, stock).filter { Self.leads($0, to: column) }
        }
        return tries.lazy.map { goals(of: target, $0, stock) }.first { !$0.isEmpty } ?? []
    }

    private static func leads(_ line: Suggestion, to column: BoardColumn?) -> Bool {
        switch line.effect {
        case .act(.move(_, let id)): id == column?.id
        case .act(.finish): column?.isDone ?? true
        default: false
        }
    }

    private struct Item { let isFull: Bool, isStart: Bool, line: Suggestion }

    private func isThere(_ target: Target, _ stock: Stock) -> Bool { stock.entries.contains { $0.target == target } }
    private func column(of issue: Int, _ stock: Stock) -> BoardColumn? {
        stock.issues.first { $0.id == issue }.flatMap { issue in stock.columns.first { $0.id == issue.columnID } }
    }

    private func verbs(_ stock: Stock) -> [Suggestion] {
        let typed = Self.plain(text)
        return Verb.allCases.filter { verb in
            guard verb != .add ? !stock.entries.isEmpty : !stock.kinds.isEmpty, verb != .snooze || !stock.reminders.isEmpty, verb != .move || !stock.issues.isEmpty || !stock.reminders.isEmpty else { return false }
            return typed.isEmpty || verb.words.contains { $0.hasPrefix(typed) }
        }.map { Suggestion(title: $0.title, detail: $0.hint, effect: .verb($0)) }
    }

    /// Which of them fit, the best first. With a verb that needs nothing more, choosing one finishes the sentence.
    private func items(_ words: String, _ stock: Stock, in project: Int? = nil) -> [Item] {
        let typed = Self.plain(words), issues = Dictionary(uniqueKeysWithValues: stock.issues.map { ($0.id, $0) }), reminders = Dictionary(uniqueKeysWithValues: stock.reminders.map { ($0.id, $0) })
        var found: [(rank: Int, isElsewhere: Bool, entry: Stock.Entry)] = []
        for entry in stock.entries {
            var isOver = false, isElsewhere = false
            if let project { guard case .issue(let id) = entry.target, issues[id]?.projectID == project else { continue } }
            switch entry.target {
            case .issue(let id):
                isOver = issues[id]?.completedAt != nil
                isElsewhere = stock.projects.first.map { $0.id != issues[id]?.projectID } ?? false
                if verb == .snooze || isOver && verb != .move && verb != .open && verb != .edit && verb != .delete { continue }
            case .reminder(let id):
                guard let reminder = reminders[id] else { continue }
                if verb == .snooze { if reminder.ringsAt(calendar: stock.calendar) == nil { continue } }
                // Its task is in the list already, under the same name, and takes the reminder along.
                else if verb != .open, verb != .edit, reminder.repeats == .never, let task = reminder.issueID.flatMap({ issues[$0] }), task.completedAt == nil,
                        entry.plain == Self.plain(task.title) || entry.plain == Self.plain("\(task.key) \(task.title)") { continue }
            case .idea: if verb == .snooze { continue }
            }
            if let rank = Self.rank(typed, entry.plain, entry.words, entry.key) { found.append((rank + (isOver ? 10 : 0), isElsewhere, entry)) }
        }
        // What fits equally well comes from the project on the page first, and otherwise as it came: that is the order of the pages.
        let best = found.enumerated().sorted { a, b in let (full, other) = (a.element.rank % 10 > 0 ? 1 : 0, b.element.rank % 10 > 0 ? 1 : 0); return (full, a.element.rank, a.element.isElsewhere ? 1 : 0, a.offset) < (other, b.element.rank, b.element.isElsewhere ? 1 : 0, b.offset) }.prefix(Self.most).map(\.element)
        return best.map { rank, _, entry in
            let detail = switch entry.target {
            // The number says which project it is only to somebody who knows them all.
            case .issue(let id): [issues[id]?.key, place(of: entry.target, stock), column(of: id, stock)?.name].compactMap { $0 }.joined(separator: " · ")
            case .reminder(let id): reminders[id]?.due.map { "Reminder · \($0.label(now: stock.now, calendar: stock.calendar))" } ?? "Reminder"
            case .idea: "Idea"
            }
            let effect: Effect = switch verb {
            case .done: .act(.finish(entry.target))
            case .open: .act(.open(entry.target))
            case .edit: .act(.edit(entry.target))
            case .delete: .act(.delete(entry.target))
            default: .target(entry.target)
            }
            return Item(isFull: !typed.isEmpty && rank % 10 == 0, isStart: !typed.isEmpty && rank % 10 < 2, line: Suggestion(title: entry.title, detail: detail, effect: effect))
        }
    }

    /// The rest of the sentence typed in one go: "login to in progress", "anna tomorrow 9am".
    ///
    /// It could end after any word, so each is tried. A title can have a "to" in it, and so can a column. Where one of these ways has a
    /// title in full, the others don't count, and of two columns the longer name does.
    private func whole(_ stock: Stock) -> (sure: [Suggestion], others: [Suggestion], isThereAlready: Bool) {
        struct Way { let items: [Item], words: String, isLinked: Bool, isName: Bool, isFull: Bool }
        guard let verb, verb.hasGoal else { return ([], [], false) }
        let ends = Set(stock.columns.filter(\.isDone).map { Self.plain($0.name) }).union(["done"]), names = ends.union(stock.columns.map { Self.plain($0.name) })
        func isTime(_ words: String) -> Bool { Self.date(words, now: stock.now, stock.calendar) != nil || stock.reminders.first.map { stock.times($0).contains { Self.plain($0.title) == Self.plain(words) } } == true }
        var ways: [Way] = []
        for space in text.indices.filter({ text[$0].isWhitespace }).suffix(12).reversed() {
            let before = String(text[..<space]), rest = String(text[text.index(after: space)...])
            guard !Self.plain(before).isEmpty, !Self.plain(rest).isEmpty else { continue }
            let parts = rest.split(maxSplits: 1, whereSeparator: \.isWhitespace), isLinked = parts.count == 2 && Self.links.contains(Self.plain(parts[0]))
            for (words, isLinked) in isLinked ? [(rest, false), (String(parts[1]), true)] : [(rest, false)] {
                let isName = verb == .move && names.contains(Self.plain(words)), isSure = isName || verb == .snooze && isTime(words)
                guard isSure || isLinked else { continue }
                let found = items(before, stock), full = found.filter(\.isFull)
                if !found.isEmpty { ways.append(Way(items: full.isEmpty ? found : full, words: words, isLinked: isLinked, isName: isSure, isFull: !full.isEmpty)) }
            }
        }
        if ways.contains(where: \.isFull) { ways.removeAll { !$0.isFull } }
        if let longest = ways.filter(\.isName).map({ Self.plain($0.words).count }).max() { ways.removeAll { !$0.isName || Self.plain($0.words).count < longest } }
        var sure: [Suggestion] = [], others: [Suggestion] = [], isKnown = false
        for way in ways {
            var lines: [Suggestion] = []
            for item in way.items {
                guard case .target(let target) = item.line.effect else { continue }
                var fitting = goals(of: target, way.words, stock)
                if way.isName, verb == .move {
                    // Only a column of its own project. Whatever has no columns can still be done.
                    let name = Self.plain(way.words), project = if case .issue(let id) = target { stock.issues.first { $0.id == id }?.projectID } else { Int?.none }
                    let own = project.flatMap { project in stock.columns.first { $0.projectID == project && Self.plain($0.name) == name } }
                    guard own != nil || ends.contains(name) && (project == nil || name == "done") else { continue }
                    isKnown = true
                    fitting.removeAll { !Self.leads($0, to: own) }
                }
                lines += fitting.prefix(1).map { Suggestion(title: item.line.title, detail: "→ \($0.title)" + (place(of: target, stock).map { " · " + $0 } ?? ""), effect: $0.effect) }
            }
            // Without the "to" it can just as well be a title that goes on like this.
            if way.isName, way.isLinked || way.isFull { sure += lines } else { others += lines }
        }
        return (sure, others, isKnown && sure.isEmpty && others.isEmpty)
    }

    /// Where it can go, the full name first. Without a verb this is everything that can be done with it.
    private func goals(of target: Target, _ words: String, _ stock: Stock) -> [Suggestion] {
        guard isThere(target, stock) else { return [] }
        let typed = Self.plain(words), isFree = verb == nil
        var result: [(rank: Int, line: Suggestion)] = []
        /// The beginning of a word counts, and not just any letters in it.
        func add(_ title: String, _ action: Action, detail: String = "", as names: [String], behind: Bool = false) {
            guard let rank = typed.isEmpty ? 0 : ([title] + names).compactMap({ Self.rank(typed, Self.plain($0), Self.words(Self.plain($0)), "") }).min(), rank < 3 else { return }
            result.append((rank * 2 + (behind && !typed.isEmpty ? 1 : 0), Suggestion(title: title, detail: detail, effect: .act(action))))
        }
        // "to do" is in "Move to done" as well, and means another column.
        let isMove = isFree && typed.hasPrefix("move to don")
        let project = if case .issue(let id) = target { stock.issues.first { $0.id == id }?.projectID } else { Int?.none }
        let ends = stock.columns.filter { $0.isDone && (project == nil || $0.projectID == project) }.map(\.name)
        func addDone(_ title: String) { add(title, .finish(target), as: ["Done", "Mark as done", "Finished", "Completed"] + ends + (isMove ? ["Move to Done"] : []), behind: isFree) }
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
                    else { add(isFree ? "Move to \(column.name)" : column.name, .move(issue: id, column: column.id), as: [column.name]) }
                }
            }
        case .reminder(let id):
            guard let reminder = stock.reminders.first(where: { $0.id == id }) else { return [] }
            if verb != .snooze { addDone(isFree ? Verb.done.title : "Done") }
            guard reminder.ringsAt(calendar: stock.calendar) != nil else { break }
            func label(_ date: Date) -> String { Due(date, hasTime: true, calendar: stock.calendar).label(now: stock.now, calendar: stock.calendar) }
            // "Until 10" isn’t the beginning of "10 minutes".
            let times = !typed.isEmpty && typed.allSatisfy(\.isNumber) ? [] : stock.times(reminder)
            for time in times { add(isFree ? "Snooze: \(time.title)" : time.title, .snooze(reminder: id, .usual(time.title)), detail: label(time.date), as: [time.title]) }
            if !times.contains(where: { Self.plain($0.title) == typed }), let date = Self.date(words, now: stock.now, stock.calendar) {
                add(isFree ? "Snooze: \(label(date))" : label(date), .snooze(reminder: id, .typed(typed)), as: [words])
            }
        case .idea: if verb != .snooze { addDone(isFree ? Verb.done.title : "Done") }
        }
        if isFree {
            add(Verb.edit.title, .edit(target), as: ["Change", "Rename"])
            add(Verb.open.title, .open(target), detail: "in Verso", as: [])
            // A "d" is for "done" first.
            add(Verb.delete.title, .delete(target), as: ["Remove"], behind: true)
        }
        return result.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.line)
    }

    // MARK: Words

    private static let links: Set = ["to", "as", "until", "till", "for"]

    /// "tomorrow 9am" or "2 hours", when all of it is about time and it is still to come.
    public static func date(_ words: String, now: Date, _ calendar: Calendar) -> Date? {
        // "Until 10" is more likely a time of day than ten minutes, but which?
        guard words.contains(where: \.isLetter) || words.contains(":") else { return nil }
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
