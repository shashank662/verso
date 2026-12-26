import VersoCore
import SwiftUI

/// Everything ever ticked off, newest first. Kept until the user removes it.
struct DoneView: View {
    let model: AppModel
    @State private var kind: HistoryEntry.Kind?
    @State private var labels: Set<String> = []
    @State private var entries: [HistoryEntry] = []
    @State private var hasMore = false
    private let page = 100

    private struct Query: Equatable { var kind: HistoryEntry.Kind?; var labels: Set<String>; var version: Int }

    var body: some View {
        let store = model.store
        let counts = store.historyCounts(), total = counts.values.reduce(0, +)
        VStack(spacing: 0) {
            if total == 0 {
                EmptyNote(title: "Nothing finished yet", text: "Tick off a task, reminder or idea and it moves here. This list is never cleaned up.")
            } else {
                filters(counts, total: total).padding(.bottom, 6)
                if entries.isEmpty { EmptyNote(title: "No matches", text: "Nothing fits these filters together.") }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sections, id: \.title) { section in
                            Section {
                                ForEach(section.entries) { entry in
                                    HistoryRow(entry: entry, model: model).onAppear { if entry.id == entries.last?.id, hasMore { loadMore() } }
                                }
                            } header: {
                                Text(section.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).frame(height: 30)
                            }
                        }
                    }
                    .padding(.bottom, 56)
                }
            }
        }
        .onChange(of: Query(kind: kind, labels: labels, version: store.historyVersion), initial: true) { old, new in
            // Undoing something far down the list should not throw the reader back to the top.
            let keep = old.kind == new.kind && old.labels == new.labels ? max(page, entries.count) : page
            entries = store.history(kind: kind, labels: labels, limit: keep)
            hasMore = entries.count == keep
        }
    }

    private func filters(_ counts: [HistoryEntry.Kind: Int], total: Int) -> some View {
        var choices = [FilterLine.Choice(title: "All", count: total, selected: kind == nil && labels.isEmpty) { kind = nil; labels = [] }]
        for option in HistoryEntry.Kind.allCases {
            let count = counts[option] ?? 0
            if (count > 0 && count < total) || kind == option {
                choices.append(.init(title: option.title, count: count, selected: kind == option) { kind = kind == option ? nil : option })
            }
        }
        return FilterLine(choices: choices + FilterLine.labels(model.store.historyLabels(), selected: $labels))
    }

    private func loadMore() {
        let more = model.store.history(kind: kind, labels: labels, after: entries.last, limit: page)
        entries += more
        hasMore = more.count == page
    }

    private var sections: [(title: String, entries: [HistoryEntry])] {
        var result: [(title: String, entries: [HistoryEntry])] = []
        for entry in entries {
            let title = Calendar.bucket(entry.doneAt, now: model.now, calendar: model.calendar)
            if result.last?.title == title { result[result.count - 1].entries.append(entry) } else { result.append((title, [entry])) }
        }
        return result
    }
}

extension HistoryEntry.Kind {
    var title: String { switch self { case .issue: "Tasks"; case .reminder: "Reminders"; case .idea: "Ideas" } }
    var symbol: String { switch self { case .issue: "checkmark.square"; case .reminder: "bell"; case .idea: "lightbulb" } }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    let model: AppModel
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(model.accent.color)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title.rowPreview).font(Theme.body).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                FlowLayout(spacing: 6) {
                    HStack(spacing: 4) { Image(systemName: entry.kind.symbol); Text(entry.doneAt, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) }.foregroundStyle(Theme.ink3)
                    if !entry.tag.isEmpty { Text(entry.tag).foregroundStyle(Theme.ink2) }
                    ForEach(entry.labels, id: \.self) { LabelChip(label: $0) }
                    if model.hasPeople, !entry.person.isEmpty { LabelChip(label: entry.person, sign: "@") }
                }
                .font(Theme.small)
            }
        }
        .padding(.horizontal, Theme.gutter).padding(.vertical, 7)
        .background(isHovering ? Theme.hover.opacity(0.6) : .clear)
        .contentShape(.rect)
        .onTapGesture { open() }
        .overlay(alignment: .topTrailing) {
            RowButtons(when: isHovering) {
                if entry.kind == .issue, model.prefs.isOn(.tasks) { IconButton(symbol: "arrow.up.forward", name: "Open", action: open) }
                if canPutBack { IconButton(symbol: "arrow.uturn.backward", name: "Put back") { if RowClick.accepts() { putBack() } } }
                IconButton(symbol: "trash", name: "Remove from this list for good") { if RowClick.accepts() { model.store.removeFromHistory(entry.id) } }
            }
            .padding(.trailing, 12).padding(.top, 4)
        }
        .onHover { isHovering = $0 }
        .rowMenu("More for this entry") {
            if entry.kind == .issue, model.prefs.isOn(.tasks) { Button("Open", action: open) }
            if canPutBack { Button("Put back", action: putBack) }
            Button("Copy text") { model.copy(entry.title) }
            Divider()
            Button("Remove for good", role: .destructive) { model.store.removeFromHistory(entry.id) }
        }
    }

    private var canPutBack: Bool {
        switch entry.kind {
        case .issue: model.prefs.isOn(.tasks)
        case .idea: model.prefs.isOn(.ideas)
        case .reminder: model.prefs.isOn(.reminders)
        }
    }

    private func putBack() {
        model.say(model.store.putBack(entry) ? "Put back" : entry.kind == .reminder && !entry.tag.isEmpty ? "One day of a repeating reminder can’t be put back" : "The original no longer exists")
    }

    /// Finished tasks keep their details, however old they are.
    func open() {
        guard model.prefs.isOn(.tasks), entry.kind == .issue, let issue = model.store.issue(entry.itemID) else { return }
        model.openProject(issue.projectID)
        model.show(.tasks)
        model.openIssue = issue.id
    }
}

