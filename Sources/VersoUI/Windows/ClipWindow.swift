import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import VersoCore

enum ClipPosition: String, CaseIterable, Codable {
    case pointer, middle, last

    var title: String {
        switch self {
        case .pointer: "At the pointer"
        case .middle: "Middle of the screen"
        case .last: "Where it was last"
        }
    }

    init(from decoder: Decoder) throws {
        let saved = try decoder.singleValueContainer().decode(String.self)
        switch saved {
        case "At the pointer": self = .pointer
        case "Middle of the screen": self = .middle
        case "Where it was last": self = .last
        default: self = Self(rawValue: saved) ?? .pointer
        }
    }

    /// Room for about fifteen rows, one more than Page Down goes, and for enough of a long line to tell it from the next one.
    static let size = CGSize(width: 440, height: 520)

    func frame(pointer: CGPoint, in screen: CGRect, last: CGPoint?) -> CGRect {
        let size = CGSize(width: min(Self.size.width, screen.width), height: min(Self.size.height, screen.height))
        let middle = CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        let point = CGPoint(x: pointer.x - 24, y: pointer.y - size.height + 23)
        let origin = self == .last ? last ?? middle : self == .pointer ? point : middle
        return CGRect(origin: Placement.clamped(origin, size, screen), size: size)
    }
}

