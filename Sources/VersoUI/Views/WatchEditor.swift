import VersoCore
import SwiftUI

/// Sets up a watch. "Test" does a real check, so what will be watched is never a guess.
struct WatchEditor: View {
    @Binding var draft: WatchDraft
    let model: AppModel
    @State private var testing: Task<Void, Never>?
    private var isTesting: Bool { testing != nil }
    @State private var result: CheckResult?
    @State private var matches: Bool?
    @State private var leaves: [Extract.Leaf] = []
    @State private var leafFilter = ""
    @State private var showsHeaders = false
    /// Servers that the command line tool is signed in to.
    @State private var signIns: [String] = []
    @State private var asking: Task<Void, Never>?
    private var isAsking: Bool { asking != nil }
    /// Somebody wants to enter another token or password. Until then the one in the Keychain stays, and is not asked for again.
    @State private var replaces = false
    private var isKept: Bool { draft.id > 0 && !replaces && !draft.token.isEmpty && draft.whereItWent == nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                BackButton { model.cancelWatch() }
                Image(systemName: draft.kind.symbol).foregroundStyle(model.accent.color).padding(.leading, -6)
                Text(draft.kind.title).font(Theme.title)
                Spacer()
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: draft.kind == .notion ? 12 : 16) {
                    target
                    if [.site, .page, .json, .feed].contains(draft.kind) { headers }
                    if ![.file, .hook].contains(draft.kind) { test }
                    if draft.kind == .notion { notionChoices }
                    if draft.kind == .json { value }
                    if draft.kind.rules.count > 1 { rule }
                    if ![.file, .hook].contains(draft.kind) { interval }
                    row("Name") { box { Field(draft.suggestedName.isEmpty ? "Optional" : draft.suggestedName, text: $draft.name).textFieldStyle(.plain) } }
                    row("Labels") {
                        HStack(spacing: 6) {
                            ForEach(draft.labels, id: \.self) { LabelChip(label: $0) }
                            LabelButton(labels: draft.labels, known: model.store.allLabels) { draft.labels = $0; return true }
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter).padding(.bottom, 20)
            }
            HStack(spacing: 10) {
                Text(draft.missing ?? "").font(Theme.small).foregroundStyle(Theme.ink2)
                Spacer()
                let saving = model.savingWatches.contains(draft.session)
                Button(saving ? "Saving…" : draft.id > 0 ? "Save" : "Start watching") { save() }
                    .buttonStyle(PrimaryButtonStyle()).disabled(saving || draft.missing != nil)
            }
            .padding(.horizontal, Theme.gutter).frame(height: 54)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        }
        .onChange(of: draft) { before, now in
            if !now.acceptsTest(of: before) { testing?.cancel(); testing = nil; result = nil }
            if !now.sameConnection(as: before) { asking?.cancel(); asking = nil; leaves = [] }
            if before.session != now.session { replaces = false; signIns = [] }
            if before.target != now.target { draft.addressChanged() }
        }
        .onDisappear { testing?.cancel(); testing = nil; asking?.cancel(); asking = nil }
        .onAppear { showsHeaders = !draft.headerText.isEmpty || draft.whereItWent != nil }
    }

    /// A new connection leads straight to what is going on there.
    private func save() {
        let request = draft
        Task {
            var isHere: Bool { model.isOpen && model.tab == .watch && !model.showsSettings && !model.isSearching }
            guard isHere, model.editingWatch == request else { return }
            // Whoever has gone elsewhere meanwhile stays there.
            if await model.save(request), request.id <= 0, isHere, model.watchPage == .list, model.editingWatch == nil, let forge = request.source?.forge {
                model.pickPipeline(request.source?.address, pipelines: forge == .gitlab)
            }
        }
    }

    // MARK: Fields

    private func row(_ title: String, note: String? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink2)
            content()
            if let note { Text(note).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        content().font(Theme.body).padding(.horizontal, 11).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line))
    }

    private var kept: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
            Text("Saved in your Keychain").font(Theme.body).foregroundStyle(Theme.ink)
            Spacer()
            Button("Replace…") { (replaces, draft.token) = (true, "") }.buttonStyle(QuietButtonStyle())
        }
    }

    @ViewBuilder private var target: some View {
        switch draft.kind {
        case .price:
            row("Ticker", note: "NSE stocks end in .NS and BSE in .BO, like RELIANCE.NS. Others: AAPL, BTC-USD, USDINR=X. Prices come from Yahoo Finance’s public feed, which has no guarantee and can lag.") {
                box { Field("RELIANCE.NS", text: $draft.target).textFieldStyle(.plain).onSubmit(runTest) }
            }
        case .site: row("Web address", note: "It counts as down after \(WatchJudge.inWords(WatchJudge.failuresBeforeOutage)) failed checks in a row.") { address }
        case .page: row("Web address", note: "Verso reads the page’s text the way it arrives. Text that a page adds later with scripts isn’t seen, so press Test to check.") { address }
        case .notion:
            row("Access token", note: isKept ? nil : draft.whereItWent ?? "Choose New token in Notion, then paste it here. Verso only reads.") {
                if isKept { kept } else {
                    HStack(spacing: 8) {
                        box { SecureField("Notion token", text: $draft.token).textFieldStyle(.plain).onSubmit(runTest).accessibilityLabel("Notion token") }
                        Button("Get one…") { if let url = URL(string: Notion.tokens) { model.visit(url) } }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
        case .mail: mail
        case .gitlab: connection(.gitlab)
        case .github: connection(.github)
        case .wispr:
            row("Your meetings", note: "They’re read from Wispr Flow on this Mac. Nothing is sent anywhere, and Verso never changes anything there.") {
                Text("Verso tells you when the notes of a meeting are ready. If they contain to-dos for you, you can put them on your board with one click.")
                    .font(Theme.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
        case .feed: row("Feed address", note: "RSS or Atom. GitHub releases work too: add .atom to the releases page address.") { address }
        case .json: row("Web address", note: "Press Test, then click the value you care about.") { address }
        case .command:
            row("Command", note: "Runs in your login shell for up to \(WatchJudge.wait(Shell.commandLimit)). If it fails, that counts as a failed check.") {
                box { Field("git -C ~/project rev-list --count origin/main", text: $draft.command, axis: .vertical).textFieldStyle(.plain).font(Theme.code).lineLimit(1...6) }
            }
            row("Only this part (optional)", note: "A regular expression. Its first group is used, for example: (\\d+) failed") {
                box { Field("Everything it prints", text: $draft.pick).textFieldStyle(.plain).font(Theme.code) }
            }
        case .file:
            row("File or folder") {
                HStack(spacing: 8) {
                    box { Field("~/Downloads", text: $draft.target).textFieldStyle(.plain) }
                    Button("Choose…", action: choose).buttonStyle(QuietButtonStyle())
                }
            }
            row("Only new lines containing (optional)", note: "For log files. Leave empty to hear about every change.") {
                box { Field("ERROR", text: $draft.matching).textFieldStyle(.plain) }
            }
        case .hook:
            row("Name", note: "Any script can now send you an alert, and it arrives even if Verso was closed at the time.") {
                box { Field("deploys", text: $draft.target).textFieldStyle(.plain) }
            }
            let example = "verso notify \"Deploy finished\" \"v2.3 is live\" --hook \(draft.target.isEmpty ? "deploys" : draft.target.contains(" ") ? "\"\(draft.target)\"" : draft.target) --detail env=prod"
            row("Use it like this", note: CommandTool.isInstalled ? nil : "The verso command isn’t installed yet. You can do that in Settings.") {
                HStack(alignment: .top) {
                    Text(example).font(Theme.code).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    IconButton(symbol: "doc.on.doc", name: "Copy") { model.copy(example) }
                }
                .padding(10).background(Theme.hover, in: .rect(cornerRadius: 9))
            }
        }
    }

    @ViewBuilder private var mail: some View {
        row("Gmail address") { box { Field("name@gmail.com", text: $draft.target).textFieldStyle(.plain).onSubmit(runTest) } }
        row("App password", note: isKept ? nil : draft.whereItWent ?? "Google makes it for you: 16 letters, only for Verso. It takes 2-Step Verification, and some companies don’t allow it. It’s kept in your Keychain, and you can take it back on the same page.") {
            if isKept { kept } else { HStack(spacing: 8) {
                box { SecureField("abcd efgh ijkl mnop", text: $draft.token).textFieldStyle(.plain).onSubmit(runTest).accessibilityLabel("App password") }
                Button("Get one…") { model.visit(Mail.passwords(for: Mail.address(draft.target))) }.buttonStyle(QuietButtonStyle())
            } }
        }
        row("Tell me about", note: "Verso reads who wrote and what it’s about, nothing else. It never opens or changes a mail.") {
            FlowLayout(spacing: 6) {
                FilterChip(title: "What Gmail finds important", isOn: !draft.takesAll) { draft.takesAll = false }
                FilterChip(title: "Everything in Primary", isOn: draft.takesAll) { draft.takesAll = true }
            }
        }
        row("Always from (optional)", note: "Names or addresses, with commas in between. Their mail counts whatever Gmail thinks of it.") {
            box { Field("Anna Schmidt, boss@example.com", text: $draft.people).textFieldStyle(.plain) }
        }
        when
    }

    private var when: some View {
        row("When", note: model.workHours.map { "Work is \($0). You can change that in Settings, under \(model.hoursSection)." }) {
            FlowLayout(spacing: 6) {
                ForEach([("Any time", Profile?.none), ("After work", .personal), ("During work", .work)], id: \.0) { title, profile in FilterChip(title: title, isOn: draft.time == profile) { draft.time = profile } }
            }
        }
    }

    @ViewBuilder private var notionChoices: some View {
        if model.opens(draft.time, after: max(model.now, .now)) == nil {
            if let catalog = draft.catalog {
                if catalog.partial { note("Notion showed only part of the list. You can also paste a database link below.") }
                if catalog.owner == nil {
                    row("Who are you?", note: "Share the databases with this connection in Notion.") {
                        if catalog.people.isEmpty { Text("Press Test to choose another person.").font(Theme.small) }
                        else {
                            Picker("Who are you?", selection: $draft.person) {
                                Text("Choose your name").tag(String?.none)
                                ForEach(catalog.people) { person in Text(verbatim: person.name).tag(Optional(person.id)) }
                            }.labelsHidden()
                        }
                    }
                }
                row("Databases", note: draft.databases.count >= Notion.maxDatabases ? "Choose up to \(Notion.maxDatabases) per watch." : nil) {
                    if catalog.databases.isEmpty { Text("None found. Try a database link.").font(Theme.small) }
                    if catalog.databases.count > 8 { box { Field("Find a database", text: $leafFilter).textFieldStyle(.plain) } }
                    let shown = catalog.databases.filter { leafFilter.isEmpty || $0.name.localizedCaseInsensitiveContains(leafFilter) }
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(shown) { database in
                            let chosen = draft.databases.contains(database.id)
                            Toggle(isOn: Binding { chosen } set: { on in
                                if on { draft.databases.insert(database.id) } else { draft.databases.remove(database.id) }
                            }) { Text(verbatim: database.name).font(Theme.body).lineLimit(2) }
                            .toggleStyle(CheckStyle()).disabled(!chosen && draft.databases.count >= Notion.maxDatabases)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                box { Field("Database link (optional)", text: $draft.target).textFieldStyle(.plain).onSubmit(runTest) }
                Button("Find", action: runTest).buttonStyle(QuietButtonStyle()).disabled(!canTest || draft.target.isEmpty)
            }
        } else { note("The databases stay hidden until this account’s turn.") }
        SettingRow(title: "Only what’s mine", note: "Switch off to hear about every new page, even without a person field.") {
            Toggle("Only what’s mine", isOn: Binding { !draft.takesAll } set: { draft.takesAll = !$0 }).labelsHidden().toggleStyle(SwitchStyle())
        }
        when
    }

    @ViewBuilder private func connection(_ forge: Forge) -> some View {
        let github = forge == .github
        let note = github ? "Press Get one, choose which repositories, and Generate. It can only read, and is kept in your Keychain. A token covers one owner: you or one organization."
                          : "Make one under Preferences, Access tokens. The right to read (read_api) is enough: Verso only ever looks. It’s kept in your Keychain."
        row("Your \(forge.name) server") { box { Field("https://\(forge.rawValue).com", text: $draft.target).textFieldStyle(.plain).onSubmit(runTest) } }
        row("Access token", note: isKept ? nil : draft.whereItWent ?? note) {
            if isKept { kept } else {
                HStack(spacing: 8) {
                    box { SecureField(github ? "github_pat_…" : "glpat-…", text: $draft.token).textFieldStyle(.plain).accessibilityLabel("Access token") }
                    if !signIns.isEmpty {
                        Button(isAsking ? "Asking \(forge.tool)…" : "Use \(forge.tool)’s") { useSignIn(forge) }
                            .buttonStyle(QuietButtonStyle()).disabled(isAsking).help("Take over the sign-in of \(forge.name)’s command line tool")
                    }
                    if github { Button("Get one…") { if let url = draft.newToken { model.visit(url) } }.buttonStyle(QuietButtonStyle()).disabled(draft.newToken == nil) }
                }
            }
        }
        .task(id: draft.session) {
            let requested = draft
            let servers = github ? model.gh.servers : model.glab.servers
            let found = await Task.detached { servers() }.value
            guard !Task.isCancelled, draft.session == requested.session else { return }
            signIns = found
            if !github, draft.target.isEmpty, draft.sameConnection(as: requested), let host = found.first(where: { $0 != "gitlab.com" }) ?? found.first { draft.target = "https://\(host)" }
        }
        SettingRow(title: "Comments and approvals", note: "On \(forge.request)s of yours. After \(WatchJudge.inWords(Talk.commentsBeforeQuiet)) comments I stay quiet about that one until you open it from here, or until the next day.") {
            Toggle("Comments and approvals", isOn: $draft.comments).labelsHidden().toggleStyle(SwitchStyle())
        }
    }

    private func useSignIn(_ forge: Forge) {
        let typed = draft.target.trimmingCharacters(in: .whitespacesAndNewlines)
        // Exactly the server that was typed. "gitlab.com.example.org" is somebody else entirely.
        guard let host = typed.isEmpty ? signIns.first : signIns.first(where: { Fetcher.isSameServer("https://\($0)", typed) }) else {
            result = .unreadable("\(forge.tool) isn’t signed in to that server, only to \(signIns.joined(separator: " and "))")
            return
        }
        let requested = draft
        asking = Task {
            defer { if !Task.isCancelled { asking = nil } }
            let token = forge == .github ? await model.ghToken(host) : await GitLabTool.token(for: host)
            guard !Task.isCancelled, draft.sameConnection(as: requested) else { return }
            guard let token else { result = .unreadable("\(forge.tool) isn’t signed in to \(host). Run: \(forge.tool) auth login"); return }
            draft.use(token: token, for: typed.isEmpty ? "https://\(host)" : typed)
        }
    }

    private var value: some View {
        row("Value") { box { Field("data.items[0].price", text: $draft.path).textFieldStyle(.plain).font(Theme.code) } }
    }

    private var address: some View { box { Field("https://", text: $draft.target).textFieldStyle(.plain).onSubmit(runTest) } }

    private var rule: some View {
        row("Tell me when it") {
            HStack(spacing: 8) {
                Menu { ForEach(draft.kind.rules, id: \.self) { rule in Button(rule.title) { draft.ruleKind = rule } } } label: { Text(draft.ruleKind.title) }
                    .menuStyle(.button).buttonStyle(QuietButtonStyle()).fixedSize()
                if draft.ruleKind.needsNumber {
                    box { HStack(spacing: 4) { Field(draft.ruleKind == .moves ? "5" : "1,240", text: $draft.amount).textFieldStyle(.plain); if draft.ruleKind == .moves { Text("%").foregroundStyle(Theme.ink2) } } }.frame(width: 130)
                }
                if draft.ruleKind.needsWords { box { Field("Sold out", text: $draft.words).textFieldStyle(.plain) } }
                Spacer(minLength: 0)
            }
        }
    }

    private var interval: some View {
        row("Check every") { FlowLayout(spacing: 6) { ForEach(WatchDraft.intervals, id: \.seconds) { option in FilterChip(title: option.title, isOn: draft.every == option.seconds) { draft.every = option.seconds } } } }
    }

    @ViewBuilder private var headers: some View {
        if showsHeaders {
            row("Request headers", note: draft.whereItWent ?? "One per line, like “Authorization: Bearer …”. They’re kept in your Keychain, and never follow a redirect to another site.") {
                box { Field("Name: value", text: $draft.headerText, axis: .vertical).textFieldStyle(.plain).font(Theme.code).lineLimit(2...6).takesParagraphs() }
            }
        } else { Button("Needs a token or header?") { showsHeaders = true }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(model.accent.color) }
    }

    // MARK: Testing

    private var canTest: Bool { !isTesting && ((draft.kind == .notion && !draft.headers.isEmpty) || draft.source != nil || (draft.kind == .json && Fetcher.webURL(draft.target) != nil)) }

    @ViewBuilder private var test: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(isTesting ? "Testing…" : "Test", action: runTest).buttonStyle(QuietButtonStyle()).disabled(!canTest)
                if isTesting { ProgressView().controlSize(.small) }
            }
            if let result { outcome(result) }
            if draft.kind == .json, !leaves.isEmpty {
                box { Field("Find a value", text: $leafFilter).textFieldStyle(.plain) }
                let shown = leaves.filter { leafFilter.isEmpty || $0.path.localizedCaseInsensitiveContains(leafFilter) || $0.value.localizedCaseInsensitiveContains(leafFilter) }
                VStack(spacing: 0) { ForEach(shown.prefix(40)) { leaf in leafRow(leaf) } }
                    .background(Theme.raised, in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line))
                if shown.count > 40 { Text("\(shown.count - 40) more. Type above to narrow them down.").font(Theme.small).foregroundStyle(Theme.ink2) }
            }
        }
    }

    private func leafRow(_ leaf: Extract.Leaf) -> some View {
        Button { draft.path = leaf.path } label: {
            HStack(spacing: 8) {
                Text(leaf.path).font(Theme.code).foregroundStyle(draft.path == leaf.path ? model.accent.color : Theme.ink2).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 8)
                Text(leaf.value).font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineLimit(1).frame(maxWidth: 180, alignment: .trailing)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(model.accent.color).opacity(draft.path == leaf.path ? 1 : 0)
            }
            .padding(.horizontal, 10).frame(height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func outcome(_ result: CheckResult) -> some View {
        switch result {
        case .found(let seen):
            // What belongs to the other part of the day isn't shown here either.
            let isPrivate = draft.kind == .mail && model.opens(draft.time, after: max(model.now, .now)) != nil
            VStack(alignment: .leading, spacing: 5) {
                Text(isPrivate ? "It works" : WatchJudge.clip(seen.value.isEmpty ? "It answered with nothing" : seen.value, to: 400)).font(.system(size: 14, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !isPrivate { ForEach(seen.details, id: \.self) { detail in Text("\(detail.label): \(detail.value)").font(Theme.small).foregroundStyle(Theme.ink2) } }
                if let verdict = verdict(seen) { Text(verdict).font(Theme.smallStrong).foregroundStyle(model.accent.color) }
            }
            .task(id: draft.rule) {
                matches = nil
                guard let source = draft.source, let rule = draft.rule, rule != .everything else { return }
                let watch = Watch(id: 0, name: draft.finalName, source: source, rule: rule)
                let hit = await Task.detached(priority: .userInitiated) { WatchJudge.judge(watch, .found(seen), now: .now).1 != nil }.value
                if !Task.isCancelled { matches = hit }
            }
            .padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.good.opacity(Contrast.labelTint), in: .rect(cornerRadius: 9))
        case .same: EmptyView()
        case .offline: note("This Mac is offline, so it can’t be tested right now.")
        case .down(let reason, _), .unreadable(let reason): note([reason + ".", draft.hint(result)].compactMap { $0 }.joined(separator: " "))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body).fixedSize(horizontal: false, vertical: true).padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.warn.opacity(Contrast.labelTint), in: .rect(cornerRadius: 9))
    }

    /// Says what the rule makes of the current value, by asking the same code that will decide later.
    private func verdict(_ seen: Finding) -> String? {
        guard draft.source != nil, draft.rule != nil else { return nil }
        if draft.ruleKind.needsNumber, seen.number == nil { return "This isn’t a number, so pick another value or rule." }
        if draft.ruleKind == .everything { return "You’ll hear about the next one." }
        guard let matches else { return nil }
        return !matches ? "Nothing to report yet. You’ll hear when it \(draft.ruleKind.title)\(draft.ruleKind.needsNumber ? " \(draft.amount)\(draft.ruleKind == .moves ? "%" : "")" : draft.ruleKind.needsWords ? " “\(draft.words)”" : "")." : "This is already the case, so you’d hear about it right away."
    }

    private func runTest() {
        guard canTest else { return }
        result = nil
        matches = nil
        let draft = draft
        var checker = model.engine.checker
        testing = Task {
            defer { if !Task.isCancelled { testing = nil } }
            @MainActor func current() -> Bool { !Task.isCancelled && model.prefs.isOn(.watch) && self.draft.acceptsTest(of: draft) }
            guard current() else { return }
            if draft.kind == .notion {
                guard let token = GitHub.token(in: draft.headers) else { return }
                let choices = await checker.notion.discover(token: token, link: draft.target)
                guard current() else { return }
                switch choices {
                case .success(let catalog):
                    self.draft.found(catalog)
                    self.draft.target = ""
                    leafFilter = ""
                case .failure(let problem): result = .unreadable(problem.reason)
                }
                return
            }
            if draft.kind == .json {
                do {
                    let reply = try await Fetcher.shared.get(draft.target, headers: draft.headers)
                    guard current() else { return }
                    let found = await Task.detached(priority: .userInitiated) { Extract.leaves(in: reply.body) }.value
                    guard current() else { return }
                    leaves = found
                    if found.isEmpty { result = (200..<300).contains(reply.status) ? .unreadable("The response isn’t JSON") : .down("It answered HTTP \(reply.status)"); return }
                } catch FetchFailure.failed(let reason) { if current() { result = .down(reason) }; return }
                catch { if current() { result = .offline }; return }
            }
            guard let source = draft.source else { return }
            var headers = draft.headers
            // The sign-in may have been renewed since the editor was opened.
            if let opened = draft.opened, headers == opened.headers, let watch = model.store.watches.first(where: { $0.id == draft.pendingID ?? draft.id }), opened.fits(watch, source),
               let saved = await model.headers(of: watch), !saved.isEmpty {
                headers = saved
                checker.signIn = (model.engine.github, watch, true)
            }
            guard current() else { return }
            let checked = await checker.check(source, headers: headers)
            if current() { result = checked }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        model.choose(with: panel, prompt: "Watch") { draft.target = $0.path }
    }
}

extension Fetcher {
    /// For the test button.
    static let shared = Fetcher()
}
