import VersoCore
import SwiftUI

enum SettingWords {
    static let macOS = "macOS"
    static let people = "Tasks have a person", leads = "For leads: who is on it."
}

struct SettingsView: View {
    @Bindable var model: AppModel
    var languages: [Locale] = []
    /// What a search has found. Only that is shown then.
    let found: SettingsFound?
    /// Results are shown in its place.
    let isCovered: Bool
    @State private var hasCommand = CommandTool.isInstalled
    @State private var isDropping = false
    @State private var showsAssistants = false
    var access = RowAccess()
    private var animationColumns: [GridItem] { [GridItem(.adaptive(minimum: access.usesMenu ? 172 : 126), spacing: 8)] }
    /// Somebody came for the iPhone, so that goes first this time. Scrolling there would not last: how long this page is only turns
    /// out while it is being built.
    @State private var isAboutPhone: Bool

    init(model: AppModel, languages: [Locale] = [], found: SettingsFound? = nil, isCovered: Bool = false) {
        (_model, self.languages, self.found, self.isCovered) = (Bindable(model), languages, found, isCovered)
        _isAboutPhone = State(initialValue: found == nil && model.phone.isLookedFor)
    }

    func dropIcon(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: \.isFileURL) else { return false }
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { model.actions.learnMoves(url) }
        else { model.actions.useIcon(url) }
        return true
    }

    var body: some View {
        @Bindable var prefs = model.prefs
        ScrollViewReader { page in ScrollView {
            // Lazy, so that opening it builds what fits on the screen and not all of it.
            LazyVStack(alignment: .leading, spacing: 24) {
                if isAboutPhone, model.hasPhoneNews { section("iPhone") { PhoneRows(phone: model.phone, focusRequest: model.focusRequest).setting("Alerts on your iPhone") } }
                section("Features") { FeatureRows(model: model).setting(Feature.allCases.map(\.title)) }
                section("Character") {
                    CharacterPicker(model: model).setting("Character")
                }
                section("Icon") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(prefs.iconFile == nil ? "The built-in spider" : "The picture of \(prefs.persona.name)").font(Theme.strong)
                            Text("Drop a GIF, WebP, APNG or any picture here or straight onto the icon. A folder of sheets works too.").font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Button("Choose…") { model.actions.chooseIcon() }.buttonStyle(QuietButtonStyle())
                    }
                    .padding(12).background(isDropping ? model.accent.color.opacity(Contrast.labelTint) : Theme.raised, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isDropping ? model.accent.color : Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .dropDestination(for: URL.self) { urls, _ in dropIcon(urls) } isTargeted: { isDropping = $0 }
                    .setting("Picture")
                    if prefs.iconFile != nil {
                        row("Background") {
                            FilterChip(title: "Keep", isOn: prefs.iconBackground == .keep) { prefs.iconBackground = .keep }
                            FilterChip(title: "Remove", isOn: prefs.iconBackground == .remove) { prefs.iconBackground = .remove }
                            FilterChip(title: "Circle", isOn: prefs.iconBackground == .circle) { prefs.iconBackground = .circle }
                        }
                        row(prefs.persona.fromSheet ? "Looks into the screen" : "Direction", note: "Drawn facing the other way? Turn it around.") {
                            if prefs.persona.fromSheet {
                                Toggle("Looks into the screen", isOn: $prefs.looksInward).labelsHidden().toggleStyle(SwitchStyle())
                            }
                            Button("Turn around") { prefs.persona.isReversed = !(prefs.persona.isReversed ?? false) }.buttonStyle(QuietButtonStyle())
                        }
                        .setting("Direction")
                        row("Finish") {
                            FilterChip(title: "As it is", isOn: !prefs.isCartoon) { prefs.isCartoon = false }
                            FilterChip(title: "Cartoon", isOn: prefs.isCartoon) { prefs.isCartoon = true }
                        }
                    }
                    LevelRow(title: "Size", name: "Icon size", range: Preferences.sizes, value: { prefs.iconSize }, set: { prefs.iconSize = $0 }, says: { "\(Int($0.rounded()))" })
                    LevelRow(title: "Opacity", name: "Icon opacity", range: Preferences.opacities, value: { prefs.iconOpacity }, set: { prefs.iconOpacity = $0 }, note: { _ in "Always solid while you point at it." })
                    row("Movement", note: "It always holds still in Low Power Mode and when the screen is off.") {
                        FilterChip(title: "Always", isOn: prefs.motion == .always) { prefs.motion = .always }
                        FilterChip(title: "When I point at it", isOn: prefs.motion == .hover) { prefs.motion = .hover }
                        FilterChip(title: "Never", isOn: prefs.motion == .never) { prefs.motion = .never }
                    }
                    if SkyLight.shared != nil {
                        row("On the lock screen", note: "Only the figure. Nothing you wrote down, and nothing that came in.") {
                            Toggle("On the lock screen", isOn: $prefs.staysWhenLocked).labelsHidden().toggleStyle(SwitchStyle())
                        }
                    }
                }
                section("Animations") {
                    Text("Give each occasion its own. Drop a sprite sheet on plain green, a GIF or a picture on a slot. An image generator such as Gemini can draw the sheets: each slot has a button that copies its prompt.")
                        .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                        .setting("Animations")
                    HStack(spacing: 8) {
                        Button("Copy one prompt for all of them") { model.copy(Pose.promptForAll) }.buttonStyle(QuietButtonStyle())
                        if !prefs.poses.isEmpty {
                            Button("Remove all") { model.actions.removeAnimations() }.buttonStyle(QuietButtonStyle(tint: Theme.late)).disabled(model.isDressing)
                        }
                    }
                    .setting("Animations")
                    ForEach(animations, id: \.0) { group in
                        Text(group.0).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2).setting(group.1.map(\.title))
                        LazyVGrid(columns: animationColumns, spacing: 8) { ForEach(group.1) { PoseSlot(pose: $0, model: model).setting($0.title) } }.setting(group.1.map(\.title))
                    }
                }
                section("Special days") {
                    row("Celebrate them", note: "A greeting on the day, and an outfit from three days before. Off means none of it.") {
                        Toggle("Celebrate special days", isOn: $prefs.celebrates).labelsHidden().toggleStyle(SwitchStyle())
                    }
                    if prefs.celebrates {
                        row("Dress up", note: "Without it, there is only the greeting.") {
                            Toggle("Dress up", isOn: $prefs.dressesUp).labelsHidden().toggleStyle(SwitchStyle())
                        }
                        Text(access.usesMenu ? "Choose a day to see it now. Use its menu to skip it." : "Click a day to see it now. Right-click the ones you don’t celebrate.").font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true).setting("Which days")
                        LazyVGrid(columns: animationColumns, spacing: 8) { ForEach(Festival.allCases.filter { !prefs.skippedDays.contains($0.rawValue) }) { PoseSlot(pose: $0.pose, model: model, festival: $0) } }.setting("Which days")
                        Button("Copy one prompt for all resting states") { model.copy(Pose.allResting) }.buttonStyle(QuietButtonStyle()).setting("Which days")
                        if !prefs.skippedDays.isEmpty {
                            FlowLayout(spacing: 6) { ForEach(Festival.allCases.filter { prefs.skippedDays.contains($0.rawValue) }) { day in Button("Add \(day.title)") { prefs.skippedDays.remove(day.rawValue) }.buttonStyle(QuietButtonStyle(tint: Theme.ink3)) } }.setting("Which days")
                        }
                    }
                }
                section("Theme") {
                    ThemeChoices(model: model).setting("Colours")
                    let chosen = model.palette
                    Text(chosen.credit.map { "\(chosen.note) \($0)." } ?? chosen.note)
                        .font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                        .setting("Colours")
                    row("Light or dark") {
                        FilterChip(title: "Follow macOS", isOn: prefs.appearance == .system) { prefs.appearance = .system }
                        FilterChip(title: "Light", isOn: prefs.appearance == .light) { prefs.appearance = .light }
                        FilterChip(title: "Dark", isOn: prefs.appearance == .dark) { prefs.appearance = .dark }
                    }
                    GlassRows(prefs: prefs)
                    if prefs.theme != .character, prefs.iconFile != nil {
                        row("Highlight colour") {
                            FilterChip(title: "From the theme", isOn: !prefs.accentFromIcon) { prefs.accentFromIcon = false }
                            FilterChip(title: "From my icon", isOn: prefs.accentFromIcon) { prefs.accentFromIcon = true }
                        }
                    }
                }
                if prefs.isOn(.ask) {
                    section("Assistants") {
                        Text("Questions go through the tools signed in on this Mac.").font(Theme.small).foregroundStyle(Theme.ink2).aboutSettings()
                        VStack(spacing: 12) {
                            ForEach(Assistant.allCases) { who in
                                let (status, tint, note) = assistant(who)
                                row(who.title, note: note) { Text(status).font(Theme.small).foregroundStyle(tint).fixedSize() }
                            }
                        }
                        .onScrollVisibilityChange(threshold: 0.01) { (showsAssistants, model.ask.showsAssistants) = ($0, $0) }
                        .onDisappear { model.ask.showsAssistants = false }
                        .setting(Assistant.allCases.map(\.title))
                        if model.ask.assistants.contains(.claude) {
                            row("Claude model", note: "For questions and prompts in Verso. The larger it is, the faster it uses up your plan.") {
                                Picker("Claude model", selection: $prefs.claudeModel) { ForEach(ClaudeModel.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                            }
                        }
                        row("Sessions on this Mac", note: "Ask lists what you began in Claude Code, Codex and T3 Code. Verso looks once a day and saves none of it.") {
                            Toggle("Sessions on this Mac", isOn: Binding { prefs.findsSessions } set: { model.ask.sessions.turn(on: $0) }).labelsHidden().toggleStyle(SwitchStyle())
                        }
                    }
                }
                if prefs.isOn(.notebook) { section("Notebook") { NotebookSettings(desk: model.notebook) } }
                section("Shortcuts that work in every app") {
                    ForEach(Shortcut.Action.allCases.filter(model.uses), id: \.self) { action in
                        row(action.title, note: model.shortcutNote(for: action)) { ShortcutField(model: model, action: action) }
                    }
                }
                if model.hasAlerts || model.hasPlans {
                    section(prefs.isOn(.reminders) ? "Alerts and reminders" : "Alerts") {
                        row("Who tells you", note: prefs.usesBubble ? "Drag a bubble to move it. Double-click its title to reset. Flick to dismiss." : model.canNotify ? "In the top right corner, also while Verso isn’t running." : nil) {
                            FilterChip(title: "Verso", isOn: prefs.usesBubble) { prefs.usesBubble = true }
                            FilterChip(title: SettingWords.macOS, isOn: !prefs.usesBubble) { prefs.usesBubble = false; model.actions.askToNotify() }
                        }
                        if prefs.usesBubble {
                            row("Also while locked", note: "As a notification on the lock screen, until you unlock. System Settings decides whether the words show there.") {
                                Toggle("Also while locked", isOn: $prefs.tellsWhenLocked).labelsHidden().toggleStyle(SwitchStyle())
                                    .onChange(of: prefs.tellsWhenLocked) { _, on in if on { model.actions.askToNotify() } }
                            }
                        }
                        if !prefs.usesBubble || prefs.tellsWhenLocked, !model.canNotify {
                            HStack { Text("Notifications are turned off for Verso in macOS.").font(Theme.small).foregroundStyle(Theme.late); Spacer(); Button("Open System Settings") { SystemSettings.open(.notifications) }.buttonStyle(QuietButtonStyle()) }
                                .setting("Who tells you")
                        }
                        row("Sound") { Toggle("Sound", isOn: $prefs.hasSound).labelsHidden().toggleStyle(SwitchStyle()) }
                    }
                }
                if prefs.isOn(.watch) {
                    section("Watch") {
                        row("This Mac", note: "What slows it down, now and in the last six hours. Verso looks once a minute, and keeps it in memory only.") {
                            Toggle("This Mac", isOn: $prefs.watchesMac).labelsHidden().toggleStyle(SwitchStyle())
                        }
                    }
                }
                if prefs.isOn(.tasks) {
                    section("Tasks") {
                        row(SettingWords.people, note: SettingWords.leads) { Toggle(SettingWords.people, isOn: $model.hasPeople).labelsHidden().toggleStyle(SwitchStyle()) }
                    }
                }
                if model.usesWorkHours {
                    section(model.hoursSection) {
                        if prefs.isOn(.calendar) { CalendarRows(model: model).setting(CalendarRows.settings) }
                        else { WorkHours(model: model); DaysOffRows(model: model).setting(DaysOffRows.settings) }
                    }
                }
                if !isAboutPhone, model.hasPhoneNews { section("iPhone") { PhoneRows(phone: model.phone, focusRequest: model.focusRequest).setting("Alerts on your iPhone") } }
                if model.hasPlans {
                    section("Before you leave") {
                        row(model.wrapQuestion, note: leavingNote) {
                            if prefs.wrapsUp {
                                DayTime(name: "Time", minutes: $prefs.wrapUpMinutes, calendar: model.calendar)
                            }
                            Toggle(model.wrapQuestion, isOn: $prefs.wrapsUp).labelsHidden().toggleStyle(SwitchStyle())
                        }
                        .setting("Ask me to close out my tasks")
                        if prefs.wrapsUp {
                            row("Also when nothing is open", note: "A reminder to log out on every working day.") {
                                Toggle("Also when nothing is open", isOn: $prefs.wrapsUpEveryDay).labelsHidden().toggleStyle(SwitchStyle())
                            }
                        }
                    }
                }
                if prefs.isOn(.ideas) {
                    section("Voice notes") {
                        row("Turn speech into text", note: "Done on this Mac. Recordings are never sent anywhere.") { Toggle("Turn speech into text", isOn: $prefs.transcribes).labelsHidden().toggleStyle(SwitchStyle()) }
                        if prefs.transcribes, !languages.isEmpty {
                            row("Language") {
                                Picker("Language", selection: $prefs.language) {
                                    if !languages.contains(where: { $0.identifier == prefs.language }) { Text(Transcriber.name(Locale(identifier: prefs.language))).tag(prefs.language) }
                                    ForEach(languages, id: \.identifier) { Text(Transcriber.name($0)).tag($0.identifier) }
                                }
                                .labelsHidden().fixedSize()
                            }
                        }
                    }
                }
                section("Backup") { BackupRows(model: model) { if !isCovered { page.scrollTo($0, anchor: .bottom) } } }
                section("Verso") {
                    row("Start at login", note: "From your next login, macOS restarts Verso if it crashes.") {
                        Toggle("Start at login", isOn: Binding { model.startsAtLogin } set: { on in
                            do { try model.startAtLogin(on) } catch { model.say("That didn’t work. \(error.localizedDescription)") }
                        })
                        .labelsHidden().toggleStyle(SwitchStyle())
                    }
                    row("First steps", note: "The few questions from the first start.") { Button("Set up again") { model.actions.setUp() }.buttonStyle(QuietButtonStyle()) }
                    row("Terminal command", note: "Lets scripts send alerts, ideas, tasks and reminders. Try: verso help") {
                        Button(hasCommand ? "Remove" : "Install verso") {
                            if hasCommand { CommandTool.remove() } else {
                                do { model.say("Installed as \(try CommandTool.install().path)") } catch { model.say((error as? CheckProblem)?.message ?? error.localizedDescription) }
                            }
                            hasCommand = CommandTool.isInstalled
                        }
                        .buttonStyle(QuietButtonStyle())
                    }
                    row("Your data", note: dataNote) {
                        Button("Show in Finder") { Outside.show([model.store.home.database]) }.buttonStyle(QuietButtonStyle())
                    }
                    VaultRows(model: model) { if !isCovered { page.scrollTo(VaultRows.card, anchor: .bottom) } }
                        // A restore swaps everything, and what was just chosen here with it.
                        .disabled(model.backups.isRestoring)
                        .setting("Encrypt my data")
                    HStack {
                        Text(Self.version).font(Theme.small).foregroundStyle(Theme.ink3)
                        Spacer()
                        if let newer = model.updates.newer { Button("Download \(newer.number)") { model.visit(newer.page) }.buttonStyle(QuietButtonStyle(tint: Theme.good)) }
                        Button("Quit Verso", action: model.actions.quitByHand).buttonStyle(QuietButtonStyle())
                    }
                    .setting("Version")
                }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 2).padding(.bottom, 40)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .id(Self.top)
        }
        // Other words, other results. They start at the top.
        .onChange(of: found?.text) { page.scrollTo(Self.top, anchor: .top) }
        }
        .onChange(of: isCovered) {
            guard !isCovered else { return }
            // Either may have changed among the results. They have only now gone, so this waits for their goodbye.
            hasCommand = CommandTool.isInstalled
            Task { model.ask.showsAssistants = showsAssistants }
        }
    }
    private static let top = "top"

    /// Only a disk image counts its builds, so that somebody who was given one can say which it is.
    private static let version: String = {
        func entry(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        let build = entry("CFBundleVersion") ?? "1"
        return "Version \(entry("CFBundleShortVersionString") ?? "1.0")" + (build == "1" ? "" : " (\(build))")
    }()

    private var animations: [(String, [Pose])] {
        let groups = [("Big moments", Pose.moves), ("Everyday", Pose.everyday), ("Any alert", Pose.alerts), ("By kind of watch", Pose.watches)].map { ($0.0, $0.1.filter(model.uses)) }
        return groups.filter { !$0.1.isEmpty }
    }

    private var leavingNote: String {
        let days = "Monday to Friday, unless you have the day or afternoon off."
        if model.prefs.usesBubble, model.prefs.tellsWhenLocked { return days + " It lights up a dark screen and waits on the lock screen until you answer." }
        return days + (model.prefs.wrapsUpEveryDay ? " Skipped when your Mac is asleep or locked." : " Skipped when nothing is open or your Mac is asleep or locked.")
    }

    private var dataNote: String {
        let here = model.prefs.isOn(.ideas) ? "This Mac keeps your recordings and daily database backups. " : "This Mac keeps daily database backups. "
        switch (model.phone.isOn, model.ask.isAvailable) {
        case (false, false): return here + "Nothing is uploaded."
        case (true, false): return here + "Messages to your iPhone are encrypted."
        case (false, true): return here + "Ask sends your chat to your chosen assistant."
        case (true, true): return here + "Messages to your iPhone are encrypted, and Ask sends your chat to your chosen assistant."
        }
    }

    private func assistant(_ who: Assistant) -> (String, Color, String) {
        guard model.ask.assistants.contains(who) else { return ("Not on this Mac", Theme.ink3, who.whereToGet) }
        if model.ask.signedOut.contains(who) { return ("Sign in first", Theme.warn, who.howToSignIn) }
        return ("Ready", Theme.good, who == .t3code ? "Threads work in your real projects, as if you had started them there." : "Can’t see your files.")
    }

    /// Its settings, or those that fit what was typed. `SettingsList` has to know both, the section and each of its rows.
    @ViewBuilder private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        let part = found.map { FoundPart(title: title, ranks: $0.ranks[title] ?? [:], offers: $0.offers) }
        // A test wants to hear of a section that nobody has listed.
        if part?.ranks.isEmpty != true || SettingsList.drawn != nil {
            SettingStack(title: title, content: content).environment(\.foundPart, part)
        }
    }

    private func row(_ title: String, note: String? = nil, @ViewBuilder _ control: () -> some View) -> some View { SettingRow(title: title, note: note) { control() } }
}

