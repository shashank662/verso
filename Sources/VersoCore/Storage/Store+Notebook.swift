import Foundation

private extension NotebookItem {
    var table: String {
        switch self { case .book: "books"; case .chapter: "chapters"; case .page: "pages"; case .block: "blocks" }
    }
    var id: Int {
        switch self { case .book(let id), .chapter(let id), .page(let id), .block(let id): id }
    }
    var parent: (table: String, key: String)? {
        switch self {
        case .book: nil
        case .chapter: ("books", "book_id")
        case .page: ("chapters", "chapter_id")
        case .block: ("pages", "page_id")
        }
    }
}

private extension Row {
    var book: Book { Book(id: int(0), title: text(1), position: int(2), createdAt: date(3)) }
    var chapter: Chapter { Chapter(id: int(0), bookID: int(1), title: text(2), position: int(3)) }
    var page: Page {
        Page(id: int(0), chapterID: int(1), title: text(2), pinned: bool(3), position: int(4), createdAt: date(5), updatedAt: date(6))
    }
    var block: Block {
        Block(id: int(0), pageID: optionalInt(1), kind: Clip.Kind(rawValue: text(2)) ?? .text, body: text(3), language: text(4),
              file: optionalText(5), width: int(6), height: int(7), app: text(8), pinned: bool(9), position: int(10), createdAt: date(11),
              formats: CopyFormats.read(self, at: 12), fileCount: int(15), pinName: text(16), pinKey: text(18), bundleID: text(17))
    }
}

extension Store {
    private static let missing = CheckProblem("That item is no longer here.")
    private static let pageFields = "id, chapter_id, title, pinned, position, created_at, updated_at"
    private static let blockFields = "id, page_id, kind, body, language, file, width, height, app, pinned, position, created_at, rtf, html, addresses, file_count, pin_name, bundle_id, pin_key"

    public func book(_ id: Int) throws -> Book? {
        try db.first("SELECT id, title, position, created_at FROM live_books WHERE id = ?", id) { $0.book }
    }

    public func chapter(_ id: Int) throws -> Chapter? {
        try db.first("SELECT id, book_id, title, position FROM live_chapters WHERE id = ?", id) { $0.chapter }
    }

    public func page(_ id: Int) throws -> Page? {
        try db.first("SELECT \(Self.pageFields) FROM live_pages WHERE id = ?", id) { $0.page }
    }

    public func block(_ id: Int) throws -> Block? {
        try db.first("SELECT \(Self.blockFields) FROM live_blocks WHERE id = ?", id) { $0.block }
    }

    public func books(offset: Int = 0, limit: Int = 100) throws -> [Book] {
        try db.query("SELECT id, title, position, created_at FROM live_books ORDER BY position, id LIMIT ? OFFSET ?",
                     min(200, max(0, limit)), max(0, offset)) { $0.book }
    }

    public func chapters(of book: Int, offset: Int = 0, limit: Int = 100) throws -> [Chapter] {
        try db.query("SELECT id, book_id, title, position FROM live_chapters WHERE book_id = ? ORDER BY position, id LIMIT ? OFFSET ?",
                     book, min(200, max(0, limit)), max(0, offset)) { $0.chapter }
    }

    public func pages(of chapter: Int, offset: Int = 0, limit: Int = 100) throws -> [Page] {
        try db.query("SELECT \(Self.pageFields) FROM live_pages WHERE chapter_id = ? ORDER BY position, id LIMIT ? OFFSET ?",
                     chapter, min(200, max(0, limit)), max(0, offset)) { $0.page }
    }

    public func blocks(of page: Int, offset: Int = 0, limit: Int = 50) throws -> [Block] {
        try db.query("SELECT \(Self.blockFields) FROM live_blocks WHERE page_id = ? ORDER BY position, id LIMIT ? OFFSET ?",
                     page, min(100, max(0, limit)), max(0, offset)) { $0.block }
    }

