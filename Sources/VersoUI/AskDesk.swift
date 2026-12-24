import AppKit
import VersoCore
import Observation
import SwiftUI

/// Asks the assistants and keeps what they say. It goes on while the panel is closed.
@MainActor @Observable
final class AskDesk {
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private let line: any AssistantLine

    /// Those that are on this Mac.
    private(set) var assistants: [Assistant] = []
    /// The chat on screen. nil is the list, where new ones begin.
    private(set) var open: Int?
    /// What was said in it.
    private(set) var messages: [ChatMessage] = []
    /// What has been said so far in answers that are still on their way.
    private(set) var live: [Int: String] = [:]
    /// Half-written questions, by chat. 0 is for a new one.
    var drafts: [Int: String] = [:]
    /// The threads of the project, as T3 Code has them. nil until it has said so.
    private(set) var threads: [AssistantThread]?
    private(set) var threadsProblem: String?
    private(set) var isLooking = false
    /// The first look at a thread that was begun in T3 Code.
    private(set) var isReading = false

    private struct Work { let chat: Int, talking: Task<Void, Never> }
    /// Answers on their way.
    private var running: [Int: Work] = [:]
    @ObservationIgnored private var newest: [Int: String] = [:]
    @ObservationIgnored private var showing: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var looking: Task<Void, Never>?

    /// Whether somebody is looking at the chat that is open here.
    @ObservationIgnored var isWatched: () -> Bool = { false }
    /// An answer, or the reason why there is none, has come while nobody was looking.
    @ObservationIgnored var answered: (Chat, ChatMessage) -> Void = { _, _ in }

    init(store: Store, prefs: Preferences, line: any AssistantLine) {
        (self.store, self.prefs, self.line) = (store, prefs, line)
        lookAround()
    }

    /// Somebody may have installed one meanwhile.
    func lookAround() {
        let here = Assistant.allCases.filter(line.isHere)
        if here != assistants { assistants = here }
    }

    var isAvailable: Bool { prefs.asks && !assistants.isEmpty }
    /// The one that a new question goes to.
    var current: Assistant {
        get { assistants.contains(prefs.asksWhom) ? prefs.asksWhom : assistants.first ?? .claude }
        set { prefs.asksWhom = newValue; lookForThreads() }
    }
    /// Why nothing can be asked yet. T3 Code has to know which project it is about.
    var needsFolder: Bool { current == .t3code && prefs.askFolder.isEmpty }

    var chat: Chat? { open.flatMap { id in store.chats.first { $0.id == id } } }
    func isBusy(_ chat: Int) -> Bool { running.values.contains { $0.chat == chat } }
    /// What there is of an answer right now.
    func body(of message: ChatMessage) -> String { live[message.id] ?? message.body }

    func draft(_ chat: Int = 0) -> Binding<String> { Binding { self.drafts[chat] ?? "" } set: { self.drafts[chat] = $0.isEmpty ? nil : $0 } }

    // MARK: Asking

    /// Begins a new chat. Returns false when nothing was asked, so that the words stay where they were typed.
    @discardableResult
    func begin(_ text: String, shows: Bool) -> Bool {
        let who = current, text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, assistants.contains(who), !needsFolder else { return false }
        let place = who == .t3code ? prefs.askFolder : ""
        guard let new = store.ask(text, in: nil, begins: (who, place)) else { return false }
        if shows { show(new.chat) }
        ask(.init(who, text, place: place), new.answer, new.chat)
        return true
    }

    /// Says something in the chat that is open.
    @discardableResult
    func reply(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let chat, !text.isEmpty, !isBusy(chat.id) else { return false }
        let before = messages
        guard let new = store.ask(text, in: chat.id) else { return false }
        messages += [ChatMessage(id: new.question, isMine: true, body: text), ChatMessage(id: new.answer, isMine: false, body: "", state: .running)]
        ask(question(text, in: chat, after: before), new.answer, chat.id)
        return true
    }

    /// Asks once more. A thread that merely wasn't waited for goes on over there, and asking again would have it done twice.
    func retry(_ answer: ChatMessage) {
        guard let chat, !isBusy(chat.id), let i = messages.firstIndex(where: { $0.id == answer.id }), store.setAnswer(answer.id, in: chat.id, "", .running, isUnread: false) else { return }
        (messages[i].body, messages[i].state, messages[i].problem) = ("", .running, "")
        if chat.assistant.worksAlone, !chat.session.isEmpty, !answer.run.isEmpty { follow(answer, chat); return }
        guard let asked = messages[..<i].lastIndex(where: \.isMine) else { return settle(answer.id, .failed, "The question is gone.") }
        ask(question(messages[asked].body, in: chat, after: Array(messages[..<asked])), answer.id, chat.id)
    }

