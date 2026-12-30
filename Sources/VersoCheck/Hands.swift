import AppKit
@testable import VersoUI

/// Uses the interface the way a person would: finds things by the words on them, then sends real mouse and key events.
@MainActor
struct Hands {
    let window: NSWindow

    struct Thing { let label: String; let role: String; let value: String; let frame: CGRect }

    // MARK: Looking

    private static let wanted = [kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXPlaceholderValueAttribute] as CFArray

    /// Visits everything VoiceOver would find, which also proves that it can be found. Stops when `visit` returns true.
    private func walk(_ visit: (Thing) -> Bool) {
        func read(_ element: AXUIElement) -> (Thing, [AXUIElement])? {
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, Self.wanted, [], &result) == .success, let values = result as? [Any], values.count == 8 else { return nil }
            var origin = CGPoint.zero, size = CGSize.zero
            if CFGetTypeID(values[4] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(values[4] as! AXValue, .cgPoint, &origin) }
            if CFGetTypeID(values[5] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(values[5] as! AXValue, .cgSize, &size) }
            // Accessibility counts from the top of the main screen, AppKit from the bottom.
            let frame = CGRect(x: origin.x, y: (NSScreen.screens.first?.frame.height ?? 0) - origin.y - size.height, width: size.width, height: size.height)
            let label = [values[1], values[2], values[7]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            // Switches and sliders have a number.
            let value = values[3] as? String ?? (values[3] as? NSNumber)?.stringValue ?? ""
            return (Thing(label: label, role: values[0] as? String ?? "", value: value, frame: frame), values[6] as? [AXUIElement] ?? [])
        }
        var visited = 0
        func visitAll(_ element: AXUIElement, _ depth: Int) -> Bool {
            visited += 1
            guard depth < 50, visited < 4000, let (thing, children) = read(element) else { return false }
            return visit(thing) || children.contains { visitAll($0, depth + 1) }
        }
        // Behind a locked screen macOS tells nobody about windows. The same tree can be read from the inside.
        guard Presence.isHere() else { walkInside { thing, _ in visit(thing) }; return }
        var windows: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows)
        for candidate in windows as? [AXUIElement] ?? [] {
            guard let place = read(candidate)?.0.frame, abs(place.minX - window.frame.minX) < 2, abs(place.width - window.frame.width) < 2, abs(place.height - window.frame.height) < 2 else { continue }
            if visitAll(candidate, 0) { return }
        }
    }

    /// Press through the window’s own accessibility tree without posting another mouse event.
    func accessibilityPress(_ matches: (Thing) -> Bool) -> Bool {
        walkInside { thing, node in
            matches(thing) && (node as AnyObject).accessibilityPerformPress?() == true
        }
    }

    @discardableResult
    private func walkInside(_ visit: (Thing, NSObject) -> Bool) -> Bool {
        // SwiftUI only describes its views once somebody seems to be listening.
        if !Self.isListening {
            Self.isListening = true
            NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        }
        var visited = 0
        /// SwiftUI's nodes answer to the usual names without saying which protocol they follow.
        func ask(_ node: NSObject, _ name: String) -> Any? { node.responds(to: NSSelectorFromString(name)) ? node.value(forKey: name) : nil }
        func text(_ value: Any?) -> String { (value as? String) ?? (value as? NSAttributedString)?.string ?? (value as? NSNumber)?.stringValue ?? "" }
        func visitAll(_ element: Any, _ depth: Int) -> Bool {
            visited += 1
            guard depth < 60, visited < 6000, let node = element as? NSObject else { return false }
            let label = ["accessibilityLabel", "accessibilityTitle", "accessibilityPlaceholderValue"].map { text(ask(node, $0)) }.first { !$0.isEmpty } ?? ""
            let thing = Thing(label: label, role: text(ask(node, "accessibilityRole")), value: text(ask(node, "accessibilityValue")), frame: (ask(node, "accessibilityFrame") as? NSValue)?.rectValue ?? .zero)
            return visit(thing, node) || (ask(node, "accessibilityChildren") as? [Any] ?? []).contains { visitAll($0, depth + 1) }
        }
        return visitAll(window, 0)
    }
    private static var isListening = false

    func things() -> [Thing] {
        var all: [Thing] = []
        walk { all.append($0); return false }
        return all
    }

    /// An exact match, or else the first thing that starts with the words.
    func find(_ text: String, role: String? = nil) -> Thing? {
        var exact: Thing?, close: Thing?
        walk { thing in
            guard role == nil || thing.role == role, thing.frame.width > 0 else { return false }
            if thing.label == text || thing.value == text { exact = thing; return true }
            if close == nil, thing.label.hasPrefix(text) || thing.value.hasPrefix(text) { close = thing }
            return false
        }
        return exact ?? close
    }

    func waitFor(_ text: String, role: String? = nil, seconds: Double = 6) async -> Thing? {
        let end = Date.now.addingTimeInterval(seconds), patience = Date.now.addingTimeInterval(min(seconds, 1.2))
        repeat {
            if let thing = find(text, role: role) { return thing }
            // Long pages are built as they are scrolled.
            if Date.now > patience, let thing = await scrollThrough({ find(text, role: role) }) { return thing }
            try? await Task.sleep(for: .milliseconds(40))
        } while Date.now < end
        return nil
    }

    var lists: [NSScrollView] {
        func all(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return window.contentView.map(all) ?? []
    }

    /// Goes through the longest list page by page until something turns up.
    private func scrollThrough(_ found: () -> Thing?) async -> Thing? {
        guard let list = lists.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return nil }
        var y = 0.0
        while y < (list.documentView?.frame.height ?? 0) {
            list.contentView.scroll(to: CGPoint(x: 0, y: y)); list.reflectScrolledClipView(list.contentView)
            try? await Task.sleep(for: .milliseconds(90))
            if let thing = found() { return thing }
            y += list.contentSize.height * 0.7
        }
        return nil
    }

    /// Everything on a long page, from top to bottom.
    func thingsOnPage() async -> [Thing] {
        var all = things()
        _ = await scrollThrough { all += things(); return nil }
        return all
    }

    /// True once it shows up.
    func sees(_ text: String) async -> Bool { await waitFor(text) != nil }

    // MARK: Mouse

    /// Scrolls the list that something is in until it can be seen.
    func scroll(to frame: CGRect) {
        for list in lists {
            guard let page = list.documentView, page.frame.height > list.contentSize.height else { continue }
            page.scrollToVisible(page.convert(window.convertFromScreen(frame), from: nil).insetBy(dx: 0, dy: -60))
        }
    }

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// Takes something by its middle and lets go of it somewhere else, given in screen coordinates.
    func drag(_ frame: CGRect, to end: CGPoint, onTheWay: (Int) async -> Void = { _ in }) async {
        let from = window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)), to = window.convertPoint(fromScreen: end)
        mouse(.leftMouseDown, from)
        try? await Task.sleep(for: .milliseconds(60))
        for i in 1...12 {
            mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 12, y: from.y + (to.y - from.y) * CGFloat(i) / 12))
            try? await Task.sleep(for: .milliseconds(16))
            await onTheWay(i)
        }
        try? await Task.sleep(for: .milliseconds(60))
        mouse(.leftMouseUp, to)
        try? await Task.sleep(for: .milliseconds(120))
    }

    /// Clicks the middle of something, given in screen coordinates.
    func click(_ frame: CGRect) async {
        let middle = window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
        mouse(.leftMouseDown, middle)
        // As long as a quick human click. Press and release in the same instant are sometimes missed.
        try? await Task.sleep(for: .milliseconds(60))
        mouse(.leftMouseUp, middle)
        try? await Task.sleep(for: .milliseconds(180))
    }

    /// Where something came to rest, or nil when it is gone. Lists slide while they change, and a page that has just been opened
    /// is still being laid out.
    private func rest(_ text: String, role: String?) async -> CGRect? {
        var last = CGRect.null
        for _ in 0..<20 {
            guard let now = find(text, role: role)?.frame else { return nil }
            if now == last { break }
            last = now
            try? await Task.sleep(for: .milliseconds(50))
        }
        return last
    }

    /// False when it isn’t there or can’t be reached, and then nothing was clicked.
    @discardableResult
    func click(_ text: String, role: String? = nil) async -> Bool {
        // Long pages are built as they are scrolled. That moves what was found, or takes it away again, so it is looked for anew.
        for _ in 0..<5 {
            guard await waitFor(text, role: role) != nil else { return false }
            guard var place = await rest(text, role: role) else { continue }
            // Half under the tabs it can’t be clicked by its middle either.
            let isCut = lists.contains { list in let seen = window.convertToScreen(list.convert(list.bounds, to: nil)); return seen.intersects(place) && (place.maxY > seen.maxY || place.minY < seen.minY) }
            if isCut || !window.frame.insetBy(dx: 0, dy: 8).contains(place) {
                scroll(to: place)
                try? await Task.sleep(for: .milliseconds(250))
                guard let now = await rest(text, role: role) else { continue }
                place = now
            }
            guard window.frame.contains(CGPoint(x: place.midX, y: place.midY)) else { continue }
            await click(place)
            return true
        }
        return false
    }

    // MARK: Keyboard

    private func press(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
    }

    /// A single key, or a combination.
    func key(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
        guard let event = press(characters, code: code, modifiers) else { return }
        if modifiers.contains(.command) {
            // AppKit offers these to the window that has the keyboard first, then to the menu.
            if characters == "a" { await selectAll(); return }
            _ = window.performKeyEquivalent(with: event)
        } else { NSApp.postEvent(event, atStart: false) }
        try? await Task.sleep(for: .milliseconds(100))
    }

    /// A key the whole way a real one takes, but only within this process: past whoever listens to every key, such as a shortcut that
    /// is being recorded, and then to this window. `key` hands combinations with ⌘ straight to the window, which skips the first part.
    func stroke(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
        guard let event = press(characters, code: code, modifiers) else { return }
        // Nothing here ever has the real keyboard, so AppKit asks no window, only the menu, and only about what nobody has kept.
        let menu = NSApp.mainMenu
        NSApp.mainMenu = MenuForWindow(window)
        NSApp.postEvent(event, atStart: false)
        try? await Task.sleep(for: .milliseconds(120))
        NSApp.mainMenu = menu
    }

    private final class MenuForWindow: NSMenu {
        private let window: NSWindow
        init(_ window: NSWindow) { self.window = window; super.init(title: "") }
        required init(coder: NSCoder) { fatalError("Not from a file") }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            nonisolated(unsafe) let event = event
            let window = window
            return MainActor.assumeIsolated {
                if event.modifierFlags.contains(.command) { return window.performKeyEquivalent(with: event) }
                window.sendEvent(event)
                return true
            }
        }
    }

    /// A field that has just got the keyboard clears the selection macOS makes in it. For a tenth of a second that also hits
    /// somebody's own, and only a test is that fast. So this asks once more, as a person would.
    private func selectAll() async {
        for _ in 0..<2 {
            window.firstResponder?.tryToPerform(#selector(NSText.selectAll(_:)), with: nil)
            try? await Task.sleep(for: .milliseconds(100))
            guard let field = window.firstResponder as? NSTextView, field.selectedRange().length < (field.string as NSString).length else { return }
        }
    }

    /// Types into whichever field has the keyboard, the way the input system hands over finished characters. With no field
    /// in focus the text goes nowhere, exactly as it would for a person.
    func type(_ text: String) async {
        for character in text { (window.firstResponder as? NSTextView)?.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        try? await Task.sleep(for: .milliseconds(150))
    }

    func command(_ selector: Selector) async {
        if let field = window.firstResponder as? NSTextView { field.doCommand(by: selector) } else { window.tryToPerform(selector, with: nil) }
        try? await Task.sleep(for: .milliseconds(100))
    }

    func enter(_ modifiers: NSEvent.ModifierFlags = []) async {
        await command(modifiers.contains(.option) ? #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) : #selector(NSResponder.insertNewline(_:)))
    }

    func escape() async { await command(#selector(NSResponder.cancelOperation(_:))) }

    /// A key without a field to type into. Straight to the window: macOS only knows the one that really has the keyboard.
    func press(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) async {
        if let event = press(characters, code: code, modifiers) { window.sendEvent(event) }
        try? await Task.sleep(for: .milliseconds(80))
    }

    /// The key itself, as it comes in while no field has the keyboard.
    func escapeKey() async {
        if let event = press("\u{1B}", code: 53, []) { window.sendEvent(event) }
        try? await Task.sleep(for: .milliseconds(80))
    }

    /// Straight to the window, which is where Verso catches it.
    func tab() async {
        if let event = press("\t", code: 48, []) { window.sendEvent(event) }
        try? await Task.sleep(for: .milliseconds(80))
    }

    /// Waits until a field has the keyboard, optionally one that already contains some text.
    func ready(with text: String? = nil) async -> Bool {
        for _ in 0..<100 {
            if let field = window.firstResponder as? NSTextView, text == nil || field.string == text { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return false
    }
}

/// Menus in tests never open. An open one can be seen, and for as long as it is there it has the keyboard of whoever is working on
/// this Mac: whatever they type is lost, and the glass of their windows flickers. SwiftUI hands a finished menu to AppKit, and this is
/// as far as it gets.
@MainActor
enum MenuHand {
    /// What to pick from the next one, and what was in it.
    static var wanted: String?, titles = [String]()

    static func keepShut() {
        let selector = NSSelectorFromString("popUpMenu:atLocation:width:view:selectedItemIndexProvider:font:positioningRect:flags:options:")
        if let kind = NSClassFromString("NSCocoaMenuImpl"), let method = class_getInstanceMethod(kind, selector) {
            let pick: @convention(block) (AnyObject, NSMenu) -> Void = { _, menu in MainActor.assumeIsolated { self.pick(menu) } }
            method_setImplementation(method, imp_implementationWithBlock(pick))
        }
        // Another way to open one, or a macOS that does it differently.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated { menu?.cancelTrackingWithoutAnimation(); Drive.expect(false, "no menu opens for real during a test") }
        }
    }

    private static func pick(_ menu: NSMenu) {
        menu.update()
        titles = menu.items.map(\.title)
        if let wanted, let index = titles.firstIndex(of: wanted) { menu.performActionForItem(at: index) }
    }
}
