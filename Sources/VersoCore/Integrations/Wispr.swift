import Darwin
import Foundation

/// The notes Wispr Flow makes of the user's meetings, read from its own database on this Mac. So nothing is sent anywhere, there
/// is nothing to sign in to, and it works offline. Verso only ever reads there.
///
/// What that database looks like is Wispr's own business and may change with any of its updates. Whatever is used here is
/// checked first, and when it doesn't fit any more, the watch says so instead of guessing.
public enum Wispr {
    public static let folder = URL.applicationSupportDirectory.appending(path: "Wispr Flow", directoryHint: .isDirectory)
    /// Opens the page with all notes.
    static let home = "wispr-flow://open/notetaker"

    public static func isInstalled(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: file(folder).path) }
    private static func file(_ folder: URL) -> URL { folder.appending(path: "flow.sqlite") }

    /// Meetings longer ago are no news, for example when Wispr Flow fetches those from another Mac.
    private static let newsworthy = 7 * 86400.0
    /// The latest meeting is told right after connecting, so it is plain to see that it works. Unless it is old.
    private static let recent = 2 * 86400.0
    private static let needed: Set = ["id", "title", "createdAt", "isDeleted", "summary", "summaryReady"]

    // MARK: Looking

    /// Looks for notes that are ready. `known` is what the watch remembers from last time.
    static func check(in folder: URL, etag: String?, known: WatchState, now: Date = .now) -> CheckResult {
        let file = file(folder), changed = "Wispr Flow keeps its notes differently since an update, so they can’t be read any more"
        guard let stamp = stamp(of: file, now) else { return .unreadable("Wispr Flow isn’t on this Mac") }
        if stamp == etag { return .same }
        // While Wispr Flow is closed there is nothing new, and opening its database would leave files behind in its folder.
        if isClosed(file) { return known.value == nil ? .unreadable("Wispr Flow has to be open for its notes to be read") : .same }
        do {
            let db = try Database(reading: file.path)
            defer { db.close() }
            let columns = Set(try db.query("SELECT name FROM pragma_table_info('Meetings')") { $0.text(0) })
            guard needed.isSubset(of: columns), try db.first("SELECT COUNT(*) > 0 AND COUNT(strftime('%s', createdAt)) = 0 FROM Meetings", map: { $0.bool(0) }) != true else { return .unreadable(changed) }
            func maybe(_ name: String) -> String { columns.contains(name) ? name : "NULL" }
            let meetings = try db.query("""
                SELECT id, title, CAST(strftime('%s', createdAt) AS REAL) AS start, summary, \(maybe("recordedMs")), \(maybe("shareSlug")), \(maybe("speakerMap")), \(maybe("identityContacts"))
                FROM Meetings WHERE isDeleted = 0 AND summaryReady = 1 AND LENGTH(summary) > 0 AND COALESCE(\(maybe("isTourDemo")), 0) = 0 AND start > ?
                ORDER BY start DESC, id LIMIT 100
                """, now.timeIntervalSince1970 - newsworthy) {
                    Meeting(id: $0.text(0), title: $0.text(1), start: $0.date(2), notes: $0.text(3), length: $0.double(4) / 1000, slug: $0.optionalText(5),
                            speakers: object($0.optionalText(6)), contacts: object($0.optionalText(7)))
                }
            return .found(finding(meetings, stamp: stamp, known: known, now: now))
        } catch {
            let isRefused = (error as? DatabaseError).map { [3, 14, 23].contains($0.code & 0xff) } == true    // not permitted, can't open, not authorised
            return .unreadable(isRefused ? "macOS doesn’t let Verso open Wispr Flow’s notes" : "Wispr Flow’s notes can’t be read right now")
        }
    }

    /// Different whenever something was written, and once an hour in any case.
    private static func stamp(of file: URL, _ now: Date) -> String? {
        func mark(_ path: String) -> String? {
            var info = stat()
            return stat(path, &info) == 0 ? "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)/\(info.st_size)" : nil
        }
        return mark(file.path).map { "\($0) \(mark(file.path + "-wal") ?? "-") \(Int(now.timeIntervalSince1970 / 3600))" }
    }

    /// Its newest entries are in a second file for as long as somebody has the database open. Whether it works that way at all is
    /// written at the beginning of the first.
    private static func isClosed(_ file: URL) -> Bool {
        guard !FileManager.default.fileExists(atPath: file.path + "-wal"), let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 20)) ?? Data()
        return head.count == 20 && head[18] == 2
    }

    struct Meeting {
        var id: String, title: String, start: Date, notes: String
        var length = 0.0, slug: String?, speakers: [String: Any] = [:], contacts: [String: Any] = [:]
        var newsID: String { "meeting-\(id)" }
    }

    private static func object(_ json: String?) -> [String: Any] { json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:] }

    /// `meetings` with the latest first. Each gets an alert of its own, one after the other: the ones still to come are left out,
    /// and it looks again right away.
    static func finding(_ meetings: [Meeting], stamp: String, known: WatchState, now: Date) -> Finding {
        let own = Own(meetings)
        var waiting: [String]
        if known.catchingUp == true {
            // The first look after leave gives one summary, with every meeting still available in the list.
            waiting = []
        } else if let before = known.seenItems.map(Set.init) {
            waiting = meetings.map(\.newsID).filter { !before.contains($0) }.dropLast()
        } else {
            // The first look knows them all already, but for the latest.
            waiting = meetings.first.flatMap { now.timeIntervalSince($0.start) < recent ? [$0.newsID] : nil } ?? []
        }
        var finding = Finding(value: meetings.isEmpty ? "No meetings lately" : "\(meetings.count) this week", details: meetings.first.map { [Detail("Latest", $0.title)] } ?? [], link: home)
        finding.news = meetings.filter { !waiting.contains($0.newsID) }.map { news(about: $0, own) }
        if waiting.isEmpty { finding.etag = stamp } else { finding.again = 2 }
        return finding
    }

    private static func news(about meeting: Meeting, _ own: Own) -> News {
        let people = People(of: meeting, own), todos = todos(in: meeting.notes, people), title = WatchJudge.clip(plain(meeting.title, people), to: 120)
        var when = meeting.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        if meeting.length >= 60 { when += ", " + WatchJudge.duration(meeting.length) }
        let isShareable = meeting.slug?.wholeMatch(of: /[A-Za-z0-9_-]{8,200}/) != nil
        return News(id: meeting.newsID, alert: AlertDraft(
            title: title.isEmpty ? "Your meeting notes are ready" : "Notes are ready: \(title)", body: gist(of: meeting.notes, people), details: [Detail("Meeting", when)],
            link: isShareable ? "\(home)/shared/\(meeting.slug ?? "")" : home,
            // It waits for an answer when there may be something to do, and otherwise leaves by itself.
            level: todos.contains { $0.whose != .others } ? .info : .good, todos: todos), date: meeting.start + meeting.length)
    }

    // MARK: Who is who

    enum Person: Equatable {
        case me, named(String)
        /// A voice that Wispr Flow can tell from the others, but not whose it is.
        case voice(String)
        case nobody

        var words: String {
            switch self {
            case .me: "you"
            case .named(let name): name
            case .voice(let number): "Speaker \(number)"
            case .nobody: "somebody"
            }
        }
    }

    /// How Wispr Flow knows the user. Not every meeting says so, but it is the same person in all of them.
    struct Own {
        private var ids: Set<String> = [], names: Set<String> = []

        init(_ meetings: [Meeting]) {
            for meeting in meetings {
                for case let entry as [String: Any] in meeting.contacts.values {
                    guard let contact = entry["contact"] as? [String: Any], contact["isSelf"] as? Bool == true else { continue }
                    add(contact["id"], contact["displayName"])
                }
                for case let person as [String: Any] in (meeting.speakers["people"] as? [String: Any] ?? [:]).values where person["origin"] as? String == "self" { add(person["contactId"], person["name"]) }
            }
        }

        private mutating func add(_ id: Any?, _ name: Any?) {
            if let id = id as? String, !id.isEmpty { ids.insert(id) }
            if let name = (name as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !name.isEmpty, name != "you" { names.insert(name) }
        }

        func has(id: Any?) -> Bool { (id as? String).map(ids.contains) ?? false }
        /// By the full name, or by the first name alone.
        func has(name: String) -> Bool {
            let name = name.trimmingCharacters(in: .whitespaces).lowercased()
            return names.contains(name) || (!name.isEmpty && !name.contains(" ") && names.contains { $0.hasPrefix(name + " ") })
        }
    }

    /// The people in one meeting.
    struct People {
        private var voices: [String: Person] = [:], contacts: [String: Person] = [:]
        private let own: Own

        init(of meeting: Meeting, _ own: Own) {
            self.own = own
            let known = meeting.speakers["people"] as? [String: Any] ?? [:]
            func person(_ id: String?) -> Person? {
                guard let entry = id.flatMap({ known[$0] }) as? [String: Any] else { return nil }
                if entry["origin"] as? String == "self" || own.has(id: entry["contactId"]) { return .me }
                return (entry["name"] as? String).map(named)
            }
            for (voice, links) in meeting.speakers["assignments"] as? [String: Any] ?? [:] {
                // What the user said counts most, then what Wispr Flow is most sure of.
                guard let links = links as? [String: Any] else { continue }
                voices[voice] = person(["user", "dom", "mic", "llm"].compactMap { links[$0] as? String }.first)
            }
            for (id, entry) in known { if let contact = (entry as? [String: Any])?["contactId"] as? String { contacts[contact] = person(id) } }
        }

        func named(_ name: String) -> Person {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let voice = name.wholeMatch(of: /Speaker (\d+)/) { return .voice(String(voice.1)) }
            return name.isEmpty ? .nobody : own.has(name: name) ? .me : .named(name)
        }

        /// `<@speaker:2>`, `<@person0:n=Ada%20Lovelace>` or `<@person0:c=…>`, the way Wispr Flow writes them into its notes.
        func find(_ mention: some StringProtocol) -> Person {
            let parts = String(mention).trimmingCharacters(in: CharacterSet(charactersIn: "<@>")).split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return .nobody }
            if parts[0] == "speaker" { return voices[parts[1]] ?? .voice(parts[1]) }
            if parts[1].hasPrefix("n=") { return named(String(parts[1].dropFirst(2)).removingPercentEncoding ?? "") }
            guard parts[1].hasPrefix("c=") else { return .nobody }
            let id = String(parts[1].dropFirst(2))
            return own.has(id: id) ? .me : contacts[id] ?? .nobody
        }
    }

    // MARK: Reading the notes

    /// Without the signs of Markdown, and with names in place of mentions.
    static func plain(_ text: some StringProtocol, _ people: People) -> String {
        String(text).replacing(/<@[^>]*>/) { people.find($0.output).words }.replacing(/\[([^\]]+)\]\([^)\s]*\)/) { $0.output.1 }
            .replacing(/\*\*|`/, with: "").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func isBullet(_ line: some StringProtocol) -> Bool { String(line).prefixMatch(of: /(?:[-*•]|\d+[.)])\s/) != nil }

    /// What it was about: the first paragraph, or else the first point.
    static func gist(of notes: String, _ people: People) -> String {
        let lines = notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        func isText(_ line: String) -> Bool { !line.isEmpty && !line.hasPrefix("#") && !isBullet(line) }
        let paragraph = lines.drop { !isText($0) }.prefix(while: isText)
        let text = paragraph.isEmpty ? lines.first(where: isBullet).map { String($0.trimmingPrefix(/\S+\s+/)) } ?? "" : paragraph.joined(separator: " ")
        return WatchJudge.clip(plain(text, people), to: 300)
    }

    /// The next steps: “- (<@speaker:0>) Send the numbers to Ada”.
    static func todos(in notes: String, _ people: People) -> [Todo] {
        var isInside = false, result: [Todo] = []
        for line in notes.split(whereSeparator: \.isNewline) where result.count < 40 {
            if line.hasPrefix("#") { isInside = line.firstMatch(of: /(?i)\b(?:next steps?|action items?|to-?dos?|follow-?ups?)\b/) != nil; continue }
            // An indented line only explains the one above it, and a box with a cross is done.
            guard isInside, let point = line.wholeMatch(of: /(?:[-*•]|\d+[.)])\s+(?:\[([ xX])\]\s*)?(.+)/), point.output.1?.lowercased() != "x" else { continue }
            var text = point.output.2, whom: [Person] = []
            if let bracket = text.prefixMatch(of: /\(((?:<@[^>]*>|[^()<]){1,200})\)\s*[:–—-]?\s*/) {
                let mentions = bracket.output.1.matches(of: /<@[^>]*>/).map { people.find($0.output) }
                whom = mentions.isEmpty ? [people.named(String(bracket.output.1))] : mentions
                text = text[bracket.range.upperBound...]
            }
            let words = plain(text, people)
            guard !words.isEmpty else { continue }
            let isKnown = whom.contains { if case .named = $0 { true } else { false } }
            let who = whom.filter { $0 != .nobody }.map { $0 == .me ? "You" : $0.words }.joined(separator: " and ")
            result.append(Todo(WatchJudge.clip(words, to: 400), whose: whom.contains(.me) ? .mine : isKnown ? .others : .unclear, who: who.isEmpty ? nil : who))
        }
        return result
    }
}
