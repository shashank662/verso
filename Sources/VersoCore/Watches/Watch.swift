import CryptoKit
import Foundation

/// Where a watch gets its information.
public enum WatchSource: Hashable, Codable, Sendable {
    /// A stock, currency or crypto ticker, such as RELIANCE.NS or BTC-USD.
    case price(symbol: String)
    /// The readable text of a web page.
    case page(url: String)
    /// One value inside a JSON response.
    case json(url: String, path: String)
    /// Whether a site answers at all.
    case site(url: String)
    /// New entries in an RSS or Atom feed.
    case feed(url: String)
    /// The user's own pipelines and to-dos on a GitLab server.
    case gitlab(server: String, comments: Bool? = nil)
    /// The user's own workflow runs and pull requests on GitHub.
    case github(server: String, comments: Bool? = nil)
    /// New mail in a Gmail inbox.
    case mail(address: String, picks: MailPicks)
    /// The notes Wispr Flow makes of the user's meetings, on this Mac.
    case wispr
    /// Open pages in the chosen Notion databases.
    case notion(Notion.Picks)
    /// What a shell command prints. `pick` is an optional regular expression that selects part of it.
    case command(line: String, pick: String)
    /// A file or folder on this Mac. `matching` limits a file to new lines that contain this text.
    case file(path: String, matching: String)
    /// Events that scripts send with `verso notify --hook <key>`.
    case hook(key: String)

    public var isNotion: Bool { if case .notion = self { true } else { false } }
    /// Whether somebody can comment there, so that it matters what has been opened from here.
    var hasTalks: Bool { forge != nil || isNotion }

    /// Told by the system the moment something happens, so there is nothing to poll.
    public var isInstant: Bool {
        switch self {
        case .file, .hook: true
        default: false
        }
    }

    public var usesHeaders: Bool {
        switch self {
        case .page, .json, .site, .feed, .gitlab, .github, .mail, .notion: true
        default: false
        }
    }

    /// The server a check depends on, if any.
    public var address: String? {
        switch self {
        case .page(let url), .json(let url, _), .site(let url), .feed(let url), .gitlab(let url, _), .github(let url, _): url
        case .price: "query1.finance.yahoo.com"
        case .notion: Notion.server
        case .mail: Mail.server
        case .wispr, .command, .file, .hook: nil
        }
    }

    /// What clicking an alert opens, when the check itself does not say.
    public var link: String? {
        switch self {
        case .page(let url), .site(let url), .feed(let url), .gitlab(let url, _), .github(let url, _): url
        case .price(let symbol): "https://finance.yahoo.com/quote/" + (symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol)
        case .file(let path, _): URL(fileURLWithPath: path).absoluteString
        case .mail(let address, _): Mail.link(in: address)
        case .wispr: Wispr.home
        case .json, .command, .hook, .notion: nil
        }
    }
}

/// When a watch should speak up.
public enum WatchRule: Hashable, Codable, Sendable {
    case changes
    case above(Double)
    case below(Double)
    case moves(percent: Double)
    case contains(String)
    case lacks(String)
    /// Stops working, and again when it recovers.
    case outage
    /// Every new entry, line, file or event.
    case everything
}

