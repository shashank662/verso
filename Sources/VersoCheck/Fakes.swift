import AppKit
@testable import VersoCore
@testable import VersoUI

/// Stands in for macOS notifications and remembers what it was asked to do.
@MainActor
final class FakeNotifier: Notifier {
    var onResponse: (NotificationResponse) -> Void = { _ in }
    var allowed: Bool? = true
    var planned: [PlannedRing] = []
    var posted: [Alert] = []
    /// What the lock screen shows, and how often something new came up there.
    var locked: [LockedCopy] = [], lockedNews = 0
    func showWhileLocked(_ copies: [LockedCopy]) { lockedNews += copies.count { !locked.contains($0) }; locked = copies }
    var summaries: [String] = []
    var asked = 0
    func isAllowed() async -> Bool? { allowed }
    /// The question stays on screen until this is false.
    var waits = false
    func ask() async -> Bool {
        asked += 1
        while waits { try? await Task.sleep(for: .milliseconds(20)) }
        if allowed == nil { allowed = true }
        return allowed ?? false
    }
    var plans = 0
    /// Turns everything down, as macOS does once notifications are switched off.
    var refuses = false
    /// Takes on no more than this many, the way macOS does.
    var limit = Int.max
    private var booked: Set<String> = []
    func hasBooked(_ ring: PlannedRing) -> Bool { booked.contains(ring.id) }
    /// Reminder notifications still on screen: the reminder, and when it rang.
    var shown: [(id: Int, rang: String)] = []
    func plan(_ rings: [PlannedRing], sound: Bool, replacing: Bool) { planned = Array(rings.prefix(limit)); booked.formUnion(planned.map(\.id)); plans += 1 }
    func post(_ alert: Alert, sound: Bool, refused: @escaping @MainActor () -> Void) { if refuses { refused() } else { posted.append(alert) } }
    func post(summary: String, body: String, sound: Bool, refused: @escaping @MainActor () -> Void) { if refuses { refused() } else { summaries.append(summary) } }
    func clearReminders(where isOver: @escaping @MainActor (Int, String) -> Bool) { shown.removeAll { isOver($0.id, $0.rang) } }
}

extension Store {
    /// Something that has happened, the way a script reports it.
    func happen(_ title: String, _ level: Alert.Level = .info) -> Alert {
        var event = InboxEvent(type: .notify, title: title)
        event.level = level
        if case .filed(let alert?) = fileEvents([event], connected: [])?.first { return alert }
        return Alert(id: 0, title: "", body: "", details: [], level: level, createdAt: .now, seen: true)
    }
}

/// A Keychain that can say no.
final class FussySecrets: Secrets, @unchecked Sendable {
    func entry(for watch: Int) -> SecretEntry?? { isLocked ? nil : memory.entry(for: watch) }
    private let memory = MemorySecrets()
    var refuses = false
    var isLocked = false
    func headers(for watch: Int, at address: String) -> [String: String]? { isLocked ? nil : memory.headers(for: watch, at: address) }
    func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool {
        !refuses && !isLocked && memory.replace(old, with: headers, for: watch, at: address)
    }
    @discardableResult func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { refuses || isLocked ? false : memory.set(headers, for: watch, at: address) }
}

