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
    @State private var asking: Question?
    @State private var showsAll = false
    /// What was in the list when the pointer came. Nothing moves or goes away under it.
    @State private var held: Held?

    /// What a click will do is settled when it is asked, and doesn't change under the pointer. It is about these processes
    /// only: somebody can have ended the app and opened it again before they answer.
    struct Question {
        let id: String, way: MacMoment.Share.Way, meant: Set<MacProcess.ID>, starts: Int
    }
    /// What has begun to matter since then comes below everything, also below the button.
    private struct Held { var rows: [MacMoment.Share], added: [MacMoment.Share] = [] }

    /// Six hours in pieces of five minutes.
    static let piece = 300.0

    private var isWatching: Bool { model.isOpen && desk.isOn && !desk.isResting }
    /// nil as well once that time is more than six hours ago.
    private var earlier: MacMoment? { past.flatMap { desk.history.summary(from: $0, to: $0.addingTimeInterval(Self.piece)) } }

    var body: some View {
        let earlier = earlier, moment = earlier ?? desk.now
        Group {
            if let moment { page(moment, isPast: earlier != nil) }
            else if desk.isOn { EmptyNote(title: "One moment", text: "Verso is taking a first look.") }
            else { EmptyNote(title: "Not looking", text: "Turn watching back on to see what your Mac is busy with.") }
        }
        // The page also exists shortly before the panel opens and for a while after.
        .task(id: isWatching) { if isWatching { await desk.watch() } }
        .onChange(of: desk.showForTests) { if let time = desk.showForTests { past = time } }
        .onChange(of: past != nil && earlier == nil) { _, isGone in if isGone { past = nil } }
        .onChange(of: model.isOpen) { if !model.isOpen { (past, opened, asking, held) = (nil, nil, nil, nil) } }
    }

    private func page(_ moment: MacMoment, isPast: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headline(moment, isPast: isPast)
                meters(moment, isPast: isPast)
                MacTimeline(moments: desk.history.moments, now: desk.now, selected: $past)
                list(moment, isPast: isPast)
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 56)
        }
    }

    /// Always as tall, whatever it says: the rows are below it. A name too long for it is in the first of them.
    private func headline(_ moment: MacMoment, isPast: Bool) -> some View {
        let words = moment.headline(since: desk.history.since(moment), isPast: isPast)
        return VStack(alignment: .leading, spacing: 3) {
            Text(words.title).font(Theme.title).lineLimit(1).minimumScaleFactor(0.75).truncationMode(.middle).frame(height: 24).help(words.title)
            Text(words.text).font(Theme.body).foregroundStyle(Theme.ink2).lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle).frame(height: 17).help(words.text)
        }
        .accessibilityElement(children: .contain)
    }

    private func meters(_ moment: MacMoment, isPast: Bool) -> some View {
        let isLow = desk.disk.map { $0 < 10 * 1_073_741_824 } ?? false
        return HStack(spacing: 8) {
            meter("Processor", MacMoment.percent(moment.busy), part: moment.busy, tint: moment.busy >= 0.85 ? Theme.late : model.accent.color)
            meter("Memory", "\(MacMoment.size(moment.memoryUsed)) of \(MacMoment.size(moment.memory))", part: moment.memory > 0 ? moment.memoryUsed / moment.memory : 0,
                  tint: moment.pressure == .full ? Theme.late : moment.pressure == .tight ? Theme.warn : model.accent.color)
            if !isPast, let disk = desk.disk { meter("Disk", "\(MacMoment.size(disk)) free", part: nil, tint: isLow ? Theme.late : Theme.ink2) }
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

    private func arranged(_ moment: MacMoment) -> Held {
        let ending = moment.shares.map(\.id).filter { desk.endings.state(of: $0) != nil }
        return Held(rows: moment.rows(byMemory: order == .memory, all: showsAll, keeping: Set([opened, asking?.id].compactMap { $0 } + ending)))
    }

    /// Somebody has asked for other rows, with the pointer still in the list.
    private func rearrange() { if held != nil, let moment = earlier ?? desk.now { held = arranged(moment) } }
    private func point(_ isInside: Bool) { held = isInside ? (earlier ?? desk.now).map(arranged) : nil }

    private func list(_ moment: MacMoment, isPast: Bool) -> some View {
        let shown = held ?? arranged(moment), here = Set((shown.rows + shown.added).map(\.id)), hidden = moment.shares.filter { !here.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: FilterChip.gap) {
                ForEach(Order.allCases, id: \.self) { option in FilterChip(title: option.rawValue, isOn: order == option) { order = option } }
                Spacer()
            }
            .padding(.bottom, 6)
            rows(moment.updated(shown.rows), as: shown.rows, isPast: isPast)
            if hidden > 0 || showsAll {
                Button(showsAll ? "Show fewer" : "Show \(hidden) more") { showsAll.toggle() }
                    .buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(model.accent.color).frame(height: 32)
            }
            rows(moment.updated(shown.added), as: shown.added, isPast: isPast)
        }
        .onHover { point($0) }
        .onChange(of: desk.pointsForTests) { point(desk.pointsForTests) }
        .onChange(of: desk.now?.to) {
            // The headline would name something that isn't in the list.
            if past == nil, let shown = held, let new = desk.now?.newcomers(to: shown.rows + shown.added), !new.isEmpty { held?.added += new }
        }
        .onChange(of: order) { rearrange() }
        .onChange(of: showsAll) { rearrange() }
        .onChange(of: past) { asking = nil; rearrange() }
    }

    private func rows(_ shares: [MacMoment.Share], as old: [MacMoment.Share], isPast: Bool) -> some View {
        ForEach(shares) { share in
            Rectangle().fill(Theme.line).frame(height: 0.5)
            MacRow(share: share, held: held == nil ? nil : old.first { $0.id == share.id }, desk: desk, isPast: isPast, isOpen: opened == share.id, asked: asking?.id == share.id ? asking : nil,
                   open: { opened = opened == share.id ? nil : share.id }, ask: { way in asking = way.map { Question(id: share.id, way: $0, meant: desk.meant(share, $0), starts: share.starts) } })
        }
    }
}

