import AppKit
import VersoCore

/// Looks at what this Mac is busy with: once a minute, and every few seconds while somebody watches. Kept in memory only.
@MainActor @Observable
final class MacDesk {
    static let usual = 60.0, watched = 3.0
    /// The latest look, with every process in it.
    private(set) var now: MacMoment?
    private(set) var history = MacHistory()
    /// Free room on the disk, in bytes.
    private(set) var disk: Double?
    /// Asked to end, and when. One that is still there after a while can be forced.
    private(set) var ending: [String: Date] = [:]

    /// Tests bring their own Mac, and end nothing.
    @ObservationIgnored var read: @Sendable (Bool) async -> MacReading?
    @ObservationIgnored var end: @MainActor (MacMoment.Share, Bool) -> Void = MacDesk.end
    @ObservationIgnored var findRoom: @Sendable () -> Double? = {
        let values = try? URL(filePath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map(Double.init)
    }
    /// The last ten seconds and the look before them. A single look every three seconds would jump up and down.
    @ObservationIgnored private var recent: [MacReading] = []
    /// Where the current minute began.
    @ObservationIgnored private var kept: MacReading?
    @ObservationIgnored private var rounds: Task<Void, Never>?
    @ObservationIgnored private var isLooking = false
    private(set) var isOn = false

    init() {
        let reader = MacReader()
        read = { await reader.read(all: $0) }
    }

    func start() {
        guard !isOn else { return }
        isOn = true
        rounds = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look(all: false)
                // macOS may do it together with something else.
                try? await Task.sleep(for: .seconds(Self.usual), tolerance: .seconds(10))
            }
        }
    }

    func stop() {
        isOn = false
        rounds?.cancel()
        (rounds, kept, now) = (nil, nil, nil)
        (history, ending, recent) = (MacHistory(), [:], [])
    }

    /// For as long as the page can be seen.
    func watch() async {
        while !Task.isCancelled {
            await look(all: true)
            try? await Task.sleep(for: .seconds(now == nil ? 0.7 : Self.watched))
        }
    }

    func look(all: Bool) async {
        guard isOn, !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        let findRoom = findRoom
        async let room = Task.detached(priority: .utility) { findRoom() }.value
        let reading = await read(all)
        let free = await room
        // Turned off in the meantime.
        guard isOn, let reading else { return }
        disk = free
        let from = recent.lastIndex { $0.clock <= reading.clock - 9 } ?? 0
        recent.removeFirst(min(from, recent.count))
        if let first = recent.first, let moment = MacMoment(first, reading) { now = moment }
        recent.append(reading)
        // One entry a minute, however often somebody looks.
        if let kept {
            if reading.clock - kept.clock >= Self.usual - 15 {
                if let moment = MacMoment(kept, reading) { history.add(moment) }
                self.kept = reading
            }
        } else { kept = reading }
        let here = Set(now?.shares.map(\.id) ?? [])
        ending = ending.filter { here.contains($0.key) }
    }

    // MARK: Tests

    /// Six hours take too long.
    func pretendHistory(_ moments: [MacMoment]) { for moment in moments { history.add(moment) } }
    var showForTests: Date?

    // MARK: Ending something

    /// Not macOS, which would only start it again or take the session along, and not this app.
    func canEnd(_ share: MacMoment.Share) -> Bool {
        switch share.group.kind {
        case .system: false
        case .app(let path): path != Bundle.main.bundlePath && share.processes.contains { $0.process.isMine }
        case .job: share.processes.contains { $0.process.isMine }
        }
    }

    /// It has had its time and is still there.
    func isStuck(_ share: MacMoment.Share) -> Bool { ending[share.id].map { Date.now.timeIntervalSince($0) > 8 } ?? false }

    func quit(_ share: MacMoment.Share, force: Bool = false) {
        guard canEnd(share) else { return }
        ending[share.id] = .now
        end(share, force)
    }

    private static func end(_ share: MacMoment.Share, force: Bool) {
        let mine = share.processes.map(\.process).filter { $0.isMine && $0.pid != getpid() && $0.pid > 1 }
        if case .app(let path) = share.group.kind {
            // An app asks about unsaved work by itself.
            let apps = mine.compactMap { NSRunningApplication(processIdentifier: $0.pid) }.filter { $0.bundleURL?.path == path }
            if !apps.isEmpty { for app in apps { _ = force ? app.forceTerminate() : app.terminate() }; return }
        }
        for process in mine where MacReader.isStillThere(process) { kill(process.pid, force ? SIGKILL : SIGTERM) }
    }
}
