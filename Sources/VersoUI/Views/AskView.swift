import VersoCore
import SwiftUI

/// Questions to the assistants on this Mac, and what they say.
struct AskView: View {
    let model: AppModel

    var body: some View {
        Group {
            if let chat = model.ask.chat { ChatPage(chat: chat, model: model).id(chat.id) } else { ChatList(model: model) }
        }
        .onChange(of: model.isOpen, initial: true) {
            // Nobody says that the pointer has left when the panel closes under it.
            guard model.isOpen else { model.ask.sessions.isAimedAt = false; return }
            model.lookAround(); model.ask.markRead(); model.ask.lookForThreads()
        }
        .onChange(of: model.ask.open) { if model.ask.open == nil { model.ask.lookForThreads() } }
    }
}

/// Who is asked, and for T3 Code about which project.
struct AssistantChips: View {
    let model: AppModel

    var body: some View {
        let desk = model.ask
        FlowLayout(spacing: 6) {
            ForEach(desk.assistants) { who in FilterChip(title: who.title, isOn: desk.current == who) { desk.current = who } }
            if desk.current == .t3code {
                Menu {
                    ForEach(desk.folders, id: \.self) { folder in
                        Toggle(Self.name(folder), isOn: Binding { desk.folder == folder } set: { _ in desk.folder = folder })
                    }
                    if !desk.folders.isEmpty { Divider() }
                    Button("Choose a project…") { model.actions.chooseFolder() }
                    if !desk.folder.isEmpty { Button("Forget “\(Self.name(desk.folder))”") { desk.forgetFolder(desk.folder) } }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder").font(.system(size: 10.5, weight: .medium))
                        Text(desk.folder.isEmpty ? "Choose a project…" : Self.name(desk.folder)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.ink3)
                    }
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 6).frame(height: 25).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Theme.ink2).frame(maxWidth: 170).fixedSize()
                .accessibilityLabel(desk.folder.isEmpty ? "Choose a project" : "Project \(Self.name(desk.folder))")
            }
        }
    }

    private static func name(_ folder: String) -> String { URL(filePath: folder).lastPathComponent }
}

// MARK: The list

private struct ChatList: View {
    let model: AppModel

    var body: some View {
        let desk = model.ask
        VStack(spacing: 0) {
            Composer(prompt: "Ask \(desk.current.title)…", text: desk.draft(), focusRequest: model.focusRequest, submit: send) {
                IconButton(symbol: "arrow.up.circle.fill", name: "Ask", tint: model.accent.color, size: 28, action: send)
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 8)
            if desk.offersSessions { PlaceSwitch(model: model).padding(.horizontal, Theme.gutter).padding(.bottom, 8) }
            if desk.offersSessions, desk.sessions.isShown { SessionList(model: model, desk: desk.sessions) } else { chats }
        }
    }

    @ViewBuilder private var chats: some View {
        let desk = model.ask, entries = desk.entries
        VStack(spacing: 0) {
            AssistantChips(model: model).padding(.horizontal, Theme.gutter).padding(.bottom, 8)
            if let problem = desk.signedOut.contains(desk.current) ? desk.current.signedOut : desk.threadsProblem { Text(problem).font(Theme.small).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.bottom, 8) }
            if desk.needsFolder {
                EmptyNote(title: "Which project?", text: "Threads in T3 Code belong to a project. Choose the folder of one that you have there.")
                Button("Choose a project…") { model.actions.chooseFolder() }.buttonStyle(PrimaryButtonStyle()).padding(.top, -44)
            } else if entries.isEmpty {
                if desk.isLooking { ProgressView().controlSize(.small).padding(.top, 56) } else {
                    EmptyNote(title: "Nothing asked yet", text: desk.current == .t3code ? "What you ask here becomes a thread in T3 Code. It works in the project itself, as if you had started it there." : "The answer comes here, and no app opens. You can close me meanwhile: I’ll tell you when it’s there.")
                }
            } else {
                ScrollView { LazyVStack(spacing: 0) { ForEach(entries) { ChatRow(entry: $0, model: model) } }.padding(.bottom, 48) }
            }
        }
    }

    private func send() { if model.ask.begin(model.ask.drafts[0] ?? "", shows: true) { model.sent(model.ask.draft(0)) } }
}

/// Verso's own chats, or what there is already in the apps.
private struct PlaceSwitch: View {
    let model: AppModel

