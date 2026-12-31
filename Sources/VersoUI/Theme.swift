import AppKit
import VersoCore
import SwiftUI

/// Colours, type and spacing. The colours come from the theme in use, and the accent may come from the icon.
@MainActor
enum Theme {
    /// The one that goes with how the Mac looks right now.
    static func pick(_ light: Color, _ dark: Color) -> Color { Look.shared.isDark ? dark : light }
    nonisolated static func plain(_ color: NSColor) -> Color {
        guard let c = color.usingColorSpace(.sRGB) else { return Color(nsColor: color) }
        return Color(.sRGB, red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, opacity: c.alphaComponent)
    }
    nonisolated static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: alpha)
    }

    static var ground: Color { Look.shared.shades.ground }
    static var raised: Color { Look.shared.shades.raised }
    static var hover: Color { Look.shared.shades.hover }
    static var ink: Color { Look.shared.shades.ink }
    static var ink2: Color { Look.shared.shades.ink2 }
    static var ink3: Color { Look.shared.shades.ink3 }
    static var line: Color { Look.shared.shades.line }

    static var late: Color { Look.shared.shades.late }
    static var good: Color { Look.shared.shades.good }
    static var warn: Color { Look.shared.shades.warn }

    /// Verso's own colours, used until another theme or icon is chosen.
    nonisolated static let accentLight = hex(0x5440CC), accentDark = hex(0xFFC44D)

    // Type. Everything readable is 13 or 14 points; 11.5 is the floor for supporting detail.
    static let body = Font.system(size: 13.5)
    static let strong = Font.system(size: 13.5, weight: .semibold)
    static let small = Font.system(size: 11.5)
    static let smallStrong = Font.system(size: 11.5, weight: .medium)
    static let title = Font.system(size: 17, weight: .semibold, design: .rounded)
    static let code = Font.system(size: 11.5, weight: .medium, design: .monospaced)

    static let gutter: CGFloat = 18
    static let corner: CGFloat = 10

    nonisolated static func rgb(_ color: NSColor) -> UInt32 {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }

    /// White on deep colours. On mid-tones even the usual dark ink may need a little more black.
    nonisolated static func ink(on color: NSColor) -> NSColor {
        let fill = rgb(color)
        if Contrast.ratio(fill, 0xFFFFFF) >= 4.5 { return .white }
        return hex(Contrast.legible(0x1B1922, on: [fill]))
    }

    /// Each label keeps its colour everywhere, worked out from its name.
    static func color(of label: String) -> Color {
        let sum = label.unicodeScalars.reduce(UInt32(5381)) { ($0 << 5) &+ $0 &+ $1.value }
        let hues = Look.shared.shades.hues
        return hues[Int(sum % UInt32(hues.count))]
    }
}

/// The accent and the colour of text placed on it.
struct Accent: Equatable, Sendable {
    let light: NSColor, dark: NSColor
    private let colors: (light: Color, dark: Color), inks: (light: Color, dark: Color)

    init(light: NSColor = Theme.accentLight, dark: NSColor = Theme.accentDark) {
        (self.light, self.dark) = (light, dark)
        colors = (Theme.plain(light), Theme.plain(dark))
        inks = (Theme.plain(Theme.ink(on: light)), Theme.plain(Theme.ink(on: dark)))
    }

    static func == (a: Accent, b: Accent) -> Bool { a.light == b.light && a.dark == b.dark }

    @MainActor var color: Color { Theme.pick(colors.light, colors.dark) }
    @MainActor var ink: Color { Theme.pick(inks.light, inks.dark) }
    /// A count can be quieter than the title only when it still reads clearly.
    @MainActor var countOpacity: Double {
        let background = Look.shared.isDark ? dark : light
        let fill = Theme.rgb(background), text = Theme.rgb(Theme.ink(on: background))
        return Contrast.ratio(fill, Contrast.mix(fill, text, 0.75)) >= 4.5 ? 0.75 : 1
    }

    /// The other accent was chosen for a different background. Check it against the actual toast, even for a picture.
    @MainActor var opposite: Color {
        let look = Look.shared, color = Theme.rgb(look.isDark ? light : dark)
        return Theme.plain(Theme.hex(Contrast.legible(color, on: [look.side.ink])))
    }
}

