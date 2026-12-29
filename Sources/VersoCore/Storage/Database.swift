import Darwin
import Foundation
import SQLite3
import Synchronization

/// Anything that can be bound to a `?` in a statement.
public protocol SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32)
}

// SQLite copies the bytes before the call returns, so Swift is free to move or release them afterwards.
private let sqliteCopies = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

extension Int: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) { sqlite3_bind_int64(s, i, Int64(self)) }
}
extension Bool: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) { sqlite3_bind_int64(s, i, self ? 1 : 0) }
}
extension Double: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) { sqlite3_bind_double(s, i, self) }
}
extension Date: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) { sqlite3_bind_double(s, i, timeIntervalSince1970) }
}
extension String: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) {
        var copy = self
        copy.withUTF8 { bytes in
            // An empty string must bind as '' rather than NULL, so never pass a nil base address.
            if let base = bytes.baseAddress {
                base.withMemoryRebound(to: CChar.self, capacity: bytes.count) {
                    _ = sqlite3_bind_text64(s, i, $0, sqlite3_uint64(bytes.count), sqliteCopies, UInt8(SQLITE_UTF8))
                }
            } else {
                sqlite3_bind_text(s, i, "", 0, sqliteCopies)
            }
        }
    }
}
extension Data: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) {
        if isEmpty { sqlite3_bind_zeroblob(s, i, 0); return }
        withUnsafeBytes { _ = sqlite3_bind_blob64(s, i, $0.baseAddress, sqlite3_uint64($0.count), sqliteCopies) }
    }
}
extension Optional: SQLBindable where Wrapped: SQLBindable {
    public func bind(to s: OpaquePointer, at i: Int32) {
        if let value = self { value.bind(to: s, at: i) } else { sqlite3_bind_null(s, i) }
    }
}

public struct DatabaseError: Error, CustomStringConvertible {
    public let code: Int32
    public let message: String
    /// The message is one of ours, for people. SQLite’s own are for developers.
    var isPlain = false
    public var description: String { "SQLite error \(code): \(message)" }
    /// The file itself is damaged, as opposed to a query going wrong.
    public var isCorruption: Bool { code & 0xff == SQLITE_CORRUPT || code & 0xff == SQLITE_NOTADB }

    package var isFull: Bool { code & 0xff == SQLITE_FULL }

    /// Restoring a backup on the same disk won't help with any of these.
    var isStorageFailure: Bool {
        switch code & 0xff {
        case SQLITE_FULL, SQLITE_BUSY, SQLITE_LOCKED, SQLITE_IOERR, SQLITE_READONLY, SQLITE_CANTOPEN, SQLITE_PERM: true
        default: false
        }
    }
}

extension DatabaseError {
    /// Something with a file went wrong before SQLite had a say. The reason is in `errno`.
    init(file message: String, _ number: Int32 = errno) {
        let code = switch number {
        case ENOSPC, EDQUOT: SQLITE_FULL
        case EACCES, EPERM, EROFS, ENOENT, ENOTDIR: SQLITE_CANTOPEN
        default: SQLITE_IOERR
        }
        self.init(code: code, message: message)
    }

    /// Why, for people. nil when only a code is known.
    fileprivate var known: String? {
        if isPlain { return message }
        return switch code & 0xff {
        case SQLITE_FULL: "Your disk is full. Free up some space."
        case SQLITE_BUSY, SQLITE_LOCKED: "Something else is using Verso’s data right now."
        case SQLITE_READONLY, SQLITE_PERM, SQLITE_CANTOPEN: "Verso can’t write to its folder."
        case SQLITE_IOERR: "The disk didn’t answer."
        case SQLITE_CORRUPT, SQLITE_NOTADB: "Verso’s data is damaged. Restart Verso, and it looks for the last good backup."
        default: nil
        }
    }
}

extension Error {
    /// What went wrong, in words that help. nil when nobody but a developer could do anything with it.
    public var knownReason: String? {
        if let problem = self as? CheckProblem { return problem.message }
        if let error = self as? DatabaseError { return error.known }
        if let error = self as? POSIXError { return DatabaseError(file: "", error.code.rawValue).known }
        return (self as? CocoaError).map { $0.code == .fileWriteOutOfSpace ? "Your disk is full. Free up some space." : $0.localizedDescription }
    }
    /// The same, with the code when there is nothing better, for whoever asks for help.
    public var plainReason: String { knownReason ?? "Something went wrong. (Code \((self as? DatabaseError)?.code ?? Int32((self as NSError).code)))" }
    package var isDamage: Bool { (self as? DatabaseError)?.isCorruption == true }
    /// It may well work the next time.
    var isPassing: Bool {
        guard let error = self as? DatabaseError, !error.isPlain else { return false }
        return error.known == nil || [SQLITE_BUSY, SQLITE_LOCKED, SQLITE_IOERR].contains(error.code & 0xff)
    }
}

