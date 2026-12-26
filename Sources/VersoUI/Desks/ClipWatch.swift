import AppKit
import Observation
import UniformTypeIdentifiers
import VersoCore

@MainActor @Observable
final class ClipWatch {
    enum State: Equatable {
        case off, needsPermission, askEveryTime, denied, paused(until: Date), watching

        init(_ permission: NSPasteboard.AccessBehavior) {
            switch permission {
            case .alwaysAllow: self = .watching
            case .alwaysDeny: self = .denied
            case .default: self = .needsPermission
            default: self = .askEveryTime
            }
        }

        var instruction: String? {
            switch self {
            case .needsPermission: "Copy something, then choose Always Allow."
            case .askEveryTime: "Choose Always Allow for Verso under Paste from Other Apps."
            case .denied: "macOS doesn't let me see copies. Allow it under Paste from Other Apps."
            default: nil
            }
        }

        var help: String? {
            guard instruction != nil else { return nil }
            let settings = "Choose Always Allow for Verso in System Settings → Privacy & Security → Paste from Other Apps."
            return self == .needsPermission ? settings + " If Verso isn’t listed, copy something first." : settings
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
    @ObservationIgnored private var active: App = (nil, nil)
    @ObservationIgnored private var beforeMenuAction: Int?
    @ObservationIgnored var prepare: (NSPasteboard.ContentsOptions) -> Void
    let reader = PasteReader()

    init(board: NSPasteboard, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         now: @escaping () -> Date = { .now },
         isHere: @escaping () -> Bool = Presence.isHere,
         lowPower: @escaping () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
         frontmost: @escaping () -> App = {
             let app = NSWorkspace.shared.frontmostApplication
             return (app?.localizedName, app?.bundleIdentifier)
         }, access: (() -> NSPasteboard.AccessBehavior)? = nil, receive: @escaping (Copied) -> Void) {
        self.board = board
        prepare = { board.prepareForNewContents(with: $0) }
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
        let pause = pausedUntil.flatMap { $0 > now() ? $0 : nil }
        if self.enabled == enabled && until == pause {
            if excluded != ids {
                poll()
                excluded = ids
            }
            return
        }
        if enabled && observers.isEmpty { observe() }
        if !enabled {
            for (center, token) in observers { center.removeObserver(token) }
            observers.removeAll()
            asleep.removeAll()
        }
        self.enabled = enabled
        until = pause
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
        on(workspace, NSWorkspace.didActivateApplicationNotification) { $0.poll() }
        on(.default, .NSProcessInfoPowerStateDidChange) { $0.schedule() }
        on(.default, .NSSystemClockDidChange) { if $0.until != nil { $0.refresh() } }
        on(.default, NSApplication.didBecomeActiveNotification) { $0.poll() }
        // The floating panel can take ⌘C while a different app is still frontmost.
        on(.default, NSMenu.willSendActionNotification) { watch in
            if watch.state == .watching { watch.beforeMenuAction = watch.board.changeCount }
        }
        on(.default, NSMenu.didSendActionNotification) { watch in
            defer { watch.beforeMenuAction = nil }
            if let count = watch.beforeMenuAction, count != watch.board.changeCount { watch.poll(fromVerso: true) }
        }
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
        active = frontmost()
        state = State(access())
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard state == .watching || state.instruction != nil else { return }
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

    func poll(fromVerso: Bool = false) {
        guard timer != nil else { return }
        onPoll(now())
        let count = board.changeCount
        let last = active
        active = frontmost()
        let current: App = fromVerso ? ("Verso", Bundle.main.bundleIdentifier ?? "local.verso") : active
        let previous = fromVerso ? current : last
        guard count != seen || state != .watching else { return }
        let permission = access()
        if State(permission) != state {
            refresh()
            return
        }
        guard count != seen else { return }
        guard isHere() else { refresh(); return }
        // At an app switch either app might have written the item. Only a declared source can disambiguate it.
        let ambiguous = previous.bundleID != current.bundleID
        let app = ambiguous ? previous : current
        if queued >= 4 {
            if ignores(previous.bundleID) || ignores(current.bundleID) { seen = count }
            return
        }
        seen = count
        guard permission == .alwaysAllow || (permission == .default && !asked) else { return }
        let blocked = ignores(previous.bundleID) || ignores(current.bundleID)
        queued += 1
        pending = Task { [weak self, pending, generation, excluded] in
            await pending?.value
            guard let self else { return }
            defer {
                queued -= 1
                if queued == 3 { poll() }
            }
            guard generation == self.generation, isHere(), access() == permission,
                  permission != .default || !asked else { return }
            let forbidden = excluded.union(self.excluded)
            let result = await reader.read(board.name.rawValue, count: count, permission: permission == .default,
                                           excluding: forbidden, app: app,
                                           blocked: blocked || ignores(previous.bundleID) || ignores(current.bundleID))
            guard generation == self.generation, isHere() else { return }
            if permission == .default {
                if case .asked = result { asked = true }
                refresh()
                return
            }
            guard case .copy(let copy, let declared) = result, access() == .alwaysAllow, !ignores(copy.bundleID),
                  declared || (!ignores(previous.bundleID) && !ignores(current.bundleID)) else { return }
            receive(copy)
        }
    }

    private func ignores(_ id: String?) -> Bool { id.map { excluded.contains($0.lowercased()) } ?? false }

    func picture(excluding apps: Set<String>) async -> Copied? {
        guard isHere() else { return nil }
        let result = await reader.read(board.name.rawValue, count: board.changeCount, permission: false,
                                       excluding: apps, app: (nil, nil), blocked: false, explicit: true)
        guard case .copy(let copy, _) = result, isHere(), !ignores(copy.bundleID) else { return nil }
        return copy
    }

    /// Give a pending copy its turn before taking ownership. A newer change always wins.
    func put(_ item: NSPasteboardItem, local: Bool = true, moveToTop: @escaping () -> Void) async -> Bool {
        guard item.setData(Data(), forType: PasteReader.marker), isHere() else { return false }
        let count = board.changeCount
        poll()
        await pending?.value
        guard isHere(), count == board.changeCount, !reader.busy else { return false }
        prepare(local ? .currentHostOnly : [])
        guard board.writeObjects([item]) else { return false }
        pending = Task { [weak self, pending] in
            await pending?.value
            if self != nil { moveToTop() }
        }
        return true
    }
}

/// Keep all AppKit pasteboard objects local to the queue. A provider may never return.
/// A timeout releases the caller, but never starts a second worker behind a wedged one.
final class PasteReader: Sendable {
    enum Result: Sendable { case asked, copy(Copied, declared: Bool) }
    @MainActor private(set) var busy = false
    @MainActor var deadline: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(2)) }
    private let queue = DispatchQueue(label: "local.verso.paste")

