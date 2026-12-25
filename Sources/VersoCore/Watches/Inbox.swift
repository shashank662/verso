import Darwin
import Foundation

/// Something a script handed over with the `verso` command.
public struct InboxEvent: Sendable, Hashable {
    public enum Kind: String, Sendable {
        case notify, idea, task, remind
        /// Take over a sign-in from a tool on this Mac. The title says which.
        case connect
    }
    public var id: String
    public var type: Kind
    public var title: String
    public var body = ""
    public var hook: String?
    public var link: String?
    public var level: Alert.Level = .info
    public var details: [Detail] = []
    public var at: Date?

    public init(id: String = UUID().uuidString, type: Kind, title: String) { (self.id, self.type, self.title) = (id, type, title) }
}

/// The folder scripts write to. Files arrive under a temporary name and are then renamed, so a half-written one
/// is never read. The folder is private to this user, and nothing in a file is ever executed.
public enum Inbox {
    public static let maxBytes = 64 * 1024
    public static let tooLong = "That’s too long. The limit is \(maxBytes / 1024) KB."

    public static func drop(_ event: InboxEvent, into folder: URL, now: Date = .now) throws {
        var json: [String: Any] = ["id": event.id, "type": event.type.rawValue, "title": event.title, "at": now.timeIntervalSince1970]
        if !event.body.isEmpty { json["body"] = event.body }
        if let hook = event.hook { json["hook"] = hook }
        if let link = event.link { json["link"] = link }
        if event.level != .info { json["level"] = event.level.rawValue }
        if !event.details.isEmpty { json["details"] = event.details.map { [$0.label, $0.value] } }
        let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
        guard data.count <= maxBytes else { throw CheckProblem(tooLong) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Named by time first, so events are handled in the order they were sent. The rest only has to make the name unique.
        let name = String(format: "%016.0f-", now.timeIntervalSince1970 * 1e6) + UUID().uuidString
        let partial = folder.appending(path: ".\(name).partial"), final = folder.appending(path: "\(name).json")
        let fd = open(partial.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CheckProblem("Could not write to \(folder.path)") }
        // Keeps `clearPartials` away. Some network disks have no locks, and there it is written all the same.
        _ = flock(fd, LOCK_EX | LOCK_NB)
        defer { unlink(partial.path); close(fd) }
        try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
        guard rename(partial.path, final.path) == 0 else {
            throw CheckProblem("Could not write to \(folder.path)")
        }
    }

    public static func parse(_ data: Data) -> InboxEvent? { parse(data, id: UUID().uuidString) }

    /// `id` is used when the event does not bring its own.
    private static func parse(_ data: Data, id: String) -> InboxEvent? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              let type = InboxEvent.Kind(rawValue: json["type"] as? String ?? "notify") else { return nil }
        let own = json["id"] as? String ?? ""
        var event = InboxEvent(id: own.isEmpty ? id : own, type: type, title: type == .notify ? WatchJudge.clip(title, to: 200) : title)
        event.body = WatchJudge.clip(json["body"] as? String ?? "", to: 2000)
        event.hook = (json["hook"] as? String).map { WatchJudge.clip($0.trimmingCharacters(in: .whitespaces), to: 60) }.flatMap { $0.isEmpty ? nil : $0 }
        event.link = (json["link"] as? String ?? json["url"] as? String).flatMap { Fetcher.webURL($0).flatMap { Fetcher.webLink($0.absoluteString) }?.absoluteString }
        event.level = (json["level"] as? String).flatMap(Alert.Level.init) ?? .info
        if let pairs = json["details"] as? [[String]] {
            event.details = pairs.filter { $0.count == 2 }.map { Detail($0[0], $0[1]) }
        } else if let object = json["details"] as? [String: Any] {
            event.details = object.keys.sorted().map { Detail($0, "\(object[$0]!)") }
        }
        event.details = event.details.prefix(20).map { Detail(WatchJudge.clip($0.label, to: 40), WatchJudge.clip($0.value, to: 400)) }
        event.at = (json["at"] as? Double).map(Date.init(timeIntervalSince1970:))
        return event
    }

    /// Reads waiting events in order. `handle` returns true once an event is safely stored, and only then is its file removed.
    /// Returns false when something could not be read right now and has to be looked at again.
    @discardableResult
    public static func drain(_ folder: URL, handle: (InboxEvent) -> Bool) -> Bool {
        guard let names = waiting(in: folder) else { return false }
        var complete = true
        for start in stride(from: 0, to: names.count, by: portion) {
            let batch = read(names[start...].prefix(portion), in: folder)
            if !batch.complete { complete = false }
            for file in batch.files where handle(file.event) {
                if !file.remove() { complete = false }
            }
        }
        return complete
    }

    static let portion = 50

    struct File: Sendable {
        let path: String
        let stamp: String
        let event: InboxEvent

        /// A script may have replaced a file of the same name while this event was being saved.
        func remove() -> Bool {
            var info = stat()
            guard lstat(path, &info) == 0 else { return errno == ENOENT }
            guard Inbox.stamp(info) == stamp else { return false }
            return unlink(path) == 0 || errno == ENOENT
        }
    }

    static func waiting(in folder: URL) -> [String]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return FileManager.default.fileExists(atPath: folder.path) ? nil : []
        }
        return names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.sorted()
    }

    static func read(_ names: ArraySlice<String>, in folder: URL) -> (files: [File], complete: Bool) {
        var files: [File] = [], complete = true
        for name in names {
            let path = folder.appending(path: name).path
            let content = read(path)
            if case .notNow = content {
                if access(path, F_OK) == 0 { complete = false }
                continue
            }
            guard case .file(let data, let id) = content, let event = parse(data, id: id) else {
                let rejected = folder.appending(path: "Rejected", directoryHint: .isDirectory)
                try? FileManager.default.createDirectory(at: rejected, withIntermediateDirectories: true)
                if rename(path, rejected.appending(path: name).path) != 0 { complete = false; continue }
                let old = ((try? FileManager.default.contentsOfDirectory(atPath: rejected.path)) ?? []).sorted().dropLast(20)
                for name in old { try? FileManager.default.removeItem(at: rejected.appending(path: name)) }
                continue
            }
            files.append(File(path: path, stamp: id, event: event))
        }
        return (files, complete)
    }

    private static func stamp(_ info: stat) -> String {
        "\(info.st_ino)-\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }

    enum Content: Equatable { case file(Data, id: String), refused, notNow }

    /// Opens a plain file owned by this user. Refuses links, so the inbox cannot be used to read something else.
    static func read(_ path: String) -> Content {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return [ELOOP, EACCES, EPERM, ENXIO, EOPNOTSUPP].contains(errno) ? .refused : .notNow }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .notNow }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= maxBytes else { return .refused }
        guard let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: maxBytes + 1) ?? Data(), data.count == info.st_size else { return .notNow }
        // The same for as long as the file stays as it is, so an event read twice because of a crash is recognised.
        return .file(data, id: stamp(info))
    }
}
