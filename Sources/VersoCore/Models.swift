import Foundation

/// A random thought, typed or spoken.
public struct Idea: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case text, voice }
    /// Where a recording is on its way to becoming text.
    public enum Transcript: String, Sendable { case none, pending, done, failed }

    public let id: Int
    public var kind: Kind
    /// The typed text, or the transcript of a recording.
    public var body: String
    public var audioFile: String?
    public var duration: Double
    /// Loudness over time, 0 to 255, for drawing the waveform without opening the file.
    public var peaks: [UInt8]
    public var transcript: Transcript
    public var pinned: Bool
    public var labels: [String]
    public var createdAt: Date
}

public struct Project: Identifiable, Hashable, Sendable {
    public let id: Int
    /// The prefix in "ME-12".
    public var key: String
    public var name: String
}

public struct BoardColumn: Identifiable, Hashable, Sendable {
    public let id: Int
    public var projectID: Int
    public var name: String
    public var position: Double
    /// Moving a task here finishes it.
    public var isDone: Bool
}

public enum IssueKind: String, CaseIterable, Sendable {
    case task, bug, story
    public var label: String { rawValue.capitalized }
}

public enum Priority: Int, CaseIterable, Sendable, Comparable {
    case low, medium, high, urgent
    public var label: String { ["Low", "Medium", "High", "Urgent"][rawValue] }
    public static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
}

/// One card on the board. ("Task" already means something else in Swift.)
public struct Issue: Identifiable, Hashable, Sendable {
    public let id: Int
    public var projectID: Int
    public var key: String
    public var title: String
    public var details: String
    public var kind: IssueKind
    public var priority: Priority
    public var columnID: Int
    public var position: Double
    public var labels: [String]
    public var due: Due?
    public var createdAt: Date
    public var completedAt: Date?
    public var stepsDone: Int
    public var stepsTotal: Int
    /// Who is on it. Empty when nobody is.
    public var person = ""
}

/// A line in a task's checklist.
public struct Step: Identifiable, Hashable, Sendable {
    public let id: Int
    public var title: String
    public var done: Bool
}

/// A comment, or something that happened to a task.
public struct Activity: Identifiable, Hashable, Sendable {
    /// Who is on it is apart from the other changes, because it only shows while tasks have a person.
    public enum Kind: String, Sendable { case comment, change, person }
    public let id: Int
    public var kind: Kind
    public var body: String
    public var createdAt: Date
}

public struct Reminder: Identifiable, Hashable, Sendable {
    public let id: Int
    public var title: String
    public var notes: String
    public var due: Due?
    public var repeats: Repeat
    public var labels: [String]
    public var snoozedUntil: Date?
    public var issueID: Int?
    public var createdAt: Date

    public init(id: Int, title: String, notes: String = "", due: Due? = nil, repeats: Repeat = .never, labels: [String] = [],
                snoozedUntil: Date? = nil, issueID: Int? = nil, createdAt: Date = .now) {
        (self.id, self.title, self.notes, self.due, self.repeats, self.labels) = (id, title, notes, due, repeats, labels)
        (self.snoozedUntil, self.issueID, self.createdAt) = (snoozedUntil, issueID, createdAt)
    }

    /// When it rings next, or nil if it never will.
    public func ringsAt(calendar: Calendar) -> Date? { snoozedUntil ?? due?.date(calendar: calendar) }

    public func isLate(at now: Date, calendar: Calendar) -> Bool {
        if let snoozedUntil { return snoozedUntil <= now }
        return due?.isLate(at: now, calendar: calendar) ?? false
    }
}

/// Something that was ticked off. Kept forever, with its own copy of the wording.
public struct HistoryEntry: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case issue, reminder, idea }
    public let id: Int
    public var kind: Kind
    public var itemID: Int
    public var title: String
    /// "ME-12", "Every day" or "Voice note".
    public var tag: String
    public var labels: [String]
    public var createdAt: Date
    public var doneAt: Date
    /// Who had it. Only tasks have somebody, and not all of them.
    public var person = ""
}