    private func question(_ text: String, in chat: Chat, after before: [ChatMessage]) -> AssistantQuestion {
        // As much as anybody would need to go on, and not more than it can read.
        let said = before.filter { !$0.body.isEmpty }.suffix(12).map { ($0.isMine ? "Me: " : "You: ") + WatchJudge.clip($0.body, to: 6000) }
        let retold = said.isEmpty ? text : "This is what we have said so far:\n\n\(said.joined(separator: "\n\n"))\n\nNow I say: \(text)"
        // Nothing has come back yet in a chat without a name, so there is nothing to go on with.
        return AssistantQuestion(chat.assistant, chat.session.isEmpty && chat.assistant != .t3code ? retold : text, session: chat.session, place: chat.place, retold: retold)
    }

    private func ask(_ question: AssistantQuestion, _ answer: Int, _ chat: Int) { listen(to: answer, in: chat) { [line] in await line.ask(question, heard: $0) } }
    private func follow(_ answer: ChatMessage, _ chat: Chat) {
        let run = answer.run == Self.unnamed ? "" : answer.run
        listen(to: answer.id, in: chat.id) { [line] in await line.follow(chat.session, run: run, heard: $0) }
    }

    /// For an answer that is on its way although the tool gave it no name.
    private static let unnamed = "?"

    private func listen(to answer: Int, in chat: Int, _ talk: @escaping @Sendable (@escaping AssistantLine.Heard) async -> Void) {
        let (events, mouth) = AsyncStream.makeStream(of: AssistantEvent.self)
        running[answer] = Work(chat: chat, talking: Task { await talk { mouth.yield($0) }; mouth.finish() })
        Task { [weak self] in
            for await event in events { self?.hear(event, answer, chat) }
            // It ended without saying how. That only happens when somebody stopped it.
            self?.settle(answer, .failed, "Stopped.", isExpected: true)
        }
    }

