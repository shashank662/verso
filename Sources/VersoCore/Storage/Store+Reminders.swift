import Foundation

extension Store {
    func loadReminders() throws {
        reminders = try db.query("""
            SELECT id, title, notes, due, repeats, labels, snoozed_until, issue_id, created_at FROM reminders
            WHERE deleted_at IS NULL AND completed_at IS NULL
              AND NOT EXISTS (SELECT 1 FROM issues WHERE id = reminders.issue_id AND completed_at IS NOT NULL)
            ORDER BY due IS NULL, due, id
            """) {
            Reminder(id: $0.int(0), title: $0.text(1), notes: $0.text(2), due: $0.optionalText(3).flatMap(Due.init(text:)), repeats: Repeat(text: $0.text(4)),
                     labels: Self.unpacked($0.text(5)), snoozedUntil: $0.optionalDate(6), issueID: $0.optionalInt(7), createdAt: $0.date(8))
        }
    }

    /// Even while the task is finished, its reminder follows the fields that were copied and left alone. One that was made to
    /// repeat has a rhythm of its own.
    func updateReminders(for old: Issue, title: String, due: Due?, now: Date) throws -> Bool {
        let linked = "WHERE issue_id = ? AND deleted_at IS NULL AND completed_at IS NULL"
        var changed = 0
        if old.title != title {
            changed += try db.run("UPDATE reminders SET title = ? \(linked) AND title = ?", "\(old.key) \(title)", old.id, "\(old.key) \(old.title)")
        }
        if let deadline = old.due, deadline != due {
            let copied = linked + " AND due = ? AND repeats = 'never'"
            if let due {
                let snooze = ReminderPlan.lateStart(of: due, now: now, calendar: calendar, forTask: true)
                changed += try db.run("UPDATE reminders SET due = ?, snoozed_until = ? \(copied)", due.text, snooze, old.id, deadline.text)
            } else {
                changed += try db.run("UPDATE reminders SET deleted_at = ? \(copied)", now, old.id, deadline.text)
            }
        }
        if changed > 0 { try loadReminders() }
        return changed > 0
    }

    func insertReminder(title: String, due: Due?, repeats: Repeat, notes: String, labels: [String], issue: Int?, now: Date, firstRing: Date?) throws -> Int {
        try db.insert("INSERT INTO reminders (title, notes, due, repeats, labels, snoozed_until, issue_id, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                      title, notes, due?.text, (due == nil ? .never : repeats).text, Self.packed(labels), firstRing, issue, now)
    }

    @discardableResult
    public func addReminder(title: String, due: Due? = nil, repeats: Repeat = .never, notes: String = "", labels: [String] = [], issue: Int? = nil, fromIdea: Int? = nil, now: Date = .now) -> Int? {
        guard accepts(title, as: "reminder") else { return nil }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let id = write {
            let id = try insertReminder(title: title, due: due, repeats: repeats, notes: notes, labels: labels, issue: issue, now: now,
                                        firstRing: due.flatMap { ReminderPlan.lateStart(of: $0, now: now, calendar: calendar, forTask: issue != nil) })
            try loadReminders()
            if let fromIdea { try archiveIdea(fromIdea, becoming: "a reminder", destination: .reminder(id), now: now) }
            return id
        }
        if id != nil { remindersChanged() }
        return id
    }

    /// Saves edits. Changing when it is due cancels a snooze. Returns false when it could not be saved.
    @discardableResult
    public func updateReminder(_ reminder: Reminder, now: Date = .now) -> Bool {
        guard let old = reminders.first(where: { $0.id == reminder.id }), old != reminder else { return true }
        guard old.title == reminder.title || accepts(reminder.title, as: "reminder"), old.notes == reminder.notes || accepts(reminder.notes, as: "note") else { return false }
        let title = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var repeats = reminder.due == nil ? .never : reminder.repeats
        if let before = old.due, let after = reminder.due, (before.year, before.month, before.day) != (after.year, after.month, after.day) {
            repeats = repeats.starting(on: after)
        }
        let done: Bool? = write {
            try db.run("UPDATE reminders SET title = ?, notes = ?, due = ?, repeats = ?, labels = ?, snoozed_until = ? WHERE id = ?",
                       title.isEmpty ? old.title : title, reminder.notes, reminder.due?.text, repeats.text,
                       Self.packed(reminder.labels), old.due == reminder.due ? reminder.snoozedUntil : reminder.due.flatMap { ReminderPlan.lateStart(of: $0, now: now, calendar: calendar, forTask: reminder.issueID != nil) },
                       reminder.id)
            try loadReminders()
            return true
        }
        remindersChanged()
        return done ?? false
    }

    /// Ticks a reminder off and files it in the history. One that repeats moves on to its next date as well. Returns false
    /// when that could not be saved.
    @discardableResult
    public func completeReminder(_ id: Int, now: Date = .now) -> Bool {
        guard let reminder = reminders.first(where: { $0.id == id }) else { return false }
        let done: Bool? = write {
            if let due = reminder.due, let next = reminder.repeats.next(after: due, now: now, calendar: calendar) {
                try db.run("UPDATE reminders SET due = ?, snoozed_until = NULL WHERE id = ?", next.text, id)
            } else {
                try db.run("UPDATE reminders SET completed_at = ?, snoozed_until = NULL WHERE id = ?", now, id)
            }
            try addHistory(for: reminder, now)
            try loadReminders()
            return true
        }
        remindersChanged()
        return done ?? false
    }

    /// Puts a reminder back exactly as it was, for Undo.
    public func uncompleteReminder(_ old: Reminder) {
        write {
            // Already undone: a second Undo must not take away the entry of an earlier day.
            guard try db.run("UPDATE reminders SET due = ?, snoozed_until = ?, completed_at = NULL WHERE id = ? AND (completed_at IS NOT NULL OR due IS NOT ?)",
                             old.due?.text, old.snoozedUntil, old.id, old.due?.text) == 1 else { return }
            // Only the latest tick: a daily reminder has one entry per day.
            try db.run("DELETE FROM history WHERE id = (SELECT MAX(id) FROM history WHERE kind = 'reminder' AND item_id = ?)", old.id)
            historyVersion += 1
            try loadReminders()
        }
        remindersChanged()
    }

    /// nil takes a snooze back.
    public func snooze(_ id: Int, until: Date?) {
        write { try db.run("UPDATE reminders SET snoozed_until = ? WHERE id = ? AND completed_at IS NULL", until, id); try loadReminders() }
        remindersChanged()
    }
}
