import VersoCore
import SwiftUI

/// Who is on a task, for those who lead a team. Nothing of this shows until it is switched on in Settings.
extension AppModel {
    var hasPeople: Bool {
        get { prefs.hasPeople }
        // Nobody could see, or change, that the board is still narrowed to somebody.
        set { prefs.hasPeople = newValue; if !newValue { issueFilter.person = nil } }
    }

    /// Reads what is typed for a task.
    var parser: QuickParse { QuickParse(calendar: calendar, people: hasPeople ? store.people : nil) }

    /// Puts somebody on a task, or nobody when the name is empty. Returns false when that could not be saved.
    @discardableResult
    func assign(_ person: String, to id: Int) -> Bool {
        guard let before = store.issue(id), before.person != person else { return true }
        func set(_ person: String) -> Bool {
            // Only who is on it. Whatever else is edited in the meantime stays.
            guard var issue = store.issue(id) else { return true }
            issue.person = person
            return store.updateIssue(issue)
        }
        guard set(person) else { return false }
        say(person.isEmpty ? "Nobody is on \(before.key) now" : "\(person) is on \(before.key)") { _ = set(before.person) }
        return true
    }

    /// The same with a name that was typed. Somebody who is known already does not become two people. On their own task, it is a
    /// correction of how they are written.
    func assign(named typed: String, to id: Int) -> Bool {
        let name = People.clean(typed), known = People.same(name, among: store.people)
        return assign(known == store.issue(id)?.person ? name : known ?? name, to: id)
    }
}

/// The initials of whoever is on a task.
struct PersonChip: View {
    let name: String
    var body: some View {
        Text(People.initials(of: name)).font(.system(size: 8.5, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(Theme.color(of: name)).padding(.horizontal, 2)
            .frame(width: 18, height: 18).background(Theme.color(of: name).opacity(Contrast.labelTint), in: .circle)
            .contentShape(.circle).help(name).accessibilityLabel(name)
    }
}

/// Who is on a task, as a button that lets somebody else take over.
struct PersonButton: View {
    let issue: Issue
    let model: AppModel
    @State private var isNaming = false

    var body: some View {
        let people = model.store.people
        Menu {
            ForEach(people, id: \.self) { choice($0, $0) }
            if !people.isEmpty { Divider() }
            Button("Somebody new…") { isNaming = true }
            choice("Nobody", "")
        } label: {
            HStack(spacing: 5) { Image(systemName: "person"); Text(issue.person.isEmpty ? "Person" : WatchJudge.clip(issue.person, to: 30)) }
        }
        .menuStyle(.button).buttonStyle(QuietButtonStyle(tint: issue.person.isEmpty ? Theme.ink2 : Theme.ink)).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Person: \(issue.person.isEmpty ? "nobody" : issue.person)")
        .popover(isPresented: $isNaming, arrowEdge: .bottom) { NewPerson { if model.assign(named: $0, to: issue.id) { isNaming = false } } }
    }

    private func choice(_ title: String, _ person: String) -> some View {
        Button { model.assign(person, to: issue.id) } label: { if person == issue.person { Image(systemName: "checkmark") }; Text(title) }
    }
}

/// Asks for the name of somebody who has not had a task yet. The name stays there until it could be saved.
struct NewPerson: View {
    let save: (String) -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool
    var body: some View {
        Field("Name", text: $name).textFieldStyle(.plain).font(Theme.body).focused($isFocused)
            .onSubmit { if !People.clean(name).isEmpty { save(name) } }
            .padding(.horizontal, 10).frame(height: 30).background(Theme.hover, in: .rect(cornerRadius: 7))
            .padding(12).frame(width: 220)
            .takesFocus($isFocused)
    }
}
