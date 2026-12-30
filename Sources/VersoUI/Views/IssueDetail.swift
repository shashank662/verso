import VersoCore
import SwiftUI

/// Everything about one task, at the side of the board.
struct IssueDetail: View {
    let issue: Issue
    let model: AppModel
    /// In the small window, which goes as soon as the task is done or deleted.
    var leave: ((() -> Void) -> Void)?
    /// Where the cursor goes there.
    var start: CardStart?
    @State private var steps: [Step] = []
    @State private var activity: [Activity] = []
    @State private var hasEarlier = false
    @State private var isEditingLabels = false

    /// Text that is not added yet. Kept outside this view, which goes away with the panel.
    private func draft(_ drafts: ReferenceWritableKeyPath<AppModel, [Int: String]>) -> Binding<String> {
        Binding { model[keyPath: drafts][issue.id] ?? "" } set: { model[keyPath: drafts][issue.id] = $0.isEmpty ? nil : $0 }
    }

    /// Changes one field of the task as it is now, so two quick edits never undo each other. Returns false when it could
    /// not be saved.
    @discardableResult
    private func change(_ edit: (inout Issue) -> Void) -> Bool {
        guard var current = model.store.issue(issue.id) else { return true }
        edit(&current)
        defer { reload() }
        return model.store.updateIssue(current)
    }

    private func reload() {
        steps = model.store.steps(of: issue.id)
        loadHistory(earlier: false)
    }

    private func loadHistory(earlier: Bool) {
        let count = earlier ? Store.activityPage : max(Store.activityPage, activity.count)
        let page = model.store.activity(of: issue.id, people: model.hasPeople, before: earlier ? activity.last : nil, limit: count)
        hasEarlier = page.count == count && page.last.map { model.store.hasActivity(of: issue.id, people: model.hasPeople, before: $0) } == true
        if !earlier { activity.removeAll() }
        activity.append(contentsOf: page)
    }

