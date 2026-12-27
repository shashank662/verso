import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import SQLite3
import Synchronization

/// What unlocks a data folder. Everything comes from the recovery code, so that code alone is enough to read the data on another Mac.
struct VaultKey: Sendable {
    let database, log, files: SymmetricKey
    /// Tells a right code from a wrong one without giving anything away.
    let check: Data

    init(_ secret: Data) {
        func key(_ use: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("Verso \(use) 1".utf8), outputByteCount: 32)
        }
        (database, log, files) = (key("database"), key("log"), key("files"))
        check = key("check").withUnsafeBytes { Data($0) }
    }

    /// Written into everything it encrypts. What belongs to another key must never pass for damaged.
    var id: Data { Self.id(check) }
    static func id(_ check: Data) -> Data { check.prefix(4) }
}

/// Encrypts what Verso keeps on disk with AES-256-GCM, once its folder has a key. Without one, everything stays as it always was.
///
/// Files are recognised by how they begin, so a folder that is only half converted can still be read.
enum Sealed {
    enum Kind { case none, plain, sealed, other }

    static let magic = Data("Verso sealed 1\0\0".utf8), greeting = Data("SQLite format 3\0".utf8)
    private static let fileMagic = Data("Verso file 1".utf8)
    /// The beginning with the id of the key, a nonce of 12 bytes and a tag of 16.
    static let overhead = 16 + 12 + 16

    // MARK: Keys

    private static let keys = Mutex<(all: [String: VaultKey], turn: Int)>(([:], 0))
    /// Goes up with every change of keys.
    static var turn: Int { keys.withLock { $0.turn } }

    private static func names(_ root: URL) -> Set<String> {
        // SQLite hands over the real path, and /tmp and /var are links on macOS.
        let path = root.standardizedFileURL.path, real = realpath(root.path, nil)
        defer { free(real) }
        return [path, real.map { String(cString: $0) } ?? path]
    }

    static func use(_ key: VaultKey?, for home: Home) {
        let names = names(home.root)
        keys.withLock { keys in
            for name in names { keys.all[name] = key }
            keys.turn += 1
        }
    }

    static func key(for path: String) -> VaultKey? {
        keys.withLock { keys in keys.all.isEmpty ? nil : keys.all.first { path.hasPrefix($0.key + "/") }?.value }
    }

    // MARK: Whole files

    static func isSealed(_ data: Data) -> Bool { data.prefix(12) == fileMagic }

    /// Unchanged for a folder without a key.
    static func pack(_ data: Data, for url: URL) throws -> Data {
        guard let key = key(for: url.path), !isSealed(data) else { return data }
        let start = fileMagic + key.id
        guard let box = try AES.GCM.seal(data, using: key.files, authenticating: start).combined else { throw CheckProblem("That couldn’t be encrypted.") }
        return start + box
    }

    static func unpack(_ data: Data, from url: URL) throws -> Data {
        guard isSealed(data) else { return data }
        guard let key = key(for: url.path) else { throw locked }
        // Cut off, it can’t be opened by any key.
        guard data.count >= overhead else { throw CryptoKitError.authenticationFailure }
        return try contents(data, key)
    }

