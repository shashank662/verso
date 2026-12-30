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
    /// Not in the first moment, when the network may not be there yet. After the last one it is tomorrow's turn, or the next wake's.
    @ObservationIgnored var waits: [Duration] = [.seconds(20), .seconds(120), .seconds(900)]
    @ObservationIgnored private let store: Store
    @ObservationIgnored private var lookedOn: Date?
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(store: Store) { self.store = store }

    func lookDaily(now: Date = .now) {
        let day = store.calendar.startOfDay(for: now)
        guard looking == nil, lookedOn != day else { return }
        looking = Task { [weak self, waits] in
            for wait in waits {
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled else { return }
                do {
                    let found = try await find()
                    guard !Task.isCancelled else { return }
                    (newer, lookedOn) = (found, day)
                    if let found, !isPutOff(found) { tell(found) }
                    break
                } catch {}
            }
            self?.looking = nil
        }
    }

    func stop() { looking?.cancel(); looking = nil }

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