/// Written out instead of `@Entry`. The plug-in for SwiftUI's own macros only comes with Xcode, and Verso can also be built
/// with nothing but the Command Line Tools.
extension EnvironmentValues {
    private enum AccentKey: EnvironmentKey { static let defaultValue = Accent() }

    var accent: Accent {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

// MARK: Buttons

/// After a row moves, the same spot may already belong to somebody else. Some pointing
/// devices send separate single clicks, so remember the spot even when the count resets.
@MainActor struct RowClick {
    private static var clicks = RowClick()
    private var seen: TimeInterval?
    private var last: (window: Int, point: CGPoint, time: TimeInterval)?

    static func accepts() -> Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return true }
        return clicks.accepts(window: event.windowNumber, point: event.locationInWindow, time: event.timestamp,
                              count: event.clickCount, interval: NSEvent.doubleClickInterval)
    }

    /// A busy Mac hands over clicks late, so only the times at which they were made count.
    mutating func accepts(window: Int, point: CGPoint, time: TimeInterval, count: Int, interval: TimeInterval) -> Bool {
        // Accessibility presses have no event. AppKit may still be holding the last mouse-up.
        guard time != seen else { return true }
        seen = time
        if let last, last.window == window, time - last.time < interval,
           count > 1 || hypot(point.x - last.point.x, point.y - last.point.y) <= 3 { return false }
        last = (window, point, time)
        return true
    }
}

/// A small round button with a symbol. Always has a spoken name and a tooltip.
struct IconButton: View {
    let symbol: String
    let name: String
    var tint = Theme.ink2
    /// For what can't be taken back.
    var hoverTint: Color?
    var size: CGFloat = 26
    var hitPadding: CGFloat = 0
    /// What the pointer is told, where the name alone doesn't explain it.
    var help: String?
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.48, weight: .medium))
                .foregroundStyle(!isEnabled ? Theme.ink3 : isHovering ? hoverTint ?? tint : tint)
                .frame(width: size, height: size)
                .background(isHovering && isEnabled ? Theme.hover : .clear, in: .circle)
                .padding(hitPadding)
                .contentShape(.rect(cornerRadius: hitPadding == 0 ? size / 2 : 0))
        }
        .buttonStyle(.plain)
        .padding(-hitPadding)
        .onHover { isHovering = $0 }
        .help(help ?? name)
        .accessibilityLabel(name)
    }
}

/// The way back to the page before. Always in front of the title, so nobody has to look for it.
struct BackButton: View {
    var name = "Back", key = KeyboardShortcut("[", modifiers: .command)
    let action: () -> Void

    var body: some View {
        // The arrow stands where everything else on the page begins, not the circle around it.
        IconButton(symbol: "chevron.left", name: name, action: action).keyboardShortcut(key).padding(.leading, -9)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var side: CGFloat = 14
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.strong)
            .foregroundStyle(isEnabled ? accent.ink : Theme.ink3)
            .padding(.horizontal, side).frame(height: 30)
            .background(isEnabled ? AnyShapeStyle(accent.color.opacity(configuration.isPressed ? 0.8 : 1)) : AnyShapeStyle(Theme.hover), in: .capsule)
            .contentShape(.capsule)
    }
}

/// A text field with its prompt in the theme's own pale ink. SwiftUI does not pass a colour on to the field, which then draws
/// the prompt like text that is already there.
struct Field: View {
    let prompt: String
    @Binding var text: String
    let axis: Axis

    let shorter: [String]

    init(_ prompt: String, shorter: [String] = [], text: Binding<String>, axis: Axis = .horizontal) {
        (self.prompt, self.shorter, _text, self.axis) = (prompt, shorter, text, axis)
    }

    /// Keep examples whole. VoiceOver always gets the full prompt.
    var hint: some View {
        ViewThatFits(in: .horizontal) {
            Text(prompt)
            ForEach(shorter, id: \.self) { Text($0) }
        }
        .lineLimit(1).foregroundStyle(Theme.ink3).allowsHitTesting(false).accessibilityHidden(true)
    }

    var body: some View {
        TextField("", text: $text, axis: axis)
            .accessibilityLabel(prompt)
            .overlay(alignment: .topLeading) {
                if text.isEmpty { hint }
            }
    }
}

struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var tint = Theme.ink
    var side: CGFloat = 12
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isEnabled ? tint : Theme.ink3)
            .padding(.horizontal, side).frame(height: 28)
            // Filled like the chips. On clear glass an outline alone can hardly be seen.
            .background(isEnabled && (configuration.isPressed || isHovering) ? Theme.hover : Theme.raised, in: .capsule)
            .overlay(Capsule(style: .circular).strokeBorder(Theme.line))
            .contentShape(.capsule)
            .onHover { isHovering = $0 }
    }
}

/// macOS greys out its own switches in windows of an app that is not in front, which Verso never is. These keep their colour.
struct SwitchStyle: ToggleStyle {
    @Environment(\.accent) private var accent
    @Environment(\.labelsVisibility) private var labels
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(Feel.quick) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 8) {
                if labels != .hidden { configuration.label }
                Capsule().fill(configuration.isOn ? accent.color : Theme.ink3.opacity(0.45)).frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(configuration.isOn ? accent.ink : .white).padding(2.5) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// An outline in whole pixels. Where there is only one to a point, half of one leaves dark notches in it.
struct Outline<S: InsettableShape>: View {
    let shape: S, color: Color, width: CGFloat
    @Environment(\.displayScale) private var scale

    var body: some View { shape.strokeBorder(color, lineWidth: whole(width, at: scale)) }
}

/// The nearest number of whole pixels, in points. Halfway between two it is the thinner line.
nonisolated func whole(_ width: CGFloat, at scale: CGFloat) -> CGFloat { max(1, (width * scale - 0.5).rounded(.up)) / scale }

struct CheckStyle: ToggleStyle {
    @Environment(\.accent) private var accent
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(configuration.isOn ? accent.color : .clear)
                    .overlay(Outline(shape: RoundedRectangle(cornerRadius: 4), color: configuration.isOn ? .clear : Theme.ink3, width: 1.5))
                    .overlay { if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(accent.ink) } }
                    .frame(width: 15, height: 15).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                configuration.label
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Switches between two pages. Looks different from a filter, because it does something different.
struct PageSwitch: View {
    let pages: [(title: String, count: Int, isNews: Bool)]
    let selected: Int
    var side: CGFloat = 12
    /// What to press for each of them, while ⌘ is held.
    var key: (Int) -> String? = { _ in nil }
    let choose: (Int) -> Void
    @Environment(\.accent) private var accent
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(pages.enumerated()), id: \.offset) { i, page in
                Button { choose(i) } label: {
                    HStack(spacing: 5) {
                        Text(page.title).foregroundStyle(i == selected ? Theme.ink : Theme.ink2)
                        if page.count > 0 { Text(page.count, format: .number).monospacedDigit().foregroundStyle(page.isNews ? accent.color : Theme.ink3) }
                    }
                    .font(.system(size: 12.5, weight: i == selected ? .semibold : .medium)).lineLimit(1).fixedSize()
                    .padding(.horizontal, side).frame(height: 26)
                    .background(i == selected ? Theme.raised : .clear, in: .capsule)
                    .overlay(Capsule(style: .circular).strokeBorder(i == selected ? Theme.line : .clear))
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityAddTraits(i == selected ? .isSelected : []).keyHint(key(i))
            }
        }
        .padding(2).background(Theme.hover, in: .capsule)
    }
}

/// The tick. Fills in first, so it is clear what happened, and then the item leaves.
struct TickButton: View {
    let name: String
    var isDone = false
    let action: () -> Void
    @State private var isHovering = false
    @State private var isTicked = false
    @Environment(\.accent) private var accent

    var body: some View {
        Button {
            guard !isTicked, RowClick.accepts() else { return }
            withAnimation(Feel.bouncy) { isTicked = true }
            Task {
                try? await Task.sleep(for: .milliseconds(260))
                action()
                isTicked = false
            }
        } label: {
            let filled = isTicked || isDone
            ZStack {
                Circle().fill(filled ? accent.color : Theme.raised)
                Circle().strokeBorder(filled ? .clear : isHovering ? accent.color : Theme.ink3, lineWidth: 1.5)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(filled ? accent.ink : accent.color)
                    .opacity(filled || isHovering ? 1 : 0)
            }
            .frame(width: 18, height: 18)
            .scaleEffect(isTicked ? 1.15 : 1)
            .padding(4)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isDone ? .isSelected : [])
    }
}

// MARK: Chips