    var body: some View {
        let sessions = model.ask.sessions
        HStack(spacing: 6) {
            PageSwitch(pages: [("Chats", 0, false), ("On this Mac", sessions.all.count, false)], selected: sessions.isShown ? 1 : 0, key: model.key) { sessions.isShown = $0 == 1 }
            Spacer()
            if sessions.isShown {
                if sessions.isWaiting, !sessions.isLooking { Text("The list has changed").font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1).help("You see it once the pointer leaves the list.") }
                if sessions.isLooking { ProgressView().controlSize(.small).frame(width: 26, height: 26).accessibilityLabel("Looking for sessions") }
                else { IconButton(symbol: "arrow.clockwise", name: "Look again") { sessions.look() } }
            }
        }
    }
}

private struct SessionList: View {
    let model: AppModel
    @Bindable var desk: SessionDesk
    @FocusState private var isFocused: Bool

    var body: some View {
        let shown = desk.shown
        VStack(spacing: 0) {
            if !desk.all.isEmpty { filters.padding(.horizontal, Theme.gutter).padding(.bottom, 6) }
            if let warning = desk.warning {
                Text(warning).font(Theme.small).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.bottom, 6)
            }
            if desk.all.isEmpty {
                if desk.isLooking { ProgressView().controlSize(.small).padding(.top, 56) }
                else { EmptyNote(title: "No sessions yet", text: desk.places.isEmpty ? "What you begin in Claude Code, Codex or T3 Code shows up here." : "I looked in \(desk.places.formatted(.list(type: .and).locale(Locale(identifier: "en")))).") }
            } else if shown.isEmpty {
                EmptyNote(title: "Nothing found", text: "No title or folder has that in it.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { SessionRow(session: $0, model: model) }
                        if desk.leftOut > 0 { note("Threads from \(folders(desk.leftOut)) may be missing. T3 Code couldn’t say which project they belong to.") }
                        if desk.beyond > 0 { note("I ask about \(AssistantTools.others) projects besides those you chose. Threads from \(folders(desk.beyond)) are left out. Choose their projects under Chats, T3 Code.") }
                    }
                    .padding(.bottom, 48)
                }
                .onHover { desk.isAimedAt = $0 }
                .onDisappear { desk.isAimedAt = false }
            }
        }
        // Whatever comes next takes the rest of the page, so nothing jumps while somebody types.
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func folders(_ count: Int) -> String { count == 1 ? "1 folder" : "\(count) folders" }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.small).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.top, 8)
    }

    private var filters: some View {
        HStack(spacing: 6) {
            SearchField(prompt: "Title or folder", text: $desk.text, focus: $isFocused)
            if desk.apps.count > 1 {
                Menu {
                    Toggle("All apps", isOn: Binding { desk.app == nil } set: { _ in desk.app = nil })
                    Divider()
                    ForEach(desk.apps) { who in
                        Toggle(AssistantSession.app(who), isOn: Binding { desk.app == who } set: { _ in desk.app = who })
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(desk.app.map(AssistantSession.app) ?? "All apps").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.ink3)
                    }
                    .font(Theme.smallStrong).foregroundStyle(Theme.ink2).padding(.horizontal, 6).frame(height: 26).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Which app").accessibilityValue(desk.app.map(AssistantSession.app) ?? "All apps")
            }
        }
    }
}

private struct SessionRow: View {
    let session: AssistantSession
    let model: AppModel
    @State private var isHovering = false

    var body: some View {
        let place = session.folderName.isEmpty ? session.app : "\(session.folderName) · \(session.app)"
        Button { model.open(session) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title).font(.system(size: 13.5)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                    // The app is at the end, so a long folder gives way in the middle.
                    Text(place).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(model.when(session.date)).font(Theme.small).foregroundStyle(Theme.ink3).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, Theme.gutter).frame(height: 42)
            .background(isHovering ? Theme.hover.opacity(0.6) : .clear).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .accessibilityLabel(session.title).accessibilityValue("\(place), \(model.when(session.date))").accessibilityHint("Opens it in \(session.app)")
        .rowMenu("More for this session") {
            Button("Open in \(session.app)") { model.open(session) }
            if session.command != nil { Button("Copy the command") { model.copyCommand(session) } }
        }
    }
}

private extension AppModel {
    /// The time today, and the day before that.
    func when(_ date: Date) -> String {
        guard date > .distantPast else { return "" }
        return calendar.isDate(date, inSameDayAs: now) ? date.formatted(.dateTime.hour().minute()) : date.formatted(.dateTime.day().month(.abbreviated))
    }
}