/// The spider and whoever has moved in with a folder of sheets.
struct CharacterPicker: View {
    let model: AppModel
    /// While somebody is setting up, it is only about choosing.
    var isShort = false
    @State private var renaming: String?
    @State private var newName = ""
    var access = RowAccess()

    var body: some View {
        let prefs = model.prefs, here = prefs.persona.name
        let menus = access.usesMenu && !isShort
        LazyVGrid(columns: [GridItem(.adaptive(minimum: menus ? 90 : 62, maximum: menus ? 108 : 80), spacing: 6, alignment: .top)], spacing: 8) {
            ForEach(prefs.personas) { persona in
                CharacterFace(name: persona.name, isHere: persona.name == here, revision: persona.file, load: { [home = model.store.home.icon] in persona.file.flatMap { IconLoader.thumbnail(home.appending(path: $0), side: 88) } }) { model.actions.become(persona.name) }
                    .rowMenu("More for \(persona.name)", available: !isShort && !model.isDressing) {
                        if !isShort && !model.isDressing {
                            Button("Choose") { model.actions.become(persona.name) }
                            Button("Rename…") { (renaming, newName) = (persona.name, persona.name) }
                            if prefs.personas.count > 1 { Button("Remove", role: .destructive) { model.actions.forget(persona.name) } }
                        }
                    }
            }
            ForEach(model.localGuests) { guest in
                CharacterFace(name: guest.name, isHere: false, revision: guest.fingerprint, load: { guest.portrait }) { model.actions.become(guest.name) }
            }
            if prefs.persona(named: Persona.spider) == nil { CharacterFace(name: Persona.spider, isHere: false, load: { nil }) { model.actions.chooseSpider() } }
        }
        // Somebody may have been put into the folder since.
        .task { await model.findLocalCharacters() }
        if prefs.persona(named: Persona.spider)?.file != nil {
            Button(Persona.restoreSpider) { model.actions.chooseSpider() }.buttonStyle(QuietButtonStyle())
        }
        if let old = renaming {
            HStack(spacing: 8) {
                Field("Name", text: $newName).textFieldStyle(.plain).font(Theme.body).padding(.horizontal, 10).frame(height: 30).background(Theme.raised, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line)).onSubmit { rename(old) }
                Button("Save") { rename(old) }.buttonStyle(QuietButtonStyle())
                Button("Cancel") { renaming = nil }.buttonStyle(QuietButtonStyle())
            }.disabled(model.isDressing)
        }
        Text(isShort ? "Drop a folder of pictures on me to change who I am." : "For somebody new, drop a folder of sheets onto the icon. It has the name of the character and at least an “idle” in it.").font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
    }

    private func rename(_ old: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 24 else { model.say("A name has 1 to 24 letters"); return }
        if name != old, let other = model.prefs.persona(named: name), other.name != old { model.say("There is a \(other.name) already"); return }
        if model.actions.renameCharacter(old, name) { renaming = nil }
    }
}

