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
    let sessions: SessionDesk
    let prompts: PromptDesk

    /// Those that are on this Mac.
    private(set) var assistants: [Assistant] = []
    private(set) var signedOut: Set<Assistant> = []
    var showsAssistants = false
    @ObservationIgnored private var checking: [Assistant: Task<Void, Never>] = [:]
    @ObservationIgnored private var checkAfter: [Assistant: ContinuousClock.Instant] = [:]
    /// The chat on screen. nil is the list, where new ones begin.
    private(set) var open: Int?
    /// What was said in it.
    private(set) var messages: [ChatMessage] = []
    private(set) var hasEarlier = false
    /// What has been said so far in answers that are still on their way.
    private(set) var live: [Int: String] = [:]
    /// Half-written questions, by chat. 0 is for a new one.
    var drafts: [Int: String] = [:] { didSet { draftChanged() } }
    @ObservationIgnored var draftChanged: () -> Void = {}
    /// The threads of the project, as T3 Code has them. nil until it has said so.
    private(set) var threads: [AssistantThread]?
    private(set) var threadsProblem: String?
    private(set) var isLooking = false
    /// The first look at a thread that was begun in T3 Code.
    private(set) var isReading = false

    /// What is known of an answer in T3 Code that has no name yet.
    enum Mark {
        /// The question went out, and nothing has been heard of it. It may have arrived or not.
        static let unsure = "?"
        /// It has arrived, but the tool didn't say what it calls the answer.
        static let unnamed = "~"
    }
    /// One attempt to get an answer. A later one for the same answer has another number. `before` is what it had said when it asked
    /// something itself: that stands above already.
    private struct Work { let chat: Int, attempt: Int, talking: Task<Void, Never>, before: String?; var run: String }
    /// Answers on their way.
    private var running: [Int: Work] = [:]
    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var newest: [Int: String] = [:]
    @ObservationIgnored private var showing: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private(set) var reading: Task<Void, Never>?
    /// Answers that are complete but could not be saved. They can be read here, and saving is tried again now and then.
    @ObservationIgnored private var unsaved: [Int: (chat: Int, message: ChatMessage, isUnread: Bool)] = [:]

    /// Whether somebody is looking at the chat that is open here.
    @ObservationIgnored var isWatched: () -> Bool = { false }
    @ObservationIgnored var retrying: (Int) -> Void = { _ in }
    /// An answer, or the reason why there is none, has come while nobody was looking.
    @ObservationIgnored var answered: (Chat, ChatMessage) -> Void = { _, _ in }

    init(store: Store, prefs: Preferences, line: any AssistantLine) {
        (self.store, self.prefs, self.line) = (store, prefs, line)
        sessions = SessionDesk(prefs: prefs, line: line)
        prompts = PromptDesk(line: line)
        lookAround()
    }

    /// Somebody may have installed one meanwhile.
    func lookAround() {
        guard prefs.isOn(.ask) else { return }
        let here = Assistant.allCases.filter(line.isHere)
        // If the only page left needs a tool that was removed, offer history without starting a service.
        if here.isEmpty, prefs.disabled == Set(Feature.allCases).subtracting([.ask]) { _ = prefs.setFeature(.done, on: true) }
        if here != assistants { assistants = here }
    }

    var isAvailable: Bool { prefs.isOn(.ask) && !assistants.isEmpty }
    /// Whether the page also shows what is in the apps already.
    var offersSessions: Bool { sessions.isOn && assistants.contains(where: SessionDesk.sources.contains) }
    /// The one that a new question goes to.
    var current: Assistant {
        get { assistants.contains(prefs.asksWhom) ? prefs.asksWhom : assistants.first ?? .claude }
        set { prefs.asksWhom = newValue; lookForThreads() }
    }
    /// Why nothing can be asked yet. T3 Code has to know which project it is about.
    var needsFolder: Bool { current == .t3code && prefs.askFolder.isEmpty }

    var chat: Chat? { open.flatMap { id in store.chats.first { $0.id == id } } }
    var isAnswering: Bool { !running.isEmpty }
    func isBusy(_ chat: Int) -> Bool { running.values.contains { $0.chat == chat } }
    /// What there is of an answer right now.
    func body(of message: ChatMessage) -> String { live[message.id] ?? message.body }

    func draft(_ chat: Int = 0) -> Binding<String> { Binding { self.drafts[chat] ?? "" } set: { self.drafts[chat] = $0.isEmpty ? nil : $0 } }

    /// Only while somebody is looking. Even a look writes a log file in Antigravity.
    func checkSignIns(_ visible: [Assistant]) {
        for (who, check) in checking where !visible.contains(who) { check.cancel() }
        for who in visible where who != .t3code && checking[who] == nil {
            if let next = checkAfter[who], next > .now { continue }
            checkAfter[who] = .now + .seconds(3)
            checking[who] = Task { [weak self, line] in
                defer { self?.checking[who] = nil }
                guard !Task.isCancelled else { return }
                let result = await line.isSignedIn(who)
                guard !Task.isCancelled else { return }
                self?.remember(who, signedIn: result)
            }
        }
    }

    private func remember(_ who: Assistant, signedIn: Bool?) {
        checkAfter[who] = .now + .seconds(signedIn == true ? 60 : 3)
        if signedIn == false { signedOut.insert(who) } else { signedOut.remove(who) }
    }

    // MARK: Asking

    /// Begins a new chat. Returns false when nothing was asked, so that the words stay where they were typed.
    @discardableResult
    func begin(_ text: String, shows: Bool) -> Bool {
        let who = current, text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAvailable, !text.isEmpty, assistants.contains(who), !needsFolder else { return false }
        let place = who == .t3code ? prefs.askFolder : "", mark = who.worksAlone ? Mark.unsure : ""
        guard let new = store.ask(text, in: nil, begins: (who, place), run: mark) else { return false }
        ask(.init(who, text, place: place), new.answer, new.chat, mark)
        if shows { show(new.chat) }
        return true
    }

    /// Says something in the chat that is open.
    @discardableResult
    func reply(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAvailable, let chat, !text.isEmpty, !isBusy(chat.id) else { return false }
        let before = messages, mark = chat.assistant.worksAlone ? Mark.unsure : ""
        guard let new = store.ask(text, in: chat.id, run: mark) else { return false }
        messages += [ChatMessage(id: new.question, isMine: true, body: text), ChatMessage(id: new.answer, isMine: false, body: "", state: .running, run: mark, date: .now)]
        ask(question(text, in: chat, after: before), new.answer, chat.id, mark)
        return true
    }

    /// Asks once more, unless the question may have arrived already. In a thread that does real work, it would be done twice.
    func retry(_ answer: ChatMessage) {
        guard isAvailable, let chat, !isBusy(chat.id) else { return }
        guard let i = messages.firstIndex(where: { $0.id == answer.id }), !messages[i].isMine, messages[i].state == .failed else {
            store.problem = Self.missingQuestion
            return
        }
        let question = question(in: chat, beforeAnswer: messages[..<i])
        let trace = trace(of: messages[i], in: chat, question), id = answer.id
        var run = messages[i].run
        if case .run(let name) = trace { run = name } else if trace == .none, chat.assistant.worksAlone { run = Mark.unsure }
        // Nothing goes out before it is written down that it may have.
        guard question != nil || trace == .run(run) else { store.problem = Self.missingQuestion; return }
        guard store.setAnswer(id, in: chat.id, "", .running, run: run, isUnread: false) else { return }
        retrying(id)
        (messages[i].body, messages[i].state, messages[i].problem, messages[i].run) = ("", .running, "", run)
        if trace == .run(run) { follow(id, chat, run) } else if let question {
            if trace == .none { ask(question, id, chat.id, run) } else { look(for: question, messages[i], chat.id, asksAgain: trace == .unsure) }
        }
    }

    /// What there is to go by when an answer has to be found again. Without anything it was never asked for, or can't be found.
    private enum Trace: Equatable { case run(String), arrived, unsure, none }
    private func trace(of answer: ChatMessage, in chat: Chat, _ question: AssistantQuestion?) -> Trace {
        guard chat.assistant.worksAlone, !answer.run.isEmpty else { return .none }
        if answer.run == Mark.unsure { return .unsure }
        if answer.run != Mark.unnamed { return .run(answer.run) }
        // What answers a question of its own goes on with whatever had asked, and the tool has no other name for that.
        return question?.answers.map { .run($0.run) } ?? .arrived
    }

    private static let missingQuestion = "I couldn’t find the original question. Nothing was sent. Check the chat before asking again."

    /// Verso saves the question and its answer side by side. Later messages from T3 Code have negative ids.
    private func question(in chat: Chat, beforeAnswer: ArraySlice<ChatMessage>) -> AssistantQuestion? {
        guard let mine = beforeAnswer.last, mine.isMine, !mine.body.isEmpty else { return nil }
        return question(mine.body, in: chat, after: Array(beforeAnswer.dropLast()))
    }

    private func question(_ text: String, in chat: Chat, after before: [ChatMessage]) -> AssistantQuestion {
        // As much as anybody would need to go on, and not more than it can read.
        let said = before.filter { !$0.body.isEmpty }.suffix(12).map { ($0.isMine ? "Me: " : "You: ") + WatchJudge.clip($0.body, to: 6000) }
        let retold = said.isEmpty ? text : "This is what we have said so far:\n\n\(said.joined(separator: "\n\n"))\n\nNow I say: \(text)"
        // Nothing has come back yet in a chat without a name, so there is nothing to go on with.
        var question = AssistantQuestion(chat.assistant, chat.session.isEmpty && chat.assistant != .t3code ? retold : text, session: chat.session, place: chat.place, retold: retold)
        if chat.assistant.worksAlone {
            question.known = Set(before.map(\.run)).subtracting(["", Mark.unsure, Mark.unnamed])
            if let last = before.last(where: { !$0.isMine }), last.state == .asks, question.known.contains(last.run) {
                question.answers = .init(run: last.run, words: last.body)
            }
        }
        return question
    }

    private func ask(_ question: AssistantQuestion, _ answer: Int, _ chat: Int, _ run: String) {
        var question = question
        question.model = prefs.claudeModel
        listen(to: answer, in: chat, run) { [line, question] in await line.ask(question, heard: $0) }
    }
    private func follow(_ answer: Int, _ chat: Chat, _ run: String) { listen(to: answer, in: chat.id, run) { [line] in await line.follow(chat.session, run: run, heard: $0) } }

    /// Looks whether a question has arrived of which nothing was heard. Only if it certainly hasn't, it is asked again, and only if
    /// somebody wanted that.
    private func look(for question: AssistantQuestion, _ answer: ChatMessage, _ chat: Int, asksAgain: Bool) {
        let others = store.namedRuns(besides: [Mark.unsure, Mark.unnamed]).union(question.known), hasArrived = answer.run == Mark.unnamed
        listen(to: answer.id, in: chat, hasArrived ? Mark.unnamed : Mark.unsure) { [line] heard in
            let found = await line.find(question, since: answer.date, known: others)
            guard !Task.isCancelled else { return }
            switch found {
            case .there(let session, let run, let link):
                heard(.began(session: session, run: run, link: link))
                guard !run.isEmpty else { return heard(.failed(AssistantTools.unnamed)) }
                await line.follow(session, run: run, heard: heard)
            case .nowhere where hasArrived: heard(.failed(AssistantTools.unnamed))
            case .nowhere: if asksAgain { await line.ask(question, heard: heard) } else { heard(.failed(Self.interrupted)) }
            case .unknown(let problem): heard(.lost(problem))
            }
        }
    }

    private func listen(to answer: Int, in chat: Int, _ run: String, _ talk: @escaping @Sendable (@escaping AssistantLine.Heard) async -> Void) {
        // A reply or retry can finish before T3 Code sends the older history.
        if open == chat { stopReading() }
        let (events, mouth) = AsyncStream.makeStream(of: AssistantEvent.self)
        attempts += 1
        let before = open == chat ? messages.prefix { $0.id != answer } : store.messages(of: chat, before: answer)[...]
        let attempt = attempts, last = before.last { !$0.isMine }
        running[answer] = Work(chat: chat, attempt: attempt, talking: Task { await talk { mouth.yield($0) }; mouth.finish() }, before: last?.state == .asks ? last?.body : nil, run: run)
        Task { [weak self] in
            for await event in events { self?.hear(event, answer, attempt) }
            // It ended without saying how. That only happens when somebody stopped it.
            self?.settle(answer, attempt, .failed, nil)
        }
    }

    private func hear(_ event: AssistantEvent, _ answer: Int, _ attempt: Int) {
        guard let work = running[answer], work.attempt == attempt else { return }
        switch event {
        case .began(let session, let run, let link):
            // Only threads have answers that go on without Verso. A name that is known already is not lost again.
            let name = work.run.isEmpty ? "" : !run.isEmpty ? run : work.run == Mark.unsure ? Mark.unnamed : work.run
            running[answer]?.run = name
            store.setChat(work.chat, session: session, link: link, answer: answer, run: name)
            if let i = messages.firstIndex(where: { $0.id == answer }) { messages[i].run = name }
        case .text(let text):
            guard text != work.before else { return }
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
        case .done:
            if let who = store.chats.first(where: { $0.id == work.chat })?.assistant {
                checking[who]?.cancel()    // an older look must not undo what the answer proves
                remember(who, signedIn: true)
            }
            settle(answer, attempt, .done, "")
        case .asks: settle(answer, attempt, .asks, "")
        case .failed(let problem):
            // It certainly hasn't arrived, so it can simply be asked again.
            if work.run == Mark.unsure { running[answer]?.run = "" }
            settle(answer, attempt, .failed, problem)
        case .lost(let problem): settle(answer, attempt, .failed, (work.run == Mark.unsure ? "I can’t tell whether this has arrived in T3 Code. " : "") + problem)
        }
    }

    static let stopped = "Stopped.", stoppedWaiting = "I stopped waiting. It goes on in T3 Code."

    /// This was all. Without a `problem`, because somebody stopped it.
    private func settle(_ answer: Int, _ attempt: Int, _ state: ChatMessage.State, _ problem: String?) {
        guard let work = running[answer], work.attempt == attempt else { return }
        running[answer] = nil
        showing.removeValue(forKey: answer)?.cancel()
        live[answer] = nil
        saveAgain()
        let isSeen = problem == nil || (open == work.chat && isWatched()), stopped = ["", Mark.unsure].contains(work.run) ? Self.stopped : Self.stoppedWaiting
        // Answering its question can be all it was waiting for.
        var message = ChatMessage(id: answer, isMine: false, body: newest.removeValue(forKey: answer) ?? (state == .done && work.before != nil ? "Done." : ""), state: state, problem: problem ?? stopped, run: work.run)
        if let i = messages.firstIndex(where: { $0.id == answer }) { message.date = messages[i].date; messages[i] = message }
        if !store.setAnswer(answer, in: work.chat, message.body, state, problem: message.problem, run: work.run, isUnread: !isSeen) { unsaved[answer] = (work.chat, message, !isSeen) }
        if !isSeen, let chat = store.chats.first(where: { $0.id == work.chat }) { answered(chat, message) }
    }

    /// Whatever nobody has seen is still new then, and so is anything else in that chat.
    private func saveAgain() {
        for (id, late) in unsaved {
            let isUnread = late.isUnread || store.chats.contains { $0.id == late.chat && $0.isUnread }
            if store.setAnswer(id, in: late.chat, late.message.body, late.message.state, problem: late.message.problem, run: late.message.run, isUnread: isUnread) { unsaved[id] = nil }
        }
    }

    /// Stops the answer that is on its way in this chat. A thread in T3 Code goes on, and is only not waited for any more.
    func stop(_ chat: Int) { for work in running.values where work.chat == chat { work.talking.cancel() } }

    // MARK: Looking at one

    private func stopReading() {
        reading?.cancel()
        reading = nil
        isReading = false
    }

    func showEarlier() {
        guard hasEarlier, let open, let first = messages.first else { return }
        stopReading()
        let page = store.messagePage(of: open, before: first.id)
        messages.insert(contentsOf: page.messages.map(asItIs), at: 0)
        hasEarlier = page.hasEarlier
    }

    func show(_ chat: Int?) {
        stopReading()
        open = chat
        if !unsaved.isEmpty { saveAgain() }
        let page = chat.map { store.messagePage(of: $0) }
        messages = page?.messages.map(asItIs) ?? []
        hasEarlier = page?.hasEarlier ?? false
        markRead()
        guard prefs.isOn(.ask), let chat = self.chat, chat.assistant == .t3code, !chat.session.isEmpty, !isBusy(chat.id), messages.last.map({ $0.state == .done }) ?? true else { return }
        // What was said over there meanwhile.
        isReading = messages.isEmpty
        reading = Task { [weak self, line] in
            guard !Task.isCancelled else { return }
            let said = await line.said(in: chat.session) ?? []
            guard let self, !Task.isCancelled, open == chat.id else { return }
            reading = nil
            isReading = false
            // The same, or not even all of what is here
            guard !isBusy(chat.id), messages.map(\.body).suffix(said.count) != said.map(\.text)[...] else { return }
            // T3 sends only its most recent messages. Keep the older local exchanges available.
            let overlap = stride(from: min(messages.count, said.count), through: 1, by: -1).first { count in
                messages.suffix(count).elementsEqual(said.prefix(count)) { $0.body == $1.text && $0.isMine == $1.isMine }
            } ?? 0
            messages += said.dropFirst(overlap).enumerated().map { i, one in
                ChatMessage(id: -1 - i, isMine: one.isMine, body: one.text, run: one.run)
            }
        }
    }

    /// The disk may know less than this desk does.
    private func asItIs(_ message: ChatMessage) -> ChatMessage {
        if let late = unsaved[message.id]?.message { return late }
        guard message.state == .running, running[message.id] == nil else { return message }
        var over = message
        (over.state, over.problem) = (.failed, Self.interrupted)
        return over
    }

    func markRead() {
        guard let open, isWatched() else { return }
        store.markChatRead(open)
        for (id, late) in unsaved where late.chat == open { unsaved[id]?.isUnread = false }
    }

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

    /// Goes on waiting for what was on its way when Verso was closed. Nothing is asked again without being told to.
    func pickUp() {
        guard prefs.isOn(.ask) else { return }
        sessions.lookDaily()
        for (chat, answer) in store.unfinishedAnswers() where running[answer.id] == nil {
            guard let known = store.chats.first(where: { $0.id == chat }), known.assistant.worksAlone else {
                store.setAnswer(answer.id, in: chat, answer.body, .failed, problem: Self.interrupted, isUnread: false)
                continue
            }
            let question = question(in: known, beforeAnswer: store.messages(of: chat, before: answer.id)[...])
            if case .run(let run) = trace(of: answer, in: known, question), !known.session.isEmpty { follow(answer.id, known, run); continue }
            guard let question else {
                store.setAnswer(answer.id, in: chat, answer.body, .failed, problem: Self.missingQuestion, isUnread: true)
                continue
            }
            look(for: question, answer, chat, asksAgain: false)
        }
    }
    private nonisolated static let interrupted = "Verso was closed before the answer came."

    /// Verso is about to end. The tools must not go on without it, and what has been said so far is kept.
    func leave() {
        checkSignIns([])
        sessions.forget()
        prompts.stop()
        looking?.cancel()
        stopReading()
        saveAgain()
        for (answer, work) in running {
            work.talking.cancel()
            showing.removeValue(forKey: answer)?.cancel()
            live[answer] = nil
            // Threads are picked up again the next time.
            if store.chats.first(where: { $0.id == work.chat })?.assistant.worksAlone == true { continue }
            let reason = prefs.isOn(.ask) ? Self.interrupted : "Ask was turned off before the answer came."
            store.setAnswer(answer, in: work.chat, newest[answer] ?? "", .failed, problem: reason, isUnread: false)
        }
        running = [:]
        newest = [:]
        if !prefs.isOn(.ask) { show(nil) }
    }
}

/// Nobody at the other end.
struct DeadLine: AssistantLine {
    func isHere(_ assistant: Assistant) -> Bool { false }
    func isSignedIn(_ assistant: Assistant) async -> Bool? { nil }
    func ask(_ question: AssistantQuestion, heard: @escaping Heard) async { heard(.failed("There is nobody to ask.")) }
    func follow(_ session: String, run: String, heard: @escaping Heard) async { heard(.failed("There is nobody to ask.")) }
    func find(_ question: AssistantQuestion, since: Date, known: Set<String>) async -> AssistantFind { .unknown("There is nobody to ask.") }
    func threads(in place: String) async -> Result<[AssistantThread], CheckProblem> { .success([]) }
    func said(in session: String) async -> [AssistantThread.Said]? { nil }
}