private struct MacRow: View {
    let share: MacMoment.Share
    /// The same row as it was when the pointer came.
    let held: MacMoment.Share?
    let desk: MacDesk
    let isPast: Bool, isOpen: Bool
    let asked: MacView.Question?
    let open: () -> Void
    let ask: (MacMoment.Share.Way?) -> Void

    private var way: MacMoment.Share.Way? { isPast ? nil : desk.way(share) }
    private var state: MacEndings.State? { isPast ? nil : desk.endings.state(of: share.id) }

    private var detail: String {
        switch state {
        case .closing: return "Closing…"
        case .stuck: return "Still running"
        case .back: return "Started again"
        case nil: break
        }
        var words: [String] = []
        switch share.group.kind {
        case .job(let place), .terminal(let place): if !place.isEmpty { words.append("in \(place)") }
        case .app, .system: break
        }
        if share.count > 1 { words.append("\(share.count) processes") }
        if share.count == 0, !isPast {
            switch share.group.kind { case .job, .app: words.append(words.isEmpty ? "Ended" : "ended"); case .terminal, .system: break }
        }
        return words.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                icon.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(share.group.name).font(Theme.body).lineLimit(1).truncationMode(.middle)
                    if !detail.isEmpty { Text(detail).font(Theme.small).foregroundStyle(state == .stuck ? Theme.warn : Theme.ink2).lineLimit(1) }
                }
                Spacer(minLength: 6)
                Text(MacMoment.percent(share.cpu)).font(Theme.strong).monospacedDigit().foregroundStyle(share.cpu >= 0.25 ? Theme.late : Theme.ink).frame(width: 44, alignment: .trailing)
                Text(share.memory > 0 ? MacMoment.size(share.memory) : "").font(Theme.small).monospacedDigit().foregroundStyle(Theme.ink2).frame(width: 54, alignment: .trailing)
                // A column of its own, also where there is nothing to end. So the numbers stay below each other.
                if !isPast {
                    ZStack {
                        Color.clear
                        if let way { IconButton(symbol: "power", name: Self.words(way, share), tint: Theme.ink3, hoverTint: Theme.late) { if RowClick.accepts() { ask(way) } } }
                    }
                    .frame(width: 26, height: 26).padding(.leading, -5)
                }
            }
            .frame(minHeight: 40).contentShape(.rect)
            .onTapGesture { if !isPast { open() } }
            if let asked, !isPast { question(asked) }
            if isOpen, !isPast { parts }
        }
        .rowMenu("More for \(share.group.name)", available: !isPast) {
            if !isPast {
                Button(isOpen ? "Hide processes" : "Show processes", action: open)
                if let way { Button(Self.verb(way)) { ask(way) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.default) { if !isPast { open() } }
    }

    private static func verb(_ way: MacMoment.Share.Way) -> String {
        switch way { case .ask: "Quit"; case .stop: "Stop"; case .force: "Force it" }
    }
    private static func words(_ way: MacMoment.Share.Way, _ share: MacMoment.Share) -> String {
        way == .force ? "Force \(share.group.name) to end" : "\(verb(way)) \(share.group.name)"
    }

    private func question(_ asked: MacView.Question) -> some View {
        let way = asked.way, isGone = share.only(asked.meant).processes.isEmpty
        let text = switch way {
        case .ask: "It asks about unsaved work itself."
        case .stop: asked.starts > 1 ? "There are \(asked.starts) of them. \(asked.starts == 2 ? "Both" : "All") end in the middle of their work." : "It ends in the middle of its work."
        case .force: "It didn’t close. Unsaved work is lost if you force it."
        }
        return HStack(spacing: 8) {
            Text(isGone ? "It has ended by itself." : text).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(isGone ? "OK" : "Keep") { ask(nil) }.buttonStyle(QuietButtonStyle()).fixedSize()
            if !isGone { Button(Self.verb(way)) { if RowClick.accepts() { desk.end(share, way, meant: asked.meant); ask(nil) } }.buttonStyle(QuietButtonStyle(tint: Theme.late)).fixedSize() }
        }
        .padding(.leading, 29).padding(.bottom, 8)
    }

    private var parts: some View {
        let shown = share.parts(6, as: held), here = Set(shown.map(\.process.id)), more = share.processes.filter { !here.contains($0.process.id) }.count
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(shown, id: \.process.id) { part in
                HStack(spacing: 6) {
                    Text(part.process.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(MacMoment.percent(part.cpu)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    Text(part.process.memory > 0 ? MacMoment.size(part.process.memory) : "").monospacedDigit().frame(width: 54, alignment: .trailing)
                }
            }
            if (held ?? share).processes.count > 6 { Text(more > 0 ? "and \(more) smaller ones" : " ") }
        }
        .font(Theme.small).foregroundStyle(Theme.ink2).padding(.leading, 29).padding(.trailing, 30).padding(.bottom, 8)
    }

    @ViewBuilder private var icon: some View {
        switch share.group.kind {
        case .app(let path): Image(nsImage: AppIcons.icon(of: path)).resizable().accessibilityHidden(true)
        case .job, .terminal: Image(systemName: "terminal").font(.system(size: 13)).foregroundStyle(Theme.ink2).accessibilityHidden(true)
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
        func step(_ direction: Int) {
            if let next = Self.next(from: chosen, by: direction, bars) { choose(next, bars, start) } else { selected = nil }
        }
        return VStack(spacing: 3) {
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
                .focusable(interactions: .activate)
                .onKeyPress(.leftArrow) { step(-1); return .handled }
                .onKeyPress(.rightArrow) { step(1); return .handled }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("How busy the processor was in the last six hours")
                .accessibilityValue(selected.map { $0.formatted(.dateTime.hour().minute()) } ?? "now")
                .accessibilityAdjustableAction { direction in
                    switch direction { case .decrement: step(-1); case .increment: step(1); @unknown default: break }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    choose(Int(drag.location.x / area.size.width * CGFloat(Self.count)), bars, start)
                })
            }
            .frame(height: 34)
            // The way back takes the place of the hint, so nothing below moves.
            HStack {
                Text(start.formatted(.dateTime.hour().minute()))
                Spacer()
                if let selected {
                    Text(selected.formatted(.dateTime.hour().minute())).font(Theme.smallStrong).foregroundStyle(accent.color)
                    Button("Back to now") { self.selected = nil }.buttonStyle(.plain).font(Theme.smallStrong).foregroundStyle(Theme.ink).underline()
                } else { Text("Click a time to see what it was busy with") }
                Spacer()
                Text("now")
            }
            .font(.system(size: 10.5)).foregroundStyle(Theme.ink2).frame(height: 16)
        }
    }

    /// The next piece somebody has looked at. nil is right now, after the last one.
    static func next(from chosen: Int?, by direction: Int, _ bars: [Double?]) -> Int? {
        let known = bars.indices.filter { bars[$0] != nil }, at = chosen ?? bars.count
        return direction < 0 ? known.last { $0 < at } ?? chosen : known.first { $0 > at }
    }

    private func choose(_ i: Int, _ bars: [Double?], _ start: Date) {
        guard bars.indices.contains(i), bars[i] != nil else { return }
        let time = start.addingTimeInterval(Double(i) * MacView.piece)
        if selected != time { selected = time }
    }
}
