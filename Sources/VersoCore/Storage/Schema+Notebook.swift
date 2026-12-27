import Foundation

extension Schema {
    static let notebook = """
        CREATE TABLE books (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            position INTEGER NOT NULL,
            created_at REAL NOT NULL,
            deleted_at REAL
        );
        CREATE INDEX books_in_order ON books (position) WHERE deleted_at IS NULL;
        CREATE TABLE chapters (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            book_id INTEGER NOT NULL REFERENCES books ON DELETE CASCADE,
            title TEXT NOT NULL,
            position INTEGER NOT NULL,
            deleted_at REAL
        );
        CREATE INDEX chapters_in_book ON chapters (book_id, position);
        CREATE TABLE pages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            chapter_id INTEGER NOT NULL REFERENCES chapters ON DELETE CASCADE,
            title TEXT NOT NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            position INTEGER NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            deleted_at REAL
        );
        CREATE INDEX pages_in_chapter ON pages (chapter_id, position);
        CREATE INDEX pinned_pages ON pages (updated_at DESC) WHERE pinned = 1 AND deleted_at IS NULL;
        CREATE TABLE blocks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            page_id INTEGER REFERENCES pages ON DELETE CASCADE,
            kind TEXT NOT NULL CHECK (kind IN ('text','code','link','image')),
            body TEXT NOT NULL,
            language TEXT NOT NULL DEFAULT '',
            file TEXT UNIQUE,
            needs_words INTEGER NOT NULL DEFAULT 0,
            width INTEGER NOT NULL DEFAULT 0,
            height INTEGER NOT NULL DEFAULT 0,
            app TEXT NOT NULL DEFAULT '',
            pinned INTEGER NOT NULL DEFAULT 0,
            position INTEGER NOT NULL,
            created_at REAL NOT NULL,
            deleted_at REAL,
            CHECK (page_id IS NOT NULL OR pinned = 1),
            CHECK ((kind = 'image') = (file IS NOT NULL))
        );
        CREATE INDEX unread_blocks ON blocks(id) WHERE needs_words = 1;
        CREATE INDEX blocks_on_page ON blocks (page_id, position);
        CREATE INDEX pinned_blocks ON blocks (created_at DESC) WHERE pinned = 1 AND deleted_at IS NULL;

        -- Each deletion belongs only to its own row. Undoing a chapter mustn't bring back a page deleted earlier.
        CREATE VIEW live_books AS SELECT * FROM books WHERE deleted_at IS NULL;
        CREATE VIEW live_chapters AS SELECT c.* FROM chapters c JOIN live_books b ON b.id = c.book_id WHERE c.deleted_at IS NULL;
        CREATE VIEW live_pages AS SELECT p.* FROM pages p JOIN live_chapters c ON c.id = p.chapter_id WHERE p.deleted_at IS NULL;
        CREATE VIEW live_blocks AS SELECT * FROM blocks WHERE deleted_at IS NULL
            AND (page_id IS NULL OR EXISTS (SELECT 1 FROM live_pages WHERE id = blocks.page_id));

        CREATE VIRTUAL TABLE notebook USING fts5(text, parts, info, pinned UNINDEXED, stamp UNINDEXED,
            tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3');
        CREATE VIRTUAL TABLE notebook_words USING fts5vocab(notebook, 'row');
        CREATE VIRTUAL TABLE search_words USING fts5vocab(search, 'row');
        \(index("books", 0, "title", stamp: "created_at", children: "chapters", key: "book_id"))
        \(index("chapters", 1, "title", children: "pages", key: "chapter_id"))
        \(index("pages", 2, "title", stamp: "updated_at", children: "blocks", key: "page_id"))
        \(index("blocks", 3, "body", stamp: "created_at"))
        """

    static let clipboardWindow = """
        \(CopyFormats.migration("blocks"))
        ALTER TABLE blocks ADD COLUMN pin_name TEXT NOT NULL DEFAULT '';
        ALTER TABLE blocks ADD COLUMN bundle_id TEXT NOT NULL DEFAULT '';
        DROP TRIGGER blocks_added;
        DROP TRIGGER blocks_edited;
        DROP TRIGGER blocks_removed;
        \(index("blocks", 3, "body", stamp: "created_at", names: true))
        """

    static let pinKeys = """
        ALTER TABLE blocks ADD COLUMN pin_key TEXT NOT NULL DEFAULT ''
            CHECK (pin_key = '' OR (pinned = 1 AND pin_key IN ('\(Block.pinKeys.joined(separator: "','"))')));
        CREATE UNIQUE INDEX pin_keys ON blocks(pin_key) WHERE pin_key <> '';

        -- A parent deletion also touches deleted_at. Keep the old letter for Undo, without reserving it.
        ALTER TABLE blocks ADD COLUMN saved_pin_key TEXT NOT NULL DEFAULT '';
        CREATE TRIGGER hide_pin_key AFTER UPDATE OF deleted_at ON blocks
        WHEN new.pin_key <> '' AND NOT EXISTS (SELECT 1 FROM live_blocks WHERE id = new.id) BEGIN
            UPDATE blocks SET saved_pin_key = pin_key, pin_key = '' WHERE id = new.id;
        END;
        CREATE TRIGGER restore_pin_key AFTER UPDATE OF deleted_at ON blocks
        WHEN new.saved_pin_key <> '' AND EXISTS (SELECT 1 FROM live_blocks WHERE id = new.id) BEGIN
            UPDATE blocks SET pin_key = CASE WHEN EXISTS (SELECT 1 FROM blocks WHERE pin_key = new.saved_pin_key AND pin_key <> '')
                THEN '' ELSE saved_pin_key END, saved_pin_key = '' WHERE id = new.id;
        END;
        """

    /// Refresh the words of a whole branch only when it disappears or comes back.
    private static func index(_ table: String, _ tag: Int, _ text: String, stamp: String = "0", children: String = "", key: String = "", names: Bool = false) -> String {
        let info = names ? "language || ' ' || app || ' ' || pin_name || ' ' || code_parts(pin_name)" :
            tag == 3 ? "language || ' ' || app" : "''"
        let pinned = tag >= 2 ? "pinned" : "0"
        let add = """
            INSERT INTO notebook (rowid, text, parts, info, pinned, stamp)
            SELECT id * 4 + \(tag), \(text), code_parts(\(text)), \(info), \(pinned), \(stamp)
            FROM live_\(table) WHERE id = new.id;
            """
        let remove = "DELETE FROM notebook WHERE rowid = old.id * 4 + \(tag);"
        let edits = ["title", "title, book_id", "title, chapter_id, pinned, updated_at", "body, language, app, page_id, pinned"][tag] + (names ? ", pin_name" : "")
        let cascade = children.isEmpty ? "" : """
            CREATE TRIGGER \(table)_visibility AFTER UPDATE OF deleted_at ON \(table) BEGIN
                UPDATE \(children) SET deleted_at = deleted_at WHERE \(key) = new.id AND deleted_at IS NULL;
            END;
            """
        return """
            CREATE TRIGGER \(table)_added AFTER INSERT ON \(table) BEGIN \(add) END;
            CREATE TRIGGER \(table)_edited AFTER UPDATE OF deleted_at, \(edits) ON \(table) BEGIN \(remove) \(add) END;
            CREATE TRIGGER \(table)_removed AFTER DELETE ON \(table) BEGIN \(remove) END;
            \(cascade)
            """
    }
}
