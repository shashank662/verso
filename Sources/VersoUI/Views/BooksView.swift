import SwiftUI
import UniformTypeIdentifiers
import VersoCore

struct BooksView: View {
    let desk: NotebookDesk
    @State private var books: [Book] = []
    @State private var sections: [ChapterEntry] = []
    @State private var moreBooks = false
    @State private var morePages = false
    @State private var choosing = false
    @State private var ready = false
    @Environment(\.accent) private var accent

    private var book: Book? { books.first { $0.id == desk.bookID } ?? books.first }
    private var chapters: [Chapter] {
        var seen = Set<Int>()
        return sections.compactMap { seen.insert($0.chapter.id).inserted ? $0.chapter : nil }
    }

    var body: some View {
        let version = desk.store.notebookVersion
        HStack(spacing: 0) {
            if let book {
                sidebar(book).frame(width: 144)
                Rectangle().fill(Theme.line).frame(width: 1)
                if let page = sections.first(where: { $0.page?.id == desk.pageID })?.page {
                    BookPage(desk: desk, page: page).id(page.id)
                } else {
                    VStack(spacing: 10) {
                        Text("Start a page").font(Theme.title)
                        Button("New page") { addPage() }.buttonStyle(QuietButtonStyle(tint: accent.color))
                    }.frame(maxWidth: .infinity)
                }
            } else if ready {
                VStack(spacing: 12) {
                    Image(systemName: "books.vertical").font(.system(size: 26)).foregroundStyle(accent.color)
                    Text("Your first book").font(Theme.title)
                    Text("Keep notes, code and pictures together.\nAdd chapters and pages as you go.")
                        .font(Theme.body).multilineTextAlignment(.center).foregroundStyle(Theme.ink2)
                    Button("New book") { if RowClick.accepts() { desk.newBook() } }.buttonStyle(QuietButtonStyle(tint: accent.color))
                }.frame(maxWidth: .infinity)
            } else { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [version, desk.bookID ?? 0, desk.chapterID ?? 0, desk.pageID ?? 0]) {
            await refresh(version)
        }
    }

    private func addPage() {
        if RowClick.accepts(), desk.finishEditing() { desk.perform { _ = try desk.newPage(in: desk.chapterID, book: book?.id) } }
    }

    private func refresh(_ version: Int) async {
        do {
            var list = try desk.store.books()
            let desired = desk.bookID
            while list.count.isMultiple(of: 100), !list.isEmpty,
                  list.count < books.count || (desired != nil && !list.contains { $0.id == desired }) {
                let next = try desk.store.books(offset: list.count)
                if next.isEmpty { break }
                list += next
                await Task.yield()
                try Task.checkCancellation()
            }
            let chosen = list.first { $0.id == desired } ?? list.first
            var rows: [ChapterEntry] = []
            if let chosen {
                let count = chosen.id == book?.id ? sections.count : 0
                repeat {
                    let batch = try await Store.contents(in: desk.store.home, book: chosen.id, offset: rows.count)
                    rows += batch
                    try Task.checkCancellation()
                    if batch.count < 100 { break }
                } while rows.count < count || (desk.pageID != nil && !rows.contains { $0.page?.id == desk.pageID })
                    || (desk.chapterID != nil && !rows.contains { $0.chapter.id == desk.chapterID })
            }
            guard !Task.isCancelled, version == desk.store.notebookVersion, desired == desk.bookID else { return }
            books = list
            sections = rows
            moreBooks = list.count > 0 && list.count.isMultiple(of: 100)
            morePages = rows.count > 0 && rows.count.isMultiple(of: 100)
            let selection = rows.first { $0.page?.id == desk.pageID && desk.pageID != nil }
                ?? rows.first { $0.chapter.id == desk.chapterID } ?? rows.first
            desk.bookID = chosen?.id
            desk.chapterID = selection?.chapter.id
            desk.pageID = selection?.page?.id
            ready = true
        } catch { if !Task.isCancelled { desk.report(error) } }
    }

    private func sidebar(_ book: Book) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if desk.editing == .book(book.id) {
                        NotebookEditor(desk: desk, item: .book(book.id), value: book.title, prompt: "Book title")
                    } else {
                        Button { choosing.toggle() } label: {
                            HStack(spacing: 4) {
                                Text(book.title).font(Theme.strong).lineLimit(1)
                                Image(systemName: "chevron.down").font(Theme.small)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain).padding(.vertical, 4).help("Choose a book")
                        .bookActions(desk, item: .book(book.id))
                    }
                    if choosing {
                        ForEach(books) { entry in
                            Button(entry.title) { choosing = false; desk.perform { try desk.open(.book(entry.id)) } }
                                .lineLimit(1).buttonStyle(.plain).padding(.vertical, 4)
                                .bookActions(desk, item: .book(entry.id))
                        }
                        if moreBooks {
                            Button("More books") {
                                desk.perform {
                                    let next = try desk.store.books(offset: books.count)
                                    books += next
                                    moreBooks = next.count == 100
                                }
                            }.buttonStyle(.plain)
                        }
                        Button("+ Book") { if RowClick.accepts() { choosing = false; desk.newBook() } }.buttonStyle(.plain).foregroundStyle(accent.color)
                    } else {
                        ForEach(chapters) { chapter in
                            chapterRows(chapter, book: book.id)
                        }
                        if morePages {
                            Button("More pages") {
                                let count = sections.count, version = desk.store.notebookVersion
                                desk.run {
                                    let next = try await Store.contents(in: desk.store.home, book: book.id, offset: count)
                                    guard version == desk.store.notebookVersion, desk.bookID == book.id, count == sections.count else { return }
                                    sections += next
                                    morePages = next.count == 100
                                }
                            }.buttonStyle(.plain)
                        }
                        Button("+ Chapter") { if RowClick.accepts() { desk.newChapter(book.id) } }.buttonStyle(.plain)
                            .font(Theme.smallStrong).foregroundStyle(accent.color).padding(.vertical, 6).accessibilityLabel("Add chapter")
                    }
                }
                .padding(.leading, 13).padding(.trailing, 7).padding(.bottom, 40)
            }
            .onChange(of: sections.count, initial: true) { scroll(proxy) }
            .onChange(of: desk.reveal) { if desk.reveal != nil { scroll(proxy) } }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        if let page = desk.pageID { proxy.scrollTo(NotebookItem.page(page)) }
        else if let chapter = desk.chapterID { proxy.scrollTo(NotebookItem.chapter(chapter)) }
    }

    @ViewBuilder private func chapterRows(_ chapter: Chapter, book: Int) -> some View {
        let pages = sections.filter { $0.chapter.id == chapter.id }.compactMap(\.page)
        let key = NotebookItem.chapter(chapter.id)
        Group {
            if desk.editing == key {
                NotebookEditor(desk: desk, item: key, value: chapter.title, prompt: "Chapter title")
            } else {
                Button { desk.perform { try desk.open(key) } } label: {
                    Text(chapter.title).lineLimit(1).font(Theme.smallStrong)
                        .foregroundStyle(desk.chapterID == chapter.id ? accent.color : Theme.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain)
                    .bookActions(desk, item: key, parent: book)
            }
        }.padding(.top, 6).id(key)
        ForEach(pages) { page in
            let item = NotebookItem.page(page.id)
            Button { desk.perform { try desk.open(item) } } label: {
                HStack(spacing: 3) {
                    if page.pinned { Image(systemName: "pin.fill").foregroundStyle(accent.color) }
                    Text(page.title).lineLimit(1)
                }
                .font(Theme.small).padding(.leading, 9).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                .background(page.id == desk.pageID ? Theme.hover : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .bookActions(desk, item: item, parent: chapter.id, chapters: chapters)
            .id(item)
        }
    }
}

private extension View {
    func bookActions(_ desk: NotebookDesk, item: NotebookItem, parent: Int? = nil,
                     chapters: [Chapter] = []) -> some View {
        rowMenu("More for this " + item.label.lowercased()) {
            if case .block = item {
                Button("Copy") { desk.run { try await desk.copy(.item(item)) } }
            } else {
                Button("Rename") { desk.perform { try desk.open(item); desk.edit(item) } }
            }
            Button("Move up") { desk.move(item, down: false) }
            Button("Move down") { desk.move(item, down: true) }
            if chapters.count > 1 {
                Menu("Move to chapter") {
                    ForEach(chapters.filter { $0.id != parent }) { chapter in
                        Button(chapter.title) { desk.perform { try desk.store.move(item, to: chapter.id) } }
                    }
                }
            }
            Button("Delete", role: .destructive) { desk.remove(item) }
        }
        .modifier(BookDrop(desk: desk, item: item, parent: parent))
    }
}

private struct BookDrop: ViewModifier {
    let desk: NotebookDesk, item: NotebookItem, parent: Int?
    @Environment(\.accent) private var accent
    @State private var height: CGFloat = 0
    @State private var after: Bool?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .onDrag { desk.dragProvider(item) }
            .onDrop(of: [NotebookDesk.dragType], delegate: Target(desk: desk, item: item, parent: parent, height: height, after: $after))
            .overlay(alignment: after == true ? .bottom : .top) {
                if after != nil { Rectangle().fill(accent.color).frame(height: 2).allowsHitTesting(false) }
            }
    }

    struct Target: DropDelegate {
        let desk: NotebookDesk, item: NotebookItem, parent: Int?, height: CGFloat
        @Binding var after: Bool?

        func dropEntered(info: DropInfo) { after = info.location.y >= height / 2 }
        func dropExited(info: DropInfo) { after = nil }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            dropEntered(info: info)
            return DropProposal(operation: .move)
        }
        func performDrop(info: DropInfo) -> Bool {
            after = nil
            guard let provider = info.itemProviders(for: [NotebookDesk.dragType]).first else { return false }
            let below = info.location.y >= height / 2
            _ = provider.loadDataRepresentation(for: NotebookDesk.dragType) { [desk, item, parent] data, _ in
                guard let data, data.count == 36, let token = String(data: data, encoding: .utf8) else { return }
                Task { @MainActor in _ = desk.drop(token, on: item, parent: parent, after: below) }
            }
            return true
        }
    }
}

