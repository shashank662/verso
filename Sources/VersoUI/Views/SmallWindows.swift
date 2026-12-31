import VersoCore
import SwiftUI

/// Shown next to the icon while recording with the panel closed.
struct RecorderPill: View {
    let model: AppModel
    var body: some View {
        RecorderRow(model: model).frame(width: 340).foregroundStyle(Theme.ink).font(Theme.body)
            .environment(\.accent, model.accent).tint(model.accent.color)
    }
}

/// While a window is open it can cover the bubble that would otherwise explain the failure.
struct SaveProblem: View {
    let store: Store
    var body: some View {
        if let problem = store.problem {
            Banner(text: problem, tint: Theme.late, close: { store.problem = nil })
        }
    }
}

/// Write something down from any app: shortcut, type, Return.
struct CaptureView: View {
    @Bindable var model: AppModel
    let close: () -> Void
    let resized: () -> Void

    var body: some View {
        let parser = QuickParse(calendar: model.calendar), kind = model.captureKind
        VStack(alignment: .leading, spacing: 9) {
            SaveProblem(store: model.store)
            HStack(spacing: 6) {
                ForEach(model.captureKinds, id: \.self) { option in FilterChip(title: option.title, isOn: kind == option) { model.captureKind = option } }
                Spacer()
                if [.idea, .task, .reminder].contains(kind), !model.captureDraft.isEmpty {
                    Button("Details ⌘⏎") { save(withDetails: true) }.buttonStyle(QuietButtonStyle()).help("Adds it and opens everything about it").accessibilityLabel("Add with details").keyboardShortcut(.return, modifiers: .command).fixedSize()
                } else if kind == .ask, model.ask.writer != nil, !model.captureDraft.allSatisfy(\.isWhitespace) {
                    Button("Prompt ⌘⏎", action: makePrompt).buttonStyle(QuietButtonStyle()).help("Turns it into a prompt that says everything by itself").accessibilityLabel("Make a prompt").keyboardShortcut(.return, modifiers: .command).fixedSize()
                } else { Text("⇥ switches").font(Theme.small).foregroundStyle(Theme.ink3).accessibilityHidden(true) }
            }
            // The button is a little taller than the words it takes the place of.
            .frame(height: 28)
            if kind == .event {
                EventComposer(model: model, close: close)
            } else {
                Composer(prompt: kind == .idea ? "What’s on your mind?" : kind == .task ? "What needs doing?" : kind == .reminder ? "Remind me to…" : "Ask \(model.ask.current.title)…", text: $model.captureDraft, focusRequest: model.focusRequest, formats: kind == .idea, submit: { save() }) { EmptyView() }
            }
            if kind == .ask { AssistantChips(model: model) }
            // Its line is there from the start, or the field would move up at the letter that makes it appear.
            if kind != .ask, kind != .event { preview(kind, parser).frame(minHeight: 20, alignment: .topLeading) }
        }
        .padding(12).frame(width: 440)
        .foregroundStyle(Theme.ink)
        .environment(\.accent, model.accent).tint(model.accent.color)
        // As high as it wants to be. In the window as it is, a second line would only be squeezed in, and nothing would change.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in resized() }
    }

    @ViewBuilder private func preview(_ kind: AppModel.CaptureKind, _ parser: QuickParse) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: 0)
            if !model.captureDraft.isEmpty, Store.fits(model.captureDraft) {
                switch kind {
                case .idea: FlowLayout(spacing: 4) { ForEach(parser.idea(model.captureDraft).labels, id: \.self) { LabelChip(label: $0) } }
                case .task: ParsedPreview(parsed: model.parser.issue(model.captureDraft), isTask: true, model: model)
                case .reminder: ParsedPreview(parsed: parser.reminder(model.captureDraft), model: model)
                case .ask, .event: EmptyView()
                }
            }
        }
    }

    /// He says when it is there. The words are kept with it.
    private func makePrompt() {
        guard model.makePrompt(model.captureDraft) else { return }
        model.captureDraft = ""
        close()
    }

    private func save(withDetails: Bool = false) {
        let text = model.captureDraft
        guard model.store.accepts(text, as: model.captureKind == .ask ? "question" : model.captureKind.rawValue),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let parser = QuickParse(calendar: model.calendar)
        if withDetails, let kind = Doing.Kind(rawValue: model.captureKind.rawValue) {
            guard let new = model.add(kind, kind == .task ? model.parser.issue(text) : kind == .reminder ? parser.reminder(text) : parser.idea(text), words: text, to: nil) else { return }
            model.captureDraft = ""
            // At once: found again after a crash, it would be added once more.
            model.saveDrafts()
            model.actions.edit(new.target, true)
            return
        }
        let isSaved = switch model.captureKind {
        case .event: false
        case .idea: model.addIdea(text)
        case .task: model.addIssue(model.parser.issue(text)) != nil
        case .reminder: model.addReminder(parser.reminder(text))
        // The answer is said once it is there.
        case .ask: model.ask.begin(text, shows: false)
        }
        // Kept if saving failed, so the words are not lost.
        if isSaved { model.captureDraft = ""; close() }
    }
}