/// One way to narrow a list, with how much it would leave.
/// The keys for something, shown while ⌘ is held.
struct KeyHint: View {
    let text: String
    @Environment(\.accent) private var accent
    var body: some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundStyle(accent.ink).fixedSize()
            .padding(.horizontal, 4).frame(height: 13).background(accent.color, in: .rect(cornerRadius: 4))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    /// On the lower corner, so that nothing moves and the numbers of the pages stay clear.
    func keyHint(_ text: String?) -> some View { overlay(alignment: .bottomTrailing) { if let text { KeyHint(text: text).offset(x: 2, y: 7) } } }
}

struct FilterChip: View {
    static let size: CGFloat = 12, gap: CGFloat = 5, side: CGFloat = 10, height: CGFloat = 25
    let title: String
    var count: Int?
    var tint: Color?
    var symbol: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title: title, count: count, tint: tint, symbol: symbol, isOn: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    struct Label: View {
        let title: String
        var count: Int?
        var tint: Color?
        var symbol: String?
        var isOn = false
        @State private var isHovering = false
        @Environment(\.accent) private var accent

        var body: some View {
            HStack(spacing: FilterChip.gap) {
                if let symbol { Image(systemName: symbol) }
                Text(title).foregroundStyle(isOn ? accent.ink : tint ?? Theme.ink)
                if let count { Text(count, format: .number).foregroundStyle(isOn ? accent.ink.opacity(accent.countOpacity) : Theme.ink3).monospacedDigit() }
            }
            .font(.system(size: FilterChip.size, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, FilterChip.side).frame(height: FilterChip.height)
            .background(isOn ? accent.color : isHovering ? Theme.hover : Theme.raised, in: .capsule)
            .overlay(Capsule(style: .circular).strokeBorder(isOn ? .clear : Theme.line))
            .contentShape(.capsule)
            .onHover { isHovering = $0 }
        }
    }
}

struct LabelChip: View {
    let label: String
    /// "@" for a person.
    var sign = "#"
    var removable = false
    var body: some View {
        HStack(spacing: 4) {
            Text(sign + label)
            if removable { Image(systemName: "xmark").imageScale(.small) }
        }
        .font(Theme.smallStrong)
        .foregroundStyle(Theme.color(of: label))
        .lineLimit(1)
        .padding(.horizontal, 6).frame(height: 18)
        .background(Theme.color(of: label).opacity(Contrast.labelTint), in: .rect(cornerRadius: 5))
    }
}

/// The first chip clears the filter. Keep that and every selection, then fit as many of
/// the others as possible without changing their order. A long selection can scroll as one line.
struct FilterFit {
    static let gap: CGFloat = 6
    let visible, hidden: [Int]
    let scrolls: Bool

    init(widths: [CGFloat], chosen: Set<Int>, room: CGFloat, menu: CGFloat) {
        let indices = widths.indices
        let all = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * Self.gap
        if all <= room {
            visible = Array(indices)
            hidden = []
            scrolls = false
            return
        }
        var keep = Set(indices.filter { $0 == 0 || chosen.contains($0) })
        let rest = indices.filter { !keep.contains($0) }.sorted { widths[$0] < widths[$1] }
        // Count a gap after every chip except the last one when there is no menu.
        var left = room + Self.gap
        if !rest.isEmpty { left -= menu + Self.gap }
        for i in keep { left -= widths[i] + Self.gap }
        scrolls = left < 0
        for i in rest {
            guard widths[i] + Self.gap <= left else { break }
            left -= widths[i] + Self.gap
            keep.insert(i)
        }
        visible = indices.filter(keep.contains)
        hidden = indices.filter { !keep.contains($0) }
    }
}

struct FilterLine: View {
    struct Choice: Identifiable {
        let title: String, count: Int
        var tint: Color?
        var person: String?
        let selected: Bool
        let action: () -> Void
        var id: String { person.map { "@" + $0 } ?? title }
        @MainActor var width: CGFloat {
            ceil(TabFit.width(title, FilterChip.size, .medium)) + ceil(TabFit.width(count.formatted(), FilterChip.size, .medium))
                + 2 * FilterChip.side + FilterChip.gap
        }
    }

    let choices: [Choice]

    static func labels(_ labels: [(label: String, count: Int)], selected: Binding<Set<String>>) -> [Choice] {
        let missing = selected.wrappedValue.subtracting(labels.map(\.label)).sorted()
        return (labels + missing.map { (label: $0, count: 0) }).map { entry in
            Choice(title: "#" + entry.label, count: entry.count, tint: Theme.color(of: entry.label), selected: selected.wrappedValue.contains(entry.label)) {
                if selected.wrappedValue.remove(entry.label) == nil { selected.wrappedValue.insert(entry.label) }
            }
        }
    }

