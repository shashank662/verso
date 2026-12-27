import CoreServices
import Foundation

/// Hears about file changes from the kernel. Costs nothing while nothing changes.
public final class FileWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "verso.files", qos: .utility)
    private static let owner = DispatchSpecificKey<ObjectIdentifier>()
    private let onChange: @Sendable ([String]) -> Void
    /// Verso's own folder. An alert about a change in there would be saved in there, which is the next change.
    private let ignored: String?

    // These are only touched on `queue`, or while no stream is running.
    /// What to watch, and since when. What happened before that is not news.
    private var targets: [String: (start: TimeInterval, after: FSEventStreamEventId)] = [:]
    private var lastDelivery: TimeInterval = 0
    /// The last event that really arrived here. The system’s own count is one step ahead: it goes up before an event is handed
    /// over, and stopping the stream in that moment throws the event away.
    private var heard: FSEventStreamEventId = 0
    /// The highest one of the current stream. What happened before it began comes in no order, so this counts only once all of that is here.
    private var highest: FSEventStreamEventId = 0, isCaughtUp = false
    /// Lets a test throw a delivery away, as the system does in that moment.
    var isCutOff: @Sendable ([String]) -> Bool = { _ in false }
    /// How a file looked when it was last reported, or nil when it was gone.
    private var reported: [String: Look?] = [:]
    private struct Look: Equatable { var file: UInt64, size: Int64, seconds: Int, nanoseconds: Int }

    /// `onChange` receives the paths that changed. A path ending in "/" means "look at everything in here again".
    public init(ignoring folder: String? = nil, onChange: @escaping @Sendable ([String]) -> Void) {
        ignored = folder.map { FileCheck.inside(Self.realPath($0)) }
        self.onChange = onChange
        queue.setSpecific(key: Self.owner, value: ObjectIdentifier(self))
    }

    deinit { stop() }

    private var isOnQueue: Bool { DispatchQueue.getSpecific(key: Self.owner) == ObjectIdentifier(self) }

    /// Replaces whatever was being watched. Files are watched through their folder, because most editors save
    /// by writing a new file and swapping it in, which a watch on the file itself would lose.
    /// `watch` and `stop` take turns: whoever uses this calls them one after the other, never at the same time.
    public func watch(_ paths: [String]) {
        // The new list takes over exactly where the old one got to, so a change that is still on its way is not lost.
        // Only once the old one has stopped is that certain.
        let isFirst = stream == nil
        stop()
        if isFirst { heard = FSEventsGetCurrentEventId() }
        let now = Date.now.timeIntervalSince1970
        (highest, isCaughtUp) = (heard, false)
        let new = (start: now, after: FSEventsGetCurrentEventId())
        targets = Dictionary(paths.map { ($0, targets[$0] ?? new) }) { first, _ in first }
        lastDelivery = now
        let folders = Set(paths.map { path -> String in
            var isFolder: ObjCBool = false
            let real = Self.realPath(path)
            return FileManager.default.fileExists(atPath: real, isDirectory: &isFolder) && isFolder.boolValue ? real : (real as NSString).deletingLastPathComponent
        })
        guard !folders.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            let watcher = Unmanaged<FileWatcher>.fromOpaque(info!).takeUnretainedValue()
            let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as! [String]
            if watcher.isCutOff(list) { return }
            let numbers = UnsafeBufferPointer(start: ids, count: count), marks = UnsafeBufferPointer(start: flags, count: count)
            watcher.highest = numbers.reduce(watcher.highest, max)
            if marks.contains(where: { $0 & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 }) { watcher.isCaughtUp = true }
            if watcher.isCaughtUp { watcher.heard = watcher.highest }
            let changed = watcher.realChanges(list.indices.map { (list[$0], marks[$0], numbers[$0]) })
            if !changed.isEmpty { watcher.onChange(changed) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        // Changes within a second and a half of each other arrive together.
        guard let stream = FSEventStreamCreate(nil, callback, &context, Array(folders) as CFArray, heard, 1.5, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func realChanges(_ events: [(path: String, flags: UInt32, id: FSEventStreamEventId)]) -> [String] {
        // A folder is watched with everything below it. For a file in the home folder that is nearly every change on this
        // Mac, so what nobody asked about is dropped here, before it costs anything more.
        let wanted = targets.map { path, from in let real = Self.realPath(path); return (real: real, inside: FileCheck.inside(real), start: from.start, after: from.after) }
        let now = Date.now.timeIntervalSince1970
        defer { lastDelivery = now }
        return events.compactMap { path, flags, id in
            if let ignored, FileCheck.inside(path).hasPrefix(ignored) { return nil }
            if flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 { return FileCheck.inside(path) }
            let watchers = wanted.filter { id > $0.after && (path == $0.real || path.hasPrefix($0.inside)) }
            guard let start = watchers.map(\.start).min() else { return nil }
            return isRealChange(path, flags, since: Self.oldest(start: start, lastDelivery: lastDelivery, now: now), isTarget: watchers.contains { $0.real == path }) ? path : nil
        }
    }

    /// How old a change can be and still be news.
    static func oldest(start: TimeInterval, lastDelivery: TimeInterval, now: TimeInterval) -> TimeInterval {
        // The last delivery is usually moments ago, but the Mac may have slept since the change happened.
        let recent = min(now - 30, lastDelivery)
        // A start in the future means that the clock has been set back since, so it says nothing.
        return start > now ? recent : max(start, recent)
    }

    /// Opening a file or tagging it in Finder also raises events. Only new, removed, moved or rewritten files count.
    private func isRealChange(_ path: String, _ flags: UInt32, since: TimeInterval, isTarget: Bool) -> Bool {
        func has(_ flag: Int) -> Bool { flags & UInt32(flag) != 0 }
        if reported.count > 5000 { reported = [:] }
        let before = reported[path]
        var info = stat()
        guard lstat(path, &info) == 0 else {
            reported[path] = .some(nil)
            if let before { return before != nil }
            // Made and gone again in one go: a temporary file, unless it is the very one that is being watched.
            return isTarget || !has(kFSEventStreamEventFlagItemCreated)
        }
        let look = Look(file: info.st_ino, size: info.st_size, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
        // The same file with the same contents as last time, so only something about it changed.
        if before == look { return false }
        var isReal = has(kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed)
        if !isReal, has(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemModified) {
            // Flags pile up: a tag added to a file made a minute ago still says "created". The clock tells them apart.
            // A copied or unpacked file keeps its own old dates, but the date it was added to its folder is always true.
            let added = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate?.timeIntervalSince1970 ?? 0
            isReal = max(info.st_mtimespec.latest, info.st_birthtimespec.latest, added) >= since
        }
        if isReal { reported[path] = look }
        return isReal
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        // Lets a callback that is already running finish before this object can go away. When that callback is what let go
        // of it last, this is the same queue, and waiting for itself would never end.
        if !isOnQueue { queue.sync {} }
    }

    /// The system reports real paths ("/private/tmp"), whatever was typed ("/tmp"). Works for files that don't exist yet,
    /// and for ones whose folder is gone as well.
    public static func realPath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        var known = expanded, missing: [String] = []
        while !known.isEmpty {
            if let resolved = realpath(known, nil) {
                defer { free(resolved) }
                return missing.reversed().reduce(String(cString: resolved)) { ($0 as NSString).appendingPathComponent($1) }
            }
            let parent = (known as NSString).deletingLastPathComponent
            guard parent != known else { break }
            missing.append((known as NSString).lastPathComponent)
            known = parent
        }
        return expanded
    }
}

private extension timespec {
    /// Some disks keep whole seconds only, or every second one. Then the change may have been up to two seconds later.
    var latest: TimeInterval { TimeInterval(tv_sec) + (tv_nsec == 0 ? 2 : TimeInterval(tv_nsec) / 1e9) }
}

/// Works out what a file change means.
public enum FileCheck {
    /// Half-finished downloads and editor droppings are not news.
    static func isNoise(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name == ".DS_Store" || name.hasPrefix("~$") || name.hasPrefix(".#") || name.hasSuffix("~")
            || ["crdownload", "download", "part", "partial", "tmp", "swp", "swx"].contains((name as NSString).pathExtension.lowercased())
            || name.hasPrefix(".com.google.Chrome") || name.contains(".sb-")
    }

    /// "/a/b" → "/a/b/", which is how everything in it begins.
    static func inside(_ folder: String) -> String { folder.hasSuffix("/") ? folder : folder + "/" }

    /// Which of the changed paths concern a watch on `target`.
    public static func relevant(_ changed: [String], to target: String) -> [String] {
        let real = FileWatcher.realPath(target), inside = inside(real)
        var seen = Set<String>()
        return changed.filter { path in
            if path.hasSuffix("/") { return real.hasPrefix(path) || path.hasPrefix(inside) }
            // Safari downloads into a folder called "movie.mp4.download", so every step of the way counts. A file that was
            // asked for by name is never noise.
            let isWanted = path == real || (path.hasPrefix(inside) && !path.dropFirst(inside.count).split(separator: "/").contains { isNoise(String($0)) })
            return isWanted && seen.insert(path).inserted
        }
    }

    /// The alert for a change, and how far into the file has now been read.
    public static func alert(for name: String, path: String, matching: String, changed: [String], offset: Int?) -> (AlertDraft?, Int?) {
        let real = FileWatcher.realPath(path)
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: real, isDirectory: &isFolder)
        let link = URL(fileURLWithPath: real).absoluteString

        guard exists else {
            // Nothing to say if it was never there.
            guard offset != nil else { return (nil, nil) }
            return (AlertDraft(title: "\(name) is gone", body: "\((path as NSString).abbreviatingWithTildeInPath) was deleted or moved.", level: .warning), nil)
        }
        if isFolder.boolValue {
            let files = changed.filter { !$0.hasSuffix("/") && $0 != real }
            guard !files.isEmpty else { return (nil, 0) }
            let names = files.map { file -> (String, Bool) in ((file as NSString).lastPathComponent, FileManager.default.fileExists(atPath: file)) }
            let first = names[0]
            let title = files.count == 1 ? "\(first.0) \(first.1 ? "changed" : "was removed")" : "\(files.count) files changed"
            let details = names.prefix(10).map { Detail($0.1 ? "Changed" : "Removed", $0.0) }
            return (AlertDraft(title: title, body: "In \(name)" + (files.count > 1 ? ": " + names.prefix(3).map(\.0).joined(separator: ", ") : ""),
                               details: details, link: files.count == 1 && first.1 ? URL(fileURLWithPath: files[0]).absoluteString : link), 0)
        }

        let size = ((try? FileManager.default.attributesOfItem(atPath: real))?[.size] as? Int) ?? 0
        // A smaller file was rewritten or rotated, so everything in it is new.
        let start = offset.map { $0 > size ? 0 : $0 } ?? size
        if !matching.isEmpty {
            let (lines, count, end) = lines(with: matching, in: real, from: start, to: size)
            guard let last = lines.last else { return (nil, end) }
            let title = count == 1 ? "“\(matching)” in \(name)" : "“\(matching)” ×\(count) in \(name)"
            return (AlertDraft(title: title, body: WatchJudge.clip(last.trimmingCharacters(in: .whitespaces), to: 300),
                               details: lines.map { Detail("Line", WatchJudge.clip($0, to: 300)) }, link: link, level: .warning), end)
        }
        let added = read(real, from: start, to: size)
        var details = [Detail("Size", Int64(size).formatted(.byteCount(style: .file)))]
        if let offset, size != offset { details.append(Detail("Was", Int64(offset).formatted(.byteCount(style: .file)))) }
        let tail = added.split(whereSeparator: \.isNewline).last.map { WatchJudge.clip($0.trimmingCharacters(in: .whitespaces), to: 200) }
        if let tail, !tail.isEmpty { details.append(Detail("Last line", tail)) }
        return (AlertDraft(title: "\(name) changed", body: tail.flatMap { $0.isEmpty ? nil : $0 } ?? (path as NSString).abbreviatingWithTildeInPath, details: details, link: link), size)
    }

    /// Compares a file or folder with what is remembered about it. Returns what to say, if anything, and what to remember.
    static func look(at path: String, name: String, matching: String, changed: [String], known: WatchState) -> (draft: AlertDraft?, state: WatchState) {
        let real = FileWatcher.realPath(path), stamp = stamp(path)
        if let stamp {
            // Only a tag, or a change that was already noticed. In a folder it is about the files in it.
            let isAboutContents = isFolder(real) && changed.contains { $0 != real }
            if stamp.modified == known.fileModified, stamp.size == known.fileOffset, !isAboutContents { return (nil, known) }
        } else if known.fileModified == nil { return (nil, remember(path, matching, known)) }    // still not there
        // Not readable at the moment, so nothing in it counts as read.
        if !matching.isEmpty, stamp != nil, !isFolder(real), !isReadable(real) { return (nil, known) }
        var offset = known.fileOffset
        // What came before that point is different now, so the file was written anew instead of added to, and all of it is new.
        if !matching.isEmpty, let end = offset, let mark = known.digest, !mark.isEmpty, mark != self.mark(real, at: end) { offset = 0 }
        let (draft, end) = alert(for: name, path: path, matching: matching, changed: changed, offset: offset)
        var state = known
        // A file that is gone counts as read up to 0, so that everything is new if it comes back.
        (state.fileOffset, state.fileModified) = (end ?? 0, end == nil ? nil : (stamp ?? self.stamp(path))?.modified)
        state.digest = matching.isEmpty ? nil : mark(real, at: end ?? 0)
        return (draft, state)
    }

    /// Notes how it looks right now, so that only later changes count. When it is not there yet, all of it will be new.
    static func remember(_ path: String, _ matching: String, _ known: WatchState) -> WatchState {
        let stamp = stamp(path)
        var state = known
        (state.fileOffset, state.fileModified) = (stamp?.size ?? 0, stamp?.modified)
        state.digest = matching.isEmpty ? nil : mark(FileWatcher.realPath(path), at: stamp?.size ?? 0)
        return state
    }

    /// Recognises the bytes just before a position, to tell adding to a file from writing it anew. Empty when it cannot say.
    private static func mark(_ path: String, at position: Int) -> String {
        guard position > 0, let file = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? file.close() }
        let length = min(position, 256)
        try? file.seek(toOffset: UInt64(position - length))
        return WatchJudge.fingerprint(((try? file.read(upToCount: length)) ?? Data()).base64EncodedString())
    }

    /// Size and date right now, or nil when there is no such file.
    public static func stamp(_ path: String) -> (size: Int, modified: Date)? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: FileWatcher.realPath(path)),
              let size = info[.size] as? Int, let modified = info[.modificationDate] as? Date else { return nil }
        return (info[.type] as? FileAttributeType == .typeDirectory ? 0 : size, modified)
    }

    private static func isReadable(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NONBLOCK)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    /// True while there is a change that has not been taken in, because the file could not be read.
    static func isBehind(_ path: String, _ known: WatchState) -> Bool { stamp(path).map { $0.modified != known.fileModified } ?? false }

    private static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Every line with `text` in it, however much was added: how many there are, the last few of them, and how far to
    /// count as read. A line without its line break may still be growing, so it is read again unless it matched already.
    private static func lines(with text: String, in path: String, from start: Int, to end: Int) -> (last: [String], count: Int, read: Int) {
        guard end > start else { return ([], 0, end) }
        guard let file = FileHandle(forReadingAtPath: path) else { return ([], 0, start) }
        defer { try? file.close() }
        var last: [String] = [], count = 0, rest = Data(), position = max(start, end - 64 << 20)    // the last 64 MB have to do
        func search(_ data: Data) -> Bool {
            let found = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).filter { $0.localizedCaseInsensitiveContains(text) }
            count += found.count
            last = (last + found.suffix(6).map(String.init)).suffix(6)
            return !found.isEmpty
        }
        do { try file.seek(toOffset: UInt64(position)) } catch { return ([], 0, start) }
        var isBroken = false
        while position < end {
            let next: Data?
            do { next = try file.read(upToCount: min(256 * 1024, end - position)) } catch { isBroken = true; break }
            guard let piece = next, !piece.isEmpty else { break }
            if position == start, piece.prefix(1024).contains(0) { return ([], 0, end) }    // skip binary files
            position += piece.count
            rest.append(piece)
            // A megabyte without a line break is no log. Take it as it is instead of piling it up.
            guard let lineEnd = rest.lastIndex(of: 10) ?? (rest.count > 1 << 20 ? rest.indices.last : nil) else { continue }
            _ = search(rest[...lineEnd])
            rest = Data(rest[rest.index(after: lineEnd)...])
        }
        // Cut off by an error: only what was really looked at counts as read.
        if isBroken { return (last, count, position - rest.count) }
        let isAllRead = rest.isEmpty || search(rest) || rest.count > 64 * 1024
        return (last, count, isAllRead ? end : end - rest.count)
    }

    private static func read(_ path: String, from start: Int, to end: Int) -> String {
        guard end > start, let file = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? file.close() }
        let from = max(start, end - 64 * 1024)
        try? file.seek(toOffset: UInt64(from))
        guard let data = try? file.read(upToCount: end - from), !data.prefix(1024).contains(0) else { return "" }    // skip binary files
        return String(decoding: data, as: UTF8.self)
    }
}
