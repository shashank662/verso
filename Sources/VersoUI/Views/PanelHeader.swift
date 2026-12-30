import AppKit
import SwiftUI

/// How the tabs share the width there is. They always stay on one line: first the gaps give way, then the letters.
///
/// All of it changes gradually with the width, so nothing jumps while the window grows or shrinks.
struct TabFit: Equatable {
    /// What is said on one tab. The number is left out when there is nothing to count.
    struct Label: Equatable { var name: String; var number: String?; var priority = 0 }

    static let letters: ClosedRange<CGFloat> = 11...13.5, gaps: ClosedRange<CGFloat> = 1.5...9
    /// Between a name and its number.
    static let space: CGFloat = 4
    private(set) var letters: CGFloat, gap: CGFloat
    /// From the left edge of the window.
    private(set) var tabs: [Span] = []
    struct Span: Equatable { var start: CGFloat, width: CGFloat, hasNumber: Bool; var middle: CGFloat { start + width / 2 } }

    var digits: CGFloat { letters * 11 / 13.5 }

    @MainActor
    init(_ labels: [Label], from start: CGFloat, room: CGFloat) {
        func numbers(_ letters: CGFloat) -> [CGFloat] {
            labels.map { $0.number.map { Self.space + Self.width($0, letters * 11 / 13.5, .medium) } ?? 0 }
        }
        func names(_ letters: CGFloat) -> [CGFloat] {
            zip(labels, numbers(letters)).map { Self.width($0.name, letters, .semibold) + $1 }
        }
        let sides = CGFloat(max(labels.count, 1) * 2)
        (letters, gap) = (Self.letters.upperBound, Self.gaps.upperBound)
        var widths = names(letters)
        let all = widths.reduce(0, +)
        gap = min(max((room - all) / sides, 4.5), gap)
        if all + sides * gap > room {
            // Small letters are set a little wider, so one calculation is not quite enough.
            for _ in 0..<5 {
                letters = min(max(letters * (room - sides * gap) / max(widths.reduce(0, +), 1), Self.letters.lowerBound), Self.letters.upperBound)
                widths = names(letters)
            }
        }
        // Give up space gradually so the row still slides under the pointer during a resize.
        // A number is drawn only once there is room for all of it. VoiceOver always has it.
        var excess = widths.reduce(0, +) + sides * gap - room
        var shown = labels.map { $0.number != nil }
        if letters == Self.letters.lowerBound, excess > 0.001 {
            let counts = numbers(letters)
            for i in labels.indices.sorted(by: { (labels[$0].priority, labels[$0].name) < (labels[$1].priority, labels[$1].name) }) where excess > 0 && shown[i] {
                let taken = min(excess, counts[i])
                widths[i] -= taken
                excess -= taken
                shown[i] = false
            }
        }
        // Eight names at 11 points take 304 of the smallest panel’s 336 points.
        if excess > 0 { gap = max(Self.gaps.lowerBound, gap - excess / sides) }
        var x = start
        for (i, width) in widths.enumerated() { tabs.append(Span(start: x, width: width + 2 * gap, hasNumber: shown[i])); x += width + 2 * gap }
    }

    var end: CGFloat { tabs.last.map { $0.start + $0.width } ?? 0 }

    /// Where a tab that somebody drags belongs: past every other one whose middle it has crossed. `names` are the tabs in the
    /// order they have now, and `middle` is where the dragged one is.
    func order<Name: Equatable>(_ names: [Name], moving name: Name, to middle: CGFloat) -> [Name] {
        guard let from = names.firstIndex(of: name), names.count == tabs.count else { return names }
        let half = tabs[from].width / 2
        var order = names, x = tabs.first?.start ?? 0
        order.remove(at: from)
        for (i, other) in order.enumerated() {
            let width = tabs[names.firstIndex(of: other) ?? 0].width
            // Compared with the edge that leads, so a wide one and a narrow one change places without flickering.
            if middle - half < x + width / 2 { order.insert(name, at: i); return order }
            x += width
        }
        return order + [name]
    }

    /// The same as a number of tabs, with parts of one in between. 0 is the middle of the first.
    static func place(of x: CGFloat, in middles: [CGFloat]) -> Double {
        guard let next = middles.firstIndex(where: { $0 >= x }) else { return Double(max(middles.count - 1, 0)) }
        guard next > 0 else { return 0 }
        return Double(next - 1) + Double((x - middles[next - 1]) / max(middles[next] - middles[next - 1], 0.001))
    }

    private struct Measure: Hashable { var text: String, size: Int, isBold: Bool }
    @MainActor private static var known: [Measure: CGFloat] = [:]

