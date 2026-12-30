import Foundation

/// Projects, columns and the board.
extension Store {
    /// How long a finished task stays visible in the board's last column. After that it is only in the history.
    static let doneStaysOnBoard: TimeInterval = 7 * 86400

    // MARK: Projects and columns

    func loadProjects() throws {
        projects = try db.query("SELECT id, key, name FROM projects ORDER BY position, id") { Project(id: $0.int(0), key: $0.text(1), name: $0.text(2)) }
        columns = try db.query("SELECT id, project_id, name, position, is_done FROM columns ORDER BY project_id, position, id") {
            BoardColumn(id: $0.int(0), projectID: $0.int(1), name: $0.text(2), position: $0.double(3), isDone: $0.bool(4))
        }
    }

    @discardableResult
    func insertProject(name: String, key: String) throws -> Int {
        try db.transaction {
            let id = try db.insert("INSERT INTO projects (key, name, position) VALUES (?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM projects))", key, name)
            for (i, column) in [("To do", false), ("In progress", false), ("In review", false), ("Done", true)].enumerated() {
                try db.run("INSERT INTO columns (project_id, name, position, is_done) VALUES (?, ?, ?, ?)", id, column.0, Double(i), column.1)
            }
            return id
        }
    }

    public func hasProject(key: String) -> Bool { projects.contains { $0.key.caseInsensitiveCompare(key) == .orderedSame } }

    /// Returns nil when the key is taken or empty, or the save failed.
    public func addProject(name: String, key: String) -> Int? {
        let clean = Self.cleanKey(key)
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, !name.isEmpty, !hasProject(key: clean) else { return nil }
        return write { let id = try insertProject(name: name, key: clean); try loadProjects(); return id }
    }

    nonisolated public static func cleanKey(_ key: String) -> String {
        String(key.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
    }

    /// "Quiz platform" → "QP", "Garden" → "GAR"
    nonisolated public static func suggestedKey(for name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        return cleanKey(words.count > 1 ? String(words.prefix(4).compactMap(\.first)) : String(name.prefix(3)))
    }

    /// This one and the other edits return false when they could not be saved. An empty name is ignored.
    @discardableResult
    public func renameProject(_ id: Int, name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return true }
        return write { try db.run("UPDATE projects SET name = ? WHERE id = ?", name, id); try loadProjects(); return true } ?? false
    }

    /// Deletes a project and its tasks for good. What was finished in it stays in the history. The last project stays.
    public func deleteProject(_ id: Int) {
        guard projects.count > 1 else { return }
        write {
            // Tasks point at columns too, so they go first.
            try db.run("DELETE FROM issues WHERE project_id = ?", id)
            try db.run("DELETE FROM projects WHERE id = ?", id)
            try loadProjects(); try loadIssues(); try loadReminders()
        }
        remindersChanged()
    }

    /// Unfinished tasks in a project.
    public func openCount(inProject id: Int) -> Int { issues.count { $0.projectID == id && $0.completedAt == nil } }

    public func columns(of project: Int) -> [BoardColumn] { columns.filter { $0.projectID == project } }

    /// Where new and reopened tasks go. Never the finished column, even when that has been moved to the front.
    func firstOpenColumn(of project: Int) -> BoardColumn? { columns(of: project).first { !$0.isDone } }

