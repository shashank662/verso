import VersoCore
import SwiftUI

struct WatchView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let resume = model.resumeAfterCrash {
                HStack {
                    Text("Watching is turned off after a few crashes.").font(Theme.small).foregroundStyle(Theme.ink2)
                    Spacer()
                    Button(resume.title, action: resume.action).buttonStyle(QuietButtonStyle()).fixedSize()
                }.padding(.horizontal, Theme.gutter).padding(.bottom, 10)
            }
            content
        }
        .onChange(of: pinClock, initial: true) { _, time in
            if time != nil { model.pins?.look(ifOlderThan: 30) }
        }
    }

    private var hasMac: Bool { model.prefs.watchesMac }
    private var page: AppModel.WatchPage { model.watchPage == .mac && !hasMac ? .list : model.watchPage }

    /// A return to the list should refresh stale pins even before the clock ticks again.
    private var pinClock: Date? {
        guard let desk = model.pins, model.isOpen, model.resumeAfterCrash == nil else { return nil }
        let list = model.watchPage == .list && !model.watchFilter.isActive && model.editingWatch == nil && model.notionList == nil
        return desk.picking != nil || list ? model.now : nil
    }

    @ViewBuilder private var content: some View {
        if let desk = model.pins, let server = desk.picking {
            PinPicker(model: model, desk: desk, server: server).id(server)
        } else if let id = model.notionList, let watch = model.store.watches.first(where: { $0.id == id }), case .notion(let picks) = watch.source {
            NotionList(model: model, watch: watch, picks: picks)
        } else if model.editingWatch != nil {
            WatchEditor(draft: Binding { model.editingWatch ?? WatchDraft(kind: .price) } set: { if model.editingWatch != nil { model.editingWatch = $0 } }, model: model)
        } else {
            VStack(spacing: 0) {
                WatchHeader(model: model, page: page, hasMac: hasMac)
                .padding(.horizontal, Theme.gutter).padding(.bottom, 12)
                if page != .mac, !model.prefs.usesBubble, !model.canNotify, !model.store.watches.isEmpty { NotificationsOff(model: model) }
                switch page { case .alerts: AlertList(model: model); case .mac: MacView(model: model, desk: model.mac); case .list: list }
            }
        }
    }

    @ViewBuilder private var list: some View {
        let store = model.store
        let shown = store.watches.filter { model.watchFilter.allows($0, labels: $0.labels, now: model.now, calendar: model.calendar) }
        if store.watches.isEmpty { templates } else {
            FilterBar(filter: $model.watchFilter, groups: Filter<WatchGroup>.groups(in: store.watches, now: model.now, calendar: model.calendar, keeping: model.watchFilter.group),
                      labels: Filter<WatchGroup>.labels(in: store.watches.map(\.labels)), total: store.watches.count)
            if shown.isEmpty { EmptyNote(title: "No matches", text: "Nothing fits these filters together.") }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if !model.watchFilter.isActive {
                            if let desk = model.pins, !desk.visible.isEmpty { PinsView(model: model, desk: desk) } else if model.pinServer != nil, model.prefs.offersPins { PinOffer(model: model) }
                        }
                        ForEach(shown) { WatchRow(watch: $0, model: model).id($0.id) }
                    }.padding(.horizontal, Theme.gutter).padding(.bottom, 56)
                }
                .onChange(of: model.findWatch, initial: true) {
                    guard let id = model.findWatch else { return }
                    scroll.scrollTo(id, anchor: .center)
                    model.findWatch = nil
                }
            }
        }
    }

    private var templates: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("What should Verso keep an eye on?").font(Theme.title)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(model.watchKinds) { kind in TemplateCard(kind: kind, tint: model.accent.color) { model.start(kind) } }
                }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 40)
        }
    }
}

