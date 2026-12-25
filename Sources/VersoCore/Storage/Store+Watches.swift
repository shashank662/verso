import Foundation

extension Store {
    // JSON has no infinity, and a single one would otherwise make the whole value unreadable.
    private static let odd = (infinity: "inf", minus: "-inf", nan: "nan")
    private static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: odd.infinity, negativeInfinity: odd.minus, nan: odd.nan)
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
    private static func decode<T: Decodable>(_ type: T.Type, _ text: String) -> T? {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: odd.infinity, negativeInfinity: odd.minus, nan: odd.nan)
        return try? decoder.decode(type, from: Data(text.utf8))
    }

    func loadWatches() throws {
        watches = try db.query("SELECT id, name, source, rule, every, labels, paused, muted_until, state, checked_at, next_check_at, header_version FROM watches WHERE deleted_at IS NULL ORDER BY id") { row -> Watch? in
            guard let source = Self.decode(WatchSource.self, row.text(2)), let rule = Self.decode(WatchRule.self, row.text(3)) else {
                if !warnedAboutUnreadableWatch, problem == nil {
                    problem = "One of your watches can’t be read. A newer Verso may have made it."
                    warnedAboutUnreadableWatch = true
                }
                return nil
            }
            let waits = postponed[row.int(0)]
            return Watch(id: row.int(0), name: row.text(1), source: source, rule: rule, every: row.double(4), labels: Self.unpacked(row.text(5)), paused: row.bool(6),
                         headerVersion: row.int(11), mutedUntil: row.optionalDate(7), state: Self.decode(WatchState.self, row.text(8)) ?? WatchState(),
                         checkedAt: waits?.checked ?? row.optionalDate(9), nextCheckAt: waits?.next ?? row.optionalDate(10))
        }.compactMap { $0 }
    }

    /// Start it `paused` to finish setting it up, such as storing its request headers, before the first check goes out.
    @discardableResult
    public func addWatch(name: String, source: WatchSource, rule: WatchRule, every: Double = 300, labels: [String] = [], paused: Bool = false,
                         headerVersion: Int = 0, state: WatchState = WatchState()) -> Int? {
        let id = write {
            let id = try db.insert("INSERT INTO watches (name, source, rule, every, labels, paused, header_version, state) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                   name, Self.json(source), Self.json(rule), every, Self.packed(labels), paused, headerVersion, Self.json(state))
            try loadWatches()
            return id
        }
        watchesChanged()
        return id
    }

    /// Saves edits. Watching something else, or watching it differently, starts from a clean slate. What it remembers
    /// is never taken from `watch`: an editor that was open for a while holds an old copy, and going back to that would
    /// repeat an alert. Returns false when it could not be saved.
    @discardableResult
    public func updateWatch(_ watch: Watch) -> Bool {
        guard let old = watches.first(where: { $0.id == watch.id }), old != watch else { return true }
        let fresh = old.source != watch.source || old.rule != watch.rule
        // Only a change that affects checking makes it check right away. Renaming should not.
        let recheck = fresh || old.every != watch.every || old.headerVersion != watch.headerVersion || (old.paused && !watch.paused)
        if recheck { postponed[watch.id] = nil }
        var state = fresh ? WatchState() : old.state
        // Different hours don't change which mail counts. What waited until after work may be due now.
        if case .mail(let address, var picks) = old.source, case .mail(let other, let next) = watch.source,
           address.lowercased() == other.lowercased(), old.rule == watch.rule {
            picks.profile = next.profile
            if picks == next { state = old.state }
        }
        // Changing the switch leaves pipelines and to-dos alone.
        if fresh, let forge = old.source.forge, forge == watch.source.forge, old.source.address == watch.source.address, old.rule == watch.rule {
            state = old.state
            state.talks = nil
        }
        let done: Bool? = write {
            try db.run("UPDATE watches SET name = ?, source = ?, rule = ?, every = ?, labels = ?, paused = ?, header_version = ?, muted_until = ?, state = ?, next_check_at = ? WHERE id = ?",
                       watch.name, Self.json(watch.source), Self.json(watch.rule), watch.every, Self.packed(watch.labels), watch.paused, watch.headerVersion, watch.mutedUntil,
                       Self.json(state), recheck ? Date?.none : old.nextCheckAt, watch.id)
            if fresh { try db.run("DELETE FROM watch_texts WHERE watch_id = ?", watch.id) }
            if old.source != watch.source { try db.run("DELETE FROM samples WHERE watch_id = ?", watch.id) }
            var changedAccount = false
            if case .notion(let before) = old.source, case .notion(let after) = watch.source, before.person != after.person { changedAccount = true }
            if case .mail(let before, _) = old.source, case .mail(let after, _) = watch.source, before.lowercased() != after.lowercased() { changedAccount = true }
            if changedAccount {
                try db.run("DELETE FROM alerts WHERE watch_id = ?", watch.id)
                try loadAlerts()
            }
            try loadWatches()
            return true
        }
        watchesChanged()
        return done ?? false
    }

    public func deleteWatch(_ id: Int) {
        setWatchDeleted(id, at: .now)
    }

    /// A positive version on a deleted row is also the receipt for unfinished Keychain cleanup.
    package func deletedWatchTokens(after id: Int) -> [Int] {
        do { return try db.query("SELECT id FROM watches WHERE id > ? AND deleted_at IS NOT NULL AND header_version > 0 ORDER BY id LIMIT 50", id) { $0.int(0) } }
        catch { problem = "I couldn’t check for old tokens. I’ll try again tomorrow."; return [] }
    }

    package func removedWatchToken(_ id: Int) {
        write { try db.run("UPDATE watches SET header_version = 0 WHERE id = ? AND deleted_at IS NOT NULL", id) }
    }

    /// Undo is available only while the original token is still in place.
    public func restoreWatch(_ id: Int) -> Watch? {
        guard !watches.contains(where: { $0.id == id }) else { return nil }
        setWatchDeleted(id, at: nil)
        return watches.first { $0.id == id }
    }

    private func setWatchDeleted(_ id: Int, at date: Date?) {
        guard write({ () -> Void in
            if let date { try db.run("UPDATE watches SET deleted_at = ? WHERE id = ? AND deleted_at IS NULL", date, id) }
            else { try db.run("UPDATE watches SET deleted_at = NULL WHERE id = ? AND deleted_at IS NOT NULL", id) }
            try loadWatches()
            try loadAlerts()
        }) != nil else { return }
        postponed[id] = nil
        watchesChanged()
    }

    public func fullText(of watch: Int) -> String? {
        (try? db.first("SELECT body FROM watch_texts WHERE watch_id = ?", watch) { $0.text(0) }) ?? nil
    }

    /// Saves the outcome of a check. State and alert go in together or not at all, so a crash can neither repeat an
    /// alert nor lose one. `text` is the full page text, passed only when it changed.
    @discardableResult
    public func record(_ id: Int, state: WatchState, draft: AlertDraft?, sample: Double? = nil, text: String? = nil, next: Date? = nil, now: Date = .now) -> Alert? {
        record(id, state: state, drafts: draft.map { [$0] } ?? [], sample: sample, text: text, next: next, now: now).first
    }

    func record(_ id: Int, state: WatchState, drafts: [AlertDraft], sample: Double?, text: String?, next: Date?, now: Date) -> [Alert] {
        guard let index = watches.firstIndex(where: { $0.id == id }) else { return [] }    // deleted while it was being checked
        let checked = state.offlineSince == nil ? now : watches[index].checkedAt
        let saved: [Int]? = write {
            try db.run("UPDATE watches SET state = ?, checked_at = ?, next_check_at = ? WHERE id = ?", Self.json(state), checked, next, id)
            if let sample, sample.isFinite { try db.run("INSERT OR REPLACE INTO samples (watch_id, at, value) VALUES (?, ?, ?)", id, now, sample) }
            if let text { try db.run("INSERT OR REPLACE INTO watch_texts (watch_id, body) VALUES (?, ?)", id, text) }
            return try drafts.map { try insertAlert($0, watch: id, now) }
        }
        guard let saved else {
            if let next, let index = watches.firstIndex(where: { $0.id == id }) {
                postponed[id] = (checked, next)
                (watches[index].checkedAt, watches[index].nextCheckAt) = (checked, next)
            }
            return []
        }
        postponed[id] = nil
        watches[index].state = state
        watches[index].checkedAt = checked
        watches[index].nextCheckAt = next
        guard !saved.isEmpty else { return [] }
        try? loadAlerts()
        let ids = Set(saved)
        return alerts.filter { ids.contains($0.id) }.reversed()
    }

    public func samples(of watch: Int, limit: Int = 60) -> [Double] {
        ((try? db.query("SELECT value FROM samples WHERE watch_id = ? ORDER BY at DESC LIMIT ?", watch, limit) { $0.double(0) }) ?? []).reversed()
    }

    // MARK: Alerts

    /// The recent list can fill up while a question is still waiting, here or on the phone.
    static let unreadLimit = 500, perWatch = 50

    func loadAlerts() throws {
        let watches = availableWatchIDs()
        alerts = try db.query("""
            WITH recent AS (SELECT id FROM alerts WHERE \(Self.availableAlerts) ORDER BY created_at DESC, id DESC LIMIT 200),
                 unread AS (SELECT id FROM alerts WHERE seen = 0 AND silent = 0 AND \(Self.availableAlerts) ORDER BY created_at DESC, id DESC LIMIT ?)
            SELECT id, watch_id, title, body, details, link, level, created_at, seen, todos FROM alerts
            WHERE id IN (SELECT id FROM recent UNION SELECT id FROM unread) ORDER BY created_at DESC, id DESC
            """, watches, watches, Self.unreadLimit) {
            Alert(id: $0.int(0), watchID: $0.optionalInt(1), title: $0.text(2), body: $0.text(3), details: Self.decode([Detail].self, $0.text(4)) ?? [],
                  link: $0.optionalText(5), level: Alert.Level(rawValue: $0.text(6)) ?? .info, createdAt: $0.date(7), seen: $0.bool(8),
                  todos: Self.decode([Todo].self, $0.text(9)) ?? [])
        }
    }

    /// Only a full page needs another look. Even the number must leave out private mail during work.
    public func unreadAlerts(butOf waiting: Set<Int>) -> Int {
        let unread = alerts.filter { !$0.seen }
        if alerts.count >= Self.unreadLimit,
           let total = try? db.first("""
               SELECT COUNT(*) FROM alerts WHERE seen = 0 AND \(Self.availableAlerts)
               AND (silent = 0 OR id IN (SELECT value FROM json_each(?)))
               """, availableWatchIDs(except: waiting), Self.json(unread.map(\.id)), map: { $0.int(0) }) { return total }
        return unread.count { !($0.watchID.map(waiting.contains) ?? false) }
    }

    private func insertAlert(_ draft: AlertDraft, watch: Int?, _ now: Date) throws -> Int {
        let muted = watch.flatMap { id in watches.first { $0.id == id }?.mutedUntil }.map { $0 > Date.now } ?? false
        let id = try db.insert("INSERT INTO alerts (watch_id, title, body, details, link, level, created_at, todos, silent) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                               watch, draft.title, draft.body, Self.json(draft.details), draft.link, draft.level.rawValue, now, Self.json(draft.todos), draft.silent || muted)
        // Keep the newest of each kind, giving unanswered messages first claim. Scripts without a hook share their own list.
        try db.run("""
            DELETE FROM alerts WHERE id IN (
                SELECT id FROM alerts WHERE watch_id IS ?
                ORDER BY (seen = 0 AND silent = 0) DESC, created_at DESC, id DESC LIMIT -1 OFFSET ?
            )
            """, watch, watch == nil ? Self.unreadLimit : Self.perWatch)
        return id
    }

    /// Puts to-dos from an alert on the board. What became a task before is left alone, however often it is asked for.
    /// Returns the new tasks, or nil when that could not be saved.
    @discardableResult
    public func addTasks(from alert: Int, _ picks: [Int], project: Int, labels: [String] = [], now: Date = .now) -> [Int]? {
        guard let column = firstOpenColumn(of: project) else { return nil }
        return write {
            guard let (title, date, saved) = try db.first("SELECT title, created_at, todos FROM alerts WHERE id = ? AND \(Self.availableAlerts)", alert, availableWatchIDs(), map: { ($0.text(0), $0.date(1), $0.text(2)) }),
                  var todos = Self.decode([Todo].self, saved) else { throw CheckProblem("That alert is no longer there") }
            var added: [Int] = []
            // The last one first, because new tasks go to the top. So they end up in their own order.
            for pick in Set(picks).sorted(by: >) where todos.indices.contains(pick) && todos[pick].task == nil {
                let todo = todos[pick], short = WatchJudge.clip(todo.text, to: 160)
                let details = [short == todo.text ? nil : todo.text, todo.whose == .mine ? nil : todo.who.map { "For \($0)." },
                               todo.link ?? "From “\(title.trimmingPrefix("Notes are ready: "))”, \(date.formatted(.dateTime.day().month(.wide).year()))."].compactMap { $0 }
                // A task has one person. With two names on it, or none that is certain, whoever reads it has to decide.
                let who = hasPeople && todo.whose == .others ? todo.who.flatMap { $0.contains(" and ") ? nil : $0 } ?? "" : ""
                let task = try insertIssue(title: short, project: project, column: column, kind: .task, priority: .medium, labels: labels, due: todo.due.flatMap(Due.init(text:)), details: details.joined(separator: "\n\n"),
                                           person: People.meant(by: who, among: people) ?? who, now: now)
                todos[pick].task = task
                added.insert(task, at: 0)
            }
            try loadIssues(now: now)
            try db.run("UPDATE alerts SET todos = ? WHERE id = ?", Self.json(todos), alert)
            try loadAlerts()
            return added
        }
    }

    /// For Undo: takes them off the board again, so they can be added once more.
    public func takeBack(_ tasks: [Int], from alert: Int, now: Date = .now) {
        let done: Void? = write {
            for task in tasks { try markDeletion(.issue(task), at: now) }
            if let saved = try db.first("SELECT todos FROM alerts WHERE id = ?", alert, map: { $0.text(0) }), var todos = Self.decode([Todo].self, saved) {
                for i in todos.indices where todos[i].task.map(tasks.contains) == true { todos[i].task = nil }
                try db.run("UPDATE alerts SET todos = ? WHERE id = ?", Self.json(todos), alert)
            }
            try loadIssues(); try loadReminders(); try loadAlerts()
        }
        if done != nil { remindersChanged() }
    }

    public func markAlertsSeen(butOf waiting: Set<Int> = []) { markAlertsSeen(on: Set(alerts.map(\.id)), butOf: waiting) }

    public func markAlertsSeen(on page: Set<Int>, butOf waiting: Set<Int> = []) {
        // The list or the work hours may have changed since the page was drawn.
        let ids = Set(alerts.lazy.filter { !$0.seen && page.contains($0.id) && $0.watchID.map(waiting.contains) != true }.map(\.id))
        guard !ids.isEmpty else { return }
        let saved = write { try db.run("UPDATE alerts SET seen = 1 WHERE id IN (SELECT value FROM json_each(?))", Self.json(ids)) }
        // An older alert must stay on the page long enough to be read.
        guard saved != nil else { return }
        var page = alerts
        for i in page.indices where ids.contains(page[i].id) { page[i].seen = true }
        alerts = page
    }

    public func markAlertSeen(_ id: Int) { markAlertsSeen(on: [id]) }

    public func clearAlerts(butOf waiting: Set<Int> = []) { clearAlerts(on: Set(alerts.map(\.id)), butOf: waiting) }

    public func clearAlerts(on page: Set<Int>, butOf waiting: Set<Int> = []) {
        guard !page.isEmpty else { return }
        // Take the boundary from the page that was drawn, even if a newer alert has pushed a row off it.
        // A script can arrive late with an old date. Its id still puts it after the page.
        write {
            try db.run("""
                WITH page AS MATERIALIZED (SELECT id, created_at FROM alerts WHERE id IN (SELECT value FROM json_each(?)))
                DELETE FROM alerts WHERE \(Self.availableAlerts) AND (
                    id IN (SELECT id FROM page) OR (
                        (seen = 1 OR silent = 1) AND id < (SELECT MAX(id) FROM page)
                        AND (created_at, id) < (SELECT created_at, id FROM page ORDER BY created_at, id LIMIT 1)
                    )
                )
                """, Self.json(page), availableWatchIDs(except: waiting))
            try loadAlerts()
        }
    }

    /// If a watch could not be read, neither could its privacy rules. Leave its alerts untouched until it can be read again.
    private static let availableAlerts = "(watch_id IS NULL OR watch_id IN (SELECT value FROM json_each(?)))"
    private func availableWatchIDs(except waiting: Set<Int> = []) -> String {
        Self.json(watches.compactMap { waiting.contains($0.id) ? nil : $0.id })
    }

    // MARK: Events from scripts

    private static let longAgo = Date(timeIntervalSince1970: 1_577_836_800)    // 2020

    /// The watch that collects events sent with `--hook key`.
    public func hookWatch(_ name: String) -> Watch? {
        watches.first { if case .hook(let key) = $0.source { key.caseInsensitiveCompare(name) == .orderedSame } else { false } }
    }

    enum Filing { case duplicate, needsConnection, filed(Alert?) }

    /// Every receipt goes in with its event. Only after the whole portion commits may any of the files go.
    func fileEvents(_ events: [InboxEvent], connected: Set<String>, now: Date = .now) -> [Filing]? {
        let known = watches.count
        var changed = Set<InboxEvent.Kind>()
        let result: [Filing]? = write {
            var filed: [Filing] = []
            var names = hasPeople ? people : nil
            for event in events {
                if event.type == .connect, !connected.contains(event.id) {
                    let seen = try db.first("SELECT 1 FROM received WHERE event_id = ?", event.id) { $0.int(0) }
                    filed.append(seen == nil ? .needsConnection : .duplicate)
                    continue
                }
                guard try db.run("INSERT OR IGNORE INTO received (event_id, at) VALUES (?, ?)", event.id, now) == 1 else {
                    filed.append(.duplicate)
                    continue
                }
                changed.insert(event.type)
                filed.append(.filed(try fileEvent(event, names: &names, now: now)))
            }
            if changed.contains(.idea) { try loadIdeas() }
            if changed.contains(.task) { try loadIssues(now: now) }
            if changed.contains(.remind) { try loadReminders() }
            if changed.contains(.notify) { try loadAlerts() }
            return filed
        }
        guard let result else { return nil }
        if watches.count != known { watchesChanged() }
        if changed.contains(.remind) { remindersChanged() }
        return result
    }

    private func fileEvent(_ event: InboxEvent, names: inout [String]?, now: Date) throws -> Alert? {
        // "Tomorrow" is the day after it was said, even if the file waited for days.
        let when = event.at.flatMap { $0 <= now && $0 > Self.longAgo ? $0 : nil } ?? now
        let parse = QuickParse(now: when, calendar: calendar, people: names)
        switch event.type {
        case .connect: break
        case .idea:
            let parsed = parse.idea(event.title)
            _ = try insertIdea(parsed.title.isEmpty ? event.title : parsed.title, labels: parsed.labels, now: when)
        case .task:
            let parsed = parse.issue(event.title)
            guard let project = projects.first, let column = firstOpenColumn(of: project.id) else { throw CheckProblem("There is no project to add it to") }
            _ = try insertIssue(title: parsed.title, project: project.id, column: column, kind: parsed.kind, priority: parsed.priority, labels: parsed.labels,
                                due: parsed.due, details: event.body, person: parsed.person, now: when)
            if !parsed.person.isEmpty, names?.contains(parsed.person) == false { names?.append(parsed.person) }
        case .remind:
            let parsed = parse.reminder(event.title)
            let ring = parsed.due.flatMap { due in
                ReminderPlan.lateStart(of: due, now: now, calendar: calendar) ?? (due.date(calendar: calendar) <= now ? now + 10 : nil)
            }
            _ = try insertReminder(title: parsed.title, due: parsed.due, repeats: parsed.repeats, notes: event.body, labels: parsed.labels, issue: nil, now: when, firstRing: ring)
        case .notify:
            var watch = event.hook.flatMap { hookWatch($0) }
            if let hook = event.hook, watch == nil {
                let source = WatchSource.hook(key: hook)
                let id = try db.insert("INSERT INTO watches (name, source, rule, every) VALUES (?, ?, ?, 0)", hook, Self.json(source), Self.json(WatchRule.everything))
                watch = Watch(id: id, name: hook, source: source, rule: .everything, every: 0)
                if let watch { watches.append(watch) }
            }
            if watch?.paused == true { return nil }
            var draft = AlertDraft(title: event.title, body: event.body, details: event.details, link: event.link, level: event.level)
            if var watch, let index = watches.firstIndex(where: { $0.id == watch.id }) {
                watch.state.value = event.title
                draft = WatchJudge.limit(draft, &watch.state, now)
                try db.run("UPDATE watches SET state = ?, checked_at = ? WHERE id = ?", Self.json(watch.state), when, watch.id)
                watch.checkedAt = when
                watches[index] = watch
            }
            let id = try insertAlert(draft, watch: watch?.id, when)
            if !draft.silent {
                return Alert(id: id, watchID: watch?.id, title: draft.title, body: draft.body, details: draft.details, link: draft.link,
                             level: draft.level, createdAt: when, seen: false)
            }
        }
        return nil
    }
}

extension Store {
    /// A link can lead straight to a comment or a change. Both open the same request.
    public nonisolated static func requestKey(_ url: URL) -> String? {
        if let page = Notion.pageID(url.absoluteString) { return Notion.key(page) }
        guard let server = Fetcher.server(of: url.absoluteString), url.user == nil, url.password == nil else { return nil }
        let path = url.path()
        guard path.utf8.count <= 2048, let match = path.prefixMatch(of: /\/(?:[^\/]+\/){2,}-\/merge_requests\/[0-9]+(?=\/|$)|\/[^\/]+\/[^\/]+\/pull\/[0-9]+(?=\/|$)/) else { return nil }
        return server + match.output
    }

    var openedRequests: [String: Date] { Self.decode([String: Date].self, setting("openedRequests") ?? "{}") ?? [:] }

    public func visited(_ url: URL, now: Date = .now) {
        guard let key = Self.requestKey(url) else { return }
        var opened = openedRequests
        opened[key] = now
        if opened.count > 50, let oldest = opened.min(by: { $0.value < $1.value }) { opened[oldest.key] = nil }
        write {
            try db.run("INSERT OR REPLACE INTO settings (key, value) VALUES ('openedRequests', ?)", Self.json(opened))
            for i in watches.indices where watches[i].state.talks?[key] != nil {
                watches[i].state.talks?[key]?.opened(now)
                try db.run("UPDATE watches SET state = ? WHERE id = ?", Self.json(watches[i].state), watches[i].id)
            }
        }
    }
}
