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
                IconButton(symbol: "plus", name: "Pin a pipeline…", tint: model.accent.color, size: 22) { model.pickPipeline() }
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
        let row = PinLabel(pin, desk), color = paint(row.state?.mark, model.accent.color)
        let age = row.state?.since.map { WatchRow.ago($0, now: model.now) } ?? ""
        Button(action: open) {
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
            Button("Pin a pipeline…") { model.pickPipeline(pin.server) }
        }
    }
}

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
        guard let offer = desk.offers[server] else { return desk.trouble?.rawValue ?? "Asking GitLab…" }
        return offer.isEmpty ? "No projects found." : ""
    }

    private func pinFirst() {
        if !text.isEmpty, let first = results.first, !model.prefs.pins.contains(first) { desk.toggle(first, model: model) }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Pin a pipeline").font(Theme.title)
                Spacer()
                if desk.servers.count > 1 {
                    Menu {
                        ForEach(desk.servers, id: \.self) { address in Button(address) { desk.picking = address } }
                    } label: { Text(Fetcher.webURL(server)?.host() ?? server).lineLimit(1) }.frame(maxWidth: 150)
                }
                Button("Done") { desk.picking = nil }.buttonStyle(QuietButtonStyle()).accessibilityLabel("Done pinning")
            }
            Field("Project, or a link from GitLab", text: $text).textFieldStyle(.plain).focused($typing)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(Theme.raised, in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line))
                .onSubmit { if results.isEmpty, !text.isEmpty { submitted = text } else { pinFirst() } }
                .onChange(of: text) { submitted = nil }
            if !remark.isEmpty { Text(remark).font(Theme.small).foregroundStyle(Theme.ink2).padding(.top, 10) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown, id: \.self) { pin in
                        let pinned = model.prefs.pins.contains(pin), ref = pin.ref ?? "Any branch", state = desk.state(pin)
                        Button { desk.toggle(pin, model: model) } label: {
                            HStack(spacing: 8) {
                                Text(pin.name).font(Theme.strong).layoutPriority(2)
                                Text(ref).font(Theme.small).foregroundStyle(Theme.ink2).layoutPriority(1)
                                Spacer(minLength: 0)
                                if let state { Text(state.word).font(Theme.smallStrong).foregroundStyle(paint(state.mark, model.accent.color)).fixedSize() } else {
                                    Text(pin.project.dropLast(pin.name.count + 1)).font(Theme.small).foregroundStyle(Theme.ink3).truncationMode(.head)
                                }
                                Image(systemName: pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? model.accent.color : Theme.ink3).frame(width: 20)
                            }
                            .lineLimit(1).padding(.horizontal, 10).frame(height: 34).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityLabel("\(pinned ? "Unpin" : "Pin") \(pin.project), \(ref)").accessibilityValue(state?.word ?? "").help(pin.project)
                        Rectangle().fill(Theme.line).frame(height: 0.5)
                    }
                }.padding(.bottom, 52)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .onAppear { typing = true }
        // GitLab may be out of reach for a moment.
        .onChange(of: model.now) { if text.isEmpty, desk.offers[server] == nil { desk.prepare(server) } }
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
