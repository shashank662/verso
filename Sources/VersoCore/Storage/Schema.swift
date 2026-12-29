import Foundation

/// Every change to the database layout, in order. Append to the list; never edit an entry that has shipped.
enum Schema {
    static let migrations: [String] = [
        """
        -- AUTOINCREMENT, because an id must never come back: the history, notifications and access tokens refer to
        -- items by id and outlive them.
        CREATE TABLE ideas (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            body TEXT NOT NULL DEFAULT '',
            audio_file TEXT,
            duration REAL NOT NULL DEFAULT 0,
            peaks BLOB NOT NULL DEFAULT x'',
            transcript TEXT NOT NULL DEFAULT 'none',
            pinned INTEGER NOT NULL DEFAULT 0,
            labels TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL,
            done_at REAL,
            deleted_at REAL
        );
        CREATE INDEX ideas_by_date ON ideas (pinned DESC, created_at DESC) WHERE deleted_at IS NULL AND done_at IS NULL;

        CREATE TABLE projects (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            key TEXT NOT NULL UNIQUE COLLATE NOCASE,
            name TEXT NOT NULL,
            next_number INTEGER NOT NULL DEFAULT 1,
            position REAL NOT NULL DEFAULT 0
        );
        CREATE TABLE columns (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL REFERENCES projects ON DELETE CASCADE,
            name TEXT NOT NULL,
            position REAL NOT NULL,
            is_done INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE issues (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL REFERENCES projects ON DELETE CASCADE,
            number INTEGER NOT NULL,
            title TEXT NOT NULL,
            details TEXT NOT NULL DEFAULT '',
            kind TEXT NOT NULL DEFAULT 'task',
            priority INTEGER NOT NULL DEFAULT 1,
            column_id INTEGER NOT NULL REFERENCES columns,
            position REAL NOT NULL,
            labels TEXT NOT NULL DEFAULT '',
            due TEXT,
            created_at REAL NOT NULL,
            completed_at REAL,
            deleted_at REAL,
            UNIQUE (project_id, number)
        );
        CREATE INDEX issues_on_board ON issues (project_id, column_id, position) WHERE deleted_at IS NULL;
        CREATE TABLE steps (
            id INTEGER PRIMARY KEY,
            issue_id INTEGER NOT NULL REFERENCES issues ON DELETE CASCADE,
            title TEXT NOT NULL,
            done INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX steps_by_issue ON steps (issue_id);
        CREATE TABLE activity (
            id INTEGER PRIMARY KEY,
            issue_id INTEGER NOT NULL REFERENCES issues ON DELETE CASCADE,
            kind TEXT NOT NULL,
            body TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        CREATE INDEX activity_by_issue ON activity (issue_id, created_at);

        CREATE TABLE reminders (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            due TEXT,
            repeats TEXT NOT NULL DEFAULT 'never',
            labels TEXT NOT NULL DEFAULT '',
            snoozed_until REAL,
            issue_id INTEGER REFERENCES issues ON DELETE CASCADE,
            created_at REAL NOT NULL,
            completed_at REAL,
            deleted_at REAL
        );

        CREATE TABLE watches (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            source TEXT NOT NULL,
            rule TEXT NOT NULL,
            every REAL NOT NULL,
            labels TEXT NOT NULL DEFAULT '',
            paused INTEGER NOT NULL DEFAULT 0,
            muted_until REAL,
            state TEXT NOT NULL DEFAULT '{}',
            checked_at REAL,
            next_check_at REAL
        );
        -- The full text last seen, kept apart so that saving an ordinary check stays tiny.
        CREATE TABLE watch_texts (watch_id INTEGER PRIMARY KEY REFERENCES watches ON DELETE CASCADE, body TEXT NOT NULL);
        CREATE TABLE samples (
            watch_id INTEGER NOT NULL REFERENCES watches ON DELETE CASCADE,
            at REAL NOT NULL,
            value REAL NOT NULL,
            PRIMARY KEY (watch_id, at)
        ) WITHOUT ROWID;
        CREATE TABLE alerts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            watch_id INTEGER REFERENCES watches ON DELETE CASCADE,
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            details TEXT NOT NULL DEFAULT '[]',
            link TEXT,
            level TEXT NOT NULL DEFAULT 'info',
            created_at REAL NOT NULL,
            seen INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX alerts_by_date ON alerts (created_at DESC);

        -- Everything ever ticked off. Holds its own copy of the wording, so an entry outlives whatever it came from.
        -- Nothing in the app removes rows from here except the user.
        CREATE TABLE history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            item_id INTEGER NOT NULL,
            title TEXT NOT NULL,
            tag TEXT NOT NULL DEFAULT '',
            labels TEXT NOT NULL DEFAULT '',
            origin TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL,
            done_at REAL NOT NULL
        );
        CREATE INDEX history_by_date ON history (done_at DESC, id DESC);
        CREATE INDEX history_by_item ON history (kind, item_id);

        CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE received (event_id TEXT PRIMARY KEY, at REAL NOT NULL) WITHOUT ROWID;

        -- Full-text index over everything written down. The row id is id * 4 + type, so each entry is found directly.
        CREATE VIRTUAL TABLE search USING fts5(title, body, tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3');

        CREATE TRIGGER ideas_added AFTER INSERT ON ideas BEGIN
            INSERT INTO search (rowid, title, body) VALUES (new.id * 4, new.body, new.labels);
        END;
        CREATE TRIGGER ideas_edited AFTER UPDATE OF body, labels, deleted_at ON ideas BEGIN
            DELETE FROM search WHERE rowid = old.id * 4;
            INSERT INTO search (rowid, title, body) SELECT new.id * 4, new.body, new.labels WHERE new.deleted_at IS NULL;
        END;
        CREATE TRIGGER ideas_removed AFTER DELETE ON ideas BEGIN DELETE FROM search WHERE rowid = old.id * 4; END;

        CREATE TRIGGER issues_added AFTER INSERT ON issues BEGIN
            INSERT INTO search (rowid, title, body) VALUES (new.id * 4 + 1, new.title, new.details || ' ' || new.labels);
        END;
        CREATE TRIGGER issues_edited AFTER UPDATE OF title, details, labels, deleted_at ON issues BEGIN
            DELETE FROM search WHERE rowid = old.id * 4 + 1;
            INSERT INTO search (rowid, title, body) SELECT new.id * 4 + 1, new.title, new.details || ' ' || new.labels WHERE new.deleted_at IS NULL;
        END;
        CREATE TRIGGER issues_removed AFTER DELETE ON issues BEGIN DELETE FROM search WHERE rowid = old.id * 4 + 1; END;

        CREATE TRIGGER reminders_added AFTER INSERT ON reminders BEGIN
            INSERT INTO search (rowid, title, body) VALUES (new.id * 4 + 2, new.title, new.notes || ' ' || new.labels);
        END;
        CREATE TRIGGER reminders_edited AFTER UPDATE OF title, notes, labels, deleted_at ON reminders BEGIN
            DELETE FROM search WHERE rowid = old.id * 4 + 2;
            INSERT INTO search (rowid, title, body) SELECT new.id * 4 + 2, new.title, new.notes || ' ' || new.labels WHERE new.deleted_at IS NULL;
        END;
        CREATE TRIGGER reminders_removed AFTER DELETE ON reminders BEGIN DELETE FROM search WHERE rowid = old.id * 4 + 2; END;

        CREATE TRIGGER history_added AFTER INSERT ON history BEGIN
            INSERT INTO search (rowid, title, body) VALUES (new.id * 4 + 3, new.title, new.tag || ' ' || new.labels);
        END;
        CREATE TRIGGER history_edited AFTER UPDATE OF title, labels ON history BEGIN
            DELETE FROM search WHERE rowid = old.id * 4 + 3;
            INSERT INTO search (rowid, title, body) VALUES (new.id * 4 + 3, new.title, new.tag || ' ' || new.labels);
        END;
        CREATE TRIGGER history_removed AFTER DELETE ON history BEGIN DELETE FROM search WHERE rowid = old.id * 4 + 3; END;
        """,
        """
        -- Which request headers it needs. They are in the Keychain, and this number goes up with every change. 0 means none.
        ALTER TABLE watches ADD COLUMN header_version INTEGER NOT NULL DEFAULT 0;
        UPDATE watches SET header_version = 1 WHERE source LIKE '{"gitlab"%';
        """,
        """
        -- What it leaves to do, such as the next steps of a meeting, and which task each of them became.
        ALTER TABLE alerts ADD COLUMN todos TEXT NOT NULL DEFAULT '[]';
        """,
        """
        -- What was asked, and what came back. A chat also lives on in the tool it belongs to, under `session`.
        CREATE TABLE chats (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            assistant TEXT NOT NULL,
            session TEXT NOT NULL DEFAULT '',
            place TEXT NOT NULL DEFAULT '',
            link TEXT NOT NULL DEFAULT '',
            title TEXT NOT NULL,
            unread INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            deleted_at REAL
        );
        CREATE TABLE messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            chat_id INTEGER NOT NULL REFERENCES chats (id) ON DELETE CASCADE,
            is_mine INTEGER NOT NULL,
            body TEXT NOT NULL,
            state TEXT NOT NULL DEFAULT 'done',
            problem TEXT NOT NULL DEFAULT '',
            run TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL
        );
        CREATE INDEX messages_by_chat ON messages (chat_id, id);
        """,
        """
        -- At first, Eid was only celebrated by whoever added it. Now everybody starts with all days, and whoever was here before
        -- keeps it as it was.
        INSERT OR IGNORE INTO settings (key, value) SELECT 'days.skipped', '["eid"]' WHERE EXISTS (SELECT 1 FROM settings WHERE key = 'welcomed');
        """,
        """
        -- Who is on a task: a plain name, or nothing. The history keeps its own copy, as it does of the wording.
        ALTER TABLE issues ADD COLUMN person TEXT NOT NULL DEFAULT '';
        ALTER TABLE history ADD COLUMN person TEXT NOT NULL DEFAULT '';
        -- To list everybody without reading all tasks. Empty for as long as nobody uses it.
        CREATE INDEX issues_by_person ON issues (person, deleted_at) WHERE person <> '';
        CREATE INDEX history_by_person ON history (person) WHERE person <> '';
        """,
        """
        -- Kept until the file is gone, so recovery never brings a discarded recording back.
        CREATE TABLE discarded_recordings (file TEXT PRIMARY KEY) WITHOUT ROWID;
        """,
        """
        ALTER TABLE watches ADD COLUMN deleted_at REAL;
        CREATE INDEX messages_running ON messages (id) WHERE state = 'running';
        CREATE INDEX messages_named ON messages (run) WHERE run <> '';

        -- One search can span the title, a step and a note. Leave automatic changes and names out.
        CREATE VIEW task_words AS
            SELECT id, title, details || ' ' || labels || ' ' ||
                COALESCE((SELECT group_concat(title, ' ') FROM steps WHERE issue_id = issues.id), '') || ' ' ||
                COALESCE((SELECT group_concat(body, ' ') FROM activity WHERE issue_id = issues.id AND kind = 'comment'), '') AS body
            FROM issues WHERE deleted_at IS NULL;
        DROP TRIGGER issues_edited;
        CREATE TRIGGER issues_edited AFTER UPDATE OF title, details, labels, deleted_at ON issues BEGIN
            DELETE FROM search WHERE rowid = old.id * 4 + 1;
            INSERT INTO search (rowid, title, body) SELECT id * 4 + 1, title, body FROM task_words WHERE id = new.id;
        END;
        -- Touch the task to refresh its words, including those written before this update.
        CREATE TRIGGER steps_added AFTER INSERT ON steps BEGIN
            UPDATE issues SET details = details WHERE id = new.issue_id;
        END;
        CREATE TRIGGER steps_removed AFTER DELETE ON steps BEGIN
            UPDATE issues SET details = details WHERE id = old.issue_id;
        END;
        CREATE TRIGGER notes_added AFTER INSERT ON activity WHEN new.kind = 'comment' BEGIN
            UPDATE issues SET details = details WHERE id = new.issue_id;
        END;
        UPDATE issues SET details = details WHERE deleted_at IS NULL AND id IN
            (SELECT issue_id FROM steps UNION SELECT issue_id FROM activity WHERE kind = 'comment');
        """,
        """
        -- Older alerts may still be waiting for an answer. Only new ones are known to have been quiet.
        ALTER TABLE alerts ADD COLUMN silent INTEGER NOT NULL DEFAULT 0;
        CREATE INDEX alerts_by_watch_date ON alerts (watch_id, created_at DESC, id DESC);
        CREATE INDEX alerts_waiting ON alerts (created_at DESC, id DESC) WHERE seen = 0 AND silent = 0;
        """,
        notebook,
        clipboardWindow,
        pinKeys
    ]

