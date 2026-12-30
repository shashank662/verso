import Foundation

/// Finds things by the words people use for them, while they type. Made for a short list that is known beforehand, such as the
/// settings. What people wrote themselves has an index of its own, in `SearchIndex`.
public struct WordSearch: Sendable {
    /// For each thing its groups of words, the most telling group first.
    private let things: [[[String]]]

    public init(_ things: [[String]]) { self.things = things.map { $0.map(People.words) } }

    /// Said in passing, as in "turn off the sound". They count only when nothing else was typed.
    private static let passing: Set<String> = ["a", "an", "and", "can", "change", "do", "for", "how", "i", "in", "is", "it", "make", "me", "my", "of", "off", "on", "or", "set", "the", "to", "turn", "with"]

    /// Nobody looks for a whole page of text, but somebody may paste one.
    static func words(_ text: String) -> [String] {
        let all = Array(People.words(String(text.prefix(200))).prefix(12)), telling = all.filter { !passing.contains($0) }
        return telling.isEmpty ? all : telling
    }

    /// Which things fit, by their place in the list, and how well: the lower the number, the better. Every word has to fit
    /// somewhere. Nil when no word was typed.
    public func find(_ text: String) -> [Int: Int]? {
        let typed = Self.words(text)
        guard let first = typed.first else { return nil }
        var found = fits(first)
        for word in typed.dropFirst() where !found.isEmpty {
            let more = fits(word)
            found = found.reduce(into: [:]) { both, one in
                if let cost = more[one.key] { both[one.key] = one.value + cost }
            }
        }
        return found
    }

    private func fits(_ word: String) -> [Int: Int] {
        // The beginning of a word is enough, and the whole word is better.
        let known = best { $0.hasPrefix(word) ? ($0 == word ? 0 : 1) : nil }
        // Something that is spelled right is never taken for a mistake.
        guard known.isEmpty else { return known }
        let letters = Array(word.unicodeScalars)
        guard letters.count >= 5 else { return [:] }
        let mistakes = letters.count >= 8 ? 2 : 1
        return best { SearchIndex.distance(letters[...], Array($0.unicodeScalars)[...], mistakes) }
    }

    /// The lowest cost for each thing. A better group always wins over a better word.
    private func best(_ cost: (String) -> Int?) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for (i, groups) in things.enumerated() {
            for (rank, words) in groups.enumerated() {
                guard let least = words.lazy.compactMap(cost).min() else { continue }
                result[i] = rank * 3 + least
                break
            }
        }
        return result
    }
}