    var body: some View {
        GeometryReader { area in
            let menu = ceil(TabFit.width("\(choices.count) more", FilterChip.size, .medium)) + 18
            let fit = FilterFit(widths: choices.map { $0.width }, chosen: Set(choices.indices.filter { choices[$0].selected }), room: area.size.width, menu: menu)
            HStack(spacing: FilterFit.gap) {
                if fit.scrolls {
                    ScrollView(.horizontal) { chips(fit) }.scrollIndicators(.never)
                } else { chips(fit) }
                if !fit.hidden.isEmpty {
                    Menu {
                        ForEach(fit.hidden.map { choices[$0] }) { choice in
                            Button("\(choice.id) (\(choice.count))", action: choice.action)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(fit.hidden.count) more")
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        }
                        .frame(width: menu, height: FilterChip.height).contentShape(.rect)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .font(.system(size: FilterChip.size, weight: .medium)).foregroundStyle(Theme.ink2).fixedSize()
                }
            }
        }
        .frame(height: FilterChip.height).padding(.horizontal, Theme.gutter)
    }

    private func chips(_ fit: FilterFit) -> some View {
        HStack(spacing: FilterFit.gap) {
            ForEach(fit.visible.map { choices[$0] }) { choice in
                FilterChip(title: choice.title, count: choice.count, tint: choice.tint, isOn: choice.selected, action: choice.action)
                    .frame(width: choice.width)
                    .help(choice.person ?? choice.title)
                    .accessibilityLabel("\(choice.person ?? choice.title), \(choice.count)")
            }
        }
    }
}

/// The same one-line filter on every page, with people only on the board.
struct FilterBar<Group: Grouping>: View {
    @Binding var filter: Filter<Group>
    let groups: [(group: Group, count: Int)]
    let labels: [(label: String, count: Int)]
    var people: [(person: String, count: Int)] = []
    let total: Int

    var body: some View {
        if !groups.isEmpty || !labels.isEmpty || !people.isEmpty || filter.isActive {
            FilterLine(choices: choices).padding(.bottom, 10)
        }
    }

    private var choices: [FilterLine.Choice] {
        var choices = [FilterLine.Choice(title: "All", count: total, selected: !filter.isActive) { filter = Filter() }]
        for entry in groups {
            let group = entry.group
            choices.append(.init(title: group.title, count: entry.count, tint: group.isUrgent ? Theme.late : nil, selected: filter.group == group) {
                filter.group = filter.group == group ? nil : group
            })
        }
        choices += FilterLine.labels(labels, selected: $filter.labels)
        let names = people.map(\.person)
        for entry in people {
            let name = entry.person
            choices.append(.init(title: "@" + People.short(name, among: names), count: entry.count, tint: Theme.color(of: name), person: name, selected: filter.person == name) {
                filter.person = filter.person == name ? nil : name
            })
        }
        return choices
    }
}

/// Lays children out in rows, like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, arrange(subviews, width: bounds.width).spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (spots: [CGRect], width: CGFloat, height: CGFloat) {
        var spots: [CGRect] = [], rowStart = 0, x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        /// Chips are taller than plain text. Centring each row keeps them on one line.
        func finishRow() { for i in rowStart..<spots.count { spots[i].origin.y = y + (rowHeight - spots[i].height) / 2 } }
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                finishRow()
                (rowStart, x, y, rowHeight) = (spots.count, 0, y + rowHeight + spacing, 0)
            }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        finishRow()
        return (spots, widest, y + rowHeight)
    }
}

// MARK: Labels

