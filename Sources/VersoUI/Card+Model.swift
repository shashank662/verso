import Foundation
import VersoCore

/// One item, open for editing in the small window.
struct Card {
    let target: Doing.Target
    /// Added a moment ago, only to write more about it.
    let isNew: Bool
    /// What was said before it opened is none of its business.
    fileprivate(set) var toast: UUID?
    /// It has stayed open once because these words couldn't be saved. They are kept and tried again, so it can go now. Others that
    /// can't be saved either are said again.
    fileprivate var warnedAbout: [String] = []
}

extension AppModel {
    /// False when it is gone meanwhile.
    func openCard(_ target: Doing.Target, isNew: Bool) -> Bool {
        // What is still being typed about it elsewhere belongs to it.
        flush()
        guard name(of: target) != nil else { return false }
        card = Card(target: target, isNew: isNew, toast: toast?.id)
        return true
    }

    /// As the figure calls it, or nil when it isn't there any more.
    private func name(of target: Doing.Target) -> String? {
        switch target {
        case .issue(let id): store.issue(id)?.key
        case .reminder(let id): store.reminders.first { $0.id == id }.map { quoted($0.title) }
        case .idea(let id): store.ideas.first { $0.id == id }.map { $0.body.isEmpty ? "Idea" : quoted($0.body) }
        }
    }

    /// Saves the last letters. False when that failed: the window stays then, once, and says why.
    func canCloseCard() -> Bool {
        guard let card else { return true }
        flush()
        let id = switch card.target { case .issue(let id): "issue-title-\(id) issue-details-\(id)"; case .reminder(let id): "reminder-title-\(id) reminder-notes-\(id)"; case .idea(let id): "idea-\(id)" }
        let words = id.split(separator: " ").compactMap { unsaved[String($0)]?.text }
        self.card?.warnedAbout = words
        return words.isEmpty || words == card.warnedAbout
    }

    /// The window is closing. What has just been added is said now, with the way back.
    func endCard() {
        guard let card else { return }
        flush()
        self.card = nil
        guard card.isNew, let name = name(of: card.target) else { return }
        let last = toast?.id
        switch card.target {
        case .issue(let id): say("\(name) added\(store.issue(id).map(place) ?? "")") { [store] in store.delete(.issue(id)) }
        case .reminder(let id): say("\(name) added") { [store] in store.delete(.reminder(id)) }
        case .idea(let id): say("\(name) added") { [store] in store.delete(.idea(id)) }
        }
        tellElsewhere(since: last)
    }

    /// What was said since the card is open: "Reminder removed", with its Undo.
    var cardToast: Toast? { card.flatMap { card in toast.flatMap { $0.id == card.toast ? nil : $0 } } }

    /// For what ends the editing. True once it is done, and then the window can go.
    func leaveCard(_ action: () -> Void) -> Bool {
        let last = toast?.id
        action()
        // Whatever ends it has a way back. Anything else was only a remark, and is shown in the card.
        guard toast?.undo != nil, tellElsewhere(since: last) else { return false }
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
        say("\(issue.key) is \(new.key) now") { [weak self] in
            guard let self, store.returnIssue(issue), card == nil else { return }
            openProject(issue.projectID)
        }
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
