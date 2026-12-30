import AppKit
import SwiftUI
import VersoCore

/// What this Mac is busy with, now and in the last hours, by the names people have for it.
struct MacView: View {
    let model: AppModel
    let desk: MacDesk
    private enum Order: String, CaseIterable { case cpu = "Processor", memory = "Memory" }
    @State private var order = Order.cpu
    /// The part of the day somebody has clicked, or nil for right now.
    @State private var past: Date?
    @State private var opened: String?
    @State private var asking: String?
    @State private var showsAll = false
    /// The rows as they were when the pointer came. Nothing changes places under it.
    @State private var held: [String]?
    @State private var rows = 0

    /// Six hours in pieces of five minutes.
    static let piece = 300.0

    var body: some View {
        let moment = past.flatMap { desk.history.summary(from: $0, to: $0.addingTimeInterval(Self.piece)) } ?? desk.now
        Group {
            if let moment { page(moment) } else { EmptyNote(title: "One moment", text: "Verso is taking a first look.") }
        }
        // The page also exists shortly before the panel opens and for a while after.
        .task(id: model.isOpen) { if model.isOpen { await desk.watch() } }
        .onChange(of: desk.showForTests) { if let time = desk.showForTests { past = time } }
        .onChange(of: model.isOpen) { if !model.isOpen { (past, opened, asking) = (nil, nil, nil) } }
    }

    private func page(_ moment: MacMoment) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headline(moment)
                meters(moment)
                MacTimeline(moments: desk.history.moments, now: desk.now, selected: $past)
                list(moment)
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 56)
        }
    }

    private func headline(_ moment: MacMoment) -> some View {
        let words = moment.headline(since: desk.history.since(moment), isPast: past != nil)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(words.title).font(Theme.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let past {
                    Text(past.formatted(.dateTime.hour().minute())).font(Theme.smallStrong).foregroundStyle(model.accent.color)
                    Button("Back to now") { self.past = nil }.buttonStyle(QuietButtonStyle()).fixedSize()
                }
            }
            .frame(minHeight: 28)
            Text(words.text).font(Theme.body).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
    }

    private func meters(_ moment: MacMoment) -> some View {
        let isLow = desk.disk.map { $0 < 10 * 1_073_741_824 } ?? false
        return HStack(spacing: 8) {
            meter("Processor", MacMoment.percent(moment.busy), part: moment.busy, tint: moment.busy >= 0.85 ? Theme.late : model.accent.color)
            meter("Memory", "\(MacMoment.size(moment.memoryUsed)) of \(MacMoment.size(moment.memory))", part: moment.memory > 0 ? moment.memoryUsed / moment.memory : 0,
                  tint: moment.pressure == .full ? Theme.late : moment.pressure == .tight ? Theme.warn : model.accent.color)
            if past == nil, let disk = desk.disk { meter("Disk", "\(MacMoment.size(disk)) free", part: nil, tint: isLow ? Theme.late : Theme.ink2) }
        }
    }

    private func meter(_ title: String, _ value: String, part: Double?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.small).foregroundStyle(Theme.ink2)
            Text(value).font(Theme.strong).monospacedDigit().foregroundStyle(tint == Theme.late || tint == Theme.warn ? tint : Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            GeometryReader { area in
                Capsule().fill(Theme.hover)
                if let part { Capsule().fill(tint).frame(width: max(3, area.size.width * min(1, max(0, part)))) }
            }
            .frame(height: 3).opacity(part == nil ? 0 : 1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: .rect(cornerRadius: Theme.corner)).overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
        .accessibilityElement(children: .combine)
    }

    // MARK: Who it is

    private func arranged(_ moment: MacMoment) -> [MacMoment.Share] {
        let sorted = order == .cpu ? moment.shares : moment.shares.sorted { ($0.memory, $1.id) > ($1.memory, $0.id) }
        guard let held else { return sorted }
        let places = Dictionary(held.enumerated().map { ($1, $0) }) { a, _ in a }
        return sorted.enumerated().sorted { (places[$0.element.id] ?? held.count + $0.offset) < (places[$1.element.id] ?? held.count + $1.offset) }.map(\.element)
    }

    private func list(_ moment: MacMoment) -> some View {
        let sorted = arranged(moment)
        // The ones that make no difference. What somebody has opened or asked to end stays.
        let shown = sorted.enumerated().filter { showsAll || $0.offset < 4 || $0.element.cpu >= 0.01 || $0.element.memory >= 400 * 1_048_576 || [opened, asking].contains($0.element.id) || held != nil && $0.offset < rows }.map(\.element)
        let shownCount = shown.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: FilterChip.gap) {
                ForEach(Order.allCases, id: \.self) { option in FilterChip(title: option.rawValue, isOn: order == option) { order = option } }
                Spacer()
            }
            .padding(.bottom, 6)
            ForEach(shown) { share in
                Rectangle().fill(Theme.line).frame(height: 0.5)
                MacRow(share: share, model: model, desk: desk, isPast: past != nil, isOpen: opened == share.id, isAsking: asking == share.id,
                       open: { opened = opened == share.id ? nil : share.id }, ask: { asking = $0 ? share.id : nil })
            }
            if shown.count < sorted.count || showsAll {
                Button(showsAll ? "Show fewer" : "Show \(sorted.count - shown.count) more") { showsAll.toggle() }
                    .buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(model.accent.color).frame(height: 32)
            }
        }
        .onHover { (held, rows) = ($0 ? sorted.map(\.id) : nil, shownCount) }
        .onChange(of: order) { if held != nil { held = nil } }
        .onChange(of: past) { held = nil }
    }
}

