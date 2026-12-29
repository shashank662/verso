import Foundation
import VersoCore

extension AppModel {
    /// Everything that is open right now, without the pages somebody has turned off.
    private var stock: Doing.Stock {
        Doing.Stock(issues: prefs.isOn(.tasks) ? store.issues : [], columns: store.columns, reminders: prefs.isOn(.reminders) ? store.reminders : [], ideas: prefs.isOn(.ideas) ? store.ideas : [],
                    now: now, calendar: calendar) { [now, calendar] reminder in Snooze.choices(for: reminder, now: now, calendar: calendar).map { ($0.title, $0.date(from: now, calendar: calendar)) } }
    }
    var doingChoices: [Doing.Suggestion] { doing.suggestions(stock) }

    func startDoing() {
        now = .now
        (doing, doingChoice) = (Doing(), 0)
    }

    /// What was typed may finish a word of the sentence. Only once the field has let go of the letter: before that it would write the
    /// old text back.
    func settleDoing() { doing.settle(stock) }

    func unfill() -> Bool { doing.goBack() }

    /// Up and down through the list, and around its ends.
    func moveChoice(by step: Int) {
        let count = doingChoices.count
        if count > 0 { doingChoice = (doingChoice + step + count) % count }
    }

    /// True once there is nothing left to choose. If it couldn't be saved, the window stays and says why.
    func choose(_ suggestion: Doing.Suggestion) -> Bool {
        guard let action = doing.choose(suggestion) else { return false }
        let before = toast?.id, problems = store.problemVersion
        switch action {
        case .finish(.issue(let id)): if let issue = store.issue(id) { finish(issue) }
        case .finish(.reminder(let id)): if let reminder = store.reminders.first(where: { $0.id == id }) { finish(reminder) }
        case .finish(.idea(let id)): if let idea = store.ideas.first(where: { $0.id == id }) { finish(idea) }
        case .snooze(let id, let until): if let reminder = store.reminders.first(where: { $0.id == id }) { snooze(reminder, until: until) }
        case .move(let id, let column):
            guard let old = store.issue(id) else { break }
            move(id, to: column, before: nil)
            // Finishing says so itself.
            if let new = store.issue(id), new.columnID == column, toast?.id == before, let name = store.columns.first(where: { $0.id == column })?.name {
                say("\(new.key) moved to \(name)") { [store] in store.unfinishIssue(old) }
            }
        case .open(let target):
            actions.reveal(target)
            return true
        }
        guard store.problemVersion == problems else { return false }
        if let toast, toast.id != before { actions.saidElsewhere(toast.text, toast.undo) }
        return true
    }
}
