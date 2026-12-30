import VersoCore
import SwiftUI

struct IdeasView: View {
    @Bindable var model: AppModel
    @State private var folded: Set<String> = []

    var body: some View {
        let store = model.store
        let shown = store.ideas.filter { model.ideaFilter.allows($0, labels: $0.labels, now: model.now, calendar: model.calendar) }
        VStack(spacing: 0) {
            if model.voice.state != .idle { RecorderRow(model: model).padding(.horizontal, Theme.gutter).padding(.bottom, 12) } else {
                Composer(prompt: "What’s on your mind?", text: $model.ideaDraft, focusRequest: model.focusRequest, formats: true) {
                    if model.addIdea(model.ideaDraft) { model.sent($model.ideaDraft) }
                } trailing: {
                    IconButton(symbol: "mic.fill", name: "Record a voice note", tint: model.accent.color, size: 28) { model.voice.start(labels: model.ideaFilter.labels.sorted()) }
                }
                .padding(.horizontal, Theme.gutter).padding(.bottom, 12)
            }
            FilterBar(filter: $model.ideaFilter, groups: Filter<IdeaGroup>.groups(in: store.ideas, now: model.now, calendar: model.calendar, keeping: model.ideaFilter.group),
                      labels: Filter<IdeaGroup>.labels(in: store.ideas.map(\.labels)), total: store.ideas.count)
            if store.ideas.isEmpty {
                EmptyNote(title: "Nothing here yet", text: "Type a thought and press Return, or press the microphone and say it. Add #labels to find it again later.")
            } else if shown.isEmpty {
                EmptyNote(title: "No matches", text: "Nothing fits these filters together.")
            } else {
                let groups = sections(shown)
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(groups, id: \.title) { section in
                                SectionHeader(title: section.title, count: section.ideas.count, isFolded: fold(section.title))
                                if !folded.contains(section.title) || section.ideas.contains(where: { $0.id == model.findIdea }) { ForEach(section.ideas) { IdeaRow(idea: $0, model: model).id($0.id) } }
                            }
                        }
                        .padding(.bottom, 56)
                    }
                    .onChange(of: model.findIdea, initial: true) {
                        guard let id = model.findIdea else { return }
                        if let title = groups.first(where: { $0.ideas.contains { $0.id == id } })?.title { folded.remove(title) }
                        scroll.scrollTo(id, anchor: .center)
                        model.findIdea = nil
                    }
                }
            }
        }
    }

    private func fold(_ title: String) -> Binding<Bool> {
        Binding { folded.contains(title) } set: { if $0 { folded.insert(title) } else { folded.remove(title) } }
    }

    private func sections(_ ideas: [Idea]) -> [(title: String, ideas: [Idea])] {
        var result: [(title: String, ideas: [Idea])] = []
        for idea in ideas {
            let title = idea.pinned ? "Pinned" : Calendar.bucket(idea.createdAt, now: model.now, calendar: model.calendar)
            if result.last?.title == title { result[result.count - 1].ideas.append(idea) } else { result.append((title, [idea])) }
        }
        return result
    }
}

extension Calendar {
    /// "Today", "Yesterday", "Last 7 days", "November 2026"
    static func bucket(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days < 7 { return "Last 7 days" }
        return date.formatted(.dateTime.month(.wide).year())
    }
}