/// A believable amount of made-up data.
@MainActor
enum Demo {
    static func fill(_ store: Store, voice: URL?) async throws {
        let now = Date.now, day = 86400.0, calendar = store.calendar
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * day) }
        func due(_ days: Int, _ minutes: Int? = nil) -> Due { var d = Due(now, hasTime: false, calendar: calendar).adding(days: days, calendar: calendar); d.minutes = minutes; return d }

        // Ideas
        store.addIdea("Swap the loading spinner for a skeleton of the actual quiz card, so the page never jumps.", labels: ["work", "quiz"], now: ago(0.02))
        store.addIdea("Gift idea for dad: the old cricket scorecards, framed", labels: ["family"], now: ago(0.08))
        store.addIdea("Read https://www.sqlite.org/wal.html properly some time. The part about checkpoints explains the slow writes.", labels: ["learning"], now: ago(1.1))
        store.addIdea("Blog post: what I learned from moving a cron job to an event queue\n\nStart with the 3 am page. Then the retry storm. End with the graph.", labels: ["writing"], now: ago(1.3))
        store.addIdea("Try the ramen place next to the metro", now: ago(3))
        store.addIdea("One keyboard shortcut to mute every notification for the length of the current meeting", labels: ["work"], now: ago(4.2))
        let pinned = store.addIdea("Wi-Fi at the studio: ask at the desk, it changes monthly", now: ago(20))
        if let pinned { store.setPinned(pinned, true) }
        if let voice {
            let raw = VoiceFiles.newURL(in: store.home.voice, now: ago(0.05))
            try FileManager.default.copyItem(at: voice, to: raw)
            if let done = await VoiceFiles.finish(raw), let id = store.addVoice(file: done.file, duration: done.duration, peaks: done.peaks, labels: ["quiz"], now: ago(0.05)) {
                store.setTranscript(id, .done, text: "What if the quiz page preloaded the next question while the student is still answering the current one?")
            }
        }

        // Tasks
        let me = store.projects[0].id, columns = store.columns(of: me)
        func task(_ title: String, _ column: Int, _ kind: IssueKind = .task, _ priority: Priority = .medium, _ labels: [String] = [], due: Due? = nil, days: Double = 2) -> Int? {
            store.addIssue(title: title, project: me, column: columns[column].id, kind: kind, priority: priority, labels: labels, due: due, now: ago(days))
        }
        _ = task("Renew passport before the March trip", 0, .task, .high, ["family"], due: due(9))
        _ = task("Write the migration plan for the reports service", 0, .story, .medium, ["work"], due: due(3))
        _ = task("Compare broadband plans", 0, .task, .low)
        let bug = task("Quiz timer keeps running when the tab is in the background", 1, .bug, .urgent, ["quiz", "work"], due: due(-2), days: 6)
        _ = task("Draft talk outline for the January meetup", 1, .task, .medium, ["writing"], due: due(12))
        _ = task("Alert when the nightly export is over 30 minutes late", 2, .story, .high, ["work"], days: 5)
        if let bug {
            store.addStep(to: bug, title: "Reproduce on a phone"); store.addStep(to: bug, title: "Use the server’s end time"); store.addStep(to: bug, title: "Add a test for a sleeping tab")
            if let first = store.steps(of: bug).first { store.setStep(first.id, done: true) }
            store.comment(on: bug, "Only happens when the tab was hidden for more than a minute.", now: ago(1))
            if var issue = store.issue(bug) { issue.details = "The countdown is driven by setInterval, which browsers slow down for hidden tabs. Switch to comparing against the end time on every tick."; store.updateIssue(issue) }
        }

        // Reminders
        store.addReminder(title: "Send the invoice", due: due(-1, 11 * 60), labels: ["work"], now: ago(4))
        store.addReminder(title: "Drink water and stretch", due: due(1, 9 * 60 + 30), repeats: .daily, now: ago(30))
        store.addReminder(title: "Call mom", due: due(1, 18 * 60), labels: ["family"])
        store.addReminder(title: "Pay the electricity bill", due: due(4), repeats: .monthly(day: due(4).day), notes: "The app fails on the first try. Use the website.")
        store.addReminder(title: "Return the library books")

        // Watches, as they look after running for a while
        func watch(_ name: String, _ source: WatchSource, _ rule: WatchRule, _ value: String?, _ number: Double? = nil, labels: [String] = [], samples: [Double] = [], change: (inout WatchState) -> Void = { _ in }) {
            var state = WatchState(); state.value = value; state.number = number; state.digest = "x"; change(&state)
            guard let id = store.addWatch(name: name, source: source, rule: rule, every: 300, labels: labels) else { return }
            for (i, sample) in samples.enumerated() { store.record(id, state: state, draft: nil, sample: sample, now: now.addingTimeInterval(Double(i - samples.count) * 300)) }
            store.record(id, state: state, draft: nil, sample: number, next: now.addingTimeInterval(9999), now: now.addingTimeInterval(-130))
        }
        watch("Reliance", .price(symbol: "RELIANCE.NS"), .below(1240), "₹1,235.00", 1235, labels: ["money"], samples: [1262, 1259, 1260, 1255, 1251, 1253, 1246, 1248, 1241, 1238, 1235])
        watch("Status page", .site(url: "https://status.example.com"), .outage, "Up, 212 ms", 212, labels: ["work"], samples: [205, 220, 214, 240, 208, 211, 219, 212])
        watch("Export job", .command(line: "cat ~/export/last-run.txt", pick: ""), .changes, nil) { $0.failures = 3; $0.problem = "It exited with 1: No such file or directory"; $0.problemReported = true }
        watch("Concert tickets", .page(url: "https://tickets.example.com/hall"), .lacks("Sold out"), "Sold out. Join the waiting list", labels: ["family"])
        watch("deploys", .hook(key: "deploys"), .everything, "Deploy finished")
        if let first = store.watches.first(where: { $0.name == "Reliance" }) {
            store.record(first.id, state: first.state, draft: AlertDraft(title: "Reliance is below 1,240", body: "₹1,235.00, was ₹1,241.20 (−0.5%)", details: [Detail("Name", "Reliance Industries Limited"), Detail("Today", "−2.1% from ₹1,262.00"), Detail("Day range", "₹1,233.10 to ₹1,263.40")], link: "https://finance.yahoo.com/quote/RELIANCE.NS"), next: now.addingTimeInterval(9999), now: now.addingTimeInterval(-240))
        }
        if let export = store.watches.first(where: { $0.name == "Export job" }) {
            store.record(export.id, state: export.state, draft: AlertDraft(title: "Can’t check Export job", body: "It exited with 1: No such file or directory. You’ll hear from this watch again once it works.", details: [Detail("Reason", "It exited with 1: No such file or directory"), Detail("Last good value", "none yet")], level: .warning), next: now.addingTimeInterval(9999), now: now.addingTimeInterval(-3900))
        }

        // A few months of finished things
        let finished = ["Book the dentist", "Fix the flaky login test", "Cancel the unused subscription", "Review the caching pull request", "Order printer paper", "Back up the photos", "Ship the new onboarding screen"]
        for (i, title) in finished.enumerated() {
            let when = ago(Double(i * i) * 2.4 + 0.1)
            if i % 3 == 1, let id = store.addReminder(title: title, now: when.addingTimeInterval(-day)) { store.completeReminder(id, now: when) }
            else if let id = store.addIssue(title: title, project: me, kind: i == 1 ? .bug : .task, labels: i % 2 == 0 ? ["work"] : [], now: when.addingTimeInterval(-2 * day)) { store.finishIssue(id, now: when) }
        }
        try store.reloadAll()
    }
}