/// The pages of Watch, and what can be done on the one that is open. All of it fits into the smallest window, with large numbers too:
/// first everything moves closer together, then the buttons become symbols.
struct WatchHeader: View {
    enum Fit: CaseIterable { case wide, close, symbols }
    let model: AppModel
    let page: AppModel.WatchPage
    let hasMac: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) { ForEach(Fit.allCases, id: \.self) { row($0) } }
    }

    func row(_ fit: Fit) -> some View {
        let alerts = model.alerts, unseen = model.count(of: .watch)
        var pages = [("Watching", model.store.watches.count, false), ("Alerts", unseen > 0 ? unseen : alerts.count, unseen > 0)]
        if hasMac { pages.append(("This Mac", 0, false)) }
        return HStack(spacing: 6) {
            PageSwitch(pages: pages, selected: page == .list ? 0 : page == .alerts ? 1 : 2, side: fit == .wide ? 12 : 6, key: model.key) { page in
                model.watchPage = page == 0 ? .list : page == 1 ? .alerts : .mac
                if page == 0 { model.continueWatch() }
            }
            Spacer(minLength: 0)
            if page == .alerts, !alerts.isEmpty {
                Button("Clear") { model.clearAlerts(Set(alerts.map(\.id))) }.buttonStyle(QuietButtonStyle(side: fit == .wide ? 12 : 9)).fixedSize()
            }
            if model.interruptedWatch != nil {
                Button(action: model.continueWatch) { label("Continue editing", "pencil", fit) }.buttonStyle(PrimaryButtonStyle(side: fit == .wide ? 14 : 9)).fixedSize()
                    .accessibilityLabel("Continue editing").help(fit == .symbols ? "Continue editing" : "")
            } else if page == .list || !hasMac { add(fit) }
        }
    }

    private func add(_ fit: Fit) -> some View {
        Menu {
            ForEach(model.watchKinds) { kind in
                Button { model.start(kind) } label: {
                    if let mark = Logo.image(kind.symbol, side: 15) { Image(nsImage: mark) } else { Image(systemName: kind.symbol) }
                    if let forge = kind.forge, model.pinServer(for: forge) != nil { Text(forge.menuTitle) } else { Text(kind.title) }
                }
            }
        } label: { label("Watch something", "plus", fit) }
            .menuStyle(.button).buttonStyle(PrimaryButtonStyle(side: fit == .wide ? 14 : 9)).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Watch something").help(fit == .symbols ? "Watch something" : "")
    }

    @ViewBuilder private func label(_ title: String, _ symbol: String, _ fit: Fit) -> some View {
        if fit == .symbols { Image(systemName: symbol) } else { Text(title).lineLimit(1) }
    }
}

struct TemplateCard: View {
    let kind: WatchDraft.Kind
    let tint: Color
    let action: () -> Void
    @State private var isHovering = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Symbol(kind.symbol, size: 16, weight: .medium).foregroundStyle(tint).frame(height: 22)
                Text(kind.title).font(Theme.strong).foregroundStyle(Theme.ink)
                Text(kind.example).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(isHovering ? Theme.hover : Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
    }
}

struct WatchRow: View {
    let watch: Watch
    let model: AppModel
    @State private var isHovering = false
    @State private var samples: [Double] = []
    @State private var isEditingLabels = false

    private var canCheck: Bool {
        model.resumeAfterCrash == nil && !watch.source.isInstant && !watch.paused && (model.engine.waits(watch) == nil || model.rest(watch.source) != nil)
    }

    private func pauseOrResume() { model.change(watch) { $0.paused.toggle() } }

    private var status: (color: Color, text: String) {
        if model.openingWatch == watch.id { return (Theme.ink2, "Opening…") }
        if model.changingWatches.contains(watch.id) { return (Theme.ink2, "Saving…") }
        if model.resumeAfterCrash != nil { return (Theme.ink3, "Not watching") }
        if watch.paused { return (Theme.ink3, "Paused") }
        if let back = model.rest(watch.source) { return (Theme.ink2, Self.rest(until: back, model: model)) }
        if let since = watch.state.offlineSince {
            let time = model.calendar.isDate(since, inSameDayAs: model.now) ? Due.clock(since, calendar: model.calendar) : since.formatted(date: .abbreviated, time: .shortened)
            return (Theme.warn, "Offline since \(time)")
        }
        if watch.rule == .outage, watch.state.holds == true { return (Theme.late, "Down: \(watch.state.problem ?? "not answering")") }
        if let problem = watch.state.problem, watch.state.failures > 0 { return (Theme.warn, problem) }
        if let muted = watch.mutedUntil, muted > model.now { return (Theme.ink3, "Muted until \(Self.when(muted, model))") }
        if let turn, watch.checkedAt != nil { return (Theme.ink3, Self.rest(until: turn, model: model)) }
        guard let checked = watch.checkedAt else { return (Theme.ink3, watch.source.isInstant ? "Waiting for something to happen" : "Checking for the first time…") }
        let ago = Self.ago(checked, now: model.now)
        return (Theme.good, watch.source.isInstant ? "Last change \(ago)" : "Checked \(ago)")
    }

    /// When it goes on, if it belongs to the other part of the day. Until then it says nothing here either.
    private var turn: Date? { model.opens(watch) }

    static func rest(until back: Date, model: AppModel) -> String {
        "Rests until \(when(back, model))"
    }

    private static func when(_ date: Date, _ model: AppModel) -> String {
        Due(date, hasTime: true, calendar: model.calendar).label(now: model.now, calendar: model.calendar).replacing(/^To(?=day|morrow)/, with: "to")
    }

