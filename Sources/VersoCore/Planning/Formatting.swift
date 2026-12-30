import Foundation

/// What somebody can do to a text while writing it. All of it is ordinary text with marks in it, so what was written before stays as it
/// is, and search, backups and other apps need to know nothing about it.
public enum Formatting: String, CaseIterable, Sendable {
    case bold, italic, underline, strike, code, codeBlock, link, heading, bullets, numbers, boxes, quote

    /// Around the words.
    var mark: String? {
        switch self { case .bold: "**"; case .italic: "*"; case .underline: "__"; case .strike: "~~"; case .code: "`"; default: nil }
    }
    /// In front of a line.
    func start(_ number: Int) -> String? {
        switch self { case .heading: "# "; case .bullets: "- "; case .numbers: "\(number). "; case .boxes: "- [ ] "; case .quote: "> "; default: nil }
    }

    /// One change to a text and what is selected after it. Counted as AppKit does.
    public struct Change: Equatable, Sendable {
        public var range: NSRange, words: String, selection: NSRange
        public func applied(to text: String) -> String { (text as NSString).replacingCharacters(in: range, with: words) }
    }

    private static func within(_ all: NSString, _ range: NSRange) -> NSRange {
        let start = min(max(range.location, 0), all.length)
        return NSRange(location: start, length: min(max(range.length, 0), all.length - start))
    }

    /// The same once more takes it away again.
    public func change(_ text: String, _ selection: NSRange) -> Change {
        let all = text as NSString
        let picked = Self.within(all, selection), chosen = all.substring(with: picked)
        if let mark {
            // Backticks around several lines are a block.
            if self == .code, chosen.contains(where: \.isNewline) { return Self.codeBlock.change(text, selection) }
            return wrap(all, picked, mark)
        }
        if start(1) != nil { return lines(all, picked) }
        if self == .link {
            // The cursor goes to where something is missing.
            let words = "[\(chosen)]()"
            return Change(range: picked, words: words, selection: NSRange(location: picked.location + (chosen.isEmpty ? 1 : (words as NSString).length - 1), length: 0))
        }
        let after = NSMaxRange(picked)
        if picked.location >= 4, after + 4 <= all.length, all.substring(with: NSRange(location: picked.location - 4, length: 4)) == "```\n", all.substring(with: NSRange(location: after, length: 4)) == "\n```" {
            return Change(range: NSRange(location: picked.location - 4, length: picked.length + 8), words: chosen, selection: NSRange(location: picked.location - 4, length: picked.length))
        }
        let isAtStart = picked.location == 0 || all.character(at: picked.location - 1) == 10, isAtEnd = NSMaxRange(picked) == all.length || all.character(at: NSMaxRange(picked)) == 10
        let before = (isAtStart ? "" : "\n") + "```\n"
        return Change(range: picked, words: before + chosen + "\n```" + (isAtEnd ? "" : "\n"), selection: NSRange(location: picked.location + (before as NSString).length, length: picked.length))
    }

