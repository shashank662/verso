import AppKit
import Observation
import UniformTypeIdentifiers
import VersoCore

@MainActor @Observable
final class ClipWatch {
    enum State: Equatable {
        case off, needsPermission, denied, paused(until: Date), watching

        var help: String? {
            guard self == .needsPermission || self == .denied else { return nil }
            let settings = "Choose Always Allow for Verso in System Settings → Privacy & Security → Paste from Other Apps."
            return self == .denied ? settings : settings + " If Verso isn’t listed, copy something first."
        }
    }

    typealias App = (name: String?, bundleID: String?)
    private(set) var state = State.off
    private let board: NSPasteboard
    private let workspace: NotificationCenter
    private let now: () -> Date
    private let isHere, lowPower: () -> Bool
    private let frontmost: () -> App
    private let access: () -> NSPasteboard.AccessBehavior
    private let receive: (Copied) -> Void
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var until: Date?
    @ObservationIgnored private var excluded: Set<String> = []
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    @ObservationIgnored private var asleep: Set<Notification.Name> = []
    @ObservationIgnored private(set) var timer: Timer?
    @ObservationIgnored private var resume: Task<Void, Never>?
    @ObservationIgnored private(set) var pending: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var queued = 0

    init(board: NSPasteboard, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         now: @escaping () -> Date = { .now },
         isHere: @escaping () -> Bool = Presence.isHere,
         lowPower: @escaping () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
         frontmost: @escaping () -> App = {
             let app = NSWorkspace.shared.frontmostApplication
             return (app?.localizedName, app?.bundleIdentifier)
         }, access: (() -> NSPasteboard.AccessBehavior)? = nil, receive: @escaping (Copied) -> Void) {
        self.board = board
        self.workspace = workspace
        self.now = now
        self.isHere = isHere
        self.lowPower = lowPower
        self.frontmost = frontmost
        self.access = access ?? { board.accessBehavior }
        self.receive = receive
    }

    isolated deinit {
        timer?.invalidate()
        resume?.cancel()
        pending?.cancel()
        for (center, token) in observers { center.removeObserver(token) }
    }

    func set(enabled: Bool, pausedUntil: Date? = nil, excluding apps: Set<String> = []) {
        let ids = Set(apps.map { $0.lowercased() })
        guard self.enabled != enabled || until != pausedUntil || excluded != ids else { return }
        if enabled && observers.isEmpty { observe() }
        if !enabled {
            for (center, token) in observers { center.removeObserver(token) }
            observers.removeAll()
            asleep.removeAll()
        }
        self.enabled = enabled
        until = pausedUntil
        excluded = ids
        refresh()
    }

    private func observe() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (ClipWatch) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
            observers.append((center, token))
        }
        func pair(_ center: NotificationCenter, _ stop: Notification.Name, _ start: Notification.Name) {
            on(center, stop) { $0.asleep.insert(stop); $0.refresh() }
            on(center, start) { $0.asleep.remove(stop); $0.refresh() }
        }
        pair(workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification)
        pair(workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification)
        pair(workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
        pair(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked"), .init("com.apple.screenIsUnlocked"))
        on(.default, .NSProcessInfoPowerStateDidChange) { $0.schedule() }
        on(.default, .NSSystemClockDidChange) { if $0.until != nil { $0.refresh() } }
        on(.default, NSApplication.didBecomeActiveNotification) { $0.poll() }
    }

    /// A fresh start always leaves the current contents alone.
    func refresh() {
        timer?.invalidate()
        timer = nil
        resume?.cancel()
        resume = nil
        generation &+= 1
        guard enabled, asleep.isEmpty, isHere() else { state = .off; return }
        if let until, until > now() {
            state = .paused(until: until)
            let delay = until.timeIntervalSince(now())
            resume = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, delay)))
                if !Task.isCancelled { self?.refresh() }
            }
            return
        }
        until = nil
        seen = board.changeCount
        switch access() {
        case .alwaysAllow: state = .watching
        case .alwaysDeny: state = .denied
        default: state = .needsPermission
        }
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard state == .watching || state == .needsPermission || state == .denied else { return }
        let interval: TimeInterval = lowPower() ? 3 : 1
        let tick = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        tick.tolerance = interval / 2
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }

    /// Use the existing wake-up for housekeeping, even when nothing was copied.
    @ObservationIgnored var onPoll: (Date) -> Void = { _ in }

    func poll() {
        // Keep at most four snapshots while ImageIO is busy. Leave the next change for the first free slot.
        guard timer != nil, queued < 4 else { return }
        onPoll(now())
        let count = board.changeCount
        guard count != seen || state != .watching else { return }
        let permission = access()
        if (permission == .alwaysAllow) != (state == .watching) || (permission == .alwaysDeny) != (state == .denied) {
            refresh()
            return
        }
        guard count != seen else { return }
        seen = count
        guard permission == .alwaysAllow || (permission == .default && !asked) else { return }
        guard isHere() else { refresh(); return }
        let app = frontmost()
        guard let types = board.types, Self.safe(types), !ignores(app.bundleID) || types.contains(Self.source),
              let items = board.pasteboardItems,
              !items.isEmpty, items.count <= 1024, items.allSatisfy({ Self.safe($0.types) }),
              board.changeCount == count else { return }

        // The first access registers Verso in Settings. Never keep a one-time grant.
        if permission == .default {
            guard access() == .default, let item = items.first, let type = Self.preferred(item) else { return }
            let source = items.first { $0.types.contains(Self.source) }
            if source == nil && ignores(app.bundleID) { return }
            asked = true
            if let source { _ = source.data(forType: Self.source) }
            else { _ = item.data(forType: type) }
            refresh()
            return
        }

        guard let origin = origin(of: items, front: app), let contents = Self.contents(items), board.changeCount == count else { return }
        // Take the bytes now. Waiting to ask the pasteboard until the last PNG is ready would lose the next copy.
        queued += 1
        pending = Task { [weak self, pending, generation, origin] in
            await pending?.value
            defer {
                let full = self?.queued == 4
                self?.queued -= 1
                if full { self?.poll() }
            }
            guard self?.generation == generation, let copy = await contents.decode(origin),
                  let self, self.generation == generation, self.isHere(), self.access() == .alwaysAllow else { return }
            self.receive(copy)
        }
    }

    private func origin(of items: [NSPasteboardItem], front: App) -> App? {
        var sourceID: String?
        for item in items where item.types.contains(Self.source) {
            guard let data = item.data(forType: Self.source), data.count <= 512,
                  let id = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !ignores(id), sourceID == nil || sourceID == id else { return nil }
            sourceID = id
        }
        guard let id = sourceID else { return ignores(front.bundleID) ? nil : front }
        guard !id.isEmpty else { return (nil, nil) }
        let name = id == front.bundleID ? front.name : NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName
        return (name, id)
    }

    private func ignores(_ id: String?) -> Bool { id.map { excluded.contains($0.lowercased()) } ?? false }

    /// An explicit paste is allowed even when keeping a history is off. Private items still stay private.
    func picture(excluding apps: Set<String>) -> Data? {
        guard isHere() else { return nil }
        let count = board.changeCount
        guard let types = board.types, Self.safe(types.filter { $0 != Self.marker }),
              let items = board.pasteboardItems, items.count == 1, let item = items.first,
              Self.safe(item.types.filter { $0 != Self.marker }),
              let type = Self.pictures.first(where: item.types.contains) else { return nil }
        if item.types.contains(Self.source) {
            guard let data = item.data(forType: Self.source), data.count <= 512,
                  let source = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !apps.contains(source.lowercased()) else { return nil }
        }
        guard let data = item.data(forType: type), data.count <= Copied.pictureLimit, count == board.changeCount else { return nil }
        return data
    }

    /// The caller knows which row to move. Never trust another program to supply a row id.
    func put(_ item: NSPasteboardItem, moveToTop: @escaping () -> Void) -> Bool {
        guard item.setData(Data(), forType: Self.marker) else { return false }
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { return false }
        pending = Task { [weak self, pending] in
            await pending?.value
            if self != nil { moveToTop() }
        }
        return true
    }
}

