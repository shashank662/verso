import SwiftUI
import VersoCore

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

    private func tint(_ mark: Pin.State.Mark) -> Color {
        switch mark { case .good: Theme.good; case .going: model.accent.color; case .waiting: Theme.warn; case .bad: Theme.late; case .none: Theme.ink3 }
    }

    private func open() { if let url = desk.state(pin)?.link { model.visit(url) } }
    private func unpin() { desk.toggle(pin, model: model) }

    var body: some View {
        let row = PinLabel(pin, desk), color = tint(row.state?.mark ?? .none)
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

    private func pinFirst() {
        if let first = results.first, !model.prefs.pins.contains(first) { desk.toggle(first, model: model) }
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
                .onSubmit { if results.isEmpty { submitted = text } else { pinFirst() } }
                .onChange(of: text) { submitted = nil }
            if !message.isEmpty { Text(message).font(Theme.small).foregroundStyle(Theme.ink2).padding(.top, 10) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results, id: \.self) { pin in
                        let pinned = model.prefs.pins.contains(pin), ref = pin.ref ?? "Any branch"
                        Button { desk.toggle(pin, model: model) } label: {
                            HStack(spacing: 8) {
                                Text(pin.name).font(Theme.strong).layoutPriority(2)
                                Text(ref).font(Theme.small).foregroundStyle(Theme.ink2).layoutPriority(1)
                                Spacer(minLength: 0)
                                Text(pin.project.dropLast(pin.name.count + 1)).font(Theme.small).foregroundStyle(Theme.ink3).truncationMode(.head)
                                Image(systemName: pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? model.accent.color : Theme.ink3).frame(width: 20)
                            }
                            .lineLimit(1).padding(.horizontal, 10).frame(height: 34).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityLabel("\(pinned ? "Unpin" : "Pin") \(pin.project), \(ref)")
                        Rectangle().fill(Theme.line).frame(height: 0.5)
                    }
                }.padding(.bottom, 52)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .onAppear { typing = true }
        .onChange(of: desk.servers) { if !desk.servers.contains(server) { desk.picking = desk.servers.first } }
        .task(id: [server, text, desk.asleep || !model.isOpen ? "rest" : "look"]) {
            results = []
            guard model.isOpen, !desk.asleep else { return }
            message = "Asking GitLab…"
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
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
