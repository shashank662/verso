import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

/// The first read waits until something has changed. Another one would give out different codes.
private final class SlowCodes: Secrets, PhoneLine {
    func entry(for watch: Int) -> SecretEntry?? { nil }
    let first = PhoneAccess(user: String(repeating: "u", count: 30), token: String(repeating: "t", count: 30), key: PhoneAccess.newKey())!
    let gate = DispatchSemaphore(value: 0)
    private let count = Mutex(0)
    private let sent = Mutex<[(String, PhoneAccess)]>([])
    var reads: Int { count.withLock { $0 } }
    var titles: [String] { sent.withLock { $0.map(\.0) } }
    var usedFirst: Bool { sent.withLock { $0.first?.1 == first } }

    func headers(for watch: Int, at address: String) -> [String: String]? {
        guard !Thread.isMainThread else { Issue.record("The Keychain was read on the main thread"); return nil }
        let number = count.withLock { $0 += 1; return $0 }
        if number == 1 { gate.wait() }    // each test lets go in defer, even if it fails
        return ["user": first.user, "token": first.token, "key": number == 1 ? first.key : PhoneAccess.newKey()]
    }

    func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
    func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { true }
    func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
        sent.withLock { $0.append((message.title, access)) }
        return .delivered
    }
}

@MainActor @Suite("While the Keychain takes its time", .serialized)
struct PhoneTests {
    enum Change: CaseIterable { case work, back, read, closed, edited, sleep, wake, quit, disconnect }

    /// The lid closes before the codes are there. When they come, hours may have passed, and work may have begun.
    @Test func codesThatComeTooLateForTheLid() async throws {
        let codes = SlowCodes()
        var memory: String?
        let phone = PhoneDesk(line: codes, secrets: codes, saved: { $0 == "phone.on" ? "1" : nil }, save: { if $0 == "phone.memory" { memory = $1 } })
        defer { codes.gate.signal(); phone.stop() }
        func quiet() async throws { for _ in 0..<200 where phone.isSending { try await Task.sleep(for: .milliseconds(5)) } }
        phone.words = { _ in PhoneMessage(title: "Before sleep") }
        phone.isHere = { true }
        (phone.lastMinute, phone.wakePause) = (0.05, 0)
        phone.offer(.init(alert: 1), date: .now)
        phone.sleep()
        // One of the short moments in which macOS wakes up by itself
        codes.gate.signal()
        try await quiet()
        #expect(codes.reads == 1 && codes.titles.isEmpty && memory?.contains(#""told":[]"#) == true, "it goes on waiting")
        phone.isHere = { false }
        phone.words = { _ in nil }
        phone.wake()
        try await quiet()
        #expect(codes.titles.isEmpty, "private things don’t go during work")
        phone.words = { _ in PhoneMessage(title: "After work") }
        phone.look()
        try await quiet()
        #expect(codes.titles == ["After work"] && memory?.contains(#""waiting":[]"#) == true)
    }

    @Test(arguments: Change.allCases) func beforeItLeaves(_ change: Change) async throws {
        let codes = SlowCodes()
        var memory: String?
        let phone = PhoneDesk(line: codes, secrets: codes, saved: { $0 == "phone.on" ? "1" : nil }, save: { if $0 == "phone.memory" { memory = $1 } })
        defer { codes.gate.signal(); phone.stop() }
        phone.isHere = { true }
        phone.words = { _ in PhoneMessage(title: "Private") }
        phone.offer(.init(alert: 1), date: .now)
        phone.look()
        #expect(codes.reads == 0)
        phone.isHere = { false }
        phone.look()
        for _ in 0..<200 where codes.reads == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try #require(codes.reads == 1)
        let waiting = memory
        #expect(waiting?.contains(#""told":[]"#) == true)
        for _ in 0..<10 { phone.look() }
        switch change {
        case .work: phone.words = { _ in nil }
        case .back: phone.isHere = { true }
        case .read: phone.isOpen = { _ in false }
        case .closed: phone.settle { _ in true }
        case .edited: phone.words = { _ in PhoneMessage(title: "Edited") }
        case .sleep:
            phone.words = { _ in PhoneMessage(title: "Edited") }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { codes.gate.signal() }
            phone.sleep()
            #expect(codes.titles == ["Edited"])
        case .wake: phone.wake()
        case .quit: phone.lastMinute = 0.01; phone.stop()
        case .disconnect: phone.disconnect()
        }
        codes.gate.signal()
        for _ in 0..<200 where phone.isSending || phone.isBusy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!phone.isSending && codes.reads == (change == .disconnect ? 2 : 1), "once for each message, and once more to be able to take it back")
        if change == .edited || change == .sleep {
            #expect(codes.titles == ["Edited"] && codes.usedFirst)
            #expect(memory?.contains(#""waiting":[]"#) == true)
        } else {
            #expect(codes.titles.isEmpty)
            if change == .read || change == .closed { #expect(memory?.contains(#""waiting":[]"#) == true) }
            else { #expect(memory == waiting) }
        }
        if change == .back || change == .wake { #expect(phone.nextLook != nil) }
        if change == .disconnect { #expect(!phone.isOn) }
    }
}