    private func hear(_ event: AssistantEvent, _ answer: Int, _ chat: Int) {
        guard running[answer] != nil else { return }
        switch event {
        case .began(let session, let run, let link):
            let name = run.isEmpty ? Self.unnamed : run
            store.setChat(chat, session: session, link: link, answer: answer, run: name)
            if let i = messages.firstIndex(where: { $0.id == answer }) { messages[i].run = name }
        case .text(let text):
            newest[answer] = text
            // A dozen times a second is as quick as anybody reads. The first words are there at once.
            guard showing[answer] == nil else { return }
            live[answer] = text
            showing[answer] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                showing[answer] = nil
                if let text = newest[answer], live[answer] != text { live[answer] = text }
            }
        case .done: settle(answer, .done)
        case .asks: settle(answer, .asks)
        case .failed(let problem): settle(answer, .failed, problem)
        }
    }

    /// This was all.
    private func settle(_ answer: Int, _ state: ChatMessage.State, _ problem: String = "", isExpected: Bool = false) {
        guard let chat = running.removeValue(forKey: answer)?.chat else { return }
        showing.removeValue(forKey: answer)?.cancel()
        let text = newest.removeValue(forKey: answer) ?? "", isSeen = isExpected || (open == chat && isWatched())
        let isSaved = store.setAnswer(answer, in: chat, text, state, problem: problem, isUnread: !isSeen)
        // What could not be saved can be read here for as long as Verso runs.
        live[answer] = isSaved ? nil : text
        var settled = ChatMessage(id: answer, isMine: false, body: text, state: state, problem: problem)
        if let i = messages.firstIndex(where: { $0.id == answer }) { settled.run = messages[i].run; messages[i] = settled }
        if !isSeen, let chat = store.chats.first(where: { $0.id == chat }) { answered(chat, settled) }
    }

    /// Stops the answer that is on its way in this chat. A thread in T3 Code goes on, and is only not waited for any more.
    func stop(_ chat: Int) { for work in running.values where work.chat == chat { work.talking.cancel() } }

    // MARK: Looking at one

    func show(_ chat: Int?) {
        (open, isReading) = (chat, false)
        messages = chat.map(store.messages(of:)) ?? []
        markRead()
        guard let chat = self.chat, chat.assistant == .t3code, !chat.session.isEmpty, !isBusy(chat.id), messages.last.map({ $0.state == .done }) ?? true else { return }
        // What was said over there meanwhile.
        isReading = messages.isEmpty
        Task { [line] in
            let said = await line.said(in: chat.session)
            guard open == chat.id else { return }
            isReading = false
            guard let said, !said.isEmpty, !isBusy(chat.id), said.map(\.text).suffix(messages.count) != messages.map(\.body)[...] || messages.isEmpty else { return }
            messages = said.enumerated().map { i, one in ChatMessage(id: -1 - i, isMine: one.isMine, body: one.text, run: one.run) }
        }
    }

    func markRead() { if let open, isWatched() { store.markChatRead(open) } }

    /// Opens a thread that was begun in T3 Code.
    func show(_ thread: AssistantThread) {
        if let known = store.chats.first(where: { $0.assistant == .t3code && $0.session == thread.id }) { show(known.id); return }
        if let new = store.addChat(.t3code, title: thread.title, session: thread.id, place: prefs.askFolder, link: thread.link) { show(new) }
    }

    /// Hides a chat. What is still on its way there is stopped.
    func delete(_ chat: Int) -> Bool {
        stop(chat)
        guard store.setChatDeleted(chat, true) else { return false }
        if open == chat { show(nil) }
        return true
    }
    func restore(_ chat: Int) { store.setChatDeleted(chat, false) }

    // MARK: The list

    struct Entry: Identifiable, Equatable { let id: String; var title: String, date: Date, isBusy: Bool, isUnread: Bool, chat: Int?, thread: AssistantThread? }

    /// The chats with whoever is chosen, the latest first. In T3 Code those are the threads of the project, wherever they were begun.
    var entries: [Entry] {
        func entry(_ chat: Chat, _ thread: AssistantThread? = nil) -> Entry {
            Entry(id: "chat-\(chat.id)", title: thread.map { $0.title.isEmpty ? chat.title : $0.title } ?? chat.title, date: max(chat.updatedAt, thread?.date ?? .distantPast), isBusy: isBusy(chat.id) || thread?.isBusy == true, isUnread: chat.isUnread, chat: chat.id, thread: thread)
        }
        let who = current, own = store.chats.filter { $0.assistant == who }
        guard who == .t3code else { return own.map { entry($0) } }
        let here = own.filter { $0.place == prefs.askFolder }, known = Dictionary(here.map { ($0.session, $0) }, uniquingKeysWith: { first, _ in first })
        guard let threads else { return here.map { entry($0) } }
        // One that was put away over there is not brought up again, unless there is something to read or it has only just begun.
        let missing = here.filter { chat in !threads.contains { $0.id == chat.session } && (chat.isUnread || isBusy(chat.id) || chat.session.isEmpty) }
        return (missing.map { entry($0) } + threads.map { thread in
            known[thread.id].map { entry($0, thread) } ?? Entry(id: thread.id, title: thread.title.isEmpty ? "Thread" : thread.title, date: thread.date, isBusy: thread.isBusy, isUnread: false, chat: nil, thread: thread)
        }).sorted { $0.date > $1.date }
    }

    /// Asks T3 Code which threads there are. Only while somebody wants to see them.
    func lookForThreads() {
        looking?.cancel()
        let folder = prefs.askFolder
        guard isAvailable, current == .t3code, !folder.isEmpty else { (threads, threadsProblem, isLooking) = (nil, nil, false); return }
        isLooking = threads == nil
        looking = Task { [line] in
            let found = await line.threads(in: folder)
            guard !Task.isCancelled else { return }
            isLooking = false
            switch found {
            case .success(let all): (threads, threadsProblem) = (Array(all.prefix(80)), nil)
            case .failure(let problem): (threads, threadsProblem) = (nil, problem.message)
            }
        }
    }

    // MARK: Projects

    var folder: String {
        get { prefs.askFolder }
        set {
            guard newValue != prefs.askFolder else { return }
            prefs.askFolder = newValue
            if !newValue.isEmpty, !prefs.askFolders.contains(newValue) { prefs.askFolders.append(newValue) }
            (threads, threadsProblem) = (nil, nil)
            lookForThreads()
        }
    }
    var folders: [String] { prefs.askFolders }
    func forgetFolder(_ folder: String) {
        prefs.askFolders.removeAll { $0 == folder }
        if self.folder == folder { self.folder = prefs.askFolders.first ?? "" }
    }

    // MARK: Coming and going

    /// Goes on waiting for what was on its way when Verso was closed.
    func pickUp() {
        for (chat, answer) in store.unfinishedAnswers() where running[answer.id] == nil {
            if let known = store.chats.first(where: { $0.id == chat }), known.assistant.worksAlone, !known.session.isEmpty { follow(answer, known) }
            else { store.setAnswer(answer.id, in: chat, answer.body, .failed, problem: Self.interrupted, isUnread: false) }
        }
    }
    private static let interrupted = "Verso was closed before the answer came."

    /// Verso is about to end. The tools must not go on without it, and what has been said so far is kept.
    func leave() {
        looking?.cancel()
        for (answer, work) in running {
            work.talking.cancel()
            // Threads are picked up again the next time.
            if store.chats.first(where: { $0.id == work.chat }).map({ $0.assistant.worksAlone && !$0.session.isEmpty }) == true { continue }
            store.setAnswer(answer, in: work.chat, newest[answer] ?? "", .failed, problem: Self.interrupted, isUnread: false)
        }
        running = [:]
    }
}

/// Nobody at the other end.
struct DeadLine: AssistantLine {
    func isHere(_ assistant: Assistant) -> Bool { false }
    func ask(_ question: AssistantQuestion, heard: @escaping Heard) async { heard(.failed("There is nobody to ask.")) }
    func follow(_ session: String, run: String, heard: @escaping Heard) async { heard(.failed("There is nobody to ask.")) }
    func threads(in place: String) async -> Result<[AssistantThread], CheckProblem> { .success([]) }
    func said(in session: String) async -> [AssistantThread.Said]? { nil }
}
