import SwiftUI
import VersoCore

struct ClipboardView: View {
    let model: AppModel, desk: NotebookDesk
    let leaveSearch: () -> Void
    @State private var pins: [NotebookPin] = []
    @State private var shortcuts: Store.Shortcuts = [:]
    @State private var locations: [NotebookItem: String] = [:]
    @State private var copies: [Clip] = []
    @State private var folded: Set<String> = []
    @State private var morePins = false
    @State private var moreCopies = false
    @State private var loaded = false
    private let portion = 30

    var body: some View {
        let rest = model.isOpen && (desk.watch.state != .watching || (loaded && copies.isEmpty && pins.isEmpty))
        ScrollView {
            LazyVStack(spacing: 5) {
                if !pins.isEmpty {
                    SectionHeader(title: "Pinned", count: morePins ? nil : pins.count, isFolded: fold("Pinned"))
                    if !folded.contains("Pinned") {
                        ForEach(pins) { pin in
                            CopyRow(desk: desk, pin: pin, shortcuts: shortcuts, location: locations[pin.id] ?? "")
                        }
                        if morePins { Button("More pins") { Task { await loadPins(after: pins.count) } }.buttonStyle(QuietButtonStyle()) }
                    }
                }
                status
                ForEach(days, id: \.title) { day in
                    SectionHeader(title: day.title, count: moreCopies && day.rows.last?.id == copies.last?.id ? nil : day.rows.count, isFolded: fold(day.title))
                    if !folded.contains(day.title) {
                        ForEach(day.rows) { clip in CopyRow(desk: desk, clip: clip) }
                    }
                }
                if moreCopies { Button("Older copies") { Task { await loadCopies(after: copies.last) } }.buttonStyle(QuietButtonStyle()) }
                if !copies.isEmpty { ClearCopies(desk: desk).padding(.top, 26).padding(.horizontal, Theme.gutter) }
            }.padding(.bottom, 48)
        }
        .task(id: rest) {
            // macOS gives the first field the keyboard when the panel opens. Leave it free for a deliberate click.
            guard rest else { return }
            await Task.yield()
            if !Task.isCancelled { leaveSearch() }
        }
        .task(id: model.isOpen ? model.store.notebookVersion : nil) {
            if model.isOpen { await loadPins(after: 0) }
        }
        .task(id: model.isOpen ? desk.clips?.version : nil) {
            if model.isOpen { await loadCopies(after: nil) }
        }
    }

    @ViewBuilder private var status: some View {
        if desk.options.enabled, !desk.running {
            Banner(text: "The clipboard is off after a careful start.", button: "Start clipboard", action: desk.start)
        } else if desk.failed {
            Banner(text: "The clipboard couldn’t open. Your books are still here.", button: "Try again", action: desk.start)
        } else if !desk.options.enabled {
            VStack(spacing: 12) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 24)).foregroundStyle(model.accent.color)
                Text("Keep what you copy").font(Theme.title)
                Text("Find text, links and pictures you copied in any app. Pin a copy or put it in a book to keep it.")
                    .font(Theme.body).foregroundStyle(Theme.ink2)
                Button("Keep what I copy") { desk.change { $0.enabled = true } }.buttonStyle(QuietButtonStyle(tint: model.accent.color))
                Text("macOS will ask to paste from other apps. Choose Always Allow. Everything is kept, also passwords and keys. Unpinned copies stay on this Mac, out of Ask, your iPhone and daily backups.")
                    .font(Theme.small).foregroundStyle(Theme.ink2)
            }
            .multilineTextAlignment(.center).lineSpacing(2).frame(maxWidth: 335).padding(.vertical, pins.isEmpty ? 20 : 8)
        } else if case .paused(let until) = desk.watch.state {
            Banner(text: "Paused until \(until.formatted(date: .omitted, time: .shortened))", tint: Theme.ink2, button: "Resume", action: desk.resume)
        } else if let instruction = desk.watch.state.instruction, let help = desk.watch.state.help {
            Banner(text: instruction, button: "System Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { model.browse(url) }
            }.help(help).accessibilityHint(help)
        } else if model.isOpen, let count = desk.watch.largePicture {
            Text("That picture was too large to keep.").font(Theme.small).foregroundStyle(Theme.ink2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.vertical, 6)
                .task(id: count) {
                    try? await Task.sleep(for: .seconds(5))
                    desk.watch.dismissLargePicture(count)
                }
        } else if loaded, copies.isEmpty {
            EmptyNote(title: "Ready for your next copy", text: "Copy some text, a link or a picture in another app. Click it here to copy it again.")
        }
    }

    private func fold(_ title: String) -> Binding<Bool> {
        Binding { folded.contains(title) } set: { if $0 { folded.insert(title) } else { folded.remove(title) } }
    }

    private var days: [(title: String, rows: [Clip])] {
        var groups: [(title: String, rows: [Clip])] = []
        for clip in copies {
            let date = clip.createdAt
            let title = model.calendar.isDate(date, inSameDayAs: model.now) ? "Today" :
                model.calendar.isDateInYesterday(date) ? "Yesterday" : date.formatted(date: .abbreviated, time: .omitted)
            if groups.last?.title == title { groups[groups.count - 1].rows.append(clip) } else { groups.append((title, [clip])) }
        }
        return groups
    }

    private func loadPins(after offset: Int) async {
        let version = desk.store.notebookVersion
        do {
            let rows = try desk.store.pins(offset: offset, limit: portion, previews: true)
            let places = try await Store.locations(in: desk.store.home, of: rows.map(\.id))
            guard !Task.isCancelled, desk.store.notebookVersion == version, offset == 0 || pins.count == offset else { return }
            if offset == 0 { pins = []; locations = [:] }
            shortcuts = try desk.store.shortcuts()
            pins += rows
            locations.merge(places) { _, new in new }
            morePins = rows.count == portion
        } catch { desk.report(error) }
    }

    private func loadCopies(after last: Clip?) async {
        guard let clips = desk.clips else { return }
        let version = clips.version
        do {
            let count = last == nil ? max(copies.count, portion) : portion
            let rows = try await clips.previews(after: last, limit: count)
            guard !Task.isCancelled, version == clips.version, last == nil || copies.last?.id == last?.id else { return }
            copies = last == nil ? rows : copies + rows
            moreCopies = rows.count == count && copies.count < clips.limits.count
            loaded = true
        } catch { desk.report(error) }
    }
}

