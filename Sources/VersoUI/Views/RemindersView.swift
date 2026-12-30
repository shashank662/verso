import VersoCore
import SwiftUI

struct RemindersView: View {
    @Bindable var model: AppModel
    @State private var folded: Set<ReminderGroup> = []

    var body: some View {
        let store = model.store
        let shown = store.reminders.filter { model.reminderFilter.allows($0, labels: $0.labels, now: model.now, calendar: model.calendar) }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Composer(prompt: "Remind me to… “call mom tomorrow at 6”", text: $model.reminderDraft, focusRequest: model.focusRequest) {
                    guard store.accepts(model.reminderDraft, as: "reminder"), !model.reminderDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    if model.addReminder(QuickParse(calendar: model.calendar).reminder(model.reminderDraft)) { model.sent($model.reminderDraft) }
                } trailing: { EmptyView() }
                if !model.reminderDraft.isEmpty, Store.fits(model.reminderDraft) { ParsedPreview(parsed: QuickParse(calendar: model.calendar).reminder(model.reminderDraft), model: model) }
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 12)
            if !model.prefs.usesBubble, !model.canNotify, store.reminders.contains(where: { $0.due != nil }) { NotificationsOff(model: model) }
            FilterBar(filter: $model.reminderFilter, groups: Filter<ReminderGroup>.groups(in: store.reminders, now: model.now, calendar: model.calendar, keeping: model.reminderFilter.group),
                      labels: Filter<ReminderGroup>.labels(in: store.reminders.map(\.labels)), total: store.reminders.count)
            if store.reminders.isEmpty {
                EmptyNote(title: "Nothing to remember", text: "A date is optional. Without one, a reminder simply waits here until you tick it off.")
            } else if shown.isEmpty {
                EmptyNote(title: "No matches", text: "Nothing fits these filters together.")
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(ReminderGroup.sections, id: \.self) { section in
                                let items = shown.filter { section.contains($0, now: model.now, calendar: model.calendar) }
                                    .sorted { ($0.ringsAt(calendar: model.calendar) ?? $0.createdAt, $0.id) < ($1.ringsAt(calendar: model.calendar) ?? $1.createdAt, $1.id) }
                                if !items.isEmpty {
                                    SectionHeader(title: section.title, count: items.count, tint: section.isUrgent ? Theme.late : Theme.ink2, isFolded: fold(section))
                                    if !folded.contains(section) || items.contains(where: { $0.id == model.findReminder }) { ForEach(items) { ReminderRow(reminder: $0, model: model).id($0.id) } }
                                }
                            }
                        }
                        .padding(.bottom, 56)
                    }
                    .onChange(of: model.findReminder, initial: true) {
                        guard let id = model.findReminder else { return }
                        if let reminder = shown.first(where: { $0.id == id }) {
                            folded = folded.filter { !$0.contains(reminder, now: model.now, calendar: model.calendar) }
                        }
                        scroll.scrollTo(id, anchor: .center)
                        model.findReminder = nil
                    }
                    // Opened at the lower edge, most of its form would be out of sight.
                    .onChange(of: model.openReminder) {
                        guard let id = model.openReminder else { return }
                        Task { scroll.scrollTo(id) }
                    }
                }
            }
        }
    }

    private func fold(_ section: ReminderGroup) -> Binding<Bool> {
        Binding { folded.contains(section) } set: { if $0 { folded.insert(section) } else { folded.remove(section) } }
    }
}

/// Said once, where it matters, with the way to fix it.
struct NotificationsOff: View {
    let model: AppModel
    var body: some View {
        Banner(text: "macOS notifications are off for Verso. Alerts show next to the icon instead, and only while Verso is running.", button: "Turn on") { SystemSettings.open(.notifications) }
    }
}

struct ReminderRow: View {
    let reminder: Reminder
    let model: AppModel
    @State private var isHovering = false
    @State private var isEditingLabels = false
    private var isOpen: Bool { model.openReminder == reminder.id }

    @discardableResult
    private func change(_ edit: (inout Reminder) -> Void) -> Bool {
        model.change(reminder, edit)
    }

