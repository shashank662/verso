import AppKit
import SwiftUI
import VersoCore

/// The first press in Finder might be the start of a drop on Settings, so only its release counts as a click.
struct OutsideClick {
    private var release: NSEvent.EventType?, before = 0

    /// `drags` is how many times something has been picked up on this Mac. A finger that slips a little picks up nothing.
    mutating func closesPanel(_ event: NSEvent.EventType, drags: Int = NSPasteboard(name: .drag).changeCount) -> Bool {
        switch event {
        case .leftMouseDown: (release, before) = (.leftMouseUp, drags)
        case .rightMouseDown: (release, before) = (.rightMouseUp, drags)
        default:
            defer { release = nil }
            return event == release && drags == before
        }
        return false
    }
}

/// A window that takes typing without making the app you were in lose its place.
class FloatingPanel: NSPanel {
    var takesKeys = true
    var onCancel: () -> Void = {}

    init(size: CGSize, resizable: Bool = false) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: resizable ? [.borderless, .nonactivatingPanel, .resizable] : [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        // The shadow macOS draws comes with a hard black line around the window, and that one cuts the round corners.
        hasShadow = false
        // Above ordinary windows, full-screen apps and the Dock, on every desktop.
        level = .statusBar
        collectionBehavior = Self.everywhere
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        // Another app is nearly always the active one, and then macOS would keep every tooltip to itself.
        allowsToolTipsWhenApplicationIsInactive = true
    }

    // MARK: Where it shows

    private static let everywhere: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

    /// When an app goes full screen while a window is hidden, macOS can leave the window out of that space. Opened again, it
    /// would only show elsewhere. It has to give up all spaces and ask for them again, and macOS has to hear of both.
    /// With several displays, being on the space of another one counts as well, so there it always asks.
    override func orderFrontRegardless() {
        let wasHidden = !isVisible && windowNumber > 0
        super.orderFrontRegardless()
        guard wasHidden, !isOnActiveSpace || NSScreen.screens.count > 1 else { return }
        collectionBehavior = []
        CATransaction.flush()
        collectionBehavior = Self.everywhere
    }

    // MARK: What it shows

    private(set) var surface: Surface?

    func fill(with content: NSView, corner: CGFloat, header: NSView? = nil, top: CGFloat = 0) {
        let previous = surface
        previous?.removeFromSuperview()
        surface = Surface(content, corner: corner, header: header, top: top)
        // Quick capture needs a fresh field to take the keyboard, even when caught on its way out.
        if let previous, way != .travelling {
            surface?.settled = previous.settled
            surface?.pages.alphaValue = previous.pages.alphaValue
        }
        contentView = nil
        layGlass()
    }

    func empty() { orderOut(nil); (contentView, surface) = (nil, nil) }
    /// Otherwise what is in it goes with it. A field in a closed window can still take the cursor from the next one.
    var isKept = true

    /// Puts the glass underneath, or leaves it out when nothing shines through anyway, which spares the graphics chip the work.
    func layGlass() {
        guard let surface else { return }
        let isSolid = Look.shared.isSolid
        surface.repaint()
        if contentView != nil, (contentView is Pane) != isSolid { return }
        (contentView as? Pane)?.glass.contentView = nil
        contentView = isSolid ? surface : Pane(surface)
    }

    // MARK: Moving

    let motion = Motion()
    /// Left, bottom, right and top. Every edge moves for itself, so one that stays where it is does not shake.
    private(set) var edges: [Sprung] = []
    private enum Way { case opening, closing, travelling }
    private var way = Way.travelling
    private var source = CGPoint.zero, room = CGRect.zero
    private var showing: CGFloat = 1, solidity: CGFloat = 1
    /// Where the window belongs. While it is on its way, its frame is somewhere else.
    private(set) var home = CGRect.zero
    var isTravelling: Bool { motion.isRunning }
    var isOpen: Bool { isVisible && way != .closing }