private struct ChatRow: View {
    let entry: AskDesk.Entry
    let model: AppModel
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                ZStack {
                    if entry.isBusy { ProgressView().controlSize(.mini).scaleEffect(0.8) } else { Circle().fill(entry.isUnread ? model.accent.color : Theme.ink3.opacity(0.35)).frame(width: 6, height: 6) }
                }
                .frame(width: 12)
                Text(entry.title.rowPreview).font(.system(size: 13.5, weight: entry.isUnread ? .semibold : .regular)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                Text(model.when(entry.date)).font(Theme.small).foregroundStyle(Theme.ink3).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, Theme.gutter).frame(height: 31)
            .background(isHovering ? Theme.hover.opacity(0.6) : .clear).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .accessibilityLabel(entry.title.rowPreview).accessibilityValue(entry.isBusy ? "Working" : entry.isUnread ? "New answer" : "")
        .rowMenu("More for this chat", available: entry.thread == nil) {
            Button("Open", action: open)
            // A thread stays in T3 Code whatever happens here, so there is nothing to delete.
            if let chat = entry.chat, entry.thread == nil { Divider(); Button("Delete", role: .destructive) { model.deleteChat(chat) } }
        }
    }

    private func open() { if let chat = entry.chat { model.ask.show(chat) } else if let thread = entry.thread { model.ask.show(thread) } }
}

// MARK: One chat

private struct ChatPage: View {
    let chat: Chat
    let model: AppModel
    /// Of the part in which the conversation is.
    @State private var room: CGFloat = 0

    /// A question and what came back.
    private struct Exchange: Identifiable { let id: Int; var messages: [ChatMessage] }
    private var exchanges: [Exchange] {
        var all: [Exchange] = []
        for message in model.ask.messages { if message.isMine || all.isEmpty { all.append(Exchange(id: message.id, messages: [message])) } else { all[all.count - 1].messages.append(message) } }
        return all
    }

    var body: some View {
        let desk = model.ask, isBusy = desk.isBusy(chat.id)
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                BackButton(name: "All chats") { desk.show(nil) }
                Text(chat.title.rowPreview).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                if model.canVisit(chat) {
                    Button { model.visit(chat) } label: {
                        HStack(spacing: 4) { Text(chat.assistant.title); Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .semibold)) }
                            .font(Theme.smallStrong).foregroundStyle(Theme.ink2).padding(.horizontal, 6).frame(height: 24).contentShape(.rect)
                    }
                    .buttonStyle(.plain).help(chat.assistant == .claude ? "Opens a new chat in the Claude app with your last question already typed" : "Opens this in \(chat.assistant.title)").accessibilityLabel("Open in \(chat.assistant.title)")
                } else { Text(chat.assistant.title).font(Theme.small).foregroundStyle(Theme.ink3) }
            }
            .padding(.leading, Theme.gutter).padding(.trailing, Theme.gutter - 6).padding(.bottom, 4)
            conversation
            Composer(prompt: "Reply…", text: desk.draft(chat.id), focusRequest: model.focusRequest, submit: send) {
                if isBusy { IconButton(symbol: "stop.circle.fill", name: chat.assistant.worksAlone ? "Stop waiting. The thread goes on in \(chat.assistant.title)" : "Stop", tint: Theme.ink2, size: 28) { desk.stop(chat.id) } }
                else { IconButton(symbol: "arrow.up.circle.fill", name: "Send", tint: model.accent.color, size: 28, action: send) }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 14)
        }
    }

    private func send() { if model.ask.reply(model.ask.drafts[chat.id] ?? "") { model.sent(model.ask.draft(chat.id)) } }

    /// The last question is at the top, with the answer growing below it. Nothing scrolls away while somebody reads.
    private var conversation: some View {
        let exchanges = exchanges, last = exchanges.last?.id
        return ScrollViewReader { reader in
            ScrollView {
                if exchanges.isEmpty, model.ask.isReading { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40) }
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.ask.hasEarlier {
                        Button("Show earlier") { model.ask.showEarlier() }.font(Theme.smallStrong)
                    }
                    ForEach(exchanges) { exchange in
                        VStack(alignment: .leading, spacing: 9) { ForEach(exchange.messages) { message in if message.isMine { Asked(text: message.body) } else { Answer(message: message, chat: chat, model: model) } } }
                            .frame(maxWidth: .infinity, minHeight: exchange.id == last ? max(room - 8, 0) : 0, alignment: .topLeading)
                    }
                }
                .padding(.horizontal, Theme.gutter).padding(.top, 4)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            .task(id: [last ?? 0, room > 0 ? 1 : 0]) {
                guard let last, room > 0 else { return }
                // Once it is laid out
                for wait in [0, 60] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    if Task.isCancelled { return }
                    reader.scrollTo(last, anchor: .top)
                }
            }
        }
        // What an assistant wrote may lead to pages on the web, and to nothing on this Mac.
        .environment(\.openURL, OpenURLAction { url in if let page = Fetcher.webLink(url.absoluteString) { model.visit(page) }; return .handled })
    }
}

