import AppKit
import Synchronization
@testable import VersoCore
@testable import VersoUI

/// Run the real Keychain code against an in-memory security command that can take its time.
private final class WatchKeychain: Sendable {
    private let state = Mutex((entries: [String: String](), main: 0, calls: 0, hold: false, waiting: false))
    private let gate = DispatchSemaphore(value: 0)
    var calls: Int { state.withLock { $0.calls } }
    var onMain: Int { state.withLock { $0.main } }
    var waiting: Bool { state.withLock { $0.waiting } }
    func hold() { state.withLock { $0.hold = true } }
    func release() { gate.signal() }
    func open() -> KeychainSecrets {
        KeychainSecrets(service: "test", isLocked: { false }) { [self] arguments, input, _ in
            let wait = state.withLock { s in
                s.calls += 1
                if Thread.isMainThread { s.main += 1 }
                (s.waiting, s.hold) = (s.hold, false)
                return s.waiting
            }
            if wait {
                _ = gate.wait(timeout: .now() + 5)
                state.withLock { $0.waiting = false }
            }
            return state.withLock { s in
                func out(_ status: Int32, _ text: String = "") -> Shell.Output { .init(status: status, out: text, err: "", timedOut: false) }
                if let input {
                    let parts = input.components(separatedBy: "\"")
                    guard parts.count == 9 else { return out(1) }
                    s.entries[parts[3]] = parts[7]
                    return out(0)
                }
                guard arguments.count >= 5 else { return out(1) }
                let account = arguments[4]
                if arguments.first == "delete-generic-password" { return out(s.entries.removeValue(forKey: account) == nil ? 44 : 0) }
                return s.entries[account].map { out(0, $0) } ?? out(44)
            }
        }
    }
}

extension Drive {
    static func watchKeychain() async throws {
        let keychain = WatchKeychain(), controller = try await makeController(demo: false, secrets: keychain.open())
        defer { finish(controller) }
        let model = controller.model, store = controller.store
        (model.tab, model.isOpen) = (.watch, true)
        var draft = WatchDraft(kind: .site)
        (draft.target, draft.headerText) = ("https://one.example", "Authorization: Bearer one")
        model.edit(draft)
        keychain.hold()
        let start = Task { await model.save(draft) }
        await eventually("the Keychain takes its time") { keychain.waiting }
        expect(!(await model.save(draft)) && store.watches.count == 1, "a second press cannot start another watch")
        model.editingWatch?.name = "New words"
        keychain.release()
        expect(!(await start.value) && model.editingWatch?.name == "New words" && store.watches.isEmpty, "a late save leaves newer typing alone")
        model.edit(draft)
        expect(await model.save(draft), "start watching")
        guard let watch = store.watches.first else { return expect(false, "the watch was saved") }
        var other = WatchDraft(watch, headers: draft.headers)
        other.headerText = "Authorization: Bearer two"
        model.edit(other)
        keychain.hold()
        let replace = Task { await model.save(other) }
        await eventually("the replacement is on its way") { keychain.waiting }
        model.isOpen = false
        keychain.release()
        expect(!(await replace.value) && model.editingWatch == other, "a closed panel keeps the draft")
        expect(await model.headers(of: watch) == draft.headers, "and the old token stays")
        model.isOpen = true
        keychain.hold()
        let retry = Task { await model.save(other) }
        await eventually("the replacement is being saved") { keychain.waiting }
        var state = watch.state
        state.value = "Checked meanwhile"
        store.record(watch.id, state: state, draft: nil)
        keychain.release()
        expect(await retry.value && store.watches.first?.state.value == state.value, "a check during a token change keeps both results")
        guard var changed = store.watches.first else { return expect(false, "the watch is still there") }
        var newer = WatchDraft(changed, headers: other.headers)
        newer.headerText = "Authorization: Bearer three"
        model.edit(newer)
        keychain.hold()
        let conflict = Task { await model.save(newer) }
        await eventually("another replacement is being saved") { keychain.waiting }
        changed.name = "Renamed elsewhere"
        store.updateWatch(changed)
        keychain.release()
        expect(!(await conflict.value) && store.watches.first?.name == changed.name && model.editingWatch == newer, "a new setting wins and the draft stays")
        expect(await model.headers(of: changed) == other.headers, "the token stays with the unchanged connection")
        model.editingWatch = nil
        let before = keychain.calls
        model.delete(watch)
        model.undo()
        expect(before == keychain.calls && store.watches.count == 1, "deletion and Undo need no Keychain")
        guard let back = store.watches.first else { return expect(false, "Undo restored the watch") }
        expect(await model.headers(of: back) == other.headers, "Undo kept the token")
        model.delete(back)
        model.say("Another message")
        await eventually("the token leaves with Undo") { store.deletedWatchTokens(after: 0).isEmpty }
        model.isOpen = false
        model.watchFilter.labels = ["money"]
        await controller.connectGitLab([.init(server: "https://git.example", token: "sample")])
        model.gh.signIns = { [.init(server: "https://github.com", token: "sample")] }
        await controller.connectGitHub()
        expect(store.watches.count == 2 && store.watches.allSatisfy { $0.labels.isEmpty }, "a connection from outside borrows no labels")
        // Reopen the same data with no tokens in memory.
        let later = try await makeController(demo: false, at: store.home, secrets: keychain.open())
        defer { later.stop() }
        guard let forge = later.store.watches.first else { return expect(false, "a saved connection") }
        let editor = later.model
        (editor.tab, editor.isOpen) = (.watch, true)
        keychain.hold()
        let reading = Task { await editor.edit(forge) }
        await eventually("opening waits for the Keychain") { keychain.waiting && editor.openingWatch == forge.id }
        editor.edit(draft)
        keychain.release()
        await reading.value
        expect(editor.editingWatch == draft, "a late read cannot replace a second editor")
        editor.cancelWatch()
        await editor.edit(forge)
        expect(editor.editingWatch?.token == "sample", "the editor opens with the saved token")
        expect(keychain.calls > 0 && keychain.onMain == 0, "no security command ran on the main thread")
    }
}
