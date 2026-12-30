import AppKit
import SwiftUI
import VersoCore

/// What somebody wrote, with its marks turned into what they mean. A text without any is better shown as it is: see `NoteText.isPlain`.
struct FormattedText: View {
    let text: String
    var font = Theme.body
    let copy: (String) -> Void
    /// There is more of it than is shown, so a block of code at either end may be a part.
    var isCut = false
    /// Nothing leads to an editor, so the words can be selected.
    var isSelectable = false
    /// Ticks one of the boxes, counted from the top. Without it they are only shown.
    var tick: ((Int) -> Void)?

    var body: some View {
        let blocks = NoteText.blocks(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                TextPart(block: block, complete: !isCut || i > 0 && i < blocks.count - 1, font: font, isNote: true, isSelectable: isSelectable, box: Self.isBox(block) ? blocks[..<i].count(where: Self.isBox) : nil, copy: copy, tick: tick)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func isBox(_ block: Markdown.Block) -> Bool { if case .item(let marker, _, _) = block { "☐☑".contains(marker) } else { false } }

    /// The words of one paragraph.
    static func words(_ text: String) -> AttributedString {
        var result = NoteText.words(text)
        for run in result.runs {
            if run[NoteText.Underlined.self] == true { result[run.range].underlineStyle = .single }
            if run.inlinePresentationIntent?.contains(.code) == true {
                result[run.range].font = Theme.code
                result[run.range].backgroundColor = Theme.hover
            }
        }
        // An address that was only typed can be clicked as well.
        let plain = String(result.characters)
        for (range, url) in IdeaRow.addresses(in: plain) {
            let start = result.index(result.startIndex, offsetByCharacters: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let end = result.index(start, offsetByCharacters: plain.distance(from: range.lowerBound, to: range.upperBound))
            if result[start..<end].runs.allSatisfy({ $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true }) { result[start..<end].link = url }
        }
        for run in result.runs where run.link != nil { result[run.range].underlineStyle = .single }
        return result
    }
}

/// One block of a text in Markdown, as it is written in the narrow panel.
struct TextPart: View, Equatable {
    let block: Markdown.Block
    /// The preview may end inside a code block. Only offer to copy a complete block.
    var complete = true
    var font = Font.system(size: 13)
    /// What somebody wrote themselves, and not an answer. A click into it leads to the editor, so nothing can be selected.
    var isNote = false
    var isSelectable = false
    var box: Int?
    let copy: (String) -> Void
    var tick: ((Int) -> Void)?
    nonisolated static func == (a: TextPart, b: TextPart) -> Bool { a.block == b.block && a.complete == b.complete && a.font == b.font && a.isNote == b.isNote && a.box == b.box }

    var body: some View {
        switch block {
        case .text(let text): words(text)
        case .heading(let text): words(text, isNote ? .system(size: 15, weight: .semibold) : nil).fontWeight(.semibold).padding(.top, 3)
        case .quote(let text): words(text).foregroundStyle(Theme.ink2).padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(Theme.line).frame(width: 2.5) }
        case .rule: Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 3)
        case .item(let marker, let depth, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let box, let tick {
                    Button { if RowClick.accepts() { tick(box) } } label: { sign(marker).contentShape(.rect) }.buttonStyle(.plain)
                        .accessibilityLabel(text).accessibilityValue(marker == "☑" ? "Ticked" : "Not ticked")
                } else { sign(marker) }
                words(text).foregroundStyle(isNote && marker == "☑" ? Theme.ink2 : Theme.ink)
            }
            .font(font).padding(.leading, CGFloat(depth) * 14)
        case .code(let code):
            ScrollView(.horizontal) {
                let lines = Text(code).font(.system(size: 11.5, design: .monospaced)).lineSpacing(1.5).fixedSize().padding(.leading, 10).padding(.trailing, 32).padding(.vertical, 8)
                if isNote, !isSelectable { lines } else { lines.textSelection(.enabled) }
            }
            .scrollIndicators(.never)
            .background(Theme.raised, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
            .overlay(alignment: .topTrailing) {
                if complete { IconButton(symbol: "doc.on.doc", name: "Copy this code", tint: Theme.ink3, size: 22) { copy(code) }.background(Theme.raised, in: .circle).padding(3) }
            }
        case .table(let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, cell in words(cell).fontWeight(i == 0 ? .semibold : .regular) } }
                }
            }
            .font(.system(size: 12))
        }
    }

    private func sign(_ marker: String) -> some View { Text(marker).monospacedDigit().foregroundStyle(Theme.ink3).frame(minWidth: 12, alignment: .trailing) }

    @ViewBuilder private func words(_ text: String, _ own: Font? = nil) -> some View {
        let line = Text(isNote ? FormattedText.words(text) : Markdown.inline(text)).font(own ?? font).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        if isNote, !isSelectable { line } else { line.textSelection(.enabled) }
    }
}

// MARK: Writing it

extension Formatting {
    var title: String {
        switch self {
        case .bold: "Bold"; case .italic: "Italic"; case .underline: "Underline"; case .strike: "Strikethrough"; case .code: "Code"; case .codeBlock: "Block of code"
        case .link: "Link"; case .heading: "Heading"; case .bullets: "List"; case .numbers: "Numbered list"; case .boxes: "Checklist"; case .quote: "Quote"
        }
    }
    /// With ⌘, and ⇧ where it says so. The digits are named by their keys, because ⇧ makes other signs of them.
    var key: (letter: String, code: UInt16?, hasShift: Bool) {
        switch self {
        case .bold: ("b", nil, false); case .italic: ("i", nil, false); case .underline: ("u", nil, false); case .link: ("k", nil, false); case .code: ("e", nil, false)
        case .codeBlock: ("e", nil, true); case .strike: ("x", nil, true); case .heading: ("h", nil, true); case .boxes: ("l", nil, true)
        case .numbers: ("7", 26, true); case .bullets: ("8", 28, true); case .quote: ("9", 25, true)
        }
    }
    var keys: String { (key.hasShift ? "⇧⌘" : "⌘") + key.letter.uppercased() }

    @MainActor init?(_ event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard held == .command || held == [.command, .shift] else { return nil }
        let letter = event.characters(byApplyingModifiers: .command)?.lowercased()
        guard let found = Self.allCases.first(where: { ($0.key.code.map { $0 == event.keyCode } ?? ($0.key.letter == letter)) && $0.key.hasShift == held.contains(.shift) }) else { return nil }
        self = found
    }
}

/// Everything that can be done to the words, and which keys do it.
struct FormatMenu: View {
    @Environment(\.accent) private var accent
    var body: some View {
        Menu {
            ForEach(Formatting.allCases, id: \.self) { kind in
                if kind == .link || kind == .heading { Divider() }
                Button("\(kind.title)   \(kind.keys)") { Keyboard.format(kind) }
            }
        } label: { Text("Aa").font(Theme.smallStrong).foregroundStyle(accent.color).padding(.horizontal, 5).frame(height: 20).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Format").help("Format what is selected")
    }
}
