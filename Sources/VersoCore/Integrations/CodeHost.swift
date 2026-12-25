import Foundation

/// Where code lives. Both know the same things and give them other names.
public enum Forge: String, Hashable, Codable, Sendable, CaseIterable {
    case gitlab, github

    public var name: String { self == .gitlab ? "GitLab" : "GitHub" }
    /// What somebody asks others to look at and take over.
    public var request: String { self == .gitlab ? "merge request" : "pull request" }
    /// Everything that is done for one change, from the build to the deployment.
    public var run: String { self == .gitlab ? "pipeline" : "workflow" }
    /// What goes in front of its number.
    public var mark: String { self == .gitlab ? "!" : "#" }
}

/// What the page about pipelines and requests asks, whoever answers.
public protocol PinSource: Sendable {
    func look(_ pins: [Pin]) async -> Pin.Answers
    func choices(_ text: String) async throws(Pin.Problem) -> [Pin]
    func pipelines(_ username: String) async throws(Pin.Problem) -> [Pin.Row]
    func jobs(_ rows: [Pin.Row]) async -> ([Pin.Row], Pin.Problem?)
    func requests(_ author: Pin.Author, search: String) async throws(Pin.Problem) -> [Pin.Row]
    func people() async throws(Pin.Problem) -> Pin.People
}

extension Pin.Source: PinSource {}

extension WatchSource {
    /// Where code lives, if that is what is watched.
    public var forge: Forge? {
        switch self {
        case .gitlab: .gitlab
        case .github: .github
        default: nil
        }
    }
}

extension Forge {
    /// GitHub numbers comments in microseconds. Reject impossible years before multiplying.
    static func date(_ text: String?) -> Date? {
        guard let text, text.utf8.count <= 64, text.prefix(5).wholeMatch(of: /[0-9]{4}-/) != nil,
              let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))),
              abs(date.timeIntervalSince1970) < 9e12 else { return nil }
        return date
    }

    /// A server can echo a token in a link, a JSON escape or even a key.
    static func contains(_ token: String, in text: String) -> Bool {
        text.contains(token) || text.contains("%") && text.removingPercentEncoding?.contains(token) == true
    }

    static func contains(_ token: String, inJSON value: Any) -> Bool {
        if let text = value as? String { return contains(token, in: text) }
        if let items = value as? [Any] { return items.contains { contains(token, inJSON: $0) } }
        return (value as? [String: Any])?.contains { contains(token, in: $0.key) || contains(token, inJSON: $0.value) } == true
    }
}