    private static func contents(_ data: Data, _ key: VaultKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(16)), using: key.files, authenticating: data.prefix(16))
    }

    static let locked = CheckProblem("Unlock Verso to read this.")

    private static func beginning(_ path: String, _ count: Int) throws -> Data? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT || errno == ENOTDIR { return nil }
            throw DatabaseError(code: SQLITE_CANTOPEN, message: "could not open \(path)")
        }
        defer { close(fd) }
        var bytes = [UInt8](repeating: 0, count: count)
        let got = pread(fd, &bytes, count, 0)
        guard got >= 0 else { throw DatabaseError(code: SQLITE_IOERR, message: "could not read \(path)") }
        return Data(bytes.prefix(got))
    }

    static func isSealedFile(_ url: URL) -> Bool { (try? beginning(url.path, 12)) == fileMagic }

    /// A few pages of a database, the first and others spread over the whole file, each with its place.
    private static func pages(_ url: URL) -> [(offset: Int64, bytes: [UInt8])] {
        guard let start = try? beginning(url.path, 32), start.count == 32, let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        let said = start.withUnsafeBytes(PageFile.size), size = said >= 512 && said.nonzeroBitCount == 1 ? said : 4096
        guard let length = try? file.seekToEnd() else { return [] }
        let count = Int(length) / size
        return Set((0..<8).map { $0 * max(count - 1, 0) / 7 }).sorted().compactMap { number in
            guard number < count, (try? file.seek(toOffset: UInt64(number * size))) != nil, let page = try? file.read(upToCount: size), page.count == size else { return nil }
            return (Int64(number * size), [UInt8](page))
        }
    }

    /// Whether a file or database was encrypted with this key. Any page that opens proves it. nil if it is too damaged to tell: a damaged
    /// page must never pass for one of another key, or somebody with the right code would be turned away.
    static func belongs(_ url: URL, to key: VaultKey) -> Bool? {
        if isSealedFile(url) {
            guard let data = try? Data(contentsOf: url), data.count >= overhead else { return nil }
            if (try? contents(data, key)) != nil { return true }
            return data.dropFirst(12).prefix(4) == key.id ? nil : false
        }
        let pages = pages(url)
        if pages.contains(where: { PageFile(isLog: false, key: key).opens($0.bytes, $0.offset) }) { return true }
        let ids = Set(pages.map { Data($0.bytes.suffix(4)) })
        // Every page carries the id. Several have to agree on another one, and it mustn’t look like something that was wiped.
        guard (try? kind(ofDatabase: url.path)) == .sealed, pages.count > 1, ids.count == 1, let id = ids.first, id != key.id, Set(id).count > 1 else { return nil }
        return false
    }

    /// The same without the key, going by what is written on the files.
    static func carries(_ url: URL, id: Data) -> Bool {
        if isSealedFile(url) { return (try? beginning(url.path, 16))?.suffix(4) == id }
        return pages(url).contains { Data($0.bytes.suffix(4)) == id }
    }

    // MARK: Databases

    /// How a file begins. `other` is a damaged one, and SQLite gets to say so.
    static func kind(ofDatabase path: String) throws -> Kind {
        guard let start = try beginning(path, 16), !start.isEmpty else { return .none }
        return start == magic ? .sealed : start == greeting ? .plain : .other
    }

    /// Whether SQLite is asked to keep a log. It says so in bytes 18 and 19, which stay readable.
    static func keepsLog(_ path: String) -> Bool { (try? beginning(path, 20))?.dropFirst(18).elementsEqual([2, 2]) == true }

    static let reserved = 32
    static let vfs = "verso-sealed"
    /// The one that comes with macOS
    static let plainVFS: String = sqlite3_vfs_find(nil).map { String(cString: $0.pointee.zName) } ?? "unix"

    /// Files that are only being made. Their journal holds a header and nothing of what is in them.
    private static let fresh = Mutex<Set<String>>([])
    static func making<T>(_ path: String, _ body: () throws -> T) rethrows -> T {
        let real = realpath(URL(filePath: path).deletingLastPathComponent().path, nil)
        defer { free(real) }
        let names = [path + "-journal", (real.map { String(cString: $0) } ?? "") + "/" + URL(filePath: path).lastPathComponent + "-journal"]
        fresh.withLock { $0.formUnion(names) }
        defer { fresh.withLock { $0.subtract(names) } }
        return try body()
    }

    /// Puts the encryption between SQLite and the disk, below everything SQLite does. Each page is encrypted on its own and bound to
    /// its place. SQLite leaves 32 bytes free at the end of a page for the nonce and the tag.
    static let isReady: Bool = {
        guard let base = sqlite3_vfs_find(nil) else { return false }
        PageFile.base = base
        let methods = UnsafeMutablePointer<sqlite3_io_methods>.allocate(capacity: 1)
        methods.initialize(to: PageFile.methods())
        PageFile.table = UnsafePointer(methods)
        let own = UnsafeMutablePointer<sqlite3_vfs>.allocate(capacity: 1)
        own.initialize(to: base.pointee)
        own.pointee.pNext = nil
        own.pointee.zName = UnsafePointer(strdup(vfs))
        own.pointee.szOsFile = Int32(PageFile.head) + base.pointee.szOsFile
        own.pointee.xOpen = { _, name, file, flags, out in PageFile.open(name, file!, flags, out) }
        // Everything else is the system's own work, which wants to be called with its own table.
        own.pointee.xDelete = { _, name, sync in PageFile.base.pointee.xDelete(PageFile.base, name, sync) }
        own.pointee.xAccess = { _, name, flags, out in PageFile.base.pointee.xAccess(PageFile.base, name, flags, out) }
        own.pointee.xFullPathname = { _, name, count, out in PageFile.base.pointee.xFullPathname(PageFile.base, name, count, out) }
        own.pointee.xRandomness = { _, count, out in PageFile.base.pointee.xRandomness(PageFile.base, count, out) }
        own.pointee.xSleep = { _, time in PageFile.base.pointee.xSleep(PageFile.base, time) }
        own.pointee.xGetLastError = { _, count, out in PageFile.base.pointee.xGetLastError(PageFile.base, count, out) }
        own.pointee.xCurrentTimeInt64 = { _, out in PageFile.base.pointee.xCurrentTimeInt64(PageFile.base, out) }
        return sqlite3_vfs_register(own, 0) == SQLITE_OK
    }()

    /// Every page that still opens, as it was. The others stay as they are.
    static func openPages(_ data: Data, isLog: Bool, of database: URL) throws -> Data {
        guard let key = key(for: database.path) else { throw locked }
        return PageFile(isLog: isLog, key: key).openAll([UInt8](data))
    }

    fileprivate static func mayWriteJournal(_ name: String) -> Bool { fresh.withLock { $0.contains(name) } }
}