public struct Watch: Identifiable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var source: WatchSource
    public var rule: WatchRule
    /// Seconds between checks. Ignored by sources that are told about changes instantly.
    public var every: Double
    public var labels: [String]
    public var paused: Bool
    /// Which request headers it needs, such as a token. They are in the Keychain, and this number goes up with every change, so
    /// an answer to the old ones is not mistaken for one to the new. 0 means none.
    public var headerVersion: Int
    public var mutedUntil: Date?
    public var state: WatchState
    public var checkedAt: Date?
    public var nextCheckAt: Date?

    public init(id: Int, name: String, source: WatchSource, rule: WatchRule, every: Double = 300, labels: [String] = [], paused: Bool = false,
                headerVersion: Int = 0, mutedUntil: Date? = nil, state: WatchState = WatchState(), checkedAt: Date? = nil, nextCheckAt: Date? = nil) {
        (self.id, self.name, self.source, self.rule, self.every, self.labels) = (id, name, source, rule, every, labels)
        (self.paused, self.headerVersion, self.mutedUntil, self.state, self.checkedAt, self.nextCheckAt) = (paused, headerVersion, mutedUntil, state, checkedAt, nextCheckAt)
    }

    public var hasHeaders: Bool { headerVersion > 0 }

    /// Whether nobody has changed it since. What a check finds meanwhile makes no difference.
    public func isSetUp(like other: Watch) -> Bool {
        var same = other
        (same.state, same.checkedAt, same.nextCheckAt) = (state, checkedAt, nextCheckAt)
        return same == self
    }
}

/// What a watch remembers between checks. Saved together with the alert it causes, so a crash can neither
/// repeat an alert nor lose one.
public struct WatchState: Hashable, Codable, Sendable {
    /// The last good value, as shown to the user.
    public var value: String?
    public var number: Double?
    /// Fingerprint of the full value, which may be much longer than what is kept in `value`.
    public var digest: String?
    /// Older versions fingerprinted only the start of a long page.
    var readWholePage: Bool?
    /// The number that "moves by 5%" is measured from: the first one seen, then the last one alerted on.
    public var baseline: Double?
    /// Whether the rule currently holds. nil until the first good check.
    public var holds: Bool?
    public var holdsSince: Date?
    public var failures = 0
    public internal(set) var retryAt: Date?
    /// A missing connection says nothing about the server or its last real answer.
    public var offlineSince: Date?
    public var problem: String?
    public var problemReported = false
    public var etag: String?
    public var seenItems: [String]?
    /// A workflow keeps its id through several approvals. Learn the first name silently for older watches.
    var waitingSteps: [String: String]?
    /// How far into a watched file has been read, and when the file was last changed.
    public var fileOffset: Int?
    public var fileModified: Date?
    public var gitlab: GitLabMemory?
    public var github: GitHubMemory?
    public var notion: Notion.Memory?
    /// The token that identified the account. Older watches didn't record it.
    var accountVersion: Int?
    var mailOrder: MailOrder?
    /// When an inbox was looked into the last time.
    public var lookedAt: Date?
    public var recentAlerts: [Date] = []
    /// A failed first look after leave still has to catch up.
    var catchingUp: Bool?

    public init() {}

    /// What has been said on the user's own requests, whoever keeps them.
    public internal(set) var talks: [String: Talk]? {
        get { gitlab?.talks ?? github?.talks ?? notion?.talks }
        set {
            gitlab?.talks = newValue
            github?.talks = newValue
            notion?.talks = newValue ?? [:]
            if newValue == nil { gitlab?.waiting = nil; github?.waiting = nil }
        }
    }
}

/// What a single check found.
public struct Finding: Hashable, Sendable {
    public var value: String
    public var number: Double?
    public var details: [Detail] = []
    public var link: String?
    public var etag: String?
    /// Feed entries, newest first.
    public var items: [FeedItem]?
    /// Everything worth an alert, whether it has been reported before or not.
    public var news: [News]?
    public var gitlab: GitLabMemory?
    public var github: GitHubMemory?
    public var notion: Notion.Memory?
    var mailOrder: MailOrder?
    var conversations = [Talk.Conversation]()
    /// Seconds after which to look again, if that is sooner than usual.
    public var again: Double?
    var retryAfter: TimeInterval?

    public init(value: String, number: Double? = nil, details: [Detail] = [], link: String? = nil, etag: String? = nil, items: [FeedItem]? = nil) {
        (self.value, self.number, self.link, self.etag, self.items) = (value, number, link, etag, items)
        // A server can send an entire page where a single line, such as a share name, belongs.
        self.details = details.map { detail in
            let line = String(detail.value.unicodeScalars.prefix(800))
            return Detail(detail.label, WatchJudge.clean(line, 200))
        }
    }
}

