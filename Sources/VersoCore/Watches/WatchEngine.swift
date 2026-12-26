import Foundation
import Network

/// Runs the watchlist. Nothing here ticks: one timer sleeps until the next check is due, files and scripts are
/// reported by the system, and checks run at low priority so macOS can put them on the efficiency cores.
@MainActor
public final class WatchEngine {
    private let store: Store
    public let checker: Checker
    public let secrets: any Secrets
    package let github: GitHubSignIn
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

    private struct Check { let number: Int, manual: Bool, work: Task<Void, Never> }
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
    private var filedAlerts: [Alert] = []

    private var files: FileWatcher?
    private var watchedPaths: Set<String> = []
    /// Stream changes and initial snapshots must happen in order, even when a disk takes seconds to wake.
    private let fileSetup = DispatchQueue(label: "verso.fileSetup", qos: .utility)
    private var watchedFiles: [Int: WatchSource] = [:]
    /// Changes that arrived while the same file was still being looked at, or while the Mac was asleep.
    private var changedFiles: [Int: [String]] = [:]
    private var busyFiles: [Int: Int] = [:]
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
    private var deferredConnection = false

    public init(store: Store, checker: Checker = Checker(), secrets: any Secrets) {
        github = GitHubSignIn(store, secrets)
        (self.store, self.checker, self.secrets) = (store, checker, secrets)
    }

    // MARK: Starting and stopping

    public func start() {
        guard !isRunning, !store.isReadOnly else { return }
        (isRunning, isAsleep, isOnline, hasHeardFromNetwork) = (true, false, true, false)
        store.watchesChanged = { [weak self] in self?.refresh() }
        openInbox()
        if checking { startChecks() }
        drainInbox()
    }

    // The inbox also carries ideas, tasks and reminders. Keep it open independently of the watches.
    private var checking = true
    private var quiet = Set<Int>()
    private var firstLook = Set<Int>()
    private var immediate = false
    private var resumedAt = Date.distantPast
    private static let quietKey = "watch.firstLook"

    package static func quietStart(for watches: [Watch]) -> (String, String?) {
        let ids = watches.compactMap { watch -> String? in
            if case .hook = watch.source { return nil }
            return watch.paused ? nil : String(watch.id)
        }
        return (quietKey, ids.isEmpty ? nil : "\(Date.now.timeIntervalSince1970)|" + ids.joined(separator: ","))
    }

    package func setChecking(_ on: Bool) {
        guard checking != on else { return }
        checking = on
        immediate = on
        if !on { stopChecks() }
        else if isRunning {
            startChecks()
            deferredConnection = false
            drainInbox()
        }
    }

    private func startChecks() {
        round += 1
        let parts = (store.setting(Self.quietKey) ?? "").split(separator: "|", maxSplits: 1)
        resumedAt = parts.count == 2 ? Date(timeIntervalSince1970: Double(parts[0]) ?? 0) : .distantPast
        quiet = Set((parts.last ?? "").split(separator: ",").compactMap { Int($0) })
        // After a restart the first attempt may be hours late. Keep its cutoff but report undated changes.
        firstLook = quiet
        files = FileWatcher(ignoring: store.home.root.path) { [weak self, round] paths in
            Task { @MainActor in if self?.round == round { self?.filesChanged(paths) } }
        }
        // A new one every time, because a monitor that was cancelled cannot be started again.
        let network = NWPathMonitor()
        network.pathUpdateHandler = { [weak self, round] path in
            let online = path.status == .satisfied
            Task { @MainActor in if self?.round == round { self?.networkChanged(online) } }
        }
        network.start(queue: DispatchQueue(label: "verso.network", qos: .utility))
        self.network = network
        refreshFiles(catchingUp: true)
        runDue()
    }

    private func learned(_ id: Int) {
        guard quiet.remove(id) != nil else { return }
        firstLook.remove(id)
        store.set(Self.quietKey, quiet.isEmpty ? nil : "\(resumedAt.timeIntervalSince1970)|" + quiet.map(String.init).joined(separator: ","))
    }

    private func stopChecks() {
        immediate = false
        round += 1
        if !checking { found = []; caughtUp = [:] }
        dropChecks()
        if let files { fileSetup.async { files.stop() } }
        files = nil
        (watchedPaths, watchedFiles, changedFiles, busyFiles, fileTries) = ([], [:], [:], [:], [:])
        network?.cancel(); network = nil
        isOnline = true
        hasHeardFromNetwork = false
    }

    public func stop() {
        isRunning = false
        stopChecks()
        draining?.cancel(); draining = nil
        announceFiled()
        inbox?.cancel(); inbox = nil
        retry?.cancel(); retry = nil
    }

