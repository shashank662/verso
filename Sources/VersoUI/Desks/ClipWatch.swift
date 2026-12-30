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
    private(set) var largePicture: Int?
    private(set) var skipUntil: Date?
    private(set) var patternTimedOut = false
    private var patterns: [String] = []
    private var remote = false

    func skipNext() {
        guard state == .watching else { return }
        poll()
        skipUntil = now() + 300
        skipAfter = board.changeCount
    }

    private var skipAfter = 0

    func dismissLargePicture(_ count: Int) {
        if largePicture == count { largePicture = nil }
    }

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
    // Retain the source and its exclusions across retries, even if the frontmost app has changed.
    private struct Change {
        let count: Int
        let previous, current: App
        let excluded: Set<String>
    }
    @ObservationIgnored private var reading: Int?
    @ObservationIgnored private var blanks = (count: -1, tries: 0)
    @ObservationIgnored private var waiting: Change?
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

    func set(enabled: Bool, pausedUntil: Date? = nil, excluding apps: Set<String> = [],
             patterns: [String] = [], remote: Bool = false) {
        let changed = self.patterns != patterns || self.remote != remote
        if self.patterns != patterns { patternTimedOut = false }
        self.patterns = patterns
        self.remote = remote
        let ids = Set(apps.map { $0.lowercased() })
        let pause = pausedUntil.flatMap { $0 > now() ? $0 : nil }
        if !changed && self.enabled == enabled && until == pause {
            if excluded != ids {
                poll()
                excluded = ids
            }
            return
        }
        if enabled && observers.isEmpty { observe() }
        if !enabled || pause != nil { skipUntil = nil }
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
        largePicture = nil
        waiting = nil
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
        if let until = skipUntil {
            if now() >= until { skipUntil = nil }
            else if count != skipAfter {
                // A writer may clear first and publish its types later without changing owners again.
                guard isHere(), access() == .alwaysAllow else { refresh(); return }
                guard board.types?.isEmpty == false else { return }
                skipUntil = nil
                // A read started before Skip must not put the old change count back on completion.
                generation &+= 1
                waiting = nil
                seen = count
                return
            }
        }
        let last = active
        active = frontmost()
        let current: App = fromVerso ? ("Verso", Bundle.main.bundleIdentifier ?? "local.verso") : active
        let previous = fromVerso || last.bundleID == current.bundleID ? current : last
        guard count != seen || state != .watching else { return }
        let permission = access()
        if State(permission) != state {
            refresh()
            return
        }
        guard count != seen else { return }
        guard isHere() else { refresh(); return }
        guard permission == .alwaysAllow || (permission == .default && !asked) else { seen = count; return }
        guard count != reading else { return }
        if waiting?.count != count {
            waiting = Change(count: count, previous: previous, current: current, excluded: excluded)
        }
        guard let change = waiting else { return }
        if reader.busy {
            reader.whenFree = { [weak self] in self?.poll() }
            return
        }
        guard reading == nil else { return }
        waiting = nil
        reading = count
        pending = Task { [weak self, pending, generation] in
            await pending?.value
            guard let self else { return }
            defer {
                reading = nil
                if let waiting, waiting.count != count { poll() }
            }
            guard generation == self.generation, isHere(), access() == permission,
                  permission != .default || !asked else { return }
            if reader.busy {
                if waiting == nil { waiting = change }
                reader.whenFree = { [weak self] in self?.poll() }
                return
            }
            let previous = change.previous, current = change.current
            let forbidden = change.excluded.union(excluded)
            let blocked = [previous.bundleID, current.bundleID].compactMap { $0?.lowercased() }.contains(where: forbidden.contains)
            let result = await reader.read(board.name.rawValue, count: count, permission: permission == .default,
                                           excluding: forbidden, app: previous, blocked: blocked, patterns: patterns, remote: remote)
            guard generation == self.generation, isHere() else { return }
            // A writer may still be between clearContents and setString, with no further change of owner.
            if case .empty = result {
                blanks = blanks.count == count ? (count, blanks.tries + 1) : (count, 1)
                // It stays empty: somebody has cleared it.
                if blanks.tries >= 5 { seen = count } else if waiting == nil { waiting = change }
                return
            }
            seen = count
            if permission == .default {
                if case .asked = result { asked = true }
                refresh()
                return
            }
            guard access() == .alwaysAllow else { return }
            let excludedApp = ignores(previous.bundleID) || ignores(current.bundleID)
            switch result {
            case .slowPattern:
                patternTimedOut = true
            case .tooLarge where !excludedApp:
                largePicture = count
            case .copy(let copy, let declared) where !ignores(copy.bundleID) && (declared || !excludedApp):
                largePicture = nil
                receive(copy)
            default: break
            }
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
    ///
    /// `isListed` is for what the clipboard has already, a copy or a pin. Anything else, such as a paragraph of a book, is a new copy like
    /// one from any other app, and says that it is from Verso.
    func put(_ item: NSPasteboardItem, local: Bool = true, isListed: Bool, moveToTop: @escaping () -> Void) async -> Bool {
        await put([item], local: local, isListed: isListed, moveToTop: moveToTop)
    }

    func put(_ items: [NSPasteboardItem], local: Bool = true, isListed: Bool, moveToTop: @escaping () -> Void) async -> Bool {
        let sign = isListed ? (Data(), PasteReader.marker) : (Data(PasteReader.own.utf8), PasteReader.source)
        guard !items.isEmpty, items.allSatisfy({ $0.setData(sign.0, forType: sign.1) }), isHere() else { return false }
        let count = board.changeCount
        poll()
        // A promised value may never arrive. Don't make an explicit Copy wait for its provider.
        if !reader.busy { await pending?.value }
        guard !Task.isCancelled, isHere(), count == board.changeCount else { return false }
        prepare(local ? .currentHostOnly : [])
        let owner = board.changeCount
        guard board.writeObjects(items), board.changeCount == owner else { return false }
        // "Skip the next copy" means a new one.
        if skipUntil != nil, isListed { skipAfter = board.changeCount }
        pending = Task { [weak self, pending] in
            await pending?.value
            if self != nil { moveToTop() }
        }
        if !isListed { poll() }
        return true
    }
}

/// Keep all AppKit pasteboard objects local to the queue. A provider may never return.
/// A timeout releases the caller, but never starts a second worker behind a wedged one.
final class PasteReader: Sendable {
    enum Result: Sendable { case asked, empty, tooLarge, slowPattern, copy(Copied, declared: Bool) }
    @MainActor private(set) var busy = false
    @MainActor var whenFree: (@MainActor @Sendable () -> Void)? = nil
    @MainActor var patternBudget: Duration = .milliseconds(100)
    @MainActor var deadline: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(2)) }
    private let queue = DispatchQueue(label: "local.verso.paste")

    @MainActor func read(_ name: String, count: Int, permission: Bool, excluding: Set<String>,
                         app: ClipWatch.App, blocked: Bool, explicit: Bool = false, patterns: [String] = [], remote: Bool = false) async -> Result? {
        guard !busy else { return nil }
        busy = true
        let (results, reply) = AsyncStream<Result>.makeStream()
        let alarm = Task { [deadline] in await deadline(); reply.finish() }
        defer { alarm.cancel() }
        queue.async { [patternBudget] in
            let result = autoreleasepool {
                Self.snapshot(name, count: count, permission: permission, excluding: excluding,
                              app: app, blocked: blocked, explicit: explicit, patterns: patterns, remote: remote, budget: patternBudget)
            }
            Task { @MainActor in
                self.busy = false
                if let result { reply.yield(result) }
                reply.finish()
                let retry = self.whenFree
                self.whenFree = nil
                retry?()
            }
        }
        for await result in results { return result }
        return nil
    }

    private static func snapshot(_ name: String, count: Int, permission: Bool, excluding: Set<String>,
                                 app: ClipWatch.App, blocked: Bool, explicit: Bool, patterns: [String], remote: Bool, budget: Duration) -> Result? {
        let board = NSPasteboard(name: .init(name))
        func allowed(_ types: [TypeName]) -> Bool { safe(explicit ? types.filter { $0 != marker } : types, remote: remote) }
        guard board.changeCount == count else { return nil }
        guard let types = board.types, !types.isEmpty else { return .empty }
        guard allowed(types), !blocked || types.contains(source) else { return nil }
        guard let items = board.pasteboardItems, let first = items.first else { return .empty }
        guard items.count <= 1024, items.allSatisfy({ allowed($0.types) }), board.changeCount == count else { return nil }
        // A provider can add a concealed type while fulfilling a promise without changing owners.
        func stillAllowed() -> Bool {
            guard board.changeCount == count, let latest = board.types, allowed(latest),
                  let fresh = board.pasteboardItems, fresh.count == items.count,
                  fresh.allSatisfy({ allowed($0.types) }) else { return false }
            return board.changeCount == count
        }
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
            let name = id.isEmpty ? nil : id == own ? "Verso" : NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName
            origin = (name, id.isEmpty ? nil : id)
        } else { origin = app }
        if explicit, first.types.contains(.fileURL) {
            guard items.count == 1, let raw = first.data(forType: .fileURL), raw.count <= 8192,
                  let url = URL(dataRepresentation: raw, relativeTo: nil), url.isFileURL, url.host?.isEmpty != false,
                  let file = readPicture(url), stillAllowed() else { return nil }
            return .copy(file, declared: declared != nil)
        }
        guard !explicit || (items.count == 1 && pictures.contains(where: first.types.contains)),
              let bytes = contents(items, explicit: explicit), stillAllowed() else { return nil }
        var large = false, slow = false
        guard let copy = bytes.decode(origin, patterns: patterns, budget: budget, timedOut: { slow = true }, tooLarge: { large = true }) else {
            if slow { return .slowPattern }
            return large ? .tooLarge : nil
        }
        return .copy(copy, declared: declared != nil)
    }

    typealias TypeName = NSPasteboard.PasteboardType
    static let marker = TypeName("local.verso.notebook")
    static let source = TypeName("org.nspasteboard.source"), own = "local.verso"
    static let pictures: [TypeName] = [.png, .init(UTType.heic.identifier), .init(UTType.jpeg.identifier), .tiff]
    static let privateTypes: Set<String> = [
        "org.nspasteboard.concealedtype", "org.nspasteboard.transienttype", "org.nspasteboard.autogeneratedtype",
        "com.agilebits.onepassword", "com.agilebits.onepassword.password", "com.apple.is-remote-clipboard",
        "de.petermaurer.transientpasteboardtype", "com.typeit4me.clipping", "pasteboard generator type",
        "com.alfredapp.transienttype", "com.runningwithcrayons.alfred.transienttype", "com.apple.passwords"
    ]

    static func safe(_ types: [TypeName], remote: Bool = false) -> Bool {
        types.count <= 256 && !types.contains {
            let name = $0.rawValue.lowercased()
            if remote && name == "com.apple.is-remote-clipboard" { return false }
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
        ([.fileURL, .string] + pictures + [.URL, .rtf, .html]).first { item.types.contains($0) }
    }

    private static func pictureLabel(_ data: Data) -> Bool {
        guard let raw = String(data: data, encoding: .utf8) else { return false }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        if !text.contains(where: \.isWhitespace), Fetcher.webLink(text) != nil { return true }
        guard !text.contains(where: \.isNewline), !text.contains("\t") else { return false }
        let ext = (text as NSString).pathExtension
        return !ext.isEmpty && UTType(filenameExtension: ext)?.isDeclared == true
    }

    // Decode declared HTML locally. An attributed HTML importer can load linked resources.
    private static func markup(_ data: Data) -> String? {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return data.count.isMultiple(of: 2) ? String(data: data, encoding: .utf16) : nil
        }
        if data.starts(with: [0x3c, 0]) { return String(data: data, encoding: .utf16LittleEndian) }
        if data.starts(with: [0, 0x3c]) { return String(data: data, encoding: .utf16BigEndian) }
        let header = String(decoding: data.prefix(4096), as: UTF8.self)
        if let match = header.firstMatch(of: /(?i)<meta\b[^>]*?\bcharset\s*=\s*["']?([a-z0-9._-]{1,64})/) {
            let encoding = CFStringConvertIANACharSetNameToEncoding(String(match.1) as CFString)
            guard encoding != kCFStringEncodingInvalidId else { return nil }
            return String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
        }
        return String(data: data, encoding: .utf8)
    }

    enum Contents: Sendable {
        case text([Data], CopyFormats), rich([Data], html: Bool, extra: CopyFormats), files([Data]), picture(Data, limit: Int)

        func decode(_ app: ClipWatch.App, patterns: [String] = [], budget: Duration = .milliseconds(100),
                    timedOut: () -> Void = {}, excluded: () -> Void = {}, tooLarge: () -> Void) -> Copied? {
            var parts: [String] = [], formats = CopyFormats(), keepFormats = true, namesOnly = false, privateWords = false
            func hidden(_ text: String) -> Bool { Copied.isPrivate(text, patterns: patterns, budget: budget, timedOut: timedOut) }
            func allowed(_ text: String) -> Bool {
                guard hidden(text) else { return true }
                excluded()
                return false
            }
            // Hidden metadata can disqualify the formatting, never an otherwise safe plain copy.
            // Still examine every readable representation, even after discarding another one.
            func words(_ data: Data, html: Bool) -> String? {
                guard data.count <= Copied.textLimit else { return nil }
                if html {
                    guard let raw = PasteReader.markup(data), !raw.utf8.contains(0) else { return nil }
                    if hidden(raw) { keepFormats = false }
                    let joined = Extract.readableText(html: raw, separateTags: false)
                    if !allowed(joined) { privateWords = true }
                    return Extract.readableText(html: raw)
                }
                guard data.starts(with: #"{\rtf"#.utf8) else { return nil }
                if let raw = String(data: data, encoding: .isoLatin1) {
                    if hidden(raw) { keepFormats = false }
                } else { keepFormats = false }
                return NSAttributedString(rtf: data, documentAttributes: nil)?.string
            }
            switch self {
            case .picture(let data, let limit):
                guard data.count <= limit else { tooLarge(); return nil }
                return Copied(picture: data, app: app.name, bundleID: app.bundleID, tooLarge: tooLarge)
            case .text(let items, let extra):
                for data in items {
                    guard let text = String(data: data, encoding: .utf8), allowed(text) else { return nil }
                    parts.append(text)
                }
                formats = extra
            case .rich(let items, let html, let extra):
                for data in items {
                    guard let text = words(data, html: html), !privateWords, allowed(text) else { return nil }
                    parts.append(text)
                }
                formats = extra
            case .files(let urls):
                var files: [URL] = []
                for data in urls {
                    guard data.count <= CopyFormats.addressLimit, let url = URL(dataRepresentation: data, relativeTo: nil),
                          CopyFormats.local(url), allowed(url.path), allowed(url.lastPathComponent) else { return nil }
                    files.append(url)
                    parts.append(url.lastPathComponent)
                }
                namesOnly = files.count > CopyFormats.fileLimit
                if !namesOnly { formats = CopyFormats(files: files) }
            }
            for (data, html) in [(formats.rtf, false), (formats.html, true)] where !data.isEmpty {
                guard let text = words(data, html: html) else { keepFormats = false; continue }
                guard !privateWords, allowed(text) else { return nil }
            }
            let text = parts.joined(separator: "\n")
            guard parts.count == 1 || allowed(text) else { return nil }
            return Copied(text: text, fileNames: namesOnly, formats: keepFormats ? formats : .init(), app: app.name, bundleID: app.bundleID)
        }
    }

    private static func formats(_ item: NSPasteboardItem) -> CopyFormats {
        let rtf = item.types.contains(.rtf) ? item.data(forType: .rtf) ?? Data() : Data()
        guard rtf.count <= Copied.textLimit else { return .init() }
        let html = item.types.contains(.html) ? item.data(forType: .html) ?? Data() : Data()
        return CopyFormats(rtf: rtf, html: html)
    }

    private static func pictureData(_ item: NSPasteboardItem, _ type: TypeName) -> Contents? {
        guard let data = item.data(forType: type) else { return nil }
        return .picture(data, limit: type == .tiff ? Copied.tiffLimit : Copied.pictureLimit)
    }

    static func contents(_ items: [NSPasteboardItem], explicit: Bool) -> Contents? {
        guard let first = items.first, let type = explicit ? pictures.first(where: first.types.contains) : preferred(first) else { return nil }
        // Spreadsheets advertise both the cells and a picture of them. A picture's own label is different.
        if type == .string, items.count == 1, let picture = pictures.first(where: first.types.contains) {
            guard let text = first.data(forType: type), text.count <= Copied.textLimit else { return nil }
            guard pictureLabel(text) else { return .text([text], formats(first)) }
            return pictureData(first, picture)
        }
        if pictures.contains(type) { return pictureData(first, type) }
        // AppKit has no length query. Check each representation as it arrives, before parsing or combining it.
        var parts: [Data] = [], left = Copied.textLimit - (items.count - 1)
        for item in items {
            guard item.types.contains(type), let data = item.data(forType: type), data.count <= left else { return nil }
            parts.append(data)
            left -= data.count
        }
        if type == .fileURL { return .files(parts) }
        let extra = items.count == 1 ? formats(first) : CopyFormats()
        if type == .rtf || type == .html { return .rich(parts, html: type == .html, extra: extra) }
        return .text(parts, extra)
    }
}