    /// As wide as the name is on the open tab, so that the others stay where they are when another one is opened.
    @MainActor static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        // To the hundredth of a point, and remembered: it is asked again for every frame on the way.
        let key = Measure(text: text, size: Int((size * 100).rounded()), isBold: weight == .semibold)
        if let known = known[key] { return known }
        let font = weight == .semibold ? NSFont.systemFont(ofSize: size, weight: weight) : NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let width = NSAttributedString(string: text, attributes: [.font: font]).size().width
        if known.count > 4000 { known = [:] }
        known[key] = width
        return width
    }
}

/// The tabs and what else is at the top of the panel. It keeps pace with the window in every frame, while the page below is laid
/// out only once.
struct PanelHeader: View {
    static let height: CGFloat = 54
    private static let leading: CGFloat = 8, trailing: CGFloat = 12, icon: CGFloat = 26
    let model: AppModel
    /// A tab that somebody is moving, where its left edge is, and the order as it would be now.
    private struct Hold: Equatable { var tab: AppModel.Tab, x: CGFloat, start: CGFloat, order: [AppModel.Tab] }
    @State private var hold: Hold?
    /// Letting go of a tab is not a click on it.
    @State private var letGo = Date.distantPast

    /// The place for the names in a window this wide.
    static func room(in width: CGFloat) -> CGFloat { width - leading - trailing - 3 * icon - 6 }

    @MainActor static func fit(_ model: AppModel, width: CGFloat, order: [AppModel.Tab]? = nil) -> TabFit {
        TabFit((order ?? model.tabs).map { tab in
            let count = model.count(of: tab)
            return .init(name: tab.title, number: count > 0 ? count.formatted() : nil, priority: tab == .watch || tab == .ask ? 2 : tab == model.tab ? 1 : 0)
        }, from: leading, room: room(in: width))
    }

