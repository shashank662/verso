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
        SettingRow(title: "Keep what I copy", note: "On this Mac only. Copies marked private are skipped.") {
            Toggle("Keep what I copy", isOn: option(\.enabled)).labelsHidden().toggleStyle(SwitchStyle())
        }
        SettingRow(title: "Keep unpinned copies for") {
            Picker("Keep unpinned copies for", selection: option(\.days)) {
                ForEach(NotebookDesk.Options.days, id: \.self) { days in
                    Text(days == 0 ? "Forever" : days == 1 ? "1 day" : "\(days) days").tag(days)
                }
            }.labelsHidden().fixedSize()
        }
        SettingRow(title: "Keep at most", note: "Up to 500 MB of pictures altogether.") {
            Picker("Keep at most", selection: option(\.count)) {
                ForEach(NotebookDesk.Options.counts, id: \.self) { count in Text("\(count.formatted()) copies").tag(count) }
            }.labelsHidden().fixedSize()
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
                    HStack(spacing: 4) { LabelChip(label: name, sign: ""); Image(systemName: "xmark").font(Theme.small) }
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
                Button("Clear all") {
                    desk.clearing = false
                    Task { await desk.clear() }
                }.buttonStyle(QuietButtonStyle(tint: Theme.late))
            } else {
                Button("Clear all copies…") { desk.clearing = true }
                    .buttonStyle(QuietButtonStyle(tint: Theme.late)).disabled(desk.clips == nil)
            }
        }
        .onDisappear { desk.clearing = false }
    }
}