    static func version(_ db: Database) throws -> Int {
        // Not `db.version`, which takes a read that failed for a new database.
        guard let current = try db.first("PRAGMA user_version", map: { $0.int(0) }), current >= 0 else {
            throw DatabaseError(code: 1, message: "The database version is invalid.", isPlain: true)
        }
        if current == 0, try db.first("SELECT 1 FROM sqlite_schema LIMIT 1", map: { $0.int(0) }) != nil {
            throw DatabaseError(code: 1, message: "The database has no version. It was left in place.", isPlain: true)
        }
        return current
    }

    /// Copy only the tables this version created, in their original layout. A scan must not rely on
    /// any of the old indexes. The sequence numbers also matter: retired ids must never be reused.
    static func rebuild(_ version: Int, from original: String, to path: String) throws {
        let db = try Database(opening: path)
        defer { db.close() }
        try db.execute("PRAGMA fullfsync = ON; PRAGMA foreign_keys = OFF")
        try db.transaction {
            for step in migrations.prefix(version) { try db.execute(step) }
            try db.execute("PRAGMA user_version = \(version)")
            try db.run("ATTACH DATABASE ? AS damaged", db.address(of: original))
            func tables(_ schema: String) throws -> [String] {
                try db.query("""
                    SELECT name FROM pragma_table_list WHERE schema = ? AND type = 'table'
                    AND (name NOT LIKE 'sqlite_%' OR name = 'sqlite_sequence') ORDER BY name = 'activity', name
                    """, schema) { $0.text(0) }
            }
            let expected = try tables("main")
            guard try tables("damaged") == expected else { throw DatabaseError(code: 11, message: "Some tables are missing.") }
            // Insert steps and notes after tasks. Their triggers then pick up all the words.
            // The notebook index sees only rows with live parents. Copy parents first.
            let order = ["books", "chapters", "pages", "blocks"]
            let sorted = expected.filter { !order.contains($0) } + order.filter(expected.contains)
            for table in sorted where table != "sqlite_sequence" {
                try db.run("INSERT INTO main.\(table) SELECT * FROM damaged.\(table) NOT INDEXED")
            }
            try db.execute("""
                DELETE FROM main.sqlite_sequence;
                INSERT INTO main.sqlite_sequence SELECT * FROM damaged.sqlite_sequence;
                DELETE FROM search WHERE rowid IN (
                    SELECT id * 4 FROM ideas WHERE deleted_at IS NOT NULL
                    UNION ALL SELECT id * 4 + 1 FROM issues WHERE deleted_at IS NOT NULL
                    UNION ALL SELECT id * 4 + 2 FROM reminders WHERE deleted_at IS NOT NULL
                );
                """)
            for table in expected {
                try db.checkCopiedRows(in: table)
                let equal = try db.first("""
                    SELECT (SELECT count(*) FROM main.\(table)) = (SELECT count(*) FROM damaged.\(table) NOT INDEXED)
                    AND NOT EXISTS (SELECT * FROM damaged.\(table) NOT INDEXED EXCEPT SELECT * FROM main.\(table))
                    """) { $0.bool(0) }
                guard equal == true else { throw DatabaseError(code: 11, message: "Some rows could not be copied.") }
            }
        }
        try db.execute("DETACH DATABASE damaged")
        try db.checkHealth()
        guard try db.first("PRAGMA integrity_check(1)", map: { $0.text(0) }) == "ok",
              try db.first("PRAGMA foreign_key_check", map: { $0.text(0) }) == nil else {
            throw DatabaseError(code: 11, message: "The rebuilt database failed its checks.")
        }
    }

    static func migrate(_ db: Database) throws {
        let current = try version(db)
        guard current <= migrations.count else { try db.execute("PRAGMA query_only = ON"); return }
        for step in current..<migrations.count {
            try db.transaction {
                try db.execute(migrations[step])
                try db.execute("PRAGMA user_version = \(step + 1)")
            }
        }
    }
}