private let shortRead: Int32 = SQLITE_IOERR | 2 << 8, failedWrite: Int32 = SQLITE_IOERR | 3 << 8

/// One open file of an encrypted database: the database itself or its log. SQLite uses each from one thread at a time.
private final class PageFile {
    nonisolated(unsafe) static var base: UnsafeMutablePointer<sqlite3_vfs>!
    nonisolated(unsafe) static var table: UnsafePointer<sqlite3_io_methods>!

    /// What SQLite allocates: this, and behind it whatever the system's own file needs.
    struct Head {
        var file = sqlite3_file()
        var state: Unmanaged<PageFile>?
    }
    static let head = MemoryLayout<Head>.stride
    typealias FilePointer = UnsafeMutablePointer<sqlite3_file>

    private let isLog: Bool, keys: VaultKey, key: SymmetricKey
    private var page = 0
    init(isLog: Bool, key: VaultKey) { (self.isLog, keys, self.key) = (isLog, key, key.database) }

    // MARK: One page

    /// A page that was moved, or put from the log into the database, no longer opens.
    private func place(_ offset: Int64) -> Data { Data([isLog ? 1 : 0]) + withUnsafeBytes(of: offset.bigEndian) { Data($0) } }

    private func isFirst(_ offset: Int64) -> Bool { !isLog && offset == 0 }

    /// SQLite looks at bytes 16 to 23 of a database before anything else: the page size and how the file is used. They stay readable.
    private func seal(_ bytes: UnsafeRawBufferPointer, _ offset: Int64) -> [UInt8]? {
        var out = [UInt8](bytes)
        let first = isFirst(offset), body = out.count - Sealed.reserved, start = first ? 24 : 0
        guard let box = try? AES.GCM.seal(out[start..<body], using: key, authenticating: place(offset) + (first ? Data(out[16..<24]) : Data())) else { return nil }
        out.replaceSubrange(start..<body, with: box.ciphertext)
        if first { out.replaceSubrange(0..<16, with: Sealed.magic) }
        out.replaceSubrange(body..<(body + 12), with: Data(box.nonce))
        out.replaceSubrange((body + 12)..<(body + 28), with: box.tag)
        out.replaceSubrange((body + 28)..., with: keys.id)
        return out
    }