    private func stop() {
        motion.stop()
        if way == .closing { ignoresMouseEvents = false }
        way = .travelling
        surface?.settled = nil
        surface?.shine(0, showing: 1)
        solidity = 1
        alphaValue = 1
    }

    /// Goes there at once.
    func put(at place: CGRect) {
        home = place
        setFrame(place, display: isVisible)
        stop()
    }

    /// A square against the nearest edge, as close to the middle of the figure as it can get.
    private var square: (frame: CGRect, vertical: Bool) {
        let x = source.x, y = source.y
        let vertical = max(home.minY - y, y - home.maxY) >= max(home.minX - x, x - home.maxX)
        let size = CGSize(width: 28, height: 28)
        var origin = Placement.clamped(CGPoint(x: (x - 14).rounded(), y: (y - 14).rounded()), size, home)
        if vertical { origin.y = y < home.midY ? home.minY : home.maxY - 28 }
        else { origin.x = x < home.midX ? home.minX : home.maxX - 28 }
        return (CGRect(origin: origin, size: size), vertical)
    }

    func appear(at place: CGRect, outOf source: CGRect, accent: Accent = Look.shared.accent) {
        self.source = CGPoint(x: source.midX, y: source.midY)
        surface?.accent = accent
        guard !isOpen else { travel(to: place); return }
        if !isVisible || Motion.isReduced {
            put(at: place)
            contentView?.layoutSubtreeIfNeeded()
            guard !Motion.isReduced else { orderFrontRegardless(); return }
            edges = sides(of: square.frame).map { Sprung($0) }
            surface?.pages.alphaValue = 0
        } else {
            home = place
            ignoresMouseEvents = false
        }
        grow(.opening)
        orderFrontRegardless()
        displayIfNeeded()
    }

    /// Slides and grows to another place. If it is still moving, it carries on from where it is, at the speed it has.
    func travel(to place: CGRect) {
        guard isOpen, !Motion.isReduced, !inLiveResize else { put(at: place); return }
        guard place != home else { return }
        home = place
        if way == .opening { grow(.opening); return }
        surface?.settled = .init(size: place.size, keepsRight: abs(place.maxX - frame.maxX) < abs(place.minX - frame.minX))
        if !motion.isRunning { edges = sides(of: frame).map { Sprung($0) } }
        for (i, target) in sides(of: place).enumerated() { edges[i].aim(at: target, now: motion.time) }
        if !motion.isRunning { go() }
    }

