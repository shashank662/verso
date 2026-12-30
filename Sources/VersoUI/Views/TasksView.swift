import VersoCore
import SwiftUI

struct TasksView: View {
    @Bindable var model: AppModel
    @State private var isAddingProject = false
    @State private var isEditingBoard = false

    static func prompts(people: Bool) -> [String] {
        let example = people ? "@anna !high" : "!high #auth"
        return ["Add a task. Try “Fix login \(example) by friday”", "Add a task. Try “Fix login \(example)”", "Add a task. Try “Fix \(example)”", "Add a task"]
    }

    var body: some View {
        let store = model.store, prompts = Self.prompts(people: model.hasPeople)
        if let project = model.project {
            let all = store.issues.filter { $0.projectID == project.id }
            let detail = model.openIssue.flatMap(store.issue)
            let open = all.filter { $0.completedAt == nil }
            let shown = all.filter { model.issueFilter.allows($0, labels: $0.labels, person: $0.person, now: model.now, calendar: model.calendar) }
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 10) {
                        projectMenu(project)
                        VStack(alignment: .leading, spacing: 6) {
                            Composer(prompt: prompts[0], shorter: Array(prompts.dropFirst()), text: $model.issueDraft, focusRequest: model.focusRequest) {
                                if store.accepts(model.issueDraft, as: "task"), model.addIssue(model.parser.issue(model.issueDraft)) != nil { model.sent($model.issueDraft) }
                            } trailing: { EmptyView() }
                            if !model.issueDraft.isEmpty, Store.fits(model.issueDraft) { ParsedPreview(parsed: model.parser.issue(model.issueDraft), isTask: true, model: model) }
                        }
                    }
                    .padding(.horizontal, Theme.gutter).padding(.bottom, 12)
                    // In a small window the board gives way, and not what is being typed.
                    .layoutPriority(1)
                    FilterBar(filter: $model.issueFilter, groups: Filter<IssueGroup>.groups(in: open, now: model.now, calendar: model.calendar, keeping: model.issueFilter.group),
                              labels: Filter<IssueGroup>.labels(in: open.map(\.labels)), people: model.hasPeople ? model.issueFilter.people(in: open.map(\.person)) : [], total: open.count)
                    board(project, shown)
                }
                // Takes the keyboard away from the board while a task is open, so typing can't land behind it.
                .disabled(detail != nil)
                if let issue = detail {
                    Color.black.opacity(0.18).contentShape(.rect).onTapGesture { model.flush(); model.openIssue = nil }.accessibilityHidden(true)
                    IssueDetail(issue: issue, model: model).id(issue.id)
                        .frame(width: 400).background(Theme.ground).overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(Feel.smooth, value: model.openIssue)
            .popover(isPresented: $isEditingBoard, arrowEdge: .bottom) { BoardEditor(project: project, model: model).id(project.id) }
        }
    }

    private func projectMenu(_ project: Project) -> some View {
        Menu {
            ForEach(model.store.projects) { other in
                Button { model.flush(); model.openProject(other.id); model.openIssue = nil } label: {
                    if other.id == project.id { Image(systemName: "checkmark") }
                    Text("\(other.name) (\(model.store.openCount(inProject: other.id)))")
                }
            }
            Divider()
            Button("New project…") { isAddingProject = true }
            Button("Edit columns and name…") { isEditingBoard = true }
        } label: {
            HStack(spacing: 6) {
                Text(project.key).font(Theme.code).foregroundStyle(model.accent.ink).padding(.horizontal, 6).frame(height: 20).background(model.accent.color, in: .rect(cornerRadius: 5))
                Text(project.name).font(Theme.strong).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 10).frame(height: 40).background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
            .contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Project: \(project.name)")
        .popover(isPresented: $isAddingProject, arrowEdge: .bottom) { NewProject(model: model) { isAddingProject = false } }
    }

    private func board(_ project: Project, _ shown: [Issue]) -> some View {
        let columns = model.store.columns(of: project.id)
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(columns) { column in
                    let cards = shown.filter { $0.columnID == column.id }
                    BoardColumnView(column: column, cards: cards, isFiltered: model.issueFilter.isActive, model: model)
                }
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 16)
            // Columns share the width evenly, and scroll sideways once they would get too narrow.
            .containerRelativeFrame(.horizontal) { width, _ in max(width, CGFloat(columns.count) * 200 + 36) }
        }
        .scrollIndicators(.automatic)
    }
}

