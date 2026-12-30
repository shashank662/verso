import VersoCore
import SwiftUI

/// Everything below the tabs.
struct PanelRoot: View {
    @Bindable var model: AppModel
    weak var window: NSWindow?

    private var signIns: [Assistant] {
        guard model.isOpen, model.ask.isAvailable else { return [] }
        if model.showsSettings { return model.ask.showsAssistants ? model.ask.assistants : [] }
        return model.ask.isWatched() ? [model.ask.current] : []
    }

    var body: some View {
        VStack(spacing: 0) {
            SaveProblem(store: model.store)
            FeatureConfirmation(model: model)
            Group {
                if model.showsSettings { SettingsPage(model: model).id(model.featuresRequest) }
                else if model.isSearching { SearchView(model: model) }
                else {
                    switch model.tab {
                    case .ideas: IdeasView(model: model)
                    case .tasks: TasksView(model: model)
                    case .reminders: RemindersView(model: model)
                    case .calendar: CalendarView(model: model)
                    case .watch: WatchView(model: model)
                    case .notebook: NotebookView(model: model)
                    case .done: DoneView(model: model)
                    case .ask: AskView(model: model)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .bottom) { toast.animation(Feel.smooth, value: model.toast) }
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent)
        .tint(model.accent.color)
        .background { shortcuts }
        .onChange(of: model.eventPrivacy.searchable, initial: true) { model.events.checkVisibility(model.eventPrivacy.searchable, model: model) }
        .onChange(of: model.events.edit?.id) { model.events.checkVisibility(model.eventPrivacy.searchable, model: model) }
        .onChange(of: model.store.problem) { if model.store.problem != nil { model.clearNotice() } }
        .onChange(of: model.phone.problem) { if model.showsSettings, model.phone.problem != nil { model.clearNotice() } }
        .onChange(of: signIns, initial: true) { model.ask.checkSignIns(window?.isKeyWindow == true ? signIns : []) }
        // Signing in happens in another window. A pinned panel can stay open all the while.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object as? NSWindow === window { model.ask.checkSignIns(signIns) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if note.object as? NSWindow === window { model.stopRecordingShortcut(); model.ask.checkSignIns([]) }
        }
    }

    @ViewBuilder private var toast: some View {
        if let toast = model.toast {
            HStack(spacing: 12) {
                Text(toast.text).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ground).lineLimit(2)
                if toast.undo != nil {
                    Button("Undo") { model.undo() }.buttonStyle(.plain).font(.system(size: 13, weight: .bold))
                        .foregroundStyle(model.accent.opposite)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 36)
            .background(Theme.ink, in: .capsule)
            .padding(.bottom, model.hasBar ? 68 : 16).padding(.horizontal, 24)
            .transition(Motion.isReduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .onChange(of: model.openIssue) { model.clearNotice() }
            .onChange(of: model.openReminder) { model.clearNotice() }
            .onChange(of: model.editingWatch?.session) { model.clearNotice() }
            .onChange(of: model.pins?.picking) { model.clearNotice() }
            .onChange(of: model.ask.open) { model.clearNotice() }
            .id(toast.id)
            .accessibilityElement(children: .contain)
        }
    }

    /// Keyboard shortcuts that work anywhere in the panel.
    private var shortcuts: some View {
        ZStack {
            ForEach(Array(model.tabs.enumerated()), id: \.element) { i, tab in
                Button("") { model.press(tab) }.keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
            }
            Button("") { if model.showsSettings { model.settingsFocus += 1 } else { model.isSearching = true } }.keyboardShortcut("f", modifiers: .command)
            Button("") { model.isSearching = false; model.showsSettings.toggle() }.keyboardShortcut(",", modifiers: .command)
            Button("") { model.showsSettings = false; model.isSearching = false; model.focusRequest += 1 }.keyboardShortcut("n", modifiers: .command)
            Button("") { model.actions.closePanel() }.keyboardShortcut("w", modifiers: .command)
        }
        .opacity(0).accessibilityHidden(true)
    }
}

/// Text that saves itself shortly after typing stops, when focus leaves, and when the panel closes.
struct AutosavingText: View {
    let key: String
    let prompt: String
    let value: String
    let allowsEmpty: Bool
    let model: AppModel
    var font = Theme.body
    var lines: ClosedRange<Int> = 1...12
    /// Whether the cursor goes here when the window opens.
    var isFirst = false
    /// Returns false when it could not be saved.
    let save: (String) -> Bool
    @State private var text: String
    @State private var timer: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    init(key: String, prompt: String, value: String, model: AppModel, allowsEmpty: Bool = false, font: Font = Theme.body, lines: ClosedRange<Int> = 1...12, isFirst: Bool = false, save: @escaping (String) -> Bool) {
        (self.key, self.prompt, self.value, self.model, self.font, self.lines, self.save) = (key, prompt, value, model, font, lines, save)
        (self.allowsEmpty, self.isFirst) = (allowsEmpty, isFirst)
        // Something typed earlier may still be waiting to be saved.
        _text = State(initialValue: model.unsaved[key]?.text ?? value)
    }

    /// For more than a line. Those can be formatted, and show it as soon as nobody types in them.
    private var isLong: Bool { lines.lowerBound > 1 }

    var body: some View {
        let isShown = isLong && !isFocused && !Keyboard.isLent && !NoteText.isPlain(text)
        ZStack(alignment: .topLeading) {
            // Still there, so that Tab and whoever opens the window find it.
            field.frame(height: isShown ? 1 : nil, alignment: .top).clipped(antialiased: false).opacity(isShown ? 0.01 : 1).accessibilityHidden(isShown)
            if isShown {
                FormattedText(text: text, font: font, copy: model.copy) { box in text = NoteText.tick(box, in: text) }
                    .contentShape(.rect).onTapGesture { isFocused = true }
                    .accessibilityElement(children: .contain).accessibilityAction(named: "Edit") { isFocused = true }
            }
        }
        .overlay(alignment: .bottomTrailing) { if isLong, isFocused { FormatMenu().background(Theme.raised, in: .rect(cornerRadius: 5)).offset(x: 6, y: 8) } }
    }

    private var field: some View {
        Field(prompt, text: $text, axis: .vertical)
            .textFieldStyle(.plain).font(font).lineLimit(lines).focused($isFocused).keepsText(text, when: isFocused)
            // One that starts taller than a line is meant for more than one.
            .takesParagraphs(isLong, formats: true)
            // Otherwise AppKit selects all of it, and the next letter would take its place.
            .onSubmit { isFocused = false }
            .task { if isFirst { for _ in 0..<8 where !isFocused { isFocused = true; try? await Task.sleep(for: .milliseconds(40)); if Task.isCancelled { return } } } }
            .onChange(of: text) {
                timer?.cancel()
                // Typed and taken back again: what is stored is right, and the letter in between must not be saved later.
                guard text != value, allowsEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { model.unsaved[key] = nil; return }
                let latest = text
                model.unsaved[key] = .init(text: latest) { save(latest) }
                timer = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { commit() } }
            }
            .onChange(of: isFocused) {
                // The clipboard window only borrows the cursor.
                guard !isFocused, !Keyboard.isLent else { return }
                if !allowsEmpty, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = value }
                commit()
            }
            // Changed somewhere else, such as in the small window. A closed window keeps its cursor, and would write the old words back.
            .onChange(of: value) { old, new in if !isFocused && !Keyboard.isLent || Self.isSame(text, old) { text = new } }
            .onDisappear(perform: commit)
    }

    /// Spaces around it are typed, but never saved.
    static func isSame(_ typed: String, _ saved: String) -> Bool { typed.trimmingCharacters(in: .whitespacesAndNewlines) == saved.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func commit() {
        timer?.cancel()
        model.commit(key)
    }
}
