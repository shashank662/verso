import AppKit
import Carbon.HIToolbox
import VersoCore

/// A PID can be reused. A new instance of the same application isn't where the user was typing.
struct PasteTarget: Equatable {
    let pid: pid_t
    var launched: Date?
}

@MainActor
struct Paster {
    var front: () -> PasteTarget? = { nil }
    var secure: () -> Bool = { true }
    var permitted: () -> Bool = { false }
    var modifiersHeld: () -> Bool = { false }
    var wait: () async -> Void = { try? await Task.sleep(for: .milliseconds(12)) }
    var key: () -> CGKeyCode? = { nil }
    var post: (pid_t, CGKeyCode) -> Bool = { _, _ in false }
    var request: () -> Void = {}
    var settings: () -> Void = {}

    static var system: Self {
        Self(front: destination, secure: { IsSecureEventInputEnabled() }, permitted: {
            // macOS 26 gates posting separately. Preflight checks precisely that right without prompting.
            CGPreflightPostEventAccess()
        }, modifiersHeld: {
            !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: [.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn])
        }, key: { commandV() }, post: { pid, key in
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
            down.flags = .maskCommand
            up.flags = .maskCommand
            // Some apps miss process-targeted events. Recheck after allocating both session events.
            guard destination()?.pid == pid else { return false }
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
            return true
        }, request: { _ = CGRequestPostEventAccess() }, settings: {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        })
    }

    private static func destination() -> PasteTarget? {
        guard NSApp.keyWindow == nil, let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
              app.bundleIdentifier != "local.verso", app.processIdentifier != getpid() else { return nil }
        return PasteTarget(pid: app.processIdentifier, launched: app.launchDate)
    }

    static func findV(_ translate: (CGKeyCode) -> String) -> CGKeyCode? {
        (0..<128).first { translate($0).lowercased() == "v" }
    }

    private static func commandV() -> CGKeyCode? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        // Some Dvorak layouts switch back to QWERTY while Command is down.
        return layout.withUnsafeBytes { bytes in
            findV { code in
                var dead: UInt32 = 0, length = 0, letters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDown),
                    UInt32(cmdKey >> 8), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead,
                    letters.count, &length, &letters)
                return status == noErr && length == 1 ? String(utf16CodeUnits: letters, count: length) : ""
            }
        }
    }

    enum Outcome: Equatable {
        case pasted, permission, stopped(String), cancelled
    }

    /// Only called after closing the panel. Never reactivate an app or retry a post.
    /// `anywhere` is for a pin somebody picks: it may go into a password field as well. An ordinary copy never does.
    func paste(into target: PasteTarget?, anywhere: Bool = false, current: () -> Bool) async -> Outcome {
        guard let target, target.pid > 0, target.pid != getpid() else { return .stopped("Copied. Switch to your app and press ⌘V.") }
        let changed = Outcome.stopped("Copied. The front app changed. Press ⌘V where you want it.")
        let protected = Outcome.stopped("Copied. Secure input is on. Press ⌘V to paste.")
        guard front() == target else { return changed }
        guard anywhere || !secure() else { return protected }
        guard permitted() else { return .permission }
        for _ in 0..<65 {
            guard !Task.isCancelled, current() else { return .cancelled }
            guard front() == target else { return changed }
            guard anywhere || !secure() else { return protected }
            if !modifiersHeld() {
                guard let code = key() else { return .stopped("Copied. Press ⌘V with your keyboard layout.") }
                guard !Task.isCancelled, current() else { return .cancelled }
                guard front() == target else { return changed }
                guard anywhere || !secure() else { return protected }
                guard permitted() else { return .permission }
                if !modifiersHeld() {
                    guard front() == target else { return changed }
                    guard anywhere || !secure() else { return protected }
                    return post(target.pid, code) ? .pasted : .stopped("Copied. Press ⌘V to paste.")
                }
            }
            await wait()
        }
        return .stopped("Copied. Release the keys and press ⌘V.")
    }
}
