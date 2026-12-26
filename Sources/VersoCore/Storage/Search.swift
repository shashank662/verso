import Foundation

/// Search the two vocabularies together. A prefix known in either one must not be corrected in the other.
struct SearchIndex {
    let db: Database
    let table, vocabulary: String

    private func contains(_ word: String) throws -> Bool {
        try db.first("SELECT 1 FROM \(table) WHERE \(table) MATCH ? LIMIT 1", Self.prefix(word)) { $0.bool(0) } == true
    }

    private static func prefix(_ word: String) -> String {
        "\"" + word.replacingOccurrences(of: "\"", with: "\"\"") + "\"*"
    }

    static func query(_ words: [String], _ corrections: [String: [String]]) -> String? {
        guard !words.isEmpty else { return nil }
        return words.map { word in
            guard let choices = corrections[word] else { return prefix(word) }
            return "(" + choices.map(prefix).joined(separator: " OR ") + ")"
        }.joined(separator: " AND ")
    }

    static func corrections(_ words: [String], in indexes: [Self], known: [String] = []) throws -> [String: [String]] {
        // Pasted pages still get the ordinary prefix search, without a dictionary walk per word.
        guard words.count <= 12 else { return [:] }
        var changes: [String: [String]] = [:]
        for word in Set(words) where word.utf8.count <= 96 && !word.allSatisfy(\.isNumber) {
            let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let letters = Array(folded.unicodeScalars)
            guard letters.count >= 3, !known.contains(where: { $0.hasPrefix(folded) }),
                  try !indexes.contains(where: { try $0.contains(word) }) else { continue }
            var best = letters.count <= 5 ? 1 : 2
            // At least one piece survives. Leave one letter between them so a single swap can't spoil two.
            let size = (letters.count - best) / (best + 1)
            let pieces = (0...best).map { i in
                String(String.UnicodeScalarView(letters.dropFirst(i * (size + 1)).prefix(size)))
            }
            let filter = pieces.map { _ in "instr(term, ?) > 0" }.joined(separator: " OR ")
            var matches: [String: Int] = [:]
            for index in indexes {
                try index.db.forEachRow("SELECT term, doc FROM \(index.vocabulary) WHERE \(filter)", pieces) { row in
                    let term = row.text(0)
                    let start = Array(term.unicodeScalars.prefix(letters.count + best))
                    guard let cost = distance(letters[...], start[...], best) else { return }
                    if cost < best { matches.removeAll(keepingCapacity: true); best = cost }
                    matches[term, default: 0] += row.int(1)
                }
            }
            if !matches.isEmpty {
                changes[word] = matches.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3).map(\.key)
            }
        }
        return changes
    }

    /// Only one or two edits can be left. Branch at the first mismatch rather than filling a whole distance matrix.
    /// A suffix of the candidate costs nothing: the person might still be typing.
    private static func distance(_ word: ArraySlice<Unicode.Scalar>, _ term: ArraySlice<Unicode.Scalar>, _ budget: Int) -> Int? {
        var a = word, b = term
        while !a.isEmpty && a.first == b.first { a = a.dropFirst(); b = b.dropFirst() }
        if a.isEmpty { return 0 }
        guard budget > 0, a.count <= b.count + budget else { return nil }
        if b.isEmpty { return a.count }
        let x = a.dropFirst(), y = b.dropFirst()
        var best = budget + 1
        func tryEdit(_ left: ArraySlice<Unicode.Scalar>, _ right: ArraySlice<Unicode.Scalar>) {
            if let cost = distance(left, right, budget - 1) { best = min(best, 1 + cost) }
        }
        tryEdit(x, y)
        tryEdit(x, b)
        tryEdit(a, y)
        if x.first == b.first && y.first == a.first { tryEdit(x.dropFirst(), y.dropFirst()) }
        // A transposition and an insertion or deletion between the two letters.
        if budget == 2 {
            if x.first == b.first, y.dropFirst().first == a.first, y.dropFirst(2).starts(with: x.dropFirst()) { best = min(best, 2) }
            if y.first == a.first, x.dropFirst().first == b.first, y.dropFirst().starts(with: x.dropFirst(2)) { best = min(best, 2) }
        }
        return best <= budget ? best : nil
    }

    func hits(_ query: String, _ limit: Int) throws -> [NotebookHit] {
        let date = table == "clip_index" ? "(SELECT created_at FROM clips WHERE id = clip_index.rowid)" : "stamp"
        func detail(_ column: String) -> String {
            table == "clip_index" ? "(SELECT \(column) FROM clips WHERE id = clip_index.rowid)" :
                "CASE WHEN notebook.rowid % 4 = 3 THEN (SELECT \(column) FROM blocks WHERE id = notebook.rowid / 4) END"
        }
        let name = table == "clip_index" ? "NULL" : detail("pin_name")
        return try db.query("""
            SELECT rowid, substr(coalesce(nullif(\(name), ''), text), 1, 200), pinned, \(date) AS moment, bm25(\(table)) AS score,
                   \(detail("kind")), \(detail("file_count")), \(detail("bundle_id")), \(name) <> ''
            FROM \(table) WHERE \(table) MATCH ? ORDER BY pinned DESC, score, moment DESC, rowid DESC LIMIT ?
            """, query, limit) { row in
            let key = row.int(0), id = key / 4
            let source: NotebookHit.ID
            if table == "clip_index" { source = .clip(key) }
            else {
                switch key % 4 {
                case 0: source = .item(.book(id))
                case 1: source = .item(.chapter(id))
                case 2: source = .item(.page(id))
                default: source = .item(.block(id))
                }
            }
            return NotebookHit(id: source, preview: row.text(1), isCode: row.text(5) == "code",
                               pinned: row.bool(2), date: row.date(3), score: row.double(4), kind: Clip.Kind(rawValue: row.text(5)) ?? .text,
                               fileCount: row.int(6), bundleID: row.text(7), named: row.bool(8))
        }
    }

    static func notebook(_ path: String, clips: Database?, words: [String], limit: Int, known: [String]?) throws -> NotebookResults {
        let db = try Database(reading: path)
        var indexes = [SearchIndex(db: db, table: "notebook", vocabulary: "notebook_words")]
        if let clips { indexes.append(SearchIndex(db: clips, table: "clip_index", vocabulary: "clip_words")) }
        // Search everything shares one spelling decision across current items, history, books and copies.
        var dictionaries = indexes
        if known != nil { dictionaries.append(SearchIndex(db: db, table: "search", vocabulary: "search_words")) }
        let changes = try corrections(words, in: dictionaries, known: known ?? [])
        guard let query = query(words, changes) else { return NotebookResults(hits: [], corrections: [:]) }
        let hits = try indexes.flatMap { try $0.hits(query, limit) }.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.score != $1.score { return $0.score < $1.score }
            return $0.date > $1.date
        }
        return NotebookResults(hits: Array(hits.prefix(limit)), corrections: changes)
    }
}

