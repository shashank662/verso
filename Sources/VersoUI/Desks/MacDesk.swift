import AppKit
import VersoCore

/// Looks at what this Mac is busy with: once a minute, and every few seconds while somebody watches. Kept in memory only.
@MainActor @Observable
final class MacDesk {
    static let usual = 60.0, watched = 3.0
    /// The last ten seconds, with every process in it. A single look every three seconds would jump up and down.
    private(set) var now: MacMoment?
    private(set) var history = MacHistory()
    /// Free room on the disk, in bytes.
    private(set) var disk: Double?
    private(set) var endings = MacEndings()
    /// Which processes macOS knows as running apps, and whether they have anything to show.
    private(set) var apps: [Int32: Bool] = [:]
    private(set) var isOn = false
    /// Nobody can see it: the Mac sleeps, is locked, or its display is off.
    private(set) var isResting = false

    /// Tests bring their own Mac, and end nothing.
    @ObservationIgnored var read: @Sendable () async -> MacReading?
    @ObservationIgnored var finish: @MainActor (_ asked: [MacProcess], _ told: [MacProcess], _ isForced: Bool) -> Void = MacDesk.finish
    @ObservationIgnored var findApps: @MainActor () -> [Int32: Bool] = {
        Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0.activationPolicy != .prohibited) }) { a, _ in a }
    }
    @ObservationIgnored var findRoom: @Sendable () -> Double? = {
        let values = try? URL(filePath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map(Double.init)
    }
    @ObservationIgnored private var last: MacReading?
    /// From one look to the next: those of the last seconds.
    @ObservationIgnored private var recent: [MacMoment] = []
    /// And those of the current minute.
    @ObservationIgnored private var minute: [MacMoment] = []
    @ObservationIgnored private var rounds: Task<Void, Never>?
    @ObservationIgnored private var isLooking = false
    /// An answer to a question from before a break is no answer any more.
    @ObservationIgnored private var round = 0

    init() {
        let reader = MacReader()
        read = { await reader.read() }
    }

    func start() {
        guard !isOn else { return }
        isOn = true
        if !isResting { begin() }
    }

    func stop() {
        isOn = false
        pause()
        (history, endings, apps) = (MacHistory(), MacEndings(), [:])
    }

    /// What happened during a break is nobody's work, so afterwards it starts afresh. The hours before stay.
    func rest(_ rests: Bool) {
        guard rests != isResting else { return }
        isResting = rests
        if rests { pause() } else if isOn { begin() }
    }

    private func begin() {
        rounds = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                // macOS may do it together with something else.
                try? await Task.sleep(for: .seconds(Self.usual), tolerance: .seconds(10))
            }
        }
    }

    private func pause() {
        rounds?.cancel()
        round += 1
        (rounds, last, now, isLooking) = (nil, nil, nil, false)
        (recent, minute) = ([], [])
    }

    /// For as long as the page can be seen.
    func watch() async {
        while !Task.isCancelled, isOn, !isResting {
            await look()
            try? await Task.sleep(for: .seconds(now == nil ? 0.7 : Self.watched))
        }
    }

    func look() async {
        guard isOn, !isResting, !isLooking else { return }
        let mine = round, old = last
        isLooking = true
        defer { if mine == round { isLooking = false } }
        let findRoom = findRoom
        async let room = Task.detached(priority: .utility) { findRoom() }.value
        let reading = await read()
        let free = await room
        // Hundreds of processes are compared, which the main thread needn't wait for.
        let step = await Task.detached(priority: .userInitiated) { old.flatMap { old in reading.flatMap { MacMoment(old, $0) } } }.value
        // Turned off, or gone to sleep, in the meantime.
        guard mine == round, let reading else { return }
        disk = free
        apps = findApps()
        // It slept, and nobody has said so.
        if let old, reading.isApart(from: old) { (recent, minute, now) = ([], [], nil) } else if old != nil, step == nil { return }
        last = reading
        guard let step else { return }
        recent = recent.filter { $0.from > step.to.addingTimeInterval(-12.5) } + [step]
        now = MacMoment.joined(recent, isNow: true)
        // One entry a minute, however often somebody looks.
        minute.append(step)
        if step.to.timeIntervalSince(minute[0].from) >= Self.usual - 15, let whole = MacMoment.joined(minute) {
            history.add(whole)
            minute = []
        }
        endings.look(at: now?.shares ?? [])
    }

    // MARK: Tests

    /// Six hours take too long, and so does the pointer.
    func pretendHistory(_ moments: [MacMoment]) { for moment in moments { history.add(moment) } }
    var showForTests: Date?
    var pointsForTests = false

    // MARK: Ending something

    func canEnd(_ share: MacMoment.Share) -> Bool { share.canEnd() }

    /// What a click on its button would do now. nil while it is closing.
    func way(_ share: MacMoment.Share) -> MacMoment.Share.Way? {
        guard share.canEnd() else { return nil }
        switch endings.state(of: share.id) {
        case .closing: return nil
        case .stuck: return .force
        case .back, nil: return share.way(apps: apps)
        }
    }

    /// What a question about it is about. Whatever has come since something was told to close hasn't been told to.
    func meant(_ share: MacMoment.Share, _ way: MacMoment.Share.Way) -> Set<MacProcess.ID> {
        way == .force ? endings.processes(of: share.id) ?? [] : Set(share.processes.map(\.process.id))
    }

    /// Only `meant`, the processes the question was about, and what those have started since.
    func end(_ share: MacMoment.Share, _ way: MacMoment.Share.Way, meant: Set<MacProcess.ID>) {
        guard share.canEnd(), !share.only(meant).processes.isEmpty else { return }
        endings.begin(share.only(meant))
        Task {
            // The list can be three seconds old, and a build has started other helpers since.
            await look()
            let latest = (now?.shares.first { $0.id == share.id } ?? share).only(meant)
            guard !latest.processes.isEmpty else { return }
            endings.begin(latest)
            apps = findApps()
            let (asked, told) = latest.whom(way, apps: apps)
            if !asked.isEmpty || !told.isEmpty { finish(asked, told, way == .force) }
        }
    }

    private static func finish(_ asked: [MacProcess], _ told: [MacProcess], _ isForced: Bool) {
        for process in asked where MacReader.isStillThere(process) {
            guard let app = NSRunningApplication(processIdentifier: process.pid) else { continue }
            _ = isForced ? app.forceTerminate() : app.terminate()
        }
        for process in told where MacReader.isStillThere(process) { kill(process.pid, isForced ? SIGKILL : SIGTERM) }
    }
}
