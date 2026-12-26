import Foundation

/// One read for the sidebar, including chapters that have no pages yet.
public struct ChapterEntry: Sendable {
    public let chapter: Chapter
    public let page: Page?
}

public struct PageChoice: Identifiable, Sendable {
    public let id: Int
    public let title, book, chapter: String
}

extension Store {
    @concurrent public static func contents(in home: Home, book: Int, offset: Int) async throws -> [ChapterEntry] {
        let db = try Database(reading: home.database.path)
        return try db.query("""
            SELECT c.id, c.title, c.position, p.id, p.title, p.pinned, p.position, p.created_at, p.updated_at
            FROM live_chapters c LEFT JOIN pages p ON p.chapter_id = c.id AND p.deleted_at IS NULL
            WHERE c.book_id = ? ORDER BY c.position, c.id, p.position, p.id LIMIT 100 OFFSET ?
            """, book, max(0, offset)) { r in
            let chapter = Chapter(id: r.int(0), bookID: book, title: r.text(1), position: r.int(2))
            let page = r.optionalInt(3).map { Page(id: $0, chapterID: chapter.id, title: r.text(4), pinned: r.bool(5),
                                                  position: r.int(6), createdAt: r.date(7), updatedAt: r.date(8)) }
            return ChapterEntry(chapter: chapter, page: page)
        }
    }

    /// A page well down in the book can still be one of the last few used.
    @concurrent public static func destinations(in home: Home, matching text: String, offset: Int = 0) async throws -> [PageChoice] {
        guard text.utf8.count <= 512 else { throw CheckProblem("Search for a few words at a time.") }
        let db = try Database(reading: home.database.path)
        let query = SearchIndex.query(words(text), [:])
        return try db.query("""
            SELECT p.id, p.title, b.title, c.title FROM live_pages p
            JOIN chapters c ON c.id = p.chapter_id JOIN books b ON b.id = c.book_id
            WHERE ? IS NULL OR p.id IN (SELECT rowid / 4 FROM notebook WHERE notebook MATCH ? AND rowid % 4 = 2)
            ORDER BY p.updated_at DESC, p.id DESC LIMIT 30 OFFSET ?
            """, query, query, max(0, offset)) { PageChoice(id: $0.int(0), title: $0.text(1), book: $0.text(2), chapter: $0.text(3)) }
    }

    /// Resolve a whole search page in one join. Never look up a parent once for every row.
    @concurrent public static func locations(in home: Home, of items: [NotebookItem]) async throws -> [NotebookItem: String] {
        guard !items.isEmpty else { return [:] }
        let wanted = Array(items.prefix(200))
        var values: [any SQLBindable] = []
        for (i, item) in wanted.enumerated() {
            let book: Int?, chapter: Int?, page: Int?, block: Int?
            switch item {
            case .book(let id): (book, chapter, page, block) = (id, nil, nil, nil)
            case .chapter(let id): (book, chapter, page, block) = (nil, id, nil, nil)
            case .page(let id): (book, chapter, page, block) = (nil, nil, id, nil)
            case .block(let id): (book, chapter, page, block) = (nil, nil, nil, id)
            }
            values += [i, book, chapter, page, block] as [any SQLBindable]
        }
        let rows = Array(repeating: "(?,?,?,?,?)", count: wanted.count).joined(separator: ",")
        let db = try Database(reading: home.database.path)
        let places = try db.query("""
            WITH wanted(i, book, chapter, page, block) AS (VALUES \(rows))
            SELECT w.i, b.title, c.title FROM wanted w
            LEFT JOIN blocks t ON t.id = w.block LEFT JOIN pages p ON p.id = coalesce(w.page, t.page_id)
            LEFT JOIN chapters c ON c.id = coalesce(w.chapter, p.chapter_id)
            LEFT JOIN books b ON b.id = coalesce(w.book, c.book_id)
            """, with: values) { r in
            (wanted[r.int(0)], [r.optionalText(1), r.optionalText(2)].compactMap { $0 }.joined(separator: ", "))
        }
        return Dictionary(places, uniquingKeysWith: { first, _ in first })
    }
}
