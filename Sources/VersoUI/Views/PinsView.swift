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
        Button { model.pickPipeline() } label: {
            HStack(spacing: 9) {
                Image(systemName: "pin").font(.system(size: 13, weight: .medium)).foregroundStyle(model.accent.color).frame(width: 20)
                Text("Pin a pipeline").font(Theme.strong).foregroundStyle(Theme.ink)
                Text("and see here if it’s deployed").font(Theme.small).foregroundStyle(Theme.ink2)
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(model.accent.color).opacity(isHovering ? 0 : 1).padding(.trailing, 5)
            }
            .lineLimit(1).padding(.horizontal, 12).frame(height: 38).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Pin a pipeline and see here if it’s deployed")
        .background(isHovering ? Theme.hover : Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        .overlay(alignment: .trailing) { RowButtons(when: isHovering) { IconButton(symbol: "xmark", name: "Never mind pipelines", size: 22) { model.prefs.offersPins = false } }.padding(.trailing, 8) }
        .onHover { isHovering = $0 }
        .onAppear { model.preparePins() }
    }
}

struct PinsView: View {
    let model: AppModel, desk: PinDesk

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pipelines").font(Theme.smallStrong).foregroundStyle(Theme.ink2)
                Spacer()
                IconButton(symbol: "plus", name: "All pipelines…", tint: model.accent.color, size: 22) { model.pickPipeline() }
            }
            ForEach(desk.visible, id: \.self) { pin in
                Rectangle().fill(Theme.line).frame(height: 0.5)
                PinRow(model: model, desk: desk, pin: pin)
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
    let model: AppModel, desk: PinDesk, pin: Pin
    @State private var hovering = false

    private func open() { if let url = desk.state(pin)?.link { model.visit(url) } }
    private func unpin() { desk.toggle(pin, model: model) }

    var body: some View {
        let row = PinLabel(pin, desk)
        Button(action: open) { PinLine(row: row, model: model) }
        .buttonStyle(.plain).accessibilityLabel(row.spoken)
        .accessibilityAction(named: "Unpin", unpin)
        .accessibilityAction(named: "Look again") { desk.look() }
        .overlay(alignment: .bottomTrailing) { RowButtons(when: hovering) { IconButton(symbol: "pin.slash", name: "Unpin \(row.name)", size: 20, action: unpin) } }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open", action: open).disabled(row.state?.link == nil)
            Button("Look again") { desk.look() }
            Button("Unpin", action: unpin)
            Divider()
            Button("All pipelines…") { model.pickPipeline(pin.server) }
        }
    }
}

/// How one of them is doing, in two lines. The same where they are pinned and where they are chosen.
private struct PinLine: View {
    let row: PinLabel, model: AppModel

    var body: some View {
        let color = paint(row.state?.mark, model.accent.color), age = row.state?.since.map { WatchRow.ago($0, now: model.now) } ?? ""
        HStack(spacing: 9) {
            Image(systemName: row.symbol).foregroundStyle(color).frame(width: 18)
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name).font(Theme.strong).layoutPriority(1)
                    Text(row.ref).foregroundStyle(Theme.ink2)
                    Spacer(minLength: 0)
                    Text(row.word).font(Theme.smallStrong).foregroundStyle(color).fixedSize()
                }
                HStack(spacing: 6) {
                    Text(row.detail)
                    Spacer(minLength: 0)
                    Text([row.place, age].filter { !$0.isEmpty }.joined(separator: ", ")).layoutPriority(1)
                }.foregroundStyle(Theme.ink2)
            }.font(Theme.small).lineLimit(1)
        }
        .frame(height: 39).contentShape(.rect)
    }
}

/// What is going on at GitLab, straight from there. Whatever is clicked stays in Watch.
struct PinPicker: View {
    let model: AppModel, desk: PinDesk, server: String
    @State private var text = ""
    @State private var results = [Pin]()
    @State private var message = ""
    @State private var submitted: String?
    @FocusState private var typing: Bool

