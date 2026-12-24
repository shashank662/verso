import Foundation
import Synchronization
import Testing
@testable import VersoCore
@testable import VersoUI

/// The first read waits until something has changed. Another one would give out different codes.
private final class SlowCodes: Secrets, PhoneLine {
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

    func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { true }
    func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
        sent.withLock { $0.append((message.title, access)) }
        return .delivered
    }
}

@MainActor @Suite("While the Keychain takes its time", .serialized)
struct PhoneTests {
    enum Change: CaseIterable { case work, back, read, closed, edited, sleep, wake, quit, disconnect }

    @Test func aReadCanOutlastTheLidClosing() async throws {
        let codes = SlowCodes()
        let phone = PhoneDesk(line: codes, secrets: codes, saved: { $0 == "phone.on" ? "1" : nil }, save: { _, _ in })
        defer { codes.gate.signal(); phone.stop() }
        phone.words = { _ in PhoneMessage(title: "Before sleep") }
        phone.isHere = { true }
        phone.lastMinute = 0.05
        phone.offer(.init(alert: 1), date: .now)
        phone.sleep()
        for _ in 0..<200 where codes.reads == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try #require(codes.reads == 1)
        phone.wake()
        phone.disconnect()
        try await Task.sleep(for: .milliseconds(50))
        #expect(codes.reads == 1 && phone.isOn)
        codes.gate.signal()
        for _ in 0..<200 where phone.isSending || phone.isOn { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!phone.isOn && codes.reads == 1 && codes.titles == ["Before sleep"])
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
        #expect(!phone.isSending && codes.reads == 1)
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