    var body: some View {
        let isLate = reminder.isLate(at: model.now, calendar: model.calendar)
        let snoozes = Snooze.choices(for: reminder, now: model.now, calendar: model.calendar)
        HStack(alignment: .top, spacing: 8) {
            TickButton(name: "Done") { if isOpen { model.openReminder = nil }; model.finish(reminder) }
            VStack(alignment: .leading, spacing: 5) {
                if isOpen { editor } else {
                    Text(reminder.title.rowPreview).font(Theme.body).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                    if !reminder.notes.isEmpty { Text(reminder.notes.rowPreview.withoutMarks).font(.system(size: 12.5)).foregroundStyle(Theme.ink2).lineLimit(2) }
                }
                FlowLayout(spacing: 6) {
                    if !isOpen, let label = dueLabel { Text(label).foregroundStyle(isLate ? Theme.late : Theme.ink2) }
                    if !isOpen, reminder.repeats != .never { HStack(spacing: 3) { Image(systemName: "repeat"); Text(reminder.repeats.label) }.foregroundStyle(Theme.ink3) }
                    if model.prefs.isOn(.tasks), let issue = reminder.issueID.flatMap(model.store.issue) {
                        Button(issue.key) { model.openProject(issue.projectID); model.show(.tasks); model.openIssue = issue.id }.buttonStyle(.plain).font(Theme.code).foregroundStyle(model.accent.color)
                    }
                    if !isOpen { ForEach(reminder.labels, id: \.self) { LabelChip(label: $0) } }
                }
                .font(Theme.small)
            }
            .padding(.top, 4)
        }
        .padding(.leading, 13).padding(.trailing, Theme.gutter).padding(.vertical, 6)
        .background(isOpen ? Theme.raised : isHovering ? Theme.hover.opacity(0.6) : .clear)
        .contentShape(.rect)
        .onTapGesture { if !isOpen { model.flush(); model.openReminder = reminder.id } }
        .overlay(alignment: .topTrailing) {
            RowButtons(when: isHovering, available: !isOpen) {
                if !snoozes.isEmpty {
                    Menu { ForEach(snoozes, id: \.self) { choice in Button(choice.title) { model.snooze(reminder, choice) } } } label: {
                        Image(systemName: "moon.zzz").frame(width: 26, height: 26).contentShape(.rect)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Theme.ink2).fixedSize().help("Snooze").accessibilityLabel("Snooze")
                }
                IconButton(symbol: "number", name: "Labels") { isEditingLabels = true }
                IconButton(symbol: "trash", name: "Delete reminder") { if RowClick.accepts() { model.delete(.reminder(reminder.id), name: "Reminder") } }
            }
            .padding(.trailing, 12).padding(.top, 3)
        }
        .onHover { isHovering = $0 }
        .rowMenu("More for this reminder", available: !isOpen) {
            Button("Edit") { model.flush(); model.openReminder = reminder.id }
            Button("Done") { model.finish(reminder) }
            Button("Labels…") { isEditingLabels = true }
            if !snoozes.isEmpty {
                Menu("Snooze") { ForEach(snoozes, id: \.self) { choice in Button(choice.title) { model.snooze(reminder, choice) } } }
            }
            Button("Copy text") { model.copy(reminder.title) }
            Divider()
            Button("Delete", role: .destructive) { model.delete(.reminder(reminder.id), name: "Reminder") }
        }
        .popover(isPresented: $isEditingLabels, arrowEdge: .bottom) {
            LabelEditor(labels: reminder.labels, known: model.store.allLabels) { labels in change { $0.labels = labels } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Edit") { model.openReminder = reminder.id }
    }

    private var dueLabel: String? {
        // Put off by hand, or because its day had already begun when it was written down.
        if let next = reminder.snoozedUntil, next > model.now { return "Rings: " + Due(next, hasTime: true, calendar: model.calendar).label(now: model.now, calendar: model.calendar) }
        return reminder.due?.label(now: model.now, calendar: model.calendar)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            ReminderFields(reminder: reminder, model: model)
            HStack {
                Button("Close") { model.flush(); model.openReminder = nil }.buttonStyle(QuietButtonStyle())
                Spacer()
                Button("Delete") { if RowClick.accepts() { model.delete(.reminder(reminder.id), name: "Reminder"); model.openReminder = nil } }.buttonStyle(QuietButtonStyle(tint: Theme.late))
            }
        }
        .padding(.bottom, 4)
    }
}

extension AppModel {
    /// Changes one field of the reminder as it is now, so two quick edits never undo each other.
    @discardableResult
    func change(_ reminder: Reminder, _ edit: (inout Reminder) -> Void) -> Bool {
        guard var current = store.reminders.first(where: { $0.id == reminder.id }) else { return true }
        edit(&current)
        defer { now = .now }
        return store.updateReminder(current)
    }
}

/// Everything about a reminder that can be changed, in its row and in the small window.
struct ReminderFields: View {
    let reminder: Reminder
    let model: AppModel
    var start: CardStart?
    @discardableResult private func change(_ edit: (inout Reminder) -> Void) -> Bool { model.change(reminder, edit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AutosavingText(key: "reminder-title-\(reminder.id)", prompt: "What to remember", value: reminder.title, model: model, font: Theme.strong, isFirst: start == .title) { title in change { $0.title = title } }
            AutosavingText(key: "reminder-notes-\(reminder.id)", prompt: "Notes", value: reminder.notes, model: model, allowsEmpty: true, font: .system(size: 12.5), lines: 2...12, isFirst: start == .details) { notes in change { $0.notes = notes } }
            FlowLayout(spacing: 6) {
                DueButton(due: reminder.due, model: model) { due in change { $0.due = due }; if due != nil { model.actions.askToNotify() } }
                if let due = reminder.due { RepeatMenu(due: due, repeats: reminder.repeats) { repeats in change { $0.repeats = repeats } } }
                LabelButton(labels: reminder.labels, known: model.store.allLabels) { labels in change { $0.labels = labels } }
                ForEach(reminder.labels, id: \.self) { LabelChip(label: $0).frame(height: 28) }
            }
        }
    }
}
