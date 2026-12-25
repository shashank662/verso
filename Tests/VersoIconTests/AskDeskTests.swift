import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

/// T3 can have sent its snapshot before Verso cancels the read. Deliver it even to a cancelled task.
@MainActor
private final class DelayedHistory: AssistantLine {
    var asked: [String] = []
    var reads: [CheckedContinuation<[AssistantThread.Said]?, Never>] = []
    func said(in session: String) async -> [AssistantThread.Said]? {
        await withCheckedContinuation { reads.append($0) }
    }

    nonisolated func isHere(_ assistant: Assistant) -> Bool { assistant == .t3code }
    func isSignedIn(_ assistant: Assistant) async -> Bool? { nil }
    func threads(in place: String) async -> Result<[AssistantThread], CheckProblem> { .success([]) }
    func find(_ question: AssistantQuestion, since: Date, known: Set<String>) async -> AssistantFind { .nowhere }
    func ask(_ question: AssistantQuestion, heard: @escaping Heard) async {
        asked.append(question.text)
        heard(.began(session: question.session, run: "new"))
        heard(.text("Answered"))
        heard(.done)
    }
    func follow(_ session: String, run: String, heard: @escaping Heard) async {
        heard(.text("Recovered"))
        heard(.done)
    }
}

@MainActor
final class AskDeskTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-history-\(UUID())", directoryHint: .isDirectory))
    private let line = DelayedHistory()
    private let store: Store, desk: AskDesk, chat: Int

    init() throws {
        store = try Store(home: home)
        desk = AskDesk(store: store, prefs: Preferences(store: store), line: line)
        chat = try #require(store.addChat(.t3code, title: "Work", session: "thread", place: "/project"))
    }

    deinit { try? FileManager.default.removeItem(at: home.root) }

    private func waitFor(_ ready: () -> Bool) async throws {
        // Other tests can keep the main actor busy for many seconds.
        let deadline = ContinuousClock.now + .seconds(60)
        while !ready() && ContinuousClock.now < deadline { await Task.yield() }
        try #require(ready())
    }

    private func open() async throws -> Task<Void, Never> {
        let count = line.reads.count
        desk.show(chat)
        try await waitFor { self.line.reads.count > count }
        return try #require(desk.reading)
    }

    private func deliver(_ text: String, to task: Task<Void, Never>, at index: Int = 0) async {
        line.reads.remove(at: index).resume(returning: [.init(isMine: false, run: "earlier", text: text)])
        await task.value
    }

    @Test func aLongChatOpensAtItsLastExchangeAndPagesBackWithoutGaps() throws {
        let other = try #require(store.addChat(.claude, title: "Long"))
        try store.db.transaction {
            for i in 1...202 {
                let pair = try #require(store.ask("Question \(i)", in: other))
                try #require(store.setAnswer(pair.answer, in: other, "Answer \(i)", .done, isUnread: false))
            }
        }
        desk.show(other)
        #expect(desk.messages.count == 200 && desk.messages.last?.body == "Answer 202" && desk.hasEarlier)
        desk.showEarlier()
        #expect(desk.messages.count == 400 && desk.hasEarlier)
        desk.showEarlier()
        #expect(!desk.hasEarlier)
        #expect(desk.messages.map(\.body) == (1...202).flatMap { ["Question \($0)", "Answer \($0)"] })
        desk.show(nil)
        #expect(!desk.hasEarlier && desk.messages.isEmpty)
    }

    @Test func theAnswerAfterAFailure() async throws {
        let first = try #require(store.ask("First", in: chat))
        try #require(store.setAnswer(first.answer, in: chat, "", .failed, run: "known", isUnread: true))
        let line = Answers(), secrets = MemorySecrets()
        secrets.setPhone(PhoneAccess(user: String(repeating: "u", count: 30), token: String(repeating: "t", count: 30), key: PhoneAccess.newKey()))
        let phone = PhoneDesk(line: line, secrets: secrets, saved: { $0 == "phone.on" ? "1" : nil }, save: store.set)
        defer { phone.stop() }
        let prefs = Preferences(store: store)
        let model = AppModel(store: store, engine: WatchEngine(store: store, secrets: secrets), prefs: prefs,
                             voice: VoiceDesk(store: store, prefs: prefs), ask: desk, phone: phone)
        phone.isHere = { false }
        phone.words = { [store, chat] _ in store.messages(of: chat).last.map { PhoneMessage(title: $0.state == .failed ? "Failed" : $0.body) } }
        let about = Preferences.Unanswered(answer: first.answer)
        phone.offer(about, date: .now)
        phone.look()
        try await waitFor { !phone.isSending && line.titles == ["Failed"] }
        model.ask.answered = { _, _ in phone.offer(about, date: .now); phone.look() }
        desk.show(chat)
        desk.retry(try #require(desk.messages.last))
        try await waitFor { !phone.isSending && line.titles == ["Failed", "Recovered"] }
        phone.offer(about, date: .now)
        phone.look()
        #expect(!phone.isSending && line.titles == ["Failed", "Recovered"])
    }

    @Test func replyCanFinishBeforeHistoryArrives() async throws {
        let read = try await open()
        #expect(desk.isReading)
        #expect(desk.reply("New question"))
        #expect(!desk.isReading)
        try await waitFor { !self.desk.isBusy(self.chat) }
        await deliver("Old answer", to: read)
        #expect(desk.messages.map(\.body) == ["New question", "Answered"])
        #expect(store.messages(of: chat).map(\.body) == desk.messages.map(\.body))
    }

    @Test(arguments: ["", AskDesk.Mark.unsure])
    func retryUsesTheOriginalQuestionAfterNewerThreadMessages(_ mark: String) async throws {
        let earlier = try #require(store.ask("Change the heading?", in: chat))
        try #require(store.setAnswer(earlier.answer, in: chat, "Answered", .asks, run: "r1", isUnread: false))
        let first = try #require(store.ask("Fix the header", in: chat))
        try #require(store.setAnswer(first.answer, in: chat, "", .failed, run: mark, isUnread: false))
        let second = try #require(store.ask("Write a test", in: chat))
        try #require(store.setAnswer(second.answer, in: chat, "Written", .done, run: "r2", isUnread: false))
        let read = try await open()
        line.reads.removeFirst().resume(returning: [
            .init(isMine: true, run: "r2", text: "Write a test"), .init(isMine: false, run: "r2", text: "Written"),
            .init(isMine: true, run: "r3", text: "Deploy to production"), .init(isMine: false, run: "r3", text: "Deployed")
        ])
        await read.value
        desk.retry(try #require(desk.messages.first { $0.id == first.answer }))
        try await waitFor { !self.desk.isBusy(self.chat) }
        #expect(line.asked == ["Fix the header"])
        #expect(desk.messages.first { $0.id == first.answer }?.body == "Done.", "the earlier prompt was already shown")
    }

    @Test func aMissingQuestionNeverRetriesAnotherOne() throws {
        let earlier = try #require(store.ask("Earlier", in: chat))
        try #require(store.setAnswer(earlier.answer, in: chat, "Done", .done, isUnread: false))
        let pair = try #require(store.ask("Missing", in: chat))
        try #require(store.setAnswer(pair.answer, in: chat, "", .failed, isUnread: false))
        try store.db.run("DELETE FROM messages WHERE id = ?", pair.question)
        desk.show(chat)
        desk.retry(try #require(desk.messages.last))
        #expect(!desk.isBusy(chat))
        #expect(store.problem != nil)
        #expect(store.messages(of: chat).last?.state == .failed)
    }

    @Test func retryCanFinishBeforeARefresh() async throws {
        let first = try #require(store.ask("First", in: chat))
        try #require(store.setAnswer(first.answer, in: chat, "", .failed, run: "known", isUnread: false))
        let last = try #require(store.ask("Second", in: chat))
        try #require(store.setAnswer(last.answer, in: chat, "Next", .done, isUnread: false))
        let read = try await open()
        #expect(!desk.isReading, "a refresh keeps the saved messages on screen")
        desk.retry(try #require(desk.messages.first { $0.id == first.answer }))
        try await waitFor { !self.desk.isBusy(self.chat) }
        await deliver("Earlier version", to: read)
        #expect(desk.messages.map(\.body) == ["First", "Recovered", "Second", "Next"])
    }

    @Test func lastOpenWinsEvenForTheSameChat() async throws {
        let first = try await open()
        desk.show(nil)
        let second = try await open()
        await deliver("First visit", to: first)
        #expect(desk.isReading && desk.messages.isEmpty)
        let third = try await open()
        await deliver("Current", to: third, at: 1)
        await deliver("Second visit", to: second)
        #expect(!desk.isReading && desk.messages.map(\.body) == ["Current"])
        #expect(store.messages(of: chat).isEmpty)
    }

    @Test func leavingDiscardsAnOutstandingRead() async throws {
        let read = try await open()
        desk.leave()
        await deliver("Too late", to: read)
        #expect(!desk.isReading && desk.messages.isEmpty)
    }

    @Test func failedSubmissionPreservesTheCurrentRead() async throws {
        let read = try await open()
        try store.db.execute("PRAGMA query_only = ON")
        #expect(!desk.reply("Can't save"))
        #expect(desk.isReading)
        await deliver("Still current", to: read)
        #expect(!desk.isReading && desk.messages.map(\.body) == ["Still current"])
    }
}

private final class Answers: PhoneLine {
    private let sent = Mutex<[String]>([])
    var titles: [String] { sent.withLock { $0 } }
    func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
        sent.withLock { $0.append(message.title) }
        return .delivered
    }
}
