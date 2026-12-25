import Foundation

/// Who is on a task, for those who lead a team. A person is a plain name here and nothing more: no account, no address book.
/// Known is simply everybody who has had a task before.
public enum People {
    /// A name, and not half a page.
    static let longest = 60

    /// "  anna_berg " → "Anna Berg". Whoever types no capitals at all is in a hurry. With one in it, it is written the way it
    /// was meant: "McDonald", "QA".
    public static func clean(_ name: String) -> String {
        let short = String(name.split { $0.isWhitespace || $0 == "_" }.joined(separator: " ").prefix(longest)).trimmingCharacters(in: .whitespaces)
        return short.contains(where: \.isUppercase) ? short : short.capitalized
    }

    /// The words of a name, by the letters that count when two are compared: "José", "JOSE" and "jose" are the same.
    static func words(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Somebody known by this very name, however it is written.
    public static func same(_ name: String, among people: [String]) -> String? {
        let wanted = words(name)
        return people.first { $0 == name } ?? (wanted.isEmpty ? nil : people.first { words($0) == wanted })
    }

    /// Whoever is meant by this: the same name, or else the only one that starts with it. Of two Annas, "anna" is neither.
    public static func meant(by name: String, among people: [String]) -> String? {
        if let same = same(name, among: people) { return same }
        let wanted = words(name), close = people.filter { words($0).starts(with: wanted) }
        return wanted.isEmpty || close.count != 1 ? nil : close[0]
    }

    /// "Anna" for Anna Berg, unless there is another Anna. Enough to tell them apart, and to type.
    public static func short(_ name: String, among people: [String]) -> String {
        guard let first = name.split(separator: " ").first, first.allSatisfy({ $0.isLetter || "-'’".contains($0) }),
              !people.contains(where: { $0 != name && words($0).first == words(name).first }) else { return name }
        return String(first)
    }

    /// "Anna Maria Berg" → "AB", "Anna" → "A".
    public static func initials(of name: String) -> String {
        let letters = name.split(whereSeparator: \.isWhitespace).compactMap { $0.first { $0.isLetter || $0.isNumber } }
        guard let first = letters.first, let last = letters.last else { return String(name.prefix(1)) }
        return (letters.count > 1 ? [first, last] : [first]).map { String($0).capitalized }.joined()
    }
}

extension Store {
    /// Whether tasks have a person. Off until somebody chooses it in Settings. Switched off again, nothing of what is stored is
    /// lost, but nothing may show it either.
    public var hasPeople: Bool { setting("tasks.people") == "1" }

    /// The history counts as well: a project can be deleted, but what was finished in it stays.
    func loadPeople() throws {
        people = try db.query("SELECT person FROM issues WHERE person <> '' AND deleted_at IS NULL UNION SELECT person FROM history WHERE person <> ''") { $0.text(0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Everybody that these words may be about, with the words that are left to look for: "login anna" is also Anna's "login".
    ///
    /// Names are not in the full-text index. There they would still be found after tasks have stopped having a person.
    func people(in words: [String]) -> [(person: String, rest: [String])] {
        guard hasPeople else { return [] }
        let starts = words.map { People.words($0).first ?? $0 }
        return people.compactMap { person in
            let name = People.words(person), rest = words.indices.filter { i in !name.contains { $0.hasPrefix(starts[i]) } }.map { words[$0] }
            return rest.count < words.count ? (person, rest) : nil
        }
    }
}