    /// New columns go just before the finished one.
    @discardableResult
    public func addColumn(to project: Int, name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return false }
        return write {
            var order = columns(of: project)
            let place = order.firstIndex(where: \.isDone) ?? order.count
            let id = try db.insert("INSERT INTO columns (project_id, name, position) VALUES (?, ?, 0)", project, name)
            order.insert(BoardColumn(id: id, projectID: project, name: name, position: 0, isDone: false), at: place)
            for (i, column) in order.enumerated() { try db.run("UPDATE columns SET position = ? WHERE id = ?", Double(i), column.id) }
            try loadProjects()
            return true
        } ?? false
    }

    @discardableResult
    public func renameColumn(_ id: Int, name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return true }
        return write { try db.run("UPDATE columns SET name = ? WHERE id = ?", name, id); try loadProjects(); return true } ?? false
    }

    /// Swaps a column with its neighbour.
    public func moveColumn(_ id: Int, by step: Int) {
        guard let column = columns.first(where: { $0.id == id }) else { return }
        let siblings = columns(of: column.projectID)
        guard let from = siblings.firstIndex(of: column), siblings.indices.contains(from + step) else { return }
        let other = siblings[from + step]
        write {
            try db.run("UPDATE columns SET position = ? WHERE id = ?", other.position, id)
            try db.run("UPDATE columns SET position = ? WHERE id = ?", column.position, other.id)
            try loadProjects()
        }
    }

    /// Removes a column. Its tasks move to the first one left. The finished column stays, since finishing needs somewhere to go.
    public func deleteColumn(_ id: Int) {
        guard let column = columns.first(where: { $0.id == id }), !column.isDone,
              let target = columns(of: column.projectID).first(where: { $0.id != id && !$0.isDone }) else { return }
        write {
            let end = try db.first("SELECT COALESCE(MAX(position), 0) FROM issues WHERE column_id = ?", target.id) { $0.double(0) } ?? 0
            let start = try db.first("SELECT COALESCE(MIN(position), 0) FROM issues WHERE column_id = ?", id) { $0.double(0) } ?? 0
            try db.run("UPDATE issues SET column_id = ?, position = position - ? + ? WHERE column_id = ?", target.id, start, end + 1, id)
            try db.run("DELETE FROM columns WHERE id = ?", id)
            try loadProjects(); try loadIssues()
        }
    }

    // MARK: Tasks

    private static let issueFields = """
        SELECT i.id, i.project_id, p.key || '-' || i.number, i.title, i.details, i.kind, i.priority, i.column_id, i.position, i.labels, i.due,
               i.created_at, i.completed_at,
               (SELECT COUNT(*) FROM steps s WHERE s.issue_id = i.id AND s.done), (SELECT COUNT(*) FROM steps s WHERE s.issue_id = i.id), i.person
        FROM issues i JOIN projects p ON p.id = i.project_id WHERE i.deleted_at IS NULL
        """

    private static func issue(_ row: Row) -> Issue {
        Issue(id: row.int(0), projectID: row.int(1), key: row.text(2), title: row.text(3), details: row.text(4), kind: IssueKind(rawValue: row.text(5)) ?? .task,
              priority: Priority(rawValue: row.int(6)) ?? .medium, columnID: row.int(7), position: row.double(8), labels: unpacked(row.text(9)),
              due: row.optionalText(10).flatMap(Due.init(text:)), createdAt: row.date(11), completedAt: row.optionalDate(12),
              stepsDone: row.int(13), stepsTotal: row.int(14), person: row.text(15))
    }

    func loadIssues(now: Date = .now) throws {
        issues = try db.query(Self.issueFields + " AND (i.completed_at IS NULL OR i.completed_at > ?) ORDER BY i.position, i.id",
                              now.addingTimeInterval(-Self.doneStaysOnBoard), map: Self.issue)
        try loadPeople()
    }

    /// Any task, however long ago it was finished.
    public func issue(_ id: Int) -> Issue? {
        do { return try readIssue(id) }
        catch { problem = "That task couldn’t be read. Try again in a moment."; return nil }
    }

    private func readIssue(_ id: Int) throws -> Issue? {
        try issues.first { $0.id == id } ?? db.first(Self.issueFields + " AND i.id = ?", id, map: Self.issue)
    }

    func insertIssue(title: String, project: Int, column: BoardColumn, kind: IssueKind, priority: Priority, labels: [String], due: Due?, details: String, person: String = "", now: Date) throws -> Int {
        // Taken inside the transaction, so two tasks can never share a number.
        guard let number = try db.first("UPDATE projects SET next_number = next_number + 1 WHERE id = ? RETURNING next_number - 1", project, map: { $0.int(0) }) else {
            throw CheckProblem("That project no longer exists")
        }
        // New tasks go to the top of their column.
        let top = try db.first("SELECT COALESCE(MIN(position), 0) - 1 FROM issues WHERE column_id = ?", column.id) { $0.double(0) } ?? 0
        let id = try db.insert("""
            INSERT INTO issues (project_id, number, title, details, kind, priority, column_id, position, labels, due, person, created_at, completed_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, project, number, title, details, kind.rawValue, priority.rawValue, column.id, top, Self.packed(labels), due?.text, People.clean(person), now, column.isDone ? now : Date?.none)
        try log(id, .change, "Created", now)
        return id
    }

    @discardableResult
    public func addIssue(title: String, project: Int, column: Int? = nil, kind: IssueKind = .task, priority: Priority = .medium, labels: [String] = [],
                         due: Due? = nil, details: String = "", person: String = "", fromIdea: Int? = nil, now: Date = .now) -> Int? {
        guard accepts(title, as: "task") else { return nil }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let column = columns(of: project).first(where: { $0.id == column }) ?? firstOpenColumn(of: project) else { return nil }
        let id = write {
            let id = try insertIssue(title: title, project: project, column: column, kind: kind, priority: priority, labels: labels, due: due, details: details, person: person, now: now)
            try loadIssues(now: now)
            if column.isDone, let issue = try readIssue(id) {
                try addHistory(for: issue, from: nil, now)
                try loadReminders()
            }
            if let fromIdea {
                guard let task = issue(id) else { throw CheckProblem("The new task couldn’t be found.") }
                try archiveIdea(fromIdea, becoming: task.key, destination: .issue(id), now: now)
            }
            return id
        }
        if id != nil, column.isDone { remindersChanged() }
        return id
    }

    /// Saves edits to a task's fields. Moving between columns is `moveIssue`.
    @discardableResult
    public func updateIssue(_ issue: Issue, now: Date = .now) -> Bool {
        // Only new words are measured. A long text from an earlier version may stay.
        if let old = self.issue(issue.id) {
            guard old.title == issue.title || accepts(issue.title, as: "task"), old.details == issue.details || accepts(issue.details, as: "task") else { return false }
        }
        let changed = write {
            guard let old = try readIssue(issue.id), old != issue else { return false }
            let trimmed = issue.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = trimmed.isEmpty ? old.title : trimmed
            let labels = Self.packed(issue.labels), person = People.clean(issue.person)
            try db.run("UPDATE issues SET title = ?, details = ?, kind = ?, priority = ?, labels = ?, due = ?, person = ? WHERE id = ?",
                       title, issue.details, issue.kind.rawValue, issue.priority.rawValue, labels, issue.due?.text, person, issue.id)
            if old.priority != issue.priority { try log(issue.id, .change, "Priority: \(old.priority.label) → \(issue.priority.label)", now) }
            if old.due != issue.due { try log(issue.id, .change, issue.due.map { "Due \($0.text.replacing("T", with: " "))" } ?? "Due date removed", now) }
            if old.person != person {
                try log(issue.id, .person, person.isEmpty ? "Person removed" : old.person.isEmpty ? "Person: \(person)" : "Person: \(old.person) → \(person)", now)
                // The same name written another way is still the same person. Corrected once, it is right everywhere, or there would
                // be two of them from now on.
                if People.same(person, among: [old.person]) != nil {
                    for table in ["issues", "history"] { try db.run("UPDATE \(table) SET person = ? WHERE person = ?", person, old.person) }
                    historyVersion += 1
                }
            }
            if old.completedAt != nil {
                try db.run("UPDATE history SET title = ?, labels = ?, person = ? WHERE kind = 'issue' AND item_id = ?", title, labels, person, issue.id)
                historyVersion += 1
            }
            try loadIssues(now: now)
            return try updateReminders(for: old, title: title, due: issue.due, now: now)
        }
        if changed == true { remindersChanged() }
        return changed != nil
    }

    /// Moves a task to a column, in front of `before`, or to the end when that is nil.
    public func moveIssue(_ id: Int, to columnID: Int, before: Int? = nil, now: Date = .now) {
        let changed = write {
            guard try move(id, to: columnID, before: before, now) else { return false }
            try loadReminders()
            return true
        }
        if changed == true { remindersChanged() }
    }

    // MARK: From one project to another

    /// It gets the next number there, and goes to the top of the column with the same name, or of the first one.
    @discardableResult
    public func moveIssue(_ id: Int, toProject project: Int, now: Date = .now) -> Bool {
        guard let old = issue(id), old.completedAt == nil, old.projectID != project else { return false }
        let name = columns.first { $0.id == old.columnID }?.name ?? ""
        guard let column = columns(of: project).first(where: { !$0.isDone && $0.name.caseInsensitiveCompare(name) == .orderedSame }) ?? firstOpenColumn(of: project) else { return false }
        return relocate(old, to: project, column: column.id, number: nil, position: nil, now)
    }

    /// Back where it was, with the number it had. Nobody else has got that one since.
    @discardableResult
    public func returnIssue(_ old: Issue, now: Date = .now) -> Bool {
        guard let current = issue(old.id), let number = old.key.split(separator: "-").last.flatMap({ Int($0) }),
              let column = columns(of: old.projectID).first(where: { $0.id == old.columnID }) ?? firstOpenColumn(of: old.projectID) else { return false }
        return relocate(current, to: old.projectID, column: column.id, number: number, position: old.position, now)
    }

    private func relocate(_ old: Issue, to project: Int, column: Int, number: Int?, position: Double?, _ now: Date) -> Bool {
        let done: Void? = write {
            guard let number = try number ?? db.first("UPDATE projects SET next_number = next_number + 1 WHERE id = ? RETURNING next_number - 1", project, map: { $0.int(0) }) else {
                throw CheckProblem("That project no longer exists")
            }
            let place = try position ?? db.first("SELECT COALESCE(MIN(position), 0) - 1 FROM issues WHERE column_id = ?", column) { $0.double(0) } ?? 0
            try db.run("UPDATE issues SET project_id = ?, number = ?, column_id = ?, position = ? WHERE id = ?", project, number, column, place, old.id)
            try loadIssues(now: now)
            guard let new = try readIssue(old.id) else { throw CheckProblem("That task no longer exists") }
            try log(old.id, .change, "\(old.key) → \(new.key)", now)
            // Its reminder is called after it.
            try db.run("UPDATE reminders SET title = ? WHERE issue_id = ? AND title = ?", "\(new.key) \(new.title)", old.id, "\(old.key) \(old.title)")
            try loadReminders()
        }
        if done != nil { remindersChanged() }
        return done != nil
    }

    /// Returns whether the task was finished or reopened, so its reminders can follow it after the transaction.
    @discardableResult
    func move(_ id: Int, to columnID: Int, before: Int?, _ now: Date) throws -> Bool {
        // A column of another project would leave the task on neither board.
        guard let issue = issue(id), let column = columns(of: issue.projectID).first(where: { $0.id == columnID }), before != id else { return false }
        let others = issues.filter { $0.columnID == columnID && $0.id != id }
        let index = before.flatMap { target in others.firstIndex { $0.id == target } } ?? others.count
        let lower = index > 0 ? others[index - 1].position : nil, upper = index < others.count ? others[index].position : nil
        let position: Double = switch (lower, upper) {
        case (let a?, let b?): (a + b) / 2
        case (let a?, nil): a + 1
        case (nil, let b?): b - 1
        case (nil, nil): 0
        }
        try db.run("UPDATE issues SET column_id = ?, position = ? WHERE id = ?", columnID, position, id)
        // Halving a gap about fifty times runs out of precision. Renumber long before that.
        if let lower, let upper, upper - lower < 1e-6 {
            var order = others.map(\.id)
            order.insert(id, at: index)
            for (i, id) in order.enumerated() { try db.run("UPDATE issues SET position = ? WHERE id = ?", Double(i), id) }
        }
        if issue.columnID != columnID {
            let from = columns.first { $0.id == issue.columnID }
            try db.run("UPDATE issues SET completed_at = ? WHERE id = ?", column.isDone ? now : Date?.none, id)
            try log(id, .change, "\(from?.name ?? "?") → \(column.name)", now)
            if column.isDone { try addHistory(for: issue, from: issue.columnID, now) }
            else if from?.isDone == true { try removeHistory(.issue, id) }
        }
        try loadIssues(now: now)
        return column.isDone != (issue.completedAt != nil)
    }

    /// The tick on a card: moves it to the top of the finished column and into the history.
    public func finishIssue(_ id: Int, now: Date = .now) {
        guard let issue = issue(id), issue.completedAt == nil, let done = columns(of: issue.projectID).first(where: \.isDone) else { return }
        moveIssue(id, to: done.id, before: issues.first { $0.columnID == done.id && $0.id != id }?.id, now: now)
    }

    /// Puts a card back exactly where it was, for Undo.
    public func unfinishIssue(_ old: Issue, now: Date = .now) {
        let saved: Void? = write {
            // Its column may have been deleted since.
            guard let column = columns(of: old.projectID).first(where: { $0.id == old.columnID }) ?? firstOpenColumn(of: old.projectID) else { throw CheckProblem("That task no longer exists") }
            let completed = column.isDone ? old.completedAt : nil
            guard try db.run("UPDATE issues SET column_id = ?, position = ?, completed_at = ? WHERE id = ?", column.id, old.position, completed, old.id) == 1 else {
                throw CheckProblem("That task no longer exists")
            }
            try log(old.id, .change, "Put back", now)
            // Undoing a move out of the finished column makes it finished again, and what is finished is in the history.
            if let completed { try addHistory(for: old, from: nil, completed) } else { try removeHistory(.issue, old.id) }
            try loadIssues(now: now); try loadReminders()
        }
        if saved != nil { remindersChanged() }
    }

    // MARK: Checklist and activity

    public func steps(of issue: Int) -> [Step] {
        (try? db.query("SELECT id, title, done FROM steps WHERE issue_id = ? ORDER BY id", issue) { Step(id: $0.int(0), title: $0.text(1), done: $0.bool(2)) }) ?? []
    }

    /// Returns false when there was nothing to add or it could not be saved.
    @discardableResult
    public func addStep(to issue: Int, title: String) -> Bool {
        guard accepts(title, as: "step") else { return false }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        return write { try db.run("INSERT INTO steps (issue_id, title) VALUES (?, ?)", issue, title); try loadIssues(); return true } ?? false
    }

    public func setStep(_ id: Int, done: Bool) { write { try db.run("UPDATE steps SET done = ? WHERE id = ?", done, id); try loadIssues() } }
    public func deleteStep(_ id: Int) { write { try db.run("DELETE FROM steps WHERE id = ?", id); try loadIssues() } }

    public static let activityPage = 50

    /// Filter before taking a page, so hidden assignments never leave holes or reveal their number.
    public func activity(of issue: Int, people: Bool = true, before last: Activity? = nil, limit: Int = activityPage) -> [Activity] {
        let (whereClause, arguments) = activityFilter(issue, people, last)
        return (try? db.query("SELECT id, kind, body, created_at FROM activity " + whereClause + " ORDER BY created_at DESC, id DESC LIMIT ?", with: arguments + [max(0, limit)]) {
            Activity(id: $0.int(0), kind: Activity.Kind(rawValue: $0.text(1)) ?? .change, body: $0.text(2), createdAt: $0.date(3))
        }) ?? []
    }

    public func hasActivity(of issue: Int, people: Bool, before last: Activity) -> Bool {
        let (whereClause, arguments) = activityFilter(issue, people, last)
        return (try? db.query("SELECT 1 FROM activity " + whereClause + " LIMIT 1", with: arguments) { _ in true }.first) == true
    }

    private func activityFilter(_ issue: Int, _ people: Bool, _ last: Activity?) -> (String, [any SQLBindable]) {
        var sql = "WHERE issue_id = ?"
        var arguments: [any SQLBindable] = [issue]
        if !people { sql += " AND kind <> ?"; arguments.append(Activity.Kind.person.rawValue) }
        if let last {
            sql += " AND (created_at, id) < (?, ?)"
            arguments += [last.createdAt, last.id]
        }
        return (sql, arguments)
    }

    /// Returns false when there was nothing to add or it could not be saved.
    @discardableResult
    public func comment(on issue: Int, _ text: String, now: Date = .now) -> Bool {
        guard accepts(text, as: "note") else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        return write { try log(issue, .comment, text, now); return true } ?? false
    }

    func log(_ issue: Int, _ kind: Activity.Kind, _ body: String, _ now: Date) throws {
        try db.run("INSERT INTO activity (issue_id, kind, body, created_at) VALUES (?, ?, ?, ?)", issue, kind.rawValue, body, now)
    }
}