private struct Asked: View {
    let text: String
    @State private var isOpen = false

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 44)
            let words = Text(IdeaRow.linked(isOpen ? text : text.rowPreview)).font(.system(size: 13)).lineSpacing(1.5)
            Group {
                if isOpen {
                    words.textSelection(.enabled)
                } else {
                    // The preview sets the height. Only a question that doesn't fit needs a button.
                    let preview = words.lineLimit(6)
                    preview.hidden().overlay {
                        ViewThatFits(in: .vertical) {
                            words.lineLimit(7).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            Button { isOpen = true } label: { preview.contentShape(.rect) }
                                .buttonStyle(.plain).accessibilityLabel("Show full question").accessibilityValue(text.rowPreview)
                        }
                    }
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Theme.raised, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
        }
    }
}

private struct Answer: View {
    let message: ChatMessage
    let chat: Chat
    let model: AppModel

    var body: some View {
        let text = model.ask.body(of: message)
        VStack(alignment: .leading, spacing: 7) {
            if !text.isEmpty { AnswerText(text: text, copy: model.copy) }
            switch message.state {
            case .done: if !text.isEmpty { IconButton(symbol: "doc.on.doc", name: "Copy this answer", tint: Theme.ink3, size: 22) { model.copy(text) }.padding(.leading, -5) }
            case .running: HStack(spacing: 7) { ProgressView().controlSize(.mini); Text(chat.assistant.worksAlone ? "Working on it…" : text.isEmpty ? "Thinking…" : "Writing…").font(Theme.small).foregroundStyle(Theme.ink3) }
            case .asks: note(text.isEmpty ? "It has a question for you. Open it in \(chat.assistant.title) to see it, or answer here." : "It waits for your answer.", Theme.warn, nil)
            case .failed: note(message.problem, [AskDesk.stopped, AskDesk.stoppedWaiting].contains(message.problem) ? Theme.ink3 : Theme.warn, ["", AskDesk.Mark.unsure].contains(message.run) ? "Try again" : "Look again")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String, _ tint: Color, _ again: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text).font(.system(size: 12.5)).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
            if let again { Button(again) { model.ask.retry(message) }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(model.accent.color).fixedSize().disabled(model.ask.isBusy(chat.id)) }
        }
    }
}

/// A text in Markdown, as it is written in the narrow panel.
struct AnswerText: View {
    let text: String
    let copy: (String) -> Void
    @State private var isOpen = false

    var body: some View {
        // An answer is there to be read, so only one far longer than assistants write is cut.
        let preview = text.cut(to: 20_000)
        VStack(alignment: .leading, spacing: 7) {
            // While an answer grows, only its last part changes.
            let blocks = Markdown.blocks(isOpen ? text : preview)
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                // The preview may end inside a code block. Only offer to copy a complete block.
                let complete = isOpen || preview == text || index < blocks.count - 1
                Part(block: block, complete: complete, copy: copy).equatable()
            }
            if preview != text {
                Button(isOpen ? "Show less" : "Show all") { isOpen.toggle() }.buttonStyle(.plain).font(Theme.smallStrong)
            }
        }
    }

    private struct Part: View, Equatable {
        let block: Markdown.Block
        let complete: Bool
        let copy: (String) -> Void
        nonisolated static func == (a: Part, b: Part) -> Bool { a.block == b.block && a.complete == b.complete }

        var body: some View {
            switch block {
            case .text(let text): words(text)
            case .heading(let text): words(text).fontWeight(.semibold).padding(.top, 3)
            case .quote(let text): words(text).foregroundStyle(Theme.ink2).padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(Theme.line).frame(width: 2.5) }
            case .rule: Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 3)
            case .item(let marker, let depth, let text):
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(marker).monospacedDigit().foregroundStyle(Theme.ink3).frame(minWidth: 12, alignment: .trailing)
                    words(text)
                }
                .font(.system(size: 13)).padding(.leading, CGFloat(depth) * 14)
            case .code(let code):
                ScrollView(.horizontal) { Text(code).font(.system(size: 11.5, design: .monospaced)).lineSpacing(1.5).textSelection(.enabled).fixedSize().padding(.leading, 10).padding(.trailing, 32).padding(.vertical, 8) }
                    .scrollIndicators(.never)
                    .background(Theme.raised, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
                    .overlay(alignment: .topTrailing) {
                        if complete { IconButton(symbol: "doc.on.doc", name: "Copy this code", tint: Theme.ink3, size: 22) { copy(code) }.background(Theme.raised, in: .circle).padding(3) }
                    }
            case .table(let rows):
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, cell in words(cell).fontWeight(i == 0 ? .semibold : .regular) } }
                    }
                }
                .font(.system(size: 12))
            }
        }

        private func words(_ text: String) -> some View { Text(Markdown.inline(text)).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}