private struct CharacterFace: View {
    let name: String, isHere: Bool
    var revision: String?
    let load: @Sendable () -> CGImage?
    let choose: () -> Void
    @State private var picture: NSImage?
    @State private var isHovering = false
    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(isHovering ? Theme.hover : Theme.raised)
                    if let picture { Image(nsImage: picture).resizable().scaledToFit().padding(5) } else { Image(systemName: "ant").font(.system(size: 17)).foregroundStyle(Theme.ink3) }
                }
                .frame(width: 54, height: 54)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isHere ? accent.color : Theme.line, lineWidth: isHere ? 2 : 1))
                // Every cell is as wide as its column, and a long name takes a second line, so the rows stay in line.
                Text(name).font(.system(size: 11, weight: isHere ? .semibold : .medium)).foregroundStyle(isHere ? Theme.ink : Theme.ink2)
                    .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .accessibilityLabel("Character \(name)").accessibilityAddTraits(isHere ? .isSelected : [])
        // Without a picture of their own, everybody is the spider.
        .task(id: revision) {
            let load = load
            let image = await Task.detached(priority: .utility) { load() }.value
            guard !Task.isCancelled else { return }
            picture = image.map { NSImage(cgImage: $0, size: .zero) } ?? MascotLayer.portrait
        }
    }
}

