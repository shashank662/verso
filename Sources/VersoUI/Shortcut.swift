import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A key combination that works in every app.
struct Shortcut: Codable, Hashable {
    var keyCode: UInt32
    /// NSEvent.ModifierFlags, reduced to the four that matter.
    var modifiers: UInt

    enum Action: String, CaseIterable {
        case capture, voice, panel, ask, clipboard, doing
        var title: String {
            switch self {
            case .capture: "Write something down"
            case .voice: "Start or stop a voice note"
            case .panel: "Open or close Verso"
            case .ask: "Ask an assistant"
            case .clipboard: "Open the clipboard"
            case .doing: "Add, edit or tick off something"
            }
        }
    }

    // Control-Option-Command is free in macOS, IntelliJ and VS Code. Control-Option alone is not.
    static let standard: [String: Shortcut] = {
        let all = NSEvent.ModifierFlags([.control, .option, .command]).rawValue
        return [Action.capture.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: all),
                Action.voice.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: all),
                Action.doing.rawValue: Shortcut(keyCode: UInt32(kVK_Space), modifiers: NSEvent.ModifierFlags.option.rawValue),
                Action.panel.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: all),
                Action.ask.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: all),
                Action.clipboard.rawValue: Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: NSEvent.ModifierFlags([.shift, .command]).rawValue)]
    }()

    init(keyCode: UInt32, modifiers: UInt) { (self.keyCode, self.modifiers) = (keyCode, modifiers) }

    /// Option types characters on many keyboards, so it takes one more key. With the space bar it only makes a space that looks the same.
    /// Only new choices have to follow this rule.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
        guard !flags.isDisjoint(with: [.control, .command]) || flags.contains(.option) && event.keyCode == UInt16(kVK_Space) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: flags.rawValue)
    }

    private var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var result = 0
        if flags.contains(.command) { result |= cmdKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.shift) { result |= shiftKey }
        return UInt32(result)
    }

    var label: String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + keyName
    }

    private var keyName: String {
        let named: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
                                    kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
                                    kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = named[Int(keyCode)] { return name }
        // Ask the current keyboard layout, so the label matches the key cap.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = layout.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, characters.count, &length, &characters)
        }
        return status == noErr && length > 0 ? String(utf16CodeUnits: characters, count: length).uppercased() : "?"
    }
}

/// Registers global shortcuts with the system. Needs no accessibility permission, and never sees other keystrokes.
@MainActor
final class Hotkeys {
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var actions: [UInt32: Shortcut.Action] = [:]
    var onPress: (Shortcut.Action) -> Void = { _ in }

    /// Replaces all shortcuts. Returns the ones the system refused.
    func register(_ shortcuts: [String: Shortcut]) -> Set<Shortcut.Action> {
        clear()
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                guard let context, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                     MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
                let number = id.id
                let keys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { if let action = keys.actions[number] { keys.onPress(action) } }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var refused: Set<Shortcut.Action> = []
        for (number, action) in Shortcut.Action.allCases.enumerated() {
            guard let shortcut = shortcuts[action.rawValue] else { continue }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x5652_534F), id: UInt32(number))    // "VRSO"
            if RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                references.append(reference)
                actions[UInt32(number)] = action
            } else { refused.insert(action) }
        }
        return refused
    }

    func clear() {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        actions = [:]
    }
}

extension AppModel {
    func shortcutIsActive(_ action: Shortcut.Action) -> Bool {
        uses(action) && (action != .clipboard || notebook.options.enabled && notebook.watch.state == .watching)
    }

    private func clash(_ shortcut: Shortcut, for action: Shortcut.Action) -> String? {
        guard let other = Shortcut.Action.allCases.first(where: { $0 != action && shortcutIsActive($0) && prefs.shortcuts[$0.rawValue] == shortcut }) else { return nil }
        return "Already used for “\(other.title)”. Choose other keys."
    }

