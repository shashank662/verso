import Darwin
import Foundation

/// Picture names are made here. A damaged row can never name a file outside its folder.
enum Pictures {
    static let limit = Copied.pictureLimit

    static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CheckProblem("Choose a writable folder for pictures.") }
        defer { close(fd) }
        guard fchmod(fd, 0o700) == 0 else { throw CheckProblem("The pictures folder couldn’t be made private.") }
    }

    static func valid(_ name: String) -> Bool { UUID(uuidString: name)?.uuidString == name }

    static func save(_ data: Data, in folder: URL) throws -> String {
        guard !data.isEmpty, data.count <= limit else { throw CheckProblem("Choose a picture up to 25 MB.") }
        let name = UUID().uuidString, url = folder.appending(path: name)
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CheckProblem("The picture couldn’t be saved.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: Sealed.pack(data, for: url))
            // The row may be the only copy left once the other database lets go of it.
            if fcntl(fd, F_FULLFSYNC) != 0 { try file.synchronize() }
            try file.close()
            return name
        } catch {
            unlink(url.path)
            throw error
        }
    }

    static func read(_ name: String, in folder: URL) throws -> Data {
        let missing = CheckProblem("The picture couldn’t be read.")
        guard valid(name) else { throw missing }
        let fd = open(folder.appending(path: name).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw missing }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit + Sealed.overhead,
              let bytes = try file.read(upToCount: limit + Sealed.overhead + 1), bytes.count == info.st_size,
              let picture = try? Sealed.unpack(bytes, from: folder.appending(path: name)), picture.count <= limit else { throw missing }
        return picture
    }

    /// How large the picture itself is. nil if there is no such file.
    static func size(_ name: String, in folder: URL) -> Int? {
        var info = stat()
        let url = folder.appending(path: name)
        guard valid(name), lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int(info.st_size) - (Sealed.isSealedFile(url) ? Sealed.overhead : 0)
    }

    static func remove(_ name: String, in folder: URL) {
        if valid(name) { unlink(folder.appending(path: name).path) }
    }

    static func cleanNotebook(_ home: Home, now: Date = .now) throws {
        try prepare(home.notebook)
        let names = try FileManager.default.contentsOfDirectory(atPath: home.notebook.path).filter(valid)
        guard !names.isEmpty else { return }
        let db = try Database(reading: home.database.path)
        guard try Schema.version(db) == Schema.migrations.count else { return }
        let kept = Set(try db.query("SELECT file FROM blocks WHERE file IS NOT NULL") { $0.text(0) })
        // A restored backup may predate a picture that is still wanted.
        let cutoff = now.addingTimeInterval(-30 * 86400).timeIntervalSince1970
        for name in names where !kept.contains(name) {
            var info = stat()
            guard lstat(home.notebook.appending(path: name).path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG, Double(info.st_mtimespec.tv_sec) < cutoff else { continue }
            remove(name, in: home.notebook)
        }
    }
}