extension ClipArchive {
    func search(_ path: String, words: [String], limit: Int, known: [String]?) throws -> NotebookResults {
        try SearchIndex.notebook(path, clips: db, words: words, limit: limit, known: known)
    }
}

extension Store {
    /// Also used by history, whose results are still paged by date.
    public func corrections(for text: String) -> [String: [String]] { corrections(Self.words(text)) }

    private var knownPrefixes: [String] {
        (hasPeople ? people.flatMap(People.words) : []) + projects.map { $0.key.lowercased() }
    }

    func corrections(_ words: [String]) -> [String: [String]] {
        guard !words.isEmpty, words.count <= 12 else { return [:] }
        let index = SearchIndex(db: db, table: "search", vocabulary: "search_words")
        return (try? SearchIndex.corrections(words, in: [index], known: knownPrefixes)) ?? [:]
    }

    public func searchNotebook(_ text: String, clips: Clips? = nil, limit: Int = 50, searchEverything: Bool = false) async throws -> NotebookResults {
        guard text.utf8.count <= 4096 else { throw CheckProblem("Search for a few words at a time.") }
        let words = Self.words(text), path = home.database.path, count = min(200, max(0, limit))
        guard !words.isEmpty, count > 0 else { return NotebookResults(hits: [], corrections: [:]) }
        let known = searchEverything ? knownPrefixes : nil
        if let clips {
            guard clips.home.root == home.root else { throw CheckProblem("The clipboard belongs to a different notebook.") }
            return try await clips.archive.search(path, words: words, limit: count, known: known)
        }
        return try await Task.detached { try SearchIndex.notebook(path, clips: nil, words: words, limit: count, known: known) }.value
    }
}
