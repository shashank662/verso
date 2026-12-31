import Foundation
import Observation
import VersoCore

/// Has a prompt written from what somebody wants. One at a time: it is there to be copied or asked with, and is no chat.
@MainActor @Observable
final class PromptDesk {
    @ObservationIgnored private let line: any AssistantLine
    /// What it was made from, in the words that were typed.
    private(set) var request = ""
    /// The prompt. Somebody can go on writing in it.
    var text = "" { didSet { if text != oldValue { changed() } } }
    /// What there is of the next one. nil while nobody is writing.
    private(set) var live: String?
    private(set) var problem: String?
    private(set) var writer = Assistant.claude

    /// Something is different that has to be saved with the drafts.
    @ObservationIgnored var changed: () -> Void = {}
    /// It is ready, or won't come. With what was there before, which somebody may have changed by hand.
    @ObservationIgnored var finished: (_ before: String) -> Void = { _ in }
    @ObservationIgnored private var talking: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0

    init(line: any AssistantLine) { self.line = line }

    var isWriting: Bool { live != nil }
    var isShown: Bool { isWriting || !text.isEmpty || problem != nil }

    /// Returns false when there was nothing to make one from, so that the words stay where they were typed.
    @discardableResult
    func make(_ request: String, by writer: Assistant?, model: ClaudeModel = .opus) -> Bool {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        // A thread in T3 Code would set to work instead of writing about it.
        guard !request.isEmpty, let writer, !writer.worksAlone else { return false }
        talking?.cancel()
        attempt += 1
        (self.request, self.writer, live, problem) = (request, writer, "", nil)
        changed()
        let mine = attempt, (events, mouth) = AsyncStream.makeStream(of: AssistantEvent.self)
        talking = Task { [line] in await line.ask(.prompt(for: request, by: writer, model: model)) { mouth.yield($0) }; mouth.finish() }
        Task { [weak self] in
            for await event in events { self?.hear(event, mine) }
            // Without a word about how it ended, somebody has stopped it. Then `live` is gone already.
            self?.end(mine, "\(writer.title) stopped before the prompt was ready.")
        }
        return true
    }

    private func hear(_ event: AssistantEvent, _ mine: Int) {
        guard mine == attempt, live != nil else { return }
        switch event {
        case .began: break
        case .text(let words): live = PromptMaker.clean(words)
        case .done:
            guard let words = live, !words.isEmpty else { return end(mine, "\(writer.title) didn’t write anything.") }
            let before = text
            live = nil
            text = words
            finished(before)
        case .failed(let problem), .lost(let problem): end(mine, problem)
        case .asks: end(mine, "\(writer.title) asked something instead of writing the prompt.")
        }
    }

    /// The one from before, if there is one, stays.
    private func end(_ mine: Int, _ problem: String) {
        guard mine == attempt, live != nil else { return }
        (live, self.problem) = (nil, problem)
        finished(text)
    }

    /// Somebody doesn't want to wait any more. It says so, because the words can have come from another window and are only here now.
    func stop() {
        guard isWriting else { return }
        talking?.cancel()
        (talking, live) = (nil, nil)
        attempt += 1
        if text.isEmpty { problem = AskDesk.stopped }
        changed()
    }

    func clear() {
        stop()
        (request, text, problem) = ("", "", nil)
        changed()
    }

    // MARK: Over a restart

    var saved: [String]? { request.isEmpty && text.isEmpty ? nil : [request, text] }

    func restore(_ saved: [String]?) {
        guard let saved, saved.count == 2 else { return }
        (request, text) = (saved[0], saved[1])
        problem = text.isEmpty && !request.isEmpty ? "Verso was closed before the prompt was ready." : nil
    }
}

extension AskDesk {
    /// Who writes prompts: whoever is chosen, or somebody else when a thread in T3 Code would do the work instead.
    var writer: Assistant? {
        let able = assistants.filter { !$0.worksAlone }
        return able.contains(current) ? current : able.first { !signedOut.contains($0) } ?? able.first
    }
}

extension AppModel {
    @discardableResult
    func makePrompt(_ request: String) -> Bool {
        guard store.accepts(request, as: "request") else { return false }
        return ask.prompts.make(request, by: ask.writer, model: prefs.claudeModel)
    }

    func copyPrompt() { copy(ask.prompts.text) }

    /// Asks with the prompt in place of what it was made from.
    func askWithPrompt() {
        let prompts = ask.prompts, isTyped = ask.drafts[0]?.trimmingCharacters(in: .whitespacesAndNewlines) == prompts.request
        guard ask.begin(prompts.text, shows: true) else { return }
        prompts.clear()
        if isTyped { ask.drafts[0] = nil }
        // After a crash, it must not be waiting to be sent again.
        saveDrafts()
    }

    func dropPrompt() {
        let prompts = ask.prompts, before = prompts.saved
        prompts.clear()
        if let before { say("Prompt removed") { prompts.restore(before) } }
    }
}