    func shortcutNote(for action: Shortcut.Action) -> String? {
        if recordingShortcut == action { return shortcutHint }
        guard let shortcut = prefs.shortcuts[action.rawValue] else { return nil }
        guard refusedShortcuts.contains(action) else {
            if action == .clipboard && shortcut == Shortcut.standard[action.rawValue] {
                return "Replaces ⇧⌘V for plain paste in other apps while keeping copies."
            }
            return nil
        }
        return clash(shortcut, for: action) ?? "Unavailable. Try another shortcut."
    }

    /// One monitor for the whole panel. Switching fields changes only where the next key goes.
    func listen(for action: Shortcut.Action) {
        if recordingShortcut == action { stopRecordingShortcut(); return }
        recordingShortcut = action
        shortcutHint = nil
        // Clicking a button leaves the keyboard in the field it was in, such as the search in Settings. A click back there has to
        // be a change, so that it ends this.
        Keyboard.rest()
        shortcutRest = Set(NSApp.windows.compactMap { $0.firstResponder.map(ObjectIdentifier.init) })
        guard shortcutMonitor == nil else { return }
        actions.recordShortcut(true)
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = recordingShortcut else { return event }
            // Somebody is in a field again, for words or for a time. What is typed there never becomes a shortcut for every app.
            if let keyboard = event.window?.firstResponder, keyboard is NSTextView || keyboard !== event.window && !shortcutRest.contains(ObjectIdentifier(keyboard)) { stopRecordingShortcut(); return event }
            // Nor do the keys that every app has, or Verso itself: somebody has changed their mind.
            if event.modifierFlags.intersection([.control, .option, .command, .shift]) == .command {
                // With Russian letters, for example, only one of the two is a Latin one.
                let letters = [event.characters, event.charactersIgnoringModifiers].compactMap { $0?.lowercased() }
                if showsSettings, letters.contains("f") {
                    stopRecordingShortcut()
                    settingsFocus += 1
                    return nil
                }
                // French digits need Shift, but their keys are the same.
                let isDigit = [18, 19, 20, 21, 22, 23, 25, 26, 28, 29].contains(event.keyCode)
                if isDigit || letters.contains(where: { $0.count == 1 && "acfhmnqvwxz,0123456789".contains($0) }) { stopRecordingShortcut(); return event }
            }
            if event.keyCode == UInt16(kVK_Escape) { stopRecordingShortcut(); return nil }
            guard let pressed = Shortcut(event) else { shortcutHint = "Include Control (⌃) or Command (⌘)."; return nil }
            if let conflict = clash(pressed, for: action) { shortcutHint = conflict; return nil }
            // Reusing a freed combination transfers it. Re-enabling its old action must not take it back.
            var keys = prefs.shortcuts.filter { $0.value != pressed }
            keys[action.rawValue] = pressed
            prefs.shortcuts = keys
            stopRecordingShortcut()
            return nil
        }
    }

    func stopRecordingShortcut() {
        guard recordingShortcut != nil else { return }
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        shortcutMonitor = nil
        recordingShortcut = nil
        shortcutHint = nil
        actions.recordShortcut(false)
    }
}

struct ShortcutField: View {
    let model: AppModel
    let action: Shortcut.Action

    var body: some View {
        let shortcut = model.prefs.shortcuts[action.rawValue], isRecording = model.recordingShortcut == action
        HStack(spacing: 6) {
            Button { model.listen(for: action) } label: {
                Text(isRecording ? "Press keys…" : shortcut?.label ?? "None").font(isRecording ? Theme.small : .system(size: 13, weight: .medium)).frame(minWidth: 74)
            }
            .buttonStyle(QuietButtonStyle())
            IconButton(symbol: "xmark", name: "Remove shortcut", size: 22) {
                model.stopRecordingShortcut()
                model.prefs.shortcuts[action.rawValue] = nil
            }.opacity(shortcut == nil ? 0 : 1).disabled(shortcut == nil)
        }
        .onDisappear { if model.recordingShortcut == action { model.stopRecordingShortcut() } }
    }
}