/// One result row. Only valid inside the `map` closure it is handed to.
public struct Row {
    let statement: OpaquePointer

    private func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }

    public func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
    public func bool(_ i: Int32) -> Bool { sqlite3_column_int64(statement, i) != 0 }
    public func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
    public func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: double(i)) }
    public func text(_ i: Int32) -> String {
        guard let bytes = sqlite3_column_text(statement, i) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
    }
    public func data(_ i: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, i) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
    }
    public func optionalInt(_ i: Int32) -> Int? { isNull(i) ? nil : int(i) }
    public func optionalDate(_ i: Int32) -> Date? { isNull(i) ? nil : date(i) }
    public func optionalText(_ i: Int32) -> String? { isNull(i) ? nil : text(i) }
}

/// A small wrapper over the SQLite that ships with macOS. Not thread-safe by design: `Store` keeps it on the main actor.
public final class Database {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    public let path: String
    let isSealed: Bool

    /// Whether a file is encrypted, or is going to be because it is new. Without the key it must never pass for a damaged one:
    /// that would be set aside.
    private static func isSealed(_ path: String) throws -> Bool {
        var info = stat()
        // Looking into a file means opening and closing it once more, and by the rules of POSIX that can take away the locks another
        // connection of this process holds. So a file isn’t looked at again without a reason.
        let file = stat(path, &info) == 0 ? info.st_ino : 0
        if file != 0, let answer = seen.withLock({ $0[path] }), answer.file == file, answer.turn == Sealed.turn { return answer.isSealed }
        let hasKey = Sealed.key(for: path) != nil, isSealed: Bool
        switch try Sealed.kind(ofDatabase: path) {
        case .plain: isSealed = false
        case .other: return false
        case .none: return try hasKey && ready()
        case .sealed where !hasKey: throw DatabaseError(code: SQLITE_AUTH, message: "The data is locked.", isPlain: true)
        case .sealed:
            // Another key is no damage either.
            if let key = Sealed.key(for: path), Sealed.belongs(URL(filePath: path), to: key) == false {
                throw DatabaseError(code: SQLITE_AUTH, message: "The data belongs to another recovery code.", isPlain: true)
            }
            isSealed = try ready()
        }
        seen.withLock { $0[path] = (file, Sealed.turn, isSealed) }
        return isSealed
    }
    private static let seen = Mutex<[String: (file: ino_t, turn: Int, isSealed: Bool)]>([:])

    private static func ready() throws -> Bool {
        guard Sealed.isReady else { throw DatabaseError(code: SQLITE_ERROR, message: "Encryption isn’t available.", isPlain: true) }
        return true
    }

    /// For attaching a file to this one, which may be encrypted while the other isn’t.
    func address(of path: String) throws -> String {
        isSealed ? URL(filePath: path).absoluteString + "?vfs=" + (try Self.isSealed(path) ? Sealed.vfs : Sealed.plainVFS) : path
    }

    /// SQLite keeps this many bytes of every page free, also in copies it makes.
    private static func leaveRoom(_ handle: OpaquePointer?) {
        var room = Int32(Sealed.reserved)
        sqlite3_file_control(handle, "main", SQLITE_FCNTL_RESERVE_BYTES, &room)
    }