struct ClipRow: Identifiable {
    let id: NotebookHit.ID
    let title, bundleID: String
    let kind: Clip.Kind
    let pinned: Bool
    let files: Int
    func spoken(at index: Int, of count: Int) -> String {
        let type = files > 0 ? "File" : kind == .image ? "Picture" : kind == .link ? "Link" : kind == .code ? "Code" : ""
        return [pinned ? "Pinned" : "", type == label ? "" : type, label, pinKey.isEmpty ? "" : "Command \(pinKey.uppercased())", "\(index + 1) of \(count)"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var pinKey = ""
    var named = false
    var label: String { !named && files > 1 ? "\(files) files" : title.isEmpty ? "Picture" : title.oneLine }

    init(_ clip: Clip) {
        (id, title, bundleID, kind, pinned, files) = (.clip(clip.id), clip.text, clip.bundleID, clip.kind, false, clip.fileCount)
    }

    init(_ pin: NotebookPin) {
        id = .item(pin.id)
        pinned = true
        switch pin {
        case .block(let block):
            pinKey = block.pinKey
            named = !block.pinName.isEmpty
            (title, bundleID, kind, files) = (block.pinName.isEmpty ? block.body : block.pinName, block.bundleID, block.kind, block.fileCount)
        case .page(let page):
            (title, bundleID, kind, files) = (page.title, "", .text, 0)
        }
    }

    init(_ hit: NotebookHit, shortcuts: Store.Shortcuts) {
        if case .item(.block(let id)) = hit.id {
            pinKey = shortcuts.first { $0.value.id == id }?.key ?? ""
        }
        named = hit.named
        (id, title, bundleID, kind, pinned, files) = (hit.id, hit.preview, hit.bundleID, hit.kind, hit.pinned, hit.fileCount)
    }
}

/// Command equivalents reach the window before the Edit menu. Other typing belongs to the field.
final class ClipPanel: FloatingPanel {
    weak var picker: ClipWindow?

    private func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        return picker?.key(Int(event.keyCode), event.charactersIgnoringModifiers?.lowercased() ?? "",
                           event.modifierFlags, repeating: event.isARepeat,
                           commandLetter: event.characters(byApplyingModifiers: .command)?.lowercased()) == true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool { handle(event) || super.performKeyEquivalent(with: event) }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { picker?.command = event.modifierFlags.contains(.command) }
        if event.type == .scrollWheel, event.momentumPhase.isEmpty { picker?.releasePointer() }
        if !handle(event) { super.sendEvent(event) }
    }
}

@MainActor @Observable
final class ClipWindow {
    let desk: NotebookDesk
    var paster: Paster
    /// The keys are on their way to the other app.
    @ObservationIgnored var onPasted: () -> Void = {}
    private let testing: Bool
    private(set) var panel: ClipPanel?
    private(set) var notice: FloatingPanel?
    private var target: PasteTarget?
    /// The window of Verso that somebody was typing in, or has clicked since. What is chosen goes there, and the keyboard goes back.
    private weak var own: FloatingPanel? { didSet { Keyboard.isLent = own != nil } }
    private var keyboard: (NSWindow) -> Void = { _ in }
    /// SwiftUI has one cursor for the fields of all windows, so the search in here takes it away from there. This is where it was.
    private var cursor: (field: NSTextField, range: NSRange)?
    @ObservationIgnored var isInFront: () -> Bool = { NSApp?.isActive == true || NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() }
    private var wasInFront = false
    private var switched = false
    private var protectedAtOpening = false
    private var last: CGPoint?
    private var monitors: [Any] = []
    private var activation: (any NSObjectProtocol)?
    @ObservationIgnored private(set) var action: Task<Void, Never>?
    @ObservationIgnored private var dismiss: Task<Void, Never>?
    private var session = 0
    private var lookup = 0
    private(set) var open = false
    private var queuedChoice: (number: Int?, flags: NSEvent.ModifierFlags)?
    private var follow: NotebookHit.ID?
    var query = "" {
        didSet {
            if query != oldValue { restPointer(); endAssignment(); preview = false; message = nil; queuedChoice = nil; follow = nil; lookup &+= 1 }
        }
    }
    var command = false
    var first = 0
    var preview = false { didSet { if preview != oldValue { isMeant = isMeant || preview; restPointer(); endAssignment() } } }
    private var feedback: String?
    var message: String? {
        get { assigning?.prompt ?? feedback }
        set { assigning = nil; feedback = newValue }
    }
    private(set) var rows: [ClipRow] = []
    private(set) var selected = 0 { didSet { if selected != oldValue { endAssignment() } } }
    /// The pointer chose it, so it is in sight already and nothing has to scroll.
    @ObservationIgnored private(set) var isPointed = false
    /// Chosen with a key or looked at in the preview, so a search keeps it. Any other search begins with its best match, wherever
    /// the pointer happened to lie when the typing began.
    @ObservationIgnored private var isMeant = false
    @ObservationIgnored var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// How long something can still be brought back is measured with this.
    @ObservationIgnored var clock: () -> Date = { .now }
    /// Where the pointer was when the list last moved under it. Only a hand moves it away from there.
    @ObservationIgnored private var restingPointer: CGPoint?
    /// When rows last made room for a new copy. Whoever clicks right then meant the one that was there before.
    @ObservationIgnored private var movedAt: Date?
    private var isSettled: Bool { movedAt.map { abs(clock().timeIntervalSince($0)) > 0.4 } ?? true }
    private(set) var loaded: String?
    private(set) var correction: String?
    private var deleted: [(id: NotebookHit.ID, until: Date)] = []
    private static let undoHint = "Deleted   ⌘Z Undo"
    @ObservationIgnored private var expiry: Task<Void, Never>?
    private var busy = false
    private var assigning: (id: Int, prompt: String)?
    private(set) var shortcuts: Store.Shortcuts = [:]
    private(set) var hasMorePins = false
    private static let portion = 100
    var current: ClipRow? { rows.indices.contains(selected) && loaded == query ? rows[selected] : nil }
    /// What the list is loaded for. Over another app, a new copy waits for the next opening or search once there are rows: it would push
    /// them down just as somebody clicks one. Beside a window of Verso both stay open, and what is copied there has to show up here.
    var request: NotebookSearch.Request? {
        guard open else { return nil }
        let isEmpty = loaded != nil && rows.isEmpty, isLive = isEmpty || own != nil
        return .init(text: query, books: isEmpty ? desk.store.notebookVersion : 0, clips: desk.clips.map { isLive ? $0.version : 0 })
    }

    init(_ desk: NotebookDesk, testing: Bool) {
        self.desk = desk
        self.testing = testing
        paster = testing ? Paster() : .system
    }

    isolated deinit { stopWatching(); action?.cancel(); dismiss?.cancel(); expiry?.cancel() }

