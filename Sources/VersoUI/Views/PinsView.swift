import SwiftUI
import VersoCore

@MainActor private func paint(_ mark: Pin.State.Mark?, _ accent: Color) -> Color {
    switch mark ?? .none { case .good: Theme.good; case .going: accent; case .waiting: Theme.warn; case .bad: Theme.late; case .none: Theme.ink3 }
}

/// Nobody finds what is at the end of a menu. So this stands where the pins will be, until there are some or somebody has no use for it.
struct PinOffer: View {
    let model: AppModel
    @State private var isHovering = false

    var body: some View {
        let forge = model.pinServer(for: .gitlab) == nil ? Forge.github : .gitlab
        Button { model.pickPipeline(model.pinServer(for: forge), pipelines: true) } label: {
            HStack(spacing: 9) {
                Image(systemName: "pin").font(.system(size: 13, weight: .medium)).foregroundStyle(model.accent.color).frame(width: 20)
                Text("Pin a \(forge.run)").font(Theme.strong).foregroundStyle(Theme.ink)
                Text("and see here if it’s deployed").font(Theme.small).foregroundStyle(Theme.ink2)
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(model.accent.color).opacity(isHovering ? 0 : 1).padding(.trailing, 5)
            }
            .lineLimit(1).padding(.horizontal, 12).frame(height: 38).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Pin a \(forge.run) and see here if it’s deployed")
        .background(isHovering ? Theme.hover : Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        .overlay(alignment: .trailing) { RowButtons(when: isHovering) { IconButton(symbol: "xmark", name: "Never mind \(forge.run)s", size: 22) { if RowClick.accepts() { model.prefs.offersPins = false } } }.padding(.trailing, 8) }
        .rowMenu("More for \(forge.run)s") {
            Button("Pin a \(forge.run)") { model.pickPipeline(model.pinServer(for: forge), pipelines: true) }
            Button("Never mind \(forge.run)s") { model.prefs.offersPins = false }
        }
        .onHover { isHovering = $0 }
    }
}

struct PinsView: View {
    let model: AppModel, desk: PinDesk

    var body: some View {
        let kinds = Set(desk.visible.map { desk.forge($0.server) })
        let title = kinds.count > 1 ? "Pins" : kinds.first?.runs ?? ""
        VStack(spacing: 0) {
            HStack {
                Text(title).font(Theme.smallStrong).foregroundStyle(Theme.ink2)
                if let back = desk.restsUntil {
                    Text(WatchRow.rest(until: back, model: model)).font(Theme.small).foregroundStyle(Theme.ink2)
                }
                Spacer()
                if let server = model.pinServer {
                    let forge = desk.forge(server)
                    let name = desk.servers.count > 1 ? "\(desk.title(server)) \(forge.run)s…" : "All \(forge.run)s…"
                    IconButton(symbol: "plus", name: name, tint: model.accent.color, size: 22) { model.pickPipeline(server, pipelines: true) }
                }
            }
            ForEach(desk.visible, id: \.self) { pin in
                Rectangle().fill(Theme.line).frame(height: 0.5)
                PinRow(model: model, desk: desk, pin: pin, inWatch: true)
            }
            if let problem = desk.problem(now: model.now) {
                Text(problem).font(Theme.small).foregroundStyle(Theme.warn).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
        .background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
    }
}

private struct PinRow: View {
    let model: AppModel, desk: PinDesk, pin: Pin?
    var item: Pin.Row? = nil, everyone = true, inWatch = false
    @State private var hovering = false

    var body: some View {
        let forge = desk.forge(pin?.server ?? desk.picking ?? "")
        let request = item?.isRequest == true, pinned = pin.map(model.prefs.pins.contains) == true
        let talk = request ? item?.state.request.flatMap(Store.requestKey).flatMap { key in model.store.watches.lazy.compactMap { $0.state.talks?[key] }.first } : nil
        if let row = item.map({ PinLabel($0, everyone: everyone, approved: forge == .github && talk?.isApproved == true) }) ?? pin.map({ PinLabel($0, desk, isPinned: pinned) }) {
            let url = request ? row.state?.request : row.state?.link ?? pin?.pipelines(on: forge)
            let unread = talk?.unread ?? 0
            let extra = unread == 0 ? "" : ", \(unread) new" + (talk?.quiet == nil ? "" : ", quiet")
            let action = pinned ? "Unpin" : "Pin"
            HStack(spacing: 2) {
                Button { if let url { model.visit(url) } } label: {
                    HStack(spacing: 4) {
                        PinLine(row: row, model: model, talk: talk)
                        Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.ink2).opacity(hovering ? 1 : 0)
                    }.contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Open " + row.spoken + extra).help("Open in \(forge.name)")
                if let pin {
                    Button { if RowClick.accepts() { desk.toggle(pin, model: model) } } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? model.accent.color : Theme.ink3)
                            .frame(width: 30, height: 34).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(action) \(pin.project), \(pin.ref ?? "Any branch")")
                    .accessibilityValue(row.lastSeen == nil ? row.word : row.subtitle).help(pinned ? "Unpin" : "Pin it to the top of Watch")
                }
            }
            .onHover { hovering = $0 }
            .rowMenu("More for \(row.spoken)") {
                if let url { Button("Open \(request ? forge.request : forge.run)") { model.visit(url) } }
                if let other = request ? row.state?.link : row.state?.request {
                    Button(request ? "Open its \(forge.run)" : "Open \(forge.request)") { model.visit(other) }
                }
                if let url { Button("Copy link") { model.copy(url.absoluteString) } }
                if let pin {
                    Divider()
                    Button(action) { desk.toggle(pin, model: model) }
                    if inWatch {
                        Button("Look again") { desk.look(manual: true) }
                        Button("All \(forge.run)s…") { model.pickPipeline(pin.server, pipelines: true) }
                    }
                }
            }
        }
    }
}

private struct TalkCount: View {
    let talk: Talk?, model: AppModel
    var body: some View {
        if let talk, talk.unread > 0 {
            Text("\(talk.unread) new").foregroundStyle(model.accent.color).fixedSize()
            if talk.quiet != nil { Image(systemName: "bell.slash").help("Quiet until you open it from here, or until tomorrow") }
        }
    }
}

/// How one of them is doing, in two lines. The same where they are pinned and where they are chosen.
private struct PinLine: View {
    let row: PinLabel, model: AppModel, talk: Talk?

    var body: some View {
        let color = paint(row.state?.mark, model.accent.color), age = row.state?.since.map { WatchRow.ago($0, now: model.now) } ?? ""
        HStack(spacing: 9) {
            Image(systemName: row.symbol).foregroundStyle(color).frame(width: 18)
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name).font(Theme.strong).layoutPriority(1)
                    if !row.ref.isEmpty { Text(row.ref).foregroundStyle(Theme.ink2) }
                    Spacer(minLength: 0)
                    Text(row.lastSeen == nil ? row.word : "Last known").font(Theme.smallStrong).foregroundStyle(color).fixedSize()
                }
                HStack(spacing: 6) {
                    if let lastSeen = row.lastSeen {
                        Text(row.verdict + ",")
                        Text(lastSeen).fixedSize()
                        Spacer(minLength: 0)
                    } else {
                        Text(row.detail)
                        TalkCount(talk: talk, model: model)
                        Spacer(minLength: 0)
                        Text([row.place, age].filter { !$0.isEmpty }.joined(separator: ", ")).layoutPriority(1)
                    }
                }.foregroundStyle(Theme.ink2)
            }.font(Theme.small).lineLimit(1)
        }
        .frame(height: 39).contentShape(.rect)
    }
}

