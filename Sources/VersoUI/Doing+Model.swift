import Foundation
import VersoCore

extension AppModel {
    /// Everything that is open right now, without the pages somebody has turned off.
    private var stock: Doing.Stock {
        let issues = prefs.isOn(.tasks) ? store.issues : [], reminders = prefs.isOn(.reminders) ? store.reminders : [], ideas = prefs.isOn(.ideas) ? store.ideas : []
        // The titles are only read again when something has changed. The clock always is.
        var stock = doingStock.flatMap { $0.isSame(issues, store.columns, reminders, ideas) ? $0 : nil }
            ?? Doing.Stock(issues: issues, columns: store.columns, reminders: reminders, ideas: ideas, now: .now, calendar: calendar, times: { _ in [] })
        let now = Date.now, calendar = calendar
        (stock.now, stock.calendar) = (now, calendar)
        stock.times = { reminder in Snooze.choices(for: reminder, now: now, calendar: calendar).map { ($0.title, $0.date(from: now, calendar: calendar)) } }
        stock.kinds = Doing.Kind.allCases.filter { switch $0 { case .task: prefs.isOn(.tasks) && project != nil; case .reminder: prefs.isOn(.reminders); case .idea: prefs.isOn(.ideas) } }
        stock.projects = project.map { shown in [shown] + store.projects.filter { $0.id != shown.id } } ?? []
        stock.people = parser.people
        doingStock = stock
        return stock
    }
    var doingChoices: [Doing.Suggestion] { doing.suggestions(stock) }
    var doingHint: String { doing.hint(stock) }

    /// Something new that was still being written when another window came in front is there again. What was typed is never lost.
    /// No line is chosen yet: a Return meant for something else mustn’t add it.
    func startDoing(afresh: Bool = true) {
        if !afresh, doing.isUnfinished { choose(line: nil); return }
        doing = Doing()
        choose(line: nil)
    }

    /// What was typed may finish a word of the sentence. Only once the field has let go of the letter: before that it would write the
    /// old text back.
    func settleDoing() {
        // Pasted along with a line, and nothing would match any more. This comes back here.
        if doing.text.contains(where: \.isNewline) {
            doing.text = doing.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return
        }
        doing.settle(stock)
        chooseFirst()
    }

    /// The line itself is remembered and not its place: another one may take that place before Return is pressed.
    private func chooseFirst() { choose(line: doing.picksFirst ? doingChoices.first?.effect : nil) }

    private func choose(line: Doing.Effect?) {
        doingChoice = line
        doingSeen = (doing.text, .now, store.reminders)
        doingRemark = nil
    }

    var doingPlaces: (all: [Project], here: Int)? { doing.places(stock, line: doingChoice) }
    func chooseDoingPlace(_ project: Int) {
        if let line = doing.choose(place: project, stock, line: doingChoice) { choose(line: line) } else { chooseFirst() }
    }

    func emptyBlank() -> Bool {
        guard doing.goBack() else { return false }
        chooseFirst()
        return true
    }