/// One search over everything.
struct SearchView: View {
    @Bindable var model: AppModel
    @FocusState private var isFocused: Bool
    @State private var notebook = NotebookSearch()
    @State private var eventResults = EventPage()
    @State private var completed: EventBook.Request?

    private var eventQuery: EventBook.Request? {
        let text = model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard model.isOpen, model.isSearching, model.prefs.isOn(.calendar), model.calendars.access == .full,
              !text.isEmpty, text.utf8.count <= 512 else { return nil }
        let cal = model.calendar, today = cal.startOfDay(for: model.now)
        guard let start = cal.date(byAdding: .month, value: -3, to: today), let end = cal.date(byAdding: .year, value: 1, to: today) else { return nil }
        return model.events.request(DateInterval(start: start, end: end), accounts: model.eventPrivacy.searchable, text: text)
    }
    private let limit = 50

    var body: some View {
        let store = model.store
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                Field(model.prefs.disabled.isEmpty ? "Search ideas, tasks, reminders, events and more" : "Search everything", shorter: ["Search everything"], text: $model.searchText).textFieldStyle(.plain).font(.system(size: 14.5)).focused($isFocused)
                if !model.searchText.isEmpty { IconButton(symbol: "xmark.circle.fill", name: "Clear", tint: Theme.ink3, size: 22) { model.searchText = "" } }
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 40)
            .background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(Outline(shape: RoundedRectangle(cornerRadius: 12), color: model.accent.color, width: 1.5))
            .padding(.horizontal, Theme.gutter).padding(.bottom, 12)
            .takesFocus($isFocused)
            .onExitCommand { model.isSearching = false }

