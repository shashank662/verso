import Foundation

/// The blocks of a text in Markdown, as far as a small window needs them. What it doesn't know stays as it was written, and a
/// text that is still being written is never a problem.
public enum Markdown {
    public enum Block: Hashable, Sendable {
        case text(String), heading(String), quote(String), rule
        case item(marker: String, depth: Int, text: String)
        case code(String)
        case table([[String]])
    }

    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], paragraph: [Substring] = []
        func close() { if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))); paragraph = [] } }
        let lines = text.replacing("\r\n", with: "\n").replacing("\t", with: "    ").split(separator: "\n", omittingEmptySubsequences: false)
        var i = 0
        while i < lines.count {
            let line = lines[i], bare = line.drop { $0 == " " }, indent = line.utf8.count - bare.utf8.count
            i += 1
            // Most lines are plain words. Only those that begin like something else are looked at more closely.
            guard let first = bare.first else { close(); continue }
            let isMarked = "`~#-*_+•>|".contains(first) || first.isNumber
            if isMarked, let fence = bare.prefixMatch(of: /`{3,}(?=[^`]*$)|~{3,}/)?.output {
                close()
                var code: [Substring] = []
                // An open end means that the rest is still to come.
                while i < lines.count {
                    let next = lines[i], end = next.trimmingCharacters(in: .whitespaces)
                    i += 1
                    if end.count >= fence.count, end.allSatisfy({ $0 == fence.first }) { break }
                    code.append(next.dropFirst(min(indent, next.count - next.drop { $0 == " " }.count)))
                }
                while code.last?.allSatisfy(\.isWhitespace) == true { code.removeLast() }
                if !code.isEmpty { blocks.append(.code(code.joined(separator: "\n"))) }
            } else if isMarked, let heading = bare.wholeMatch(of: /#{1,6} +(.+?)(?: +#+)? */) { close(); blocks.append(.heading(String(heading.1))) }
            else if isMarked, bare.wholeMatch(of: /(?:- *){3,}|(?:\* *){3,}|(?:_ *){3,}/) != nil { close(); blocks.append(.rule) }
            else if isMarked, let item = bare.wholeMatch(of: /([-*+•]|\d{1,4}[.)]) +(.*)/) {
                close()
                var words = String(item.2), marker = item.1.first?.isNumber == true ? String(item.1.dropLast()) + "." : "•"
                if let box = words.prefixMatch(of: /\[([ xX])\] +/) { marker = box.1 == " " ? "☐" : "☑"; words = String(words[box.range.upperBound...]) }
                blocks.append(.item(marker: marker, depth: min(indent / 2, 3), text: words))
            } else if bare.hasPrefix(">") {
                close()
                let words = String(bare.dropFirst().drop { $0 == " " })
                if case .quote(let before) = blocks.last { blocks[blocks.count - 1] = .quote(before + "\n" + words) } else { blocks.append(.quote(words)) }
            } else if bare.hasPrefix("|"), bare.dropFirst().contains("|") {
                close()
                let isDivider = bare.allSatisfy { "|-: ".contains($0) }, cells = row(bare)
                if case .table(let rows) = blocks.last, i > 1, lines[i - 2].drop(while: { $0 == " " }).hasPrefix("|") { if !isDivider { blocks[blocks.count - 1] = .table(rows + [cells]) } } else if !isDivider { blocks.append(.table([cells])) }
            } else if indent > 0, paragraph.isEmpty, case .item(let marker, let depth, let words) = blocks.last, i > 1, !lines[i - 2].allSatisfy(\.isWhitespace) {
                // The next line of the same point.
                blocks[blocks.count - 1] = .item(marker: marker, depth: depth, text: words + "\n" + bare)
            } else { paragraph.append(paragraph.isEmpty ? bare : line) }
        }
        close()
        return blocks
    }

    private static func row(_ line: Substring) -> [String] {
        var line = line.drop { $0 == " " }
        while line.last == " " { line.removeLast() }
        if line.first == "|" { line.removeFirst() }
        if line.last == "|" { line.removeLast() }
        return line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Bold, italics, code and links within a line.
    public static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(text)
    }

    /// The words without the marks, line for line, for pasting without formatting. Every line break stays, also the empty
    /// lines between paragraphs. Code keeps its spacing, and lines that are only marks (fences, rules, table dividers) go.
    public static func unformatted(_ text: String) -> String {
        var out: [String] = [], fence: Substring?
        for line in text.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            var bare = line.drop { $0 == " " || $0 == "\t" }
            if let open = fence {
                let end = bare.trimmingCharacters(in: .whitespaces)
                if end.count >= open.count, end.allSatisfy({ $0 == open.first }) { fence = nil } else { out.append(String(line)) }
                continue
            }
            guard let first = bare.first, "`~#-*_+•>|".contains(first) || first.isNumber else { out.append(String(words(line))); continue }
            if let mark = bare.prefixMatch(of: /`{3,}(?=[^`]*$)|~{3,}/)?.output { fence = mark; continue }
            if bare.wholeMatch(of: /(?:- *){3,}|(?:\* *){3,}|(?:_ *){3,}/) != nil { continue }
            if bare.hasPrefix("|"), bare.dropFirst().contains("|") {
                if !bare.allSatisfy({ "|-: ".contains($0) }) { out.append(row(bare).map { words($0[...]) }.joined(separator: "  ")) }
                continue
            }
            while let quote = bare.prefixMatch(of: /> ?/) { bare = bare[quote.range.upperBound...] }
            if let heading = bare.wholeMatch(of: /#{1,6} +(.+?)(?: +#+)? */) { bare = heading.1 }
            else if let item = bare.prefixMatch(of: /(?:[-*+•] +(?:\[[ xX]\] +)?|(\d{1,4}[.)] +))/) {
                bare = bare[item.range.upperBound...]
                if let number = item.1 { bare = number + bare }
            }
            out.append(String(words(bare)))
        }
        return out.joined(separator: "\n")
    }

    private static func words(_ line: Substring) -> String { String(inline(String(line)).characters) }

    /// Only the words, for where there is no room for anything else.
    public static func plain(_ text: String) -> String {
        func words(_ text: String) -> String { String(inline(text).characters) }
        return blocks(text).compactMap { block -> String? in
            switch block {
            case .text(let text), .heading(let text), .quote(let text): words(text)
            case .item(let marker, _, let text): "\(marker) \(words(text))"
            case .code(let code): code
            case .table(let rows): rows.map { $0.map(words).joined(separator: "  ") }.joined(separator: "\n")
            case .rule: nil
            }
        }.joined(separator: "\n")
    }
}
