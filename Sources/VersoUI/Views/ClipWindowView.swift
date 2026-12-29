import SwiftUI
import UniformTypeIdentifiers
import VersoCore

struct ClipWindowView: View {
    @Bindable var picker: ClipWindow
    @FocusState private var focused: Bool
    private var desk: NotebookDesk { picker.desk }
    private var accent: Accent { desk.model?.accent ?? Look.shared.accent }
    /// Closer together and a little smaller than elsewhere: this is a long list, and most of it should be in sight.
    private let height: CGFloat = 28
    private let words = Font.system(size: 12), chosenWords = Font.system(size: 12, weight: .semibold), code = Font.system(size: 11, design: .monospaced)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(focused ? accent.color : Theme.ink2)
                Field("Search copies, pins and books", text: $picker.query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { picker.chooseWhenReady(nil, []) }
                    .onExitCommand { picker.close() }
                if !picker.query.isEmpty {
                    IconButton(symbol: "xmark.circle.fill", name: "Clear search", size: 18) { picker.query = ""; focused = true }
                }
                MoreButton(name: "Clipboard options") {
                    if desk.watch.state == .watching {
                        Button("Skip the next copy") { desk.watch.skipNext() }
                        Button("Pause for an hour") { desk.pause() }
                    } else if case .paused = desk.watch.state {
                        Button("Resume") { desk.resume() }
                    }
                    if picker.hasMorePins && picker.query.isEmpty { Button("More pins", action: picker.morePins) }
                    Button("Close") { picker.close() }
                }
            }.padding(.leading, 17).padding(.trailing, 11).frame(height: 46)
            Divider()
            Group {
                if !picker.open { list.accessibilityHidden(true) }
                else if !desk.options.enabled { empty("Clipboard is off", "Turn on Keep what I copy in Notebook.") }
                else if desk.failed { empty("Clipboard unavailable", "Open Notebook to try again.") }
                else if picker.loaded == nil { list }
                else if picker.rows.isEmpty {
                    if picker.loaded != "" { empty("Nothing found", "Try the beginning of a word.") }
                    else { empty("Ready for your next copy", desk.watch.state.instruction ?? "Copy text, a picture or a file in another app.") }
                } else {
                    // The list stays where it is behind a preview. Built anew, it could come back at another place.
                    let row = picker.preview ? picker.current : nil
                    list.opacity(row == nil ? 1 : 0).allowsHitTesting(row == nil).accessibilityHidden(row != nil)
                        .overlay { if let row { ClipPreview(desk: desk, row: row).id(row.id) } }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer.font(Theme.small).foregroundStyle(Theme.ink2).padding(.horizontal, 12).frame(minHeight: 33)
        }
        .foregroundStyle(Theme.ink).font(Theme.body).environment(\.accent, accent).tint(accent.color)
        .onChange(of: picker.open, initial: true) { focused = picker.open }
        .onChange(of: focused) { if !focused && picker.open { focused = true } }
        .task(id: picker.request) {
            if desk.options.enabled { await picker.load() }
        }
    }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: "doc.on.clipboard").font(.system(size: 24)).foregroundStyle(accent.color)
            Text(title).font(Theme.title)
            Text(detail).foregroundStyle(Theme.ink2)
        }.multilineTextAlignment(.center).padding(22)
    }

    @ViewBuilder private var footer: some View {
        if let message = picker.message { Text(message).multilineTextAlignment(.center) }
        else if picker.preview { Text("⌘Y  Back to the list") }
        else if picker.command { Text("⇧⌘3–5 take screenshots. Use ⇧↩ for plain text.") }
        else if let spelling = picker.correction { Text("Showing results for “\(spelling)”").lineLimit(1) }
        else if case .paused(let until) = desk.watch.state { Text("Paused until \(until.formatted(date: .omitted, time: .shortened))") }
        else if desk.watch.skipUntil != nil { Text("Skipping the next copy") }
        else if desk.options.enabled {
            HStack(spacing: 18) {
                Text(desk.options.pasteRightAway ? "↩  Paste" : "↩  Copy")
                Text(desk.options.pasteRightAway ? "⌥↩  Copy" : "⌘P  Pin")
                Text("⇧↩  Plain text")
            }
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(picker.rows.enumerated(), id: \.element.id) { index, row in
                        let shortcut = index - picker.first + 1
                        let chosen = picker.selected == index
                        Button {
                            guard RowClick.accepts(), picker.rows.indices.contains(index), picker.rows[index].id == row.id else { return }
                            picker.choose(index, NSApp.currentEvent?.modifierFlags ?? [])
                        } label: {
                            HStack(spacing: 9) {
                                ClipIcon(desk: desk, row: row).font(words).frame(width: 20, height: 20)
                                if row.pinned { Image(systemName: "pin.fill").font(Theme.small).foregroundStyle(accent.color) }
                                Text(row.label).font(row.kind == .code ? code : chosen ? chosenWords : words)
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                if picker.command && (1...9).contains(shortcut) {
                                    Text("⌘\(shortcut)").font(Theme.smallStrong).foregroundStyle(Theme.ink2)
                                }
                                SourceIcon(bundleID: row.bundleID)
                                if !row.pinKey.isEmpty {
                                    Text("⌘\(row.pinKey.uppercased())").font(Theme.smallStrong).foregroundStyle(Theme.ink2)
                                }
                            }
                            .padding(.horizontal, 10).frame(height: height - 2)
                            .background(chosen ? accent.color.opacity(0.14) : Color.clear, in: .rect(cornerRadius: Theme.corner))
                            .overlay { if chosen { RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(accent.color.opacity(0.55)) } }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).frame(height: height).padding(.horizontal, 8)
                        .onContinuousHover { if case .active = $0 { picker.point(at: index, row.id) } }
                        .accessibilityLabel(row.spoken(at: index, of: picker.rows.count))
                        .accessibilityHint(desk.options.pasteRightAway ? "Return to paste, Option Return to copy. Command Y to preview." : "Return to copy. Command Y to preview.")
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .contextMenu {
                            if row.pinned, case .item(.block(let id)) = row.id {
                                PinShortcutMenu(id: id, key: row.pinKey, shortcuts: picker.shortcuts) { picker.assign(id, $0) }
                            }
                        }
                        .id(row.id)
                    }
                }.padding(.vertical, 3)
            }
            .onScrollGeometryChange(for: Int.self) { geometry in
                max(0, Int((geometry.contentOffset.y / height).rounded()))
            } action: { _, row in picker.first = row }
            .onChange(of: picker.selected, initial: true) {
                if !picker.isPointed, let row = picker.current { scroll.scrollTo(row.id) }
            }
            .onChange(of: picker.loaded) {
                // The last results stay until these are there, and may have been scrolled.
                if let top = picker.rows.first { scroll.scrollTo(top.id, anchor: .top) }
                if picker.selected > 0, let row = picker.current { scroll.scrollTo(row.id) }
            }
        }
    }
}