    func leave() {
        guard isOpen else { return }
        // The balloon makes way with the usual macOS fade.
        guard surface != nil, !Motion.isReduced else {
            animationBehavior = Motion.isReduced ? .none : .documentWindow
            orderOut(nil)
            return
        }
        if !motion.isRunning {
            home = frame
            edges = sides(of: frame).map { Sprung($0) }
        }
        grow(.closing)
        ignoresMouseEvents = true
        if !isKept { makeFirstResponder(nil) }
        guard isKeyWindow else { return }
        // Only a window that goes gives the keyboard back. So it goes and is here again in the same moment, without it.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            super.orderOut(nil)
            super.orderFrontRegardless()
        }
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        if way != .travelling || motion.isRunning { put(at: home) }
        if !isKept { (contentView, surface) = (nil, nil) }
    }

    private func sides(of box: CGRect) -> [CGFloat] { [box.minX, box.minY, box.maxX, box.maxY] }

    private func grow(_ direction: Way) {
        let opening = direction == .opening, start = square
        // A moving edge must not pause when somebody changes their mind.
        let delay = opening && !isVisible ? 0.025 : 0
        way = direction
        showing = surface?.pages.alphaValue ?? 1
        surface?.settled = .init(size: home.size, scales: true)
        room = home.insetBy(dx: -8, dy: -8)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(home) }) { room = room.intersection(screen.frame) }
        // When the destination itself changes we can already be outside it.
        if isVisible { room = room.union(frame) }
        for (i, target) in sides(of: opening ? home : start.frame).enumerated() {
            let along = (i % 2 == 1) == start.vertical
            if opening { edges[i].spring = along ? .init(response: 0.30, damping: 0.86) : .init(response: 0.36, damping: 0.92) }
            else { edges[i].spring = along ? .init(response: 0.24, damping: 1) : .quick }
            edges[i].aim(at: target, now: along ? 0 : delay)
        }
        show(at: 0)
        go()
    }

    private func go() {
        guard let view = contentView else { put(at: home); return }
        motion.run(on: view) { [weak self] _, time in
            guard let self else { return false }
            for i in edges.indices { edges[i].advance(to: time) }
            show(at: time)
            if way == .closing { return solidity > 0 && time < 0.30 }
            return (way == .travelling || time < 0.60) && !edges.allSatisfy { $0.isAtRest() }
        } finished: { [weak self] in
            guard let self else { return }
            if way == .closing { orderOut(nil) } else { put(at: home) }
        }
    }

    private func show(at time: Double) {
        // Windows sit on whole points. Each edge is rounded for itself, or one that keeps still would shake.
        let x = edges[0].value.rounded(), y = edges[1].value.rounded()
        var box = CGRect(x: x, y: y, width: edges[2].value.rounded() - x, height: edges[3].value.rounded() - y)
        if way != .travelling { box = box.intersection(room) }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if frame != box { setFrame(box, display: true) }
        guard way != .travelling else { return }
        let width = (box.width - 28) / (home.width - 28), height = (box.height - 28) / (home.height - 28)
        let glow = min(1, max(0, 1 - min(width, height)))
        let opacity: CGFloat
        if way == .closing {
            opacity = showing * max(0, 1 - time / 0.08)
            if max(box.width, box.height) < 40, time > 0 { solidity = max(0, solidity - 0.5) }
        } else {
            // The recorder is barely taller than the square.
            let visible = max(0, min(1, (box.height / home.height - 1 / 3) * 2.4, (box.width - 28) / 12))
            opacity = min(visible, showing + time / 0.08)
            if time > 0 { solidity = min(1, solidity + 0.5) }
        }
        surface?.shine(glow, showing: opacity)
        alphaValue = solidity
    }

    /// Somebody takes hold of an edge.
    override func setFrame(_ frame: NSRect, display: Bool) {
        if inLiveResize {
            if motion.isRunning { stop() }
            home = frame
        }
        super.setFrame(frame, display: display)
    }

    // MARK: Keys

    override func isAccessibilityElement() -> Bool { way != .closing && super.isAccessibilityElement() }
    override func accessibilityChildren() -> [Any]? { way == .closing ? [] : super.accessibilityChildren() }
    override var canBecomeKey: Bool { takesKeys && way != .closing }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel() }

    /// Called with 1 for Tab and -1 for Shift-Tab. Text fields use Tab themselves, so it has to be caught before they see it.
    var onTab: ((Int) -> Void)?
    var onArrow: ((Int) -> Bool)?
    /// Whether ⌘ and nothing else is held down.
    var onCommand: ((Bool) -> Void)?
    /// Backspace in an empty field.
    var onBack: (() -> Bool)?
    /// The field for paragraphs that has the keyboard here. See `takesParagraphs`.
    weak var paragraphs: (any ParagraphField)?
    /// AppKit only knows ⌥Return for a new line, and ends every field with the others, however tall it is.
    private func startsLine(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76, paragraphs != nil, let field = firstResponder as? NSTextView, !field.hasMarkedText(),
              ([.shift] + (paragraphs?.withCommand == true ? [.command] : [])).contains(event.modifierFlags.intersection([.command, .control, .option, .shift])) else { return false }
        if paragraphs?.formats == true { apply(Formatting.newLine(field.string, field.selectedRange()), to: field) } else { field.insertNewlineIgnoringFieldEditor(nil) }
        return true
    }
    private func formats(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, paragraphs?.formats == true, firstResponder is NSTextView, let kind = Formatting(event) else { return false }
        if !event.isARepeat { format(kind) }
        return true
    }
    func format(_ kind: Formatting) {
        if let field = firstResponder as? NSTextView, !field.hasMarkedText() { apply(kind.change(field.string, field.selectedRange()), to: field) }
    }
    /// As if it had been typed, so that ⌘Z takes it back.
    private func apply(_ change: Formatting.Change, to field: NSTextView) {
        if change.range.length > 0 || !change.words.isEmpty { field.insertText(change.words, replacementRange: change.range) }
        field.setSelectedRange(change.selection)
    }
    // With ⌘ it is offered here first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { startsLine(event) || formats(event) || super.performKeyEquivalent(with: event) }
    /// A Return that is still held down counts once.
    var takesHeldReturn = true
    var onResignKey: (() -> Void)?
    override func resignKey() { super.resignKey(); onCommand?(false); onResignKey?() }
    override func sendEvent(_ event: NSEvent) {
        guard way != .closing else { return }
        // Whoever clicks while it still opens aims at where things will be. So they are there at once.
        if way == .opening, motion.isRunning, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            let point = convertPoint(toScreen: event.locationInWindow)
            motion.finish()
            if let click = NSEvent.mouseEvent(with: event.type, location: convertPoint(fromScreen: point), modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                              windowNumber: windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) {
                super.sendEvent(click)
                return
            }
        }
        // Fields know Escape themselves. As long as none of them has the keyboard, nobody else may listen to it.
        if event.type == .keyDown, event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .control, .option]), !(firstResponder is NSTextView) { onCancel(); return }
        if event.type == .keyDown, event.keyCode == 125 || event.keyCode == 126,
           event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
           let field = firstResponder as? NSTextView, !field.hasMarkedText(),
           onArrow?(event.keyCode == 125 ? 1 : -1) == true { return }
        if event.type == .keyDown, event.keyCode == 51, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
           let field = firstResponder as? NSTextView, field.string.isEmpty, onBack?() == true { return }
        if startsLine(event) || formats(event) { return }
        if event.type == .flagsChanged { onCommand?(event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command) }
        if !takesHeldReturn, event.type == .keyDown, event.isARepeat, event.keyCode == 36 || event.keyCode == 76 { return }
        if let onTab, event.type == .keyDown, event.keyCode == 48, (firstResponder as? NSTextView)?.hasMarkedText() != true, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            onTab(event.modifierFlags.contains(.shift) ? -1 : 1)
            return
        }
        super.sendEvent(event)
    }
}