    /// Warm the hosting view once when capture starts. No search or clipboard data until the key is pressed.
    func prepare() {
        guard !open, panel?.surface == nil, desk.present(), desk.watch.state == .watching else { return }
        let window = makePanel(ClipPosition.size)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    private func makePanel(_ size: CGSize) -> ClipPanel {
        let window = panel ?? ClipPanel(size: size)
        panel = window
        window.picker = self
        window.onCancel = { [weak self] in self?.close() }
        window.isMovable = true
        window.isMovableByWindowBackground = true
        if window.surface == nil {
            let host = ClickThroughHost(rootView: ClipWindowView(picker: self))
            host.frame = CGRect(origin: .zero, size: size)
            window.fill(with: host, corner: 16)
        }
        return window
    }

    func begin() {
        if open || action != nil || notice != nil { close() }
        guard desk.present() else { return }
        desk.watch.poll()
        protectedAtOpening = paster.secure()
        target = paster.front()
        wasInFront = isInFront()
        switched = false
        restPointer()
        isMeant = false
        open = true
    }

    /// Typing, the arrow keys and new copies slide other rows under a pointer that lies still. That isn’t pointing.
    private func restPointer() {
        restingPointer = pointer()
        isPointed = false
    }

    /// Scrolling is a hand on the mouse too.
    func releasePointer() { restingPointer = nil }

    func point(at index: Int, _ id: NotebookHit.ID) {
        guard open, !busy, !preview, assigning == nil, loaded == query, rows.indices.contains(index), rows[index].id == id else { return }
        if let restingPointer {
            let now = pointer()
            guard hypot(now.x - restingPointer.x, now.y - restingPointer.y) > 2 else { return }
            self.restingPointer = nil
        }
        guard selected != index else { return }
        isPointed = true
        isMeant = false
        selected = index
    }

    func toggle(over window: FloatingPanel? = nil, keyboard: @escaping (NSWindow) -> Void) {
        if open { leave(); return }
        let point = NSEvent.mouseLocation
        let position = desk.options.position ?? .pointer, saved = last ?? desk.options.lastOrigin
        let previous = position == .last ? saved.flatMap { origin in NSScreen.screens.first { $0.frame.contains(origin) } } : nil
        guard let screen = previous ?? NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        begin()
        guard open else { return }
        (own, self.keyboard) = (window, keyboard)
        rememberCursor()
        let frame = position.frame(pointer: point, in: screen.visibleFrame, last: saved)
        let window = makePanel(frame.size)
        command = !testing && NSEvent.modifierFlags.contains(.command)
        window.put(at: frame)
        window.orderFrontRegardless()
        keyboard(window)
        if !testing { watch() }
    }

    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let token = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            // Both stay: whoever clicks into the other one shows where it should go.
            if let self, let window = event.window as? FloatingPanel, window !== notice {
                if window === panel { rememberCursor() } else if window.canBecomeKey { (own, cursor) = (window, nil) } else { close() }
            }
            return event
        }) { monitors.append(token) }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                        object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier, isRegular = app.activationPolicy == .regular
            MainActor.assumeIsolated { self?.came(pid, isRegular: isRegular) }
        }
    }

    /// Helpers without a Dock icon come to the front for a moment and leave again. Whether the right app is in front is checked
    /// once more before pasting.
    func came(_ pid: pid_t, isRegular: Bool) {
        guard isRegular, pid != target?.pid else { return }
        // Verso itself was in front. When it steps back, the app behind it comes forward, and nobody has switched.
        if target == nil, wasInFront, !switched { switched = true; return }
        switched = true
        if open, !busy { close() }
    }

    private func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
    }

    private func hide() {
        if open, let origin = panel?.frame.origin {
            last = origin
            if desk.options.position == .last, desk.options.lastOrigin != origin { desk.change { $0.lastOrigin = origin } }
        }
        open = false
        panel?.empty()
        lookup &+= 1
        rows = []
        movedAt = nil
        selected = 0
        first = 0
        loaded = nil
        correction = nil
        query = ""
        preview = false
        message = nil
        expiry?.cancel()
        expiry = nil
        deleted.removeAll()
        queuedChoice = nil
        follow = nil
        hasMorePins = false
        shortcuts = [:]
    }

    /// Closed by hand, and not because something else came. Whoever was typing goes on.
    private func leave() {
        let window = own, cursor = cursor
        close()
        if let window, window.isOpen { keyboard(window); Self.putBack(cursor, in: window) }
    }

    private func rememberCursor() {
        if let editor = own?.firstResponder as? NSTextView, let field = editor.delegate as? NSTextField { cursor = (field, editor.selectedRange()) }
    }

    /// The field with the cursor, where it is or where it was.
    @discardableResult private static func putBack(_ cursor: (field: NSTextField, range: NSRange)?, in window: FloatingPanel) -> NSTextView? {
        if let editor = window.firstResponder as? NSTextView { return editor }
        guard let cursor, cursor.field.window === window, window.makeFirstResponder(cursor.field), let editor = window.firstResponder as? NSTextView else { return nil }
        let end = (editor.string as NSString).length, start = min(cursor.range.location, end)
        editor.setSelectedRange(NSRange(location: start, length: min(cursor.range.length, end - start)))
        return editor
    }

    /// Into Verso's own field, as if it had been typed. False when there is none for it.
    private func insert(anywhere: Bool, count: Int) -> Bool {
        guard desk.board.changeCount == count, let own, own.isOpen, let field = Self.putBack(cursor, in: own), field.isEditable, let text = desk.board.string(forType: .string), !text.isEmpty else { return false }
        let input = field.delegate as? NSTextField
        // An ordinary copy never goes into a password field.
        guard anywhere || !(input is NSSecureTextField) else { return false }
        let isOneLine = input.map { $0.usesSingleLineMode || $0.maximumNumberOfLines == 1 } ?? false
        field.insertText(isOneLine ? text.oneLine : text, replacementRange: field.selectedRange())
        return true
    }

    func close() {
        session &+= 1
        (own, cursor) = (nil, nil)
        action?.cancel()
        action = nil
        busy = false
        dismiss?.cancel()
        notice?.empty()
        notice = nil
        stopWatching()
        hide()
    }

    func morePins() {
        endAssignment()
        guard hasMorePins, open, query.isEmpty, desk.present() else { return }
        do {
            let offset = rows.prefix(while: { $0.pinned }).count
            let next = try desk.store.pins(offset: offset, limit: Self.portion, previews: true)
            let existing = Set(rows.prefix(offset).map(\.id))
            let additional = next.map(ClipRow.init).filter { !existing.contains($0.id) }
            rows.insert(contentsOf: additional, at: offset)
            hasMorePins = next.count == Self.portion && !additional.isEmpty
            restPointer()
            if !additional.isEmpty { selected = offset }
            else { message = "All pins are shown." }
        } catch { message = "Try loading the pins again." }
    }

    func load() async {
        guard open, !Task.isCancelled else { return }
        lookup &+= 1
        let ticket = lookup, text = query
        if loaded == nil, await !desk.catchUp() {
            // A Return pressed meanwhile meant that one, not the one before it.
            queuedChoice = nil
            message = "Your last copy is still being read. Open this again in a moment."
        }
        do {
            let letters = try desk.store.shortcuts()
            let result: [ClipRow], spelling: String?, more: Bool
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let version = desk.store.notebookVersion
                let limit = loaded == text ? rows.prefix(while: { $0.pinned }).count : 0
                var pins = try desk.store.pins(limit: Self.portion, previews: true)
                while pins.count < limit && pins.count.isMultiple(of: Self.portion) && !pins.isEmpty {
                    await Task.yield()
                    guard !Task.isCancelled, lookup == ticket, desk.present(), desk.store.notebookVersion == version else { return }
                    let next = try desk.store.pins(offset: pins.count, limit: Self.portion, previews: true)
                    guard !next.isEmpty else { break }
                    pins += next
                }
                more = !pins.isEmpty && pins.count.isMultiple(of: Self.portion)
                let copies = try await desk.clips?.previews(limit: 1000) ?? []
                result = pins.map(ClipRow.init) + copies.map(ClipRow.init)
                spelling = nil
            } else {
                try await Task.sleep(for: .milliseconds(65))
                let found = try await desk.store.searchNotebook(text, clips: desk.clips, limit: 200)
                result = found.hits.map { ClipRow($0, shortcuts: letters) }
                more = false
                spelling = found.corrections.isEmpty ? nil : text.split { !$0.isLetter && !$0.isNumber }
                    .map { found.corrections[String($0)]?.first ?? String($0) }.joined(separator: " ")
            }
            guard !Task.isCancelled, lookup == ticket, text == query, desk.present() else { return }
            let chosen = follow ?? (loaded == text || isMeant ? rows.indices.contains(selected) ? rows[selected].id : nil : nil)
            follow = nil
            let neighbour = loaded == text && chosen != nil
            shortcuts = letters
            restPointer()
            // Not for what somebody has pinned or removed here a moment ago.
            if loaded == text, !busy, !rows.isEmpty, rows.map(\.id) != result.map(\.id) { movedAt = clock() }
            rows = result
            let index = rows.firstIndex { $0.id == chosen }
            if index == nil { (preview, isMeant) = (false, false) }
            let start = text.isEmpty ? rows.firstIndex { !$0.pinned } ?? 0 : 0
            selected = index ?? (neighbour ? max(0, min(selected, rows.count - 1)) : start)
            if text != loaded { first = 0 }
            loaded = text
            if let assigning, current?.id != .item(.block(assigning.id)) || current?.pinned != true { endAssignment() }
            correction = spelling
            hasMorePins = more
            if let choice = queuedChoice {
                queuedChoice = nil
                choose(choice.number.map { $0 - 1 } ?? selected, choice.flags, seen: false)
            }
        } catch {
            guard !Task.isCancelled, lookup == ticket, text == query else { return }
            queuedChoice = nil
            follow = nil
            endAssignment()
            rows = []
            loaded = text
            message = (error as? CheckProblem)?.message ?? "Try searching again."
        }
    }

    private func endAssignment() {
        guard assigning != nil else { return }
        message = nil
    }

    func key(_ code: Int, _ character: String, _ flags: NSEvent.ModifierFlags, repeating: Bool = false,
             commandLetter: String? = nil) -> Bool {
        guard open else { return false }
        let mods = flags.intersection([.command, .control, .option, .shift])
        // The Command layer can be Latin even when typing produces a different alphabet.
        let letter = commandLetter ?? character
        if let id = assigning?.id {
            guard !repeating else { return true }
            if code == kVK_Escape {
                endAssignment()
            } else if code == kVK_Delete || letter.count == 1 && !mods.contains(.control) && !mods.contains(.option) {
                assign(id, code == kVK_Delete ? "" : letter)
            }
            return true
        }
        if mods == .option && letter == "k" {
            guard !repeating, !busy, desk.present() else { return true }
            guard let row = current, row.pinned, case .item(.block(let id)) = row.id else {
                message = current?.pinned == true ? "Choose a pinned block." : "Pin it first with ⌘P."
                return true
            }
            assigning = (id, "Press a letter for this pin. ⌫ removes it.")
            return true
        }
        if mods.contains(.command), !mods.contains(.control), Block.pinKeys.contains(letter),
           desk.present(), let owner = try? desk.store.shortcuts()[letter] {
            if !repeating && !busy {
                queuedChoice = nil
                choose(.item(.block(owner.id)), mods, pinned: true)
            }
            return true
        }
        if code == kVK_Escape { leave(); return true }
        let step: Int? = switch code {
        case kVK_UpArrow: -1
        case kVK_DownArrow: 1
        case kVK_PageUp: -14
        case kVK_PageDown: 14
        case kVK_Home: -rows.count
        case kVK_End: rows.count
        default: mods == .control ? (character == "n" ? 1 : character == "p" ? -1 : nil) : nil
        }
        if let step {
            isMeant = true
            restPointer()
            selected = max(0, min(rows.count - 1, selected + step))
            if !testing, let current, desk.present(), NSWorkspace.shared.isVoiceOverEnabled {
                SpeechWindow.announce(current.spoken(at: selected, of: rows.count))
            }
            return true
        }
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            if !repeating { chooseWhenReady(nil, mods) }
        } else if mods.contains(.command), let digit = Self.number(code, character) {
            if !repeating { chooseWhenReady(digit, mods) }
        } else if (mods == .option || mods == .command) && letter == "p" {
            if !repeating { pin() }
        } else if (mods == .option || mods == .command) && code == kVK_Delete {
            if !repeating { remove() }
        } else if mods == .command && letter == "z" {
            expireDeletions(at: clock())
            guard !deleted.isEmpty else { return false }
            if !repeating { undo() }
        } else if mods == .command && letter == "y" || code == kVK_Space && query.isEmpty && current?.kind == .image {
            if !repeating && current != nil { preview.toggle() }
        } else { return false }
        return true
    }

    func assign(_ id: Int, _ key: String) {
        guard open, !busy, desk.present() else { return }
        do {
            try desk.store.setPinKey(id, key)
            shortcuts = try desk.store.shortcuts()
            if let index = rows.firstIndex(where: { $0.id == .item(.block(id)) }) { rows[index].pinKey = key }
            message = key.isEmpty ? "Shortcut removed" : "Shortcut set to ⌘\(key.uppercased())"
        } catch {
            let reason = (error as? CheckProblem)?.message ?? "Couldn’t save the shortcut. Try again."
            if assigning?.id == id { assigning = (id, reason) }
            else { message = reason }
        }
    }

    static func number(_ code: Int, _ character: String) -> Int? {
        if let digit = Int(character), (1...9).contains(digit) { return digit }
        // Shift and several layouts turn the number row into punctuation.
        return [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7,
                kVK_ANSI_8, kVK_ANSI_9].firstIndex(of: code).map { $0 + 1 }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        endAssignment()
        guard !busy, open, desk.present(), desk.options.enabled else { return }
        busy = true
        message = nil
        action = Task { [weak self, session] in
            guard let self, session == self.session, !Task.isCancelled else { return }
            defer {
                if session == self.session {
                    busy = false
                    if open, switched, target != nil { close() }
                }
            }
            do { try await work() }
            catch {
                guard session == self.session else { return }
                message = (error as? CheckProblem)?.message ?? "That didn’t work. Try again."
            }
        }
    }

    func chooseWhenReady(_ number: Int?, _ flags: NSEvent.ModifierFlags) {
        guard open, !busy, number == nil || isSettled else { return }
        if loaded != query { queuedChoice = (number, flags) }
        else { choose(number.map { first + $0 - 1 } ?? selected, flags) }
    }

    /// Pressed with the pointer.
    func click(_ index: Int, _ id: NotebookHit.ID, _ flags: NSEvent.ModifierFlags) {
        guard isSettled, rows.indices.contains(index), rows[index].id == id else { return }
        choose(index, flags)
    }

    /// A Return pressed before the list was there may land on a pin nobody has seen. That one gets no way into a password field.
    func choose(_ index: Int, _ flags: NSEvent.ModifierFlags, seen: Bool = true) {
        guard rows.indices.contains(index), loaded == query, !busy else { return }
        selected = index
        choose(rows[index].id, flags, pinned: seen && rows[index].pinned)
    }

    private func choose(_ id: NotebookHit.ID, _ flags: NSEvent.ModifierFlags, pinned: Bool) {
        let before = desk.board.changeCount
        run { [self, session, target] in
            guard desk.board.changeCount == before else { throw CheckProblem("The clipboard changed. Try again.") }
            let written = try await desk.write(id, plain: flags.contains(.shift))
            guard session == self.session else { return }
            let window = own
            hide()
            defer { if session == self.session { stopWatching(); (own, cursor) = (nil, nil) } }
            if let window, window.isOpen { keyboard(window) }
            if window != nil, written.missing == 0, !flags.contains(.option), desk.options.pasteRightAway {
                if insert(anywhere: pinned, count: written.count) { onPasted() } else { show(written.message) }
                return
            }
            if written.missing > 0 || flags.contains(.option) || !desk.options.pasteRightAway {
                show(written.message)
                return
            }
            // Somebody who pins a password wants it in the password field.
            if protectedAtOpening, !pinned {
                show("Copied. Secure input was on. Press ⌘V to paste.")
                return
            }
            let outcome = await paster.paste(into: switched ? nil : target, anywhere: pinned) {
                self.desk.present() && self.desk.options.enabled && self.session == session &&
                    !self.switched && self.desk.board.changeCount == written.count
            }
            guard session == self.session, desk.present() else { return }
            switch outcome {
            case .pasted: onPasted()
            case .permission: show("Copied. Press ⌘V, or let Verso paste for you…", permission: true)
            case .stopped(let reason): show(reason)
            case .cancelled: show(switched ? "Copied. The front app changed." : "The clipboard changed. Try again.")
            }
        }
    }

    private func show(_ text: String, permission: Bool = false) {
        guard let panel, desk.present() else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(panel.frame) }?.visibleFrame ?? panel.screen?.visibleFrame ?? panel.frame
        let size = CGSize(width: min(screen.width, 360), height: 48)
        let window = FloatingPanel(size: size)
        window.takesKeys = false
        let host = ClickThroughHost(rootView: ClipNotice(text: text, permission: permission, allow: { [weak self] in self?.allow() }))
        host.frame = CGRect(origin: .zero, size: size)
        window.fill(with: host, corner: 14)
        window.put(at: CGRect(origin: Placement.clamped(CGPoint(x: panel.frame.minX, y: panel.frame.maxY - size.height), size, screen), size: size))
        notice = window
        window.orderFrontRegardless()
        dismiss = Task { [weak self] in
            try? await Task.sleep(for: .seconds(permission ? 9 : 3))
            if !Task.isCancelled { self?.close() }
        }
    }

    func allow() {
        guard notice != nil, desk.present() else { return }
        close()
        let key = "clipboard.askedToPaste"
        if desk.store.setting(key) == nil, !paster.permitted(), desk.store.setTogether([(key, "1")]) { paster.request() }
        paster.settings()
    }

    private func pin() {
        guard let row = current else { return }
        run { [self, query] in
            var moved = row.id
            switch row.id {
            case .clip: moved = try await desk.file(row.id, to: nil)
            case .item(.block(let id)):
                if row.pinned { moved = try await desk.file(row.id, to: nil) }
                else { try desk.store.setBlockPinned(id, true) }
            case .item(.page(let id)): try desk.store.setPagePinned(id, !row.pinned)
            default: throw CheckProblem("Choose a page or a block to pin.")
            }
            guard !Task.isCancelled, self.query == query else { return }
            follow = moved
            message = row.pinned ? "Unpinned" : "Pinned"
            await load()
        }
    }

    private func remove() {
        guard let row = current else { return }
        run { [self] in
            let now = clock()
            switch row.id {
            case .clip(let id):
                guard let clips = desk.clips else { return }
                try await clips.delete(id, now: now)
            case .item(.block(let id)) where try desk.store.block(id)?.pageID == nil: try desk.store.delete(.block(id))
            default: throw CheckProblem("Delete filed items in the notebook.")
            }
            guard !Task.isCancelled else { return }
            deleted.append((row.id, now + Double(Clips.undoSeconds)))
            preview = false
            message = Self.undoHint
            expireDeletions(at: clock())
            await load()
        }
    }

    func expireDeletions(at now: Date) {
        expiry?.cancel()
        deleted.removeAll { $0.until <= now }
        guard let next = deleted.first else {
            if message == Self.undoHint { message = nil }
            expiry = nil
            return
        }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.until.timeIntervalSince(now)))
            guard let self, !Task.isCancelled else { return }
            expireDeletions(at: clock())
        }
    }

    private func undo() {
        guard let last = deleted.last else { return }
        run { [self] in
            switch last.id {
            case .clip(let id):
                guard try await desk.clips?.undoDelete(id, now: clock()) == true else { throw CheckProblem("That copy has expired.") }
            case .item(let item): try desk.store.restore(item)
            }
            guard !Task.isCancelled else { return }
            deleted.removeAll { $0.id == last.id }
            message = deleted.isEmpty ? "Restored" : Self.undoHint
            expireDeletions(at: clock())
            await load()
        }
    }
}
