import Foundation

/// The permanent list of everything ticked off.
extension Store {
    private static let wordless = "Voice note without words"

    func addHistory(for issue: Issue, from column: Int?, _ now: Date) throws {
        try removeHistory(.issue, issue.id)
        try insertHistory(.issue, issue.id, issue.title, tag: issue.key, issue.labels, origin: column.map(String.init) ?? "", person: issue.person, issue.createdAt, now)
    }

    func addHistory(for reminder: Reminder, _ now: Date) throws {
        try insertHistory(.reminder, reminder.id, reminder.title, tag: reminder.repeats == .never ? "" : reminder.repeats.label, reminder.labels,
                          origin: reminder.repeats == .never ? "" : "repeating", reminder.createdAt, now)
    }

    private func insertHistory(_ kind: HistoryEntry.Kind, _ item: Int, _ title: String, tag: String, _ labels: [String], origin: String, person: String = "", _ created: Date, _ now: Date) throws {
        try db.run("INSERT INTO history (kind, item_id, title, tag, labels, origin, person, created_at, done_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                   kind.rawValue, item, title, tag, Self.packed(labels), origin, person, created, now)
        historyVersion += 1
    }

    func removeHistory(_ kind: HistoryEntry.Kind, _ item: Int) throws {
        if try db.run("DELETE FROM history WHERE kind = ? AND item_id = ?", kind.rawValue, item) > 0 { historyVersion += 1 }
    }

    /// Ticks an idea off. Returns false when that could not be saved.
    @discardableResult
    public func finishIdea(_ id: Int, now: Date = .now) -> Bool {
        guard ideas.contains(where: { $0.id == id }) else { return false }
        return write {
            try archiveIdea(id, becoming: nil, now: now)
            return true
        } ?? false
    }

    /// Also called from inside the transaction that creates a task or reminder. The destination
    /// identifies exactly which conversion the Undo button belongs to, even after a second conversion.
    func archiveIdea(_ id: Int, becoming: String?, destination: Item? = nil, now: Date) throws {
        guard let idea = ideas.first(where: { $0.id == id }),
              try db.run("UPDATE ideas SET done_at = ? WHERE id = ? AND done_at IS NULL AND deleted_at IS NULL", now, id) == 1 else {
            throw CheckProblem("That idea is no longer open.")
        }
        let title = idea.body.isEmpty ? Self.wordless : idea.body
        let tag = becoming.map { "Became \($0)" } ?? (idea.kind == .voice ? "Voice note" : "")
        try insertHistory(.idea, id, title, tag: tag, idea.labels, origin: destination?.conversionKey ?? "", idea.createdAt, now)
        try loadIdeas()
    }

    /// A recording can be ticked off before it has been turned into text. Its entry gets the words once they are there.
    func nameHistory(ofVoice id: Int, _ text: String) throws {
        guard !text.isEmpty else { return }
        if try db.run("UPDATE history SET title = ? WHERE kind = 'idea' AND item_id = ? AND title = ?", text, id, Self.wordless) > 0 { historyVersion += 1 }
    }

    public func unfinishIdea(_ id: Int) { write { try reopenIdea(id) } }

    private func reopenIdea(_ id: Int) throws {
        try db.run("UPDATE ideas SET done_at = NULL WHERE id = ?", id)
        try removeHistory(.idea, id)
        try loadIdeas()
    }

    /// A failed Undo keeps both the new item and its history. A repeated or outdated Undo has no effect.
    @discardableResult
    public func undoConversion(of idea: Int, into destination: Item, now: Date = .now) -> Bool {
        let undone = write {
            guard try db.first("""
                SELECT 1 FROM history h JOIN ideas i ON h.item_id = i.id
                WHERE h.kind = 'idea' AND i.id = ? AND h.origin = ? AND i.done_at IS NOT NULL AND i.deleted_at IS NULL
                """, idea, destination.conversionKey, map: { $0.int(0) }) != nil else { return false }
            try applyDeletion(destination, at: now)
            try reopenIdea(idea)
            return true
        } ?? false
        if undone { remindersChanged() }
        return undone
    }

    // MARK: Reading

    /// Newest first. Pass the last entry shown to get the page after it.
    public func history(kind: HistoryEntry.Kind? = nil, labels: Set<String> = [], search: String = "", after last: HistoryEntry? = nil, limit: Int = 100,
                        corrections supplied: [String: [String]]? = nil) -> [HistoryEntry] {
        var sql = "SELECT id, kind, item_id, title, tag, labels, created_at, done_at, person FROM history WHERE (? IS NULL OR kind = ?)"
        var arguments: [any SQLBindable] = [kind?.rawValue, kind?.rawValue]
        for label in labels.sorted() {
            sql += " AND instr(' ' || labels || ' ', ?) > 0"
            arguments.append(" \(label) ")
        }
        matchHistory(search, corrections: supplied, sql: &sql, arguments: &arguments)
        if let last {
            sql += " AND (done_at, id) < (?, ?)"
            arguments += [last.doneAt, last.id]
        }
        arguments.append(limit)
        return (try? db.query(sql + " ORDER BY done_at DESC, id DESC LIMIT ?", with: arguments) {
            HistoryEntry(id: $0.int(0), kind: HistoryEntry.Kind(rawValue: $0.text(1)) ?? .issue, itemID: $0.int(2), title: $0.text(3), tag: $0.text(4),
                         labels: Self.unpacked($0.text(5)), createdAt: $0.date(6), doneAt: $0.date(7), person: $0.text(8))
        }) ?? []
    }

    /// Only needed when the first page of search results is full.
    public func historyCount(search: String, corrections supplied: [String: [String]]? = nil) -> Int? {
        guard !Self.words(search).isEmpty else { return nil }
        var sql = "SELECT COUNT(*) FROM history WHERE 1", arguments: [any SQLBindable] = []
        matchHistory(search, corrections: supplied, sql: &sql, arguments: &arguments)
        return try? db.query(sql, with: arguments) { $0.int(0) }.first
    }

    private func matchHistory(_ search: String, corrections supplied: [String: [String]]?, sql: inout String, arguments: inout [any SQLBindable]) {
        let words = Self.words(search)
        let changes = supplied ?? corrections(words)
        if let query = SearchIndex.query(words, changes) {
            // Done keeps a snapshot even after a project is deleted. While the task exists its other words count too.
            let isFound = """
                (id IN (SELECT rowid / 4 FROM search WHERE search MATCH ? AND rowid % 4 = 3)
                OR (kind = 'issue' AND item_id IN (SELECT rowid / 4 FROM search WHERE search MATCH ? AND rowid % 4 = 1)))
                """
            sql += " AND (" + isFound
            arguments += [query, query]
            // Or somebody had it, and the rest of the words are in there.
            for (person, rest) in people(in: words) {
                sql += " OR (person = ?"
                arguments.append(person)
                if let query = SearchIndex.query(rest, changes) { sql += " AND " + isFound; arguments += [query, query] }
                sql += ")"
            }
            sql += ")"
        }
    }

    public func historyCounts() -> [HistoryEntry.Kind: Int] {
        let rows = (try? db.query("SELECT kind, COUNT(*) FROM history GROUP BY kind") { ($0.text(0), $0.int(1)) }) ?? []
        return Dictionary(uniqueKeysWithValues: rows.compactMap { row in HistoryEntry.Kind(rawValue: row.0).map { ($0, row.1) } })
    }

    /// Labels that appear in the history, most used first.
    public func historyLabels() -> [(label: String, count: Int)] {
        let lists = (try? db.query("SELECT labels FROM history WHERE labels <> ''") { Self.unpacked($0.text(0)) }) ?? []
        return mostUsed(lists.joined())
    }

    /// A repeat belongs to that day. Putting it back would undo a later tick if the reminder has since stopped repeating.
    @discardableResult
    public func putBack(_ entry: HistoryEntry, now: Date = .now) -> Bool {
        let done: Bool? = write {
            switch entry.kind {
            case .idea:
                guard try db.run("UPDATE ideas SET done_at = NULL WHERE id = ? AND deleted_at IS NULL", entry.itemID) == 1 else { return false }
            case .reminder:
                guard try db.first("SELECT origin FROM history WHERE id = ?", entry.id, map: { $0.text(0) }) != "repeating" else { return false }
                // With its task finished it would stay out of sight, so from now on it stands alone.
                guard try db.run("""
                    UPDATE reminders SET completed_at = NULL, issue_id = (SELECT id FROM issues WHERE id = reminders.issue_id AND completed_at IS NULL)
                    WHERE id = ? AND completed_at IS NOT NULL AND deleted_at IS NULL
                    """, entry.itemID) == 1 else { return false }
            case .issue:
                guard let issue = issue(entry.itemID), issue.completedAt != nil else { return false }
                let origin = try db.first("SELECT origin FROM history WHERE id = ?", entry.id) { Int($0.text(0)) } ?? nil
                let open = columns(of: issue.projectID).filter { !$0.isDone }
                guard let target = open.first(where: { $0.id == origin }) ?? open.first else { return false }
                try move(issue.id, to: target.id, before: issues.first { $0.columnID == target.id }?.id, now)
            }
            try db.run("DELETE FROM history WHERE id = ?", entry.id)
            historyVersion += 1
            try loadIdeas(); try loadReminders(); try loadIssues(now: now)
            return true
        }
        if done == true { remindersChanged() }
        return done ?? false
    }

    /// The only way an entry ever leaves the history.
    public func removeFromHistory(_ id: Int) {
        write {
            guard let entry = try db.first("DELETE FROM history WHERE id = ? RETURNING kind, item_id, origin", id, map: { ($0.text(0), $0.int(1), $0.text(2)) }),
                  let kind = HistoryEntry.Kind(rawValue: entry.0) else { return }
            let now = Date.now
            switch kind {
            case .idea:
                try db.run("UPDATE ideas SET deleted_at = ? WHERE id = ? AND done_at IS NOT NULL AND deleted_at IS NULL", now, entry.1)
            case .reminder:
                if entry.2 != "repeating" {
                    try db.run("UPDATE reminders SET deleted_at = ? WHERE id = ? AND completed_at IS NOT NULL AND repeats = 'never' AND deleted_at IS NULL", now, entry.1)
                }
            case .issue:
                // A card stays on the board for a week. Tidy will retire it once it falls off.
                if try db.first("SELECT 1 FROM issues WHERE id = ? AND completed_at <= ? AND deleted_at IS NULL", entry.1, now - Self.doneStaysOnBoard, map: { $0.int(0) }) != nil {
                    try markDeletion(.issue(entry.1), at: now)
                }
            }
            historyVersion += 1
            try loadPeople()
        }
    }

    /// Older versions removed only the entry. Use the finish date for originals already left behind.
    func retireOrphans(now: Date) throws {
        try db.run("""
            UPDATE ideas SET deleted_at = done_at WHERE deleted_at IS NULL AND done_at IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM history WHERE kind = 'idea' AND item_id = ideas.id)
            """)
        try db.run("""
            UPDATE reminders SET deleted_at = completed_at WHERE deleted_at IS NULL AND completed_at IS NOT NULL AND repeats = 'never'
            AND NOT EXISTS (SELECT 1 FROM history WHERE kind = 'reminder' AND item_id = reminders.id AND origin <> 'repeating')
            """)
        // Retire attached reminders too, or removing the task would make them ring again.
        let orphan = """
            issues.deleted_at IS NULL AND issues.completed_at <= ?
            AND NOT EXISTS (SELECT 1 FROM history WHERE kind = 'issue' AND item_id = issues.id)
            """
        let cutoff = now - Self.doneStaysOnBoard
        try db.run("""
            UPDATE reminders SET deleted_at = issues.completed_at FROM issues
            WHERE reminders.issue_id = issues.id AND reminders.deleted_at IS NULL AND \(orphan)
            """, cutoff)
        try db.run("UPDATE issues SET deleted_at = completed_at WHERE \(orphan)", cutoff)
    }
}

private extension Store.Item {
    var conversionKey: String { "\(table):\(id)" }
}
