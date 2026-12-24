import AppKit
import SwiftUI

/// How the tabs share the width there is. They always stay on one line: first the gaps give way, then the letters.
///
/// All of it changes gradually with the width, so nothing jumps while the window grows or shrinks.
struct TabFit: Equatable {
    /// What is said on one tab. The number is left out when there is nothing to count.
    struct Label: Equatable { var name: String; var number: String? }

    static let letters: ClosedRange<CGFloat> = 10.5...13.5, gaps: ClosedRange<CGFloat> = 4.5...9
    /// Between a name and its number.
    static let space: CGFloat = 4
    private(set) var letters: CGFloat, gap: CGFloat
    /// From the left edge of the window.
    private(set) var tabs: [Span] = []
    struct Span: Equatable { var start: CGFloat, width: CGFloat; var middle: CGFloat { start + width / 2 } }

    var digits: CGFloat { letters * 11 / 13.5 }

    @MainActor
    init(_ labels: [Label], from start: CGFloat, room: CGFloat) {
        func names(_ letters: CGFloat) -> [CGFloat] {
            labels.map { Self.width($0.name, letters, .semibold) + ($0.number.map { Self.space + Self.width($0, letters * 11 / 13.5, .medium) } ?? 0) }
        }
        let sides = CGFloat(max(labels.count, 1) * 2)
        (letters, gap) = (Self.letters.upperBound, Self.gaps.upperBound)
        var widths = names(letters)
        let all = widths.reduce(0, +)
        gap = min(max((room - all) / sides, Self.gaps.lowerBound), gap)
        if all + sides * gap > room {
            // Small letters are set a little wider, so one calculation is not quite enough.
            for _ in 0..<3 {
                letters = min(max(letters * (room - sides * gap) / max(widths.reduce(0, +), 1), Self.letters.lowerBound), Self.letters.upperBound)
                widths = names(letters)
            }
        }
        var x = start
        for width in widths { tabs.append(Span(start: x, width: width + 2 * gap)); x += width + 2 * gap }
    }

    var end: CGFloat { tabs.last.map { $0.start + $0.width } ?? 0 }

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

    /// The place for the names in a window this wide.
    static func room(in width: CGFloat) -> CGFloat { width - leading - trailing - 3 * icon - 6 }

    @MainActor static func fit(_ model: AppModel, width: CGFloat) -> TabFit {
        TabFit(AppModel.Tab.allCases.map { tab in
            let count = model.count(of: tab)
            return .init(name: tab.title, number: count > 0 ? count.formatted() : nil)
        }, from: leading, room: room(in: width))
    }

    var body: some View {
        GeometryReader { area in
            let fit = Self.fit(model, width: area.size.width)
            HStack(spacing: 0) {
                ForEach(Array(AppModel.Tab.allCases.enumerated()), id: \.element) { i, tab in tabButton(tab, fit, fit.tabs[i]) }
                Spacer(minLength: 0)
                icons
            }
            .padding(.leading, Self.leading).padding(.trailing, Self.trailing)
            .frame(width: area.size.width, height: Self.height)
            // The open tab hangs from the edge of the panel by a thread, like the built-in spider.
            .overlay(alignment: .topLeading) {
                Thread(place: Double(AppModel.Tab.allCases.firstIndex(of: model.tab) ?? 0), middles: fit.tabs.map(\.middle), color: model.accent.color)
                    .animation(Feel.quick, value: model.tab)
                    .opacity(model.showsSettings || model.isSearching ? 0 : 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent)
        .tint(model.accent.color)
    }

    @ViewBuilder private var icons: some View {
        IconButton(symbol: "magnifyingglass", name: "Search everything (⌘F)", tint: model.isSearching ? model.accent.color : Theme.ink2, size: Self.icon) {
            model.showsSettings = false
            model.isSearching.toggle()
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
        let isAlert = tab == .watch && count > 0
        return Button { model.show(tab) } label: {
            HStack(spacing: TabFit.space) {
                // The place for it is as wide as when the tab is open.
                Text(tab.title).font(.system(size: fit.letters, weight: .semibold)).hidden()
                    .overlay(alignment: .leading) { Text(tab.title).font(.system(size: fit.letters, weight: isActive ? .semibold : .medium)).foregroundStyle(isActive ? Theme.ink : Theme.ink2).fixedSize() }
                if count > 0 {
                    Text(count, format: .number).font(.system(size: fit.digits, weight: .medium)).monospacedDigit()
                        .foregroundStyle(isAlert ? Theme.late : Theme.ink3)
                }
            }
            .lineLimit(1).fixedSize()
            .padding(.top, 4)
            .frame(width: span.width, height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "\(tab.title), \(count)" : tab.title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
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