public struct FeedItem: Hashable, Sendable {
    public var id: String
    public var title: String
    public var link: String?
    var date: Date?
    public init(id: String, title: String, link: String?) { (self.id, self.title, self.link) = (Self.key(id), title, link) }

    /// An id can be a whole title or address. XML cannot contain a zero byte, so no real id can look like this key.
    static func key(_ id: String) -> String {
        id.utf8.count <= 256 ? id : "\0" + WatchJudge.fingerprint(id)
    }
}

public enum CheckResult: Hashable, Sendable {
    case found(Finding)
    /// The server confirmed nothing changed since last time (HTTP 304).
    case same
    /// This Mac has no connection. Says nothing about the thing being watched.
    case offline
    /// It did not answer, answered with an error, or the command failed.
    case down(String, retryAfter: TimeInterval? = nil)
    /// It answered, but the expected value was not in there.
    case unreadable(String)

    var requestedWait: TimeInterval? {
        let seconds: TimeInterval? = switch self {
        case .down(_, let wait): wait
        case .found(let finding): finding.retryAfter
        default: nil
        }
        guard let seconds, seconds > 0 else { return nil }
        return min(seconds, 6 * 3600)
    }
}

/// Decides what a check result means. Pure: state in, state and maybe an alert out.
public enum WatchJudge {
    /// Only the comparison copy on disk is shortened. The digest and rules cover the full answer.
    static let keptText = 200_000

    /// A watch that fails this many times in a row says so once.
    static let failuresBeforeReport = 3
    /// An outage needs a second failed check, so one dropped packet at 3 am wakes nobody.
    public static let failuresBeforeOutage = 2
    /// After this many alerts in an hour the rest are only listed, not announced.
    static let alertsPerHour = 6
    /// Pipelines were started by the user, who wants to hear about each of them.
    static let ownAlertsPerHour = 40

    /// `previousText` is the saved text from last time, used to point out what changed on a long page.
    public static func judge(_ watch: Watch, _ result: CheckResult, previousText: String? = nil, now: Date, opened: [String: Date] = [:], calendar: Calendar = .current) -> (WatchState, AlertDraft?) {
        var fresh = [News]()
        return judge(watch, result, previousText: previousText, now: now, opened: opened, calendar: calendar, fresh: &fresh)
    }

    /// An undated change can only be treated as old on the immediate look, never after a failed attempt.
    struct Baseline: Sendable {
        let since: Date, immediate: Bool
        func includes(_ date: Date?) -> Bool { date.map { $0 >= since } ?? !immediate }
    }

    static func judge(_ watch: Watch, _ result: CheckResult, previousText: String?, now: Date, opened: [String: Date], calendar: Calendar, fresh: inout [News], baseline: Baseline? = nil) -> (WatchState, AlertDraft?) {
        var state = watch.state
        // Older versions remembered long ids verbatim. Shorten those even on a 304.
        if case .feed = watch.source { state.seenItems = state.seenItems?.map(FeedItem.key) }
        var draft: AlertDraft?
        state.offlineSince = nil
        switch result {
        case .offline:
            state.offlineSince = min(watch.state.offlineSince ?? now, now)
            return (state, nil)
        case .same:
            // An unchanged answer is still an answer, so it ends an outage too.
            if watch.rule == .outage { draft = recovered(watch, &state, now); if baseline?.immediate == true { draft = nil } }
            clearProblem(&state)
        case .found(let seen):
            draft = found(seen, watch, &state, previousText, now, opened, calendar.gregorian, &fresh, baseline)
            if baseline?.immediate == true, seen.news == nil, seen.items == nil, state.failures == 0 { draft = nil }
        case .down(let reason, _):
            let wasReported = state.problemReported
            draft = failed(reason, isOutage: watch.rule == .outage, watch, &state, now)
            // A server that can only be reached from the office is no news. The list says so, and that is enough. What was
            // reported before, such as a token that ran out, is not said again because of it.
            if watch.source.forge != nil { draft = nil; state.problemReported = wasReported }
        case .unreadable(let reason):
            draft = failed(reason, isOutage: false, watch, &state, now)
        }
        if watch.source.forge != nil {
            state.retryAt = result.requestedWait.map { now.addingTimeInterval($0) }
        }
        if var alert = draft {
            if watch.source.isNotion, state.problem == Notion.expired { alert.link = Notion.tokens }
            alert.link = link(alert.link, for: watch.source)
            draft = limit(alert, &state, now, perHour: watch.source.forge == nil ? alertsPerHour : ownAlertsPerHour)
        }
        return (state, draft)
    }

