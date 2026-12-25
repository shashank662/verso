import Foundation
import Network

/// Runs the watchlist. Nothing here ticks: one timer sleeps until the next check is due, files and scripts are
/// reported by the system, and checks run at low priority so macOS can put them on the efficiency cores.
@MainActor
public final class WatchEngine {
    private let store: Store
    public let checker: Checker
    public let secrets: any Secrets
    /// Receives the alerts of one pass together, so a burst can be announced as one.
    public var announce: ([Alert]) -> Void = { _ in }
    /// A good moment to ask for pinned pipelines. The network is awake already.
    public var checkedForge: (() -> Void)?
    /// Told when scripts added ideas, tasks or reminders.
    public var added: ([InboxEvent]) -> Void = { _ in }
    /// The request stays in the inbox until the handler returns. It may be replayed after a crash.
    public var connect: (@MainActor (InboxEvent) async -> Void)? {
        didSet { if connect != nil { drainInbox() } }
    }
    /// When it is the turn of a watch that belongs to one part of the day, such as private mail. nil while it is.
    public var opens: (Watch) -> Date? = { _ in nil }

    /// Leave also applies to first checks and retries. Ordinary mail hours do not.
    public var resting: (Watch) -> Bool = { _ in false }
    public var returning: (Watch) -> Bool = { _ in false }
    public var welcomeBack: (([Alert], [WorkNews]) -> Void)?
    private var caughtUp = [Int: WorkNews]()

    static let maxAtOnce = 4
    /// An alert waits at most this long for the other checks of its pass. With slow servers there may always be one running.
    var longestWait: TimeInterval = 10
    /// How soon a script's event that could not be saved is tried again.
    var retryDelay: TimeInterval = 60
    /// Wi-Fi needs a moment after waking.
    var wakePause: TimeInterval = 5

    private struct Check { let number: Int, manual: Bool, work: Task<CheckResult, Never> }
    private var timer: (any DispatchSourceTimer)?
    private var running: [Int: Check] = [:]
    private var started = 0
    private var queue: [(id: Int, manual: Bool)] = []
    private var found: [Alert] = []
    private var isRunning = false
    private var isAsleep = false
    private var pause: Task<Void, Never>?
    private var patience: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var draining: Task<Void, Never>?
    private var inboxChanged = false

    private var files: FileWatcher?
    private var watchedPaths: Set<String> = []
    private var watchedFiles: Set<Int> = []
    /// Changes that arrived while the same file was still being looked at, or while the Mac was asleep.
    private var changedFiles: [Int: [String]] = [:]
    private var busyFiles: Set<Int> = []
    /// How often a file that could not be read has been tried again.
    private var fileTries: [Int: Int] = [:]
    /// Counts the starts, to recognise what still comes in from before the last stop.
    private var round = 0

    private var network: NWPathMonitor?
    private(set) var isOnline = true
    private(set) var hasHeardFromNetwork = false
    private var inbox: (any DispatchSourceFileSystemObject)?
    private enum Connection { case running, handled }
    private var connections: [String: Connection] = [:]

    public init(store: Store, checker: Checker = Checker(), secrets: any Secrets) {
        (self.store, self.checker, self.secrets) = (store, checker, secrets)
    }

    // MARK: Starting and stopping