struct BoardColumnView: View {
    let column: BoardColumn
    let cards: [Issue]
    let isFiltered: Bool
    let model: AppModel
    @State private var isTargeted = false
    @State private var isAdding = false
    @State private var isSettled = false
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(column.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2).lineLimit(1)
                Text(cards.count, format: .number).font(Theme.small).foregroundStyle(Theme.ink3).monospacedDigit()
                Spacer(minLength: 0)
                if column.isDone, model.prefs.isOn(.done) { Button("See all") { model.show(.done) }.buttonStyle(.plain).font(Theme.small).foregroundStyle(model.accent.color).help("Everything ever finished") }
                else { IconButton(symbol: "plus", name: "Add a task to \(column.name)", size: 22) { isSettled = false; isAdding = true } }
            }
            .padding(.leading, 12).padding(.trailing, 8).frame(height: 36)
            ScrollView {
                LazyVStack(spacing: 8) {
                    if isAdding {
                        Field("New task", text: $text).textFieldStyle(.plain).font(Theme.body).focused($isFocused)
                            .padding(10).background(Theme.raised, in: .rect(cornerRadius: Theme.corner))
                            .overlay(Outline(shape: RoundedRectangle(cornerRadius: Theme.corner), color: model.accent.color, width: 1.5))
                            .onSubmit { add(); isFocused = true }
                            .onExitCommand { text = ""; isAdding = false; isFocused = false }
                            .onChange(of: isFocused) { if !isFocused, isSettled { add(); isAdding = !text.isEmpty } }
                            .onChange(of: text) { remember() }
                            .takesFocus($isFocused) { isSettled = true }
                    }
                    ForEach(cards) { issue in IssueCard(issue: issue, model: model) }
                    if cards.isEmpty, !isAdding {
                        Text(isFiltered ? "No matches" : column.isDone ? "Finished tasks stay here for a week, and in Done forever." : "Drop a task here")
                            .font(Theme.small).foregroundStyle(Theme.ink3).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 18).padding(.horizontal, 10)
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 40)
            }
            // Dropping below the last card, or on empty space, puts it at the end.
            .dropDestination(for: String.self) { items, _ in drop(items, before: nil) } isTargeted: { isTargeted = $0 }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(isTargeted ? model.accent.color.opacity(0.10) : Theme.hover.opacity(0.45), in: .rect(cornerRadius: 12))
    }

    /// Also added when the panel closes in the middle of typing.
    private func remember() {
        let key = "card-\(column.id)"
        if text.isEmpty { model.unsaved[key] = nil } else { model.unsaved[key] = .init(text: text) { add() } }
    }

    /// Returns false when it could not be saved. The words are kept then.
    @discardableResult
    private func add() -> Bool {
        guard model.store.accepts(text, as: "task") else { return false }
        if !text.trimmingCharacters(in: .whitespaces).isEmpty, model.addIssue(model.parser.issue(text), column: column.id) == nil { return false }
        text = ""
        return true
    }

    private func drop(_ items: [String], before: Int?) -> Bool { IssueCard.drop(items, column: column.id, before: before, model: model) }
}

struct IssueCard: View {
    let issue: Issue
    let model: AppModel
    @State private var isHovering = false
    @State private var isTargeted = false

    /// Marks what is dragged as a card, so that text from another app is not taken for one.
    private static let mark = "verso-task:"
    static func payload(_ issue: Issue) -> String { mark + String(issue.id) }

    static func drop(_ items: [String], column: Int, before: Int?, model: AppModel) -> Bool {
        // Text dragged in from another app is not a task.
        guard let item = items.first, item.hasPrefix(mark), let id = Int(item.dropFirst(mark.count)), model.store.issue(id) != nil else { return false }
        model.move(id, to: column, before: before)
        return true
    }