private struct BookPage: View {
    let desk: NotebookDesk, page: Page
    @State private var blocks: [Block] = []
    @State private var limit = 30
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                let key = NotebookItem.page(page.id)
                if desk.editing == key {
                    NotebookEditor(desk: desk, item: key, value: page.title, prompt: "Page title")
                } else {
                    Button { desk.edit(key) } label: {
                        Text(page.title).font(Theme.title).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
                IconButton(symbol: page.pinned ? "pin.fill" : "pin", name: page.pinned ? "Unpin page" : "Pin page",
                           tint: page.pinned ? accent.color : Theme.ink2, size: 23) {
                    guard RowClick.accepts() else { return }
                    desk.perform { try desk.store.setPagePinned(page.id, !page.pinned) }
                }.padding(.trailing, 8 + 2 + 23)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(blocks.prefix(limit)) { block in
                            let item = NotebookItem.block(block.id)
                            BlockRow(desk: desk, block: block).id(item)
                        }
                        if blocks.count > limit { Button("More blocks") { limit += 30 }.buttonStyle(QuietButtonStyle()) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 36)
                }
                .task(id: [desk.store.notebookVersion, limit, desk.reveal?.number ?? 0]) { await load() }
                .onChange(of: desk.reveal, initial: true) { reveal(proxy) }
                .onChange(of: blocks) { reveal(proxy) }
            }
            HStack(spacing: 6) {
                FilterChip(title: "+ Text", isOn: false) { if RowClick.accepts() { desk.add(to: page.id, code: false) } }.accessibilityLabel("Add text")
                FilterChip(title: "+ Code", isOn: false) { if RowClick.accepts() { desk.add(to: page.id, code: true) } }.accessibilityLabel("Add code")
                Menu {
                    Button("Paste picture") { if RowClick.accepts() { desk.addPicture(nil, to: page.id) } }
                    Button("Choose picture…") { if RowClick.accepts() { desk.choose(for: page.id) } }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        FilterChip.Label(title: "+ Picture").fixedSize()
                        Image(systemName: "photo.badge.plus")
                    }
                }
                .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Add picture")
                Spacer(minLength: 0)
            }.padding(.bottom, 12)
        }
        .padding(.horizontal, 13)
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            desk.addPicture(url, to: page.id)
            return true
        }
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard case .block(let id) = desk.reveal, blocks.prefix(limit).contains(where: { $0.id == id }) else { return }
        proxy.scrollTo(NotebookItem.block(id))
        desk.reveal = nil
    }

    private func load() async {
        let version = desk.store.notebookVersion
        let target: Int? = if case .block(let id) = desk.reveal { id } else { nil }
        do {
            let rows = try await Store.blockPreviews(in: desk.store.home, page: page.id, limit: limit + 1, through: target)
            guard !Task.isCancelled, version == desk.store.notebookVersion else { return }
            if let target, rows.last?.id == target, rows.count > limit { limit = rows.count }
            blocks = rows
        } catch { if !Task.isCancelled { desk.report(error) } }
    }
}

