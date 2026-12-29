import VersoCore
import SwiftUI

/// The first start, one small page at a time. Every answer is the setting itself and counts at once, so nothing is lost by leaving
/// in the middle, and Settings never says anything else.
struct WelcomeView: View {
    static let size = CGSize(width: 380, height: 340)
    let model: AppModel, isFirst: Bool
    /// Told on the last page. After that there is no rest to speak of.
    let sawAll: () -> Void
    let close: () -> Void
    @State private var page = 0
    /// The only answer that waits until its page is left with Next: a look at it must not sign anybody up.
    @State private var startsAtLogin: Bool
    @State private var servers: [Forge: [String]] = [:]
    @State private var connecting: Set<WatchDraft.Kind> = []

    init(model: AppModel, isFirst: Bool, sawAll: @escaping () -> Void, close: @escaping () -> Void) {
        (self.model, self.isFirst, self.sawAll, self.close) = (model, isFirst, sawAll, close)
        // Suggested the first time. After that it is what it is.
        _startsAtLogin = State(initialValue: isFirst || model.startsAtLogin)
    }

    /// `leave` is for what has to wait until somebody presses Next.
    private struct Page { let title: String, view: AnyView; var leave: () -> Void = {}; var looksForServers = false }

    /// In this order. Another one is a line here and a small view further down.
    private var pages: [Page] {
        var pages = [
            Page(title: "Who should I be?", view: AnyView(WhoPage(model: model))),
            Page(title: "How I fit in", view: AnyView(FitPage(model: model, startsAtLogin: $startsAtLogin)), leave: setLogin),
            Page(title: "What do you want Verso for?", view: AnyView(FeatureRows(model: model, setup: true))),
        ]
        if model.prefs.isOn(.watch) {
            pages.append(Page(title: "What should I keep an eye on?", view: AnyView(EyePage(model: model, servers: servers, connecting: $connecting)), looksForServers: true))
        }
        if model.prefs.isOn(.calendar) { pages.append(Page(title: "Your calendars", view: AnyView(CalendarRows(model: model)))) }
        if model.hasPhoneNews || model.prefs.isOn(.tasks) || model.prefs.isOn(.ask) {
            pages.append(Page(title: "Anything else?", view: AnyView(MorePage(model: model))))
        }
        pages.append(Page(title: "Good to know", view: AnyView(TipsPage(model: model))))
        return pages
    }

    var body: some View {
        let pages = pages, page = min(self.page, pages.count - 1), isLast = page == pages.count - 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                if page > 0 { BackButton(action: back) }
                Text(pages[page].title).font(Theme.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if page == 0, isFirst, !model.backups.isRestoring { Button("Restore a backup…") { RestoreRows.choose(model) }.buttonStyle(.plain).font(Theme.small).foregroundStyle(Theme.ink2).help("If you had Verso on another Mac") }
                if model.notesWaiting > 0 { Text("+\(model.notesWaiting)").font(Theme.small).foregroundStyle(Theme.ink3).help("\(model.notesWaiting) more to say afterwards") }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 16).padding(.bottom, 10)
            // Only scrolls once there is more than fits, for somebody with a lot of characters.
            ScrollView { pages[page].view.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.bottom, 8) }
                .scrollBounceBehavior(.basedOnSize).id(page)
            FeatureConfirmation(model: model)
            if let remark = model.remark { Banner(text: [remark.title, remark.text].filter { !$0.isEmpty }.joined(separator: ". "), tint: remark.tint ?? model.accent.color, close: { model.remark = nil }) }
            HStack(spacing: 8) {
                // Escape belongs to it, because macOS only passes that key on to a field that is being typed into. So it is there on
                // the last page as well, where there is nothing left to skip.
                Button("Skip", action: close).buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2).help("You can set this up later in Settings and Watch").keyboardShortcut(.cancelAction)
                    .opacity(isLast ? 0 : 1).allowsHitTesting(!isLast).accessibilityHidden(isLast)
                Spacer(minLength: 0)
                // As wide on every page, or the one next to it would move.
                Button(action: next) { Text(isLast ? "Start" : "Next").frame(width: 34) }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .overlay { dots(pages.count) }
            .padding(.horizontal, Theme.gutter).frame(height: 54)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent).tint(model.accent.color)
        // Look again on each visit. Somebody may have signed in meanwhile.
        .task(id: page) {
            guard pages[page].looksForServers else { return }
            servers = await Task.detached { [glab = model.glab.servers, gh = model.gh.servers] in
                [Forge.gitlab: glab(), .github: gh()]
            }.value
        }
    }

    private func dots(_ count: Int) -> some View {
        HStack(spacing: 6) { ForEach(0..<count, id: \.self) { Circle().fill($0 == page ? model.accent.color : Theme.ink3.opacity(0.35)).frame(width: 6, height: 6) } }
            .allowsHitTesting(false).accessibilityElement().accessibilityLabel("Page \(page + 1) of \(count)").accessibilityAddTraits(.isStaticText)
    }

    private func next() {
        model.remark = nil
        guard pages.indices.contains(page) else { close(); return }
        pages[page].leave()
        guard page + 1 < pages.count else { close(); return }
        page += 1
        if page + 1 == pages.count { sawAll() }
    }

    private func back() {
        guard page > 0 else { return }
        model.remark = nil
        page -= 1
    }

    private func setLogin() {
        guard startsAtLogin != model.startsAtLogin else { return }
        do { try model.startAtLogin(startsAtLogin) } catch {
            // No reason to be stuck here.
            model.remark = SpeechNote(title: "I can’t start at login", text: "\(error.localizedDescription) You can try again in Settings.", mood: .warn)
        }
        startsAtLogin = model.startsAtLogin
    }
}

