import Foundation

/// The marks in what somebody wrote themselves, such as `**bold**` or `- milk`.
///
/// Not `Markdown`, which reads what assistants write. A note is full of signs that mean nothing: `2*3*4`, `src/__init__.py`, `> 500 orders`.
/// So a mark only counts where nobody could have meant anything else, and everything that isn't one stays exactly as it was typed.
public enum NoteText {
    /// Foundation has no name for it, and the ones of AppKit and SwiftUI are for drawing.
    public enum Underlined: AttributedStringKey { public typealias Value = Bool; public static let name = "verso.underlined" }

    // MARK: Lines

    public static func blocks(_ text: String) -> [Markdown.Block] { read(text).blocks }

    /// The blocks, and in which lines the boxes are.
    private static func read(_ text: String) -> (blocks: [Markdown.Block], boxes: [Int]) {
        var blocks: [Markdown.Block] = [], boxes: [Int] = [], paragraph: [Substring] = [], code: (fence: Substring, indent: Int, lines: [Substring])?
        func close() { if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))); paragraph = [] } }
        func end() { if let block = code { blocks.append(.code(block.lines.joined(separator: "\n"))); code = nil } }
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        // With "+ cheap" in it, "- loud" is a minus.
        let hasPlus = lines.contains { $0.drop(while: \.isWhitespace).hasPrefix("+ ") }
        for (i, line) in lines.enumerated() {
            let bare = line.drop(while: \.isWhitespace), front = line.prefix(while: \.isWhitespace), indent = front.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if let open = code {
                if closes(bare, open.fence) { end() } else { code?.lines.append(line.dropFirst(min(open.indent, front.count))) }
                continue
            }
            guard let first = bare.first else { close(); continue }
            guard "`~#-*_+•>|".contains(first) || first.isNumber else { paragraph.append(line); continue }
            if let fence = fence(bare) { close(); code = (fence, front.count, []); continue }
            if let heading = bare.wholeMatch(of: /(?:#{1,6}) +(\S.*)/) { close(); blocks.append(.heading(String(heading.1))); continue }
            if bare.count >= 3, bare.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == "-" }) { close(); blocks.append(.rule); continue }
            // "> 500 orders" is a number of orders, unless it goes on with a quote.
            if let quote = bare.wholeMatch(of: /> +(\S.*)/), !(quote.1.first?.isNumber ?? false) || paragraph.isEmpty && isQuote(blocks.last) && lines[i - 1].drop(while: \.isWhitespace).hasPrefix(">") {
                close()
                if case .quote(let before) = blocks.last, i > 0, lines[i - 1].drop(while: \.isWhitespace).hasPrefix(">") { blocks[blocks.count - 1] = .quote(before + "\n" + quote.1) } else { blocks.append(.quote(String(quote.1))) }
                continue
            }
            if let item = bare.wholeMatch(of: /([-*+•]|\d{1,4}[.)]) +(\S.*)/), item.2.contains(where: { $0.isLetter || !$0.isASCII || $0.isNumber && !first.isNumber }), !item.2.hasPrefix(item.1 + " ") {
                close()
                var words = String(item.2), marker = switch item.1 { case "-": hasPlus ? "−" : "•"; case "*": "•"; default: String(item.1) }
                if let box = words.prefixMatch(of: /\[([ xX])\] +/) { marker = box.1 == " " ? "☐" : "☑"; words = String(words[box.range.upperBound...]); boxes.append(i) }
                blocks.append(.item(marker: marker, depth: min(indent / 2, 3), text: words))
                continue
            }
            paragraph.append(line)
        }
        end()
        close()
        return (blocks, boxes)
    }

    private static func isQuote(_ block: Markdown.Block?) -> Bool { if case .quote = block { true } else { false } }
    private static func fence(_ bare: Substring) -> Substring? { bare.prefixMatch(of: /`{3,}(?=[^`]*$)/)?.output }
    private static func closes(_ bare: Substring, _ fence: Substring) -> Bool { let end = bare.trimmingCharacters(in: .whitespaces); return end.count >= fence.count && end.allSatisfy { $0 == "`" } }

    /// Whether a text ends inside of a block of code.
    static func isInCode(_ text: String) -> Bool {
        guard text.contains("```") else { return false }
        var open: Substring?
        for line in text.split(whereSeparator: \.isNewline) {
            let bare = line.drop(while: \.isWhitespace)
            if let fence = open { if closes(bare, fence) { open = nil } } else { open = fence(bare) }
        }
        return open != nil
    }

    /// Ticks or clears one of the boxes, counted from the top.
    public static func tick(_ box: Int, in text: String) -> String {
        let boxes = read(text).boxes
        guard boxes.indices.contains(box) else { return text }
        var line = 0, i = text.startIndex
        while line < boxes[box], let end = text[i...].firstIndex(where: { $0 == "\n" || $0 == "\r\n" }) { i = text.index(after: end); line += 1 }
        guard let open = text[i...].firstIndex(of: "[") else { return text }
        let sign = text.index(after: open)
        return text.replacingCharacters(in: sign...sign, with: text[sign] == " " ? "x" : " ")
    }

    /// Nothing in it is a mark, so it is shown as it was typed, with every empty line.
    public static func isPlain(_ text: String) -> Bool {
        guard text.contains(where: { "*_`~[#->+•".contains($0) || $0.isNumber }) else { return true }
        return blocks(text).allSatisfy { if case .text(let words) = $0 { pieces(words).allSatisfy(\.isPlain) } else { false } }
    }

    /// Only the words, for where there is no room for anything else.
    public static func plain(_ text: String) -> String {
        func words(_ text: String) -> String { pieces(text).map(\.words).joined() }
        return blocks(text).compactMap { block -> String? in
            switch block {
            case .text(let text), .heading(let text), .quote(let text): words(text)
            case .item(let marker, _, let text): "\(marker) \(words(text))"
            case .code(let code): code
            case .table, .rule: nil
            }
        }.joined(separator: "\n")
    }

    // MARK: Words

    struct Style: OptionSet { let rawValue: Int; static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), underline = Style(rawValue: 4), strike = Style(rawValue: 8), code = Style(rawValue: 16) }
    struct Piece { var words: String, style: Style = [], link: URL? = nil; var isPlain: Bool { style.isEmpty && link == nil } }

    /// Bold, italic, underlined, struck through, code and links within the lines of a paragraph.
    public static func words(_ text: String) -> AttributedString {
        pieces(text).reduce(into: AttributedString()) { all, piece in
            var part = AttributedString(piece.words), intent: InlinePresentationIntent = []
            for (style, own) in [(Style.bold, InlinePresentationIntent.stronglyEmphasized), (.italic, .emphasized), (.strike, .strikethrough), (.code, .code)] where piece.style.contains(style) { intent.insert(own) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if piece.style.contains(.underline) { part[Underlined.self] = true }
            if let link = piece.link { part.link = link }
            all += part
        }
    }

    static func pieces(_ text: String) -> [Piece] {
        var all: [Piece] = []
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { all.append(Piece(words: "\n")) }
            guard line.contains(where: { "*_`~[".contains($0) }) else { all.append(Piece(words: String(line))); continue }
            var scan = Scan(letters: Array(line))
            scan.read(0..<scan.letters.count, [], into: &all)
        }
        return all
    }

    /// Two marks that belong together in one line, counted in letters.
    struct Pair { var open: Range<Int>, close: Range<Int>, style: Style }
    static func pairs(_ line: String) -> [Pair] {
        var scan = Scan(letters: Array(line)), all: [Piece] = []
        scan.read(0..<scan.letters.count, [], into: &all)
        return scan.pairs
    }

    private struct Scan {
        let letters: [Character]
        var pairs: [Pair] = []
        /// From here on nothing ends such a mark any more, so nobody has to look again.
        var hopeless: [String: Int] = [:]
        init(letters: [Character]) { self.letters = letters }
        private static let marks: [(text: String, style: Style)] = [("***", [.bold, .italic]), ("**", .bold), ("__", .underline), ("~~", .strike), ("*", .italic), ("_", .italic)]

        private func has(_ mark: String, _ i: Int) -> Bool { mark.indices.lazy.enumerated().allSatisfy { i + $0.offset < letters.count && letters[i + $0.offset] == mark[$0.element] } }
        /// Letters and digits. Writing without spaces between the words, such as Japanese, has no such parts of words.
        private func isWord(_ i: Int) -> Bool { letters.indices.contains(i) && (letters[i].isNumber || letters[i].isLetter && (letters[i].isASCII || letters[i].isCased)) }
        /// Part of a word, and for the marks that names, paths and patterns are full of also what holds those together.
        private func joins(_ i: Int, _ mark: String) -> Bool {
            isWord(i) || letters.indices.contains(i) && ("*__".contains(mark) || mark == "_") && "/\\@=&%$^#<".contains(letters[i])
        }
        private func isEmpty(_ i: Int) -> Bool { !letters.indices.contains(i) || letters[i].isWhitespace }
        /// How many of the same sign stand together at a place, and where they begin.
        private func run(_ i: Int) -> Range<Int> {
            var from = i, to = i + 1
            while from > 0, letters[from - 1] == letters[i] { from -= 1 }
            while to < letters.count, letters[to] == letters[i] { to += 1 }
            return from..<to
        }
        /// `'*.txt'` and `".*error.*"` are patterns.
        private func isQuoted(_ i: Int, _ mark: String) -> Bool { mark.count == 1 && letters.indices.contains(i) && "'\"".contains(letters[i]) }

        private func opens(_ mark: String, _ i: Int, in range: Range<Int>) -> Bool {
            let sign = mark.first!, next = i + mark.count
            guard next < range.upperBound, !isEmpty(next), !")]},.;:!?".contains(letters[next]) else { return false }
            // Three together can be two that begin at the same place.
            if letters[next] == sign { return mark.count < 3 && sign == "*" && run(i).clamped(to: range).count == 3 && run(i).clamped(to: range).lowerBound == i }
            return i == range.lowerBound || letters[i - 1] != sign && !joins(i - 1, mark) && !isQuoted(i - 1, mark) && !(mark.count == 1 && letters[i - 1] == ".")
        }
        private func ends(_ mark: String, _ i: Int, from: Int, to limit: Int) -> Bool {
            let sign = mark.first!, next = i + mark.count
            guard has(mark, i), next <= limit, i > from, !isEmpty(i - 1), !"([{".contains(letters[i - 1]) else { return false }
            // Or end there: the outer one takes what is left.
            if letters[i - 1] == sign { let run = run(i); guard mark.count < 3, sign == "*", run.count == 3, next == min(run.upperBound, limit) else { return false } }
            guard letters[from..<i].contains(where: { $0.isLetter || $0.isNumber || !$0.isASCII }) else { return false }
            guard next < limit else { return true }
            return letters[next] != sign && !joins(next, mark) && !isQuoted(next, mark) && !(mark != "**" && letters[next] == "." && isWord(next + 1))
        }
        /// Names in Python, which nobody wants to underline.
        private static let names: Set = ["init", "main", "name", "file", "str", "repr", "call", "dict", "doc", "all", "len", "eq", "hash", "iter", "next", "enter", "exit", "new", "del", "class", "version", "future", "getattr", "setattr",
                                         "getitem", "setitem", "slots", "dirname", "filename", "proto", "typename", "package", "path", "import", "annotations", "module"]

        /// As far as an address goes. Whatever is in it belongs to it.
        private func address(_ i: Int, _ limit: Int) -> Int? {
            guard "hHwW".contains(letters[i]), !isWord(i - 1), i + 4 < limit else { return nil }
            let start = String(letters[i..<min(i + 8, limit)]).lowercased()
            guard start.hasPrefix("http://") || start.hasPrefix("https://") || start.hasPrefix("www.") else { return nil }
            return letters[i..<limit].firstIndex(where: \.isWhitespace) ?? limit
        }

        mutating func read(_ range: Range<Int>, _ style: Style, into all: inout [Piece]) {
            var i = range.lowerBound, start = i
            func flush(_ all: inout [Piece], to end: Int) { if end > start { all.append(Piece(words: String(letters[start..<end]), style: style)) } }
            outer: while i < range.upperBound {
                let c = letters[i]
                if let end = address(i, range.upperBound) { i = end; continue }
                if c == "`" {
                    // "don`t" is only a strange apostrophe.
                    if isWord(i - 1) { i += 1; continue }
                    let size = letters[i..<range.upperBound].prefix { $0 == "`" }.count, mark = String(repeating: "`", count: size), from = i + size
                    if let end = find(mark, from: from, to: range.upperBound, where: { scan, at in scan.has(mark, at) && scan.letters[at - 1] != "`" && !(at + size < scan.letters.count && scan.letters[at + size] == "`") }), end > from {
                        flush(&all, to: i)
                        pairs.append(Pair(open: i..<from, close: end..<(end + size), style: .code))
                        all.append(Piece(words: String(letters[from..<end]), style: style.union(.code)))
                        (i, start) = (end + size, end + size)
                    } else { i = from }
                    continue
                }
                if c == "[", let (words, link, end) = link(i, range.upperBound) {
                    flush(&all, to: i)
                    var inner: [Piece] = []
                    read(words, style, into: &inner)
                    all += inner.map { var piece = $0; piece.link = link; return piece }
                    (i, start) = (end, end)
                    continue
                }
                if "*_~".contains(c) {
                    for mark in Self.marks where has(mark.text, i) && opens(mark.text, i, in: range) {
                        let from = i + mark.text.count
                        guard let end = find(mark.text, from: from, to: range.upperBound, where: { $0.ends(mark.text, $1, from: from, to: range.upperBound) }), end > from else { continue }
                        if mark.text == "__", Self.names.contains(String(letters[from..<end])) { break }
                        flush(&all, to: i)
                        pairs.append(Pair(open: i..<from, close: end..<(end + mark.text.count), style: mark.style))
                        read(from..<end, style.union(mark.style), into: &all)
                        (i, start) = (end + mark.text.count, end + mark.text.count)
                        continue outer
                    }
                    // Not a mark, and neither is any of those that stand together with it.
                    i += letters[i..<range.upperBound].prefix { $0 == c }.count
                    continue
                }
                i += 1
            }
            flush(&all, to: range.upperBound)
        }

        private mutating func find(_ mark: String, from: Int, to limit: Int, where fits: (Scan, Int) -> Bool) -> Int? {
            if let known = hopeless[mark], from >= known { return nil }
            var i = from
            while i < limit {
                if letters[i] == mark.first, fits(self, i) { return i }
                i += 1
            }
            if limit == letters.count { hopeless[mark] = min(hopeless[mark] ?? .max, from) }
            return nil
        }

        private func link(_ i: Int, _ limit: Int) -> (words: Range<Int>, url: URL, end: Int)? {
            // No longer than anybody writes, so that many brackets are no work.
            let near = min(limit, i + 200)
            guard let close = letters[i..<near].firstIndex(of: "]"), close > i + 1, close + 1 < limit, letters[close + 1] == "(",
                  let end = bracket(close + 1, min(limit, close + 4096)),
                  let url = Fetcher.webLink(String(letters[(close + 2)..<end])) else { return nil }
            return ((i + 1)..<close, url, end + 1)
        }
        /// Where the one that opens here is closed. An address can have some of its own.
        private func bracket(_ i: Int, _ limit: Int) -> Int? {
            var depth = 0
            for place in i..<limit {
                switch letters[place] { case "(": depth += 1; case ")": depth -= 1; case let c where c.isWhitespace: return nil; default: break }
                if depth == 0 { return place }
            }
            return nil
        }
    }

    /// Where in a text code stands, for whoever looks for something else in there.
    static func code(in text: String) -> [Range<String.Index>] {
        guard text.contains("`") else { return [] }
        return text.matches(of: /(?s)```.*?(?:```|$)|`[^`\n]+`/).map(\.range).filter { range in
            range.lowerBound == text.startIndex || { !$0.isLetter && !$0.isNumber }(text[text.index(before: range.lowerBound)])
        }
    }
}