/// What it is on the left, and how to change it on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var control: Control
    @Environment(\.foundPart) private var part
    var body: some View {
        if let part {
            let _ = SettingsList.drawn?(part.title, title, note)
            // Only what fits is there while somebody searches.
            if let rank = part.ranks[title] { row.containerValue(\.settingRank, rank) }
        } else { row }
    }

    private var row: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.body)
                if let note { Text(note).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control
        }
        .frame(minHeight: 28)
    }
}

/// A slider and what it stands at. It reads the value by itself, so moving it redraws this one row and not the whole page.
struct LevelRow: View {
    let title: String, name: String
    let range: ClosedRange<Double>
    let value: @MainActor () -> Double
    let set: @MainActor (Double) -> Void
    var note: (Double) -> String? = { _ in nil }
    var says: (Double) -> String = { $0.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        let level = value()
        SettingRow(title: title, note: note(level)) {
            Slider(value: Binding { value() } set: { set($0) }, in: range).frame(width: 150).accessibilityLabel(name)
            Text(says(level)).font(Theme.small).monospacedDigit().foregroundStyle(Theme.ink2).frame(width: 38, alignment: .trailing)
        }
    }
}

/// How see-through the windows are.
private struct GlassRows: View {
    let prefs: Preferences
    var body: some View {
        let isOwn = prefs.opacity != nil
        SettingRow(title: "Glass", note: isOwn ? nil : "Follows the Liquid Glass slider in System Settings, Appearance.") {
            FilterChip(title: "Match macOS", isOn: !isOwn) { prefs.opacity = nil }
            FilterChip(title: "My own", isOn: isOwn) { if prefs.opacity == nil { prefs.opacity = Look.shared.opacity } }
        }
        if isOwn {
            LevelRow(title: "Opacity", name: "Opacity", range: 0...1, value: { prefs.opacity ?? 1 }, set: { prefs.opacity = $0 },
                     note: { $0 < Glass.clearest ? "Text can get hard to read over a bright window." : nil })
        }
    }
}