    var body: some View {
        let isDone = issue.completedAt != nil
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                TickButton(name: isDone ? "Finished" : "Mark \(issue.key) as done", isDone: isDone) { if !isDone { model.finish(issue) } }
                VStack(alignment: .leading, spacing: 7) {
                    Text(issue.title.rowPreview).font(Theme.body).foregroundStyle(isDone ? Theme.ink2 : Theme.ink).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    if !issue.labels.isEmpty { FlowLayout(spacing: 4) { ForEach(issue.labels, id: \.self) { LabelChip(label: $0) } } }
                    FlowLayout(spacing: 7) {
                        Text(issue.key).font(Theme.code).foregroundStyle(Theme.ink3)
                        if issue.kind != .task { Image(systemName: issue.kind.symbol).foregroundStyle(issue.kind.tint).help(issue.kind.label) }
                        if issue.priority != .medium { Image(systemName: issue.priority.symbol).foregroundStyle(issue.priority.tint).help("\(issue.priority.label) priority") }
                        if issue.stepsTotal > 0 { Text("\(issue.stepsDone)/\(issue.stepsTotal)").monospacedDigit().foregroundStyle(Theme.ink2).help("Checklist") }
                        if let due = issue.due, !isDone {
                            Text(due.label(now: model.now, calendar: model.calendar)).foregroundStyle(due.isLate(at: model.now, calendar: model.calendar) ? Theme.late : Theme.ink2).lineLimit(1)
                        }
                    }
                    .font(Theme.small)
                }
            }
            // Under the tick there is always room, so a card is neither taller nor narrower for it.
            .overlay(alignment: .bottomLeading) { if model.hasPeople, !issue.person.isEmpty { PersonChip(name: issue.person).padding(.leading, 4).offset(y: 2) } }
            .padding(.leading, 6).padding(.trailing, 10).padding(.vertical, 8)
        }
        .background(isHovering ? Theme.hover : Theme.raised, in: .rect(cornerRadius: Theme.corner))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
        .overlay(alignment: .top) { if isTargeted { Capsule().fill(model.accent.color).frame(height: 3).offset(y: -5.5) } }
        .contentShape(.rect(cornerRadius: Theme.corner))
        .onTapGesture { model.openIssue = issue.id }
        .onHover { isHovering = $0 }
        .draggable(Self.payload(issue)) {
            Text(issue.title.rowPreview).font(Theme.body).lineLimit(2).padding(10).frame(width: 200, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: Theme.corner)).foregroundStyle(Theme.ink)
        }
        .dropDestination(for: String.self) { items, _ in Self.drop(items, column: issue.columnID, before: issue.id, model: model) } isTargeted: { isTargeted = $0 }
        .rowMenu("More for \(issue.key)") {
            Button("Open") { model.openIssue = issue.id }
            if !isDone { Button("Mark as done") { model.finish(issue) } }
            Menu("Move to") {
                ForEach(model.store.columns(of: issue.projectID).filter { $0.id != issue.columnID }) { column in
                    Button(column.name) { _ = Self.drop([Self.payload(issue)], column: column.id, before: nil, model: model) }
                }
            }
            Button("Copy \(issue.key)") { model.copy(issue.key) }
            if model.ask.isAvailable { Button("Ask an assistant about it") { model.askAbout(issue.details.isEmpty ? issue.title : issue.title + "\n\n" + issue.details) } }
            Divider()
            Button("Delete", role: .destructive) { model.delete(.issue(issue.id), name: issue.key) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(issue.key), \(issue.title.rowPreview)")
        .accessibilityAction(named: "Open") { model.openIssue = issue.id }
    }
}

extension IssueKind {
    var symbol: String { switch self { case .task: "checkmark.square"; case .bug: "ladybug"; case .story: "book" } }
    @MainActor var tint: Color { switch self { case .task: Theme.ink2; case .bug: Theme.late; case .story: Theme.good } }
}

extension Priority {
    var symbol: String { switch self { case .low: "arrow.down"; case .medium: "equal"; case .high: "arrow.up"; case .urgent: "exclamationmark.2" } }
    @MainActor var tint: Color { switch self { case .low: Theme.ink3; case .medium: Theme.ink2; case .high: Theme.warn; case .urgent: Theme.late } }
}

