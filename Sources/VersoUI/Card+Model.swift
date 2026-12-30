import Foundation
import VersoCore

/// One item, open for editing in the small window, and how it was before.
struct Card {
    enum Before { case issue(Issue), reminder(Reminder), idea(Idea) }
    let target: Doing.Target, before: Before
    /// Added a moment ago, only to write more about it.
    let isNew: Bool
}

extension AppModel {
    /// False when it is gone meanwhile.
    func openCard(_ target: Doing.Target, isNew: Bool) -> Bool {
        // What is still being typed about it elsewhere belongs to it.
        flush()
        guard let before = current(target) else { return false }
        card = Card(target: target, before: before, isNew: isNew)
        return true
    }

    private func current(_ target: Doing.Target) -> Card.Before? {
        switch target {
        case .issue(let id): store.issue(id).map { .issue($0) }
        case .reminder(let id): store.reminders.first { $0.id == id }.map { .reminder($0) }
        case .idea(let id): store.ideas.first { $0.id == id }.map { .idea($0) }
        }
    }

    /// Saves the last letters. False when that failed just now: the window stays then and says why.
    func canCloseCard() -> Bool {
        let hadProblem = store.problem != nil
        flush()
        return hadProblem || store.problem == nil
    }

    /// The window is closing. Says once what has changed, with the way back.
    func endCard() {
        guard let card else { return }
        flush()
        self.card = nil
        guard let now = current(card.target) else { return }
        let last = toast?.id
        if card.isNew {
            switch now {
            case .issue(let issue): say("\(issue.key) added\(place(of: issue))") { [store] in store.delete(.issue(issue.id)) }
            case .reminder(let reminder): say("\(quoted(reminder.title)) added") { [store] in store.delete(.reminder(reminder.id)) }
            case .idea(let idea): say("\(quoted(idea.body)) added") { [store] in store.delete(.idea(idea.id)) }
            }
        } else {
            switch (card.before, now) {
            case (.issue(let old), .issue(let new)):
                var same = old
                (same.position, same.stepsDone, same.stepsTotal) = (new.position, new.stepsDone, new.stepsTotal)
                guard same != new else { return }
                say("\(new.key) changed") { [store] in
                    if old.projectID != new.projectID { store.returnIssue(old) } else if old.columnID != new.columnID { store.unfinishIssue(old) }
                    store.updateIssue(old)
                }
            case (.reminder(let old), .reminder(let new)):
                guard old != new else { return }
                say("\(quoted(new.title)) changed") { [store] in store.updateReminder(old) }
            case (.idea(let old), .idea(let new)):
                guard (old.body, old.labels, old.pinned) != (new.body, new.labels, new.pinned) else { return }
                say("\(quoted(new.body.isEmpty ? old.body : new.body)) changed") { [store] in
                    if old.body != new.body { store.editIdea(old.id, body: old.body) }
                    if old.labels != new.labels { store.setIdeaLabels(old.id, old.labels) }
                    if old.pinned != new.pinned { store.setPinned(old.id, old.pinned) }
                }
            default: return
            }
        }
        tellElsewhere(since: last)
    }

    /// For what ends the editing. True once it is done, and then the window can go.
    func leaveCard(_ action: () -> Void) -> Bool {
        let last = toast?.id
        action()
        guard tellElsewhere(since: last) else { return false }
        card = nil
        return true
    }

    /// The main window is closed, so the figure says what has just been done, with the same way back. False when nothing has been.
    @discardableResult
    func tellElsewhere(since last: UUID?) -> Bool {
        guard let toast, toast.id != last else { return false }
        var isUsed = false
        actions.saidElsewhere(toast.text) { [weak self] in
            // The same way back is in the main window for a while. It is only good once.
            guard !isUsed else { return }
            isUsed = true
            if self?.toast?.id == toast.id { self?.undo() } else { toast.undo?() }
        }
        return true
    }

    /// Any app can be in front, so the bubble has to name it. Its first line is enough.
    func quoted(_ title: String) -> String { "“\(WatchJudge.clip(String(title.prefix { !$0.isNewline }), to: 40))”" }

    /// Where a task has gone, when there is more than one place.
    func place(of issue: Issue) -> String {
        guard store.projects.count > 1, let project = store.projects.first(where: { $0.id == issue.projectID }) else { return "" }
        return " to " + WatchJudge.clip(project.name, to: 24)
    }

    func move(_ issue: Issue, toProject project: Int) {
        guard store.moveIssue(issue.id, toProject: project), let new = store.issue(issue.id) else { return }
        // The board goes along, or it would be gone from the page behind it.
        if card == nil { openProject(project) }
        say("\(issue.key) is \(new.key) now") { [store] in store.returnIssue(issue) }
    }

    /// Adds it and hands over what it is now. nil when that could not be saved.
    func add(_ kind: Doing.Kind, _ parsed: QuickParse.Parsed, words: String, to place: Project?) -> (target: Doing.Target, item: Store.Item, name: String)? {
        switch kind {
        case .task:
            guard let issue = addIssue(parsed, to: place) else { return nil }
            return (.issue(issue.id), .issue(issue.id), issue.key + " added" + self.place(of: issue))
        // The newest one has the highest number.
        case .reminder:
            guard addReminder(parsed), let id = store.reminders.map(\.id).max() else { return nil }
            return (.reminder(id), .reminder(id), quoted(parsed.title) + " added")
        case .idea:
            guard addIdea(words), let id = store.ideas.map(\.id).max() else { return nil }
            return (.idea(id), .idea(id), quoted(parsed.title) + " added")
        }
    }
}