    static func ago(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        return seconds < 60 ? "just now" : date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    var body: some View {
        let status = status
        HStack(alignment: .top, spacing: 10) {
            Symbol(watch.source.symbol, size: 13, weight: .medium).foregroundStyle(watch.paused ? Theme.ink3 : model.accent.color).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(watch.name).font(Theme.strong).lineLimit(1)
                    Spacer(minLength: 8)
                    if let value = model.value(of: watch) { Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).truncationMode(.tail).frame(maxWidth: 190, alignment: .trailing) }
                }
                Text(watch.summary).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(status.color).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(status.text).font(Theme.small).foregroundStyle(status.color == Theme.good ? Theme.ink3 : status.color).lineLimit(2)
                    Spacer(minLength: 8)
                    if samples.count > 2 { Sparkline(values: samples, tint: model.accent.color).frame(width: 84, height: 18) }
                }
                if !watch.labels.isEmpty { FlowLayout(spacing: 4) { ForEach(watch.labels, id: \.self) { LabelChip(label: $0) } } }
            }
        }
        .padding(12)
        .background(isHovering ? Theme.hover : Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .overlay(alignment: .bottomTrailing) {
            RowButtons(when: isHovering) {
                if canCheck { IconButton(symbol: "arrow.clockwise", name: "Check now") { model.checkNow(watch.id) } }
                if let server = watch.pinServer, let forge = watch.source.forge { IconButton(symbol: "pin", name: "\(forge.runs) of \(watch.name)…") { model.pickPipeline(server) } }
                IconButton(symbol: watch.paused ? "play" : "pause", name: watch.paused ? "Resume" : "Pause", action: pauseOrResume)
                IconButton(symbol: "number", name: "Labels") { isEditingLabels = true }
                MoreButton(name: "More for \(watch.name)") { menu }
            }
            .padding(6)
        }
        .onHover { isHovering = $0 }
        .rowMenu("More for \(watch.name)") { menu }
        .popover(isPresented: $isEditingLabels, arrowEdge: .bottom) {
            LabelEditor(labels: watch.labels, known: model.store.allLabels) { labels in model.change(watch) { $0.labels = labels } }
        }
        .onChange(of: watch.checkedAt, initial: true) { samples = watch.state.number == nil ? [] : model.store.samples(of: watch.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Edit", edit)
        .accessibilityAction(.default, open)
        .disabled(model.changingWatches.contains(watch.id))
    }

    private func edit() { model.openEditor(watch) }
    private func open() {
        if watch.source.isNotion { model.notionList = watch.id }
        else if let server = watch.pinServer { model.pickPipeline(server) }
        else { edit() }
    }

    @ViewBuilder private var menu: some View {
        if let server = watch.pinServer, let forge = watch.source.forge { Button("\(forge.runs)…") { model.pickPipeline(server) } }
        if watch.source.isNotion { Button("Open pages", action: open) }
        Button("Edit", action: edit).disabled(model.openingWatch != nil)
        if canCheck { Button("Check now") { model.checkNow(watch.id) } }
        Button(watch.paused ? "Resume" : "Pause", action: pauseOrResume)
        Button("Labels…") { isEditingLabels = true }
        if let link = watch.source.link, let url = URL(string: link) {
            Button(url.isFileURL ? "Show in Finder" : "Open") { if url.isFileURL { Outside.show([url]) } else { model.visit(url) } }
        }
        if let muted = watch.mutedUntil, muted > model.now { Button("Unmute") { model.change(watch) { $0.mutedUntil = nil } } } else {
            Button("Mute for 1 hour") { mute(3600) }
            Button("Mute for a day") { mute(86400) }
        }
        Divider()
        Button("Stop watching", role: .destructive) { model.delete(watch) }
    }

    private func mute(_ seconds: Double) {
        if model.change(watch, { $0.mutedUntil = .now.addingTimeInterval(seconds) }) { model.say("Still watching, but quietly") }
    }
}

/// The last measurements as a line, with the latest marked.
struct Sparkline: View {
    let values: [Double]
    let tint: Color
    var body: some View {
        Canvas { context, size in
            guard let low = values.min(), let high = values.max(), values.count > 1 else { return }
            let span = high - low
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: 1 + (size.width - 5) * CGFloat(i) / CGFloat(values.count - 1), y: 2 + (size.height - 4) * (span > 0 ? 1 - CGFloat((values[i] - low) / span) : 0.5))
            }
            var line = Path()
            line.move(to: point(0))
            for i in 1..<values.count { line.addLine(to: point(i)) }
            context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            let end = point(values.count - 1)
            context.fill(Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)), with: .color(tint))
        }
        .accessibilityLabel("Recent values, from \(WatchJudge.plain(values.min() ?? 0)) to \(WatchJudge.plain(values.max() ?? 0))")
    }
}