private struct BlockRow: View {
    let desk: NotebookDesk, block: Block
    @State private var reading: NotebookText?

    var body: some View {
        let item = NotebookItem.block(block.id)
        if desk.editing == item {
            if block.kind == .code {
                BookBlock(desk: desk, block: block, reading: $reading, editing: true)
                    .onDisappear { reading = nil }
            } else {
                NotebookEditor(desk: desk, item: item, value: block.body, prompt: "Text", initial: reading)
                    .onDisappear { reading = nil }
            }
        } else {
            BookBlock(desk: desk, block: block, reading: $reading)
                .bookActions(desk, item: item, parent: block.pageID)
        }
    }
}

private struct BookBlock: View {
    let desk: NotebookDesk, block: Block
    @Binding var reading: NotebookText?
    var editing = false
    @State private var hovering = false
    private enum Control { case text, pin, copy }
    @FocusState private var focused: Control?
    @Environment(\.accent) private var accent

    var body: some View {
        let id = NotebookItem.block(block.id)
        let code = block.kind == .code
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                if code {
                    LanguageMenu(name: CodeKind.Language(rawValue: block.language)?.title ?? "Code") { desk.language($0, for: block.id) }
                        .menuStyle(.button).buttonStyle(.plain).font(Theme.small).foregroundStyle(Theme.ink2)
                } else if block.kind != .image {
                    text.focused($focused, equals: .text)
                } else {
                    Button { desk.preview = .item(id) } label: {
                        NotebookPicture(desk: desk, id: .item(id), pixels: 560).frame(height: 98)
                    }.buttonStyle(.plain).accessibilityLabel("Preview picture")
                }
                Spacer(minLength: 0)
                let visible = code || block.kind == .image || hovering || focused != nil
                HStack(spacing: 2) {
                    IconButton(symbol: block.pinned ? "pin.fill" : "pin", name: block.pinned ? "Unpin block" : "Pin block",
                               tint: block.pinned ? accent.color : Theme.ink2, size: 23) {
                        guard RowClick.accepts() else { return }
                        desk.perform { try desk.store.setBlockPinned(block.id, !block.pinned) }
                    }.focused($focused, equals: .pin)
                    IconButton(symbol: "doc.on.doc", name: "Copy block", size: 23) {
                        if desk.finishEditing(id) { desk.run { try await desk.copy(.item(id)) } }
                    }.focused($focused, equals: .copy)
                }.opacity(visible ? 1 : 0).allowsHitTesting(visible)
            }
            if code {
                Rectangle().fill(Theme.line).frame(height: 1)
                if editing {
                    NotebookEditor(desk: desk, item: id, value: block.body, prompt: "Code", code: true, initial: reading)
                } else { text }
            }
            if !editing, block.body.unicodeScalars.count > NotebookText.size, block.kind != .image {
                HStack {
                    if reading?.hasPrevious == true { Button("Previous part") { reading?.previous() } }
                    if reading?.hasNext != false {
                        Button("Next part") {
                            desk.perform {
                                if reading == nil, let full = try desk.store.block(block.id) { reading = NotebookText(full.body) }
                                reading?.next()
                            }
                        }
                    }
                }.buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(accent.color)
            }
        }
        .onChange(of: desk.store.notebookVersion) { reading = nil }
        .padding(.trailing, 8)
        .padding([.leading, .vertical], code ? 8 : 0)
        .background(code ? Theme.raised : .clear, in: .rect(cornerRadius: Theme.corner))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(editing ? accent.color : code ? Theme.line : .clear))
        .contentShape(.rect).onHover { hovering = $0 }
    }

    private var text: some View {
        let display = reading?.part ?? NotebookText(block.body).part
        return Group {
            if block.kind == .text, !NoteText.isPlain(display) {
                // A box can only be ticked where all of the text is at hand.
                FormattedText(text: display, copy: { desk.model?.copy($0) }, isCut: block.body != display, tick: block.body == display ? { box in desk.perform { try desk.store.editBlock(block.id, body: NoteText.tick(box, in: block.body)) } } : nil)
                    .contentShape(.rect).onTapGesture { desk.edit(.block(block.id)) }
                    .focusable(interactions: .activate).onKeyPress(.return) { desk.edit(.block(block.id)); return .handled }
                    .accessibilityElement(children: .contain).accessibilityAction(named: "Edit") { desk.edit(.block(block.id)) }
            } else { plain(display) }
        }
    }

    private func plain(_ display: String) -> some View {
        Button { desk.edit(.block(block.id)) } label: {
            Group {
                if display.isEmpty { Text(block.kind == .code ? "Code" : "Text").foregroundStyle(Theme.ink3) }
                else if block.kind == .code { CodeSample(text: display, language: CodeKind.Language(rawValue: block.language) ?? .shell).id(display) }
                else { Text(display).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain).multilineTextAlignment(.leading)
    }
}

private struct NotebookEditor: View {
    let desk: NotebookDesk, item: NotebookItem, value: String, prompt: String
    var code = false
    var initial: NotebookText?
    @Environment(\.accent) private var accent
    @State private var text = NotebookText()
    @State private var settled = false
    @FocusState private var focused: Bool

    private var isBlock: Bool { if case .block = item { true } else { false } }

    var body: some View {
        Field(desk.newTitle == item ? value : prompt, text: Binding(get: { text.part }, set: {
            guard $0 != text.part else { return }
            text.replace($0)
            desk.stage(text.whole, for: item)
        }), axis: .vertical)
            .textFieldStyle(.plain).font(code ? Theme.code : Theme.body).focused($focused)
            .keepsText(isBlock ? text.part : "", when: focused)
            .lineLimit((code ? 4 : isBlock ? 3 : 1)...14).takesParagraphs(isBlock, formats: !code).padding(code ? 0 : 6).background(Theme.raised, in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(code ? .clear : focused ? accent.color : Theme.line))
            .onAppear {
                if let draft = desk.model?.unsaved[item.key] { text = NotebookText(draft.text) }
                else if case .block(let id) = item {
                    if !desk.perform({
                        guard let full = try desk.store.block(id) else { throw CheckProblem("That block is no longer here.") }
                        if let initial, initial.whole == full.body { text = initial }
                        else { text = NotebookText(full.body) }
                    }) { desk.finishEditing(item) }
                } else if desk.newTitle != item { text = NotebookText(value) }
            }
            .onSubmit { desk.finishEditing(item) }
            // A name is quickly typed again. A paragraph isn’t, so it stays.
            .onExitCommand { desk.finishEditing(item, cancel: !isBlock) }
            .onChange(of: focused) { if !focused, settled, !Keyboard.isLent { desk.finishEditing(item) } }
            .takesFocus($focused) { settled = true }
            .onDisappear { desk.finishEditing(item) }
        if isBlock {
            HStack {
                if text.hasPrevious { Button("Previous part") { text.previous(); focused = true } }
                if text.hasNext { Button("Next part") { text.next(); focused = true } }
                if !code { FormatMenu() }
                Spacer(minLength: 0)
                Text("⏎ saves, ⇧⏎ starts a new line").font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1).minimumScaleFactor(0.8)
            }.buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(accent.color)
        }
    }
}
