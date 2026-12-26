import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import VersoCore

enum ClipPosition: String, CaseIterable, Codable {
    case pointer = "At the pointer", middle = "Middle of the screen", last = "Where it was last"

    func frame(pointer: CGPoint, in screen: CGRect, last: CGPoint?) -> CGRect {
        let size = CGSize(width: min(360, screen.width), height: min(420, screen.height))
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
        return [pinned ? "Pinned" : "", type == label ? "" : type, label, "\(index + 1) of \(count)"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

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
            named = !block.pinName.isEmpty
            (title, bundleID, kind, files) = (block.pinName.isEmpty ? block.body : block.pinName, block.bundleID, block.kind, block.fileCount)
        case .page(let page):
            (title, bundleID, kind, files) = (page.title, "", .text, 0)
        }
    }

    init(_ hit: NotebookHit) {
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
                           event.modifierFlags, repeating: event.isARepeat) == true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool { handle(event) || super.performKeyEquivalent(with: event) }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { picker?.command = event.modifierFlags.contains(.command) }
        if !handle(event) { super.sendEvent(event) }
    }
}

@MainActor @Observable
final class ClipWindow {
    let desk: NotebookDesk
    var paster: Paster
    private let testing: Bool
    private(set) var panel: ClipPanel?
    private(set) var notice: FloatingPanel?
    private var target: PasteTarget?
    private var switched = false
    private var last: CGPoint?
    private var monitors: [Any] = []
    private var activation: (any NSObjectProtocol)?
    @ObservationIgnored private(set) var action: Task<Void, Never>?
    @ObservationIgnored private var dismiss: Task<Void, Never>?
    private var session = 0
    private var lookup = 0
    private(set) var open = false
    var query = "" { didSet { if query != oldValue { preview = false; message = nil } } }
    var command = false
    var first = 0
    var preview = false
    var message: String?
    private(set) var rows: [ClipRow] = []
    private(set) var selected = 0
    private(set) var loaded: String?
    private(set) var correction: String?
    private var deleted: NotebookHit.ID?
    private var busy = false
    private(set) var hasMorePins = false
    private static let portion = 100
    var current: ClipRow? { rows.indices.contains(selected) && loaded == query ? rows[selected] : nil }

    init(_ desk: NotebookDesk, testing: Bool) {
        self.desk = desk
        self.testing = testing
        paster = testing ? Paster() : .system
    }

    isolated deinit { stopWatching(); action?.cancel(); dismiss?.cancel() }

    /// Warm the hosting view once when capture starts. No search or clipboard data until the key is pressed.
    func prepare() {
        guard !open, panel?.surface == nil, desk.present(), desk.watch.state == .watching else { return }
        let size = CGSize(width: 360, height: 420)
        let window = makePanel(size)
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
        target = paster.front()
        switched = false
        open = true
    }