/// Adds and removes labels. Typing a new word creates it.
struct LabelEditor: View {
    let labels: [String]
    let known: [String]
    let save: ([String]) -> Bool
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let added = Store.cleanLabels(text.split(separator: " ").map(String.init))
            Field("Add a label", text: $text)
                .textFieldStyle(.plain).font(Theme.body).focused($isFocused)
                .padding(.horizontal, 10).frame(height: 30)
                .background(Theme.hover, in: .rect(cornerRadius: 7))
                .onSubmit {
                    if !added.isEmpty, save(Store.cleanLabels(labels + added)) { text = "" }
                }
            let query = text.lowercased().replacing("#", with: "")
            let choices = Store.cleanLabels(labels + known).filter { query.isEmpty || $0.contains(query) }.prefix(16)
            if choices.isEmpty {
                Text(added.isEmpty ? "No labels yet. Type one and press Return." : "Press Return to create " + added.map { "#" + $0 }.joined(separator: " ")).font(Theme.small).foregroundStyle(Theme.ink2)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(Array(choices), id: \.self) { label in
                        FilterChip(title: "#" + label, tint: Theme.color(of: label), isOn: labels.contains(label)) {
                            _ = save(labels.contains(label) ? labels.filter { $0 != label } : labels + [label])
                        }
                    }
                }
            }
        }
        .padding(14).frame(width: 260)
        .takesFocus($isFocused)
    }
}

/// The tag button that opens the editor.
struct LabelButton: View {
    let labels: [String]
    let known: [String]
    let save: ([String]) -> Bool
    @State private var isOpen = false
    var body: some View {
        IconButton(symbol: "number", name: "Labels") { isOpen = true }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { LabelEditor(labels: labels, known: known, save: save) }
    }
}

// MARK: Text

extension String {
    /// Line limits do not stop SwiftUI from measuring the whole string. Older notes and transcripts
    /// can be much longer than the part that fits in a row.
    var rowPreview: String { cut(to: 1_500) }

    /// For where there is only room for the words.
    var withoutMarks: String { NoteText.isPlain(self) ? self : NoteText.plain(self) }

    func cut(to limit: Int) -> String {
        let head = unicodeScalars.prefix(limit)
        return head.endIndex == endIndex ? self : String(head) + "…"
    }
}

/// A field that grows with its text. Return sends, Option-Return starts a new line.
struct Composer<Trailing: View>: View {
    let prompt: String
    var shorter: [String] = []
    @Binding var text: String
    /// Changes whenever the field should take the keyboard.
    var focusRequest = 0
    var formats = false
    let submit: () -> Void
    @ViewBuilder var trailing: Trailing
    @FocusState private var isFocused: Bool
    @State private var asked = 0
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Field(prompt, shorter: shorter, text: $text, axis: .vertical)
                .keepsText(text, when: isFocused, asked: asked)
                .textFieldStyle(.plain).font(.system(size: 14.5)).lineLimit(1...7)
                .focused($isFocused)
                .onSubmit(submit)
                .takesParagraphs(formats: formats, withCommand: false)
                .padding(.vertical, 6)
                .accessibilityLabel(prompt)
            trailing.padding(.bottom, 2)
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 5)
        .background(Theme.raised, in: .rect(cornerRadius: 12))
        .overlay(Outline(shape: RoundedRectangle(cornerRadius: 12), color: isFocused ? accent.color : Theme.line, width: isFocused ? 1.5 : 1))
        .takesFocus($isFocused)
        .onChange(of: focusRequest) {
            // Let go first: after the window was closed, the field may believe it still has the keyboard when it doesn't.
            isFocused = false
            Task { isFocused = true; asked += 1 }
        }
    }
}

/// What is shown when a list has nothing in it.
struct EmptyNote: View {
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(Theme.title).foregroundStyle(Theme.ink)
            Text(text).font(Theme.body).foregroundStyle(Theme.ink2).multilineTextAlignment(.center).lineSpacing(2)
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56).padding(.horizontal, Theme.gutter)
    }
}

/// A group heading that folds its rows away.
struct SectionHeader: View {
    let title: String
    let count: Int?
    var tint = Theme.ink2
    @Binding var isFolded: Bool
    var body: some View {
        Button { withAnimation(Feel.quick) { isFolded.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(isFolded ? -90 : 0)).foregroundStyle(Theme.ink3)
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint)
                if let count { Text(count, format: .number).font(Theme.small).foregroundStyle(Theme.ink3).monospacedDigit() }
                Spacer()
            }
            .padding(.horizontal, Theme.gutter).frame(height: 30)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityHint(isFolded ? "Unfolds the list" : "Folds the list")
    }
}

/// A coloured strip for things the user should know about.
struct Banner: View {
    let text: String
    var tint = Theme.warn
    var button: String?
    var action: () -> Void = {}
    var close: (() -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button { Button(button, action: action).buttonStyle(QuietButtonStyle()) }
            if let close { IconButton(symbol: "xmark", name: "Dismiss", size: 22, action: close) }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 8)
        .background(tint.opacity(Contrast.labelTint), in: .rect(cornerRadius: Theme.corner))
        .padding(.horizontal, Theme.gutter).padding(.bottom, 10)
    }
}

