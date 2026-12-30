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

    // MARK: What somebody wrote

    /// Foundation has no name for it, and the ones of AppKit and SwiftUI are for drawing.
    public enum Underlined: AttributedStringKey { public typealias Value = Bool; public static let name = "verso.underlined" }

    /// The same for notes. There, two lines below a word mean underlined, as people know it from other apps: assistants use them for bold.
    public static func note(_ text: String) -> AttributedString {
        guard text.contains("__") else { return inline(text) }
        // Signs that nobody types stand in for them, because the parser would take them for bold.
        let all = Array(text)
        func isWord(_ i: Int) -> Bool { all.indices.contains(i) && (all[i].isLetter || all[i].isNumber || all[i] == "_") }
        func isEmpty(_ i: Int) -> Bool { !all.indices.contains(i) || all[i].isWhitespace || all[i] == "_" }
        func isPair(_ i: Int) -> Bool { all.indices.contains(i + 1) && all[i] == "_" && all[i + 1] == "_" }
        var words = "", i = 0, end = -1
        while i < all.count {
            if i == end { words.append("\u{E001}"); (i, end) = (i + 2, -1); continue }
            if end < i, isPair(i), !isWord(i - 1), !isEmpty(i + 2) {
                // Within one line.
                let close = all[(i + 3)...].indices.prefix { !all[$0].isNewline }.first { isPair($0) && !isEmpty($0 - 1) && !isWord($0 + 2) }
                if let close { words.append("\u{E000}"); (i, end) = (i + 2, close); continue }
            }
            words.append(all[i])
            i += 1
        }
        var result = inline(words)
        while let start = result.characters.firstIndex(of: "\u{E000}") {
            let isCode = result.runs[start].inlinePresentationIntent?.contains(.code) == true
            guard let end = result.characters[start...].firstIndex(of: "\u{E001}") else { break }
            let next = result.characters.index(after: start)
            if !isCode { result[next..<end][Underlined.self] = true }
            for place in [end, start] { result.replaceSubrange(place..<result.characters.index(after: place), with: AttributedString(isCode ? "__" : "", attributes: result.runs[place].attributes)) }
        }
        return result
    }

    /// Nothing in it is a mark, so it is shown as it was typed, with every empty line.
    public static func isPlain(_ text: String) -> Bool {
        guard text.contains(#/[*_`~\[]|^\s*(?:[-+•>|\#]|\d{1,4}[.)])/#.anchorsMatchLineEndings()) else { return true }
        let found = blocks(text)
        guard found.allSatisfy({ if case .text = $0 { true } else { false } }) else { return false }
        return note(text).runs.allSatisfy { $0.inlinePresentationIntent == nil && $0.link == nil && $0[Underlined.self] == nil }
    }

    /// Whether a text ends inside of a block of code.
    static func isInCode(_ text: String) -> Bool {
        var fence: Substring?
        for line in text.split(separator: "\n") {
            let bare = line.drop { $0 == " " }
            if let open = fence { let end = bare.trimmingCharacters(in: .whitespaces); if end.count >= open.count, end.allSatisfy({ $0 == open.first }) { fence = nil } }
            else { fence = bare.prefixMatch(of: /`{3,}(?=[^`]*$)|~{3,}/)?.output }
        }
        return fence != nil
    }

    /// Ticks or clears one of the boxes, counted from the top.
    public static func tick(_ box: Int, in text: String) -> String {
        var lines = text.components(separatedBy: "\n"), count = 0
        for i in lines.indices where !isInCode(lines[..<i].joined(separator: "\n")) {
            guard let found = lines[i].firstMatch(of: #/^(\s*(?:[-*+•]|\d{1,4}[.)]) +\[)([ xX])\] /#) else { continue }
            if count == box {
                lines[i].replaceSubrange(found.output.2.startIndex..<found.output.2.endIndex, with: found.output.2 == " " ? "x" : " ")
                break
            }
            count += 1
        }
        return lines.joined(separator: "\n")
    }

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
