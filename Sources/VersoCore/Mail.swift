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

/// What a look into an inbox has brought.
public struct MailLook: Hashable, Sendable {
    /// Everything unread that fits, the latest first, by its number.
    public var ids: [String]
    /// The ones among them that were not known yet, the latest first.
    public var mails: [Mail]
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