    static func link(_ link: String?, for source: WatchSource) -> String? {
        guard source.address != nil else { return link ?? source.link }
        return (link.flatMap(Fetcher.webLink) ?? source.link.flatMap(Fetcher.webLink))?.absoluteString
    }

    /// Seconds until the next check. Slows down while something is failing, so a dead server is not hammered.
    public static func delay(after result: CheckResult, for watch: Watch, state: WatchState) -> TimeInterval {
        switch result {
        case .found(let seen): return max(result.requestedWait ?? 0, min(seen.again ?? watch.every, watch.every))
        case .same: return watch.every
        case .offline: return 60
        case .down:
            let asked = result.requestedWait ?? 0
            if watch.rule == .outage {
                // Confirm a first failure quickly, then keep the normal pace so recovery is noticed on time.
                return max(asked, state.failures == 1 ? min(20, watch.every) : watch.every)
            }
            // A server may ask for more time, but it does not get to switch a watch off for a year.
            return min(max(asked, slower(watch.every, state.failures)), slowest(watch.every))
        case .unreadable: return slower(watch.every, state.failures)
        }
    }

    private static func slower(_ every: Double, _ failures: Int) -> Double {
        min(every * pow(2, Double(min(failures, 5))), slowest(every))
    }

    /// Never slower than six hours, unless the user already asked for less often than that.
    private static func slowest(_ every: Double) -> Double { max(every, 6 * 3600) }

    // MARK: A good check

