import AppKit
import VersoCore

/// What happens at the start of an encrypted Verso, before anything is opened.
@MainActor
enum Unlocking {
    /// Returns once the folder is open with its key. Quits if somebody would rather not.
    static func run(_ home: Home) async {
        var problem: (any Error)?
        while true {
            if let failed = problem {
                guard ask(home, failed) else { return }
            }
            do {
                guard try Vault.state(home) != .off, !Vault.isOpen(home) else { return }
                NSApp.activate()
                try await away { try Vault.unlock(home) }
                return
            } catch let error as DatabaseError where !Vault.isOpen(home) {
                // Not a matter of keys. Opening it says what is wrong.
                _ = error
                return
            } catch { problem = error }
        }
    }

    /// macOS keeps the asking thread waiting until somebody has put a finger on the sensor.
    static func away(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result(catching: work)) }
        }
    }

    static func words(for problem: any Error) -> (title: String, text: String) {
        switch problem as? Vault.Problem {
        case .needsCode, .unavailable: ("Verso needs your recovery code", "This Mac’s security chip can’t open your data. The recovery code still can.")
        case .wrongCode: ("That code doesn’t fit", "Check it letter by letter and try again.")
        case .newer: ("Update Verso to open your data", "A newer version of Verso encrypted it.")
        case .cancelled, nil: ("Verso is locked", "Your data is encrypted. Unlock it with Touch ID or your password.")
        }
    }

    /// Returns false when there is nothing left to unlock.
    private static func ask(_ home: Home, _ problem: any Error) -> Bool {
        let words = words(for: problem), alert = NSAlert(), canForget = Vault.canForget(home)
        (alert.messageText, alert.informativeText) = words
        let isNewer = problem as? Vault.Problem == .newer
        let needsCode = [.needsCode, .unavailable, .wrongCode].contains(problem as? Vault.Problem)
        var actions: [() -> Bool] = []
        func add(_ title: String, _ action: @escaping () -> Bool) { alert.addButton(withTitle: title); actions.append(action) }
        func enterCode() -> Bool {
            guard let text = code() else { return true }
            guard let code = RecoveryCode(text) else { return ask(home, Vault.Problem.wrongCode) }
            do { try Vault.unlock(home, with: code); return false } catch { return ask(home, error) }
        }
        if !isNewer {
            if !needsCode { add("Unlock") { true } }
            // Nothing has been encrypted yet, so nobody has to unlock anything.
            if canForget { add("Don’t encrypt") { do { try Vault.forget(home); return false } catch { return true } } }
            else { add("Use recovery code…", enterCode) }
        }
        add("Quit") { exit(0) }
        NSApp.activate()
        let answer = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return actions.indices.contains(answer) ? actions[answer]() : true
    }

    private static func code() -> String? {
        let alert = NSAlert(), field = NSTextField(frame: CGRect(x: 0, y: 0, width: 300, height: 66))
        alert.messageText = "Enter your recovery code"
        alert.informativeText = "Dashes and capital letters don’t matter."
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        alert.accessoryView = field
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Go back")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