private struct MacRow: View {
    let share: MacMoment.Share
    let model: AppModel
    let desk: MacDesk
    let isPast: Bool, isOpen: Bool, isAsking: Bool
    let open: () -> Void
    let ask: (Bool) -> Void
    @State private var isHovering = false

    private var canEnd: Bool { !isPast && desk.canEnd(share) }
    private var isEnding: Bool { desk.ending[share.id] != nil }

    private var detail: String {
        if isEnding { return desk.isStuck(share) ? "Still running" : "Closing…" }
        let count = share.count > 1 ? "\(share.count) processes" : ""
        if case .job(let place) = share.group.kind, !place.isEmpty { return ["in \(place)", count].filter { !$0.isEmpty }.joined(separator: " · ") }
        return count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                icon.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(share.group.name).font(Theme.body).lineLimit(1).truncationMode(.middle)
                    if !detail.isEmpty { Text(detail).font(Theme.small).foregroundStyle(isEnding && desk.isStuck(share) ? Theme.warn : Theme.ink2).lineLimit(1) }
                }
                Spacer(minLength: 6)
                Text(MacMoment.percent(share.cpu)).font(Theme.strong).monospacedDigit().foregroundStyle(share.cpu >= 0.25 ? Theme.late : Theme.ink).frame(width: 44, alignment: .trailing)
                Text(share.memory > 0 ? MacMoment.size(share.memory) : "").font(Theme.small).monospacedDigit().foregroundStyle(Theme.ink2).frame(width: 54, alignment: .trailing)
            }
            .frame(minHeight: 40).contentShape(.rect)
            .onTapGesture { if !isPast { open() } }
            .overlay(alignment: .trailing) {
                RowButtons(when: isHovering, available: canEnd && !isAsking) {
                    IconButton(symbol: "xmark.circle", name: "\(verb) \(share.group.name)") { if RowClick.accepts() { ask(true) } }
                }
                // Left of the numbers, which are what somebody goes by.
                .padding(.trailing, 112)
            }
            if isAsking, canEnd { question }
            if isOpen, !isPast { parts }
        }
        .onHover { isHovering = $0 }
        .rowMenu("More for \(share.group.name)", available: canEnd) {
            Button(verb) { ask(true) }
        }
        .accessibilityElement(children: .contain)
    }

    private var verb: String { if case .app = share.group.kind { "Quit" } else { "Stop" } }

    private var question: some View {
        let isForced = desk.isStuck(share)
        return HStack(spacing: 8) {
            Text(isForced ? "It didn’t close. Unsaved work is lost if you force it." : verb == "Quit" ? "It asks about unsaved work itself." : "It ends in the middle of its work.")
                .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Keep") { ask(false) }.buttonStyle(QuietButtonStyle()).fixedSize()
            Button(isForced ? "Force it" : verb) { if RowClick.accepts() { desk.quit(share, force: isForced); ask(false) } }.buttonStyle(QuietButtonStyle(tint: Theme.late)).fixedSize()
        }
        .padding(.leading, 29).padding(.bottom, 8)
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(share.processes.prefix(6), id: \.process.id) { part in
                HStack(spacing: 6) {
                    Text(part.process.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(MacMoment.percent(part.cpu)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    Text(part.process.memory > 0 ? MacMoment.size(part.process.memory) : "").monospacedDigit().frame(width: 54, alignment: .trailing)
                }
            }
            if share.processes.count > 6 { Text("and \(share.processes.count - 6) smaller ones") }
        }
        .font(Theme.small).foregroundStyle(Theme.ink2).padding(.leading, 29).padding(.bottom, 8)
    }

    @ViewBuilder private var icon: some View {
        switch share.group.kind {
        case .app(let path): Image(nsImage: AppIcons.icon(of: path)).resizable().accessibilityHidden(true)
        case .job: Image(systemName: "terminal").font(.system(size: 13)).foregroundStyle(Theme.ink2).accessibilityHidden(true)
        case .system: Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Theme.ink2).accessibilityHidden(true)
        }
    }
}