private struct CopyRow: View {
    let desk: NotebookDesk
    var clip: Clip?
    var pin: NotebookPin?
    var shortcuts: Store.Shortcuts = [:]
    var location = ""
    @State private var hovering = false
    @State private var naming = false
    @State private var name = ""
    private var fileCount: Int { clip?.fileCount ?? block?.fileCount ?? 0 }
    @Environment(\.accent) private var accent

    private var block: Block? { if case .block(let block) = pin { block } else { nil } }
    private var kind: Clip.Kind { clip?.kind ?? block?.kind ?? .text }
    private var id: NotebookHit.ID { clip.map { .clip($0.id) } ?? .item(pin?.id ?? .block(0)) }
    private var title: String {
        if case .page(let page) = pin { return page.title }
        if let block, !block.pinName.isEmpty { return block.pinName.oneLine }
        if fileCount > 1 { return "\(fileCount) files" }
        if kind == .image { return "Picture, \(clip?.width ?? block?.width ?? 0) × \(clip?.height ?? block?.height ?? 0)" }
        return String((clip?.text ?? block?.body ?? "").prefix(220)).oneLine
    }
    private var detail: String {
        var parts: [String] = []
        if case .page = pin { parts.append("Page") }
        if kind == .code { parts.append(CodeKind.Language(rawValue: clip?.language ?? block?.language ?? "")?.title ?? "Code") }
        if kind == .link { parts.append("Link") }
        if !location.isEmpty { parts.append(location) }
        else if let app = clip?.app ?? block?.app, !app.isEmpty { parts.append("from " + app) }
        if let clip { parts.append(clip.createdAt.formatted(date: .omitted, time: .shortened)) }
        if kind == .image, let words = clip?.words ?? block?.body, !words.isEmpty { parts.append(String(words.prefix(100)).oneLine) }
        return parts.joined(separator: " · ")
    }

    private var symbol: String {
        if case .page = pin { return "book" }
        if pin != nil { return "pin.fill" }
        return kind == .code ? "chevron.left.forwardslash.chevron.right" : kind == .link ? "link" : "text.alignleft"
    }