    /// Before anybody has typed it is the list that was asked for ahead of time.
    private var shown: [Pin] { text.isEmpty ? desk.offers[server] ?? [] : results }
    private var remark: String {
        guard text.isEmpty else { return message }
        if let trouble = desk.trouble { return trouble.rawValue }
        guard let offer = desk.offers[server] else { return "Asking GitLab…" }
        return offer.isEmpty ? "No projects found." : ""
    }

    private func pinFirst() {
        if !text.isEmpty, let first = results.first, !model.prefs.pins.contains(first) { desk.toggle(first, model: model) }
    }

    private func leave(_ next: () -> Void) { desk.picking = nil; next() }
    private func editConnection() { if let watch = model.store.watches.first(where: { $0.pinServer == server }) { leave { model.edit(watch) } } }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("GitLab pipelines").font(Theme.title)
                Spacer()
                Menu {
                    if desk.servers.count > 1 { Section("Server") { ForEach(desk.servers, id: \.self) { address in Button(Fetcher.webURL(address)?.host() ?? address) { desk.picking = address } } } }
                    if let url = Fetcher.webURL(server) { Button("Open GitLab") { model.visit(url) } }
                    Button("Connection…", action: editConnection)
                    Button("Connect another GitLab…") { leave { model.edit(WatchDraft(kind: .gitlab)) } }
                } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Theme.ink2).fixedSize().accessibilityLabel("More for GitLab")
                Button("Done") { desk.picking = nil }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Done pinning")
            }
            Field("Project, or a link from GitLab", text: $text).textFieldStyle(.plain).focused($typing)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(Theme.raised, in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line))
                .onSubmit { if results.isEmpty, !text.isEmpty { submitted = text } else { pinFirst() } }
                .onChange(of: text) { submitted = nil }
            if !remark.isEmpty { Text(remark).font(Theme.small).foregroundStyle(Theme.ink2).padding(.top, 10) }
            // The one reason to ask for it again.
            if remark == Pin.Problem.refused.rawValue { Button("Enter a new token…", action: editConnection).buttonStyle(QuietButtonStyle()) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown, id: \.self) { pin in
                        let pinned = model.prefs.pins.contains(pin), row = PinLabel(pin, desk, isPinned: pinned)
                        Button { desk.toggle(pin, model: model) } label: {
                            HStack(spacing: 10) {
                                PinLine(row: row, model: model)
                                Image(systemName: pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? model.accent.color : Theme.ink3).frame(width: 20)
                            }
                            .padding(.horizontal, 6).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityLabel("\(pinned ? "Unpin" : "Pin") \(pin.project), \(pin.ref ?? "Any branch")").accessibilityValue(row.state?.word ?? "").help(pinned ? "Unpin" : "Pin it to the top of Watch")
                        .contextMenu { Button("Open") { if let url = row.state?.link { model.visit(url) } }.disabled(row.state?.link == nil) }
                        Rectangle().fill(Theme.line).frame(height: 0.5)
                    }
                }.padding(.bottom, 52)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .onAppear { typing = true }
        .onChange(of: model.now) { if text.isEmpty { desk.prepare(server) } }
        .onChange(of: desk.servers) { if !desk.servers.contains(server) { desk.picking = desk.servers.first } }
        .task(id: [server, text, desk.asleep || !model.isOpen ? "rest" : "look"]) {
            results = []
            guard model.isOpen, !desk.asleep else { return }
            guard !text.isEmpty else { desk.prepare(server); return }
            message = "Asking GitLab…"
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                let found = try await desk.choices(text, server: server)
                guard !Task.isCancelled else { return }
                results = found
                if submitted == text { pinFirst(); submitted = nil }
                message = found.isEmpty ? "No projects found." : ""
            } catch {
                if !Task.isCancelled { message = (error as? Pin.Problem ?? .away).rawValue }
            }
        }
    }
}