struct ThemeChoices: View {
    let model: AppModel
    @State private var choosing = false

    var body: some View {
        let prefs = model.prefs
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 10)], spacing: 10) {
            ThemeCard(palette: model.characterPalette, isOn: prefs.theme == .character) {
                prefs.chooseTheme(.character)
            }
            .overlay(alignment: .bottomTrailing) {
                Button { choosing = true } label: {
                    Image(systemName: "chevron.down.circle").font(Theme.body).foregroundStyle(Theme.ink2)
                        .frame(width: 24, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Choose whose colours to use")
                .help("Choose whose colours to use")
                .popover(isPresented: $choosing, arrowEdge: .trailing) {
                    ColourMenu(model: model) { choosing = false }
                }
            }
            ForEach(Palette.all) { palette in
                ThemeCard(palette: palette, isOn: prefs.theme == palette.id) { prefs.chooseTheme(palette.id) }
            }
        }
    }
}

struct ColourMenu: View {
    let model: AppModel
    let close: () -> Void
    @State private var hovered: String?

    var body: some View {
        let choices = model.characterThemes
        VStack(spacing: 3) {
            option(nil)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(choices) { option($0) } }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(240, CGFloat(choices.count) * 24))
        }
        .padding(6).frame(width: 264).background(Theme.raised)
    }

    func isSelected(_ choice: CharacterTheme?) -> Bool {
        model.prefs.theme == .character && choice?.name == model.prefs.pinned?.name
    }

    private func option(_ choice: CharacterTheme?) -> some View {
        let selected = isSelected(choice)
        let title = choice?.name ?? "Whoever is here"
        return Button {
            model.prefs.chooseColours(choice)
            close()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0).accessibilityHidden(true)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let choice {
                    Circle().fill(Theme.plain(Theme.hex(choice.colours.accent))).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Theme.line))
                }
            }
            .padding(.horizontal, 5).frame(height: 24)
            .background(hovered == title ? Theme.hover : .clear, in: .rect(cornerRadius: 5))
            .contentShape(.rect).onHover { inside in hovered = inside ? title : nil }
        }
        .buttonStyle(.plain).font(Theme.body).foregroundStyle(Theme.ink)
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : []).help(title)
    }
}

