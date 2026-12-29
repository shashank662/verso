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
        doingStock = stock
        return stock
    }
    var doingChoices: [Doing.Suggestion] { doing.suggestions(stock) }
    var doingHint: String { doing.hint(stock) }

    func startDoing() {
        doing = Doing()
        doingChoice = nil
    }

    /// What was typed may finish a word of the sentence. Only once the field has let go of the letter: before that it would write the
    /// old text back.
    func settleDoing() {
        doing.settle(stock)
        chooseFirst()
    }

    /// The line itself is remembered and not its place: another one may take that place before Return is pressed.
    private func chooseFirst() { doingChoice = doing.picksFirst ? doingChoices.first?.effect : nil }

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
        doingChoice = choices[next].effect
        // The keyboard stays in the field, so VoiceOver wouldn’t notice.
        SpeechWindow.announce([choices[next].title, choices[next].detail].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// Return. Does nothing when the chosen line has gone meanwhile.
    func takeChoice() -> Bool { doingChoices.first { $0.effect == doingChoice }.map(choose) ?? false }

    /// True once it is done. If it couldn’t be saved, the window stays and says why.
    func choose(_ suggestion: Doing.Suggestion) -> Bool {
        guard let action = doing.choose(suggestion) else { chooseFirst(); return false }
        let before = toast?.id
        switch action {
        case .finish(.issue(let id)): if let issue = store.issue(id) { finish(issue) }
        case .finish(.reminder(let id)): if let reminder = store.reminders.first(where: { $0.id == id }) { finish(reminder) }
        case .finish(.idea(let id)): if let idea = store.ideas.first(where: { $0.id == id }) { finish(idea) }
        case .snooze(let id, let time):
            let until = switch time {
            case .usual(let title): Snooze.allCases.first { $0.title == title }?.date(from: .now, calendar: calendar)
            case .typed(let words): Doing.date(words, now: .now, calendar)
            }
            if let until, let reminder = store.reminders.first(where: { $0.id == id }) { snooze(reminder, until: until) }
        case .move(let id, let column):
            guard let old = store.issue(id) else { break }
            move(id, to: column, before: nil)
            // Finishing says so itself.
            if let new = store.issue(id), new.columnID == column, toast?.id == before, let name = store.columns.first(where: { $0.id == column })?.name {
                say("\(new.key) moved to \(name)") { [store] in store.unfinishIssue(old) }
            }
        case .open(let target):
            guard isThere(target) else { return false }
            actions.reveal(target)
            return true
        }
        // Each of them says what it has done. Another problem that comes up meanwhile is none of this one’s business.
        guard let toast, toast.id != before else { return false }
        actions.saidElsewhere(toast.text) { [weak self] in
            // The same way back is in the main window for a while. It is only good once.
            if self?.toast?.id == toast.id { self?.undo() } else { toast.undo?() }
        }
        return true
    }

    private func isThere(_ target: Doing.Target) -> Bool {
        switch target {
        case .issue(let id): store.issue(id) != nil
        case .reminder(let id): store.reminders.contains { $0.id == id }
        case .idea(let id): store.ideas.contains { $0.id == id }
        }
    }
}
