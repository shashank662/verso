import AppKit
import Observation
import UniformTypeIdentifiers
import VersoCore

@MainActor @Observable
final class NotebookDesk {
    struct Options: Codable, Equatable {
        static let days = [1, 7, 30, 0], counts = [50, 200, 500, 1000]
        var enabled = false, readsPictures = true
        var days = 7, count = 200
        var pausedUntil: Date?
        // Absent from older settings. Preserve the person's exclusions and retention choices.
        var position: ClipPosition?
        var lastOrigin: CGPoint?
        var copyOnly, remote, quietPaste: Bool?
        var patterns: [String]?
        var pasteRightAway: Bool { copyOnly != true }
        var actsOutPastes: Bool { quietPaste != true }
        /// Copies from the iPhone are copies too, unless somebody has switched them off.
        var keepsPhoneCopies: Bool { remote != false }
        /// Nothing is left out until somebody chooses an app. Older settings keep what they have.
        var excluded: [String: String] = [:]

        var limits: Clips.Limits { .init(days: days == 0 ? nil : days, count: count) }
        var ids: Set<String> { Set(excluded.keys) }
    }

    let maccy = MaccyImport()
    var library: URL {
        board.name == .general && !Home.isTrial ? URL.libraryDirectory : store.home.root.appending(path: "Library", directoryHint: .isDirectory)
    }
    let store: Store
    let board: NSPasteboard
    let thumbnails = NSCache<NSString, CGImage>()
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored var permission: (() -> NSPasteboard.AccessBehavior)?
    @ObservationIgnored var origin: () -> ClipWatch.App = {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.localizedName, app?.bundleIdentifier)
    }
    @ObservationIgnored var present: () -> Bool = { true }
    @ObservationIgnored lazy var watch = ClipWatch(board: board, isHere: { [weak self] in self?.present() == true },
        frontmost: { [weak self] in self?.origin() ?? (nil, nil) },
        access: { [weak self] in self?.permission?() ?? self?.board.accessBehavior ?? .alwaysDeny }) { [weak self] in self?.receive($0) }

    private(set) var options: Options
    private(set) var clips: Clips?
    private(set) var failed = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    private(set) var running = false
    @ObservationIgnored private var pruned = Date.distantPast
    @ObservationIgnored private(set) var reading: Task<Void, Never>?
    @ObservationIgnored private var morePictures = false
    @ObservationIgnored var words = PictureWords.shared
    @ObservationIgnored var saving: Task<Void, Never>?
    @ObservationIgnored private var queued = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var pruning: Task<Void, Never>?

    @ObservationIgnored var undoing: Task<Void, Never>?
    var inBooks = false
    var query = ""
    var destination: NotebookHit.ID?
    var preview: NotebookHit.ID?
    var bookID: Int?
    var chapterID: Int?
    var pageID: Int?
    var editing: NotebookItem?
    var newTitle: NotebookItem?
    var reveal: NotebookItem?
    var drag: (token: String, item: NotebookItem)?
    var clearing = false
    var search = NotebookSearch()

    init(_ store: Store, board: NSPasteboard) {
        self.store = store
        self.board = board
        thumbnails.countLimit = 80
        thumbnails.totalCostLimit = 8 * 1024 * 1024
        let data = store.setting("notebook.options").map { Data($0.utf8) }
        options = data.flatMap { try? JSONDecoder().decode(Options.self, from: $0) } ?? Options()
        if !Options.days.contains(options.days) { options.days = 7 }
        if !Options.counts.contains(options.count) { options.count = 200 }
    }

    func start() {
        guard model?.prefs.isOn(.notebook) != false, opening == nil, !running || clips == nil else { return }
        running = true
        if clips != nil { configure(); readPictures(); return }
        failed = false
        watch.onPoll = { [weak self] now in self?.prune(now: now) }
        opening = Task { [weak self, store, options] in
            do {
                let clips = try await Clips(home: store.home, limits: options.limits)
                guard let self, !Task.isCancelled, running else { return }
                self.clips = clips
                pruned = .now
                if clips.recovered { store.problem = "The clipboard was damaged. New copies will start here." }
                if clips.limits != self.options.limits { prune(force: true) }
                configure()
                readPictures()
            } catch {
                guard !Task.isCancelled else { return }
                self?.failed = true
            }
            self?.opening = nil
        }
    }

    func ready() async { await opening?.value }

    func stop() {
        maccy.stop()
        running = false
        watch.set(enabled: false)
        opening?.cancel()
        opening = nil
        cancelReading()
        generation &+= 1
        saving?.cancel()
        pruning?.cancel()
        search.reset()
    }

    func change(_ update: (inout Options) -> Void) {
        var next = options
        update(&next)
        guard next != options, Options.days.contains(next.days), Options.counts.contains(next.count) else { return }
        guard let data = try? JSONEncoder().encode(next) else { return }
        let key = "notebook.options", value = String(decoding: data, as: UTF8.self)
        if store.setTogether([(key, value)]) { model?.unsaved[key] = nil }
        else {
            // A full disk must never prevent somebody from stopping capture. Retry on the next flush.
            guard (!next.enabled && options.enabled) || (!next.readsPictures && options.readsPictures)
                    || (next.pausedUntil ?? .distantPast) > (options.pausedUntil ?? .distantPast)
                    || next.ids.isStrictSuperset(of: options.ids)
                    || next.patterns != options.patterns || options.keepsPhoneCopies && !next.keepsPhoneCopies else { return }
            model?.unsaved[key] = .init(text: value) { [store] in store.setTogether([(key, value)]) }
        }
        let limitsChanged = next.limits != options.limits
        let changedPatterns = next.patterns != options.patterns
        let resumeReading = next.readsPictures && (!options.readsPictures || changedPatterns)
        if changedPatterns || next.ids != options.ids || next.keepsPhoneCopies != options.keepsPhoneCopies { maccy.stop() }
        if changedPatterns { cancelReading() }
        let startCapture = next.enabled && !options.enabled
        options = next
        if startCapture { start() }
        if resumeReading { readPictures() }
        if !next.readsPictures { cancelReading() }
        configure()
        if limitsChanged { prune(force: true) }
    }

    private func configure() {
        guard running, clips != nil else { return }
        watch.set(enabled: options.enabled, pausedUntil: options.pausedUntil, excluding: options.ids,
                  patterns: options.patterns ?? [], remote: options.keepsPhoneCopies)
    }

    func pause(now: Date = .now) { change { $0.pausedUntil = now + 3600 } }
    func resume() { change { $0.pausedUntil = nil } }

    func exclude(_ id: String, name: String) {
        guard !id.isEmpty, id.utf8.count <= 4096, name.utf8.count <= 4096 else { return }
        change { $0.excluded[id.lowercased()] = name.isEmpty ? id : name }
    }

    func prune(now: Date = .now, force: Bool = false) {
        guard running, let clips, force || now.timeIntervalSince(pruned) >= 3600 || now < pruned else { return }
        pruned = now
        pruning = Task { [weak self, pruning] in
            await pruning?.value
            guard let self, running, !Task.isCancelled else { return }
            do { try await clips.prune(options.limits, now: now) }
            catch { report(error) }
        }
    }

    func receive(_ copy: Copied) {
        guard running, watch.state == .watching, let clips else { return }
        guard queued < 4 else { store.problem = "Some copies are still saving. Copy that last one again."; return }
        queued += 1
        saving = Task { [weak self, saving, generation] in
            await saving?.value
            guard let self else { return }
            defer { queued -= 1 }
            guard self.generation == generation, running else { return }
            do {
                let clip = try await clips.add(kind: Clip.Kind(rawValue: copy.kind.rawValue) ?? .text, text: copy.text,
                    language: copy.language ?? "", app: copy.app ?? "", bundleID: copy.bundleID ?? "",
                    picture: copy.picture, width: copy.width ?? 0, height: copy.height ?? 0, needsWords: options.readsPictures,
                    formats: copy.formats)
                if clip.needsWords, generation == self.generation { readPictures() }
            } catch { report(error) }
        }
    }

    /// What was copied a moment ago belongs in the list as well. Some apps never hand a copy over, so this doesn’t wait for long.
    /// False when it isn’t there yet.
    func catchUp() async -> Bool {
        var isDone = false
        Task { await watch.pending?.value; await saving?.value; isDone = true }
        for _ in 0..<50 where !isDone && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        return isDone || Task.isCancelled
    }

    private func cancelReading() {
        reading?.cancel()
        reading = nil
    }

    /// An empty result is final. Interrupted recognition stays on disk for the next wake or launch.
    func readPictures() {
        guard running, options.readsPictures else { return }
        morePictures = true
        guard reading == nil else { return }
        reading = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { reading = nil } }
            do {
                while morePictures, !Task.isCancelled {
                    morePictures = false
                    guard await words.available else { return }
                    if let clips {
                        for id in try await clips.unreadPictures() {
                            guard !Task.isCancelled, await words.available else { return }
                            guard let data = try? await clips.picture(id), let text = await words.read(data, patterns: options.patterns ?? []),
                                  !Task.isCancelled else { continue }
                            try await clips.setWords(text, for: id)
                        }
                    }
                    var cursor = 0
                    while !Task.isCancelled {
                        let ids = try store.unreadPictures(after: cursor)
                        guard let last = ids.last else { break }
                        for id in ids {
                            guard !Task.isCancelled, await words.available else { return }
                            guard let data = try? await store.picture(ofBlock: id), let text = await words.read(data, patterns: options.patterns ?? []),
                                  !Task.isCancelled else { continue }
                            try store.setPictureWords(text, for: id)
                        }
                        cursor = last
                    }
                }
            } catch { if !Task.isCancelled { report(error) } }
        }
    }

    func clear() async {
        maccy.stop()
        guard let clips else { return }
        generation &+= 1
        watch.refresh()
        cancelReading()
        preview = nil
        thumbnails.removeAllObjects()
        do { try await clips.clear(); readPictures(); model?.say("Cleared unpinned copies") }
        catch { report(error) }
    }

    func report(_ error: Error) {
        store.problem = (error as? CheckProblem)?.message ?? "The notebook couldn’t finish that. Check the space on your Mac and try again."
    }

    @discardableResult func perform(_ operation: () throws -> Void) -> Bool {
        do { try operation(); return true }
        catch { report(error); return false }
    }

    func run(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { do { try await operation() } catch { report(error) } }
    }

    @ObservationIgnored private(set) var putting: Task<Void, Never>?

    func put(_ text: String) {
        guard present() else { return }
        let count = board.changeCount
        putting = Task { [weak self] in
            guard let self, board.changeCount == count else { return }
            await put(text, clip: nil, local: false)
        }
    }

    private func put(_ text: String, clip: Int?, local: Bool = true) async {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { model?.say("Couldn’t copy that text"); return }
        await put(item, clip: clip, local: local)
    }

    private func put(_ item: NSPasteboardItem, clip: Int?, local: Bool = true) async {
        guard present() else { return }
        let copied = await watch.put(item, local: local, isListed: clip != nil) { [weak self] in
            guard let self, let clip, let clips else { return }
            run { try await clips.recopy(clip) }
        }
        model?.say(copied ? "Copied" : "Couldn’t copy that. Try again.")
    }

    func picture(_ id: NotebookHit.ID) async throws -> Data {
        switch id {
        case .clip(let key):
            if let clips { return try await clips.picture(key) }
        case .item(.block(let key)): return try await store.picture(ofBlock: key)
        default: break
        }
        throw CheckProblem("That picture is no longer here.")
    }

    func openLink(_ id: NotebookHit.ID) async throws {
        let text: String?
        switch id {
        case .clip(let key): text = try await clips?.clip(key)?.text
        case .item(.block(let key)): text = try store.block(key)?.body
        default: text = nil
        }
        guard let text, let url = Fetcher.webLink(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw CheckProblem("Choose a web link that starts with http or https.")
        }
        if present() { model?.browse(url) }
    }

    func copy(_ id: NotebookHit.ID) async throws {
        guard present() else { return }
        switch id {
        case .item(.block), .clip: break
        case .item(let item): try open(item); return
        }
        let result = try await write(id)
        model?.say(result.message)
    }

    struct Written {
        let count, missing: Int
        var message: String { missing == 0 ? "Copied" : "Copied available files. \(missing) missing." }
    }

    /// One path for the figure, the notebook and the clipboard window.
    func write(_ id: NotebookHit.ID, plain: Bool = false) async throws -> Written {
        let before = board.changeCount
        let missing = CheckProblem("That item is no longer here.")
        let failed = CheckProblem("Couldn’t copy that. Try again.")
        var source: Int?, absent = 0, isListed = false
        var text: String, formats: CopyFormats, count: Int, image: Bool, words = false
        switch id {
        case .clip(let key):
            guard let clip = try await clips?.clip(key) else { throw missing }
            (source, isListed) = (key, true)
            (text, formats, count, image, words) = (clip.text, clip.formats, clip.fileCount, clip.kind == .image, clip.kind == .text)
        case .item(.block(let key)):
            guard let block = try store.block(key) else { throw missing }
            isListed = block.pinned || block.pageID == nil
            (text, formats, count, image, words) = (block.body, block.formats, block.fileCount, block.kind == .image, block.kind == .text)
        case .item(let item):
            let title: String? = switch item {
            case .page(let key): try store.page(key)?.title
            case .chapter(let key): try store.chapter(key)?.title
            case .book(let key): try store.book(key)?.title
            case .block: nil
            }
            guard let title else { throw missing }
            (text, formats, count, image) = (title, .init(), 0, false)
        }
        var items: [NSPasteboardItem] = []
        if image {
            let data = try await picture(id)
            let item = NSPasteboardItem()
            guard let type = await Self.pictureType(data), item.setData(data, forType: .init(type)) else { throw failed }
            items.append(item)
        } else if count > 0 {
            guard count == formats.files.count, count <= CopyFormats.fileLimit,
                  formats.files.allSatisfy(CopyFormats.local) else { throw CheckProblem("The file list is incomplete.") }
            let available = await Self.available(formats.files)
            absent = count - available.count
            guard !available.isEmpty else { throw CheckProblem("These files are missing. Find them in Finder and copy again.") }
            for url in available {
                let item = NSPasteboardItem()
                guard item.setString(url.absoluteString, forType: .fileURL) else { throw failed }
                items.append(item)
            }
        } else {
            let item = NSPasteboardItem()
            // Apps such as chat windows put Markdown in the plain text. Without formatting means the words and the line breaks.
            if plain, words { text = Markdown.unformatted(text) }
            if !plain {
                for (type, data) in [(NSPasteboard.PasteboardType.rtf, formats.rtf), (.html, formats.html)] where !data.isEmpty {
                    guard item.setData(data, forType: type) else { throw failed }
                }
            }
            guard item.setString(text, forType: .string) else { throw failed }
            items.append(item)
        }
        try Task.checkCancellation()
        guard present(), board.changeCount == before else { throw CheckProblem("The clipboard changed. Try copying again.") }
        let copied = await watch.put(items, isListed: isListed) { [weak self] in
            guard let self, let source, let clips else { return }
            run { try await clips.recopy(source) }
        }
        guard copied else { throw failed }
        return Written(count: board.changeCount, missing: absent)
    }

    @concurrent private static func available(_ urls: [URL]) async -> [URL] {
        urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    @concurrent private static func pictureType(_ data: Data) async -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceGetType(source) as String?
    }
}
