import SwiftUI
import VersoCore

/// The field somebody most likely wants first: the title of what is there already, the details of what has just been added.
enum CardStart { case title, details }

/// Everything about one task, reminder or idea in the small window, from any app. It is saved while somebody types.
struct CardView: View {
    let model: AppModel
    let card: Card
    let close: () -> Void
    let resized: () -> Void
    private var start: CardStart { card.isNew ? .details : .title }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SaveProblem(store: model.store).padding(.horizontal, 12)
            switch card.target {
            case .issue(let id):
                if let issue = model.store.issue(id) { IssueDetail(issue: issue, model: model, leave: leave, start: start).frame(height: 420) } else { gone }
            case .reminder(let id):
                if let reminder = model.store.reminders.first(where: { $0.id == id }) { self.reminder(reminder) } else { gone }
            case .idea(let id):
                if let idea = model.store.ideas.first(where: { $0.id == id }) { self.idea(idea) } else { gone }
            }
            HStack(spacing: 8) {
                Button("Open in Verso") { if model.canCloseCard() { close(); model.actions.reveal(card.target) } }.buttonStyle(QuietButtonStyle()).fixedSize()
                Spacer(minLength: 0)
                if let toast = model.cardToast {
                    Text(toast.text).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(2)
                    if toast.undo != nil { Button("Undo") { model.undo() }.buttonStyle(QuietButtonStyle()).fixedSize() }
                } else { Text("Saved as you type").font(Theme.small).foregroundStyle(Theme.ink3) }
                // The ⌘⏎ that has opened it can still be held down.
                Button("Close") { if NSApp.currentEvent.map({ $0.type == .keyDown && $0.isARepeat }) != true { close() } }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.return, modifiers: .command).help("⌘⏎")
            }
            .frame(minHeight: 30).padding(.horizontal, 16)
        }
        .padding(.vertical, 12).frame(width: 440)
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent).tint(model.accent.color)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in resized() }
    }

    /// Done, deleted, or turned into something else: nothing is left to edit, and the figure says what became of it.
    private func leave(_ action: () -> Void) { if model.leaveCard(action) { close() } }

    private var gone: some View { Text("That one is gone.").foregroundStyle(Theme.ink2).padding(.horizontal, 16) }

    private func header(_ title: String, tick: @escaping () -> Void, delete: Store.Item, name: String) -> some View {
        HStack(spacing: 8) {
            TickButton(name: "Done") { leave(tick) }
            Text(title).font(Theme.strong).foregroundStyle(Theme.ink2)
            Spacer()
            IconButton(symbol: "trash", name: "Delete") { if RowClick.accepts() { leave { model.delete(delete, name: name) } } }
        }
    }

    private func reminder(_ reminder: Reminder) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Reminder", tick: { model.finish(reminder) }, delete: .reminder(reminder.id), name: model.quoted(reminder.title))
            ReminderFields(reminder: reminder, model: model, start: start)
        }
        .padding(.horizontal, 16)
    }

    private func idea(_ idea: Idea) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Idea", tick: { model.finish(idea) }, delete: .idea(idea.id), name: idea.body.isEmpty ? "Idea" : model.quoted(idea.body))
            if idea.kind == .voice { VoiceStrip(idea: idea, model: model) }
            AutosavingText(key: "idea-\(idea.id)", prompt: "Idea", value: idea.body, model: model, allowsEmpty: idea.kind == .voice, lines: 3...14, isFirst: true) { IdeaRow.keep($0, idea, model) }
                .padding(10).background(Theme.raised, in: .rect(cornerRadius: Theme.corner)).overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
            FlowLayout(spacing: 6) {
                LabelButton(labels: idea.labels, known: model.store.allLabels) { model.store.setIdeaLabels(idea.id, $0) }
                ForEach(idea.labels, id: \.self) { LabelChip(label: $0).frame(height: 28) }
                Button(idea.pinned ? "Unpin" : "Pin to the top") { model.store.setPinned(idea.id, !idea.pinned) }.buttonStyle(QuietButtonStyle())
                if model.prefs.isOn(.tasks) { Button("Make it a task") { leave { model.turn(idea, into: .tasks) } }.buttonStyle(QuietButtonStyle()) }
                if model.prefs.isOn(.reminders) { Button("Make it a reminder") { leave { model.turn(idea, into: .reminders) } }.buttonStyle(QuietButtonStyle()) }
            }
        }
        .padding(.horizontal, 16)
    }
}