/// Runs the real decoder and watch against made-up data, without opening a socket.
final class PretendNotion: @unchecked Sendable {
    private let lock = NSLock()
    private var stage = 0
    func assign() { lock.withLock { stage = 1 } }
    func expire() { lock.withLock { stage = 2 } }
    static let token = "pretend_notion_key"
    static let page = "https://www.notion.so/00000000000000000000000000000002"
    static let due = Due(.now, hasTime: false, calendar: .current).adding(days: 1, calendar: .current).text

    var client: Notion {
        Notion { [self] path, headers, _ in
            let stage = lock.withLock { self.stage }
            guard stage != 2, headers == Notion.headers(Self.token).merging(["Notion-Version": "2026-12-01", "Content-Type": "application/json"], uniquingKeysWith: { _, new in new }) else {
                return FetchReply(status: 401, body: Data())
            }
            let text: String
            switch path {
            case "users/me": text = #"{"bot":{"owner":{"type":"user","user":{"id":"me"}}}}"#
            case "search": text = #"{"results":[{"id":"tasks","title":[{"plain_text":"Launch checklist"}]},{"id":"studio","title":[{"plain_text":"Design studio"}]}],"has_more":false}"#
            case "data_sources/tasks": text = #"{"properties":{"Owner":{"type":"people"},"Status":{"type":"status"},"Due":{"type":"date"}}}"#
            case let path where path.hasPrefix("data_sources/tasks/query"):
                func page(_ number: Int, _ title: String, _ status: String, _ due: String?) -> String {
                    let id = String(format: "%032d", number), date = due.map { #"{"start":"\#($0)"}"# } ?? "null"
                    return #"{"id":"\#(id)","url":"https://www.notion.so/\#(id)","last_edited_time":"2026-01-01T01:00:00Z","last_edited_by":{"id":"other"},"in_trash":false,"properties":{"Name":{"type":"title","title":[{"plain_text":"\#(title)"}]},"Owner":{"type":"people","people":[{"id":"me"}]},"Due":{"type":"date","date":\#(date)},"Status":{"type":"status","status":{"name":"\#(status)"}}}}"#
                }
                var rows = [page(1, "Review release notes", "In progress", nil), page(3, "Update the help page", "In review", Due(.now, hasTime: false, calendar: .current).text)]
                if stage == 1 { rows.append(page(2, "Fix login", "To do", Self.due)) }
                text = #"{"results":[\#(rows.joined(separator: ","))],"has_more":false,"request_status":{"type":"complete"}}"#
            case let path where path.hasPrefix("comments?"): text = #"{"results":[],"has_more":false}"#
            default: return FetchReply(status: 404, body: Data())
            }
            return FetchReply(status: 200, body: Data(text.utf8))
        }
    }
}