private extension ClipWatch {
    typealias TypeName = NSPasteboard.PasteboardType
    static let marker = TypeName("local.verso.notebook")
    static let source = TypeName("org.nspasteboard.source")
    static let pictures: [TypeName] = [.png, .init(UTType.heic.identifier), .init(UTType.jpeg.identifier), .tiff]
    static let privateTypes: Set<String> = [
        "org.nspasteboard.concealedtype", "org.nspasteboard.transienttype", "org.nspasteboard.autogeneratedtype",
        "com.agilebits.onepassword", "com.agilebits.onepassword.password", "com.apple.is-remote-clipboard",
        "de.petermaurer.transientpasteboardtype", "com.typeit4me.clipping", "pasteboard generator type",
        "com.alfredapp.transienttype", "com.runningwithcrayons.alfred.transienttype", "com.apple.passwords"
    ]

    static func safe(_ types: [TypeName]) -> Bool {
        types.count <= 256 && !types.contains {
            let name = $0.rawValue.lowercased()
            return $0 == marker || privateTypes.contains(name) || name.hasPrefix("com.agilebits.onepassword.")
        }
    }

    static func preferred(_ item: NSPasteboardItem) -> TypeName? {
        ([.fileURL, .string, .URL] + pictures + [.rtf]).first { item.types.contains($0) }
    }

    enum Contents: Sendable {
        case text([Data]), rich([Data]), files([Data]), picture(Data)

        @concurrent func decode(_ app: App) async -> Copied? {
            var parts: [String] = []
            switch self {
            case .picture(let data): return Copied(picture: data, app: app.name, bundleID: app.bundleID)
            case .text(let items):
                for data in items {
                    guard let text = String(data: data, encoding: .utf8) else { return nil }
                    parts.append(text)
                }
            case .rich(let items):
                for data in items {
                    guard let text = NSAttributedString(rtf: data, documentAttributes: nil)?.string else { return nil }
                    parts.append(text)
                }
            case .files(let urls):
                for data in urls {
                    guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else { return nil }
                    parts.append(url.lastPathComponent)
                }
                return Copied(text: parts.joined(separator: "\n"), fileNames: true, app: app.name, bundleID: app.bundleID)
            }
            let text = parts.joined(separator: "\n")
            return Copied(text: text, app: app.name, bundleID: app.bundleID)
        }
    }

    static func contents(_ items: [NSPasteboardItem]) -> Contents? {
        guard let first = items.first, let type = preferred(first) else { return nil }
        if pictures.contains(type) {
            guard let data = first.data(forType: type), data.count <= Copied.pictureLimit else { return nil }
            return .picture(data)
        }
        // AppKit has no length query. Check each representation as it arrives, before parsing or combining it.
        var parts: [Data] = [], left = Copied.textLimit - (items.count - 1)
        for item in items {
            guard item.types.contains(type), let data = item.data(forType: type), data.count <= left else { return nil }
            parts.append(data)
            left -= data.count
        }
        if type == .fileURL { return .files(parts) }
        return type == .rtf ? .rich(parts) : .text(parts)
    }
}
