import SwiftUI
import VersoCore

struct NotebookView: View {
    let model: AppModel
    private var desk: NotebookDesk { model.notebook }
    @FocusState private var typing: Bool

    var body: some View {
        let request = desk.request(desk.query)
        VStack(spacing: 0) {
            if let preview = desk.preview {
                HStack {
                    Button("Back") { desk.preview = nil }.buttonStyle(QuietButtonStyle())
                    Spacer()
                    Button("Copy") { desk.run { try await desk.copy(preview) } }.buttonStyle(QuietButtonStyle())
                }
                .padding(.horizontal, Theme.gutter)
                NotebookPicture(desk: desk, id: preview, pixels: 1400).padding(Theme.gutter)
            } else if let id = desk.destination {
                FileCopy(desk: desk, id: id)
            } else {
                bar.padding(.horizontal, Theme.gutter).padding(.bottom, 8)
                if let request {
                    results(request)
                } else if desk.inBooks {
                    BooksView(desk: desk)
                } else {
                    ClipboardView(model: model, desk: desk) { typing = false }
                }
            }
        }
        .task(id: request) { await desk.search.find(request, in: desk) }
        .onDisappear { desk.search.reset() }
        .onChange(of: desk.inBooks) { model.clearNotice() }
    }

    private var bar: some View {
        @Bindable var desk = desk
        return HStack(spacing: 6) {
            FilterChip(title: "Clipboard", isOn: !desk.inBooks) { if desk.finishEditing() { desk.inBooks = false; desk.query = "" } }.fixedSize().keyHint(model.key(forPart: 0))
            FilterChip(title: "Books", isOn: desk.inBooks) { desk.inBooks = true; desk.query = "" }.fixedSize().keyHint(model.key(forPart: 1))
            SearchField(prompt: "Search the notebook", text: $desk.query, focus: $typing)
                .onSubmit {
                    let search = desk.search
                    if search.shows(desk.request(desk.query)), search.hits.indices.contains(search.selected) {
                        let hit = search.hits[search.selected]
                        desk.run { try await desk.copy(hit.id) }
                    }
                }
                .onMoveCommand { direction in
                    if direction == .up || direction == .down { desk.search.step(direction == .up ? -1 : 1) }
                }
                .onExitCommand { desk.query = ""; typing = false }
            if desk.query.isEmpty {
                if desk.inBooks {
                    FilterChip(title: "+ Page", isOn: false) {
                        if RowClick.accepts(), desk.finishEditing() { desk.perform { _ = try desk.newPage(in: desk.chapterID, book: desk.bookID) } }
                    }.fixedSize().accessibilityLabel("Add page")
                } else if desk.options.enabled, desk.watch.state == .watching {
                    FilterChip(title: "Pause", symbol: "pause.fill", isOn: false) { desk.pause() }
                        .fixedSize().accessibilityLabel("Pause").help("Pause for an hour")
                }
            }
        }
    }

    @ViewBuilder private func results(_ request: NotebookSearch.Request) -> some View {
        let search = desk.search
        if !search.shows(request) { ProgressView().controlSize(.small).padding() }
        else if let error = search.failure { Text(error).padding() }
        else {
            Correction(text: search.corrected)
            if search.hits.isEmpty { EmptyNote(title: "Nothing found", text: "Try the beginning of a word.") }
            else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(search.hits.enumerated()), id: \.element.id) { index, hit in
                                NotebookResult(desk: desk, search: search, hit: hit, selected: index == search.selected)
                            }
                        }.padding(.bottom, 52)
                    }.onChange(of: search.selected) {
                        if search.hits.indices.contains(search.selected) { scroll.scrollTo(search.hits[search.selected].id) }
                    }
                }
            }
        }
    }
}

struct Correction: View {
    let text: String?
    @Environment(\.accent) private var accent
    var body: some View {
        if let text {
            Text("Showing results for \(Text(text).foregroundStyle(accent.color).bold())")
                .font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.vertical, 5)
        }
    }
}

struct NotebookResult: View {
    let desk: NotebookDesk, search: NotebookSearch, hit: NotebookHit
    var selected = false
    @Environment(\.accent) private var accent