extension View {
    /// Moves the keyboard into a field that has just appeared. Asking once, while the field is still being put on screen,
    /// is sometimes ignored, and then typing would end up in whichever field had the keyboard before.
    ///
    /// `settled` is called once the field really has it. Until then focus may flicker, and a field that saves when it loses
    /// focus must not take that for an answer.
    func takesFocus(_ focus: FocusState<Bool>.Binding, settled: @escaping () -> Void = {}) -> some View {
        task {
            for _ in 0..<8 {
                focus.wrappedValue = true
                try? await Task.sleep(for: .milliseconds(40))
                if Task.isCancelled { return }
                if focus.wrappedValue { break }
            }
            settled()
        }
    }

    /// macOS selects everything in a field that is given the keyboard, so the next key would wipe out what was there.
    /// This puts the cursor behind the last character instead. A click into the middle of the text is left alone.
    ///
    /// `asked` counts how often the field was given the keyboard anew. When it lets go and takes it again in one moment, SwiftUI
    /// sees no change, and macOS selects everything all the same.
    func keepsText(_ text: String, when isFocused: Bool, asked: Int = 0) -> some View {
        task(id: isFocused ? asked : -1) {
            guard isFocused, !text.isEmpty else { return }
            // macOS does it once. Whatever is selected after that was selected by hand.
            for wait in [0, 25, 60] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled || Keyboard.unselect(text) { break }
            }
        }
    }

}

extension View {
    /// For more than a line or two: ⇧Return and ⌘Return start a new line here, as ⌥Return does everywhere. Return alone saves.
    ///
    /// `formats` is for words that are shown with their marks turned into what they mean. Where ⌘Return already does something,
    /// `withCommand` leaves it alone.
    func takesParagraphs(_ isOn: Bool = true, formats: Bool = false, withCommand: Bool = true) -> some View { modifier(Paragraphs(isOn: isOn, formats: formats, withCommand: withCommand)) }
}

/// What the window has to know about the field that has the keyboard.
@MainActor protocol ParagraphField: AnyObject { var formats: Bool { get }; var withCommand: Bool { get } }

/// Tells its window while its field has the keyboard.
private struct Paragraphs: ViewModifier {
    let isOn: Bool, formats: Bool, withCommand: Bool
    @FocusState private var isFocused: Bool
    func body(content: Content) -> some View { content.focused($isFocused).background { if isOn { Mark(isFocused: isFocused, formats: formats, withCommand: withCommand) } } }

    private struct Mark: NSViewRepresentable {
        let isFocused: Bool, formats: Bool, withCommand: Bool
        final class Place: NSView, ParagraphField {
            var formats = false, withCommand = true
            var isFocused = false { didSet { tell() } }
            override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); tell() }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            private func tell() {
                guard let panel = window as? FloatingPanel else { return }
                if isFocused { panel.paragraphs = self } else if panel.paragraphs === self { panel.paragraphs = nil }
            }
        }
        func makeNSView(context: Context) -> Place { Place() }
        func updateNSView(_ place: Place, context: Context) { (place.formats, place.withCommand) = (formats, withCommand); if place.isFocused != isFocused { place.isFocused = isFocused } }
        static func dismantleNSView(_ place: Place, coordinator: ()) { place.isFocused = false }
    }
}

/// Without a pointer, one permanent menu takes the place of the floating strip of buttons.
@MainActor struct RowAccess: DynamicProperty {
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    var usesMenu: Bool {
        RowButtonsForTests.usesMenus ?? (hasVoiceOver || hasSwitchControl || NSApp.isFullKeyboardAccessEnabled)
    }
}

struct MoreButton<Actions: View>: View {
    let name: String
    @ViewBuilder var actions: () -> Actions
    static var size: CGFloat { 26 }

    var body: some View {
        Menu(content: actions) { Image(systemName: "ellipsis").frame(width: Self.size, height: Self.size).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Theme.ink2).fixedSize()
            .accessibilityLabel(name).help(name)
    }
}

private struct RowMenu<Actions: View>: ViewModifier {
    let name: String
    let available: Bool
    @ViewBuilder var actions: () -> Actions
    var access = RowAccess()

