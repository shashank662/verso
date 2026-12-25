import AppKit

/// macOS has no public way to put a window above the lock screen. If any of this goes away,
/// the choice disappears from Settings and the ordinary icon stays where it is.
@MainActor
final class SkyLight {
    static let shared = SkyLight()
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let library, let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    private typealias Main = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int, CFDictionary?) -> UInt64
    private typealias Level = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private let main: Main, create: Create, level: Level, show: Show, add: Add
    private(set) var space: UInt64 = 0
    private(set) lazy var connection = main()

    private init?() {
        guard let main = Self.symbol("SLSMainConnectionID", as: Main.self),
              let create = Self.symbol("SLSSpaceCreate", as: Create.self),
              let level = Self.symbol("SLSSpaceSetAbsoluteLevel", as: Level.self),
              let show = Self.symbol("SLSShowSpaces", as: Show.self),
              let add = Self.symbol("SLSSpaceAddWindowsAndRemoveFromSpaces", as: Add.self) else { return nil }
        (self.main, self.create, self.level, self.show, self.add) = (main, create, level, show, add)
    }

    func lift(_ window: NSWindow) -> Bool {
        guard window.windowNumber > 0, connection != 0 else { return false }
        if space == 0 { space = create(connection, 1, nil) }
        // The lock screen is at 300. Reuse one space however often the lid is opened and closed.
        guard space != 0, level(connection, space, 400) == 0 else { return false }
        // On macOS 27 both calls return 3 even on success (checked by reading the space back in VersoCheck sky).
        func worked(_ result: Int32) -> Bool { result == 0 || result == 3 }
        guard worked(show(connection, [space] as CFArray)) else { return false }
        return worked(add(connection, space, [window.windowNumber] as CFArray, 7))
    }
}

/// Only the resting figure may be seen by somebody walking past. Give it a window of its own,
/// with no connection to the alerts, speech bubble or stage.
@MainActor
final class LockScreen {
    var lift: (IconWindow) -> Bool = { _ in false }
    var isLocked: () -> Bool = Presence.isLocked
    lazy var workspace = NSWorkspace.shared.notificationCenter
    private var observers: [any NSObjectProtocol] = []
    private var window: IconWindow?
    private var leaving: Task<Void, Never>?
    private(set) var motion: MotionPolicy?

    func show(_ original: IconWindow, movement: Preferences.Motion) {
        leaving?.cancel()
        leaving = nil
        guard window == nil else { return }
        let copy = IconWindow(size: original.icon.size)
        copy.title = ""
        copy.ignoresMouseEvents = true
        copy.canBecomeVisibleWithoutLogin = true
        copy.setAccessibilityElement(false)
        copy.icon.setAccessibilityElement(false)
        copy.icon.unregisterDraggedTypes()
        window = copy
        refresh(original)
        // A deferred window gets its number only once it has been ordered in.
        copy.orderFrontRegardless()
        guard lift(copy) else { hide(); return }

        let policy = MotionPolicy { [weak copy] in copy?.icon.setMoving($0) }
        policy.motion = movement
        policy.start(window: nil, workspace: workspace)
        motion = policy
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            })
        }
    }

    func refresh(_ original: IconWindow) {
        guard let window else { return }
        window.setFrame(original.anchor.insetBy(dx: -IconWindow.margin, dy: -IconWindow.margin), display: false)
        window.icon.dress(like: original.icon)
    }

    /// The unlock message can get lost, especially across sleep.
    func check() {
        if window != nil, !isLocked() { hide() }
    }

    func unlock() {
        guard window != nil, leaving == nil else { return }
        leaving = Task { [weak self] in
            // Stay until the desktop has faded back in.
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        leaving?.cancel()
        leaving = nil
        observers.forEach { workspace.removeObserver($0) }
        observers = []
        motion?.stop()
        motion = nil
        window?.close()
        window = nil
    }
}