    private func open(_ out: inout [UInt8], _ offset: Int64) -> Bool {
        let first = isFirst(offset), body = out.count - Sealed.reserved, start = first ? 24 : 0
        if first, !out.prefix(16).elementsEqual(Sealed.magic) { return false }
        guard let nonce = try? AES.GCM.Nonce(data: out[body..<(body + 12)]),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: out[start..<body], tag: out[(body + 12)..<(body + 28)]),
              let plain = try? AES.GCM.open(box, using: key, authenticating: place(offset) + (first ? Data(out[16..<24]) : Data())) else { return false }
        out.replaceSubrange(start..<body, with: plain)
        if first { out.replaceSubrange(0..<16, with: Sealed.greeting) }
        for i in body..<out.count { out[i] = 0 }
        return true
    }

    func opens(_ bytes: [UInt8], _ offset: Int64) -> Bool {
        var page = bytes
        return open(&page, offset)
    }

    func openAll(_ bytes: [UInt8]) -> Data {
        guard bytes.count >= 32 else { return Data(bytes) }
        var size = isLog ? Int(bytes[8]) << 24 | Int(bytes[9]) << 16 | Int(bytes[10]) << 8 | Int(bytes[11]) : bytes.withUnsafeBytes(Self.size)
        // The beginning may be just what is damaged.
        if !isLog, size < 512 || size.nonzeroBitCount != 1 { size = 4096 }
        guard size >= 512, size <= 65536, size.nonzeroBitCount == 1 else { return Data(bytes) }
        var all = bytes, at = Int(start) + Int(lead)
        while at + size <= all.count {
            var page = Array(all[at..<(at + size)])
            if open(&page, Int64(at)) {
                all.replaceSubrange(at..<(at + size), with: page)
                var header = Array(all[(at - Int(lead))..<at])
                if isLog, turn(&header, kCCDecrypt) { all.replaceSubrange((at - 24)..<at, with: header) }
            }
            at += size + Int(lead)
        }
        // Otherwise it would count as encrypted for ever.
        if !isLog, all.prefix(16).elementsEqual(Sealed.magic) { all.replaceSubrange(0..<16, with: Sealed.greeting) }
        return Data(all)
    }

    /// SQLite puts checksums of the readable page into the log, and with them anybody could try out what a page says. Bytes 8 to 23
    /// of what comes before a page are exactly one block of AES, which holds them together with two numbers that change every time.
    private func turn(_ header: inout [UInt8], _ operation: Int) -> Bool {
        let block = Array(header[8..<24]), key = keys.log.withUnsafeBytes { Array($0) }
        var out = [UInt8](repeating: 0, count: 16), count = 0
        let status: CCCryptorStatus = CCCrypt(CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                                              key, key.count, nil, block, block.count, &out, out.count, &count)
        guard status == CCCryptorStatus(kCCSuccess), count == 16 else { return false }
        header.replaceSubrange(8..<24, with: out)
        return true
    }

    // MARK: Reading and writing

    private static func real(_ file: FilePointer) -> FilePointer { (UnsafeMutableRawPointer(file) + head).assumingMemoryBound(to: sqlite3_file.self) }
    private static func system(_ file: FilePointer?) -> (sqlite3_io_methods, FilePointer) {
        let file = real(file!)
        return (file.pointee.pMethods.pointee, file)
    }
    private static func state(_ file: FilePointer?) -> PageFile? {
        UnsafeMutableRawPointer(file!).assumingMemoryBound(to: Head.self).pointee.state?.takeUnretainedValue()
    }

    static func size(inDatabase bytes: UnsafeRawBufferPointer) -> Int {
        let size = Int(bytes[16]) << 8 | Int(bytes[17])
        return size == 1 ? 65536 : size
    }

    /// Zero as long as nothing has been written.
    private func pageSize(_ file: FilePointer?) -> Int {
        guard page == 0 else { return page }
        var start = [UInt8](repeating: 0, count: 32)
        let (methods, real) = Self.system(file)
        guard methods.xRead(real, &start, 32, 0) == SQLITE_OK else { return 0 }
        let size = isLog ? Int(start[8]) << 24 | Int(start[9]) << 16 | Int(start[10]) << 8 | Int(start[11]) : start.withUnsafeBytes(Self.size)
        guard size >= 512, size <= 65536, size.nonzeroBitCount == 1 else { return 0 }
        page = size
        return size
    }

    /// A log begins with 32 bytes, and each page in it with 24.
    private var start: Int64 { isLog ? 32 : 0 }
    private var lead: Int64 { isLog ? 24 : 0 }

    private func read(_ file: FilePointer?, _ to: UnsafeMutableRawPointer, _ count: Int, _ offset: Int64) -> Int32 {
        let (methods, real) = Self.system(file)
        if isLog, offset < start { return methods.xRead(real, to, Int32(count), offset) }
        let size = pageSize(file)
        guard size > 0 else { memset(to, 0, count); return shortRead }
        let unit = Int64(size) + lead, end = offset + Int64(count)
        var at = offset
        while at < end {
            let begin = start + (at - start) / unit * unit, body = begin + lead
            if at < body {
                let part = min(end, body) - at
                var header = [UInt8](repeating: 0, count: 24)
                let result = methods.xRead(real, &header, 24, begin)
                guard result == SQLITE_OK else { memset(to + Int(at - offset), 0, Int(end - at)); return result }
                guard turn(&header, kCCDecrypt) else { return SQLITE_IOERR }
                header.withUnsafeBytes { _ = memcpy(to + Int(at - offset), $0.baseAddress! + Int(at - begin), Int(part)) }
                at += part
                continue
            }
            var bytes = [UInt8](repeating: 0, count: size)
            let result = methods.xRead(real, &bytes, Int32(size), body)
            guard result == SQLITE_OK else { memset(to + Int(at - offset), 0, Int(end - at)); return result }
            if !open(&bytes, body) {
                guard isLog else { return SQLITE_NOTADB }
                // The end of a log can be half written after a power cut. Its checksum then doesn't fit, and SQLite stops there as always.
                for i in bytes.indices { bytes[i] = 0xEE }
            }
            let part = min(end, begin + unit) - at
            _ = bytes.withUnsafeBytes { memcpy(to + Int(at - offset), $0.baseAddress! + Int(at - body), Int(part)) }
            at += part
        }
        return SQLITE_OK
    }

    /// Only whole pages can be encrypted. Anything else is refused, so nothing readable ever gets through.
    private func write(_ file: FilePointer?, _ from: UnsafeRawBufferPointer, _ offset: Int64) -> Int32 {
        let (methods, real) = Self.system(file)
        guard isLog else {
            if offset == 0 {
                guard from.count >= 512, Int(from[20]) == Sealed.reserved else { return failedWrite }
                page = Self.size(inDatabase: from)
            }
            let size = pageSize(file)
            guard size > 0, from.count == size, offset % Int64(size) == 0, let sealed = seal(from, offset) else { return failedWrite }
            return methods.xWrite(real, sealed, Int32(size), offset)
        }
        if offset == 0 {
            guard from.count == 32 else { return failedWrite }
            page = 0
            return methods.xWrite(real, from.baseAddress, 32, 0)
        }
        let size = pageSize(file)
        guard size > 0, offset >= 32 else { return failedWrite }
        var all: [UInt8] = [], at = 0
        all.reserveCapacity(from.count)
        while at < from.count {
            let inFrame = Int((offset + Int64(at) - 32) % Int64(size + 24))
            if inFrame < 24 {
                guard inFrame == 0, from.count - at >= 24 else { return failedWrite }
                var header = Array(from[at..<(at + 24)])
                guard turn(&header, kCCEncrypt) else { return failedWrite }
                all += header
                at += 24
            } else {
                guard inFrame == 24, from.count - at >= size,
                      let sealed = seal(UnsafeRawBufferPointer(rebasing: from[at..<(at + size)]), offset + Int64(at)) else { return failedWrite }
                all += sealed
                at += size
            }
        }
        return methods.xWrite(real, all, Int32(all.count), offset)
    }

    // MARK: What SQLite calls

    static func open(_ name: UnsafePointer<CChar>?, _ file: FilePointer, _ flags: Int32, _ out: UnsafeMutablePointer<Int32>?) -> Int32 {
        memset(UnsafeMutableRawPointer(file), 0, head)
        let path = name.map { String(cString: $0) } ?? "", isLog = flags & SQLITE_OPEN_WAL != 0
        var state: PageFile?
        if flags & (SQLITE_OPEN_MAIN_DB | SQLITE_OPEN_WAL) != 0 {
            guard let key = Sealed.key(for: path) else { return SQLITE_CANTOPEN }
            state = PageFile(isLog: isLog, key: key)
        } else {
            // A journal or a temporary file would hold readable pages. Encrypted databases keep theirs in memory, or use the log.
            guard flags & SQLITE_OPEN_MAIN_JOURNAL != 0, Sealed.mayWriteJournal(path) else { return SQLITE_CANTOPEN }
        }
        let result = base.pointee.xOpen(base, name, real(file), flags, out)
        guard result == SQLITE_OK else { return result }
        UnsafeMutableRawPointer(file).assumingMemoryBound(to: Head.self).pointee.state = state.map(Unmanaged.passRetained)
        file.pointee.pMethods = table
        return SQLITE_OK
    }

    static func methods() -> sqlite3_io_methods {
        var io = sqlite3_io_methods()
        // The second version has the shared memory of a log. The third would let SQLite read past us, straight from memory.
        io.iVersion = 2
        io.xClose = { file in
            let (methods, real) = PageFile.system(file), result = methods.xClose(real)
            UnsafeMutableRawPointer(file!).assumingMemoryBound(to: Head.self).pointee.state?.release()
            return result
        }
        io.xRead = { file, to, count, offset in
            if let state = PageFile.state(file) { return state.read(file, to!, Int(count), offset) }
            let (methods, real) = PageFile.system(file)
            return methods.xRead(real, to, count, offset)
        }
        io.xWrite = { file, from, count, offset in
            if let state = PageFile.state(file) { return state.write(file, UnsafeRawBufferPointer(start: from, count: Int(count)), offset) }
            let (methods, real) = PageFile.system(file)
            return methods.xWrite(real, from, count, offset)
        }
        io.xTruncate = { file, size in let (methods, real) = PageFile.system(file); return methods.xTruncate(real, size) }
        io.xSync = { file, flags in let (methods, real) = PageFile.system(file); return methods.xSync(real, flags) }
        io.xFileSize = { file, out in let (methods, real) = PageFile.system(file); return methods.xFileSize(real, out) }
        io.xLock = { file, level in let (methods, real) = PageFile.system(file); return methods.xLock(real, level) }
        io.xUnlock = { file, level in let (methods, real) = PageFile.system(file); return methods.xUnlock(real, level) }
        io.xCheckReservedLock = { file, out in let (methods, real) = PageFile.system(file); return methods.xCheckReservedLock(real, out) }
        io.xFileControl = { file, op, value in
            guard op != SQLITE_FCNTL_MMAP_SIZE else { return SQLITE_NOTFOUND }
            let (methods, real) = PageFile.system(file)
            return methods.xFileControl(real, op, value)
        }
        io.xSectorSize = { file in let (methods, real) = PageFile.system(file); return methods.xSectorSize(real) }
        io.xDeviceCharacteristics = { file in let (methods, real) = PageFile.system(file); return methods.xDeviceCharacteristics(real) }
        io.xShmMap = { file, page, size, extend, out in let (methods, real) = PageFile.system(file); return methods.xShmMap(real, page, size, extend, out) }
        io.xShmLock = { file, offset, count, flags in let (methods, real) = PageFile.system(file); return methods.xShmLock(real, offset, count, flags) }
        io.xShmBarrier = { file in let (methods, real) = PageFile.system(file); methods.xShmBarrier(real) }
        io.xShmUnmap = { file, delete in let (methods, real) = PageFile.system(file); return methods.xShmUnmap(real, delete) }
        return io
    }
}