    var body: some View {
        let store = model.store
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if leave == nil { BackButton(key: .cancelAction) { model.flush(); model.openIssue = nil } }
                TickButton(name: issue.completedAt == nil ? "Mark as done" : "Finished", isDone: issue.completedAt != nil) {
                    guard issue.completedAt == nil else { return }
                    if let leave { leave { model.finish(issue) } } else { model.finish(issue); reload() }
                }
                Text(issue.key).font(Theme.code).foregroundStyle(Theme.ink2).textSelection(.enabled)
                columnMenu
                Spacer()
                IconButton(symbol: "trash", name: "Delete \(issue.key)") {
                    guard RowClick.accepts() else { return }
                    if let leave { leave { model.delete(.issue(issue.id), name: issue.key) } } else { model.delete(.issue(issue.id), name: issue.key); model.openIssue = nil }
                }
            }
            .padding(.leading, 16).padding(.trailing, 12).frame(height: 48)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    AutosavingText(key: "issue-title-\(issue.id)", prompt: "Title", value: issue.title, model: model, font: Theme.title, isFirst: start == .title) { title in change { $0.title = title } }
                    FlowLayout(spacing: 6) {
                        if store.projects.count > 1, issue.completedAt == nil { projectMenu }
                        kindMenu
                        priorityMenu
                        DueButton(due: issue.due, model: model, prompt: "Due date") { due in change { $0.due = due } }
                        if model.hasPeople { PersonButton(issue: issue, model: model) }
                        if model.prefs.isOn(.reminders), issue.completedAt == nil, issue.due != nil { remindButton }
                        Button { isEditingLabels = true } label: { HStack(spacing: 5) { Image(systemName: "number"); Text(issue.labels.isEmpty ? "Labels" : issue.labels.joined(separator: ", ")) } }
                            .buttonStyle(QuietButtonStyle(tint: issue.labels.isEmpty ? Theme.ink2 : Theme.ink))
                            .popover(isPresented: $isEditingLabels, arrowEdge: .bottom) { LabelEditor(labels: issue.labels, known: store.allLabels) { labels in change { $0.labels = labels } } }
                    }
                    AutosavingText(key: "issue-details-\(issue.id)", prompt: "Add details…", value: issue.details, model: model, allowsEmpty: true, lines: 3...30, isFirst: start == .details) { details in change { $0.details = details } }
                        .padding(10).background(Theme.raised, in: .rect(cornerRadius: Theme.corner)).overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
                    checklist
                    comments
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 60)
            }
        }
        .onAppear(perform: reload)
        // When the board behind lets go of the keyboard, macOS passes it to the first field here, the title. Reading a task
        // must not turn into editing it, so it is put to rest until a field is clicked.
        .task { if start == nil { for wait in [0, 30, 80] { try? await Task.sleep(for: .milliseconds(wait)); if !Task.isCancelled { Keyboard.rest() } } } }
        .onChange(of: issue) { reload() }
        .onChange(of: model.hasPeople) { reload() }
    }

    private var columnMenu: some View {
        Menu {
            ForEach(model.store.columns(of: issue.projectID)) { column in
                Button { if column.id != issue.columnID { _ = IssueCard.drop([IssueCard.payload(issue)], column: column.id, before: nil, model: model); reload() } } label: {
                    if column.id == issue.columnID { Image(systemName: "checkmark") }
                    Text(column.name)
                }
            }
        } label: { Text(model.store.columns.first { $0.id == issue.columnID }?.name ?? "") }
            .menuStyle(.button).buttonStyle(QuietButtonStyle()).fixedSize().accessibilityLabel("Column")
    }

    private var projectMenu: some View {
        Menu {
            ForEach(model.store.projects) { project in
                Button { if project.id != issue.projectID { model.flush(); model.move(issue, toProject: project.id); reload() } } label: {
                    if project.id == issue.projectID { Image(systemName: "checkmark") }
                    Text(project.name)
                }
            }
        } label: {
            HStack(spacing: 5) { Image(systemName: "folder"); Text(WatchJudge.clip(model.store.projects.first { $0.id == issue.projectID }?.name ?? "", to: 24)) }
        }
        .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().accessibilityLabel("Project")
    }

    private var kindMenu: some View {
        Menu { ForEach(IssueKind.allCases, id: \.self) { kind in Button(kind.label) { change { $0.kind = kind } } } } label: {
            HStack(spacing: 5) { Image(systemName: issue.kind.symbol); Text(issue.kind.label) }
        }
        .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().accessibilityLabel("Type: \(issue.kind.label)")
    }

    private var priorityMenu: some View {
        Menu { ForEach(Priority.allCases.reversed(), id: \.self) { priority in Button(priority.label) { change { $0.priority = priority } } } } label: {
            HStack(spacing: 5) { Image(systemName: issue.priority.symbol); Text(issue.priority.label) }
        }
        .menuStyle(.button).buttonStyle(QuietButtonStyle(tint: issue.priority >= .high ? issue.priority.tint : Theme.ink)).menuIndicator(.hidden).fixedSize().accessibilityLabel("Priority: \(issue.priority.label)")
    }

    @ViewBuilder private var remindButton: some View {
        let linked = model.store.reminders.first { $0.issueID == issue.id }
        Button {
            let now = Date.now
            if let linked { model.store.delete(.reminder(linked.id)); model.say("Reminder removed") { [store = model.store] in store.restore(.reminder(linked.id)) } }
            else if let due = issue.due, model.store.addReminder(title: "\(issue.key) \(issue.title)", due: due, labels: issue.labels, issue: issue.id, now: now) != nil {
                model.actions.askToNotify()
                model.say(due.isLate(at: now, calendar: model.calendar) ? "You’ll be reminded in a few seconds" : "Reminder set")
            }
        } label: { HStack(spacing: 5) { Image(systemName: linked == nil ? "bell" : "bell.fill"); Text(linked == nil ? "Remind me" : "Reminder on") } }
            .buttonStyle(QuietButtonStyle(tint: linked == nil ? Theme.ink2 : model.accent.color))
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(steps.isEmpty ? "Checklist" : "Checklist, \(steps.count(where: \.done)) of \(steps.count)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2)
            ForEach(steps) { step in
                HStack(spacing: 8) {
                    Toggle(isOn: Binding { step.done } set: { model.store.setStep(step.id, done: $0); reload() }) { Text(step.title).foregroundStyle(step.done ? Theme.ink3 : Theme.ink).fixedSize(horizontal: false, vertical: true) }
                        .toggleStyle(CheckStyle())
                    Spacer(minLength: 0)
                    IconButton(symbol: "xmark", name: "Remove \(step.title)", tint: Theme.ink3, size: 20) { if RowClick.accepts() { model.store.deleteStep(step.id); reload() } }
                }
            }
            Field("Add a step", text: draft(\.stepDrafts)).textFieldStyle(.plain).padding(.vertical, 5)
                .onSubmit { if model.store.addStep(to: issue.id, title: model.stepDrafts[issue.id] ?? "") { model.sent(draft(\.stepDrafts)); reload() } }
        }
    }

    private var comments: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notes and history").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2)
            Field("Write a note…", text: draft(\.noteDrafts), axis: .vertical).textFieldStyle(.plain).lineLimit(1...6).takesParagraphs(formats: true)
                .padding(9).background(Theme.raised, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
                .onSubmit { if model.store.comment(on: issue.id, model.noteDrafts[issue.id] ?? "") { model.sent(draft(\.noteDrafts)); reload() } }
            if hasEarlier {
                Button("Show earlier") { loadHistory(earlier: true) }.buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(model.accent.color)
            }
            ForEach(activity.reversed()) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Group {
                        if entry.kind == .comment, !NoteText.isPlain(entry.body) { FormattedText(text: entry.body, copy: model.copy, isSelectable: true) }
                        else { Text(entry.body).font(entry.kind == .comment ? Theme.body : Theme.small).foregroundStyle(entry.kind == .comment ? Theme.ink : Theme.ink2).textSelection(.enabled) }
                    }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(entry.createdAt, format: .dateTime.day().month(.abbreviated).hour().minute()).font(Theme.small).foregroundStyle(Theme.ink3)
                }
            }
        }
    }
}