    private static func found(_ seen: Finding, _ watch: Watch, _ state: inout WatchState, _ previousText: String?, _ now: Date, _ opened: [String: Date], _ calendar: Calendar, _ freshNews: inout [News], _ baseline: Baseline?) -> AlertDraft? {
        // "1e999" is infinite. That is no number to compare with, and the state could not be saved with it.
        let measured = seen.number.flatMap { $0.isFinite ? $0 : nil }
        // Settle first whether this is a usable answer at all. If not, it counts as a failed check and changes nothing else.
        switch watch.rule {
        case .above, .below, .moves:
            if measured == nil {
                let reason = seen.value.isEmpty ? "The answer was empty" : "“\(clip(seen.value, to: 60))” is not a number"
                return failed(reason, isOutage: false, watch, &state, now)
            }
        case .contains, .lacks, .changes:
            // An empty page is a loading problem far more often than it is news.
            if seen.value.isEmpty, case .page = watch.source { return failed("The page came back empty", isOutage: false, watch, &state, now) }
        case .outage, .everything: break
        }

        let old = state
        let digest = fingerprint(seen.value)
        let number = measured ?? 0
        clearProblem(&state)
        state.value = clip(seen.value, to: 300)
        state.number = measured
        state.digest = digest
        state.etag = seen.etag
        var learningTail = false
        if case .page = watch.source {
            state.readWholePage = true
            if old.readWholePage != true, let before = old.digest, before != digest, seen.value.count > keptText {
                learningTail = before == fingerprint(String(seen.value.prefix(keptText)))
            }
        }

        /// Flips the rule on or off, and reports whether it just came on.
        func turnedOn(_ holds: Bool) -> Bool {
            if state.holds != holds { state.holds = holds; state.holdsSince = now }
            return holds && old.holds != true
        }
        func alert(_ title: String, _ body: String) -> AlertDraft { AlertDraft(title: title, body: body, details: seen.details, link: seen.link) }
        /// "₹1,235.00, was ₹1,262.40 (−2.2%)"
        func movement() -> String {
            guard let was = old.value, was != seen.value else { return clip(seen.value, to: 200) }
            var text = "\(shown(seen.value, to: 80)), was \(shown(was, to: 80))"
            if let a = old.number, let b = measured, a != 0 { text += " (\(signedPercent((b - a) / abs(a) * 100)))" }
            return text
        }

        switch watch.rule {
        case .changes:
            guard let before = old.digest, before != digest, !learningTail else { return nil }
            // An empty previous text means it was lost, unless the value itself was empty.
            let was = previousText.flatMap { $0.isEmpty ? nil : $0 } ?? old.value ?? ""
            if case .page = watch.source, was.count == keptText, seen.value.hasPrefix(was) {
                return alert("\(watch.name) changed", "The change is after the first \(keptText.formatted()) characters.")
            }
            let excerpt = change(from: was, to: seen.value)
            let short = seen.value.count <= 80 && (old.value?.count ?? 0) <= 80
            var draft = alert("\(watch.name) changed", short ? movement() : "“\(excerpt.old)” → “\(excerpt.new)”")
            draft.details.insert(contentsOf: [Detail("Now", excerpt.new), Detail("Was", excerpt.old)], at: 0)
            return draft

        case .above(let limit), .below(let limit):
            let isAbove = if case .above = watch.rule { true } else { false }
            var holds = isAbove ? number > limit : number < limit
            // Once it has crossed, it must come back half a percent past the line before it can cross again.
            // Otherwise a price hovering at the limit would ring on every check.
            if old.holds == true, !holds {
                let margin = abs(limit) * 0.005
                holds = isAbove ? number > limit - margin : number < limit + margin
            }
            guard turnedOn(holds) else { return nil }
            return alert("\(watch.name) is \(isAbove ? "above" : "below") \(plain(limit))", movement())

        case .moves(let percent):
            guard let baseline = old.baseline, baseline != 0 else { state.baseline = number; return nil }
            let moved = (number - baseline) / abs(baseline) * 100
            // The tiny extra makes 1.1 → 1.155 count as the 5% it is, which binary fractions put a hair below.
            guard moved != 0, abs(moved) + 1e-9 >= percent else { return nil }
            state.baseline = number
            var draft = alert("\(watch.name) is \(moved > 0 ? "up" : "down") \(signedPercent(abs(moved)).dropFirst())",
                              "\(clip(seen.value, to: 80)), from \(plain(baseline))")
            draft.details.append(Detail("Measured from", plain(baseline)))
            return draft

        case .contains(let text):
            let range = find(text, in: seen.value)
            guard turnedOn(range != nil), !learningTail, let range else { return nil }
            return alert("\(watch.name) now says “\(text)”", around(range, in: seen.value))

        case .lacks(let text):
            let isBlank = text.allSatisfy(\.isWhitespace)
            guard turnedOn(!isBlank && find(text, in: seen.value) == nil) else { return nil }
            return alert("\(watch.name) no longer says “\(text)”", clip(seen.value, to: 160))

        case .outage:
            return recovered(watch, &state, now, details: seen.details, link: seen.link)

        case .everything:
            if var news = seen.news {
                (state.gitlab, state.github, state.notion) = (seen.gitlab, seen.github, seen.notion)
                if watch.source.forge != nil { state.accountVersion = watch.headerVersion }
                // Somebody may have opened the request while the answer was on its way.
                if var talks = state.talks {
                    for (key, date) in opened { talks[key]?.opened(date) }
                    for change in seen.conversations {
                        let key = change.request.key
                        let (talk, changes) = Talk.check(change.request, before: talks[key], remarks: change.remarks, approvals: change.approvals,
                                                         since: change.since ?? change.served, created: change.since == nil ? nil : change.created,
                                                         opened: opened[key], now: now, calendar: calendar,
                                                         served: change.served, observed: change.observed, limited: change.limited)
                        talks[key] = talk
                        news.append(contentsOf: changes)
                    }
                    state.talks = talks
                }
                if watch.source.isNotion {
                    state.seenItems = []    // The page snapshot and Talk already know what is new.
                    return Notion.alert(news.filter { baseline?.includes($0.date) != false }, old: old.notion, state: &state, now: now, calendar: calendar, quiet: baseline?.immediate == true)
                }
                return announce(news, watch, seen, old, &state, now, &freshNews, baseline)
            }
            guard let items = seen.items else { return nil }
            let before = old.seenItems ?? [], known = Set(before)
            var listed = Set<String>()
            let entries = items.filter { listed.insert($0.id).inserted }
            // Everything the feed lists has to be remembered, however long it is, or its tail would be news again on every check.
            // A short answer shouldn't make us forget the rest of a long feed.
            state.seenItems = entries.map(\.id) + before.filter { !listed.contains($0) }.prefix(max(0, max(300, before.count) - entries.count))
            // A new feed learns silently. A resumed feed already has a cutoff, even if it never succeeded.
            guard old.seenItems != nil || baseline != nil else { return nil }
            let fresh = entries.filter { !known.contains($0.id) && baseline?.includes($0.date) != false }.map { FeedItem(id: $0.id, title: clip($0.title, to: 200), link: $0.link) }
            guard let newest = fresh.first else { return nil }
            if fresh.count == 1 { return AlertDraft(title: "New in \(watch.name)", body: newest.title, details: seen.details, link: newest.link) }
            return AlertDraft(title: "\(fresh.count) new in \(watch.name)", body: fresh.prefix(3).map(\.title).joined(separator: "\n"),
                              details: fresh.prefix(10).map { Detail("New", $0.title) }, link: newest.link)
        }
    }