/// One line of supporting detail in an alert, such as "Was" and "₹1,262.40".
public struct Detail: Hashable, Codable, Sendable {
    public var label: String
    public var value: String
    public init(_ label: String, _ value: String) { (self.label, self.value) = (label, value) }
}

/// Something an alert leaves to do, such as a next step from a meeting.
public struct Todo: Hashable, Codable, Sendable {
    /// Whom it is for. Unclear when nobody was named, or somebody who could not be recognised.
    public enum Whose: String, Codable, Sendable { case mine, others, unclear }
    public var text: String
    public var whose: Whose
    /// In words, such as a name or “Speaker 2”.
    public var who: String?
    /// The task it became, so that it never becomes two.
    public var task: Int?
    public var link: String?, due: String?
    public init(_ text: String, whose: Whose, who: String? = nil, task: Int? = nil) { (self.text, self.whose, self.who, self.task) = (text, whose, who, task) }
}

/// Something a watch noticed.
public struct Alert: Identifiable, Hashable, Sendable {
    public enum Level: String, Codable, Sendable { case info, good, warning }
    public let id: Int
    public var watchID: Int?
    public var title: String
    public var body: String
    public var details: [Detail]
    public var link: String?
    public var level: Level
    public var createdAt: Date
    public var seen: Bool
    public var todos: [Todo] = []
}

/// An alert before it has been saved.
public struct AlertDraft: Hashable, Sendable {
    public var title: String
    public var body: String
    public var details: [Detail]
    public var link: String?
    public var level: Alert.Level
    public var todos: [Todo]
    /// Saved in the list but not announced, because this watch has been too noisy.
    public var silent = false

    public init(title: String, body: String, details: [Detail] = [], link: String? = nil, level: Alert.Level = .info, todos: [Todo] = []) {
        (self.title, self.body, self.details, self.link, self.level, self.todos) = (title, body, details, link, level, todos)
    }
}

public struct Clip: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case text, code, link, image }
    public let id: Int
    public let kind: Kind
    public let text, language, app, bundleID: String
    public let file: String?
    public let width, height, bytes: Int
    public let createdAt: Date
    public let words: String
    public let needsWords: Bool
    public var formats = CopyFormats()
    public var fileCount = 0
}

public struct Book: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let position: Int
    public let createdAt: Date
}

public struct Chapter: Identifiable, Hashable, Sendable {
    public let id, bookID: Int
    public let title: String
    public let position: Int
}

public struct Page: Identifiable, Hashable, Sendable {
    public let id, chapterID: Int
    public let title: String
    public let pinned: Bool
    public let position: Int
    public let createdAt, updatedAt: Date
}

public struct Block: Identifiable, Hashable, Sendable {
    public let id: Int
    public let pageID: Int?
    public let kind: Clip.Kind
    /// For a picture, the words recognised in it.
    public let body, language: String
    public let file: String?
    public let width, height: Int
    public let app: String
    public let pinned: Bool
    public let position: Int
    public let createdAt: Date
    public var formats = CopyFormats()
    public var fileCount = 0
    public var pinName = ""
    public var pinKey = ""
    public static let pinKeys = "bcdefghijklmnorstux".map(String.init)
    public var bundleID = ""
}

public enum NotebookItem: Hashable, Sendable {
    case book(Int), chapter(Int), page(Int), block(Int)
}

public enum NotebookPin: Identifiable, Hashable, Sendable {
    case page(Page), block(Block)
    public var id: NotebookItem {
        switch self {
        case .page(let page): .page(page.id)
        case .block(let block): .block(block.id)
        }
    }
}

public struct NotebookHit: Identifiable, Hashable, Sendable {
    public enum ID: Hashable, Sendable { case item(NotebookItem), clip(Int) }
    public let id: ID
    public let preview: String
    public let isCode: Bool
    public let pinned: Bool
    public let date: Date
    let score: Double
    public var kind: Clip.Kind = .text
    public var fileCount = 0
    public var bundleID = ""
    public var named = false
}

public struct NotebookResults: Hashable, Sendable {
    public let hits: [NotebookHit]
    /// Each misspelling and the alternatives that were searched, most common first.
    public let corrections: [String: [String]]
}
