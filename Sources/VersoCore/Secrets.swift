import Darwin
import Foundation
import Synchronization

/// Watches are numbered from one. The other entries are not about a watch.
public enum SecretNumber {
    public static let phone = 0, daysOff = -1
    /// What backups are made with, and what the one was made with that is being brought back.
    static let backup = -2, restored = -3
}

/// Request headers often carry access tokens, so their values live in the Keychain and never in the database or its backups.
///
/// Each entry remembers the server it was meant for. If the database and the Keychain ever disagree, because one of them
/// could not be written or an old backup was restored, a token still never goes to anybody else.
public protocol Secrets: AnyObject, Sendable {
    /// What was saved for a watch at this address. Empty when there is nothing, or nothing for this server. nil when the
    /// Keychain can't say right now.
    func headers(for watch: Int, at address: String) -> [String: String]?
    /// Returns false when they could not be saved. An empty dictionary removes them.
    @discardableResult func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool
    /// Replace only if the same entry is still there, in one turn.
    func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool
    /// The whole entry with the server it belongs to, for a backup. nil when the Keychain can't say right now.
    func entry(for watch: Int) -> SecretEntry??
}

public struct SecretEntry: Codable, Hashable, Sendable {
    var server: String
    var headers: [String: String]

    init(_ headers: [String: String], at address: String) { (server, self.headers) = (Fetcher.server(of: address) ?? address, headers) }
    func headers(at address: String) -> [String: String] { server == Fetcher.server(of: address) ? headers : [:] }
}

/// Kept in the login Keychain, through macOS's own `security` command.
///
/// Asked directly, the Keychain hands a secret only to the very build that saved it. Verso is signed for this Mac alone, so every
/// update would count as a stranger, and nothing could be checked until somebody types the password again. The command stays the
/// same. glab and other tools do it this way too. The price: whatever runs as the same user can ask the command as well.
public final class KeychainSecrets: Secrets, @unchecked Sendable {
    typealias Command = @Sendable (_ arguments: [String], _ input: String?, _ seconds: TimeInterval) -> Shell.Output

    private let service: String
    private let isLocked: @Sendable () -> Bool
    private let security: Command
    private let patience: (main: TimeInterval, others: TimeInterval)
    /// What is known already is there at once, even while the command is busy with something else.
    private let known = Mutex<[Int: SecretEntry]>([:])
    /// One thing at a time, so nothing is read while it is being replaced.
    private let turn = NSLock()
    /// When whoever has the turn has to be done. Guarded by `turn`.
    private var end = Date.distantPast

    /// Watches are only numbered within one data folder, so another folder gets entries of its own.
    public convenience init(home: Home = .standard) { self.init(service: home.isUsual ? "Verso" : "Verso \(WatchJudge.fingerprint(home.root.path))") }

    /// An answer usually takes 10 ms. Should it take forever, the main thread gives up much sooner: the app stands still meanwhile.
    init(service: String, patience: (main: TimeInterval, others: TimeInterval) = (3, 20), isLocked: @escaping @Sendable () -> Bool = KeychainSecrets.isLocked,
         security: @escaping Command = { Shell.call("/usr/bin/security", $0, input: $1, timeout: $2) }) {
        (self.service, self.patience, self.isLocked, self.security) = (service, patience, isLocked, security)
    }

    private func inTurn<T>(or otherwise: T, _ work: () -> T) -> T {
        let end = Date.now + (Thread.isMainThread ? patience.main : patience.others)
        guard turn.lock(before: end) else { return otherwise }
        defer { turn.unlock() }
        self.end = end
        return isLocked() ? otherwise : work()
    }

    // MARK: The command

    private enum Found: Equatable { case text(String), nothing, notNow }

    private func run(_ arguments: [String], input: String? = nil) -> Shell.Output {
        let left = end.timeIntervalSinceNow
        return left > 0 ? security(arguments, input, left) : Shell.Output(status: -1, out: "", err: "", timedOut: true)
    }

    private func find(_ account: String) -> Found {
        let answer = run(["find-generic-password", "-s", service, "-a", account, "-w"])
        // 44 is "not found". Anything else is no answer.
        return answer.status == 0 ? .text(answer.out) : answer.status == 44 ? .nothing : .notNow
    }

    /// Handed over as input and not as an argument, where any program could see it.
    private func save(_ text: String, _ account: String) -> Bool {
        _ = run(["-i"], input: "add-generic-password -U -s \"\(service)\" -a \"\(account)\" -l \"Verso watch\" -w \"\(text)\"\n")
        return find(account) == .text(text)    // the command itself doesn't always say when it failed
    }

    private func remove(_ account: String) -> Bool { [0, 44].contains(run(["delete-generic-password", "-s", service, "-a", account]).status) }