    var body: some View {
        GeometryReader { area in
            let order = hold?.order ?? model.tabs, fit = Self.fit(model, width: area.size.width, order: order), middles = fit.tabs.map(\.middle)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) { Spacer(minLength: 0); icons }
                    .padding(.trailing, Self.trailing).frame(width: area.size.width, height: Self.height)
                // Each in its own place instead of in a row, so that one can be carried past the others.
                ForEach(Array(order.enumerated()), id: \.element) { i, tab in
                    let isHeld = hold?.tab == tab
                    tabButton(tab, fit, fit.tabs[i])
                        .overlay(alignment: .bottom) { if model.showsKeys { KeyHint(text: "⌘\(i + 1)").padding(.bottom, 2) } }
                        .background { if isHeld { Capsule().fill(Theme.hover).padding(.vertical, 13) } }
                        // Ahead of the button, which would otherwise keep the pointer to itself until it is let go.
                        .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("tabs")).onChanged { carry(tab, by: $0.translation.width, fit) }.onEnded { _ in drop() })
                        .offset(x: isHeld ? hold?.x ?? 0 : fit.tabs[i].start)
                        .zIndex(isHeld ? 1 : 0)
                        // What makes way slides. What is in the hand sticks to it. A window that changes its width moves nothing by itself.
                        .animation(isHeld ? nil : Feel.quick, value: Slot(index: i, isHeld: isHeld))
                }
                // The open tab hangs from the edge of the panel by a thread, like the built-in spider.
                let isHeld = hold?.tab == model.tab, open = order.firstIndex(of: model.tab) ?? 0
                let place = isHeld && open < fit.tabs.count ? TabFit.place(of: (hold?.x ?? 0) + fit.tabs[open].width / 2, in: middles) : Double(open)
                Thread(place: place, middles: middles, color: model.accent.color)
                    .animation(isHeld ? nil : Feel.quick, value: place)
                    .opacity(model.showsSettings || model.isSearching || !order.contains(model.tab) ? 0 : 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .coordinateSpace(.named("tabs"))
        }
        // A panel can close without the drag ever getting its mouse-up.
        .onChange(of: model.isOpen) { if !model.isOpen { hold = nil } }
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent)
        .tint(model.accent.color)
    }

    private struct Slot: Equatable { var index: Int, isHeld: Bool }

    private func carry(_ tab: AppModel.Tab, by distance: CGFloat, _ fit: TabFit) {
        let order = hold?.order ?? model.tabs
        guard model.isOpen, let i = order.firstIndex(of: tab), i < fit.tabs.count, let first = fit.tabs.first else { return }
        let width = fit.tabs[i].width, start = hold?.start ?? fit.tabs[i].start
        // As far as the row goes, and no further.
        let x = min(max(start + distance, first.start), max(fit.end - width, first.start))
        hold = Hold(tab: tab, x: x, start: start, order: fit.order(order, moving: tab, to: x + width / 2))
    }

    private func drop() {
        guard let hold else { return }
        letGo = .now
        model.arrange(hold.order)
        self.hold = nil
    }

    /// The same without a mouse.
    private func shift(_ tab: AppModel.Tab, by step: Int) {
        var order = model.tabs
        guard let i = order.firstIndex(of: tab), order.indices.contains(i + step) else { return }
        order.swapAt(i, i + step)
        model.arrange(order)
    }

    @ViewBuilder private var icons: some View {
        let isSearching = model.isSearching || model.isFindingSettings
        IconButton(symbol: "magnifyingglass", name: model.showsSettings ? "Search settings (⌘F)" : "Search everything (⌘F)", tint: isSearching ? model.accent.color : Theme.ink2, size: Self.icon) {
            if model.showsSettings { model.settingsFocus += 1 } else { model.isSearching.toggle() }
        }
        IconButton(symbol: model.isPinned ? "pin.fill" : "pin", name: model.isPinned ? "Close when I click elsewhere" : "Keep open", tint: model.isPinned ? model.accent.color : Theme.ink2, size: Self.icon) {
            model.isPinned.toggle()
        }
        IconButton(symbol: "gearshape", name: "Settings (⌘,)", tint: model.showsSettings ? model.accent.color : Theme.ink2, size: Self.icon) {
            model.isSearching = false
            model.showsSettings.toggle()
        }
    }

    private func tabButton(_ tab: AppModel.Tab, _ fit: TabFit, _ span: TabFit.Span) -> some View {
        let isActive = model.tab == tab && !model.showsSettings && !model.isSearching
        let count = model.count(of: tab)
        // The same news as in the number on the icon, and in the same colour.
        let isNews = tab == .watch || tab == .ask
        return Button {
            guard Date.now.timeIntervalSince(letGo) > 0.25 else { return }
            // Once more on the open one leads from a chat back to all of them.
            if isActive, tab == .ask { model.ask.show(nil) }
            model.show(tab)
        } label: {
            HStack(spacing: TabFit.space) {
                // The place for it is as wide as when the tab is open.
                Text(tab.title).font(.system(size: fit.letters, weight: .semibold)).hidden()
                    .overlay(alignment: .leading) { Text(tab.title).font(.system(size: fit.letters, weight: isActive ? .semibold : .medium)).foregroundStyle(isActive ? Theme.ink : Theme.ink2).fixedSize() }
                if count > 0, span.hasNumber {
                    Text(count, format: .number).font(.system(size: fit.digits, weight: .medium)).monospacedDigit()
                        .foregroundStyle(isNews ? model.accent.color : Theme.ink3)
                }
            }
            .lineLimit(1).fixedSize()
            .padding(.top, 4)
            .frame(width: span.width, height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Move left") { shift(tab, by: -1) }.disabled(model.tabs.first == tab)
            Button("Move right") { shift(tab, by: 1) }.disabled(model.tabs.last == tab)
            Button("Turn off \(tab.title)…") { model.choose(tab, on: false) }.disabled(model.reasonToKeep(tab) != nil)
            if let reason = model.reasonToKeep(tab) { Text(reason) }
            Button("Choose features…") { model.isSearching = false; model.showsSettings = true; model.featuresRequest += 1 }
            if !model.prefs.tabs.isEmpty { Divider(); Button("Back to the usual order") { model.arrange(AppModel.Tab.allCases) } }
        }
        .accessibilityLabel(count > 0 ? "\(tab.title), \(count)" : tab.title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction(named: "Move left") { shift(tab, by: -1) }
        .accessibilityAction(named: "Move right") { shift(tab, by: 1) }
    }

    /// Slides from tab to tab. It moves in tabs and not in points, so it also ends up in the right place when the window grows
    /// or shrinks at the same time.
    private struct Thread: View, Animatable {
        /// 0 is the first tab, 1 the second.
        var place: Double
        let middles: [CGFloat]
        let color: Color
        nonisolated var animatableData: Double { get { place } set { place = newValue } }

        private var x: CGFloat {
            guard middles.count > 1 else { return middles.first ?? 0 }
            let from = min(max(Int(place.rounded(.down)), 0), middles.count - 2)
            return middles[from] + (middles[from + 1] - middles[from]) * (place - Double(from))
        }

        var body: some View {
            VStack(spacing: 0) {
                Rectangle().fill(color).frame(width: 1.5, height: 11)
                Circle().fill(color).frame(width: 5, height: 5)
            }
            .offset(x: x - 2.5)
        }
    }
}