struct AlertList: View {
    let model: AppModel
    /// Which alerts were new when the page opened, so they stay marked while being read.
    @State private var fresh: Set<Int> = []

    var body: some View {
        let alerts = model.alerts
        if alerts.isEmpty { EmptyNote(title: "All quiet", text: "When a watch notices something, it shows up here with the details.") } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(alerts) { alert in AlertRow(alert: alert, isNew: fresh.contains(alert.id), model: model) }
                }
                .padding(.horizontal, Theme.gutter).padding(.bottom, 56)
            }
            // This page can also exist while the panel is closed, or be left open by somebody who has gone. Nobody has seen anything
            // then. `now` moves on while the panel is open, so this notices when they are back.
            .onChange(of: model.isOpen && model.now > .distantPast && model.actions.isAttended() ? alerts.filter { !$0.seen }.map(\.id) : [], initial: true) { _, new in
                guard !new.isEmpty else { return }
                fresh.formUnion(new)
                model.markAlertsSeen(Set(new))
            }
        }
    }
}

/// What an alert leaves to do. Each of them can be put on the board, once.
private struct TodoList: View {
    let alert: Alert
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(alert.todos.enumerated()), id: \.offset) { index, todo in
                HStack(alignment: .top, spacing: 4) {
                    if !model.prefs.isOn(.tasks) { EmptyView() }
                    else if todo.task == nil {
                        IconButton(symbol: "plus.circle", name: "Add “\(todo.text)” to your tasks", tint: todo.whose == .mine ? model.accent.color : Theme.ink2, size: 22) { model.addTasks(from: alert, [index]) }
                    } else {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.good).frame(width: 22, height: 22).accessibilityLabel("On your board")
                    }
                    Text("\(Text(todo.who.map { $0 + "  " } ?? "").foregroundStyle(Theme.ink3))\(Text(todo.text).foregroundStyle(todo.task == nil && todo.whose != .others ? Theme.ink : Theme.ink2))")
                        .font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                }
            }
        }
        .padding(.leading, -5)
    }
}

extension Alert {
    /// The to-dos of this kind that are not on the board yet, by their place in the list.
    func waiting(_ whose: Todo.Whose) -> [Int] { todos.indices.filter { todos[$0].whose == whose && todos[$0].task == nil } }
}

struct AlertRow: View {
    let alert: Alert
    let isNew: Bool
    let model: AppModel
    var tint: Color { switch alert.level { case .info: model.accent.color; case .good: Theme.good; case .warning: WatchJudge.isOnlyUnchecked(alert) ? Theme.warn : Theme.late } }
    private var level: (symbol: String, name: String) {
        switch alert.level {
        case .info: ("info.circle", "Information")
        case .good: ("checkmark.circle", "Good news")
        case .warning: ("exclamationmark.triangle", "Warning")
        }
    }
    var spoken: String { isNew ? "New, " + level.name : level.name }

    /// Earlier versions saved the same reason twice.
    var details: [Detail] { alert.details.filter { $0.label != "Reason" || !alert.body.hasPrefix($0.value) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: level.symbol + (isNew ? ".fill" : ""))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(tint).frame(width: 12)
                    .accessibilityLabel(spoken)
                Text(alert.title).font(Theme.strong).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(WatchRow.ago(alert.createdAt, now: model.now)).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 6) {
                if !alert.body.isEmpty { Text(alert.body).font(Theme.body).foregroundStyle(Theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if !details.isEmpty {
                    Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 3) {
                        ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                            GridRow {
                                Text(detail.label).foregroundStyle(Theme.ink3)
                                Text(detail.value).foregroundStyle(Theme.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .font(Theme.small)
                }
                let singlePage = alert.todos.count == 1 && alert.todos.first?.link != nil
                if !alert.todos.isEmpty, !singlePage || alert.todos.first?.task != nil { TodoList(alert: alert, model: model) }
                let mine = model.prefs.isOn(.tasks) ? alert.waiting(.mine) : [], place = model.destination(for: alert)
                if mine.count > 1 || place != nil {
                    HStack(spacing: 8) {
                        if mine.count == 1, singlePage { Button("Add my to-do") { model.addTasks(from: alert, mine) } }
                        if mine.count > 1 { Button("Add my \(mine.count) to-dos") { model.addTasks(from: alert, mine) } }
                        if let place { Button(AppModel.invitation(place)) { model.open(alert) } }
                    }
                    .buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.leading, 19)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isNew ? tint.opacity(0.6) : Theme.line))
        .accessibilityElement(children: .contain)
    }
}
