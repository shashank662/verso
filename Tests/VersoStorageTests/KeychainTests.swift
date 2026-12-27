import Foundation
import Synchronization
import Testing
@testable import VersoCore

/// Does what macOS's `security` command does, only in memory, and can break off at any point.
private final class PretendKeychain: @unchecked Sendable {
    enum Trouble: CaseIterable {
        /// From there on nothing happens any more, as if the app was gone.
        case over
        /// The same, but the last step still took place. Nobody heard back, though.
        case lastWord
        /// One answer gets lost, and after that everything works again.
        case hiccup
    }

    static let failed = Shell.Output(status: -1, out: "", err: "", timedOut: true)
    private(set) var items: [String: String] = [:]
    private var steps = 0, trouble: (after: Int, kind: Trouble)?
    private(set) var wasInTrouble = false

    /// As after a restart: nothing in memory.
    func open() -> KeychainSecrets { KeychainSecrets(service: "x", isLocked: { false }) { arguments, input, _ in self.call(arguments, input) } }

    func expect(_ kind: Trouble?, after count: Int = 0) { (steps, wasInTrouble, trouble) = (0, false, kind.map { (count, $0) }) }

    func call(_ arguments: [String], _ input: String?) -> Shell.Output {
        defer { steps += 1 }
        guard let trouble, steps >= trouble.after else { return really(arguments, input) }
        let isFirst = steps == trouble.after
        wasInTrouble = true
        switch trouble.kind {
        case .over: return Self.failed
        case .lastWord: if isFirst { _ = really(arguments, input) }; return Self.failed
        case .hiccup: let answer = really(arguments, input); return isFirst ? Self.failed : answer
        }
    }

    private func really(_ arguments: [String], _ input: String?) -> Shell.Output {
        func answer(_ status: Int32, _ out: String = "") -> Shell.Output { .init(status: status, out: out, err: "", timedOut: false) }
        if arguments == ["-i"], let line = input {
            #expect(line.utf8.count < 4096 && line.hasPrefix("add-generic-password -U ") && line.hasSuffix("\n"), "one line, and not too long")
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)    // -s "service" -a "account" -l "label" -w "text"
            guard parts.count == 9, parts[1] == "x" else { Issue.record("an unexpected line"); return answer(1) }
            items[String(parts[3])] = String(parts[7])
            return answer(0)
        }
        let account = arguments[4]
        guard Array(arguments[1...3]) == ["-s", "x", "-a"], let text = items[account] else { return answer(44) }
        switch arguments[0] {
        case "find-generic-password": return answer(0, arguments.last == "-w" ? text : "attributes")
        case "delete-generic-password": items[account] = nil; return answer(0)
        default: Issue.record("an unexpected command"); return answer(2)
        }
    }
}

@Suite("Keychain steps")
struct KeychainStepTests {
    @Test func replaceOnlyTheEntryThatWasRefused() {
        let keychain = PretendKeychain(), app = keychain.open()
        let old = GitHub.headers("gho_old"), next = GitHub.headers("ghu_new")
        #expect(app.set(old, for: 1, at: "a.test"))
        #expect(!app.replace(old, with: next, for: 1, at: "b.test"))
        #expect(app.replace(old, with: next, for: 1, at: "a.test"))
        #expect(!app.replace(old, with: old, for: 1, at: "a.test"))
        #expect(keychain.open().headers(for: 1, at: "a.test") == next)
        #expect(app.set([:], for: 1, at: "a.test"))
        #expect(!app.replace(next, with: old, for: 1, at: "a.test") && keychain.items.isEmpty)
    }

