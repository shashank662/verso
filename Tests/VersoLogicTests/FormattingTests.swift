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
        (.link, "see |this| one", "see [this](|) one"), (.link, "|", "[|]()"),
    ])
    func aroundWords(_ kind: Formatting, _ before: String, _ result: String) { #expect(after(kind, before) == result, "\(after(kind, before).debugDescription)") }

    @Test(arguments: [
        (Formatting.bullets, "mi|lk", "- mi|lk"), (.bullets, "- mi|lk", "mi|lk"), (.bullets, "|", "- |"), (.bullets, "a\n|b\n\nc|\nd", "a\n|- b\n\n- c|\nd"),
        (.numbers, "|a\nb|", "|1. a\n2. b|"), (.numbers, "|- a\n- b|", "|1. a\n2. b|"), (.numbers, "|1. a\n2. b|", "|a\nb|"), (.boxes, "- mil|k", "- [ ] mil|k"), (.boxes, "- [x] mil|k", "mil|k"),
        (.bullets, "- [ ] mil|k", "- mil|k"), (.quote, "|he said", "> |he said"), (.heading, "Pla|n", "# Pla|n"), (.heading, "## Pla|n", "Pla|n"), (.bullets, "  in|ner", "  - in|ner"),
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
        Markdown.note(text).runs.map { run in
            let words = String(Markdown.note(text)[run.range].characters), intent = run.inlinePresentationIntent ?? []
            return words + (intent.contains(.stronglyEmphasized) ? " bold" : "") + (intent.contains(.emphasized) ? " italic" : "") + (intent.contains(.code) ? " code" : "") + (intent.contains(.strikethrough) ? " strike" : "") + (run[Markdown.Underlined.self] != nil ? " underline" : "")
        }
    }

    @Test func whatTheMarksMean() {
        #expect(marks("**a** *b* __c__ ~~d~~ `e`") == ["a bold", " ", "b italic", " ", "c underline", " ", "d strike", " ", "e code"], "\(marks("**a** *b* __c__ ~~d~~ `e`"))")
        #expect(marks("__**a**__") == ["a bold underline"], "\(marks("__**a**__"))"); #expect(marks("__**a**__") == ["a bold underline"] && marks("`__init__`") == ["__init__ code"] && marks("snake__case__name") == ["snake__case__name"])
        #expect(marks("__open") == ["__open"] && marks("__ a __") == ["__ a __"] && marks("____") == ["____"])
    }

    @Test func plainTextStaysAsItIs() {
        for text in ["", "Milk and eggs", "2 * 3 * 4 = 24", "snake_case_name", "a\n\n\nb", "10 - 5", "costs ~5", "Call at 5. Then go", "a [b] c", "#home", "-5 degrees", "a_b"] { #expect(Markdown.isPlain(text), "\(text)") }
        for text in ["**a**", "- a", "1. a", "> a", "# a", "`a`", "```\na\n```", "__a__", "~~a~~", "[a](https://example.com)", "x\n* a", "- [ ] a"] { #expect(!Markdown.isPlain(text), "\(text)") }
    }

    @Test func boxes() {
        let text = "- [ ] a\n```\n- [ ] no\n```\n* [x] b\n- c\n1. [ ] d"
        #expect(Markdown.tick(0, in: text).hasPrefix("- [x] a\n") && Markdown.tick(1, in: text).contains("* [ ] b") && Markdown.tick(2, in: text).hasSuffix("1. [x] d"))
        #expect(Markdown.tick(3, in: text) == text)
        // As many as are shown, in the same order
        let shown = Markdown.blocks(text).compactMap { if case .item(let marker, _, let words) = $0, "☐☑".contains(marker) { words } else { nil } }
        #expect(shown == ["a", "b", "d"])
    }
}