    private var font: Font { hit.isCode ? Theme.code : Theme.body }

    private var title: AttributedString {
        var title = AttributedString(hit.preview.isEmpty ? "Picture" : hit.preview.oneLine)
        for word in search.words.prefix(36) {
            var left = title.startIndex
            while left < title.endIndex, let match = title[left...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                guard match.upperBound > left else { break }
                title[match].foregroundColor = accent.color
                title[match].font = font.weight(.semibold)
                left = match.upperBound
            }
        }
        return title
    }

    var body: some View {
        let opens = switch hit.id { case .item(.page), .item(.chapter), .item(.book): true; default: false }
        Button {
            guard RowClick.accepts() else { return }
            desk.run { try await desk.copy(hit.id) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: hit.pinned ? "pin.fill" : opens ? "book" : "doc.on.clipboard")
                    .foregroundStyle(hit.pinned ? accent.color : Theme.ink3).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(font).lineLimit(hit.isCode ? 1 : 2)
                    Text(search.location(hit)).foregroundStyle(Theme.ink2).font(Theme.small).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if selected { Text(opens ? "Open ↩" : "Copy ↩").font(Theme.smallStrong).foregroundStyle(accent.color) }
            }
            .multilineTextAlignment(.leading).padding(9)
            .background(selected ? Theme.hover : Theme.raised, in: .rect(cornerRadius: Theme.corner))
            .contentShape(.rect)
        }.buttonStyle(.plain).padding(.horizontal, Theme.gutter)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
            Field(prompt, shorter: ["Search"], text: $text).textFieldStyle(.plain).focused(focus)
            if !text.isEmpty {
                IconButton(symbol: "xmark.circle.fill", name: "Clear search", size: 18) { text = "" }
            }
        }
        .font(Theme.small).padding(.horizontal, 8).frame(height: 26)
        .background(Theme.raised, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focus.wrappedValue ? accent.color : Theme.line))
    }
}

private struct FileCopy: View {
    let desk: NotebookDesk, id: NotebookHit.ID
    @State private var text = ""
    @State private var choices: [PageChoice] = []
    @State private var more = false
    @State private var busy = false
    @State private var loaded = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                SearchField(prompt: "Find a page", text: $text, focus: $focused)
                    .takesFocus($focused).onExitCommand { desk.destination = nil }
                Button("New page") { file(nil) }.buttonStyle(QuietButtonStyle())
                Button("Cancel") { desk.destination = nil }.buttonStyle(QuietButtonStyle())
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if !choices.isEmpty {
                        Text(text.isEmpty ? "Recent pages" : "Pages").font(Theme.smallStrong).foregroundStyle(Theme.ink2)
                    }
                    if loaded, choices.isEmpty {
                        Text(text.isEmpty ? "Choose New page to start your first book." : "No matching pages.")
                            .font(Theme.body).foregroundStyle(Theme.ink2)
                    }
                    ForEach(choices) { page in
                        Button { file(page.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.title).lineLimit(1)
                                Text("\(page.book), \(page.chapter)").font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                .background(Theme.raised, in: .rect(cornerRadius: 8)).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                    if more { Button("More pages") { Task { await load(text, offset: choices.count) } }.buttonStyle(QuietButtonStyle()) }
                }
            }
        }
        .disabled(busy).padding(.horizontal, Theme.gutter)
        .task(id: text) { choices = []; loaded = false; more = false; await load(text, offset: 0) }
    }

    private func load(_ value: String, offset: Int) async {
        do {
            let rows = try await Store.destinations(in: desk.store.home, matching: value, offset: offset)
            guard value == text, !Task.isCancelled, offset == choices.count else { return }
            loaded = true
            choices += rows
            more = rows.count == 30
        } catch { if !Task.isCancelled { desk.report(error) } }
    }

    private func file(_ page: Int?) {
        guard !busy else { return }
        busy = true
        desk.run {
            defer { busy = false }
            if let page { try await desk.file(id, to: page) }
            else { try await desk.fileOnNewPage(id) }
        }
    }
}