/// Asked for once each. The list is drawn anew every few seconds.
@MainActor private enum AppIcons {
    private static var known: [String: NSImage] = [:]
    static func icon(of path: String) -> NSImage {
        if let icon = known[path] { return icon }
        if known.count > 200 { known = [:] }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 20, height: 20)
        known[path] = icon
        return icon
    }
}

/// The last six hours at a glance. A click shows what it was busy with then.
struct MacTimeline: View {
    let moments: [MacMoment]
    let now: MacMoment?
    @Binding var selected: Date?
    @Environment(\.accent) private var accent
    private static let count = Int(MacHistory.length / MacView.piece)

    /// How busy each piece was, the latest last. nil where nobody has looked: asleep, or not running yet.
    static func bars(_ moments: [MacMoment], until end: Date) -> [Double?] {
        var sums = [(work: Double, time: Double)](repeating: (0, 0), count: count)
        for moment in moments {
            let place = count - 1 - Int(floor(end.timeIntervalSince(moment.to) / MacView.piece)), time = max(1, moment.to.timeIntervalSince(moment.from))
            if sums.indices.contains(place) { sums[place].work += moment.busy * time; sums[place].time += time }
        }
        return sums.map { $0.time > 0 ? $0.work / $0.time : nil }
    }

    var body: some View {
        // Full pieces of the clock, so that a bar doesn't change what it stands for while somebody looks.
        let end = Date(timeIntervalSince1970: ((now?.to ?? .now).timeIntervalSince1970 / MacView.piece).rounded(.up) * MacView.piece)
        let bars = Self.bars(moments, until: end), start = end.addingTimeInterval(-MacHistory.length)
        let chosen = selected.map { Int(($0.timeIntervalSince(start) / MacView.piece).rounded()) }
        VStack(spacing: 3) {
            GeometryReader { area in
                Canvas { context, size in
                    let step = size.width / CGFloat(Self.count)
                    for (i, bar) in bars.enumerated() {
                        let height = bar.map { max(2, CGFloat($0) * size.height) } ?? 1
                        let box = CGRect(x: CGFloat(i) * step + 0.5, y: size.height - height, width: max(1, step - 1), height: height)
                        let tint = bar == nil ? Theme.line : (bar ?? 0) >= 0.85 ? Theme.late : accent.color
                        context.fill(Path(roundedRect: box, cornerRadius: 1), with: .color(tint.opacity(chosen == nil || chosen == i ? 1 : 0.35)))
                    }
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    choose(Int(drag.location.x / area.size.width * CGFloat(Self.count)), bars, start)
                })
            }
            .frame(height: 34)
            HStack { Text(start.formatted(.dateTime.hour().minute())); Spacer(); Text("Click a time to see what it was busy with"); Spacer(); Text("now") }
                .font(.system(size: 10.5)).foregroundStyle(Theme.ink2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("How busy the processor was in the last six hours")
        .accessibilityValue(selected.map { $0.formatted(.dateTime.hour().minute()) } ?? "now")
        .accessibilityAdjustableAction { direction in
            let known = bars.indices.filter { bars[$0] != nil }, at = chosen ?? Self.count
            switch direction {
            case .decrement: if let next = known.last(where: { $0 < at }) { choose(next, bars, start) }
            case .increment: if let next = known.first(where: { $0 > at }) { choose(next, bars, start) } else { selected = nil }
            @unknown default: break
            }
        }
    }

    private func choose(_ i: Int, _ bars: [Double?], _ start: Date) {
        guard bars.indices.contains(i), bars[i] != nil else { return }
        let time = start.addingTimeInterval(Double(i) * MacView.piece)
        if selected != time { selected = time }
    }
}
