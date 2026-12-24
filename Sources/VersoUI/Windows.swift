import AppKit
import SwiftUI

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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
    }

    // MARK: What it shows

    private(set) var surface: Surface?

    func fill(with content: NSView, corner: CGFloat, header: NSView? = nil, top: CGFloat = 0) {
        surface?.removeFromSuperview()
        surface = Surface(content, corner: corner, header: header, top: top)
        contentView = nil
        layGlass()
    }

    func empty() { (contentView, surface) = (nil, nil) }

    /// Puts the glass underneath, or leaves it out when nothing shines through anyway, which spares the graphics chip the work.
    func layGlass() {
        guard let surface else { return }
        let isSolid = Look.shared.isSolid
        surface.repaint()
        if contentView != nil, (contentView is NSGlassEffectView) != isSolid { return }
        (contentView as? NSGlassEffectView)?.contentView = nil
        guard !isSolid else { contentView = surface; return }
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = surface.layer?.cornerRadius ?? 0
        glass.contentView = surface
        contentView = glass
    }

    // MARK: Moving

    private let motion = Motion()
    /// Left, bottom, right and top. Every edge moves for itself, so one that stays where it is does not shake.
    private var edges: [Sprung] = []
    private var veil = Sprung(1, spring: .quick)
    /// Where the window belongs. While it is on its way, its frame is somewhere else.
    private(set) var home = CGRect.zero
    var isTravelling: Bool { motion.isRunning }

    /// Goes there at once.
    func put(at place: CGRect) {
        motion.stop()
        home = place
        surface?.settled = nil
        alphaValue = 1
        setFrame(place, display: isVisible)
    }

    /// Comes out of something next to it: slides the last bit of the way and fades in.
    func appear(at place: CGRect, outOf source: CGRect) {
        guard !isVisible else { travel(to: place); return }
        put(at: place)
        animationBehavior = .none
        // Everything is ready before the first picture, so nothing pops in on the way.
        contentView?.layoutSubtreeIfNeeded()
        guard !Motion.isReduced else { orderFrontRegardless(); return }
        let far = 16.0
        let (dx, dy) = place.minY >= source.maxY ? (0, -far) : place.maxY <= source.minY ? (0, far) : place.midX < source.midX ? (far, 0) : (-far, 0)
        edges = [place.minX + dx, place.minY + dy, place.maxX + dx, place.maxY + dy].map { Sprung($0) }
        veil = Sprung(0, spring: .quick)
        aim(at: place, now: 0)
        show()
        orderFrontRegardless()
        displayIfNeeded()
        go()
    }

    /// Slides and grows to another place. If it is still moving, it carries on from where it is, at the speed it has.
    func travel(to place: CGRect) {
        guard isVisible, !Motion.isReduced, !inLiveResize else { put(at: place); return }
        guard place != home || motion.isRunning else { return }
        home = place
        surface?.settled = .init(size: place.size, keepsRight: abs(place.maxX - frame.maxX) < abs(place.minX - frame.minX))
        if !motion.isRunning { edges = [frame.minX, frame.minY, frame.maxX, frame.maxY].map { Sprung($0) } }
        aim(at: place, now: motion.time)
        if !motion.isRunning { go() }
    }

    /// Fades away. The window itself is gone at once, and with it the keyboard: only its picture takes a moment longer.
    func leave() {
        guard isVisible else { return }
        motion.stop()
        surface?.settled = nil
        animationBehavior = Motion.isReduced ? .none : .documentWindow
        orderOut(nil)
    }

    private func aim(at place: CGRect, now: Double) {
        for (i, target) in [place.minX, place.minY, place.maxX, place.maxY].enumerated() { edges[i].aim(at: target, now: now) }
        veil.aim(at: 1, now: now)
    }

    private func go() {
        guard let view = contentView else { put(at: home); return }
        motion.run(on: view) { [weak self] _, time in
            guard let self else { return false }
            for i in edges.indices { edges[i].advance(to: time) }
            veil.advance(to: time)
            show()
            return !(edges.allSatisfy { $0.isAtRest() } && veil.isAtRest(within: 0.004))
        } finished: { [weak self] in
            guard let self else { return }
            put(at: home)
        }
    }

    private func show() {
        // Windows sit on whole points. Each edge is rounded for itself, or one that keeps still would shake.
        let x = edges[0].value.rounded(), y = edges[1].value.rounded()
        setFrame(CGRect(x: x, y: y, width: edges[2].value.rounded() - x, height: edges[3].value.rounded() - y), display: true)
        alphaValue = min(max(veil.value, 0), 1)
    }

    /// Somebody takes hold of an edge.
    override func setFrame(_ frame: NSRect, display: Bool) {
        if inLiveResize {
            if motion.isRunning { motion.stop(); alphaValue = 1 }
            surface?.settled = nil
            home = frame
        }
        super.setFrame(frame, display: display)
    }

    // MARK: Keys

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel() }

    /// Called with 1 for Tab and -1 for Shift-Tab. Text fields use Tab themselves, so it has to be caught before they see it.
    var onTab: ((Int) -> Void)?
    override func sendEvent(_ event: NSEvent) {
        // Fields know Escape themselves. As long as none of them has the keyboard, nobody else may listen to it.
        if event.type == .keyDown, event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .control, .option]), !(firstResponder is NSTextView) { onCancel(); return }
        if let onTab, event.type == .keyDown, event.keyCode == 48, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            onTab(event.modifierFlags.contains(.shift) ? -1 : 1)
            return
        }
        super.sendEvent(event)
    }
}

enum Placement {
    /// A small move across the middle shouldn't keep turning the figure back and forth.
    static func onRight(_ icon: CGRect, in display: CGRect, was before: Bool?) -> Bool {
        if let before, abs(icon.midX - display.midX) <= display.width * 0.04 { return before }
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