// MARK: The pages

private struct WhoPage: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Hi, I’m Verso. I keep your ideas and tasks one click away.").font(Theme.small).foregroundStyle(Theme.ink2)
            RestoreRows(model: model, isShort: true)
            CharacterPicker(model: model, isShort: true)
            Text("Theme").font(Theme.strong)
            ThemeChoices(model: model)
        }
    }
}

/// What somebody would look for in Settings on the first day.
private struct FitPage: View {
    let model: AppModel
    @Binding var startsAtLogin: Bool

    var body: some View {
        @Bindable var prefs = model.prefs
        VStack(alignment: .leading, spacing: 11) {
            SettingRow(title: "Start at login") { Toggle("Start at login", isOn: $startsAtLogin).labelsHidden().toggleStyle(SwitchStyle()) }
            LevelRow(title: "Size", name: "Icon size", range: Preferences.sizes, value: { prefs.iconSize }, set: { prefs.iconSize = $0 }, says: { "\(Int($0.rounded()))" })
            // Permission is asked for when there is something to notify about, and not now.
            if model.hasAlerts {
                SettingRow(title: "Who tells you", note: prefs.usesBubble ? "I say it, and wait until you answer." : "macOS asks for permission the first time.") {
                    FilterChip(title: "Verso", isOn: prefs.usesBubble) { prefs.usesBubble = true }
                    FilterChip(title: SettingWords.macOS, isOn: !prefs.usesBubble) { prefs.usesBubble = false }
                }
            }
            if model.hasPlans {
                SettingRow(title: "Before you leave", note: prefs.isOn(.tasks) ? "I ask about open tasks on workdays." : "I ask about open reminders on workdays.") {
                    if prefs.wrapsUp {
                        DayTime(name: "Time", minutes: $prefs.wrapUpMinutes, calendar: model.calendar)
                    }
                    Toggle("Before you leave", isOn: $prefs.wrapsUp).labelsHidden().toggleStyle(SwitchStyle())
                }
            }
        }
    }
}

/// Only what is on this Mac already and takes one click. Everything else has to be filled in, and has its place under Watch.
private struct EyePage: View {
    let model: AppModel
    let servers: [Forge: [String]]
    @Binding var connecting: Set<WatchDraft.Kind>