    /// Reports what was not there before.
    private static func announce(_ news: [News], _ watch: Watch, _ seen: Finding, _ old: WatchState, _ state: inout WatchState, _ now: Date, _ freshNews: inout [News], _ baseline: Baseline?) -> AlertDraft? {
        let forge = watch.source.forge
        let changed = forge != nil && (old.gitlab?.account != state.gitlab?.account || old.github?.account.lowercased() != state.github?.account.lowercased())
        if changed { state.recentAlerts = [] }
        let before = changed ? [] : old.seenItems ?? [], known = Set(before)
        var listed = Set<String>()
        let all = news.filter { listed.insert($0.id).inserted }
        // Talk already knows which remarks and approvals are new. The same person can approve again.
        let ids = all.filter { forge == nil || !$0.isTalk }.map(\.id)
        state.seenItems = ids + before.filter { !listed.contains($0) }.prefix(max(0, 400 - ids.count))
        if case .mail = watch.source { (state.lookedAt, state.mailOrder) = (now, seen.mailOrder) }
        var advances = Set<String>()
        if forge != nil {
            let remembered = Set(state.seenItems ?? [])
            var steps = changed ? [:] : (old.waitingSteps ?? [:]).filter { remembered.contains($0.key) }
            for item in all {
                guard let name = item.waitingStep else { continue }
                // On GitLab, another entry with the same news says it.
                if let previous = steps[item.id], name != previous, forge == .github || !item.isLate { advances.insert(item.id) }
                steps[item.id] = name
            }
            state.waitingSteps = steps.isEmpty ? nil : steps
        }
        // Before the first successful check, a switch-on time can still distinguish new arrivals.
        guard old.seenItems != nil || baseline != nil else { return nil }
        // GitHub compares the current review requests with the last complete list. The same
        // person can be asked again, even while the old alert is still in the history.
        let fresh = all.filter { item in
            guard baseline?.includes(item.date) != false else { return false }
            return advances.contains(item.id) || !item.isLate && (!known.contains(item.id) || forge == .github && item.id.hasPrefix("todo-review-"))
        }
        if case .mail = watch.source {
            var threads = Set<String>()
            freshNews = fresh.filter { !$0.alert.title.isEmpty && ($0.alert.link.map { threads.insert($0).inserted } ?? true) }
            return Mail.alert(for: fresh, inbox: seen.link)
        }
        if !changed { freshNews = fresh }
        guard let forge else { return fresh.first?.alert }
        // The same goes for somebody else's token.
        return changed ? nil : GitLab.alert(for: fresh, forge: forge)
    }