/// A theme drawn in its own colours: the light half and the dark half, side by side.
struct ThemeCard: View {
    let palette: Palette
    let isOn: Bool
    let choose: () -> Void
    @State private var isHovering = false
    @Environment(\.accent) private var accent

    var body: some View {
        let tones = Tones.of(palette)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) { half(tones.light); half(tones.dark) }
                    .frame(height: 58).clipShape(.rect(cornerRadius: 9))
                    .overlay(Outline(shape: RoundedRectangle(cornerRadius: 9), color: isOn ? accent.color : isHovering ? Theme.ink3 : Theme.line, width: isOn ? 2.5 : 1))
                Text(palette.title).lineLimit(1).truncationMode(.middle).padding(.trailing, palette.id == .character ? 24 : 0).font(.system(size: 12.5, weight: isOn ? .semibold : .medium)).foregroundStyle(isOn ? Theme.ink : Theme.ink2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .help(palette.title).accessibilityLabel("Theme \(palette.title)").accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func half(_ side: Palette.Side) -> some View {
        func color(_ value: UInt32) -> Color { Color(nsColor: Theme.hex(value)) }
        return ZStack(alignment: .topLeading) {
            color(side.ground)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(color(side.ink)).frame(width: 34, height: 4)
                Capsule().fill(color(side.ink2)).frame(width: 24, height: 3)
                HStack(spacing: 3) {
                    Capsule().fill(color(side.accent)).frame(width: 14, height: 9)
                    ForEach([side.late, side.good, side.warn], id: \.self) { Circle().fill(color($0)).frame(width: 5.5, height: 5.5) }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 7).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(color(side.raised), in: .rect(cornerRadius: 6)).padding(.horizontal, 5).padding(.vertical, 6)
        }
        // Half of a card that is as narrow as the grid ever makes it.
        .frame(minWidth: 0, maxWidth: .infinity).clipped()
    }
}

/// One occasion and its animation. Click a filled one to see it play.
struct PoseSlot: View {
    let pose: Pose
    let model: AppModel
    /// A special day can be seen with and without an animation of its own.
    var festival: Festival?
    @State private var isHovering = false
    @State private var isTargeted = false
    @State private var picture: NSImage?