            let text = model.searchText.trimmingCharacters(in: .whitespaces)
            let request = model.notebook.request(text)
            let current = notebook.shows(request)
            let pages = current ? notebook.hits : []
            let changes = current ? notebook.corrections : [:]
            let query = eventQuery
            let ready = query != nil && query == completed
            let sameSearch = query != nil && query?.text == completed?.text
            let events = sameSearch ? eventResults.events.filter { query?.accounts.contains($0.account) == true && !model.events.hidden($0) } : []
            if query != nil && !sameSearch { ProgressView().controlSize(.small) }
            let incomplete = sameSearch && query?.accounts == completed?.accounts && eventResults.incomplete
            if incomplete { Text(EventProblem.tooMany.message).font(Theme.small) }
            if let hits = store.search(text, corrections: changes) {
                let ideas = model.prefs.isOn(.ideas) ? store.ideas.filter { hits.ideas.contains($0.id) } : []
                let issues = model.prefs.isOn(.tasks) ? store.issues.filter { hits.issues.contains($0.id) && $0.completedAt == nil } : []
                let reminders = model.prefs.isOn(.reminders) ? store.reminders.filter { hits.reminders.contains($0.id) } : []
                let watches = model.prefs.isOn(.watch) ? store.watches.filter { $0.name.localizedCaseInsensitiveContains(text) || $0.labels.contains { $0.localizedCaseInsensitiveContains(text) } } : []
                let chats = model.ask.isAvailable ? store.chats(containing: text) : []
                let done = model.prefs.isOn(.done) ? store.history(search: text, limit: limit, corrections: changes) : []
                let correctedItems = !ideas.isEmpty || !issues.isEmpty || !reminders.isEmpty || !done.isEmpty
                if pages.isEmpty, notebook.failure == nil, current || request == nil, ideas.isEmpty, issues.isEmpty, reminders.isEmpty, watches.isEmpty, chats.isEmpty, done.isEmpty, events.isEmpty, query == nil || ready {
                    EmptyNote(title: "Nothing found", text: "Nothing in here contains “\(text)”.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if correctedItems { Correction(text: current ? notebook.corrected : nil) }
                            group("Ideas", ideas) { idea in result(idea.body.isEmpty ? "Voice note" : idea.body, idea.kind == .voice ? "mic" : "lightbulb", idea.createdAt.formatted(date: .abbreviated, time: .shortened)) { model.ideaFilter = Filter(); model.findIdea = idea.id; model.show(.ideas) } }
                            group("Tasks", issues) { issue in result(issue.title, issue.kind.symbol, "\(issue.key) · \(store.columns.first { $0.id == issue.columnID }?.name ?? "")\(model.hasPeople && !issue.person.isEmpty ? " · \(issue.person)" : "")") { model.openProject(issue.projectID); model.show(.tasks); model.openIssue = issue.id } }
                            group("Reminders", reminders) { reminder in result(reminder.title, "bell", reminder.due?.label(now: model.now, calendar: model.calendar) ?? "No date") { model.reminderFilter = Filter(); model.show(.reminders); model.openReminder = reminder.id; model.findReminder = reminder.id } }
                            group("Calendar", events, incomplete: incomplete) { event in
                                let fields = event.fields
                                result(fields.title, "calendar", Due(fields.start, hasTime: !fields.allDay, calendar: model.calendar).fixedLabel(now: model.now, calendar: model.calendar)) {
                                    model.events.open(event)
                                    model.show(.calendar)
                                }
                            }
                            group("Watch", watches) { watch in result(watch.name, watch.source.symbol, model.value(of: watch) ?? "") {
                                model.interruptWatch()
                                model.pins?.picking = nil
                                model.notionList = nil
                                model.watchFilter = Filter()
                                model.watchPage = .list
                                model.findWatch = watch.id
                                model.show(.watch)
                            } }
                            group("Asked", chats) { chat in result(chat.title, "bubble.left", chat.assistant.title) { model.ask.show(chat.id); model.show(.ask) } }
                            group("Done", done, total: done.count == limit ? store.historyCount(search: text, corrections: changes) : nil) { entry in HistoryRow(entry: entry, model: model) }
                            // Late notebook hits must not move a row that is already under the pointer.
                            if current, let failure = notebook.failure { Text(failure).font(Theme.small) }
                            if !correctedItems && !pages.isEmpty { Correction(text: notebook.corrected) }
                            group("Notebook", pages, incomplete: pages.count == limit) { hit in
                                NotebookResult(desk: model.notebook, search: notebook, hit: hit).padding(.bottom, 5)
                            }
                        }
                        .padding(.bottom, 40)
                    }
                }
            } else { EmptyNote(title: "Find anything", text: "Start typing. The beginnings of words are enough: “quiz pre” finds “preload the quiz”.") }
        }
        .task(id: model.notebook.request(model.searchText.trimmingCharacters(in: .whitespaces))) {
            await notebook.find(model.notebook.request(model.searchText.trimmingCharacters(in: .whitespaces)), in: model.notebook, searchEverything: true)
        }
        .task(id: eventQuery) {
            guard let query = eventQuery else { completed = nil; eventResults = EventPage(); return }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            let found = await model.events.read(query)
            guard eventQuery == query, model.events.accept(query) else { return }
            eventResults = found
            completed = query
        }
    }

    @ViewBuilder private func group<Item: Identifiable>(_ title: String, _ items: [Item], total: Int? = nil, incomplete: Bool = false, @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        if !items.isEmpty {
            let count = total ?? items.count
            let number = String(count) + (incomplete ? "+" : "")
            Text(count > limit ? "\(title)  First \(limit) of \(number)" : "\(title)  \(number)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2).padding(.horizontal, Theme.gutter).frame(height: 30)
            // Every list counts from 1. In one stack, two rows with the same number would leave one of them empty.
            ForEach(items.prefix(limit).map { (id: "\(title) \($0.id)", item: $0) }, id: \.id) { row($0.item) }
        }
    }

    private func result(_ title: String, _ symbol: String, _ detail: String, open: @escaping () -> Void) -> some View { SearchResult(title: title, symbol: symbol, detail: detail, open: open) }
}

struct SearchResult: View {
    let title: String, symbol: String, detail: String
    let open: () -> Void
    @State private var isHovering = false
    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.ink3).frame(width: 16)
                Text(title.rowPreview).font(Theme.body).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text(detail.rowPreview).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            .padding(.horizontal, Theme.gutter).padding(.vertical, 7).background(isHovering ? Theme.hover.opacity(0.6) : .clear).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
    }
}