    var body: some View {
        HStack(spacing: 9) {
            if fileCount > 0 { FileIcon(text: clip?.text ?? block?.body ?? "", count: fileCount) }
            else if kind == .image {
                Button { desk.preview = id } label: {
                    NotebookPicture(desk: desk, id: id, pixels: 120).frame(width: 56, height: 34)
                }.buttonStyle(.plain).accessibilityLabel("Preview picture")
            } else {
                Image(systemName: symbol).foregroundStyle(pin == nil ? Theme.ink3 : accent.color).frame(width: 18)
            }
            Button(action: copy) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(kind == .code ? Theme.code : Theme.body).lineLimit(1)
                    Text(detail).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).multilineTextAlignment(.leading)
            if let block, !block.pinKey.isEmpty {
                Text("⌘\(block.pinKey.uppercased())").font(Theme.smallStrong).foregroundStyle(Theme.ink2)
                    .accessibilityLabel("Command \(block.pinKey.uppercased())")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(hovering ? Theme.hover : Theme.raised, in: .rect(cornerRadius: Theme.corner))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
        .overlay(alignment: .trailing) {
            RowButtons(when: hovering) {
                if case .page = pin { IconButton(symbol: "book", name: "Open page", action: copy) }
                else { IconButton(symbol: "doc.on.doc", name: "Copy", action: copy) }
                IconButton(symbol: pin == nil ? "pin" : "pin.slash", name: pin == nil ? "Pin" : "Unpin", action: toggle)
                if clip != nil || block?.pageID == nil && block != nil {
                    IconButton(symbol: "book.closed", name: "To book…") { desk.destination = id }
                }
                MoreButton(name: "More for this copy") { menu }
            }.padding(.trailing, 5)
        }
        .onHover { hovering = $0 }
        .rowMenu("More for this copy") { menu }
        .popover(isPresented: $naming) {
            if let block {
                VStack(alignment: .leading, spacing: 10) {
                    Field("Name for this pin", text: $name).onSubmit { saveName(block) }
                    HStack {
                        Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                        Button("Save") { saveName(block) }.keyboardShortcut(.defaultAction)
                    }
                }.frame(width: 220).padding()
            }
        }
        .padding(.horizontal, Theme.gutter)
    }

    private func saveName(_ block: Block) {
        if desk.perform({ try desk.store.namePin(block.id, name) }) { naming = false }
    }

    private func copy() {
        guard RowClick.accepts() else { return }
        desk.run { try await desk.copy(id) }
    }

    private func toggle() {
        guard RowClick.accepts() else { return }
        if case .page(let page) = pin { desk.perform { try desk.store.setPagePinned(page.id, false) } }
        else if let block, block.pageID != nil { desk.perform { try desk.store.setBlockPinned(block.id, false) } }
        else { desk.run { try await desk.file(id, to: nil) } }
    }

    @ViewBuilder private var menu: some View {
        if case .page = pin { Button("Open in book", action: copy) } else { Button("Copy", action: copy) }
        Button(pin == nil ? "Pin" : "Unpin", action: toggle)
        if let block {
            Button("Name pin…") { name = block.pinName; naming = true }
            PinShortcutMenu(id: block.id, key: block.pinKey, shortcuts: shortcuts) { key in
                desk.perform { try desk.store.setPinKey(block.id, key) }
            }
        }
        if let block, block.pageID != nil { Button("Open in book") { desk.perform { try desk.open(.block(block.id)) } } }
        else if clip != nil || block != nil { Button("To book…") { desk.destination = id } }
        if kind == .image { Button("Preview picture") { desk.preview = id } }
        if kind == .link { Button("Open link") { desk.run { try await desk.openLink(id) } } }
        if kind != .image, fileCount == 0, clip != nil || block != nil {
            LanguageMenu { language in
                if let clip { desk.run { try await desk.clips?.setLanguage(language, for: clip.id) } }
                if let block { desk.language(language, for: block.id) }
            }
        }
        if let clip, !clip.bundleID.isEmpty {
            Button("Never keep copies from \(clip.app.isEmpty ? clip.bundleID : clip.app)") { desk.exclude(clip.bundleID, name: clip.app) }
        }
        if pin?.inBook != true {
            Divider()
            Button("Delete", role: .destructive) {
                if let clip { desk.run { try await desk.removeCopy(clip.id) } }
                if let pin { desk.remove(pin.id) }
            }
        }
    }
}

struct PinShortcutMenu: View {
    let id: Int, key: String, shortcuts: Store.Shortcuts
    let set: @MainActor (String) -> Void

    var body: some View {
        Menu("Shortcut") {
            Picker("Shortcut", selection: Binding(get: { key }, set: { value in set(value) })) {
                Text("None").tag("")
                ForEach(Block.pinKeys, id: \.self) { letter in
                    let other = shortcuts[letter].flatMap { $0.id == id ? nil : $0.label.oneLine }
                    Text("⌘\(letter.uppercased())" + (other.map { "   \($0)" } ?? ""))
                        .tag(letter).disabled(other != nil)
                }
            }.pickerStyle(.inline).labelsHidden()
        }
    }
}