    /// The Mac is about to sleep. From here until `wake` nothing runs, not even in the short moments when macOS wakes up
    /// by itself with the lid closed. Whatever is being checked right now is dropped without drawing any conclusion: its
    /// connection is about to break, and that would look like an outage.
    public func sleep() {
        guard isRunning else { return }
        isAsleep = true
        immediate = false
        draining?.cancel(); draining = nil
        announceFiled()
        dropChecks()
    }

    /// The Mac just woke. Wi-Fi needs a moment, then everything overdue is checked once.
    public func wake() {
        isAsleep = false
        if checking { resume(after: wakePause) } else { drainInbox() }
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
        if !online { immediate = false }
        let cameBack = online && !isOnline
        (isOnline, hasHeardFromNetwork) = (online, true)
        if cameBack { resume(after: 3) }
    }

    private func resume(after seconds: Double) {
        guard checking, isActive else { return }
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, isActive else { return }
            pause = nil
            refresh()
            for (id, changed) in changedFiles where busyFiles[id] == nil {
                changedFiles[id] = nil
                look(at: id, changed: changed)
            }
            drainInbox()
        }
    }

    private func refresh() {
        guard checking, isActive else { return }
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
        guard checking, isActive else { return }
        for watch in store.watches where running[watch.id]?.manual == false && !firstLook.contains(watch.id) && resting(watch) {
            running.removeValue(forKey: watch.id)?.work.cancel()
        }
        runDue()
    }

    private func runDue(now: Date = .now) {
        guard checking, isActive else { return }
        // While it waits for the Wi-Fi to come back, only what was asked for by hand runs. The rest follows after that.
        for watch in store.watches where pause == nil && canRun(watch) {
            if firstLook.contains(watch.id) {
                if let retry = watch.state.retryAt, retry > now { firstLook.remove(watch.id) }
                else { queue.append((watch.id, false)); continue }
            }
            guard waits(watch) == nil else { continue }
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
                  firstLook.contains(id) || waits(watch) == nil || manual && resting(watch) else { continue }
            var known = watch.state
            // A new mailbox normally fetches just one subject. Here every new message needs a date.
            if case .mail = watch.source, quiet.contains(id), known.seenItems == nil { known.seenItems = [] }
            // Wispr normally delivers one meeting at a time. Learn the entire backlog at the cutoff.
            if returning(watch) || watch.source == .wispr && quiet.contains(id) { known.catchingUp = true }
            started += 1
            let number = started
            var checker = self.checker
            if case .github = watch.source { checker.signIn = (github, watch, manual) }
            let work = Task.detached(priority: .utility) { [weak self, checker, secrets, known] in
                let result: CheckResult
                // Reading the Keychain can take a moment. Without the token we might report a stranger’s view as news.
                if let headers = watch.hasHeaders ? secrets.headers(for: id, at: watch.source.address ?? "") : [:] {
                    guard !Task.isCancelled else { return }
                    if watch.hasHeaders, headers.isEmpty {
                        result = .unreadable("Its token is missing from the Keychain. Open this watch to enter it again")
                    } else {
                        var etag = watch.state.value == nil ? nil : watch.state.etag
                        if case .page = watch.source, watch.state.readWholePage != true { etag = nil }
                        result = await checker.check(watch.source, headers: headers, etag: etag, known: known)
                    }
                } else { result = .unreadable("Its token can’t be read from the Keychain right now") }
                guard !Task.isCancelled else { return }
                // Take a fresh snapshot after the fetch. A request can have been opened in the meantime.
                while let snapshot = await self?.snapshot(watch, number, result) {
                    let verdict = Self.compare(result, snapshot)
                    if await self?.finished(snapshot, verdict, number) != false { return }
                }
            }
            running[id] = Check(number: number, manual: manual, work: work)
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

    struct Snapshot: Sendable {
        let watch: Watch, previous: String?, opened: [String: Date], calendar: Calendar
        /// The first look after days off.
        let isBack: Bool
        var baseline: WatchJudge.Baseline? = nil
    }

    private func snapshot(_ started: Watch, _ number: Int, _ result: CheckResult) -> Snapshot? {
        guard let check = running[started.id], check.number == number else { return nil }    // dropped by `stop` or `sleep`
        // Edited, paused or deleted while the check was under way: the answer is to a question nobody is asking any more.
        guard let watch = store.watches.first(where: { $0.id == started.id }), watch.source == started.source, watch.rule == started.rule,
              watch.headerVersion == started.headerVersion, !watch.paused, check.manual || firstLook.contains(watch.id) || !resting(watch) else {
            running[started.id] = nil
            // Not just the next in line: an edited watch still needs a check of its own.
            runDue()
            return nil
        }
        var previous: String?
        if case .found = result, watch.rule == .changes, watch.state.digest != nil { previous = store.fullText(of: watch.id) }
        return Snapshot(watch: watch, previous: previous, opened: watch.source.hasTalks ? store.openedRequests : [:], calendar: store.calendar,
                        isBack: returning(watch) || watch.state.catchingUp == true || watch.source == .wispr && quiet.contains(watch.id),
                        baseline: quiet.contains(watch.id) ? .init(since: resumedAt, immediate: immediate && firstLook.contains(watch.id)) : nil)
    }

    struct Verdict: Sendable {
        let state: WatchState, draft: AlertDraft?, fresh: [News], sample: Double?, text: String?, delay: TimeInterval, isBack: Bool, now: Date
    }

    nonisolated static func compare(_ result: CheckResult, _ snapshot: Snapshot) -> Verdict {
        let watch = snapshot.watch, now = Date.now
        var fresh = [News]()
        var (state, draft) = WatchJudge.judge(watch, result, previousText: snapshot.previous, now: now, opened: snapshot.opened, calendar: snapshot.calendar, fresh: &fresh, baseline: snapshot.baseline)
        if snapshot.isBack {
            switch result {
            case .same, .found: state.catchingUp = nil
            default: state.catchingUp = true
            }
        }
        var text: String?, sample: Double?
        if case .found(let seen) = result {
            sample = seen.number
            if watch.rule == .changes, state.digest != watch.state.digest {
                text = if case .page = watch.source { String(seen.value.prefix(WatchJudge.keptText)) } else { seen.value }
            }
        }
        return Verdict(state: state, draft: draft, fresh: fresh, sample: sample, text: text, delay: WatchJudge.delay(after: result, for: watch, state: state), isBack: snapshot.isBack, now: now)
    }

    /// Another edit or a request opened while comparing needs a fresh verdict, without fetching anything twice.
    private func finished(_ snapshot: Snapshot, _ verdict: Verdict, _ number: Int) -> Bool {
        let started = snapshot.watch
        guard running[started.id]?.number == number else { return true }
        if let watch = store.watches.first(where: { $0.id == started.id }) {
            guard watch == started, !watch.source.hasTalks || store.openedRequests == snapshot.opened else { return false }
            apply(verdict, to: watch)
            if watch.source.forge != nil { checkedForge?() }
        }
        running[started.id] = nil
        runDue()
        return true
    }

    func apply(_ verdict: Verdict, to watch: Watch) {
        let now = verdict.now, draft = verdict.draft, fresh = verdict.fresh
        // Never right away again, whatever interval was asked for.
        var delay = max(1, verdict.delay)
        if ProcessInfo.processInfo.isLowPowerModeEnabled { delay *= 2 }
        // Newest first in the feed and on screen. For equal times the last insert comes first.
        var drafts = draft.map { [$0] } ?? []
        if verdict.isBack, draft != nil, !fresh.isEmpty {
            drafts = fresh.prefix(Store.perWatch).reversed().map { item in
                var alert = item.alert
                alert.link = WatchJudge.link(alert.link, for: watch.source)
                return alert
            }
            let older = fresh.count - drafts.count
            if older > 0 {
                if !drafts[0].body.isEmpty { drafts[0].body += "\n" }
                drafts[0].body += older == 1 ? "1 older alert isn’t shown." : "\(older) older alerts aren’t shown."
            }
        }
        // The judge filtered old news before grouping. A broken watch still gets its one warning.
        let resuming = quiet.contains(watch.id)
        firstLook.remove(watch.id)
        let saved = store.record(watch.id, state: verdict.state, drafts: drafts, sample: verdict.sample, text: verdict.text, next: now.addingTimeInterval(delay), now: now)
        if resuming, verdict.state.offlineSince == nil, verdict.state.failures == 0,
           store.watches.first(where: { $0.id == watch.id })?.state == verdict.state { learned(watch.id) }
        guard !saved.isEmpty, draft?.silent != true, !isMuted(watch, now) else { return }
        if resting(watch) {
            // The controller keeps these private until work resumes. A manual check still stays silent.
            if resuming { announce(saved) }
            return
        }
        if verdict.isBack {
            for (index, alert) in saved.reversed().enumerated() {
                caughtUp[alert.id] = WorkNews(watch.source, index < fresh.count ? fresh[index] : nil)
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
    /// A new sign-in is tried out at once, also on a day off. Only a good check tells whose it is.
    public func checkAfterSave(_ id: Int, newSignIn: Bool = false) {
        if newSignIn {
            // Whatever is under way still asks with the old one.
            running.removeValue(forKey: id)?.work.cancel()
            queue.removeAll { $0.id == id }
        }
        request(id, manual: newSignIn)
    }

    private func request(_ id: Int, manual: Bool) {
        guard checking, isActive, let watch = store.watches.first(where: { $0.id == id }), !watch.paused, !watch.source.isInstant,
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

    private func refreshFiles(catchingUp: Bool = false) {
        let active = fileWatches(), paths = Set(active.map(\.path))
        if paths != watchedPaths, let files {
            watchedPaths = paths
            fileSetup.async { files.watch(Array(paths)) }
        }
        let before = watchedFiles
        watchedFiles = Dictionary(uniqueKeysWithValues: active.map { ($0.watch.id, $0.watch.source) })
        for (id, source) in before where watchedFiles[id] != source {
            busyFiles[id] = nil; changedFiles[id] = nil; fileTries[id] = nil
        }
        for (watch, path, matching) in active where before[watch.id] != watch.source {
            started += 1
            let number = started
            busyFiles[watch.id] = number
            fileSetup.async { [weak self, quiet] in
                // A new or resumed watch starts from today. A restart has to catch up on missed changes.
                let seen: WatchState?, paths: [String]
                if catchingUp, !quiet.contains(watch.id), watch.state.fileOffset != nil {
                    var folder: ObjCBool = false
                    let real = FileWatcher.realPath(path)
                    let skip = FileManager.default.fileExists(atPath: real, isDirectory: &folder) && folder.boolValue
                    (seen, paths) = (nil, skip ? [] : [real])
                } else {
                    (seen, paths) = (FileCheck.remember(path, matching, watch.state), [])
                }
                Task { @MainActor in
                    guard let self, self.busyFiles[watch.id] == number else { return }
                    self.busyFiles[watch.id] = nil
                    guard self.store.watches.contains(where: { $0.id == watch.id && $0.source == watch.source && !$0.paused }) else { return }
                    if let seen { self.store.record(watch.id, state: seen, draft: nil); self.learned(watch.id) }
                    let waiting = paths + (self.changedFiles.removeValue(forKey: watch.id) ?? [])
                    if !waiting.isEmpty { self.look(at: watch.id, changed: waiting) }
                }
            }
        }
    }

    private func filesChanged(_ paths: [String]) {
        guard isRunning else { return }
        for entry in fileWatches() { look(at: entry.watch.id, changed: paths) }
    }

    private func look(at id: Int, changed: [String]) {
        guard isActive, busyFiles[id] == nil else {
            let waiting = changedFiles[id] ?? []
            changedFiles[id] = waiting + changed.filter { !waiting.contains($0) }
            return
        }
        guard let watch = store.watches.first(where: { $0.id == id }), case .file(let path, let matching) = watch.source else { return }
        started += 1
        let number = started, round = round
        busyFiles[id] = number
        Task { [weak self] in
            // Off the main thread, because a file can sit on a slow or sleeping disk.
            let (seen, isUnread) = await Task.detached(priority: .utility) {
                let relevant = FileCheck.relevant(changed, to: path)
                guard !relevant.isEmpty else { return ((draft: AlertDraft?.none, state: watch.state), false) }
                let seen = FileCheck.look(at: path, name: watch.name, matching: matching, changed: relevant, known: watch.state)
                return (seen, !matching.isEmpty && seen.draft == nil && seen.state == watch.state && FileCheck.isBehind(path, watch.state))
            }.value
            guard self?.busyFiles[id] == number else { return }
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
        busyFiles[started.id] = nil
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

    /// A receipt survives sleep and a restart. There won't be a second chance to announce its alert.
    private func announceFiled() {
        guard !filedAlerts.isEmpty else { return }
        let now = Date.now
        let active = Set(store.watches.filter { !$0.paused && !isMuted($0, now) }.map(\.id))
        let alerts = filedAlerts.filter { $0.watchID.map(active.contains) ?? true }
        filedAlerts = []
        if checking, !alerts.isEmpty { announce(alerts) }
    }

    public func drainInbox() {
        guard isActive else { return }
        guard draining == nil else { inboxChanged = true; return }
        inboxChanged = false
        draining = Task { [weak self, folder = store.home.inbox] in
            let names = await Task.detached(priority: .utility) { Inbox.waiting(in: folder) }.value
            guard !Task.isCancelled, let self, isActive else { return }
            var retryNeeded = names == nil
            defer {
                if !Task.isCancelled {
                    draining = nil
                    if retryNeeded { retryLater() }
                    else if inboxChanged { drainInbox() }
                    announceFiled()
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
                        // The file itself is the durable request. Don't run a sign-in tool while Watch is off.
                        if checking { requestConnection(event) }
                        else if !deferredConnection { deferredConnection = true; items.append(event) }
                        continue
                    case .duplicate: break
                    case .filed(let alert):
                        if event.type != .notify || !checking { items.append(event) }
                        if checking, let alert { filedAlerts.append(alert) }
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
            guard checking, isActive, let connect else { connections[event.id] = nil; if !checking { drainInbox() }; return }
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
