import SwiftUI
import VersoCore

struct NotebookSettings: View {
    let desk: NotebookDesk
    private func option<T>(_ key: WritableKeyPath<NotebookDesk.Options, T>) -> Binding<T> {
        Binding { desk.options[keyPath: key] } set: { value in
            desk.change { $0[keyPath: key] = value }
        }
    }

    var body: some View {
        SettingRow(title: "Keep what I copy", note: "Passwords marked as private and well-known kinds of keys are skipped.") {
            Toggle("Keep what I copy", isOn: option(\.enabled)).labelsHidden().toggleStyle(SwitchStyle())
        }
        .task { await desk.maccy.find(in: desk.library) }
        if !desk.maccy.folders.isEmpty {
            SettingRow(title: "Copies from Maccy", note: desk.maccy.message) {
                Button("Bring over…") { desk.maccy.start(desk) }
                    .buttonStyle(QuietButtonStyle()).fixedSize().disabled(desk.maccy.task != nil || desk.store.isReadOnly)
            }
        }
        SettingRow(title: "Open the clipboard") {
            Picker("Clipboard position", selection: Binding(get: { desk.options.position ?? .pointer }, set: { value in
                desk.change { $0.position = value }
            })) {
                ForEach(ClipPosition.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().fixedSize()
        }
        SettingRow(title: "Paste right away", note: "Turn off to copy with Return.") {
            Toggle("Paste right away", isOn: Binding(get: { desk.options.pasteRightAway }, set: { value in
                desk.change { $0.copyOnly = !value }
            })).labelsHidden().toggleStyle(SwitchStyle())
        }
        if desk.options.pasteRightAway {
            SettingRow(title: "Act out each paste", note: "A second of your character’s own style. Not while animations are paused.") {
                Toggle("Act out each paste", isOn: Binding(get: { desk.options.actsOutPastes }, set: { value in
                    desk.change { $0.quietPaste = !value }
                })).labelsHidden().toggleStyle(SwitchStyle())
            }
        }
        SettingRow(title: "Copies from my iPhone") {
            Toggle("Copies from my iPhone", isOn: Binding(get: { desk.options.remote == true }, set: { value in
                desk.change { $0.remote = value }
            })).labelsHidden().toggleStyle(SwitchStyle())
        }
        CopyPatterns(desk: desk)
        SettingRow(title: "Keep unpinned copies for") {
            Picker("Keep unpinned copies for", selection: option(\.days)) {
                ForEach(NotebookDesk.Options.days, id: \.self) { days in
                    Text(days == 0 ? "Forever" : days == 1 ? "1 day" : "\(days) days").tag(days)
                }
            }.labelsHidden().fixedSize().disabled(desk.maccy.task != nil)
        }
        SettingRow(title: "Keep at most", note: "Up to 500 MB of pictures altogether.") {
            Picker("Keep at most", selection: option(\.count)) {
                ForEach(NotebookDesk.Options.counts, id: \.self) { count in Text("\(count.formatted()) copies").tag(count) }
            }.labelsHidden().fixedSize().disabled(desk.maccy.task != nil)
        }
        SettingRow(title: "Read words in pictures") {
            Toggle("Read words in pictures", isOn: option(\.readsPictures)).labelsHidden().toggleStyle(SwitchStyle())
        }
        SettingRow(title: "Never from these apps") {
            Button("Choose…") { desk.choose() }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Choose an app to skip")
        }
        FlowLayout(spacing: 6) {
            ForEach(desk.options.excluded.keys.sorted(), id: \.self) { id in
                let name = desk.options.excluded[id] ?? id
                Button { desk.change { $0.excluded[id] = nil } } label: {
                    LabelChip(label: name, sign: "", removable: true)
                }.buttonStyle(.plain).accessibilityLabel("Remove \(name) from excluded apps")
            }
        }
        ClearCopies(desk: desk)
    }
}

struct ClearCopies: View {
    let desk: NotebookDesk
    var body: some View {
        HStack(spacing: 8) {
            if desk.clearing {
                Text("Clear unpinned copies? Pins and books stay.").font(Theme.small).fixedSize(horizontal: false, vertical: true)
                Button("Cancel") { desk.clearing = false }.buttonStyle(QuietButtonStyle())
                Button("Clear") {
                    desk.clearing = false
                    Task { await desk.clear() }
                }.buttonStyle(QuietButtonStyle(tint: Theme.late))
            } else {
                Button("Clear unpinned copies…") { desk.clearing = true }
                    .buttonStyle(QuietButtonStyle(tint: Theme.late)).disabled(desk.clips == nil)
            }
        }
        .onDisappear { desk.clearing = false }
    }
}

private struct CopyPatterns: View {
    let desk: NotebookDesk
    @State private var draft = ""
    private var patterns: [String] { desk.options.patterns ?? [] }
    private var valid: Bool { Copied.validPattern(draft) && !patterns.contains(draft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Never keep text that matches").font(Theme.body)
            if desk.watch.patternTimedOut {
                Text("A pattern took too long. A copy was skipped. Try a simpler expression.")
                    .font(Theme.small).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            if patterns.count < Copied.patternLimit {
                HStack {
                    Field("Regular expression", text: $draft).onSubmit(add)
                    Button("Add", action: add).buttonStyle(QuietButtonStyle()).disabled(!valid)
                }
                if !draft.isEmpty && !valid {
                    Text(patterns.contains(draft) ? "Already on the list." : "Use a valid expression of up to 256 bytes.")
                        .font(Theme.small).foregroundStyle(Theme.warn)
                }
            }
            ForEach(patterns, id: \.self) { pattern in
                HStack {
                    Text(pattern).font(Theme.code).lineLimit(1).help(pattern)
                    Spacer()
                    IconButton(symbol: "xmark", name: "Remove expression", size: 22) {
                        desk.change { $0.patterns = patterns.filter { $0 != pattern } }
                    }
                }
            }
        }
    }

    private func add() {
        guard valid, patterns.count < Copied.patternLimit else { return }
        desk.change { $0.patterns = patterns + [draft] }
        if patterns.contains(draft) { draft = "" }
    }
}
