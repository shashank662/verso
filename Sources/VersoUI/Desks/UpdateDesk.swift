import Foundation
import VersoCore

/// Looks for a new stable version of Verso: at every start, and once a day for as long as it runs.
@MainActor @Observable
final class UpdateDesk {
    private(set) var newer: Release?

    @ObservationIgnored var find: () async throws -> Release? = {
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        return try await Release.newer(than: installed)
    }
    @ObservationIgnored var tell: (Release) -> Void = { _ in }
    /// In seconds. Not in the first moment, when the network may not be there yet. The last one goes on until there is an answer.
    @ObservationIgnored var waits = [20.0, 120, 900, 3600]
    @ObservationIgnored private var isAsleep = false
    /// GitHub has asked for patience until then. This clock goes on during a nap, and nobody can set it.
    @ObservationIgnored private var notBefore: ContinuousClock.Instant?
    @ObservationIgnored private let store: Store
    @ObservationIgnored private var lookedOn: Date?
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(store: Store) { self.store = store }

    func lookDaily(now: Date = .now) {
        let day = store.calendar.startOfDay(for: now)
        guard !isAsleep, looking == nil, lookedOn != day else { return }
        looking = Task { [weak self, waits, notBefore] in
            var tries = 0, pause = max(waits.first ?? 0, notBefore.map { ContinuousClock.now.duration(to: $0) / .seconds(1) } ?? 0)
            while !Task.isCancelled {
                // To the second doesn't matter, so macOS may do it together with something else.
                try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(pause / 10))
                guard let self, !Task.isCancelled else { return }
                do {
                    let found = try await find()
                    guard !Task.isCancelled else { return }
                    (newer, lookedOn, self.notBefore) = (found, day, nil)
                    if let found, !isPutOff(found) { tell(found) }
                    break
                } catch {
                    guard !Task.isCancelled else { return }
                    tries += 1
                    let patience = (error as? Release.NoAnswer)?.wait.map { min($0, 86_400) }
                    self.notBefore = patience.map { .now + .seconds($0) }
                    pause = max(waits[min(tries, waits.count - 1)], patience ?? 0)
                }
            }
            if !Task.isCancelled { self?.looking = nil }
        }
    }

    func stop() { looking?.cancel(); looking = nil }

    /// Midnight also comes with the lid closed.
    func sleep() { isAsleep = true; stop() }
    func wake() { isAsleep = false; lookDaily() }

    // MARK: Later

    private static let key = "update.later", pause = 7
    /// Whoever has seen it hears about it again in a week, unless there is an even newer one.
    func putOff(_ number: String, now: Date = .now) { store.set(Self.key, "\(number) \(Due(now, hasTime: false, calendar: store.calendar).text)") }

    private func isPutOff(_ release: Release, now: Date = .now) -> Bool {
        let words = (store.setting(Self.key) ?? "").split(separator: " ").map(String.init)
        guard words.count == 2, words[0] == release.number, let day = Due(text: words[1])?.date(calendar: store.calendar) else { return false }
        // A clock that was wrong for a while must not put it off for ever.
        return abs(now.timeIntervalSince(day)) < Double(Self.pause) * 86_400
    }
}