enum Placement {
    /// A hand that trembles right on the middle shouldn't keep turning the figure back and forth.
    static func onRight(_ icon: CGRect, in display: CGRect, was before: Bool?) -> Bool {
        if let before, abs(icon.midX - display.midX) <= 8 { return before }
        return icon.midX >= display.midX
    }

    /// Puts a window next to the icon: above it when there is room, otherwise below, and always fully on screen.
    static func frame(size: CGSize, beside icon: CGRect, in screen: CGRect, gap: CGFloat = 6, margin: CGFloat = 10) -> CGRect {
        let area = screen.insetBy(dx: margin, dy: margin)
        let size = CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
        var x = icon.midX > screen.midX ? icon.maxX - size.width : icon.minX
        var y: CGFloat
        let above = icon.maxY + gap, below = icon.minY - gap - size.height
        if above + size.height <= area.maxY { y = above } else if below >= area.minY { y = below } else {
            // Too tall for either side, so it goes beside the icon.
            y = min(max(icon.midY - size.height / 2, area.minY), area.maxY - size.height)
            let left = icon.minX - gap - size.width
            x = left >= area.minX ? left : icon.maxX + gap
        }
        x = min(max(x, area.minX), area.maxX - size.width)
        y = min(max(y, area.minY), area.maxY - size.height)
        return CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size)
    }

    static func id(of screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return String(number) }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// Bottom right, clear of the edge.
    static let standard = IconPlace(display: "", fromRight: true, fromTop: false, x: 18, y: 18)

    /// Where the icon goes on the screens connected right now.
    static func origin(for place: IconPlace?, size: CGSize, screens: [(id: String, frame: CGRect, visible: CGRect)]) -> CGPoint {
        guard let main = screens.first else { return .zero }
        guard let place, let screen = screens.first(where: { $0.id == place.display }) else { return point(standard, size, main.visible) }
        return clamped(point(place, size, screen.frame), size, screen.frame)
    }

    private static func point(_ place: IconPlace, _ size: CGSize, _ area: CGRect) -> CGPoint {
        CGPoint(x: place.fromRight ? area.maxX - place.x - size.width : area.minX + place.x, y: place.fromTop ? area.maxY - place.y - size.height : area.minY + place.y)
    }

    static func clamped(_ origin: CGPoint, _ size: CGSize, _ area: CGRect) -> CGPoint {
        CGPoint(x: min(max(origin.x, area.minX), max(area.minX, area.maxX - size.width)), y: min(max(origin.y, area.minY), max(area.minY, area.maxY - size.height)))
    }

    /// How far something can go from where it is: to the edges of the display it is on, and past those that lead to another one.
    /// `hand` is where the pointer is, which decides about something that is between two displays.
    static func room(around thing: CGRect, hand: CGPoint? = nil, displays: [CGRect]) -> CGRect {
        func shared(_ a: CGRect) -> CGFloat { let common = a.intersection(thing); return common.isNull ? 0 : common.width * common.height }
        let middle = hand ?? CGPoint(x: thing.midX, y: thing.midY)
        guard var room = displays.first(where: { $0.contains(middle) }) ?? displays.max(by: { shared($0) < shared($1) }) else { return thing }
        let home = room
        // A display counts as a way out only if the whole thing fits through.
        func isLevel(_ other: CGRect) -> Bool { other.minY <= thing.minY + 1 && other.maxY >= thing.maxY - 1 }
        func isInLine(_ other: CGRect) -> Bool { other.minX <= thing.minX + 1 && other.maxX >= thing.maxX - 1 }
        for _ in displays {
            for other in displays where other != home {
                if isLevel(other), abs(other.maxX - room.minX) < 1 { room = CGRect(x: other.minX, y: room.minY, width: room.maxX - other.minX, height: room.height) }
                if isLevel(other), abs(other.minX - room.maxX) < 1 { room.size.width = other.maxX - room.minX }
                if isInLine(other), abs(other.maxY - room.minY) < 1 { room = CGRect(x: room.minX, y: other.minY, width: room.width, height: room.maxY - other.minY) }
                if isInLine(other), abs(other.minY - room.maxY) < 1 { room.size.height = other.maxY - room.minY }
            }
        }
        return room
    }

    /// Remembers a position by its distance from the nearest corner.
    static func place(of icon: CGRect, on screen: (id: String, frame: CGRect)) -> IconPlace {
        let right = icon.midX > screen.frame.midX, top = icon.midY > screen.frame.midY
        return IconPlace(display: screen.id, fromRight: right, fromTop: top, x: right ? screen.frame.maxX - icon.maxX : icon.minX - screen.frame.minX,
                         y: top ? screen.frame.maxY - icon.maxY : icon.minY - screen.frame.minY)
    }
}

extension AppModel {
    /// Verso floats next to the app you are in and never takes its place. macOS sometimes makes it the active app anyway, for
    /// example right after launch, and then your typing would go nowhere. Unless a window or dialog needs it, focus goes back.
    func stepBack() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            if let self, !isChoosing { returnKeyboard() }
        }
    }

    func choose(with picker: NSOpenPanel, prompt: String, use: @escaping (URL) -> Void) {
        guard !isChoosing else { return }
        picker.prompt = prompt
        isChoosing = true
        presentPicker(picker) { [weak self] response in
            self?.isChoosing = false
            if response == .OK, let self, let url = picked(picker) { use(url) }
        }
    }
}