    private func wrap(_ all: NSString, _ picked: NSRange, _ mark: String) -> Change {
        let size = (mark as NSString).length, sign = (mark as NSString).character(at: 0)
        /// How many of the sign stand directly before or after a place.
        func count(from place: Int, _ step: Int) -> Int {
            var n = 0, i = place
            while i >= 0, i < all.length, all.character(at: i) == sign { n += 1; i += step }
            return n
        }
        /// One star is italic, two are bold, and three are both.
        func isMarked(_ n: Int) -> Bool { self == .italic ? n == 1 || n == 3 : n >= size }
        guard picked.length > 0 else {
            let before = count(from: picked.location - 1, -1), after = count(from: picked.location, 1)
            if isMarked(before), isMarked(after) {
                // Nothing in between yet, so it goes away. Otherwise this is where it ends.
                return Change(range: NSRange(location: picked.location - size, length: 2 * size), words: "", selection: NSRange(location: picked.location - size, length: 0))
            }
            if after == size { return Change(range: NSRange(location: picked.location, length: 0), words: "", selection: NSRange(location: picked.location + size, length: 0)) }
            return Change(range: picked, words: mark + mark, selection: NSRange(location: picked.location + size, length: 0))
        }
        // Inside of a pair that is there already
        let chosen = all.substring(with: picked), line = all.lineRange(for: NSRange(location: picked.location, length: 0)), words = all.substring(with: line)
        for pair in NoteText.pairs(words) where pair.style.contains(style) {
            func place(_ i: Int) -> Int { line.location + String(words.prefix(i)).utf16.count }
            if place(pair.open.upperBound) == picked.location, place(pair.close.lowerBound) == NSMaxRange(picked) { return unwrapped(all, picked, size) }
        }
        // Marks that are only not shown because something is wrong with them. In `30*20*10` they are none.
        func isWord(_ i: Int) -> Bool { i >= 0 && i < all.length && (UnicodeScalar(all.character(at: i)).map { $0.properties.isAlphabetic || $0.properties.numericType != nil } ?? false) }
        if NoteText.pairs(chosen).isEmpty, isMarked(count(from: picked.location - 1, -1)), isMarked(count(from: NSMaxRange(picked), 1)), !isWord(picked.location - size - 1), !isWord(NSMaxRange(picked) + size) { return unwrapped(all, picked, size) }
        // Marks only count next to a letter, and only within a line.
        var result = ""
        for line in chosen.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.startIndex > chosen.startIndex { result.append(chosen[chosen.index(before: line.startIndex)]) }
            result += marked(line, mark)
        }
        let isOne = result == mark + chosen + mark
        return Change(range: picked, words: result, selection: isOne ? NSRange(location: picked.location + size, length: picked.length) : NSRange(location: picked.location, length: result.utf16.count))
    }

    private var style: NoteText.Style { switch self { case .bold: .bold; case .italic: .italic; case .underline: .underline; case .strike: .strike; default: .code } }

    private func unwrapped(_ all: NSString, _ picked: NSRange, _ size: Int) -> Change {
        Change(range: NSRange(location: picked.location - size, length: picked.length + 2 * size), words: all.substring(with: picked), selection: NSRange(location: picked.location - size, length: picked.length))
    }

    /// One line, or a part of it, with the marks around it or without them. Whatever isn't a mark, such as `**kwargs`, belongs to the text.
    private func marked(_ line: Substring, _ mark: String) -> String {
        // The sign of a list stays outside, or it is none any more.
        let front = line.firstMatch(of: Self.front)?.output.0 ?? line.prefix(while: \.isWhitespace), rest = line.dropFirst(front.count)
        let core = Array(rest.reversed().drop(while: \.isWhitespace).reversed()), end = rest.dropFirst(core.count)
        guard !core.isEmpty else { return String(line) }
        let pairs = NoteText.pairs(String(core)).filter { $0.style.contains(style) }, isDone = pairs.contains { $0.open.lowerBound == 0 && $0.close.upperBound == core.count }
        // The same mark in the middle would end it, so it goes away.
        var gone = Set<Int>()
        for pair in pairs { gone.formUnion(pair.open.lowerBound..<(pair.open.lowerBound + mark.count)); gone.formUnion((pair.close.upperBound - mark.count)..<pair.close.upperBound) }
        let bare = String(core.enumerated().filter { !gone.contains($0.offset) }.map(\.element))
        return front + (isDone ? bare : mark + bare + mark) + end
    }

    /// Whatever stands in front of a line of this kind.
    private static var front: Regex<(Substring, Substring)> { #/^(\s*)(?:(?:[-*+•]|\d{1,4}[.)]) (?:\[[ xX]\] )?|> ?|\#{1,6} )/# }
    private var own: Regex<Substring> {
        switch self {
        case .heading: #/\s*\#{1,6} /#
        case .numbers: #/\s*\d{1,4}[.)] /#
        case .boxes: #/\s*[-*+•] \[[ xX]\] /#
        case .quote: #/\s*> ?/#
        default: #/\s*[-*+•] (?!\[[ xX]\] )/#
        }
    }

    /// The number at the beginning of a line that has one.
    private static func number(_ line: Substring) -> Int? { line.firstMatch(of: #/^\s*(\d{1,4})[.)] /#).flatMap { Int($0.output.1) } }

    private func lines(_ all: NSString, _ picked: NSRange) -> Change {
        var range = all.lineRange(for: picked)
        // Without the end of the last line, which belongs to nobody.
        if range.length > 0, all.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        let old = all.substring(with: range).components(separatedBy: "\n"), filled = old.filter { !$0.allSatisfy(\.isWhitespace) }
        let isDone = !filled.isEmpty && filled.allSatisfy { $0.prefixMatch(of: own) != nil }
        var number = 0, last = range.location == 0 ? nil : Self.number(all.substring(with: all.lineRange(for: NSRange(location: range.location - 1, length: 0)))[...])
        let new = old.map { line -> String in
            if line.allSatisfy(\.isWhitespace), old.count > 1 { return line }
            number += 1
            var found = line.firstMatch(of: Self.front)
            // "10. November" is a date, unless it goes on with a list.
            if self != .numbers || !isDone, let sign = found, let own = Self.number(sign.output.0), own != 1, own != last.map({ $0 + 1 }) { found = nil }
            last = Self.number(line[...])
            let indent = found.map { String($0.output.1) } ?? String(line.prefix(while: \.isWhitespace))
            return indent + (isDone ? "" : start(number) ?? "") + line.dropFirst(found?.output.0.count ?? indent.count)
        }
        let words = new.joined(separator: "\n"), length = (words as NSString).length
        // One line keeps the cursor among the same letters.
        let end = max(range.location, picked.location + length - range.length)
        return Change(range: range, words: words, selection: old.count == 1 && picked.length == 0 ? NSRange(location: end, length: 0) : NSRange(location: range.location, length: length))
    }

    /// What a new line does: a list goes on, and an empty point ends it.
    public static func newLine(_ text: String, _ selection: NSRange) -> Change {
        let all = text as NSString, picked = Self.within(all, selection)
        let start = all.lineRange(for: NSRange(location: picked.location, length: 0)).location, plain = Change(range: picked, words: "\n", selection: NSRange(location: picked.location + 1, length: 0))
        let line = all.substring(with: NSRange(location: start, length: picked.location - start)), above = all.substring(to: start)
        guard !NoteText.isInCode(above), let found = line.firstMatch(of: #/^(\s*)(?:([-*+•])|(\d{1,4})([.)])) (\[[ xX]\] )?|^> ?/#) else { return plain }
        if line.dropFirst(found.output.0.count).allSatisfy(\.isWhitespace), NSMaxRange(picked) == all.length || all.character(at: NSMaxRange(picked)) == 10 {
            return Change(range: NSRange(location: start, length: NSMaxRange(picked) - start), words: "", selection: NSRange(location: start, length: 0))
        }
        let next: String
        if let sign = found.output.2 { next = "\(found.output.1 ?? "")\(sign) " + (found.output.5 == nil ? "" : "[ ] ") }
        else if let number = found.output.3.flatMap({ Int($0) }) { next = "\(found.output.1 ?? "")\(number + 1)\(found.output.4 ?? ".") " }
        else { next = "> " }
        return Change(range: picked, words: "\n" + next, selection: NSRange(location: picked.location + 1 + (next as NSString).length, length: 0))
    }
}