    var body: some View {
        let kinds = model.watchKinds, offers = kinds.filter { $0 == .wispr || $0.forge.flatMap { servers[$0] }?.isEmpty == false }
        VStack(alignment: .leading, spacing: 10) {
            ForEach(offers) { kind in
                if let forge = kind.forge, let hosts = servers[forge] {
                    let what = forge == .github ? "Your workflows and reviews" : "Your pipelines and to-dos"
                    offer(kind, "\(what), with \(forge.tool)’s sign-in for \(hosts.joined(separator: " and ")).")
                } else { offer(kind, "Your to-dos once a meeting’s notes are ready. Read on this Mac.") }
            }
            Text(offers.isEmpty ? "Whatever you like. Add it under Watch, at any time:" : "Anything else can be added under Watch, at any time.").font(Theme.small).foregroundStyle(Theme.ink2)
            if offers.isEmpty {
                FlowLayout(spacing: 9) {
                    ForEach(kinds) { kind in HStack(spacing: 4) { Image(systemName: kind.symbol).font(.system(size: 9.5)).foregroundStyle(Theme.ink3); Text(kind.title) }.font(Theme.small).foregroundStyle(Theme.ink2) }
                }
            }
        }
    }

    private func offer(_ kind: WatchDraft.Kind, _ about: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: kind.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(model.accent.color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(Theme.strong)
                Text(about).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if model.store.watches.contains(where: { !$0.paused && WatchDraft($0, headers: [:]).kind == kind }) {
                HStack(spacing: 4) { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)); Text("Connected") }.font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.good)
                    .accessibilityElement().accessibilityLabel("\(kind.title) is connected").accessibilityAddTraits(.isStaticText)
            } else {
                let isAsking = connecting.contains(kind)
                Button(isAsking ? "Connecting…" : "Connect") {
                    connecting.insert(kind)
                    // Goes on when the page is turned.
                    Task { await model.actions.connect(kind); connecting.remove(kind) }
                }
                .buttonStyle(QuietButtonStyle()).disabled(isAsking).accessibilityLabel("\(isAsking ? "Connecting" : "Connect") \(kind.title)")
            }
        }
        .padding(11).background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
    }
}

/// What not everybody needs.
private struct MorePage: View {
    let model: AppModel

    var body: some View {
        @Bindable var prefs = model.prefs
        @Bindable var model = model
        let here = model.ask.assistants.map(\.title)
        VStack(alignment: .leading, spacing: 13) {
            if prefs.isOn(.ask) {
                SettingRow(title: "Ask assistants", note: here.isEmpty ? "\(Assistant.allCases.map(\.title).formatted(.list(type: .and))) can be asked from here once they are on this Mac." : "\(here.formatted(.list(type: .and))), without opening \(here.count == 1 ? "it" : "them").") { EmptyView() }
            }
            if prefs.isOn(.tasks) {
                SettingRow(title: SettingWords.people, note: SettingWords.leads) { Toggle(SettingWords.people, isOn: $model.hasPeople).labelsHidden().toggleStyle(SwitchStyle()) }
            }
            if model.hasPhoneNews {
                SettingRow(title: "On your iPhone", note: model.phone.isOn ? "I tell you there while you’re away." : "I can tell you there while you’re away. It takes the app Pushover.") {
                    if model.phone.isOn { Text("Connected").font(Theme.small).foregroundStyle(Theme.good) } else { Button("Set up…") { model.actions.setUpPhone() }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Set up the iPhone") }
                }
            }
        }
    }
}

private struct TipsPage: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            tip("hand.draw") { Text("Drag me anywhere, on any display.") }
            tip("cursorarrow.click") { Text("Click me to open. Right-click for shortcuts.") }
            if model.uses(.capture) { tip("square.and.pencil") { Text(capture) } }
            if model.hasPlans {
                tip("character.cursor.ibeam") {
                    Text("Typing is enough:")
                    FlowLayout(spacing: 5) {
                        ForEach(["call mom tomorrow at 6", "#label", "!high"], id: \.self) { Text($0).font(Theme.code).padding(.horizontal, 7).frame(height: 20).background(Theme.hover, in: .rect(cornerRadius: 5)) }
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    /// With the shortcut as it is right now. Another app may have it already.
    private var capture: String {
        guard let keys = model.prefs.shortcuts[Shortcut.Action.capture.rawValue]?.label else { return "With a shortcut from Settings you can write something down in any app." }
        return model.refusedShortcuts.contains(.capture) ? "\(keys) isn’t available. Choose another shortcut in Settings." : "\(keys) writes something down from any app."
    }

    private func tip(_ symbol: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(model.accent.color).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6, content: content).fixedSize(horizontal: false, vertical: true)
        }
    }
}
