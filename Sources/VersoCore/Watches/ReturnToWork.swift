import Foundation

extension WatchSource {
    /// The same decision for the scheduled check, a test by hand, pinned branches and news that is waiting.
    public var belongsToWork: Bool {
        switch self {
        case .gitlab, .github, .wispr: true
        case .mail(_, let picks): picks.profile == .work
        case .notion(let picks): picks.profile == .work
        default: false
        }
    }
}

/// The list keeps the links and actions of every alert. The bubble needs only the counts.
public enum WorkNews: String, CaseIterable, Codable, Sendable {
    case pipeline, workflow, comment, approval, mail, meeting, update

    init(_ source: WatchSource, _ item: News?) {
        switch source {
        case .wispr: self = .meeting
        case .mail: self = .mail
        case .notion: self = .update    // It counts what has changed by itself, in one alert.
        default:
            if item?.isPipeline == true { self = source.forge == .github ? .workflow : .pipeline }
            else if item?.isTalk == true { self = item?.id.hasPrefix("comments-") == true ? .comment : .approval }
            else { self = .update }
        }
    }

    public static func summary(_ news: [WorkNews]) -> String {
        allCases.compactMap { kind in
            let count = news.count { $0 == kind }
            return count == 0 ? nil : "\(count) \(kind.rawValue)" + (count == 1 ? "" : "s")
        }.joined(separator: ", ")
    }
}
