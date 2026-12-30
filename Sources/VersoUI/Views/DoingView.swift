import SwiftUI
import VersoCore

/// "Move ‹which task?› to ‹where?›" from any app: shortcut, a few letters, Return.
struct DoingView: View {
    @Bindable var model: AppModel
    let isOpen: () -> Bool
    let close: () -> Void
    let resized: () -> Void
    @FocusState private var isFocused: Bool
    @State private var asked = 0

    var body: some View {
        let doing = model.doing, found = model.doingChoices
        VStack(alignment: .leading, spacing: 9) {
            SaveProblem(store: model.store)
            FlowLayout(spacing: 6) {
                if let verb = doing.verb { part(verb.title, "the action") }
                if let kind = doing.kind { part(kind.title, "what to add") }
                if let target = doing.target { part(name(of: target), "the item", widest: doing.verb == .snooze ? 150 : 190) }
                if doing.verb?.hasGoal == true, doing.target != nil { Text(doing.verb == .move ? "to" : "until").foregroundStyle(Theme.ink2).frame(height: 28) }
                field(doing)
                if doing.verb?.hasGoal == true, doing.target == nil {
                    Text(doing.verb == .move ? "to" : "until").foregroundStyle(Theme.ink3).frame(height: 28)
                    Text(doing.verb == .move ? "where?" : "when?").foregroundStyle(Theme.ink3).padding(.horizontal, 10).frame(height: 28)
                        .overlay(Outline(shape: RoundedRectangle(cornerRadius: 8), color: Theme.line, width: 1)).accessibilityHidden(true)
                }
            }
            if let remark = model.doingRemark { Text(remark).font(Theme.small).foregroundStyle(Theme.warn) }
            VStack(alignment: .leading, spacing: 1) {
                if found.isEmpty {
                    Text(model.doingHint).font(Theme.small).foregroundStyle(Theme.ink2).frame(height: 28)
                } else {
                    ForEach(found) { suggestion in
                        let isChosen = suggestion.effect == model.doingChoice
                        Button { choose(suggestion) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: symbol(suggestion.effect)).font(.system(size: 12)).foregroundStyle(isDeletion(suggestion.effect) ? Theme.late : isChosen ? model.accent.color : Theme.ink2).frame(width: 18)
                                Text(suggestion.title).lineLimit(1).foregroundStyle(isDeletion(suggestion.effect) ? Theme.late : Theme.ink)
                                Spacer(minLength: 8)
                                Text(WatchJudge.clip(suggestion.detail, to: 40)).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1).fixedSize()
                            }
                            .padding(.horizontal, 9).frame(height: 30)
                            .background(isChosen ? model.accent.color.opacity(0.16) : .clear, in: .rect(cornerRadius: 8))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel([suggestion.title, suggestion.detail].filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                }
            }
            // Always room for the longest list. A window that shrinks at a letter takes the field away from whoever is typing, and looks closed.
            .frame(height: CGFloat(Doing.most) * 31 - 1, alignment: .top)
            .overlay(alignment: .bottomLeading) { HStack(spacing: 8) { places; Spacer(minLength: 0); details } }
        }
        .padding(12).frame(width: 440)
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent).tint(model.accent.color)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in resized() }
    }

    /// Where a new task goes. Typing "in work" does the same.
    @ViewBuilder private var places: some View {
        if let places = model.doingPlaces {
            HStack(spacing: 8) {
                Text("Task in").font(Theme.small).foregroundStyle(Theme.ink2)
                ScrollViewReader { row in
                    ScrollView(.horizontal) {
                        HStack(spacing: FilterChip.gap) {
                            ForEach(places.all) { project in FilterChip(title: project.name.cut(to: 24), isOn: project.id == places.here) { model.chooseDoingPlace(project.id) }.help(project.name) }
                        }
                    }
                    .scrollIndicators(.never)
                    .onChange(of: places.here, initial: true) { row.scrollTo(places.here) }
                }
            }
            .padding(.leading, 9).frame(height: 28)
        }
    }

    /// Everything that doesn't fit into one line.
    @ViewBuilder private var details: some View {
        if case .act(.add) = model.doingChoice {
            Button("Add with details ⌘⏎") { if model.takeChoice(withDetails: true) { close() } }
                .buttonStyle(QuietButtonStyle()).keyboardShortcut(.return, modifiers: .command).fixedSize().frame(height: 28)
        }
    }

    private func field(_ doing: Doing) -> some View {
        let prompt = switch doing.blank {
        case .start: "Add, edit, done, move, snooze, open, delete"
        case .target: doing.verb == .add ? "what?" : doing.verb == .move ? "which task?" : doing.verb == .snooze ? "which reminder?" : "which one?"
        case .goal: doing.verb == nil ? "what?" : doing.verb == .move ? "where?" : "when?"
        }
        return Field(prompt, text: $model.doing.text)
            .textFieldStyle(.plain).font(.system(size: 14.5)).focused($isFocused).takesFocus($isFocused)
            // There is nothing else to type into. A window that is just closing can take the keyboard along.
            .onChange(of: isFocused) { if !isFocused, isOpen() { Task { if isOpen() { isFocused = true; asked += 1 } } } }
            .keepsText(doing.text, when: isFocused, asked: asked)
            .onSubmit { if model.takeChoice() { close() } }
            .onChange(of: model.doing.text) { model.settleDoing() }
            .padding(.horizontal, 10).frame(width: doing.blank == .start ? 416 : doing.blank == .goal ? 128 : doing.verb != .add ? 210 : doing.kind == nil ? 356 : 268, height: 30)
            .background(Theme.raised, in: .rect(cornerRadius: 8))
            .overlay(Outline(shape: RoundedRectangle(cornerRadius: 8), color: isFocused ? model.accent.color : Theme.line, width: isFocused ? 1.5 : 1))
    }

    private func part(_ title: String, _ what: String, widest: CGFloat = 190) -> some View {
        Text(title).font(Theme.body.weight(.medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: widest).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10).frame(height: 28)
            .background(model.accent.color.opacity(0.16), in: .rect(cornerRadius: 8))
            .accessibilityLabel("\(title), \(what)")
    }

    private func name(of target: Doing.Target) -> String {
        let store = model.store
        let name: String? = switch target {
        case .issue(let id): store.issue(id)?.title
        case .reminder(let id): store.reminders.first { $0.id == id }?.title
        case .idea(let id): store.ideas.first { $0.id == id }.map { String($0.body.prefix { !$0.isNewline }) }
        }
        return WatchJudge.clip(name ?? "Gone", to: 24)
    }

    private func symbol(_ effect: Doing.Effect) -> String {
        func symbol(_ target: Doing.Target) -> String {
            switch target {
            case .issue(let id): model.store.issue(id)?.kind.symbol ?? "square"
            case .reminder: "bell"
            case .idea: "lightbulb"
            }
        }
        func symbol(_ kind: Doing.Kind) -> String { switch kind { case .task: IssueKind.task.symbol; case .reminder: "bell"; case .idea: "lightbulb" } }
        return switch effect {
        case .verb(.add): "plus"
        case .verb(.delete), .act(.delete): "trash"
        case .kind(let kind), .act(.add(let kind, _, _)): symbol(kind)
        case .verb(.done), .act(.finish): "checkmark"
        case .verb(.edit), .act(.edit): "pencil"
        case .verb(.move), .act(.move): "arrow.right"
        case .verb(.snooze), .act(.snooze): "clock"
        case .verb(.open), .act(.open): "arrow.up.forward.app"
        case .target(let target): symbol(target)
        }
    }

    /// Return is quick, so what it takes away looks different from what it ticks off.
    private func isDeletion(_ effect: Doing.Effect) -> Bool { if case .act(.delete) = effect { true } else { false } }

    private func choose(_ suggestion: Doing.Suggestion) { if model.choose(suggestion) { close() } }
}
