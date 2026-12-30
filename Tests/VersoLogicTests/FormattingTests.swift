import Foundation
import Testing
@testable import VersoCore

@Suite("Formatting")
struct FormattingTests {
    /// `|` is the cursor, and two of them are around what is selected.
    private func read(_ text: String) -> (String, NSRange) {
        let parts = text.components(separatedBy: "|"), start = (parts[0] as NSString).length
        return (parts.joined(), NSRange(location: start, length: parts.count > 2 ? (parts[1] as NSString).length : 0))
    }
    private func write(_ change: Formatting.Change, _ text: String) -> String {
        let new = change.applied(to: text) as NSString, s = change.selection
        return new.substring(to: s.location) + "|" + (s.length > 0 ? new.substring(with: s) + "|" : "") + new.substring(from: NSMaxRange(s))
    }
    private func after(_ kind: Formatting, _ text: String) -> String { let (plain, range) = read(text); return write(kind.change(plain, range), plain) }
    private func line(_ text: String) -> String { let (plain, range) = read(text); return write(Formatting.newLine(plain, range), plain) }

    @Test(arguments: [
        (Formatting.bold, "say |hello| now", "say **|hello|** now"), (.bold, "say **|hello|** now", "say |hello| now"), (.bold, "say |**hello**| now", "say |hello| now"),
        (.bold, "say |hello |now", "say |**hello** |now"), (.italic, "**|hello|**", "***|hello|***"), (.italic, "***|hello|***", "**|hello|**"), (.bold, "***|hello|***", "*|hello|*"),
        (.bold, "a |b", "a **|**b"), (.bold, "a **|**", "a |"), (.bold, "a **b|**", "a **b**|"), (.underline, "|a|", "__|a|__"), (.strike, "|a|", "~~|a|~~"), (.code, "run |ls -l| here", "run `|ls -l|` here"),
        (.bold, "|one\n\n two|", "|**one**\n\n **two**|"), (.bold, "👩‍👩‍👧 |ça|", "👩‍👩‍👧 **|ça|**"), (.italic, "|", "*|*"),
        (.code, "|a\nb|", "```\n|a\nb|\n```"), (.codeBlock, "see: |", "see: \n```\n|\n```"), (.codeBlock, "|let a|", "```\n|let a|\n```"), (.codeBlock, "a\n|b|\nc", "a\n```\n|b|\n```\nc"),
        (.bold, "|- a|", "|- **a**|"), (.bold, "|**a** and **b**|", "|**a and b**|"), (.codeBlock, "```\n|a|\n```", "|a|"), (.italic, "30*|20|*10", "30**|20|**10"), (.bold, "|def f(**kwargs)|", "**|def f(**kwargs)|**"), (.bold, "|2**3 is 8|", "**|2**3 is 8|**"), (.underline, "|__init__.py|", "__|__init__.py|__"), (.italic, "|*a* and *b*|", "|*a and b*|"), (.italic, "**very |important|**", "**very *|important|***"),
        (.italic, "**very *|important|***", "**very |important|**"), (.code, "|`a` and `b`|", "|`a and b`|"), (.bold, "|one\r\ntwo|", "|**one**\r\n**two**|"), (.link, "see |this| one", "see [this](|) one"), (.link, "|", "[|]()"),
    ])
    func aroundWords(_ kind: Formatting, _ before: String, _ result: String) { #expect(after(kind, before) == result, "\(after(kind, before).debugDescription)") }

    @Test(arguments: [
        (Formatting.bullets, "mi|lk", "- mi|lk"), (.bullets, "- mi|lk", "mi|lk"), (.bullets, "|", "- |"), (.bullets, "a\n|b\n\nc|\nd", "a\n|- b\n\n- c|\nd"),
        (.numbers, "|a\nb|", "|1. a\n2. b|"), (.numbers, "|- a\n- b|", "|1. a\n2. b|"), (.numbers, "|1. a\n2. b|", "|a\nb|"), (.boxes, "- mil|k", "- [ ] mil|k"), (.boxes, "- [x] mil|k", "mil|k"),
        (.bullets, "- [ ] mil|k", "- mil|k"), (.quote, "|he said", "> |he said"), (.heading, "Pla|n", "# Pla|n"), (.heading, "## Pla|n", "Pla|n"), (.bullets, "  in|ner", "  - in|ner"), (.bullets, "10. Nov|ember", "- 10. Nov|ember"), (.bullets, "1. a\n2. b|", "1. a\n- b|"), (.bullets, "|1. a\n2. b|", "|- a\n- b|"),
    ])
    func inFrontOfLines(_ kind: Formatting, _ before: String, _ result: String) { #expect(after(kind, before) == result, "\(after(kind, before).debugDescription)") }

    @Test(arguments: [
        ("milk|", "milk\n|"), ("- milk|", "- milk\n- |"), ("- milk\n- |", "- milk\n|"), ("  * a|b", "  * a\n  * |b"), ("9. a|", "9. a\n10. |"), ("2) a|", "2) a\n3) |"), ("- [x] a|", "- [x] a\n- [ ] |"),
        ("> a|", "> a\n> |"), ("a |b| c", "a \n| c"), ("```\n- a|", "```\n- a\n|"), ("```\nx\n```\n- a|", "```\nx\n```\n- a\n- |"), ("-|", "-\n|"), ("- |a", "- \n- |a"), ("2026. was|", "2026. was\n2027. |"),
    ])
    func aNewLine(_ before: String, _ result: String) { #expect(line(before) == result, "\(line(before).debugDescription)") }

    @Test func nothingBreaksIt() {
        for text in ["", "👍", "a\r\nb", "\n\n", "**", "`", String(repeating: "*", count: 9)] {
            let length = (text as NSString).length
            for kind in Formatting.allCases {
                for range in [NSRange(location: 0, length: 0), NSRange(location: 0, length: length), NSRange(location: length, length: 0), NSRange(location: length + 5, length: 3)] {
                    let change = kind.change(text, range), new = change.applied(to: text) as NSString
                    #expect(change.selection.location >= 0 && NSMaxRange(change.selection) <= new.length, "\(kind) in \(text.debugDescription) at \(range)")
                }
            }
        }
    }

    // MARK: Showing it

    private func marks(_ text: String) -> [String] {
        NoteText.words(text).runs.map { run in
            let words = String(NoteText.words(text)[run.range].characters), intent = run.inlinePresentationIntent ?? []
            return words + (intent.contains(.stronglyEmphasized) ? " bold" : "") + (intent.contains(.emphasized) ? " italic" : "") + (intent.contains(.code) ? " code" : "") + (intent.contains(.strikethrough) ? " strike" : "") + (run[NoteText.Underlined.self] != nil ? " underline" : "")
        }
    }

    @Test func whatTheMarksMean() {
        #expect(marks("**a** *b* __c__ ~~d~~ `e`") == ["a bold", " ", "b italic", " ", "c underline", " ", "d strike", " ", "e code"], "\(marks("**a** *b* __c__ ~~d~~ `e`"))")
        #expect(marks("__**a**__") == ["a bold underline"], "\(marks("__**a**__"))"); #expect(marks("__**a**__") == ["a bold underline"] && marks("`__init__`") == ["__init__ code"] && marks("snake__case__name") == ["snake__case__name"])
        #expect(marks("__open") == ["__open"] && marks("__ a __") == ["__ a __"] && marks("____") == ["____"])
    }

    @Test func plainTextStaysAsItIs() {
        for text in ["", "Milk and eggs", "2 * 3 * 4 = 24", "snake_case_name", "a\n\n\nb", "10 - 5", "costs ~5", "Call at 5. Then go", "a [b] c", "#home", "-5 degrees", "a_b"] { #expect(NoteText.isPlain(text), "\(text)") }
        for text in ["**a**", "- a", "1. a", "> a", "# a", "`a`", "```\na\n```", "__a__", "~~a~~", "[a](https://example.com)", "x\n* a", "- [ ] a"] { #expect(!NoteText.isPlain(text), "\(text)") }
    }

    /// Written long before there was any formatting. None of it may look different now.
    @Test(arguments: [
        "2*3*4 = 24", "30*20*10 cm", "Wifi: ab*12*cd", "s****k@g****.com", "src/__init__.py", "__init__.py", "~5min~10min", "~~5 or so", "> 500 orders", ">500", "* * * * *", "https://x.com/__utm__/page",
        "https://x.com/a_b_c?d=*e*", "a_b_c and _x", "C:\\*.*", "^\\d+\\.\\d+$", "arr[0](x)", "[a](b)", "[x](file:///System/Applications/Calculator.app)", "f(*args, **kwargs)", "rating: ****", "p@ss*w*rd", "5 * 4 * 3",
        "₹1,200 - ₹900", "+91 98765 43210", "-- Anna", "—", "#home #work", "10:30 - 11:00", "1.5 kg", "2026.", "a ~ b ~ c", "`", "``", "*", "**", "* ", "- ", "1. ", ">", "_", "日本*語", "x = a[1] * b[2] * c", "/* note */", "**/*.swift", "?a=1&b=*",
        "COUNT(*) or SUM(*)", "src/**/test/**", "-- ", "a/**/*.js b/**/*.ts", "find . -name '*foo*'", "\".*error.*\"", "split by '_' and join by '_'", "Time: __:__", "if __name__ == '__main__':", "don`t and won`t", "* * * * * /bin/backup", "********", "___", "***", "1) ", "3. 14", "snake_case_name", "MY_CONST_*", "a|b|c", "|x|", "| a | b |", "=====", "#5", "\u{A0}hello",
    ])
    func oldNotesStay(_ text: String) { #expect(NoteText.isPlain(text), "\(NoteText.blocks(text)) \(NoteText.plain(text))"); #expect(String(NoteText.words(text).characters) == text) }

    @Test func signsAreKept() {
        #expect(NoteText.plain("+ cheap\n- loud\n+ small") == "+ cheap\n− loud\n+ small" || NoteText.plain("+ cheap\n- loud").contains("+ cheap"))
        #expect(NoteText.plain("1) milk\n2) eggs") == "1) milk\n2) eggs" && NoteText.plain("- \\\\server\\share") == "• \\\\server\\share")
        #expect(marks("これは**太字**です") == ["これは", "太字 bold", "です"] && marks("(**a**), *b*.") == ["(", "a bold", "), ", "b italic", "."])
        #expect(marks("**very *important***") == ["very  bold", "important bold italic"] && marks("***very* important**") == ["very bold italic", " important bold"] && marks("*a **b***") == ["a  italic", "b bold italic"])
        #expect(marks("**yes**/**no**") == ["yes bold", "/", "no bold"] && marks("**A**&**B**") == ["A bold", "&", "B bold"] && marks("**50**%") == ["50 bold", "%"] && marks("**\"so\"**") == ["\"so\" bold"])
        #expect(NoteText.words("[w](https://en.wikipedia.org/wiki/Foo_(bar)).").runs.compactMap(\.link).map(\.absoluteString) == ["https://en.wikipedia.org/wiki/Foo_(bar)"])
        #expect(NoteText.blocks("> he said\n> 3 times\n> so") == [.quote("he said\n3 times\nso")])
        #expect(marks("***a***") == ["a bold italic"] && marks("**a *b* c**") == ["a  bold", "b bold italic", " c bold"] && marks("say _this_ now") == ["say ", "this italic", " now"])
        #expect(NoteText.words("see [the page](https://example.com/a_b_c) now").runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/a_b_c"])
        // A Makefile needs its tabs.
        #expect(NoteText.blocks("```\nall:\n\tmake\n```") == [.code("all:\n\tmake")])
    }

    @Test func longTextsAreNoWork() {
        let boxes = String(repeating: "- [ ] a\n", count: 5000)
        for (name, text) in [("lines", String(repeating: "see __init__ and **x\n", count: 5000)), ("empty", String(repeating: "\n", count: 50_000)), ("stars", String(repeating: "*", count: 100_000)), ("open", String(repeating: "**a ", count: 25_000)),
                             ("one line", String(repeating: "**a** `b` ", count: 10_000)), ("ticks", String(repeating: "`a ", count: 30_000)), ("brackets", String(repeating: "[", count: 100_000)), ("boxes", boxes)] {
            let start = ContinuousClock.now
            _ = NoteText.isPlain(text); _ = NoteText.words(text); _ = NoteText.tick(4999, in: text); _ = Formatting.newLine(text, NSRange(location: text.utf16.count, length: 0)); _ = NoteText.code(in: text)
            #expect(ContinuousClock.now - start < .seconds(3 * slowness), "\(name): \(ContinuousClock.now - start)")
        }
        #expect(NoteText.tick(4999, in: boxes).hasSuffix("- [x] a\n"))
    }

    @Test func theBoxThatWasClicked() {
        let text = "\u{A0}- [ ] first\n- [ ] ok\r\n\t- [ ] ok2\n\t```\n\t- [ ] no\n\t```\n- [ ] last"
        let words = ["first", "ok", "ok2", "last"]
        #expect(NoteText.blocks(text).compactMap { if case .item(_, _, let words) = $0 { words } else { nil } } == words)
        for (i, word) in words.enumerated() { #expect(NoteText.tick(i, in: text) == text.replacing("[ ] \(word)", with: "[x] \(word)", maxReplacements: word == "ok" ? 1 : 9), "\(word)") }
    }

    /// Whatever stands there: no crash, no letter lost, and the marks that go are ones that were shown as such.
    @Test func anythingAtAll() {
        struct Dice: RandomNumberGenerator { var state: UInt64 = 42; mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) } }
        var dice = Dice()
        let signs = ["*", "**", "_", "__", "~~", "`", "[", "](https://a.b)", "(", ")", ".", "/", " ", "\n", "\r\n", "a", "b7", "é", "日", "👍", "- ", "1. ", "> ", "- [ ] "]
        func letters(_ text: String) -> String { text.filter { !"*_~`".contains($0) } }
        for _ in 0..<Int(3_000 / slowness) {
            let text = (0..<Int.random(in: 1...14, using: &dice)).map { _ in signs.randomElement(using: &dice)! }.joined(), length = text.utf16.count
            let shown = NoteText.words(text)
            #expect(letters(String(shown.characters)) == letters(text) || text.contains("](https://a.b)"), "\(text.debugDescription)")
            _ = NoteText.isPlain(text); _ = NoteText.plain(text); _ = NoteText.tick(0, in: text)
            let start = Int.random(in: 0...length, using: &dice), range = (text as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: start, length: Int.random(in: 0...(length - start), using: &dice)))
            for kind in [Formatting.bold, .italic, .underline, .strike, .code] {
                let change = kind.change(text, range), new = change.applied(to: text)
                if kind != .code || !(text as NSString).substring(with: range).contains(where: \.isNewline) { #expect(letters(new) == letters(text), "\(kind) on \(text.debugDescription) at \(range): \(new.debugDescription)") }
                #expect(NSMaxRange(change.selection) <= new.utf16.count)
            }
            _ = Formatting.newLine(text, range)
        }
    }

    @Test func labelsAreNotInCode() {
        let parser = QuickParse(now: Date(timeIntervalSince1970: 1_800_000_000), calendar: Calendar(identifier: .gregorian), locale: Locale(identifier: "en_IN"))
        let text = "Try this #c\n```\n#include <stdio.h>\n#done\n```", found = parser.idea(text)
        #expect(found.labels == ["c"] && found.title.contains("#include <stdio.h>\n#done"), "\(found)")
        let long = "Notes #one\n```\n" + String(repeating: "let a = 1\n", count: 90) + "#pragma once\n#done\n```", more = parser.idea(long + "\nthat is it #work")
        #expect(parser.idea(long).labels == ["one"] && parser.idea(long).title.hasSuffix("#pragma once\n#done\n```"))
        #expect(more.labels == ["one", "work"] && more.title.hasSuffix("```\nthat is it"), "\(more.labels)")
        #expect(parser.idea("`x` first").title == "`x` first" && parser.idea("don`t forget #milk, won`t you").labels == ["milk"])
    }

    @Test func boxes() {
        let text = "- [ ] a\n```\n- [ ] no\n```\n* [x] b\n- c\n1. [ ] d"
        #expect(NoteText.tick(0, in: text).hasPrefix("- [x] a\n") && NoteText.tick(1, in: text).contains("* [ ] b") && NoteText.tick(2, in: text).hasSuffix("1. [x] d"))
        #expect(NoteText.tick(3, in: text) == text)
        // As many as are shown, in the same order
        let shown = NoteText.blocks(text).compactMap { if case .item(let marker, _, let words) = $0, "☐☑".contains(marker) { words } else { nil } }
        #expect(shown == ["a", "b", "d"])
    }
}