    private init(_ path: String, _ flags: Int32, patience: Int32) throws {
        self.path = path
        isSealed = try Self.isSealed(path)
        let code = sqlite3_open_v2(path, &handle, flags | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_EXRESCODE | (isSealed ? SQLITE_OPEN_URI : 0), isSealed ? Sealed.vfs : nil)
        guard code == SQLITE_OK else {
            let error = lastError(code)
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
        sqlite3_busy_timeout(handle, patience)
        if isSealed {
            Self.leaveRoom(handle)
            // Nothing readable may end up in a file next to it.
            try execute("PRAGMA temp_store = MEMORY")
            if flags & SQLITE_OPEN_READWRITE != 0, !Sealed.keepsLog(path) { try execute("PRAGMA journal_mode = MEMORY") }
        }
        if flags & SQLITE_OPEN_READWRITE != 0 {
            let result = sqlite3_create_function_v2(handle, "code_parts", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC | SQLITE_INNOCUOUS,
                                                    nil, codeParts, nil, nil, nil)
            guard result == SQLITE_OK else { throw lastError(result) }
        }
    }

    /// Another app's database, only to read from it. It can't be changed this way, not even by mistake, and its owner is never
    /// kept waiting for more than the moment a question takes.
    public convenience init(reading path: String) throws {
        try self.init(path, SQLITE_OPEN_READONLY, patience: 500)
        try execute("PRAGMA query_only = ON; PRAGMA cache_size = -1024;")
    }

    /// A closed snapshot with no WAL. SQLite must not try to open missing sidecars.
    package convenience init(immutable file: URL) throws {
        try self.init(file.absoluteString + "?immutable=1", SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, patience: 500)
        try execute("PRAGMA query_only = ON; PRAGMA cache_size = -1024;")
    }

    public convenience init(path: String) throws {
        try self.init(opening: path)
        try prepareForWriting()
    }

    /// Inspect the schema before changing the journal mode. Opening a WAL without sidecars
    /// can require a writable handle even for the initial version query.
    convenience init(opening path: String) throws {
        try self.init(path, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, patience: 3000)
    }

    func prepareForWriting() throws {
        // WAL keeps commits to one small append. FULL makes each of them survive a power cut, and at a few
        // writes a minute that costs nothing noticeable. On macOS that also takes fullfsync, because an ordinary sync
        // stops at the drive's own cache. The 1 MB page cache keeps the resting footprint small.
        try execute("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = FULL;
            PRAGMA fullfsync = ON;
            PRAGMA foreign_keys = ON;
            PRAGMA temp_store = MEMORY;
            PRAGMA cache_size = -1024;
            """)
    }

    deinit { close() }

    public func close() {
        statements.values.forEach { sqlite3_finalize($0) }
        statements.removeAll()
        sqlite3_close_v2(handle)
        handle = nil
    }

    private func lastError(_ code: Int32) -> DatabaseError {
        DatabaseError(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open \(path)")
    }

    /// Runs one or more statements that take no arguments.
    public func execute(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw lastError(code) }
    }

    private func prepare(_ sql: String, _ arguments: [any SQLBindable]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statements[sql] {
            statement = cached
        } else {
            var fresh: OpaquePointer?
            let code = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &fresh, nil)
            guard code == SQLITE_OK, let fresh else { throw lastError(code) }
            statements[sql] = fresh
            statement = fresh
        }
        guard Int(sqlite3_bind_parameter_count(statement)) == arguments.count else {
            throw DatabaseError(code: SQLITE_MISUSE, message: "wrong number of arguments for: \(sql)")
        }
        for (i, argument) in arguments.enumerated() { argument.bind(to: statement, at: Int32(i + 1)) }
        return statement
    }

    private func finish(_ statement: OpaquePointer) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
    }

    /// Runs a statement and returns how many rows it changed.
    @discardableResult
    public func run(_ sql: String, _ arguments: any SQLBindable...) throws -> Int {
        let statement = try prepare(sql, arguments)
        defer { finish(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw lastError(code) }
        return Int(sqlite3_changes(handle))
    }

    /// Runs an INSERT and returns the new row's id.
    @discardableResult
    public func insert(_ sql: String, _ arguments: any SQLBindable...) throws -> Int {
        let statement = try prepare(sql, arguments)
        defer { finish(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE else { throw lastError(code) }
        return Int(sqlite3_last_insert_rowid(handle))
    }

    public func query<T>(_ sql: String, _ arguments: any SQLBindable..., map: (Row) throws -> T) throws -> [T] {
        try query(sql, with: arguments, map: map)
    }

    public func query<T>(_ sql: String, with arguments: [any SQLBindable], map: (Row) throws -> T) throws -> [T] {
        var result: [T] = []
        try forEachRow(sql, arguments) { result.append(try map($0)) }
        return result
    }

    /// Stream a long query on one connection, leaving its statement open across items.
    package func cursor<T>(_ sql: String, map: @escaping (Row) throws -> T) throws -> () throws -> T? {
        let statement = try prepare(sql, [])
        var done = false
        return {
            guard !done, self.handle != nil else { return nil }
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW { return try map(Row(statement: statement)) }
            done = true
            self.finish(statement)
            guard code == SQLITE_DONE else { throw self.lastError(code) }
            return nil
        }
    }

    func forEachRow(_ sql: String, _ arguments: [any SQLBindable], _ body: (Row) throws -> Void) throws {
        let statement = try prepare(sql, arguments)
        defer { finish(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw lastError(code) }
            try body(Row(statement: statement))
        }
    }

    public func first<T>(_ sql: String, _ arguments: any SQLBindable..., map: (Row) throws -> T) throws -> T? {
        let statement = try prepare(sql, arguments)
        defer { finish(statement) }
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw lastError(code) }
        return try map(Row(statement: statement))
    }

    /// All or nothing. A call inside another one takes back only its own part when it fails, and goes down with the outer one.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        let isNested = sqlite3_get_autocommit(handle) == 0
        try execute(isNested ? "SAVEPOINT nested" : "BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute(isNested ? "RELEASE nested" : "COMMIT")
            return result
        } catch {
            try? execute(isNested ? "ROLLBACK TO nested; RELEASE nested" : "ROLLBACK")
            throw error
        }
    }

    public var version: Int {
        get { (try? first("PRAGMA user_version") { $0.int(0) }) ?? 0 }
        set { try? execute("PRAGMA user_version = \(newValue)") }
    }

    /// Throws a corruption error when the file is damaged. Trouble such as a full disk or a lock is thrown as what it is,
    /// because it says nothing about the file.
    func checkHealth() throws {
        let verdict = try first("PRAGMA quick_check(1)") { $0.text(0) }
        guard verdict == "ok" else { throw DatabaseError(code: SQLITE_CORRUPT, message: verdict ?? "failed its health check") }
    }

    /// SQLite can copy bad UTF-8 and even text in a number column without complaint. Reading
    /// them back as replacement characters or zero would make a damaged copy look good.
    func checkCopiedRows(in table: String) throws {
        let statement = try prepare("SELECT * FROM main.\(table) NOT INDEXED", [])
        defer { finish(statement) }
        let types = (0..<sqlite3_column_count(statement)).map { sqlite3_column_decltype(statement, $0).map { String(cString: $0) } }
        let invalid = DatabaseError(code: SQLITE_CORRUPT, message: "A copied value could not be read.")
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw lastError(code) }
            for i in types.indices {
                let column = Int32(i), type = sqlite3_column_type(statement, column)
                if type == SQLITE_NULL { continue }
                switch types[i] {
                case "INTEGER": guard type == SQLITE_INTEGER else { throw invalid }
                case "REAL": guard type == SQLITE_FLOAT || type == SQLITE_INTEGER else { throw invalid }
                case "TEXT": guard type == SQLITE_TEXT else { throw invalid }
                case "BLOB": guard type == SQLITE_BLOB else { throw invalid }
                default: break
                }
                if type == SQLITE_TEXT {
                    guard let bytes = sqlite3_column_text(statement, column),
                          String(validating: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self) != nil else { throw invalid }
                }
            }
        }
    }

    /// Writes a compact, consistent copy, including anything still in the write-ahead log. It is encrypted if the original is, unless
    /// `sealing` says otherwise.
    public static func snapshot(of path: String, to destination: String, sealing: Bool? = nil) throws {
        let isSealed = try Self.isSealed(path), sealing = sealing ?? isSealed
        guard !sealing || Sealed.isReady else { throw DatabaseError(code: SQLITE_ERROR, message: "Encryption isn’t available.", isPlain: true) }
        var source: OpaquePointer?
        var code = sqlite3_open_v2(path, &source, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, isSealed ? Sealed.vfs : nil)
        defer { sqlite3_close_v2(source) }
        guard code == SQLITE_OK else { throw DatabaseError(code: code, message: "could not open \(path)") }
        sqlite3_busy_timeout(source, 3000)
        if sealing { leaveRoom(source) }
        if isSealed { sqlite3_exec(source, "PRAGMA temp_store = MEMORY", nil, nil, nil) }
        // Written under a temporary name and renamed, so a half-written backup never looks like a good one.
        let partial = destination + ".partial"
        // SQLite must create the file itself. Lock its folder against cleanup until it is in place. A lock belongs to whoever has the
        // file open, so no other program may take it along.
        let folder = Darwin.open(URL(filePath: destination).deletingLastPathComponent().path, O_RDONLY | O_CLOEXEC)
        guard folder >= 0 else { throw DatabaseError(file: "could not start the backup") }
        defer { Darwin.close(folder) }
        // A disk that has no locks still gets its backups. A program that is just being started holds on to the lock of the last backup
        // for a moment, so one look is not enough.
        var looks = 0
        while flock(folder, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK {
            looks += 1
            guard looks < 100 else { throw DatabaseError(code: SQLITE_BUSY, message: "a backup is already in progress") }
            usleep(20_000)
        }
        guard access(partial, F_OK) != 0 else { throw DatabaseError(code: SQLITE_BUSY, message: "a backup is already in progress") }
        defer { for end in ["", "-journal"] { unlink(partial + end) } }
        let target = URL(filePath: partial).absoluteString + "?vfs=" + (sealing ? Sealed.vfs : Sealed.plainVFS)
        code = Sealed.making(partial) { sqlite3_exec(source, "VACUUM INTO '\(target.replacingOccurrences(of: "'", with: "''"))'", nil, nil, nil) }
        guard code == SQLITE_OK else { throw DatabaseError(code: code, message: String(cString: sqlite3_errmsg(source))) }
        // The contents have to reach the disk before the name does, or a power cut could leave an empty backup in place of a good one.
        let file = Darwin.open(partial, O_RDONLY)
        defer { Darwin.close(file) }
        guard file >= 0, fcntl(file, F_FULLFSYNC) == 0 || fsync(file) == 0, rename(partial, destination) == 0 else {
            throw DatabaseError(file: "could not move the backup into place")
        }
    }
}

extension Database {
    /// All of a database as it is right now, readable, and only in memory: an encrypted one never touches the disk in the clear.
    static func contents(of path: String) throws -> Data {
        let source = try Database(looking: path)
        defer { source.close() }
        return try source.serialized()
    }

    /// For looking only, like `init(reading:)`, but it also works while nobody has the database open. Its write-ahead log is gone then,
    /// and SQLite must be allowed to make a new one.
    convenience init(looking path: String) throws {
        try self.init(path, SQLITE_OPEN_READWRITE, patience: 3000)
        try execute("PRAGMA query_only = ON; PRAGMA cache_size = -1024;")
    }

    private func serialized() throws -> Data {
        var copy: OpaquePointer?
        defer { sqlite3_close_v2(copy) }
        guard sqlite3_open(":memory:", &copy) == SQLITE_OK, let backup = sqlite3_backup_init(copy, "main", handle, "main") else { throw lastError(SQLITE_NOMEM) }
        let code = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        guard code == SQLITE_DONE else { throw lastError(code) }
        // A copy of something damaged is no copy.
        var check: OpaquePointer?
        defer { sqlite3_finalize(check) }
        guard sqlite3_prepare_v2(copy, "PRAGMA quick_check(1)", -1, &check, nil) == SQLITE_OK, sqlite3_step(check) == SQLITE_ROW,
              let verdict = sqlite3_column_text(check, 0), String(cString: verdict) == "ok" else { throw DatabaseError(code: SQLITE_CORRUPT, message: "failed its health check") }
        var size: sqlite3_int64 = 0
        guard let bytes = sqlite3_serialize(copy, "main", &size, 0) else { throw lastError(SQLITE_NOMEM) }
        // Bytes 18 and 19 say whether there is a write-ahead log (2) or none (1). A file on its own has none.
        // https://www.sqlite.org/fileformat.html
        if size > 19 { bytes[18] = 1; bytes[19] = 1 }
        return Data(bytesNoCopy: bytes, count: Int(size), deallocator: .custom { pointer, _ in sqlite3_free(pointer) })
    }
}

/// Keep the original identifiers searchable too. unicode61 already splits punctuation and underscores.
private func codeParts(_ context: OpaquePointer?, _ count: Int32, _ values: UnsafeMutablePointer<OpaquePointer?>?) {
    guard let value = values?[0], let bytes = sqlite3_value_text(value) else { return }
    let input = UnsafeBufferPointer(start: bytes, count: Int(sqlite3_value_bytes(value)))
    var output = [UInt8]()
    for i in input.indices where i > 0 && (65...90).contains(input[i]) {
        let previous = input[i - 1]
        if (97...122).contains(previous) || (48...57).contains(previous)
            || ((65...90).contains(previous) && i + 1 < input.count && (97...122).contains(input[i + 1])) {
            var end = i + 1
            while end < input.count && (65...90).contains(input[end]) {
                if end + 1 < input.count && (97...122).contains(input[end + 1]) { break }
                end += 1
            }
            while end < input.count && ((97...122).contains(input[end]) || (48...57).contains(input[end])) { end += 1 }
            output.append(contentsOf: input[i..<end])
            output.append(32)
        }
    }
    sqlite3_result_text(context, String(decoding: output, as: UTF8.self), -1, sqliteCopies)
}