struct PinPicker: View {
    let model: AppModel, desk: PinDesk, server: String
    @State private var text = ""
    @State private var submitted: String?
    @FocusState private var typing: Bool

    private var forge: Forge { desk.forge(server) }
    private var page: Preferences.GitLabPage { model.prefs.gitLabPages[server] ?? .init() }
    private var author: Pin.Author { page.author }
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var link: Bool { query.contains("://") }
    private var branches: Bool { link || (!page.requests && author == .everyone) }
    private var key: PinDesk.ListKey? { desk.account(server).map { .init(account: $0, page: page) } }
    private var list: PinDesk.List? { key.flatMap { desk.lists[$0] } }
    private var found: PinDesk.List? {
        guard let search = desk.search, search.key == key, search.text == query else { return nil }
        return search.list
    }
    private var pins: [Pin] { (query.isEmpty ? list : found)?.pins ?? [] }
    private var rows: [Pin.Row] {
        let matches = (list?.rows ?? []).filter { $0.matches(query) }
        guard page.requests && author == .everyone, let found else { return matches }
        return Pin.Row.newest(matches + found.rows, limit: 40)
    }

    private var remark: String {
        let problem = found?.problem ?? (branches && !query.isEmpty ? nil : list?.problem) ?? key.flatMap { desk.peopleProblem($0.account) }
        if let problem { return problem.words(on: forge) }
        guard branches ? pins.isEmpty : rows.isEmpty else { return "" }
        if !query.isEmpty {
            if (branches || author == .everyone) && found == nil || !branches && list == nil { return "Asking \(forge.name)…" }
            return "Nothing found."
        }
        guard list != nil else { return "Asking \(forge.name)…" }
        switch author {
        case .everyone: return page.requests ? "No open \(forge.request)s." : forge == .github ? "No repositories found." : "No projects found."
        case .me: return page.requests ? "You have no open \(forge.request)s." : "Nothing of yours lately."
        case .person(let person): return page.requests ? "No open \(forge.request)s by \(person.first)." : "Nothing started by \(person.first) lately."
        }
    }

