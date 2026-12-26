import AppKit
import VersoCore

extension NotebookItem {
    var key: String { "notebook-\(self)" }
    var number: Int {
        switch self { case .book(let id), .chapter(let id), .page(let id), .block(let id): id }
    }
    var label: String {
        switch self { case .book: "Book"; case .chapter: "Chapter"; case .page: "Page"; case .block: "Block" }
    }
}

extension NotebookPin {
    var menuTitle: String {
        switch self {
        case .page(let page): return "Open " + String(page.title.prefix(54)).oneLine
        case .block(let block):
            if block.kind == .image { return "Picture, \(block.width) × \(block.height)" }
            return String(block.body.prefix(60)).oneLine
        }
    }
}

extension String {
    var oneLine: String {
        replacingOccurrences(of: "\\\r\n", with: " ").replacingOccurrences(of: "\\\n", with: " ")
            .replacingOccurrences(of: "\\\r", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension NotebookDesk {
    func dismissOverlays() {
        preview = nil
        destination = nil
        clearing = false
    }

    func open(_ item: NotebookItem) throws {
        let missing = CheckProblem("That item is no longer here.")
        let book: Int, chapter: Int?, page: Int?
        switch item {
        case .book(let id):
            guard try store.book(id) != nil else { throw missing }
            (book, chapter, page) = (id, nil, nil)
        case .chapter(let id):
            guard let parent = try store.chapter(id) else { throw missing }
            (book, chapter, page) = (parent.bookID, id, nil)
        case .block, .page:
            let id: Int
            if case .block(let key) = item {
                guard let owner = try store.block(key)?.pageID else { throw missing }
                id = owner
            } else { id = item.number }
            guard let p = try store.page(id), let c = try store.chapter(p.chapterID) else { throw missing }
            (book, chapter, page) = (c.bookID, c.id, id)
        }
        guard finishEditing() else { return }
        dismissOverlays()
        (bookID, chapterID, pageID) = (book, chapter, page)
        inBooks = true
        query = ""
        if case .block = item { reveal = item } else { reveal = nil }
        if model?.tab != .notebook || model?.isSearching == true { model?.show(.notebook) }
    }

    func newBook() {
        guard finishEditing() else { return }
        perform {
            let id = try store.addBook("New book")
            try open(.book(id))
            editing = .book(id)
        }
    }

    func newChapter(_ book: Int) {
        guard finishEditing() else { return }
        perform {
            let id = try store.addChapter("New chapter", to: book)
            try open(.chapter(id))
            editing = .chapter(id)
        }
    }

    /// The very first copy can be filed without setting up a whole book first.
    func newPage(in chapter: Int?, book: Int?, name: String = "New page") throws -> Int {
        let parent: Int
        if let chapter { parent = chapter }
        else {
            let book = try book ?? store.books(limit: 1).first?.id ?? store.addBook("My notebook")
            parent = try store.chapters(of: book, limit: 1).first?.id ?? store.addChapter("Notes", to: book)
        }
        let id = try store.addPage(name, to: parent)
        try open(.page(id))
        editing = .page(id)
        return id
    }

    func add(to page: Int, code: Bool) {
        guard finishEditing() else { return }
        perform {
            let id = try store.addBlock(to: page, kind: code ? .code : .text, body: "", language: code ? "shell" : "")
            editing = .block(id)
            reveal = .block(id)
        }
    }

    func edit(_ item: NotebookItem) {
        if finishEditing() { editing = item }
    }

    func stage(_ text: String, for item: NotebookItem) {
        model?.unsaved[item.key] = .init(text: text) { [weak self] in
            guard let self else { return false }
            return perform {
                if case .block(let id) = item { try store.editBlock(id, body: text) }
                else { try store.rename(item, to: text) }
            }
        }
    }

    @discardableResult func finishEditing(_ item: NotebookItem? = nil, cancel: Bool = false) -> Bool {
        guard let current = editing, item == nil || item == current else { return true }
        if cancel { model?.unsaved[current.key] = nil }
        else if model?.commit(current.key) == false { return false }
        editing = nil
        return true
    }

    func remove(_ item: NotebookItem) {
        guard finishEditing() else { return }
        perform {
            try store.delete(item)
            model?.say("\(item.label) deleted") { [weak self] in
                guard let self else { return }
                perform { try store.restore(item) }
            }
        }
    }

    func removeCopy(_ id: Int) async throws {
        guard let clips else { return }
        try await clips.delete(id)
        model?.say("Copy deleted", undoTime: .seconds(Clips.undoSeconds)) { [weak self] in
            self?.undoing = Task { [weak self] in
                do { if try await !clips.undoDelete(id) { self?.model?.say("That copy has expired") } }
                catch { self?.report(error) }
            }
        }
    }

    func file(_ id: NotebookHit.ID, to page: Int?) async throws {
        switch id {
        case .clip(let key):
            guard let clips, let copy = try await clips.clip(key) else { throw CheckProblem("That copy is no longer here.") }
            try await store.file(copy, from: clips, to: page)
            if copy.needsWords { readPictures() }
        case .item(.block(let key)):
            if let page { try store.move(.block(key), to: page) }
            else if let clips { try await store.unpin(key, into: clips); readPictures() }
            else { throw CheckProblem("Open the clipboard and try again.") }
        default: return
        }
        if destination == id { destination = nil }
        model?.say(page == nil ? (id.isClip ? "Pinned" : "Unpinned") : "Added to the page")
    }

    func move(_ item: NotebookItem, by step: Int, among siblings: [NotebookItem]) {
        guard let i = siblings.firstIndex(of: item), siblings.indices.contains(i + step) else { return }
        let before = step < 0 ? i - 1 : i + 2
        perform { try store.move(item, before: siblings.indices.contains(before) ? siblings[before].number : nil) }
    }

    func beginDrag(_ item: NotebookItem) -> String {
        let token = UUID().uuidString
        drag = (token, item)
        return token
    }

    func drop(_ token: String, on target: NotebookItem, parent: Int?) -> Bool {
        guard let drag, drag.token == token, drag.item != target else { return false }
        self.drag = nil
        if case .page = drag.item, case .chapter(let id) = target {
            return perform { try store.move(drag.item, to: id) }
        }
        guard drag.item.label == target.label else { return false }
        return perform { try store.move(drag.item, to: parent, before: target.number) }
    }

    func choose(for page: Int? = nil) {
        guard let model, !model.isChoosing else { return }
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = page == nil ? [.applicationBundle] : [.png, .jpeg, .tiff, .heic]
        model.isChoosing = true
        model.presentPicker(dialog) { [weak self, weak model] response in
            defer { model?.isChoosing = false }
            guard let self, response == .OK, let url = dialog.url else { return }
            if let page { addPicture(url, to: page) }
            else if let id = Bundle(url: url)?.bundleIdentifier { exclude(id, name: url.deletingPathExtension().lastPathComponent) }
            else { model?.say("Choose an app with a bundle identifier") }
        }
    }

    func addPicture(_ url: URL?, to page: Int) {
        run { [self] in
            let decoded = if let url { await Self.decode(url, nil) } else { await watch.picture(excluding: options.ids) }
            guard let copy = decoded, let picture = copy.picture,
                  let width = copy.width, let height = copy.height else {
                throw CheckProblem("Choose a PNG, JPEG, TIFF or HEIC picture up to 25 MB.")
            }
            let id = try await store.addPicture(picture, width: width, height: height, to: page, needsWords: options.readsPictures)
            readPictures()
            if pageID == page { reveal = .block(id) }
            model?.say("Picture added")
        }
    }

    @concurrent static func decode(_ url: URL?, _ pasted: Data?) async -> Copied? {
        if let pasted { return Copied(picture: pasted) }
        guard let url, url.isFileURL else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let limit = ["tiff", "tif"].contains(url.pathExtension.lowercased()) ? Copied.tiffLimit : Copied.pictureLimit
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit,
              let data = try? file.read(upToCount: limit + 1), data.count == info.st_size else { return nil }
        return Copied(picture: data)
    }
}

extension NotebookHit.ID {
    var isClip: Bool { if case .clip = self { true } else { false } }
}

extension NotebookDesk {
    func language(_ choice: CodeKind.Language?, for id: Int) {
        guard finishEditing() else { return }
        perform {
            guard let block = try store.block(id) else { throw CheckProblem("That block is no longer here.") }
            try store.editBlock(id, body: block.body, kind: choice == nil ? .text : .code, language: choice?.rawValue ?? "")
        }
    }
}