struct IdeaRow: View {
    let idea: Idea
    let model: AppModel
    @State private var isHovering = false
    @State private var isEditing = false
    @State private var isEditingLabels = false
    /// The field has had the keyboard, so losing it means the edit is over.
    @State private var isSettled = false
    @State private var isOpen = false
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TickButton(name: "Done with this idea") { model.finish(idea) }
                .frame(maxHeight: .infinity, alignment: .top)
                // Ideas are beads on a thread, newest first.
                .background { Rectangle().fill(Theme.line).frame(width: 1.5) }
            VStack(alignment: .leading, spacing: 6) {
                if idea.kind == .voice { VoiceStrip(idea: idea, model: model).padding(.top, 1) }
                content
                FlowLayout(spacing: 6) {
                    Text(written).font(Theme.small).foregroundStyle(Theme.ink3)
                    ForEach(idea.labels, id: \.self) { LabelChip(label: $0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Inside the row rather than around it, so the thread runs on to the next idea without a gap.
            .padding(.top, 4).padding(.bottom, 14)
        }
        .padding(.leading, 13).padding(.trailing, Theme.gutter)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .topTrailing) {
            RowButtons(when: isHovering, available: !isEditing) {
                IconButton(symbol: idea.pinned ? "pin.slash" : "pin", name: idea.pinned ? "Unpin" : "Pin to the top") { if RowClick.accepts() { model.store.setPinned(idea.id, !idea.pinned) } }
                IconButton(symbol: "number", name: "Labels") { isEditingLabels = true }
                MoreButton(name: "More for this idea") { menu }
            }
            .padding(.trailing, 12)
        }
        .onHover { isHovering = $0 }
        .rowMenu("More for this idea", available: !isEditing) { menu }
        .popover(isPresented: $isEditingLabels, arrowEdge: .bottom) {
            LabelEditor(labels: idea.labels, known: model.store.allLabels) { model.store.setIdeaLabels(idea.id, $0) }
        }
    }

    /// Just the time under "Today" and "Yesterday". Anywhere else the day matters more.
    private var written: String {
        let days = model.calendar.dateComponents([.day], from: model.calendar.startOfDay(for: idea.createdAt), to: model.calendar.startOfDay(for: model.now)).day ?? 0
        let time = idea.createdAt.formatted(.dateTime.hour().minute())
        return days < 1 || (days == 1 && !idea.pinned) ? time : idea.createdAt.formatted(.dateTime.day().month(.abbreviated)) + ", " + time
    }

    @ViewBuilder private var content: some View {
        if isEditing {
            Field("Idea", text: $text, axis: .vertical).keepsText(text, when: isFocused).textFieldStyle(.plain).font(Theme.body).lineLimit(1...20).focused($isFocused).takesParagraphs(formats: true)
                .padding(8).background(Theme.raised, in: .rect(cornerRadius: 8))
                .onSubmit(save).onExitCommand { model.unsaved[key] = nil; isEditing = false; isFocused = false }
                .onChange(of: isFocused) { if !isFocused, isSettled, !Keyboard.isLent { save() } }
                // Also saved when the panel closes in the middle of it, while the field stays open.
                .onChange(of: text) { let latest = text; model.unsaved[key] = .init(text: latest) { Self.keep(latest, idea, model) } }
                // Changed in the small window meanwhile, and not here.
                .onChange(of: idea.body) { old, new in if AutosavingText.isSame(text, old) { text = new } }
                .takesFocus($isFocused) { isSettled = true }
        } else if !idea.body.isEmpty {
            let preview = idea.body.rowPreview
            let isLong = preview.count > 420 || preview.count(where: \.isNewline) > 6
            Group {
                if NoteText.isPlain(preview) { Text(Self.linked(isOpen ? idea.body : preview)).font(Theme.body).lineSpacing(2.5).lineLimit(isOpen || !isLong ? nil : 6) }
                else {
                    let lines = isOpen ? idea.body : isLong ? preview.split(separator: "\n", maxSplits: 6, omittingEmptySubsequences: false).prefix(6).joined(separator: "\n").cut(to: 420) : preview
                    FormattedText(text: lines, copy: model.copy, isCut: lines != idea.body) { box in _ = Self.keep(NoteText.tick(box, in: idea.body), idea, model) }
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(perform: edit)
                .accessibilityAction(named: "Edit", edit)
            if isLong { Button(isOpen ? "Show less" : "Show all") { isOpen.toggle() }.buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(model.accent.color) }
        } else if idea.kind == .voice {
            HStack(spacing: 6) {
                switch idea.transcript {
                case .pending where model.voice.transcribing.contains(idea.id):
                    ProgressView().controlSize(.mini); Text("Turning speech into text…")
                case .pending, .failed:
                    Text(idea.transcript == .pending ? "Waiting for the speech model." : "Couldn’t turn this into text.")
                    Button("Try again") { Task { await model.voice.transcribe(idea.id) } }.buttonStyle(.plain).foregroundStyle(model.accent.color)
                case .done: Text("No words heard")
                case .none: Button("Turn into text") { Task { await model.voice.transcribe(idea.id) } }.buttonStyle(.plain).foregroundStyle(model.accent.color)
                }
            }
            .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Edit", action: edit)
        Button("Done") { model.finish(idea) }
        if model.prefs.isOn(.tasks) { Button("Make it a task") { model.turn(idea, into: .tasks) } }
        if model.prefs.isOn(.reminders) { Button("Make it a reminder") { model.turn(idea, into: .reminders) } }
        if model.ask.isAvailable { Button("Ask an assistant about it") { model.askAbout(idea.body) }.disabled(idea.body.isEmpty) }
        Divider()
        Button(idea.pinned ? "Unpin" : "Pin to the top") { model.store.setPinned(idea.id, !idea.pinned) }
        Button("Labels…") { isEditingLabels = true }
        Button("Copy text") { model.copy(idea.body) }.disabled(idea.body.isEmpty)
        // Encrypted, no other app could do anything with it.
        if let file = idea.audioFile, !Vault.isOpen(model.store.home) { Button("Show recording in Finder") { Outside.show([model.store.home.voice.appending(path: file)]) } }
        Divider()
        Button("Delete", role: .destructive) { model.delete(.idea(idea.id), name: "Idea") }
    }

    private var key: String { "idea-\(idea.id)" }

    private func edit() { text = model.unsaved[key]?.text ?? idea.body; isSettled = false; isEditing = true }

    private func save() {
        guard isEditing else { return }
        // A failed edit must survive even when the panel and its field are released.
        guard model.commit(key) else { return }
        isEditing = false
        // Otherwise the row still believes it has the keyboard, and the next edit would not ask for it.
        isFocused = false
    }

    static func keep(_ text: String, _ idea: Idea, _ model: AppModel) -> Bool {
        guard text != idea.body else { return true }
        guard model.store.accepts(text) else { return false }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Clearing the text of a typed idea is not the same as deleting it, so the old words stay.
        guard !clean.isEmpty || idea.kind == .voice, let current = model.store.ideas.first(where: { $0.id == idea.id }), clean != current.body else { return true }
        return model.store.editIdea(idea.id, body: clean)
    }

    static func addresses(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        guard text.contains("://") || text.contains("www."), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, Fetcher.webLink(url.absoluteString) != nil, let range = Range(match.range, in: text) else { return nil }
            return (range, url)
        }
    }

    /// Makes web addresses clickable.
    static func linked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for (range, url) in addresses(in: text) {
            guard let start = AttributedString.Index(range.lowerBound, within: result), let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[start..<end].link = url
            result[start..<end].underlineStyle = .single
        }
        return result
    }
}

/// Play button, waveform and length.
struct VoiceStrip: View {
    let idea: Idea
    let model: AppModel
    private var isCurrent: Bool { model.player.playing == idea.id }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: play) {
                Image(systemName: isCurrent && !model.player.isPaused ? "pause.fill" : "play.fill").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(model.accent.ink).frame(width: 28, height: 28).background(model.accent.color, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).accessibilityLabel(isCurrent && !model.player.isPaused ? "Pause" : "Play voice note")
            GeometryReader { area in
                Waveform(peaks: idea.peaks, progress: isCurrent ? model.player.progress : 0, tint: model.accent.color)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        if isCurrent { model.player.seek(idea.id, to: min(max(drag.location.x / area.size.width, 0), 1)) }
                    })
            }
            .frame(height: 26).accessibilityHidden(true)
            Text(Self.clock(isCurrent ? idea.duration * model.player.progress : idea.duration)).font(Theme.small).monospacedDigit().foregroundStyle(Theme.ink2)
        }
        .padding(6).padding(.trailing, 6)
        .background(Theme.raised, in: .capsule).overlay(Capsule(style: .circular).strokeBorder(Theme.line))
        .frame(maxWidth: 300)
    }

    private func play() {
        guard let file = idea.audioFile else { return }
        if !model.player.toggle(idea.id, model.store.home.voice.appending(path: file)) { model.say("That recording can’t be played. Check its file and your sound output.") }
    }

    static func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