    private func pinFirst() {
        if !query.isEmpty, let pin = branches ? pins.first : rows.first?.pin, !model.prefs.pins.contains(pin) { desk.toggle(pin, model: model) }
    }

    private func choice(_ value: Pin.Author) -> some View {
        Toggle(value.name, isOn: Binding { author == value } set: { _ in model.prefs.gitLabPages[server, default: .init()].author = value })
    }

    private var filters: some View {
        HStack(spacing: 6) {
            FilterChip(title: forge.runs, isOn: !page.requests) { model.prefs.gitLabPages[server, default: .init()].requests = false }
            FilterChip(title: forge == .github ? "Pull requests" : "Merge requests", isOn: page.requests) { model.prefs.gitLabPages[server, default: .init()].requests = true }
            Spacer(minLength: 0)
            Menu {
                choice(.everyone)
                choice(.me)
                if let key {
                    Divider()
                    ForEach(desk.authors(key), id: \.username) { person in choice(.person(person)) }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "person").font(.system(size: 10.5, weight: .medium))
                    Text(author.name).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.ink3)
                }
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 6).frame(height: 25).frame(maxWidth: 150, alignment: .trailing).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Theme.ink2).fixedSize()
            .accessibilityLabel("Author: " + author.name)
        }
    }

    private struct Look: Equatable {
        let key: PinDesk.ListKey, tick: Date
        var name: String? = nil, text = ""
    }
    private var active: PinDesk.ListKey? { model.isOpen && !desk.asleep && model.tab == .watch && !model.showsSettings && !model.isSearching ? key : nil }
    /// During leave only opening the picker, changing the selection or searching asks again.
    @State private var tick = Date.distantPast
    private var look: Look? { active.map { Look(key: $0, tick: tick, name: page.requests ? nil : desk.username($0)) } }
    private var search: Look? {
        guard !query.isEmpty, link || author == .everyone else { return nil }
        return active.map { Look(key: $0, tick: tick, text: query) }
    }
    private struct DirectoryLook: Equatable {
        let account: PinDesk.Account, tick: Date
    }
    private var people: DirectoryLook? {
        guard let active, desk.hasList(active.account) || (!page.requests && author == .me && desk.username(active) == nil) else { return nil }
        return DirectoryLook(account: active.account, tick: tick)
    }

    private func leave(_ next: () -> Void) { desk.picking = nil; next() }
    private func editConnection() { if let watch = model.store.watches.first(where: { $0.pinServer == server }) { leave { model.openEditor(watch) } } }

    @ViewBuilder private var title: some View {
        if desk.servers.count > 1 {
            Menu {
                ForEach(desk.servers, id: \.self) { address in
                    Toggle(desk.title(address), isOn: Binding { server == address } set: { _ in desk.picking = address })
                }
            } label: {
                HStack(spacing: 5) {
                    Text(desk.title(server)).font(Theme.title).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink2)
                }.contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Server: " + desk.title(server))
        } else { Text(forge.name).font(Theme.title) }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                BackButton { desk.picking = nil }
                title
                Spacer()
                Menu {
                    if let url = Fetcher.webURL(server) { Button("Open \(forge.name)") { model.visit(url) } }
                    Button("Connection…", action: editConnection)
                    Button("Connect another \(forge.name)…") { leave { model.edit(WatchDraft(kind: forge.kind)) } }
                } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Theme.ink2).fixedSize().accessibilityLabel("More for \(forge.name)").padding(.trailing, -6)
            }
            Field(forge == .github ? "Repository, or a link from GitHub" : "Project, or a link from GitLab", text: $text).textFieldStyle(.plain).focused($typing)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(Theme.raised, in: .rect(cornerRadius: 9))
                .overlay(Outline(shape: RoundedRectangle(cornerRadius: 9), color: typing ? model.accent.color : Theme.line, width: typing ? 1.5 : 1))
                .onSubmit { if branches && pins.isEmpty && !query.isEmpty { submitted = query } else { pinFirst() } }
                .onChange(of: text) { submitted = nil }
                .onChange(of: page) { submitted = nil }
            filters
            if !remark.isEmpty { Text(remark).font(Theme.small).foregroundStyle(Theme.ink2).padding(.top, 10) }
            if [Pin.Problem.refused, .signIn].contains(where: { $0.words(on: forge) == remark }) { Button("Enter a new token…", action: editConnection).buttonStyle(QuietButtonStyle()) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if branches {
                        ForEach(pins, id: \.self) { pin in
                            PinRow(model: model, desk: desk, pin: pin)
                            Rectangle().fill(Theme.line).frame(height: 0.5)
                        }
                    } else {
                        ForEach(rows) { row in
                            PinRow(model: model, desk: desk, pin: row.pin, item: row, everyone: author == .everyone)
                            Rectangle().fill(Theme.line).frame(height: 0.5)
                        }
                    }
                }.padding(.bottom, 52)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .onAppear { typing = true }
        .onChange(of: model.now) { if desk.restsUntil == nil { tick = model.now } }
        .onChange(of: desk.servers) { if !desk.servers.contains(server) { desk.picking = desk.servers.first } }
        .task(id: look) { if let look { await desk.load(look.key) } }
        .task(id: people) { if let people { await desk.people(people.account) } }
        .task(id: search) {
            guard let search else { return }
            await desk.load(search.key, text: search.text)
            if !Task.isCancelled, submitted == query { pinFirst(); submitted = nil }
        }
    }
}