    func toggle(keyboard: (NSWindow) -> Void) {
        if open { close(); return }
        let point = NSEvent.mouseLocation
        let position = desk.options.position ?? .pointer, saved = last ?? desk.options.lastOrigin
        let previous = position == .last ? saved.flatMap { origin in NSScreen.screens.first { $0.frame.contains(origin) } } : nil
        guard let screen = previous ?? NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        begin()
        guard open else { return }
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
            if let self, let window = event.window, window !== panel, window is FloatingPanel { close() }
            return event
        }) { monitors.append(token) }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.switched = true }
        }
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
        selected = 0
        first = 0
        loaded = nil
        correction = nil
        query = ""
        preview = false
        message = nil
        deleted = nil
        hasMorePins = false
    }

    func close() {
        session &+= 1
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
        guard hasMorePins, open, query.isEmpty, desk.present() else { return }
        do {
            let offset = rows.prefix(while: { $0.pinned }).count
            let next = try desk.store.pins(offset: offset, limit: Self.portion, previews: true)
            let existing = Set(rows.prefix(offset).map(\.id))
            let additional = next.map(ClipRow.init).filter { !existing.contains($0.id) }
            rows.insert(contentsOf: additional, at: offset)
            hasMorePins = next.count == Self.portion && !additional.isEmpty
            if !additional.isEmpty { selected = offset }
            else { message = "All pins are shown." }
        } catch { message = "Try loading the pins again." }
    }

    func load() async {
        guard open, !Task.isCancelled else { return }
        lookup &+= 1
        let ticket = lookup, text = query
        do {
            let result: [ClipRow], spelling: String?, more: Bool
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let pins = try desk.store.pins(limit: Self.portion, previews: true)
                more = pins.count == Self.portion
                let copies = try await desk.clips?.previews(limit: 1000) ?? []
                result = pins.map(ClipRow.init) + copies.map(ClipRow.init)
                spelling = nil
            } else {
                try await Task.sleep(for: .milliseconds(65))
                let found = try await desk.store.searchNotebook(text, clips: desk.clips, limit: 200)
                result = found.hits.map(ClipRow.init)
                more = false
                spelling = found.corrections.isEmpty ? nil : text.split { !$0.isLetter && !$0.isNumber }
                    .map { found.corrections[String($0)]?.first ?? String($0) }.joined(separator: " ")
            }
            guard !Task.isCancelled, lookup == ticket, text == query, desk.present() else { return }
            let chosen = rows.indices.contains(selected) ? rows[selected].id : nil
            rows = result
            let index = rows.firstIndex { $0.id == chosen }
            if index == nil { preview = false }
            selected = index ?? (text.isEmpty ? rows.firstIndex { !$0.pinned } ?? 0 : 0)
            if text != loaded { first = 0 }
            loaded = text
            correction = spelling
            hasMorePins = more
        } catch {
            guard !Task.isCancelled, lookup == ticket, text == query else { return }
            rows = []
            loaded = text
            message = (error as? CheckProblem)?.message ?? "Try searching again."
        }
    }

    func key(_ code: Int, _ character: String, _ flags: NSEvent.ModifierFlags, repeating: Bool = false) -> Bool {
        guard open else { return false }
        let mods = flags.intersection([.command, .control, .option, .shift])
        if code == kVK_Escape { close(); return true }
        let step: Int? = switch code {
        case kVK_UpArrow: -1
        case kVK_DownArrow: 1
        case kVK_PageUp: -9
        case kVK_PageDown: 9
        case kVK_Home: -rows.count
        case kVK_End: rows.count
        default: mods == .control ? (character == "n" ? 1 : character == "p" ? -1 : nil) : nil
        }
        if let step {
            selected = max(0, min(rows.count - 1, selected + step))
            if !testing, let current, desk.present(), NSWorkspace.shared.isVoiceOverEnabled {
                SpeechWindow.announce(current.spoken(at: selected, of: rows.count))
            }
            return true
        }
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            if !repeating { choose(selected, mods) }
        } else if mods.contains(.command), let digit = Self.number(code, character) {
            if !repeating { choose(first + digit - 1, mods) }
        } else if (mods == .option || mods == .command) && character == "p" {
            if !repeating { pin() }
        } else if (mods == .option || mods == .command) && code == kVK_Delete {
            if !repeating { remove() }
        } else if mods == .command && character == "z" && deleted != nil {
            if !repeating { undo() }
        } else if mods == .command && character == "y" || code == kVK_Space && current?.kind == .image {
            if !repeating && current != nil { preview.toggle() }
        } else { return false }
        return true
    }

    static func number(_ code: Int, _ character: String) -> Int? {
        if let digit = Int(character), (1...9).contains(digit) { return digit }
        // Shift and several layouts turn the number row into punctuation.
        return [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7,
                kVK_ANSI_8, kVK_ANSI_9].firstIndex(of: code).map { $0 + 1 }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy, open, desk.present(), desk.options.enabled else { return }
        busy = true
        message = nil
        action = Task { [weak self, session] in
            guard let self, session == self.session, !Task.isCancelled else { return }
            defer { if session == self.session { busy = false } }
            do { try await work() }
            catch {
                guard session == self.session else { return }
                message = (error as? CheckProblem)?.message ?? "That didn’t work. Try again."
            }
        }
    }

    func choose(_ index: Int, _ flags: NSEvent.ModifierFlags) {
        guard rows.indices.contains(index), loaded == query, !busy else { return }
        selected = index
        let id = rows[index].id, before = desk.board.changeCount
        run { [self, session, target] in
            guard desk.board.changeCount == before else { throw CheckProblem("The clipboard changed. Try again.") }
            let written = try await desk.write(id, plain: flags.contains(.shift))
            guard session == self.session else { return }
            hide()
            defer { if session == self.session { stopWatching() } }
            if written.missing > 0 || flags.contains(.option) || !desk.options.pasteRightAway {
                show(written.message)
                return
            }
            let outcome = await paster.paste(into: switched ? nil : target) {
                self.desk.present() && self.desk.options.enabled && self.session == session &&
                    !self.switched && self.desk.board.changeCount == written.count
            }
            guard session == self.session, desk.present() else { return }
            switch outcome {
            case .pasted: break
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
        run { [self] in
            switch row.id {
            case .clip: try await desk.file(row.id, to: nil)
            case .item(.block(let id)):
                if row.pinned { try await desk.file(row.id, to: nil) }
                else { try desk.store.setBlockPinned(id, true) }
            case .item(.page(let id)): try desk.store.setPagePinned(id, !row.pinned)
            default: throw CheckProblem("Choose a page or a block to pin.")
            }
            if !Task.isCancelled { message = row.pinned ? "Unpinned" : "Pinned" }
        }
    }

    private func remove() {
        guard let row = current else { return }
        run { [self] in
            switch row.id {
            case .clip(let id):
                guard let clips = desk.clips else { return }
                try await clips.delete(id)
            case .item(.block(let id)) where try desk.store.block(id)?.pageID == nil: try desk.store.delete(.block(id))
            default: throw CheckProblem("Delete filed items in the notebook.")
            }
            guard !Task.isCancelled else { return }
            deleted = row.id
            preview = false
            message = "Deleted   ⌘Z Undo"
        }
    }

    private func undo() {
        guard let deleted else { return }
        run { [self] in
            switch deleted {
            case .clip(let id):
                guard try await desk.clips?.undoDelete(id) == true else { throw CheckProblem("That copy has expired.") }
            case .item(let item): try desk.store.restore(item)
            }
            if !Task.isCancelled { self.deleted = nil; message = "Restored" }
        }
    }
}