    /// Whether macOS would have to ask for the password first. A dialog out of nowhere is worse than checking a little later.
    ///
    /// Only an old function can tell without asking. It is looked up by name, so nothing breaks should macOS drop it one day.
    static let isLocked: @Sendable () -> Bool = {
        typealias GetStatus = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UInt32>) -> Int32
        guard let function = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainGetStatus") else { return false }
        var status: UInt32 = 0
        return unsafeBitCast(function, to: GetStatus.self)(nil, &status) != 0 || status & 1 == 0
    }

    // MARK: Entries

    /// The command takes lines of up to 4096 letters, so a long secret goes on in further entries: "watch-3-a1", "watch-3-a2"…
    /// The first entry says in which of two sets those are, and how many: "a.2.eyJz…" A new secret is put into the other set and
    /// counts once the first entry is replaced, so it is never half of the old one and half of the new one.
    private static let piece = 2800, most = 20

    private func read(_ watch: Int) -> (found: Found, set: String) {
        let first = find("watch-\(watch)")
        guard case .text(let line) = first else { return (first, "b") }
        let parts = line.split(separator: ".", maxSplits: 2).map(String.init)
        guard parts.count == 3, let count = Int(parts[1]), (0...Self.most).contains(count) else { return (.nothing, "b") }
        var text = parts[2]
        for number in 0..<count {
            let next = find("watch-\(watch)-\(parts[0])\(number + 1)")
            guard case .text(let more) = next else { return (next, parts[0]) }
            text += more
        }
        return (.text(text), parts[0])
    }

    /// Removes the further entries of a set, the last one first. Whatever interrupts that, or a save, the rest still counts up
    /// from 1 and is found the next time.
    private func clear(_ set: String, of watch: Int, after kept: Int = 0) -> Bool {
        var last = kept
        while last < Self.most {
            let status = run(["find-generic-password", "-s", service, "-a", "watch-\(watch)-\(set)\(last + 1)"]).status
            if status == 44 { break }
            guard status == 0 else { return false }
            last += 1
        }
        return (kept..<last).reversed().allSatisfy { remove("watch-\(watch)-\(set)\($0 + 1)") }
    }

    public func headers(for watch: Int, at address: String) -> [String: String]? {
        if let entry = known.withLock({ $0[watch] }) { return entry.headers(at: address) }
        return inTurn(or: nil) {
            let found = read(watch).found
            guard case .text(let text) = found, let entry = Data(base64Encoded: text).flatMap({ try? JSONDecoder().decode(SecretEntry.self, from: $0) }) else {
                // Not there, or not to be made sense of. Not remembered, so the next one asks again.
                return found == .notNow ? nil : [:]
            }
            known.withLock { $0[watch] = entry }
            return entry.headers(at: address)
        }
    }

    @discardableResult
    public func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool {
        write(headers, for: watch, at: address, replacing: nil)
    }

    public func entry(for watch: Int) -> SecretEntry?? {
        inTurn(or: nil) {
            let found = read(watch).found
            guard case .text(let text) = found else { return found == .notNow ? nil : .some(nil) }
            return .some(Data(base64Encoded: text).flatMap { try? JSONDecoder().decode(SecretEntry.self, from: $0) })
        }
    }

    public func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool {
        write(headers, for: watch, at: address, replacing: old)
    }

    private func write(_ headers: [String: String], for watch: Int, at address: String, replacing old: [String: String]?) -> Bool {
        inTurn(or: false) {
            guard !headers.isEmpty else {
                guard old == nil else { return false }
                known.withLock { $0[watch] = nil }
                // The first one first, because the others mean nothing without it.
                return remove("watch-\(watch)") && clear("a", of: watch) && clear("b", of: watch)
            }
            let entry = SecretEntry(headers, at: address), before = read(watch)
            if let old {
                guard !old.isEmpty, case .text(let text) = before.found, let data = Data(base64Encoded: text),
                      let saved = try? JSONDecoder().decode(SecretEntry.self, from: data), saved.headers(at: address) == old else { return false }
            }
            guard before.found != .notNow, let data = try? JSONEncoder().encode(entry) else { return false }
            let letters = Array(data.base64EncodedString()), set = before.set == "a" ? "b" : "a"
            let pieces = stride(from: 0, to: letters.count, by: Self.piece).map { String(letters[$0..<min($0 + Self.piece, letters.count)]) }
            guard pieces.count <= Self.most + 1 else { return false }
            // Until it is clear how this ends, only the Keychain knows.
            known.withLock { $0[watch] = nil }
            for number in 1..<max(pieces.count, 1) { guard save(pieces[number], "watch-\(watch)-\(set)\(number)") else { return false } }
            guard save("\(set).\(pieces.count - 1).\(pieces[0])", "watch-\(watch)") else { return false }
            known.withLock { $0[watch] = entry }
            // Tidying up. Should that not work out, the next save or removal does it.
            _ = clear(before.set, of: watch) && clear(set, of: watch, after: pieces.count - 1)
            return true
        }
    }
}

/// Forgets everything on exit. For tests and demos.
public final class MemorySecrets: Secrets, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int: SecretEntry] = [:]
    public init() {}
    public func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool {
        lock.withLock {
            guard !old.isEmpty, !headers.isEmpty, values[watch]?.headers(at: address) == old else { return false }
            values[watch] = SecretEntry(headers, at: address)
            return true
        }
    }
    public func headers(for watch: Int, at address: String) -> [String: String]? { lock.withLock { values[watch]?.headers(at: address) ?? [:] } }
    public func entry(for watch: Int) -> SecretEntry?? { lock.withLock { .some(values[watch]) } }
    @discardableResult
    public func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool {
        lock.withLock { values[watch] = headers.isEmpty ? nil : SecretEntry(headers, at: address) }
        return true
    }
}