/// The last check has already put the pages on the Mac. Opening this list costs no requests.
struct NotionList: View {
    let model: AppModel, watch: Watch, picks: Notion.Picks

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                BackButton { model.notionList = nil }
                Text(watch.name).font(Theme.title).lineLimit(1)
                Spacer()
                Button(model.openingWatch == watch.id ? "Opening…" : "Connection…") { model.openEditor(watch) }
                    .buttonStyle(QuietButtonStyle()).disabled(model.openingWatch != nil || model.changingWatches.contains(watch.id))
            }
            if model.opens(watch, after: max(model.now, .now)) != nil {
                EmptyNote(title: "Resting", text: "The pages will be here when it’s this account’s turn.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let problem = watch.state.problem {
                            Text(problem).font(Theme.small).foregroundStyle(Theme.warn).padding(.vertical, 6)
                            if problem == Notion.expired {
                                Button("Get a new token…") { if let url = URL(string: Notion.tokens) { model.visit(url) } }.buttonStyle(QuietButtonStyle())
                            }
                        }
                        let warnings = watch.state.notion?.warnings ?? []
                        ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                            Text(verbatim: warning).font(Theme.small).foregroundStyle(Theme.warn).padding(.vertical, 5)
                        }
                        let rows = watch.state.notion?.pages ?? []
                        if rows.isEmpty && warnings.isEmpty && watch.state.problem == nil {
                            Text(watch.state.notion == nil ? "Checking Notion…" : "No open pages.").font(Theme.body).foregroundStyle(Theme.ink2)
                        }
                        ForEach(rows) { page in
                            let database = picks.databases.first { $0.id == page.database }?.name ?? "Notion"
                            let talk = watch.state.talks?[page.key]
                            Button {
                                if Notion.pageID(page.link) == page.id, let url = URL(string: page.link) { model.visit(url) }
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: WatchDraft.Kind.notion.symbol).foregroundStyle(model.accent.color).frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(verbatim: page.title).font(Theme.strong)
                                            Spacer(minLength: 0)
                                            if let due = page.deadline {
                                                Text(due.label(now: model.now, calendar: model.calendar)).font(Theme.smallStrong)
                                                    .foregroundStyle(due.isLate(at: model.now, calendar: model.calendar) ? Theme.late : model.accent.color).fixedSize()
                                            }
                                        }
                                        HStack(spacing: 6) {
                                            Text(verbatim: [database, page.status].compactMap { $0 }.joined(separator: " · "))
                                            TalkCount(talk: talk, model: model)
                                        }.font(Theme.small).foregroundStyle(Theme.ink2)
                                    }.lineLimit(1)
                                }.frame(height: 39).contentShape(.rect)
                            }
                            .buttonStyle(.plain).help("Open in Notion")
                            Rectangle().fill(Theme.line).frame(height: 0.5)
                        }
                    }.padding(.bottom, 52)
                }
            }
        }.padding(.horizontal, Theme.gutter)
    }
}