struct Waveform: View {
    let peaks: [UInt8]
    let progress: Double
    let tint: Color
    var body: some View {
        Canvas { context, size in
            guard !peaks.isEmpty else { return }
            let step: CGFloat = 4, count = max(1, Int(size.width / step))
            for i in 0..<count {
                let peak = CGFloat(peaks[min(peaks.count - 1, i * peaks.count / count)]) / 255
                let height = max(2.5, peak * size.height)
                let bar = CGRect(x: CGFloat(i) * step, y: (size.height - height) / 2, width: 2.5, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 1.25), with: .color(Double(i) / Double(count) < progress ? tint : Theme.ink3.opacity(0.55)))
            }
        }
    }
}

/// Takes the composer's place while recording.
struct RecorderRow: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            switch model.voice.state {
            case .idle: EmptyView()
            case .starting: ProgressView().controlSize(.small); Text("Waiting for the microphone…").foregroundStyle(Theme.ink2); Spacer(); quiet("Cancel") { model.voice.cancel() }
            case .recording(let since):
                Circle().fill(Theme.late).frame(width: 9, height: 9)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(VoiceStrip.clock(max(0, context.date.timeIntervalSince(since)))).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                }
                LevelBars(levels: model.voice.levels, tint: model.accent.color).frame(height: 24)
                quiet("Discard") { model.voice.cancel() }
                Button("Save") { model.voice.stop() }.buttonStyle(PrimaryButtonStyle())
            case .blocked:
                Text("Verso isn’t allowed to use the microphone.").fixedSize(horizontal: false, vertical: true); Spacer()
                quiet("Open System Settings") { SystemSettings.open(.microphone); model.voice.dismissProblem() }
                IconButton(symbol: "xmark", name: "Dismiss", size: 22) { model.voice.dismissProblem() }
            case .failed(let reason):
                Text(reason).fixedSize(horizontal: false, vertical: true); Spacer()
                IconButton(symbol: "xmark", name: "Dismiss", size: 22) { model.voice.dismissProblem() }
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 44)
        .background(Theme.raised, in: .rect(cornerRadius: 12))
        .overlay(Outline(shape: RoundedRectangle(cornerRadius: 12), color: model.voice.isRecording ? Theme.late : Theme.line, width: 1.5))
    }

    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View { Button(title, action: action).buttonStyle(QuietButtonStyle()) }
}

struct LevelBars: View {
    let levels: [Float]
    let tint: Color
    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(max(levels.count, 1))
            for (i, level) in levels.enumerated() {
                let height = max(3, CGFloat(level) * size.height)
                context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step, y: (size.height - height) / 2, width: max(2, step - 3), height: height), cornerRadius: 1.5), with: .color(tint))
            }
        }
        .accessibilityHidden(true)
    }
}

enum SystemSettings {
    case microphone, notifications, calendars, accounts
    @MainActor static func open(_ page: SystemSettings) {
        let address = switch page {
        case .microphone: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .notifications: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "local.verso")"
        case .calendars: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        case .accounts: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension"
        }
        if let url = URL(string: address) { Outside.open(url) }
    }
}