private struct ClipIcon: View {
    let desk: NotebookDesk, row: ClipRow
    var body: some View {
        if row.kind == .image { NotebookPicture(desk: desk, id: row.id, pixels: 64) }
        else if row.files > 0 { FileIcon(text: row.title, count: row.files) }
        else {
            Image(systemName: symbol).foregroundStyle(Theme.ink2)
        }
    }

    private var symbol: String {
        switch row.id {
        case .item(.book), .item(.chapter), .item(.page): return "book"
        default: return row.kind == .link ? "link" : row.kind == .code ? "chevron.left.forwardslash.chevron.right" : "text.alignleft"
        }
    }
}

struct FileIcon: View {
    let text: String, count: Int
    var body: some View {
        if count > 1 { Image(systemName: "doc.on.doc").foregroundStyle(Theme.ink2) }
        else {
            let type = UTType(filenameExtension: (text as NSString).pathExtension) ?? .data
            Image(nsImage: NSWorkspace.shared.icon(for: type)).resizable().scaledToFit().frame(width: 20, height: 20)
        }
    }
}

private struct SourceIcon: View {
    let bundleID: String
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else if !bundleID.isEmpty { Image(systemName: "app").foregroundStyle(Theme.ink2) }
        }
        .frame(width: 15, height: 15)
        .task(id: bundleID) {
            image = nil
            if !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                image = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
    }
}

private struct ClipPreview: View {
    let desk: NotebookDesk, row: ClipRow
    @State private var parts: [String] = []
    @State private var detail = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if row.kind == .image { NotebookPicture(desk: desk, id: row.id, pixels: 1200).frame(maxHeight: 202) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(parts.indices, id: \.self) { i in
                        Text(parts[i]).font(row.kind == .code ? Theme.code : Theme.body).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Text(detail).font(Theme.small).foregroundStyle(Theme.ink2)
        }.padding(16)
        .task {
            do {
                let app: String, date: Date, size: Int, body: String
                switch row.id {
                case .clip(let id):
                    guard let clip = try await desk.clips?.clip(id) else { throw CheckProblem("Copy unavailable") }
                    (app, date, size) = (clip.app, clip.createdAt, clip.bytes)
                    body = clip.kind == .image ? clip.words : clip.text
                case .item(.block(let id)):
                    guard let block = try desk.store.block(id) else { throw CheckProblem("Pin unavailable") }
                    (app, date, body) = (block.app, block.createdAt, block.body)
                    size = block.kind == .image ? try await desk.picture(row.id).count : block.body.utf8.count
                default: parts = [row.title]; return
                }
                let pages = await Self.portions(body)
                if !Task.isCancelled {
                    parts = pages
                    detail = [app, date.formatted(date: .abbreviated, time: .shortened),
                              ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                }
            } catch { parts = ["That item is no longer available."] }
        }
    }

    // Keep the complete copy available without asking SwiftUI to lay out a megabyte in one frame.
    @concurrent private static func portions(_ text: String) async -> [String] {
        var pieces: [String] = [], rest = text[...]
        while !rest.isEmpty && !Task.isCancelled {
            let end = rest.prefix(NotebookText.size).endIndex
            pieces.append(String(rest[..<end]))
            rest = rest[end...]
        }
        return pieces
    }
}

struct ClipNotice: View {
    let text: String, permission: Bool, allow: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(permission ? Theme.small : Theme.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if permission { Button("Allow…", action: allow).buttonStyle(QuietButtonStyle()).fixedSize() }
        }.padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