    /// Up and down through the list, and around its ends.
    func moveChoice(by step: Int) {
        let choices = doingChoices
        guard !choices.isEmpty else { return }
        let now = choices.firstIndex { $0.effect == doingChoice }
        let next = now.map { ($0 + step + choices.count) % choices.count } ?? (step > 0 ? 0 : choices.count - 1)
        choose(line: choices[next].effect)
        // The keyboard stays in the field, so VoiceOver wouldn’t notice.
        SpeechWindow.announce([choices[next].title, choices[next].detail].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// Return. Does nothing when the chosen line has gone meanwhile.
    func takeChoice(withDetails: Bool = false) -> Bool {
        // Letters that came in the same moment haven’t been looked at yet.
        guard doingSeen.text == doing.text else { return false }
        return doingChoices.first { $0.effect == doingChoice }.map { choose($0, withDetails: withDetails) } ?? false
    }

    /// The reminder as it was when its line was looked at. A daily one that has been ticked off since is about tomorrow already.
    private func seen(_ id: Int) -> Reminder? {
        let now = store.reminders.first { $0.id == id }
        return now == doingSeen.reminders.first { $0.id == id } ? now : nil
    }

    /// An hour is an hour from now, on a whole minute. But "5pm" that has turned into tomorrow’s meanwhile isn’t what the line said.
    private func date(_ read: (Date) -> Date?) -> Date? {
        let now = Date.now
        guard let date = read(now), let shown = read(doingSeen.at), abs(date.timeIntervalSince(shown)) <= now.timeIntervalSince(doingSeen.at) + 61 else { return nil }
        return date
    }

    /// True once it is done. If it couldn’t be saved, the window stays and says why.
    func choose(_ suggestion: Doing.Suggestion, withDetails: Bool = false) -> Bool {
        guard let action = doing.choose(suggestion) else { chooseFirst(); return false }
        let before = toast?.id
        switch action {
        case .finish(.issue(let id)): if let issue = store.issue(id) { finish(issue) }
        case .finish(.reminder(let id)): if let reminder = seen(id) { finish(reminder) }
        case .finish(.idea(let id)): if let idea = store.ideas.first(where: { $0.id == id }) { finish(idea) }
        case .snooze(let id, let time):
            let until = switch time {
            case .usual(let title): date { now in Snooze.allCases.first { $0.title == title }?.date(from: now, calendar: calendar) }
            case .typed(let words): date { Doing.date(words, now: $0, calendar) }
            }
            if let until, let reminder = seen(id) { snooze(reminder, until: until) }
        case .move(let id, let column):
            guard let old = store.issue(id) else { break }
            move(id, to: column, before: nil)
            // Finishing says so itself.
            if let new = store.issue(id), new.columnID == column, toast?.id == before, let name = store.columns.first(where: { $0.id == column })?.name {
                say("\(new.key) moved to \(name)") { [store] in store.unfinishIssue(old) }
            }
        case .add(let kind, let words, let project): 
            if store.accepts(words, as: kind.rawValue), let new = add(kind, words, to: project) {
                if withDetails { actions.edit(new.target, true); return true }
                say(new.name) { [store] in store.delete(new.item) }
            }
        case .delete(.issue(let id)): if let issue = store.issue(id) { delete(.issue(id), name: issue.key) }
        case .delete(.reminder(let id)): if let reminder = seen(id) { delete(.reminder(id), name: quoted(reminder.title)) }
        case .delete(.idea(let id)): if let idea = store.ideas.first(where: { $0.id == id }) { delete(.idea(id), name: quoted(idea.body)) }
        case .edit(let target):
            guard isThere(target) else { break }
            actions.edit(target, false)
            return true
        case .open(let target):
            guard isThere(target) else { return false }
            actions.reveal(target)
            return true
        }
        // Each of them says what it has done. Another problem that comes up meanwhile is none of this one’s business.
        guard toast?.id != before, toast != nil else {
            chooseFirst()
            // Its own problem is above it already, if it had one.
            if store.problem == nil { doingRemark = "That one has changed meanwhile. Look once more." }
            return false
        }
        tellElsewhere(since: before)
        return true
    }

    private func add(_ kind: Doing.Kind, _ words: String, to project: Int?) -> (target: Doing.Target, item: Store.Item, name: String)? {
        func read(_ now: Date) -> QuickParse.Parsed { Doing.read(kind, words, now: now, calendar, people: parser.people) }
        let parsed = read(.now)
        guard parsed.due == read(doingSeen.at).due || date({ read($0).due?.date(calendar: calendar) }) != nil else { return nil }
        // The project can have been deleted since its line was drawn.
        let place = store.projects.first { $0.id == project }
        guard kind != .task || place != nil else { return nil }
        return add(kind, parsed, words: words, to: place)
    }

    private func isThere(_ target: Doing.Target) -> Bool {
        switch target {
        case .issue(let id): store.issue(id) != nil
        case .reminder(let id): store.reminders.contains { $0.id == id }
        case .idea(let id): store.ideas.contains { $0.id == id }
        }
    }
}