struct NewProject: View {
    let model: AppModel
    let close: () -> Void
    @State private var name = ""
    @State private var key = ""
    private var isTaken: Bool { model.store.hasProject(key: finalKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New project").font(Theme.strong)
            field("Name", $name)
            HStack {
                field(name.isEmpty ? "Key" : Store.suggestedKey(for: name), $key).frame(width: 90)
                Text("Tasks will be numbered \(finalKey.isEmpty ? "KEY" : finalKey)-1, \(finalKey.isEmpty ? "KEY" : finalKey)-2…").font(Theme.small).foregroundStyle(Theme.ink2)
            }
            if isTaken { Text("Another project already uses \(finalKey).").font(Theme.small).foregroundStyle(Theme.late) }
            HStack { Spacer(); Button("Create", action: create).buttonStyle(PrimaryButtonStyle()).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || finalKey.isEmpty) }
        }
        .padding(16).frame(width: 300)
    }

    private var finalKey: String { key.isEmpty ? Store.suggestedKey(for: name) : Store.cleanKey(key) }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        Field(prompt, text: text).textFieldStyle(.plain).font(Theme.body).padding(.horizontal, 10).frame(height: 30).background(Theme.hover, in: .rect(cornerRadius: 7)).onSubmit(create)
    }

    private func create() {
        guard let id = model.store.addProject(name: name, key: finalKey) else { return }
        model.openProject(id)
        close()
    }
}

/// Renames, reorders, adds and removes columns.
struct BoardEditor: View {
    let project: Project
    let model: AppModel
    @State private var newColumn = ""
    @State private var isDeleting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let store = model.store, columns = store.columns(of: project.id)
        VStack(alignment: .leading, spacing: 8) {
            Text("Project").font(Theme.smallStrong).foregroundStyle(Theme.ink2)
            box { AutosavingText(key: "project-\(project.id)", prompt: "Name", value: project.name, model: model, lines: 1...1) { store.renameProject(project.id, name: $0) } }
            Text("Columns").font(Theme.smallStrong).foregroundStyle(Theme.ink2).padding(.top, 6)
            ScrollViewReader { list in
                // More than eight would be too tall for a small display. Half a row says that there is more.
                ScrollView {
                    VStack(spacing: 8) { ForEach(columns) { row($0, of: columns).id($0.id) } }
                }
                .frame(height: columns.count > 8 ? 7.5 * 38 : CGFloat(columns.count) * 38 - 8).scrollBounceBehavior(.basedOnSize)
                box {
                    Field("Add a column", text: $newColumn).textFieldStyle(.plain).onSubmit {
                        let before = Set(columns.map(\.id))
                        guard store.addColumn(to: project.id, name: newColumn) else { return }
                        newColumn = ""
                        // Once it is in the list.
                        Task { if let new = store.columns(of: project.id).first(where: { !before.contains($0.id) }) { list.scrollTo(new.id) } }
                    }
                }
            }
            if store.projects.count > 1 {
                Divider().padding(.vertical, 4)
                if isDeleting {
                    let count = store.openCount(inProject: project.id)
                    Text("Deletes \(count) open \(count == 1 ? "task" : "tasks") for good. Finished ones stay in Done.").font(Theme.small).foregroundStyle(Theme.late).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Delete \(project.name)") {
                            guard RowClick.accepts(), model.project?.id == project.id else { return }
                            store.deleteProject(project.id)
                            if !store.projects.contains(where: { $0.id == project.id }) { dismiss() }
                        }.buttonStyle(QuietButtonStyle(tint: Theme.late)).lineLimit(1).truncationMode(.middle).help("Delete \(project.name)")
                        Button("Keep it") { isDeleting = false }.buttonStyle(QuietButtonStyle()).fixedSize()
                    }
                } else { Button("Delete project…") { if RowClick.accepts() { isDeleting = true } }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.late) }
            }
        }
        .padding(16).frame(width: 320)
    }

    private func row(_ column: BoardColumn, of columns: [BoardColumn]) -> some View {
        let store = model.store
        return HStack(spacing: 2) {
            box { AutosavingText(key: "column-\(column.id)", prompt: "Name", value: column.name, model: model, lines: 1...1) { store.renameColumn(column.id, name: $0) } }
            IconButton(symbol: "arrow.up", name: "Move left", size: 22) { if RowClick.accepts() { store.moveColumn(column.id, by: -1) } }.disabled(column.id == columns.first?.id)
            IconButton(symbol: "arrow.down", name: "Move right", size: 22) { if RowClick.accepts() { store.moveColumn(column.id, by: 1) } }.disabled(column.id == columns.last?.id)
            IconButton(symbol: "minus.circle", name: column.isDone ? "The finished column can’t be removed" : "Remove. Its tasks move to the first column.", size: 22) { if RowClick.accepts() { store.deleteColumn(column.id) } }
                .disabled(column.isDone || columns.count { !$0.isDone } < 2)
        }
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        content().font(Theme.body).padding(.horizontal, 10).frame(height: 30).background(Theme.hover, in: .rect(cornerRadius: 7))
    }
}