    public func start() {
        guard !isRunning, !store.isReadOnly else { return }
        (isRunning, isAsleep, isOnline, hasHeardFromNetwork) = (true, false, true, false)
        round += 1
        store.watchesChanged = { [weak self] in self?.refresh() }
        files = FileWatcher(ignoring: store.home.root.path) { [weak self] paths in Task { @MainActor in self?.filesChanged(paths) } }
        // A new one every time, because a monitor that was cancelled cannot be started again.
        let network = NWPathMonitor()
        network.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online) }
        }
        network.start(queue: DispatchQueue(label: "verso.network", qos: .utility))
        self.network = network
        openInbox()
        watchedFiles = Set(fileWatches().map(\.watch.id))
        refresh()
        catchUpOnFiles()
        drainInbox()
    }

    public func stop() {
        isRunning = false
        dropChecks()
        files?.stop(); files = nil
        (watchedPaths, watchedFiles, changedFiles, busyFiles, fileTries) = ([], [], [:], [], [:])
        network?.cancel(); network = nil
        inbox?.cancel(); inbox = nil
        retry?.cancel(); retry = nil
        draining?.cancel(); draining = nil
    }

    /// The Mac is about to sleep. From here until `wake` nothing runs, not even in the short moments when macOS wakes up
    /// by itself with the lid closed. Whatever is being checked right now is dropped without drawing any conclusion: its
    /// connection is about to break, and that would look like an outage.
    public func sleep() {
        guard isRunning else { return }
        isAsleep = true
        draining?.cancel(); draining = nil
        dropChecks()
    }

    /// The Mac just woke. Wi-Fi needs a moment, then everything overdue is checked once.
    public func wake() {
        isAsleep = false
        resume(after: wakePause)
    }

    private var isActive: Bool { isRunning && !isAsleep }

    private func dropChecks() {
        timer?.cancel(); timer = nil
        pause?.cancel(); pause = nil
        queue = []
        running.values.forEach { $0.work.cancel() }
        running = [:]
        announceFound()    // already saved, so it would never be announced later
    }

    private func networkChanged(_ online: Bool) {
        let cameBack = online && !isOnline
        (isOnline, hasHeardFromNetwork) = (online, true)
        if cameBack { resume(after: 3) }
    }

    private func resume(after seconds: Double) {
        guard isActive else { return }
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, isActive else { return }
            pause = nil
            refresh()
            for (id, changed) in changedFiles where !busyFiles.contains(id) {
                changedFiles[id] = nil
                look(at: id, changed: changed)
            }
            drainInbox()
        }
    }

    private func refresh() {
        guard isActive else { return }
        refreshFiles()
        runDue()
    }

    // MARK: Checks on a schedule

    private func canRun(_ watch: Watch) -> Bool {
        guard !watch.paused, !watch.source.isInstant, !isChecking(watch.id) else { return false }
        return isOnline || watch.source.address == nil || watch.source.address.flatMap(Fetcher.webURL)?.host().map(Checker.isLocal) == true
    }

    /// When it may look again because of the time of day, if that isn't now. The very first look says nothing and only learns what
    /// is there, so it doesn't wait, and neither does one that has to find out whether it works again.
    public func waits(_ watch: Watch) -> Date? { !resting(watch) && (watch.state.seenItems == nil || watch.state.failures > 0) ? nil : opens(watch) }

    /// The hours that belong to work were changed, or somebody says that it is something else now.
    public func hoursChanged() {
        guard isActive else { return }
        for watch in store.watches where running[watch.id]?.manual == false && resting(watch) {
            running.removeValue(forKey: watch.id)?.work.cancel()
        }
        runDue()
    }

    private func runDue(now: Date = .now) {
        guard isActive else { return }
        // While it waits for the Wi-Fi to come back, only what was asked for by hand runs. The rest follows after that.
        for watch in store.watches where pause == nil && canRun(watch) && waits(watch) == nil {
            let next = watch.nextCheckAt ?? .distantPast
            // Whatever is nearly due joins in, so the radio and the processor wake once instead of several times. That means a
            // tenth of the planned wait, which is short when a first failure is about to be confirmed.
            let planned = watch.checkedAt.map { next.timeIntervalSince($0) } ?? watch.every
            let slack = watch.state.failures > 0 ? 0 : min(30, max(0, min(planned, watch.every)) * 0.1)
            // Further ahead than any wait gets: it was booked while the clock was wrong.
            let isNonsense = (watch.state.offlineSince ?? watch.checkedAt ?? .distantPast) > now || next > now.addingTimeInterval(3 * max(watch.every, 86400))
            if next <= now.addingTimeInterval(slack) || isNonsense { queue.append((watch.id, false)) }
        }
        pump()
        schedule()
    }

    private func schedule() {
        timer?.cancel()
        timer = nil
        guard isActive, pause == nil, let next = store.watches.filter(canRun).compactMap({ watch in waits(watch).map { max($0, watch.nextCheckAt ?? $0) } ?? watch.nextCheckAt }).min() else { return }
        let wait = max(1, next.timeIntervalSinceNow)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Wall-clock time, so a check that came due during sleep happens right after waking. The leeway lets macOS
        // fold this wake-up into one that is happening anyway.
        timer.schedule(wallDeadline: .now() + wait, leeway: .milliseconds(Int(min(30, max(0.5, wait * 0.1)) * 1000)))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.runDue() } }
        timer.resume()
        self.timer = timer
    }

    private func pump() {
        while isActive, running.count < Self.maxAtOnce, !queue.isEmpty {
            let (id, manual) = queue.removeFirst()
            // The hours or profile may have changed while the other checks ran.
            guard let watch = store.watches.first(where: { $0.id == id }), !watch.paused, !watch.source.isInstant,
                  waits(watch) == nil || manual && resting(watch) else { continue }
            let etag = watch.state.value == nil ? nil : watch.state.etag
            var known = watch.state
            if returning(watch) { known.catchingUp = true }
            let work = Task.detached(priority: .utility) { [checker, secrets, known] in
                // Read here, because the Keychain can take a moment. Without what belongs to it, a check would only find out what
                // strangers get to see, and report that as news.
                guard let headers = watch.hasHeaders ? secrets.headers(for: id, at: watch.source.address ?? "") : [:] else {
                    return CheckResult.unreadable("Its token can’t be read from the Keychain right now")
                }
                if watch.hasHeaders, headers.isEmpty { return .unreadable("Its token is missing from the Keychain. Open this watch to enter it again") }
                guard !Task.isCancelled else { return .offline }
                return await checker.check(watch.source, headers: headers, etag: etag, known: known)
            }
            started += 1
            let check = Check(number: started, manual: manual, work: work)
            running[id] = check
            Task { [weak self] in
                let result = await work.value
                self?.finished(watch, result, check.number)
            }
        }
        if running.isEmpty, queue.isEmpty { announceFound() }
    }

    private func announceFound() {
        patience?.cancel(); patience = nil
        guard !found.isEmpty else { return }
        // A watch or its old mailbox may have gone while another check was still running.
        let saved = Set(store.alerts.map(\.id))
        let restingIDs = Set(store.watches.filter(resting).map(\.id))
        let alerts = found.filter { saved.contains($0.id) && !($0.watchID.map(restingIDs.contains) ?? false) }
        found = []
        let back = alerts.filter { caughtUp[$0.id] != nil }
        let kinds = back.compactMap { caughtUp[$0.id] }
        caughtUp = [:]
        if back.count > 3, let welcomeBack {
            welcomeBack(back, kinds)
            let others = alerts.filter { !back.contains($0) }
            if !others.isEmpty { announce(others) }
        } else if !alerts.isEmpty { announce(alerts) }
    }

    private func finished(_ started: Watch, _ result: CheckResult, _ number: Int) {
        guard let check = running[started.id], check.number == number else { return }    // dropped by `stop` or `sleep`
        running[started.id] = nil
        // Edited, paused or deleted while the check was under way: the answer is to a question nobody is asking any more.
        if let watch = store.watches.first(where: { $0.id == started.id }), watch.source == started.source, watch.rule == started.rule,
           watch.headerVersion == started.headerVersion, !watch.paused, check.manual || !resting(watch) {
            apply(result, to: watch)
            if watch.source.forge != nil { checkedForge?() }
        }
        // Not just the next in line: an edited watch still needs a check of its own.
        runDue()
    }

    func apply(_ result: CheckResult, to watch: Watch) {
        let now = Date.now
        var previous: String?, text: String?, sample: Double?
        if case .found(let seen) = result {
            sample = seen.number
            if watch.rule == .changes, watch.state.digest != WatchJudge.fingerprint(seen.value) {
                previous = store.fullText(of: watch.id)
                text = seen.value
            }
        }
        let opened = watch.source.forge != nil || watch.source.isNotion ? store.openedRequests : [:]
        var fresh = [News]()
        let (judged, draft) = WatchJudge.judge(watch, result, previousText: previous, now: now, opened: opened, calendar: store.calendar, fresh: &fresh)
        var state = judged
        let back = returning(watch) || watch.state.catchingUp == true
        if back {
            switch result {
            case .same, .found: state.catchingUp = nil
            default: state.catchingUp = true
            }
        }
        // An answer that was judged to be no answer, such as an empty page, must not replace the text to compare with.
        if state.digest == watch.state.digest { text = nil }
        // Never right away again, whatever interval was asked for.
        var delay = max(1, WatchJudge.delay(after: result, for: watch, state: state))
        if ProcessInfo.processInfo.isLowPowerModeEnabled { delay *= 2 }
        // On returning, keep each link and set of to-dos in the list, even when the bubble only gives totals.
        let drafts = back && draft != nil && !fresh.isEmpty ? fresh.map(\.alert) : draft.map { [$0] } ?? []
        let saved = store.record(watch.id, state: state, drafts: drafts, sample: sample, text: text, next: now.addingTimeInterval(delay), now: now)
        guard !saved.isEmpty, draft?.silent != true, !resting(watch), !isMuted(watch, now) else { return }
        if back {
            for (index, alert) in saved.reversed().enumerated() {
                caughtUp[alert.id] = WorkNews(watch.source, index < fresh.count ? fresh[fresh.count - 1 - index] : nil)
            }
        }
        found += saved
        if patience == nil {
            patience = Task { [weak self, longestWait] in
                try? await Task.sleep(for: .seconds(longestWait))
                if !Task.isCancelled { self?.announceFound() }
            }
        }
    }

    private func isMuted(_ watch: Watch, _ now: Date) -> Bool { watch.mutedUntil.map { $0 > now } ?? false }

    /// Only an explicit request can interrupt a day off. Saving a watch still waits for its turn.
    public func checkNow(_ id: Int) { request(id, manual: true) }
    public func checkAfterSave(_ id: Int) { request(id, manual: false) }

    private func request(_ id: Int, manual: Bool) {
        guard isActive, let watch = store.watches.first(where: { $0.id == id }), !watch.paused, !watch.source.isInstant,
              !isChecking(id), waits(watch) == nil || manual && resting(watch) else { return }
        queue.insert((id, manual), at: 0)
        pump()
    }

    public func isChecking(_ id: Int) -> Bool { running[id] != nil || queue.contains { $0.id == id } }
    /// Nothing under way and nothing booked, so the processor can sleep.
    var isIdle: Bool { timer == nil && pause == nil && running.isEmpty && queue.isEmpty && busyFiles.isEmpty }

    // MARK: Files

    private func fileWatches() -> [(watch: Watch, path: String, matching: String)] {
        store.watches.compactMap { watch in
            if case .file(let path, let matching) = watch.source, !watch.paused { (watch, path, matching) } else { nil }
        }
    }

    private func refreshFiles() {
        let active = fileWatches()
        let paths = Set(active.map(\.path))
        if paths != watchedPaths {
            watchedPaths = paths
            files?.watch(Array(paths))
        }
        // A new watch starts from how the file looks now, so only later changes count. The same goes for one that was
        // paused: like the events of a paused script, what happened in the meantime was not wanted.
        let known = watchedFiles
        watchedFiles = Set(active.map(\.watch.id))
        for entry in active where entry.watch.state.fileOffset == nil || !known.contains(entry.watch.id) {
            store.record(entry.watch.id, state: FileCheck.remember(entry.path, entry.matching, entry.watch.state), draft: nil)
        }
    }

    /// Notices files that changed while the app was not running. Folders are skipped: Finder touches them all the time.
    private func catchUpOnFiles() {
        for entry in fileWatches() {
            var isFolder: ObjCBool = false
            let real = FileWatcher.realPath(entry.path)
            if FileManager.default.fileExists(atPath: real, isDirectory: &isFolder), isFolder.boolValue { continue }
            look(at: entry.watch.id, changed: [real])
        }
    }

    private func filesChanged(_ paths: [String]) {
        guard isRunning else { return }
        for entry in fileWatches() {
            let relevant = FileCheck.relevant(paths, to: entry.path)
            if !relevant.isEmpty { look(at: entry.watch.id, changed: relevant) }
        }
    }

    private func look(at id: Int, changed: [String]) {
        guard isActive, !busyFiles.contains(id) else {
            let waiting = changedFiles[id] ?? []
            changedFiles[id] = waiting + changed.filter { !waiting.contains($0) }
            return
        }
        guard let watch = store.watches.first(where: { $0.id == id }), case .file(let path, let matching) = watch.source else { return }
        busyFiles.insert(id)
        let round = round
        Task { [weak self] in
            // Off the main thread, because a file can sit on a slow or sleeping disk.
            let (seen, isUnread) = await Task.detached(priority: .utility) {
                let seen = FileCheck.look(at: path, name: watch.name, matching: matching, changed: changed, known: watch.state)
                return (seen, !matching.isEmpty && seen.draft == nil && seen.state == watch.state && FileCheck.isBehind(path, watch.state))
            }.value
            self?.looked(watch, seen.draft, seen.state, round)
            if isUnread { self?.lookAgain(at: id, changed: changed, round) } else { self?.fileTries[id] = nil }
        }
    }

    /// A file that could not be read is tried again for a while. After that, its next change or the next start has another go.
    private func lookAgain(at id: Int, changed: [String], _ round: Int) {
        guard round == self.round, fileTries[id, default: 0] < 10 else { return }
        fileTries[id, default: 0] += 1
        Task { [weak self, retryDelay] in
            try? await Task.sleep(for: .seconds(retryDelay))
            if let self, round == self.round { look(at: id, changed: changed) }
        }
    }

    private func looked(_ started: Watch, _ draft: AlertDraft?, _ seen: WatchState, _ round: Int) {
        guard isRunning, round == self.round else { return }    // stopped in the meantime
        busyFiles.remove(started.id)
        if let watch = store.watches.first(where: { $0.id == started.id }), watch.source == started.source, !watch.paused {
            let now = Date.now
            var state = watch.state
            (state.fileOffset, state.fileModified, state.digest) = (seen.fileOffset, seen.fileModified, seen.digest)
            let limited = draft.map { WatchJudge.limit($0, &state, now) }
            if let limited { state.value = limited.body }
            if limited != nil || state != watch.state {
                let alert = store.record(watch.id, state: state, draft: limited, now: now)
                if let alert, limited?.silent != true, !isMuted(watch, now) { announce([alert]) }
            }
        }
        if let more = changedFiles.removeValue(forKey: started.id) { look(at: started.id, changed: more) }
    }

    // MARK: Scripts

    private func openInbox() {
        let fd = open(store.home.inbox.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let source, !source.data.isDisjoint(with: [.delete, .rename, .revoke]) { self.reopenInbox() }
                self.drainInbox()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        inbox = source
    }

    /// The folder itself was moved or deleted. Scripts will make a new one, so have it ready and listen to that instead.
    private func reopenInbox() {
        inbox?.cancel(); inbox = nil
        try? store.home.prepare()
        openInbox()
    }

    public func drainInbox() {
        guard isActive else { return }
        guard draining == nil else { inboxChanged = true; return }
        inboxChanged = false
        draining = Task { [weak self, folder = store.home.inbox] in
            let names = await Task.detached(priority: .utility) { Inbox.waiting(in: folder) }.value
            guard !Task.isCancelled, let self, isActive else { return }
            var alerts: [Alert] = [], retryNeeded = names == nil
            defer {
                if !Task.isCancelled {
                    draining = nil
                    if retryNeeded { retryLater() }
                    else if inboxChanged { drainInbox() }
                    let active = Set(store.watches.filter { !isMuted($0, .now) }.map(\.id))
                    alerts.removeAll { $0.watchID.map { !active.contains($0) } ?? false }
                    if !alerts.isEmpty { announce(alerts) }
                }
            }
            guard let names else { return }
            for start in stride(from: 0, to: names.count, by: Inbox.portion) {
                let batch = await Task.detached(priority: .utility) {
                    Inbox.read(names[start...].prefix(Inbox.portion), in: folder)
                }.value
                guard !Task.isCancelled, isActive else { return }
                if !batch.complete { retryNeeded = true }
                let files = batch.files.filter { connections[$0.event.id] != .running }
                guard !files.isEmpty else { continue }
                let connected = Set(files.compactMap { connections[$0.event.id] == .handled ? $0.event.id : nil })
                // One that can’t be filed must not hold up the others.
                let together: [Store.Filing?]? = store.fileEvents(files.map(\.event), connected: connected)
                let results = together ?? files.map { store.fileEvents([$0.event], connected: connected)?.first }
                var items: [InboxEvent] = [], saved: [Inbox.File] = []
                for (file, result) in zip(files, results) {
                    let event = file.event
                    switch result {
                    case nil:
                        retryNeeded = true
                        continue
                    case .needsConnection:
                        requestConnection(event)
                        continue
                    case .duplicate: break
                    case .filed(let alert):
                        if event.type != .notify { items.append(event) }
                        if let alert { alerts.append(alert) }
                    }
                    connections[event.id] = nil
                    saved.append(file)
                }
                if !items.isEmpty { added(items) }
                // Even a stop before removal is safe: the next pass will recognise the receipts.
                guard !Task.isCancelled else { return }
                let removed = await Task.detached(priority: .utility) { [saved] in
                    var complete = true
                    for file in saved where !file.remove() { complete = false }
                    return complete
                }.value
                guard !Task.isCancelled else { return }
                if !removed { retryNeeded = true }
            }
        }
    }

    private func requestConnection(_ event: InboxEvent) {
        guard connect != nil, connections[event.id] == nil else { return }
        connections[event.id] = .running
        Task { [weak self] in
            guard let self else { return }
            guard isActive, let connect else { connections[event.id] = nil; return }
            await connect(event)
            // A failed receipt must retry only the save.
            connections[event.id] = .handled
            drainInbox()
        }
    }

    /// Nothing else may happen for hours that would make it look at the inbox again.
    private func retryLater() {
        guard retry == nil else { return }
        retry = Task { [weak self, retryDelay] in
            try? await Task.sleep(for: .seconds(retryDelay))
            guard !Task.isCancelled, let self else { return }
            retry = nil
            drainInbox()
        }
    }
}
