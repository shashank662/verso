import Foundation

/// Finds things by the words people use for them, while they type. Made for a short list that is known beforehand, such as the
/// settings. What people wrote themselves has an index of its own, in `SearchIndex`.
public struct WordSearch: Sendable {
    /// For each thing its groups of words, the most telling group first.
    private let things: [[[Word]]]
    /// A word, and the same for just one of them.
    private struct Word { let text: String, single: String; init(_ text: String) { (self.text, single) = (text, WordSearch.single(text)) } }

    public init(_ things: [[String]]) { self.things = things.map { $0.map { let words = Self.split($0); return (words + Self.joined(words)).map(Word.init) } } }

    /// Said in passing, as in "turn off the sound". They count only when nothing else was typed.
    private static let passing: Set<String> = ["a", "an", "and", "can", "change", "disable", "do", "dont", "enable", "for", "hide", "how", "i", "in", "is", "it", "make", "me", "my", "not", "of", "off", "on", "or", "set", "setup", "show", "stop", "the", "to", "turn", "with"]

    /// "don’t" is one word, however its sign is typed.
    private static func split(_ text: String) -> [String] { People.words(text.replacing("’", with: "").replacing("'", with: "")) }

    /// Two words that many people write as one. Each is something else than its parts.
    private static func joined(_ words: [String]) -> [String] { zip(words, words.dropFirst()).compactMap { $1 == "up" && ["start", "set"].contains($0) ? $0 + $1 : nil } }

    /// "backups" and "backup" are looked for alike. English is enough, because that is what the interface speaks.
    static func single(_ word: String) -> String {
        guard word.count > 3, word != "news", word.hasSuffix("s"), !["ss", "us", "is"].contains(where: word.hasSuffix) else { return word }
        if word.count > 4, word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        if ["ches", "shes", "sses", "xes"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    /// Nobody looks for a whole page of text, but somebody may paste one.
    static func words(_ text: String) -> [String] {
        var all = Array(split(String(text.prefix(200))).prefix(12))
        if let word = joined(all).first, let i = all.firstIndex(where: { word == $0 + "up" }) { all.replaceSubrange(i...(i + 1), with: [word]) }
        let telling = all.filter { !passing.contains($0) }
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
        let single = Self.single(word)
        // The beginning of a word is enough, and the whole word is better.
        let known = best { $0.single == single ? 0 : $0.text.hasPrefix(word) ? 1 : nil }
        // Something that is spelled right is never taken for a mistake.
        guard known.isEmpty else { return known }
        let letters = Array(word.unicodeScalars)
        guard letters.count >= 5 else { return [:] }
        let mistakes = letters.count >= 8 ? 2 : 1
        // Hardly anybody gets the first letter wrong, and "notion" isn't "motion".
        return best { known in
            guard known.text.unicodeScalars.first == letters[0] else { return nil }
            return SearchIndex.distance(letters[...], Array(known.text.unicodeScalars)[...], mistakes)
        }
    }

    /// The lowest cost for each thing. A better group always wins over a better word.
    private func best(_ cost: (Word) -> Int?) -> [Int: Int] {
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