    /// A long page can contain many megabytes. Only an editor or an explicit “Show all” needs a whole block.
    @concurrent public static func blockPreviews(in home: Home, page: Int, limit: Int, through id: Int?) async throws -> [Block] {
        let db = try Database(reading: home.database.path)
        return try db.query("""
            SELECT id, page_id, kind, substr(body, 1, 4001), language, file, width, height, app, pinned, position, created_at, NULL, NULL, NULL, file_count, pin_name, bundle_id, pin_key
            FROM live_blocks WHERE page_id = ? ORDER BY position, id
            LIMIT max(?, (SELECT count(*) FROM live_blocks WHERE page_id = ? AND
                (position, id) <= (SELECT position, id FROM live_blocks WHERE page_id = ? AND id = ?)))
            """, page, max(0, limit), page, page, id) { $0.block }
    }

    public func pins(offset: Int = 0, limit: Int = 50, previews: Bool = false) throws -> [NotebookPin] {
        let fields = previews ? "id, page_id, kind, substr(body, 1, 220), language, file, width, height, app, pinned, position, created_at, NULL, NULL, NULL, file_count, pin_name, bundle_id, pin_key" : Self.blockFields
        return try db.query("""
            SELECT \(Self.pageFields), NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 0 AS type, updated_at AS stamp FROM live_pages WHERE pinned = 1
            UNION ALL SELECT \(fields), 1, created_at FROM live_blocks WHERE pinned = 1
            ORDER BY stamp DESC, type, id DESC LIMIT ? OFFSET ?
            """, min(100, max(0, limit)), max(0, offset)) { $0.int(19) == 0 ? .page($0.page) : .block($0.block) }
    }

    func changeNotebook<T>(_ body: () throws -> T) throws -> T {
        guard !isReadOnly else { throw CheckProblem("Update Verso to change the notebook.") }
        let value = try db.transaction(body)
        notebookVersion += 1
        return value
    }

