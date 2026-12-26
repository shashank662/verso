import Foundation
import Observation
import VersoCore

@MainActor @Observable
final class NotebookSearch {
    struct Request: Equatable {
        let text: String
        let books: Int, clips: Int?
    }
    private(set) var completed: Request?
    private(set) var hits: [NotebookHit] = []
    private(set) var corrected: String?
    private(set) var words: [String] = []
    private(set) var places: [NotebookItem: String] = [:]
    private(set) var failure: String?
    private(set) var selected = 0
    @ObservationIgnored private var generation = 0

    func reset() {
        generation &+= 1
        completed = nil
        hits = []
        corrected = nil
        words = []
        places = [:]
        failure = nil
        selected = 0
    }

    func find(_ request: Request?, in desk: NotebookDesk) async {
        guard !Task.isCancelled else { return }
        reset()
        guard let request else { return }
        let ticket = generation
        do {
            try await Task.sleep(for: .milliseconds(130))
            let result = try await desk.store.searchNotebook(request.text, clips: desk.clips)
            try Task.checkCancellation()
            let items = result.hits.compactMap { if case .item(let item) = $0.id { item } else { nil as NotebookItem? } }
            let locations = try await Store.locations(in: desk.store.home, of: items)
            guard ticket == generation, !Task.isCancelled else { return }
            hits = result.hits
            places = locations
            let typed = request.text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            words = typed.flatMap { result.corrections[$0] ?? [$0] }
            if !result.corrections.isEmpty { corrected = typed.map { result.corrections[$0]?.first ?? $0 }.joined(separator: " ") }
        } catch {
            guard ticket == generation, !Task.isCancelled else { return }
            failure = (error as? CheckProblem)?.message ?? "Try searching the notebook again."
        }
        completed = request
    }

    func location(_ hit: NotebookHit) -> String {
        if case .clip = hit.id { return "Clipboard" }
        if case .item(let item) = hit.id, let place = places[item], !place.isEmpty { return place }
        return "Pinned"
    }

    func step(_ delta: Int) {
        selected = max(0, min(hits.count - 1, selected + delta))
    }
}

extension NotebookDesk {
    func request(_ text: String) -> NotebookSearch.Request? {
        guard model?.isOpen == true, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .init(text: text, books: store.notebookVersion, clips: clips?.version)
    }
}