    /// Whatever step turns out to be the last: it is the old secret or the new one, never a mix of both, and the next time
    /// nothing is left over.
    @Test(arguments: PretendKeychain.Trouble.allCases)
    fileprivate func everyStepCanBeTheLast(_ trouble: PretendKeychain.Trouble) {
        func long(_ word: String, _ count: Int) -> [String: String] { ["Cookie": String(repeating: "\(word)=0123456789;", count: count)] }
        let secrets = [[:], ["A": "one"], ["B": "two"], long("three", 300), long("four", 650)]
        var tried = 0
        for old in secrets { for new in secrets where old != new {
            for count in 0... {
                let keychain = PretendKeychain()
                #expect(keychain.open().set(old, for: 3, at: "x.com"))
                let app = keychain.open()
                if count % 2 == 0 { #expect(app.headers(for: 3, at: "x.com") == old) }    // known already, or not yet
                keychain.expect(trouble, after: count)
                let worked = app.set(new, for: 3, at: "x.com"), wasInTrouble = keychain.wasInTrouble
                keychain.expect(nil)
                let found = keychain.open().headers(for: 3, at: "x.com")
                #expect(found == old || found == new, "after \(count) steps from \(old.values.first?.count ?? 0) to \(new.values.first?.count ?? 0) letters")
                #expect(!worked || found == new, "what is said to be saved is saved")
                #expect(app.headers(for: 3, at: "x.com") == found, "the app itself knows how it ended")
                #expect(app.headers(for: 3, at: "y.com") == [:])
                // The next save or removal puts everything in order, whatever was left behind.
                if count % 3 == 0 { #expect(app.set([:], for: 3, at: "x.com") && keychain.items.isEmpty) } else {
                    #expect(app.set(["C": "next"], for: 3, at: "x.com") && Array(keychain.items.keys) == ["watch-3"] && keychain.open().headers(for: 3, at: "x.com") == ["C": "next"])
                }
                tried += 1
                if !wasInTrouble { #expect(worked && found == new); break }
            }
        } }
        #expect(tried > 200, "\(tried) ways to break off")
    }

    /// Changed by hand, or by something that went very wrong. Then there is no token, and the check says so.
    @Test func whatMakesNoSenseIsNoToken() {
        for (damage, name) in [("", "empty"), ("hello", "words"), ("a.1.AAAA", "a piece that is missing"), ("a.99.AAAA", "too many"), ("a.0.!!!!", "no Base64"), ("a.0.AAAA", "no entry")] {
            let keychain = PretendKeychain(), app = keychain.open()
            _ = keychain.call(["-i"], "add-generic-password -U -s \"x\" -a \"watch-1\" -l \"Verso watch\" -w \"\(damage)\"\n")
            #expect(app.headers(for: 1, at: "x.com") == [:], "\(name)")
            #expect(app.set(["A": "1"], for: 1, at: "x.com") && app.headers(for: 1, at: "x.com") == ["A": "1"], "and a new one takes its place: \(name)")
        }
    }

    @Test func whatIsTooLongIsRefusedAndChangesNothing() {
        let keychain = PretendKeychain(), app = keychain.open()
        #expect(app.set(["A": "1"], for: 1, at: "x.com"))
        #expect(!app.set(["A": String(repeating: "x", count: 60_000)], for: 1, at: "x.com"))
        #expect(app.headers(for: 1, at: "x.com") == ["A": "1"] && keychain.items.count == 1)
    }

    /// The codes for the iPhone live among the watches, under a number that no watch ever has.
    @Test func theIPhoneIsNumberZero() throws {
        let keychain = PretendKeychain(), app = keychain.open(), code = String(repeating: "Ab3", count: 10)
        let access = try #require(PhoneAccess(user: code, token: String(code.reversed()), key: PhoneAccess.newKey()))
        #expect(app.phone == .missing && app.set(["A": "1"], for: 1, at: Pushover.address) && app.setPhone(access))
        #expect(keychain.open().phone == .ready(access) && Set(keychain.items.keys) == ["watch-0", "watch-1"], "still there after a restart")
        #expect(app.setPhone(nil) && keychain.open().phone == .missing && Set(keychain.items.keys) == ["watch-1"], "and gone without a trace")
        let locked = KeychainSecrets(service: "x", isLocked: { true }) { _, _, _ in Issue.record("a locked Keychain is left alone"); return PretendKeychain.failed }
        #expect(locked.phone == .notNow && !locked.setPhone(access))
    }

    /// Should the command ever hang, the app does not hang with it.
    @Test @MainActor func aStuckCommandDoesNotHoldUpTheApp() async throws {
        let keychain = PretendKeychain(), isStuck = Mutex(false)
        let secrets = KeychainSecrets(service: "x", patience: (0.3, 4), isLocked: { false }) { arguments, input, seconds in
            guard isStuck.withLock({ $0 }) else { return keychain.call(arguments, input) }
            Thread.sleep(forTimeInterval: seconds)
            return PretendKeychain.failed
        }
        #expect(secrets.set(["A": "1"], for: 1, at: "x.com"))
        isStuck.withLock { $0 = true }
        let check = Task.detached { secrets.headers(for: 2, at: "x.com") }
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        #expect(secrets.headers(for: 1, at: "x.com") == ["A": "1"])
        #expect(ContinuousClock.now - start < .milliseconds(100 * slowness), "what is known is there at once")
        #expect(secrets.headers(for: 3, at: "x.com") == nil && !secrets.set(["A": "2"], for: 1, at: "x.com"))
        #expect(ContinuousClock.now - start < .seconds(2 * slowness), "and everything else gives up soon")
        #expect(await check.value == nil)
        isStuck.withLock { $0 = false }
        #expect(secrets.headers(for: 1, at: "x.com") == ["A": "1"] && secrets.headers(for: 3, at: "x.com") == [:], "nothing was changed, and it all works again")
    }
}

/// The real Keychain, with entries that are only there for a moment.
@Suite("Keychain", .serialized)
struct KeychainTests {
    private let service = "verso-test-\(UUID().uuidString.prefix(8))"
    private func isThere(_ account: String) -> Bool { Shell.call("/usr/bin/security", ["find-generic-password", "-s", service, "-a", account]).status == 0 }
    /// What a restart sees, or another build of the app: nothing in memory.
    private func later(_ watch: Int, _ address: String) -> [String: String]? { KeychainSecrets(service: service).headers(for: watch, at: address) }

    @Test func keepsWhatItIsGiven() throws {
        let secrets = KeychainSecrets(service: service)
        defer { secrets.set([:], for: 1, at: "x.com") }
        #expect(secrets.headers(for: 1, at: "https://a.com") == [:], "nothing yet")
        let odd = ["Authorization": "Bearer a\"b\\c 'd' $e `f` é 😀\n", "X-Two": "1"]
        #expect(secrets.set(odd, for: 1, at: "https://a.com/path"))
        #expect(secrets.headers(for: 1, at: "https://a.com/other") == odd)
        #expect(later(1, "https://a.com") == odd, "still there, and nobody was asked for a password")
        #expect(later(1, "https://a.com.example.org") == [:] && later(1, "http://a.com") == [:], "but only for its own server")
        #expect(secrets.set(["A": "2"], for: 1, at: "https://b.com") && later(1, "https://b.com") == ["A": "2"] && later(1, "https://a.com") == [:], "the new one takes its place")
        #expect(later(2, "https://b.com") == [:], "another watch has its own")
        #expect(secrets.set([:], for: 1, at: "https://b.com") && later(1, "https://b.com") == [:] && !isThere("watch-1"))
        #expect(secrets.set([:], for: 1, at: "https://b.com"), "removing what is not there is fine")
    }

    /// Longer than the command takes in one line.
    @Test func keepsLongOnes() throws {
        let secrets = KeychainSecrets(service: service)
        func long(_ word: String) -> [String: String] { ["Cookie": String(repeating: "\(word)=0123456789;", count: 400)] }
        defer { secrets.set([:], for: 7, at: "x.com") }
        #expect(secrets.set(long("one"), for: 7, at: "x.com") && later(7, "x.com") == long("one"))
        #expect(isThere("watch-7-a1") && isThere("watch-7-a2"), "in several pieces")
        #expect(secrets.set(long("two"), for: 7, at: "x.com") && later(7, "x.com") == long("two"))
        #expect(isThere("watch-7-b1") && !isThere("watch-7-a1") && !isThere("watch-7-a2"), "in the other set, and the old one is gone")
        #expect(secrets.set(["A": "short"], for: 7, at: "x.com") && later(7, "x.com") == ["A": "short"] && !isThere("watch-7-b1"))
        #expect(secrets.set(long("three"), for: 7, at: "x.com") && secrets.set([:], for: 7, at: "x.com"))
        #expect(["watch-7", "watch-7-a1", "watch-7-a2", "watch-7-b1", "watch-7-b2"].allSatisfy { !isThere($0) }, "nothing is left behind")
    }

    /// Without this, macOS would show a password dialog again and again.
    @Test func lockedMeansLater() {
        let locked = Mutex(false)
        let secrets = KeychainSecrets(service: service, isLocked: { locked.withLock { $0 } })
        defer { locked.withLock { $0 = false }; secrets.set([:], for: 1, at: "x.com") }
        #expect(!KeychainSecrets.isLocked(), "the real one is open while somebody is logged in")
        #expect(secrets.set(["A": "1"], for: 1, at: "x.com"))
        locked.withLock { $0 = true }
        #expect(secrets.headers(for: 1, at: "x.com") == ["A": "1"], "what is known already is still known")
        #expect(secrets.headers(for: 2, at: "x.com") == nil && !secrets.set(["A": "2"], for: 1, at: "x.com") && !secrets.set([:], for: 1, at: "x.com"))
        #expect(secrets.headers(for: 1, at: "x.com") == ["A": "1"] && later(1, "x.com") == ["A": "1"], "nothing was changed")
        locked.withLock { $0 = false }
        #expect(secrets.headers(for: 2, at: "x.com") == [:], "and it is asked again once it is open")
    }

    @Test func toolsAreCalledDirectly() {
        #expect(Shell.call("/bin/cat", [], input: "hello\nthere").out == "hello\nthere")
        #expect(Shell.call("/bin/echo", ["a b", "$HOME", "'"]).out == "a b $HOME '")
        #expect(Shell.call("/bin/cat", []).out == "" && Shell.call("/bin/cat", [], input: "").out == "", "no input is the end of it, not a wait")
        // More than the pipes hold, in both directions at once.
        let much = String(repeating: "0123456789", count: 60_000), start = ContinuousClock.now
        #expect(Shell.call("/usr/bin/wc", ["-c"], input: much).out == "600000")
        #expect(Shell.call("/bin/cat", [], input: much).out == String(much.prefix(Shell.maxBytes)))
        #expect(Shell.call("/usr/bin/false", [], input: much).status == 1, "one that ends without listening does no harm")
        #expect(Shell.call("/nowhere/at/all", [], input: much).status == -1)
        #expect(ContinuousClock.now - start < .seconds(5 * slowness))
        let slow = Shell.call("/bin/sleep", ["5"], input: much, timeout: 0.3)
        #expect(slow.timedOut && ContinuousClock.now - start < .seconds(8 * slowness), "and one that never listens is ended in time")
    }
}