    private func title(_ text: String) throws -> String {
        guard text.utf8.count <= 4096 else { throw CheckProblem("Choose a shorter title.") }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw CheckProblem("Give it a title.") }
        return clean
    }

    @discardableResult
    public func addBook(_ name: String, now: Date = .now) throws -> Int {
        try changeNotebook {
            try db.insert("INSERT INTO books (title, position, created_at) SELECT ?, COALESCE(max(position), 0) + 1, ? FROM books",
                          title(name), now)
        }
    }

    @discardableResult
    public func addChapter(_ name: String, to book: Int) throws -> Int {
        try changeNotebook {
            guard try self.book(book) != nil else { throw Self.missing }
            return try db.insert("""
                INSERT INTO chapters (book_id, title, position) SELECT ?, ?, COALESCE(max(position), 0) + 1 FROM chapters WHERE book_id = ?
                """, book, title(name), book)
        }
    }

    @discardableResult
    public func addPage(_ name: String, to chapter: Int, now: Date = .now) throws -> Int {
        try changeNotebook {
            guard try self.chapter(chapter) != nil else { throw Self.missing }
            return try db.insert("""
                INSERT INTO pages (chapter_id, title, position, created_at, updated_at)
                SELECT ?, ?, COALESCE(max(position), 0) + 1, ?, ? FROM pages WHERE chapter_id = ?
                """, chapter, title(name), now, now, chapter)
        }
    }

    @discardableResult
    public func addBlock(to page: Int?, kind: Clip.Kind = .text, body: String, language: String = "", pinned: Bool = false, now: Date = .now) throws -> Int {
        guard kind != .image else { throw CheckProblem("Choose a picture.") }
        return try insertBlock(page, kind, body, language, nil, 0, 0, "", pinned, now)
    }

    func insertBlock(_ page: Int?, _ kind: Clip.Kind, _ body: String, _ language: String, _ file: String?,
                     _ width: Int, _ height: Int, _ app: String, _ pinned: Bool, _ now: Date, needsWords: Bool = false,
                     formats: CopyFormats = .init(), bundleID: String = "", pinName: String = "", pinKey: String = "") throws -> Int {
        guard body.utf8.count <= Clips.textLimit, language.utf8.count <= 256 else { throw CheckProblem("Use a shorter block.") }
        if page == nil, kind != .image, body.allSatisfy(\.isWhitespace) { throw CheckProblem("Write something to pin.") }
        return try changeNotebook {
            if let page { try touch(page, now) }
            return try db.insert("""
                INSERT INTO blocks (page_id, kind, body, language, file, width, height, app, pinned, position, created_at, needs_words,
                                    rtf, html, addresses, file_count, bundle_id, pin_name, pin_key)
                SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, COALESCE(max(position), 0) + 1, ?, ?, ?, ?, ?, ?, ?, ?, ? FROM blocks WHERE page_id IS ?
                """, page, kind.rawValue, body, language, file, width, height, app, pinned || page == nil, now, needsWords, formats.rtf, formats.html,
                formats.addresses(), formats.files.count, bundleID, pinName, pinKey, page)
        }
    }

    private func touch(_ page: Int, _ now: Date) throws {
        guard try self.page(page) != nil else { throw Self.missing }
        try db.run("UPDATE pages SET updated_at = ? WHERE id = ?", now, page)
    }

    public func rename(_ item: NotebookItem, to name: String, now: Date = .now) throws {
        try changeNotebook {
            if case .block = item { throw CheckProblem("Edit the block instead.") }
            let changed = try db.run("UPDATE \(item.table) SET title = ? WHERE id IN (SELECT id FROM live_\(item.table) WHERE id = ?)",
                                     title(name), item.id)
            guard changed == 1 else { throw Self.missing }
            if case .page(let id) = item { try touch(id, now) }
        }
    }

    public func editBlock(_ id: Int, body: String, kind: Clip.Kind? = nil, language: String? = nil, now: Date = .now) throws {
        guard body.utf8.count <= Clips.textLimit, (language?.utf8.count ?? 0) <= 256 else { throw CheckProblem("Use a shorter block.") }
        try changeNotebook {
            guard let block = try block(id), ((kind ?? block.kind) == .image) == (block.file != nil) else { throw Self.missing }
            if block.pageID == nil, block.kind != .image, body.allSatisfy(\.isWhitespace) { throw CheckProblem("Write something to pin.") }
            if body != block.body {
                try db.run("UPDATE blocks SET rtf = x'', html = x'', addresses = x'', file_count = 0 WHERE id = ?", id)
            }
            try db.run("UPDATE blocks SET body = ?, kind = ?, language = ? WHERE id = ?", body, (kind ?? block.kind).rawValue, language ?? block.language, id)
            if let page = block.pageID { try touch(page, now) }
        }
    }

    public func namePin(_ id: Int, _ name: String) throws {
        guard name.utf8.count <= 256, !name.utf8.contains(0) else { throw CheckProblem("Give the pin a shorter name.") }
        try changeNotebook {
            guard try block(id)?.pinned == true else { throw Self.missing }
            try db.run("UPDATE blocks SET pin_name = ? WHERE id = ?", name.trimmingCharacters(in: .whitespacesAndNewlines), id)
        }
    }

    public typealias Shortcuts = [String: (id: Int, label: String)]

    public func shortcuts() throws -> Shortcuts {
        let rows = try db.query("""
            SELECT pin_key, id, substr(coalesce(nullif(pin_name, ''), nullif(body, ''), 'Picture'), 1, 24)
            FROM live_blocks WHERE pin_key <> ''
            """) { ($0.text(0), (id: $0.int(1), label: $0.text(2))) }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    public func setPinKey(_ id: Int, _ key: String) throws {
        try changeNotebook {
            guard key.isEmpty || Block.pinKeys.contains(key) else { throw CheckProblem("Choose another letter.") }
            if let owner = try shortcuts()[key], owner.id != id {
                let title = owner.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                throw CheckProblem("⌘\(key.uppercased()) belongs to “\(title)”. Try another letter.")
            }
            guard try db.run("UPDATE blocks SET pin_key = ? WHERE id IN (SELECT id FROM live_blocks WHERE id = ? AND pinned = 1)", key, id) == 1
            else { throw Self.missing }
        }
    }

    public func setPagePinned(_ id: Int, _ pinned: Bool) throws {
        try changeNotebook {
            guard try page(id) != nil else { throw Self.missing }
            try db.run("UPDATE pages SET pinned = ? WHERE id = ?", pinned, id)
        }
    }

    public func setBlockPinned(_ id: Int, _ pinned: Bool) throws {
        try changeNotebook {
            guard let block = try block(id) else { throw Self.missing }
            guard pinned || block.pageID != nil else { throw CheckProblem("Return this pin to the clipboard.") }
            try db.run("UPDATE blocks SET pinned = ?, pin_name = CASE WHEN ? THEN pin_name ELSE '' END, pin_key = CASE WHEN ? THEN pin_key ELSE '' END WHERE id = ?", pinned, pinned, pinned, id)
        }
    }

    /// The next sibling can be beyond the part of the list on screen.
    public func neighbour(of item: NotebookItem, following: Bool) throws -> NotebookItem? {
        let sameParent = item.parent.map { "AND sibling.\($0.key) IS current.\($0.key)" } ?? ""
        let order = following ? "ASC" : "DESC"
        let id = try db.first("""
            SELECT sibling.id FROM live_\(item.table) current JOIN live_\(item.table) sibling
            ON (sibling.position, sibling.id) \(following ? ">" : "<") (current.position, current.id) \(sameParent)
            WHERE current.id = ? ORDER BY sibling.position \(order), sibling.id \(order) LIMIT 1
            """, item.id) { $0.int(0) }
        guard let id else { return nil }
        switch item {
        case .book: return .book(id)
        case .chapter: return .chapter(id)
        case .page: return .page(id)
        case .block: return .block(id)
        }
    }

    /// Pass a new parent to file it elsewhere. Without one, reorder it among its siblings.
    public func move(_ item: NotebookItem, to parent: Int? = nil, before next: Int? = nil, now: Date = .now) throws {
        try changeNotebook {
            let key = item.parent?.key ?? "NULL"
            guard let old = try db.first("SELECT \(key) FROM live_\(item.table) WHERE id = ?", item.id, map: { $0.optionalInt(0) }) else { throw Self.missing }
            let target = parent ?? old
            if let parent {
                guard let relation = item.parent, try db.first("SELECT 1 FROM live_\(relation.table) WHERE id = ?", parent,
                                                             map: { $0.bool(0) }) == true else { throw Self.missing }
            }
            let position: Int
            if let next {
                guard next != item.id, let value = try db.first("SELECT position FROM live_\(item.table) WHERE id = ? AND \(key) IS ?",
                                                               next, target, map: { $0.int(0) }) else { throw Self.missing }
                position = value
                try db.run("UPDATE \(item.table) SET position = position + 1 WHERE \(key) IS ? AND position >= ?", target, position)
            } else {
                position = try db.first("SELECT COALESCE(max(position), 0) + 1 FROM \(item.table) WHERE \(key) IS ?", target) { $0.int(0) } ?? 1
            }
            if let relation = item.parent {
                try db.run("UPDATE \(item.table) SET \(relation.key) = ?, position = ? WHERE id = ?", target, position, item.id)
            } else {
                try db.run("UPDATE books SET position = ? WHERE id = ?", position, item.id)
            }
            if case .block = item {
                if let old { try touch(old, now) }
                if let target, old != target { try touch(target, now) }
            }
        }
    }

    public func delete(_ item: NotebookItem, now: Date = .now) throws {
        try changeNotebook {
            if case .block(let id) = item, let page = try block(id)?.pageID { try touch(page, now) }
            guard try db.run("UPDATE \(item.table) SET deleted_at = ? WHERE id IN (SELECT id FROM live_\(item.table) WHERE id = ?)",
                             now, item.id) == 1 else { throw Self.missing }
        }
    }

    public func restore(_ item: NotebookItem, now: Date = .now) throws {
        try changeNotebook {
            guard try db.run("UPDATE \(item.table) SET deleted_at = NULL WHERE id = ? AND deleted_at IS NOT NULL", item.id) == 1,
                  try db.first("SELECT 1 FROM live_\(item.table) WHERE id = ?", item.id, map: { $0.bool(0) }) == true else { throw Self.missing }
            if case .block(let id) = item, let page = try block(id)?.pageID { try touch(page, now) }
        }
    }
}
