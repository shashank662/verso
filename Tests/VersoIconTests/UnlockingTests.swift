import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

/// What people read when their data doesn’t open. Each has to say what is really the matter.
@MainActor struct UnlockingTests {
    @Test func words() {
        #expect(Unlocking.words(for: Vault.Problem.cancelled).title == "Verso is locked")
        #expect(Unlocking.words(for: Vault.Problem.needsCode).title.contains("recovery code"))
        #expect(Unlocking.words(for: Vault.Problem.cancelled, canForget: true).text.contains("Touch ID"))
        #expect(Unlocking.words(for: Vault.Problem.needsCode, canForget: true).text.contains("login password"))
        #expect(Unlocking.words(for: CocoaError(.fileReadNoPermission)).text.contains("lock.json"))
    }

    @Test func afterConverting() {
        #expect(Unlocking.words(converting: DatabaseError(code: 11, message: "")).text.contains("damaged"))
        #expect(Unlocking.words(converting: DatabaseError(code: 13, message: "")).text.contains("space"))
        let many = Vault.Unfinished(waiting: ["a", "b", "c", "d", "e"], damaged: ["f"])
        #expect(Unlocking.words(converting: many).text == "Still to do: a, b, c and 2 more. Check the space on your Mac and restart Verso. These don’t open with your code, because they are damaged or from another code: f.")
    }

    @Test func aLockNobodyMayReadIsNoLockedVerso() throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "unlocking-\(UUID())", directoryHint: .isDirectory))
        try home.prepare()
        defer { try? FileManager.default.removeItem(at: home.root) }
        let lock = home.root.appending(path: "lock.json")
        try Data("{}".utf8).write(to: lock)
        chmod(lock.path, 0)
        #expect { try Vault.state(home) } throws: { !($0 is Vault.Problem) }
    }
}
