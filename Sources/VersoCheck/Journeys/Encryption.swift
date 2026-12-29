import AppKit
import CryptoKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Turning it on, starting again, and turning it off, with a chip that doesn’t ask for a finger.
    static func encryption() async throws {
        let (controller, hands) = try await open(.ideas)
        defer { finish(controller) }
        let model = controller.model, home = model.store.home
        let shared = SymmetricKey(size: .bits256)
        model.chip = Vault.Chip(make: { (Data("chip".utf8), Data("capsule".utf8), shared) }, open: { _, _ in shared })
        var restarts = 0
        model.actions.restart = { restarts += 1 }
        model.store.addIdea("a very private idea")
        expect(try! Vault.state(home) == .off, "off to begin with")

        await hands.key(",", code: 43, .command)
        await eventually("⌘, opens settings") { model.showsSettings }
        await pause(250)
        await hands.click("Set up…", role: "AXButton")
        expect(await hands.sees("Keep this recovery code outside this Mac"), "the code comes with what it is for")
        await eventually("in full, without scrolling") { !shown("Recovery code: ", hands).isEmpty }
        let label = shown("Recovery code: ", hands)
        let code = RecoveryCode(label)
        expect(code != nil, "and is shown in full", "\(label.count) letters")
        await hands.click("Copy code", role: "AXButton")
        let board = model.notebook.board
        expect(board.string(forType: .string).flatMap(RecoveryCode.init) == code, "it can be copied")
        expect(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true, "and clipboard managers are told to leave it out")
        model.takeBackCopy()
        expect(board.string(forType: .string) == nil, "and it goes when Verso quits")
        await hands.click("Cancel", role: "AXButton")
        expect(restarts == 0 && (try! Vault.state(home)) == .off, "cancelling changes nothing")

        await hands.click("Set up…", role: "AXButton")
        await pause(150)
        let second = shown("Recovery code: ", hands)
        expect(!second.isEmpty && second != label, "every attempt gets a code of its own")
        await hands.click("I’ve saved it. Encrypt and restart", role: "AXButton")
        await eventually("it restarts") { restarts == 1 }
        expect((try! Vault.state(home)) == .on && Vault.canForget(home), "nothing is encrypted before the next start")
        expect(await hands.sees("Verso encrypts everything the next time it starts."), "it says what is going to happen")
        await hands.click("Don’t encrypt", role: "AXButton")
        await eventually("it can be called off until then") { (try! Vault.state(home)) == .off }
        await hands.click("Set up…", role: "AXButton")
        await hands.click("I’ve saved it. Encrypt and restart", role: "AXButton")
        await eventually("and set up again") { restarts == 2 && (try! Vault.state(home)) == .on }
        controller.stop()
        model.store.db.close()

        try Vault.unlock(home, chip: model.chip)
        try Vault.settle(home)
        expect(try! !Data(contentsOf: home.database).contains("a very private idea"), "then the file can’t be read any more")
        let store = try Store(home: home)
        expect(store.ideas.contains { $0.body == "a very private idea" } && store.recoveryNote == nil, "but Verso can")
        store.db.close()
        try Vault.turnOff(home)
        try Vault.settle(home)
        expect(!Vault.isOpen(home) && (try! Vault.state(home)) == .off, "and off again")
        let last = try Store(home: home)
        expect(last.ideas.contains { $0.body == "a very private idea" }, "with everything still there")
    }
}

/// What the card shows, however macOS hands it over.
@MainActor func shown(_ name: String, _ hands: Hands) -> String {
    for thing in hands.things() where hands.window.frame.contains(thing.frame) {
        for text in [thing.label, thing.value] {
            let words = text.replacing(name, with: "")
            if RecoveryCode(words) != nil { return words }
        }
    }
    return ""
}

extension Data {
    func contains(_ text: String) -> Bool { range(of: Data(text.utf8)) != nil }
}