    var body: some View {
        let celebration = model.prefs.poses[pose.rawValue], rest = model.prefs.poses[pose.restKey]
        let file = celebration ?? rest
        let remove = festival == nil ? "Remove" : celebration == nil ? "Remove resting state" : "Remove celebration"
        let title = festival?.title ?? (pose == .gitlab ? "GitLab and GitHub" : pose.title)
        Button { if let festival { model.actions.tryFestival(festival) } else if file == nil { model.actions.choosePose(pose) } else { model.actions.tryPose(pose) } } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(Theme.hover)
                    if let picture { Image(nsImage: picture).resizable().scaledToFit().padding(2) } else { Symbol(pose.symbol).foregroundStyle(Theme.ink3) }
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(file == nil && festival == nil ? Theme.ink2 : Theme.ink).lineLimit(festival == nil ? 2 : 1).multilineTextAlignment(.leading)
                    if let festival {
                        HStack(spacing: 3) {
                            if let day = festival.next(from: .now, calendar: model.calendar) {
                                ViewThatFits(in: .horizontal) {
                                    Text(day, format: .dateTime.day().month().year()).fixedSize()
                                    Text(day, format: .dateTime.day().month()).lineLimit(1)
                                }
                            }
                            if rest != nil { Image(systemName: "wind").help("Has a resting state") }
                        }.font(.system(size: 10.5)).foregroundStyle(Theme.ink3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(6).frame(height: 46)
            .background(isTargeted ? model.accent.color.opacity(0.16) : isHovering ? Theme.hover.opacity(0.6) : Theme.raised, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isTargeted ? model.accent.color : Theme.line, style: StrokeStyle(lineWidth: 1, dash: file == nil && !isTargeted ? [4, 3] : [])))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(festival != nil ? "See it now" : file == nil ? "Choose an animation for “\(title)”" : "Play it")
        .accessibilityLabel("\(title) animation, \(celebration == nil ? "none yet" : "set")\(rest == nil ? "" : ", has a resting state")")
        .overlay(alignment: .trailing) {
            RowButtons(when: isHovering) {
                IconButton(symbol: "doc.on.doc", name: "Copy a prompt for this animation", size: 22) { model.copy(pose.prompt) }
                if festival != nil, file == nil { IconButton(symbol: "plus", name: "Choose an animation", size: 22) { model.actions.choosePose(pose) } }
                if file != nil {
                    IconButton(symbol: "xmark", name: remove, size: 22) {
                        guard RowClick.accepts() else { return }
                        if celebration != nil { model.actions.usePose(pose, nil) } else { model.actions.removeResting(pose) }
                    }
                }
            }
            .padding(.trailing, 4)
        }
        .onHover { isHovering = $0 }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            model.actions.usePose(pose, url)
            return true
        } isTargeted: { isTargeted = $0 }
        .rowMenu("More for \(title)") {
            if let festival { Button("See it now") { model.actions.tryFestival(festival) } }
            else if file != nil { Button("Play") { model.actions.tryPose(pose) } }
            Button("Choose…") { model.actions.choosePose(pose) }
            Button("Copy prompt") { model.copy(pose.prompt) }
            if let festival {
                Button("Copy prompt for resting") { model.copy(pose.restingPrompt) }
                Button("I don’t celebrate this") { model.prefs.skippedDays.insert(festival.rawValue) }
            }
            if celebration != nil { Button(remove, role: .destructive) { model.actions.usePose(pose, nil) } }
            if rest != nil { Button("Remove resting state", role: .destructive) { model.actions.removeResting(pose) } }
        }
        .task(id: file) {
            guard let file else { picture = nil; return }
            let url = model.store.home.icon.appending(path: file)
            let image = await Task.detached(priority: .utility) { IconLoader.thumbnail(url, side: 68) }.value
            guard !Task.isCancelled else { return }
            picture = image.map { NSImage(cgImage: $0, size: .zero) }
        }
    }
}
