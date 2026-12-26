import Foundation

// New mail, as far as Verso wants to know about it: who wrote, what it is about, and when. What is in it is never fetched.

/// Which new mail is worth a word.
public struct MailPicks: Hashable, Codable, Sendable {
    /// All of the main inbox, and not only what Gmail takes for important.
    public var isAll = false
    /// Whose mail counts in any case, as names or addresses.
    public var people: [String] = []
    /// Whose time it belongs to: nothing is said about it before that. nil is at any time.
    public var profile: Profile?
    public init(isAll: Bool = false, people: [String] = [], profile: Profile? = nil) { (self.isAll, self.people, self.profile) = (isAll, people, profile) }
}

public struct Mail: Hashable, Sendable {
    /// Gmail's own number for it, in decimal digits. It never changes.
    public var id: String
    /// The number of the conversation it belongs to.
    public var thread: String
    /// The name of whoever wrote it, or else the address.
    public var sender: String
    public var subject: String
    /// When it arrived.
    public var date: Date
    public init(id: String, thread: String, sender: String, subject: String, date: Date) { (self.id, self.thread, self.sender, self.subject, self.date) = (id, thread, sender, subject, date) }
}

/// UIDs only keep their meaning while the inbox has the same UIDVALIDITY.
struct MailOrder: Hashable, Codable, Sendable {
    let validity: UInt32
    let next: UInt32
}

/// What a look into an inbox has brought.
public struct MailLook: Hashable, Sendable {
    /// Everything unread that fits, the latest first, by its number.
    public var ids: [String]
    /// The ones among them that were not known yet, the latest first.
    public var mails: [Mail]
    var order: MailOrder?
    /// By Gmail id, even for the ones whose headers weren't fetched.
    var uids: [String: UInt32] = [:]
    public init(ids: [String], mails: [Mail]) { (self.ids, self.mails) = (ids, mails) }
}

public enum MailTrouble: Error, Hashable, Sendable {
    /// This Mac has no connection.
    case offline
    /// The account doesn't let Verso in, in words that say what to do about it. Trying again changes nothing.
    case refused(String)
    /// Something that may pass by itself.
    case failed(String)
}

/// The way to somebody's mail. Tests have one that leads nowhere.
public protocol MailLine: Sendable {
    /// `known` are the numbers that were there before. nil is for the very first look: then only the latest mail is of interest.
    func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook
}

// MARK: What to say about it

extension Mail {
    /// Whose server the app password is for. It never goes to another one.
    static let server = "https://imap.gmail.com"

    /// An address as it is written, in small letters. nil when it isn't one.
    public static func address(_ text: String) -> String? {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return address.count <= 254 && address.wholeMatch(of: /[a-z0-9._%+'\-]+@[a-z0-9\-]+(\.[a-z0-9\-]+)+/) != nil ? address : nil
    }

    /// Google shows it in groups of four. nil when it can't be one, such as the password somebody signs in with everywhere: that
    /// is of no use here, and nobody should get used to typing it into other apps.
    public static func password(_ text: String) -> String? {
        let password = text.filter { !$0.isWhitespace }
        return password.wholeMatch(of: /[A-Za-z0-9]{16,64}/) != nil ? password : nil
    }

    private static func account(_ address: String) -> String { "authuser=" + (address.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") }

    /// Where Google makes them.
    public static func passwords(for address: String?) -> URL {
        URL(string: "https://myaccount.google.com/apppasswords" + (address.map { "?" + account($0) } ?? "")) ?? URL(filePath: "/")
    }

    /// Opens a conversation in the browser, or the inbox, and in the right account where somebody is signed in to several.
    static func link(to thread: String? = nil, in address: String) -> String {
        let inbox = "https://mail.google.com/mail/?" + account(address)
        // The page counts in hexadecimal.
        return thread.flatMap(UInt64.init).map { "\(inbox)#all/\(String($0, radix: 16))" } ?? inbox
    }

    /// `known` is what the watch remembers. The very first look shows that it works.
    static func finding(_ look: MailLook, _ address: String, _ picks: MailPicks, known: WatchState, now: Date = .now) -> Finding {
        let count = look.ids.count, kind = picks.isAll ? "unread" : "important"
        var finding = Finding(value: count == 0 ? "Nothing new" : count == 1 ? "1 \(kind) mail" : "\(count) \(kind) mails",
                              details: known.seenItems == nil ? look.mails.prefix(1).map { Detail("Latest", $0.words) } : [], link: link(in: address))
        let new = Dictionary(look.mails.map { ($0.id, $0) }) { first, _ in first }
        finding.mailOrder = look.order
        // Marking one as unread doesn't change its UID. Moving it back into the inbox does, so also check its date,
        // with a day to spare for clocks that are wrong.
        let next = known.mailOrder?.validity == look.order?.validity ? known.mailOrder?.next : nil
        let last = known.lookedAt.map { min($0, now).addingTimeInterval(-86400) } ?? .distantPast, isDeep = look.mails.contains { $0.date < last }
        finding.news = look.ids.map { id in
            let wasThere = look.uids[id].map { $0 < (next ?? 0) } ?? false
            // Without words when they are known already, or are too many to be read. Those are the oldest.
            guard let mail = new[id] else { var news = News(id: id, alert: AlertDraft(title: "", body: "")); news.isLate = wasThere || isDeep; return news }
            var news = News(id: id, alert: AlertDraft(title: mail.who, body: mail.what, details: [Detail("In", address)], link: link(to: mail.thread, in: address)))
            news.date = mail.date
            news.isLate = wasThere || mail.date < last
            return news
        }
        return finding
    }

    private var who: String { sender.isEmpty ? "Somebody" : sender }
    private var what: String { subject.isEmpty ? "(no subject)" : subject }
    private var words: String { "\(who): \(what)" }

    /// One alert for everything that has come since the last look, the latest first. A conversation counts once, with the last that
    /// was said in it.
    static func alert(for news: [News], inbox: String?) -> AlertDraft? {
        var threads = Set<String>()
        let fresh = news.filter { $0.alert.link.map { threads.insert($0).inserted } ?? true }, told = fresh.filter { !$0.alert.title.isEmpty }
        guard let first = told.first else { return nil }
        if fresh.count == 1 { return first.alert }
        let most = 4, more = fresh.count - min(told.count, most)
        return AlertDraft(title: "\(fresh.count) new mails", body: (told.prefix(most).map { WatchJudge.clip("\($0.alert.title): \($0.alert.body)", to: 110) } + (more > 0 ? ["and \(more) more"] : [])).joined(separator: "\n"),
                          details: first.alert.details + told.dropFirst(most).prefix(12).map { Detail($0.alert.title, $0.alert.body) }, link: inbox)
    }
}

// MARK: Whose time it is

extension CalendarChoices {
    /// When it is this profile's turn again, or nil while it is. `chosen` was picked by hand and counts until midnight.
    public func opens(_ profile: Profile, after now: Date, chosen: Profile?, calendar: Calendar) -> Date? {
        let today = Due(now, hasTime: false, calendar: calendar)
        if let chosen { return chosen == profile ? nil : today.adding(days: 1, calendar: calendar).startOfDay(calendar: calendar) }
        // Where there is no time for work, there is no reason to wait for one or the other.
        guard hasWork else { return nil }
        let shifts = (-1...0).compactMap { hours(on: today.adding(days: $0, calendar: calendar), calendar) }
        guard let shift = shifts.first(where: { $0.contains(now) }) else { return profile == .personal ? nil : nextShift(after: now, calendar: calendar) }
        return profile == .work ? nil : shift.upperBound
    }
}