    func body(content: Content) -> some View {
        let show = available && access.usesMenu
        content.contextMenu(menuItems: actions)
            .padding(.trailing, show ? MoreButton<Actions>.size : 0)
            .overlay(alignment: .trailing) {
                if show { MoreButton(name: name, actions: actions) }
            }
    }
}

extension View {
    func rowMenu(_ name: String, available: Bool = true, @ViewBuilder actions: @escaping () -> some View) -> some View {
        modifier(RowMenu(name: name, available: available, actions: actions))
    }
}

/// Buttons that show while the pointer is over a row, without the row changing its size.
///
/// They are not even made before that. A list would otherwise spend most of its time on buttons that nobody sees. Once made they
/// stay, because a menu or an editor that was opened from one of them belongs to it.
struct RowButtons<Content: View>: View {
    let isShown: Bool, available: Bool
    @ViewBuilder var content: Content
    @State private var wasShown = false
    var access = RowAccess()

    init(when isShown: Bool, available: Bool = true, @ViewBuilder content: () -> Content) {
        (self.isShown, self.available, self.content) = (isShown, available, content())
    }

    var body: some View {
        let visible = isShown || RowButtonsForTests.areAlwaysMade
        if available && !access.usesMenu && (visible || wasShown) {
            HStack(spacing: 0) { content }
                .background(Theme.raised, in: .capsule).overlay(Capsule(style: .circular).strokeBorder(Theme.line))
                .opacity(visible ? 1 : 0).allowsHitTesting(visible)
                .onAppear { wasShown = true }
        }
    }
}

/// The harness can hold the pointer over every row or use the keyboard menus.
@MainActor enum RowButtonsForTests {
    static var areAlwaysMade = false
    static var usesMenus: Bool?
}

/// Apple's own springs, for what moves inside a window. Nothing moves with Reduce Motion on.
@MainActor
enum Feel {
    private static func unlessReduced(_ animation: Animation) -> Animation? { Motion.isReduced ? nil : animation }
    /// Something small that answers a click.
    static var quick: Animation? { unlessReduced(.snappy(duration: 0.26)) }
    /// Something larger that slides, and lists that close a gap.
    static var smooth: Animation? { unlessReduced(.smooth(duration: 0.32)) }
    /// Something that is allowed to be proud of itself.
    static var bouncy: Animation? { unlessReduced(.bouncy(duration: 0.34, extraBounce: 0.12)) }
}

/// The few things about typing that SwiftUI leaves to AppKit.
@MainActor
enum Keyboard {
    /// Clears the selection in the field that holds exactly this text, if all of it is selected. Returns whether it was.
    static func unselect(_ text: String) -> Bool {
        for window in NSApp.windows where ((window as? FloatingPanel)?.isOpen ?? window.isVisible) {
            guard let field = window.firstResponder as? NSTextView, field.string == text else { continue }
            let length = (text as NSString).length
            guard length > 0, field.selectedRange() == NSRange(location: 0, length: length) else { continue }
            field.setSelectedRange(NSRange(location: length, length: 0))
            return true
        }
        return false
    }

    /// While a window opens, macOS gives the keyboard to its first field, whatever that is. This sets it right a few times until it
    /// stays, which `step` says by returning true. The first click or keystroke ends our say in where the keyboard goes.
    static func settle(_ step: () -> Bool) async {
        var hasChosen = false
        let input = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
            MainActor.assumeIsolated { hasChosen = true }
            return event
        }
        defer { if let input { NSEvent.removeMonitor(input) } }
        for _ in 0..<8 {
            guard !Task.isCancelled, !hasChosen, !step() else { return }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// From the menu, for whichever field is being typed in.
    static func format(_ kind: Formatting) { NSApp.windows.lazy.compactMap { $0 as? FloatingPanel }.first { $0.isOpen && $0.paragraphs?.formats == true }?.format(kind) }

    /// The clipboard window has the cursor for a moment and gives it back. What somebody was typing stays open meanwhile.
    static var isLent = false

    /// Takes the keyboard away from every field, so that nothing is typed into by accident.
    static func rest() { for window in NSApp.windows where ((window as? FloatingPanel)?.isOpen ?? window.isVisible) && (window.firstResponder is NSTextView || window.firstResponder is NSDatePicker) { window.makeFirstResponder(nil) } }
}
