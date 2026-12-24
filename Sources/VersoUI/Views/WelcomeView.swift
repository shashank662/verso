import VersoCore
import SwiftUI

/// The first start, one small page at a time. Every answer is the setting itself and counts at once, so nothing is lost by leaving
/// in the middle, and Settings never says anything else.
struct WelcomeView: View {
    static let size = CGSize(width: 380, height: 320)
    let model: AppModel
    /// Told on the last page. After that there is no rest to speak of.
    let sawAll: () -> Void
    let close: () -> Void
    @State private var page = 0
    /// The only answer that waits until its page is left with Next: a look at it must not sign anybody up.
    @State private var startsAtLogin: Bool
    @State private var servers: [Forge: [String]] = [:]
    @State private var connecting: Set<WatchDraft.Kind> = []

    init(model: AppModel, isFirst: Bool, sawAll: @escaping () -> Void, close: @escaping () -> Void) {
        (self.model, self.sawAll, self.close) = (model, sawAll, close)
        // Suggested the first time. After that it is what it is.
        _startsAtLogin = State(initialValue: isFirst || model.startsAtLogin)
    }

    /// `leave` is for what has to wait until somebody presses Next.
    private struct Page { let title: String, view: AnyView; var leave: () -> Void = {} }

    /// In this order. Another one is a line here and a small view further down.
    private var pages: [Page] {
        [
            Page(title: "Who should I be?", view: AnyView(WhoPage(model: model))),
            Page(title: "How I fit in", view: AnyView(FitPage(model: model, startsAtLogin: $startsAtLogin)), leave: setLogin),
            Page(title: "What should I keep an eye on?", view: AnyView(EyePage(model: model, servers: servers, connecting: $connecting))),
            Page(title: "Birthdays and work", view: AnyView(CalendarRows(model: model))),
            Page(title: "Anything else?", view: AnyView(MorePage(model: model))),
            Page(title: "Good to know", view: AnyView(TipsPage(model: model))),
        ]
    }

    var body: some View {
        let pages = pages, isLast = page == pages.count - 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(pages[page].title).font(Theme.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if model.notesWaiting > 0 { Text("+\(model.notesWaiting)").font(Theme.small).foregroundStyle(Theme.ink3).help("\(model.notesWaiting) more to say afterwards") }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 16).padding(.bottom, 10)
            // Only scrolls once there is more than fits, for somebody with a lot of characters.
            ScrollView { pages[page].view.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.bottom, 8) }
                .scrollBounceBehavior(.basedOnSize).id(page)
            if let remark = model.remark { Banner(text: [remark.title, remark.text].filter { !$0.isEmpty }.joined(separator: ". "), tint: remark.tint ?? model.accent.color, close: { model.remark = nil }) }
            HStack(spacing: 8) {
                // Escape belongs to it, because macOS only passes that key on to a field that is being typed into. So it is there on
                // the last page as well, where there is nothing left to skip.
                Button("Skip", action: close).buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2).help("All of it is in Settings too").keyboardShortcut(.cancelAction)
                    .opacity(isLast ? 0 : 1).allowsHitTesting(!isLast).accessibilityHidden(isLast)
                Spacer(minLength: 0)
                Button("Back", action: back).buttonStyle(QuietButtonStyle()).keyboardShortcut("[", modifiers: .command)
                    .opacity(page == 0 ? 0 : 1).disabled(page == 0).accessibilityHidden(page == 0)
                // As wide on every page, or the one next to it would move.
                Button(action: next) { Text(isLast ? "Start" : "Next").frame(width: 34) }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .overlay { dots(pages.count) }
            .padding(.horizontal, Theme.gutter).frame(height: 54)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Theme.ink).font(Theme.body)
        .environment(\.accent, model.accent).tint(model.accent.color)
        // Looked up again on every page: somebody may have signed in meanwhile.
        .task(id: page) {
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
            CharacterPicker(model: model, isShort: true)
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
            SettingRow(title: "Who tells you", note: prefs.usesBubble ? "I say it, and wait until you answer." : "macOS asks for permission the first time.") {
                FilterChip(title: "Verso", isOn: prefs.usesBubble) { prefs.usesBubble = true }
                FilterChip(title: "macOS", isOn: !prefs.usesBubble) { prefs.usesBubble = false }
            }
            SettingRow(title: "Before you leave", note: "I ask about open tasks on workdays.") {
                if prefs.wrapsUp {
                    DatePicker("Time", selection: Binding { WrapUp.start(on: .now, minutes: prefs.wrapUpMinutes, calendar: model.calendar) } set: { date in
                        prefs.wrapUpMinutes = model.calendar.component(.hour, from: date) * 60 + model.calendar.component(.minute, from: date)
                    }, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field).fixedSize()
                }
                Toggle("Before you leave", isOn: $prefs.wrapsUp).labelsHidden().toggleStyle(SwitchStyle())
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
                    Task { await model.connect(kind); connecting.remove(kind) }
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
            SettingRow(title: "Ask assistants", note: here.isEmpty ? "Claude, ChatGPT, Antigravity and T3 Code can be asked from here once they are on this Mac." : "\(here.formatted(.list(type: .and))), without opening \(here.count == 1 ? "it" : "them").") {
                if !here.isEmpty { Toggle("Ask assistants", isOn: $prefs.asks).labelsHidden().toggleStyle(SwitchStyle()) }
            }
            SettingRow(title: "I lead a team", note: "Tasks can say who is on them.") { Toggle("I lead a team", isOn: $model.hasPeople).labelsHidden().toggleStyle(SwitchStyle()) }
            SettingRow(title: "On your iPhone", note: model.phone.isOn ? "I tell you there while you’re away." : "I can tell you there while you’re away. It takes the app Pushover.") {
                if model.phone.isOn { Text("Connected").font(Theme.small).foregroundStyle(Theme.good) } else { Button("Set up…") { model.setUpPhone() }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Set up the iPhone") }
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
            tip("square.and.pencil") { Text(capture) }
            tip("character.cursor.ibeam") {
                Text("Typing is enough:")
                FlowLayout(spacing: 5) {
                    ForEach(["call mom tomorrow at 6", "#label", "!high"], id: \.self) { Text($0).font(Theme.code).padding(.horizontal, 7).frame(height: 20).background(Theme.hover, in: .rect(cornerRadius: 5)) }
                }
            }
        }
        .padding(.top, 4)
    }

    /// With the shortcut as it is right now. Another app may have it already.
    private var capture: String {
        guard let keys = model.prefs.shortcuts[Shortcut.Action.capture.rawValue]?.label else { return "With a shortcut from Settings you can write something down in any app." }
        return model.refusedShortcuts.contains(.capture) ? "\(keys) is in use by another app. With one of your own from Settings you can write something down anywhere." : "\(keys) writes something down from any app."
    }

    private func tip(_ symbol: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(model.accent.color).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6, content: content).fixedSize(horizontal: false, vertical: true)
        }
    }
}