    /// Ends an outage, if there was one, and says how long it lasted.
    private static func recovered(_ watch: Watch, _ state: inout WatchState, _ now: Date, details: [Detail] = [], link: String? = nil) -> AlertDraft? {
        let wasDown = state.holds == true, since = state.holdsSince
        if state.holds != false { state.holds = false; state.holdsSince = now }
        guard wasDown else { return nil }
        return AlertDraft(title: "\(watch.name) is back", body: since.map { "It was down for \(duration(now.timeIntervalSince($0)))." } ?? "It is answering again.",
                          details: details, link: link, level: .good)
    }

    /// Finds `text` in a page. Spaces and the shape of quotes don't matter: a page may build "₹1,234" out of two pieces,
    /// and shows “it’s” where a keyboard types "it's".
    static func find(_ text: String, in page: String) -> Range<String.Index>? {
        if let range = page.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) { return range }
        let letters = text.filter { !$0.isWhitespace }.map { letter in
            ["'‘’", "\"“”"].first { $0.contains(letter) }.map { "[\($0)]" } ?? NSRegularExpression.escapedPattern(for: String(letter))
        }
        return letters.isEmpty ? nil : page.range(of: letters.joined(separator: "\\s*"), options: [.regularExpression, .caseInsensitive])
    }

    // MARK: A failed check

    private static func failed(_ reason: String, isOutage: Bool, _ watch: Watch, _ state: inout WatchState, _ now: Date) -> AlertDraft? {
        // The last good value stays put: failing to read something is not the same as it changing.
        state.failures += 1
        state.problem = reason
        if isOutage {
            guard state.failures >= failuresBeforeOutage, state.holds != true else { return nil }
            state.holds = true
            state.holdsSince = now
            return AlertDraft(title: "\(watch.name) is down", body: reason, level: .warning)
        }
        guard state.failures >= failuresBeforeReport, !state.problemReported else { return nil }
        state.problemReported = true
        let sentence = reason.hasSuffix(".") ? reason : reason + "."
        return AlertDraft(title: cannotCheck + watch.name, body: "\(sentence) You’ll hear from this watch again once it works.",
                          details: [Detail(lastGood, clip(state.value ?? "none yet", to: 200))], level: .warning)
    }

    private static let cannotCheck = "Can’t check ", lastGood = "Last good value"
    /// Something is wrong with looking, and not with what is looked at. Alerts have always been saved without that difference, so
    /// their words tell.
    public static func isOnlyUnchecked(_ alert: Alert) -> Bool {
        alert.level == .warning && alert.title.hasPrefix(cannotCheck) && alert.details.contains { $0.label == lastGood }
    }

    private static func clearProblem(_ state: inout WatchState) {
        state.failures = 0
        state.problem = nil
        state.problemReported = false
    }

    // MARK: Noise

    static func limit(_ draft: AlertDraft, _ state: inout WatchState, _ now: Date, perHour: Int = alertsPerHour) -> AlertDraft {
        var draft = draft
        // Either side of now: after the clock is set back, alerts "from the future" must not keep a watch quiet for good.
        state.recentAlerts.removeAll { abs(now.timeIntervalSince($0)) >= 3600 }
        if state.recentAlerts.count >= perHour {
            draft.silent = true
            return draft
        }
        state.recentAlerts.append(now)
        if state.recentAlerts.count == perHour {
            draft.body += "\nThis one is busy. More alerts from it will only be listed until it calms down."
        }
        return draft
    }

    // MARK: Wording

    static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func clean(_ text: String?, _ length: Int) -> String {
        clip((text ?? "").components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines), to: length)
    }

    public static func clip(_ text: String, to limit: Int) -> String {
        guard limit > 0 else { return text.isEmpty ? "" : "…" }
        guard let end = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex), end != text.endIndex else { return text }
        return text[..<end].dropLast().trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static func shown(_ text: String, to limit: Int) -> String { text.isEmpty ? "nothing" : clip(text, to: limit) }

    static func signedPercent(_ value: Double) -> String {
        let digits = abs(value) < 10 ? 1 : 0
        return (value < 0 ? "−" : "+") + String(format: "%.\(digits)f%%", abs(value))
    }

    /// 1250000 → "1,250,000", 0.00042 → "0.00042"
    public static func plain(_ number: Double) -> String {
        number.formatted(.number.precision(.significantDigits(1...10)).locale(Locale(identifier: "en_US")))
    }

    /// Small counts read more naturally as words in a sentence.
    public static func inWords(_ number: Int) -> String {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        return format.string(from: NSNumber(value: number)) ?? String(number)
    }

    public static func wait(_ seconds: TimeInterval) -> String {
        let minutes = seconds >= 60 && seconds.truncatingRemainder(dividingBy: 60) == 0
        let count = minutes ? seconds / 60 : seconds
        return "\(plain(count)) \(minutes ? "minute" : "second")" + (count == 1 ? "" : "s")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        // Whatever a server or a wrong clock came up with, it has to fit into a whole number.
        let minutes = max(1, Int(min(max(seconds.isFinite ? seconds : 0, 0), 3e9) / 60))
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 48 * 60 { return "\(minutes / 60) hr" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min") }
        return "\(minutes / 1440) days"
    }

    private static func around(_ range: Range<String.Index>, in text: String) -> String {
        let start = text.index(range.lowerBound, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 100, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines) + (end < text.endIndex ? "…" : "")
    }

    /// The part that differs, with a few words of context on each side.
    static func change(from old: String, to new: String) -> (old: String, new: String) {
        guard old.count > 120 || new.count > 120 else { return (shown(old, to: 120), shown(new, to: 120)) }
        let a = pieces(old), b = pieces(new)
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var tail = 0
        while tail < a.count - start, tail < b.count - start, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        func excerpt(_ words: [Substring], in text: String) -> String {
            // Never so much context that it pushes the change itself out of the excerpt.
            var from = start, context = 0
            while from > 0, start - from < 4, context + words[from - 1].count <= 60 { from -= 1; context += words[from].count }
            let to = min(words.count, words.count - tail + 3)
            guard from < to else { return "nothing" }
            let part = text[words[from].startIndex..<words[to - 1].endIndex].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return clip((from > 0 ? "…" : "") + part + (to < words.count ? "…" : ""), to: 180)
        }
        return (excerpt(a, in: old), excerpt(b, in: new))
    }

    /// Words. A very long one, such as a line of JSON, is cut up at its punctuation, so a change inside it can be found.
    private static func pieces(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isWhitespace).flatMap { word -> [Substring] in
            guard word.count > 40 else { return [word] }
            var pieces: [Substring] = [], start = word.startIndex, length = 0
            for i in word.indices {
                length += 1
                guard length == 40 || !(word[i].isLetter || word[i].isNumber) else { continue }
                pieces.append(word[start...i])
                (start, length) = (word.index(after: i), 0)
            }
            if start < word.endIndex { pieces.append(word[start...]) }
            return pieces
        }
    }
}