    @MainActor func read(_ name: String, count: Int, permission: Bool, excluding: Set<String>,
                         app: ClipWatch.App, blocked: Bool, explicit: Bool = false) async -> Result? {
        guard !busy else { return nil }
        busy = true
        let (results, reply) = AsyncStream<Result>.makeStream()
        let alarm = Task { [deadline] in await deadline(); reply.finish() }
        defer { alarm.cancel() }
        queue.async {
            let result = autoreleasepool {
                Self.snapshot(name, count: count, permission: permission, excluding: excluding,
                              app: app, blocked: blocked, explicit: explicit)
            }
            Task { @MainActor in
                self.busy = false
                if let result { reply.yield(result) }
                reply.finish()
            }
        }
        for await result in results { return result }
        return nil
    }

    private static func snapshot(_ name: String, count: Int, permission: Bool, excluding: Set<String>,
                                 app: ClipWatch.App, blocked: Bool, explicit: Bool) -> Result? {
        let board = NSPasteboard(name: .init(name))
        func allowed(_ types: [TypeName]) -> Bool { safe(explicit ? types.filter { $0 != marker } : types) }
        guard board.changeCount == count, let types = board.types, allowed(types),
              !blocked || types.contains(source), let items = board.pasteboardItems, let first = items.first,
              items.count <= 1024, items.allSatisfy({ allowed($0.types) }), board.changeCount == count else { return nil }
        var declared: String?
        for item in items where item.types.contains(source) {
            guard let data = item.data(forType: source), data.count <= 512,
                  let id = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !excluding.contains(id.lowercased()), declared == nil || declared == id else { return nil }
            declared = id
        }
        guard !blocked || declared?.isEmpty == false, board.changeCount == count else { return nil }
        if permission {
            guard let type = preferred(first) else { return nil }
            if declared == nil { _ = first.data(forType: type) }
            return .asked
        }
        let origin: ClipWatch.App
        if let id = declared, id != app.bundleID {
            let name = id.isEmpty ? nil : NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName
            origin = (name, id.isEmpty ? nil : id)
        } else { origin = app }
        if explicit, first.types.contains(.fileURL) {
            guard items.count == 1, let raw = first.data(forType: .fileURL), raw.count <= 8192,
                  let url = URL(dataRepresentation: raw, relativeTo: nil), url.isFileURL, url.host?.isEmpty != false,
                  let file = readPicture(url), board.changeCount == count else { return nil }
            return .copy(file, declared: declared != nil)
        }
        guard !explicit || (items.count == 1 && pictures.contains(where: first.types.contains)),
              let bytes = contents(items, explicit: explicit), board.changeCount == count,
              let copy = bytes.decode(origin) else { return nil }
        return .copy(copy, declared: declared != nil)
    }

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

    static func readPicture(_ url: URL) -> Copied? {
        guard url.isFileURL else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let limit = ["tiff", "tif"].contains(url.pathExtension.lowercased()) ? Copied.tiffLimit : Copied.pictureLimit
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit,
              let data = try? file.read(upToCount: limit + 1), data.count == info.st_size else { return nil }
        return Copied(picture: data)
    }

    static func preferred(_ item: NSPasteboardItem) -> TypeName? {
        ([.fileURL] + pictures + [.string, .URL, .rtf]).first { item.types.contains($0) }
    }

    enum Contents: Sendable {
        case text([Data]), rich([Data]), files([Data]), picture(Data)

        func decode(_ app: ClipWatch.App) -> Copied? {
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

    static func contents(_ items: [NSPasteboardItem], explicit: Bool) -> Contents? {
        guard let first = items.first, let type = explicit ? pictures.first(where: first.types.contains) : preferred(first) else { return nil }
        if pictures.contains(type) {
            guard let data = first.data(forType: type), data.count <= (type == .tiff ? Copied.tiffLimit : Copied.pictureLimit) else { return nil }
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
