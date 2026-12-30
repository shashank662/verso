import Foundation

/// A newer Verso that is ready on GitHub.
///
/// Big, stable versions count up the first number and are the latest release there. Small ones in between, such as 2.1, are marked as a
/// pre-release. GitHub leaves those out of its answer, so nobody is bothered with them.
public struct Release: Hashable, Sendable {
    public let number: String
    public var page: URL { URL(string: "https://github.com/shashank662/verso/releases/tag/v\(number)")! }
    static let address = "https://api.github.com/repos/shashank662/verso/releases/latest"

    /// Somebody else has answered, such as the sign-in page of a hotel or a company, or GitHub asks for patience.
    public struct NoAnswer: Error { public var wait: TimeInterval? }

    /// nil when it isn't newer, or there is nothing to download yet.
    init?(_ answer: Data, after installed: String) throws {
        struct Answer: Decodable {
            struct Asset: Decodable { var name: String }
            var tag_name: String, draft: Bool, prerelease: Bool, assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: answer) else { throw NoAnswer() }
        guard !answer.draft, !answer.prerelease,
              answer.assets.contains(where: { $0.name.hasSuffix(".dmg") }), answer.tag_name.hasPrefix("v") else { return nil }
        let number = String(answer.tag_name.dropFirst())
        guard let new = Self.parts(number), let old = Self.parts(installed), old.lexicographicallyPrecedes(new) else { return nil }
        self.number = number
    }

    /// "2.10" comes after "2.9", and "2.0" is the same as "2".
    private static func parts(_ number: String) -> [Int]? {
        let words = number.split(separator: ".", omittingEmptySubsequences: false)
        var parts = words.compactMap { $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
        guard parts.count == words.count, (1...4).contains(parts.count) else { return nil }
        while parts.last == 0 { parts.removeLast() }
        return parts
    }

    /// Asks once. GitHub learns nothing but that somebody has asked.
    public static func newer(than installed: String, from fetcher: Fetcher = Fetcher()) async throws -> Release? {
        let reply = try await fetcher.get(address, headers: ["Accept": "application/vnd.github+json"])
        // Nothing has been published yet.
        if reply.status == 404 { return nil }
        guard reply.status == 200 else { throw NoAnswer(wait: reply.retryAfter) }
        return try Release(reply.body, after: installed)
    }
}
