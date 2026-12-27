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
                guard await question(home, failed) else { return }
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

    /// A question that stands in the way of the main queue would also keep a request to quit waiting.
    private static func question(_ home: Home, _ problem: any Error) async -> Bool {
        await withCheckedContinuation { done in
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { done.resume(returning: ask(home, problem)) } }
        }
    }

    static func words(converting problem: any Error) -> (title: String, text: String) {
        guard let problem = problem as? Vault.Unfinished else {
            let isDamaged = (problem as? DatabaseError)?.isCorruption == true
            return ("Your data isn’t encrypted yet", isDamaged ? "The database was damaged, and Verso repairs that first. Restart it to go on." : "Check the space on your Mac and restart Verso to try again.")
        }
        func list(_ names: [String]) -> String { names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "") }
        var text: [String] = []
        if !problem.waiting.isEmpty { text.append("Still to do: \(list(problem.waiting)). Check the space on your Mac and restart Verso.") }
        if !problem.damaged.isEmpty { text.append("These don’t open with your code, because they are damaged or from another code: \(list(problem.damaged)).") }
        return (problem.waiting.isEmpty ? "Some files stayed encrypted" : "Some files couldn’t be converted", text.joined(separator: " "))
    }

    static func words(for problem: any Error, canForget: Bool = false) -> (title: String, text: String) {
        // Nothing has been encrypted yet, so there is nothing to be locked out of.
        if canForget {
            let isPossible = problem as? Vault.Problem == .cancelled
            return ("Encrypt your data now?", (isPossible ? "Verso needs Touch ID or your password first." : "This takes a login password and Apple’s security chip.") + " Nothing has been encrypted yet.")
        }
        if !(problem is Vault.Problem) { return ("Verso can’t read its lock", "Check that you may open the file lock.json in its folder. Nothing has been changed.") }
        return switch problem as? Vault.Problem {
        case .needsCode, .unavailable: ("Verso needs your recovery code", "This Mac’s security chip can’t open your data. The recovery code still can.")
        case .wrongCode: ("That code doesn’t fit", "Check it letter by letter and try again.")
        case .newer: ("Update Verso to open your data", "A newer version of Verso encrypted it.")
        case .cancelled, .inUse, nil: ("Verso is locked", "Your data is encrypted. Unlock it with Touch ID or your password.")
        }
    }

    /// Returns false when there is nothing left to unlock.
    private static func ask(_ home: Home, _ problem: any Error) -> Bool {
        let canForget = Vault.canForget(home), words = words(for: problem, canForget: canForget), alert = NSAlert()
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
        if !(problem is Vault.Problem) {
            add("Try again") { true }
            add("Show Folder") { NSWorkspace.shared.open(home.root); return true }
        } else if !isNewer {
            if !needsCode || canForget { add(canForget ? "Encrypt" : "Unlock") { true } }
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
        field.setAccessibilityLabel("Recovery code")
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        alert.accessoryView = field
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Go back")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
