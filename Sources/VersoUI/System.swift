import AppKit
import VersoCore

/// The agent supervises the copy it starts at login. It can’t take over a running copy.
///
/// A plain launch agent is used because it works for an app built on this Mac without a paid developer certificate.
enum LoginItem {
    static let label = "local.verso"
    private static var file: URL { URL.libraryDirectory.appending(path: "LaunchAgents/\(label).plist") }

    static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func set(_ on: Bool) throws {
        guard on else {
            if isOn { try FileManager.default.removeItem(at: file) }
            return
        }
        guard let program = Bundle.main.executablePath else { return }
        let agent: [String: Any] = [
            "Label": label,
            "ProgramArguments": [program],
            "RunAtLoad": true,
            // Only after a crash. Choosing Quit counts as success and is respected.
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 30,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": label,
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    /// Follows the app when it has been moved to another folder. One that is only tried out, with data of its own, leaves it alone.
    static func repair() {
        guard ProcessInfo.processInfo.environment["VERSO_HOME"] == nil, isOn, let data = try? Data(contentsOf: file), let agent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              (agent["ProgramArguments"] as? [String])?.first != Bundle.main.executablePath else { return }
        try? set(true)
    }
}

/// Makes the `verso` command available in the terminal.
enum CommandTool {
    private static var tool: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/verso") }
    private static var folders: [URL] { [URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin"), URL.homeDirectory.appending(path: ".local/bin")] }

    /// Another program may have the same name. If the app it leads to is gone, its name has to do.
    private static func isOurs(_ link: URL) -> Bool {
        guard let path = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return false }
        if path == tool.path { return true }
        let inside = "/Contents/Helpers/verso"
        guard path.hasSuffix("/Verso.app" + inside) else { return false }
        return !FileManager.default.fileExists(atPath: path) || Bundle(path: String(path.dropLast(inside.count)))?.bundleIdentifier == "local.verso"
    }

    static var installed: URL? { folders.map { $0.appending(path: "verso") }.first { isOurs($0) && FileManager.default.fileExists(atPath: $0.path) } }
    static var isInstalled: Bool { installed != nil }

    /// Returns where it went.
    static func install() throws -> URL {
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { throw CheckProblem("The command is missing from the app. Build it again with build.sh.") }
        for folder in folders where FileManager.default.isWritableFile(atPath: folder.path) {
            let link = folder.appending(path: "verso")
            if isOurs(link) { try FileManager.default.removeItem(at: link) }
            // Someone else's program of the same name is left alone.
            else if FileManager.default.fileExists(atPath: link.path) { continue }
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
            return link
        }
        throw CheckProblem("No folder for commands is writable. Add this to your PATH instead: \(tool.deletingLastPathComponent().path)")
    }

    static func remove() { if let installed { try? FileManager.default.removeItem(at: installed) } }
}

/// Notices when the app keeps crashing right after it starts, which could otherwise go on forever now that it is
/// restarted automatically. Start with outside files and unfinished work put aside in case one of them caused it.
struct LaunchGuard {
    let file: URL

    /// Records this start. True when the last ones all ended within a minute.
    func isCrashLooping(now: Date = .now) -> Bool {
        let recent = starts().filter { now.timeIntervalSince($0) < 300 } + [now]
        try? recent.map { String($0.timeIntervalSince1970) }.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        return recent.count > 3
    }

    /// Called once the app has been up for a while, or quits normally.
    func isFine() { try? FileManager.default.removeItem(at: file) }

    private func starts() -> [Date] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { Double($0) }.map(Date.init(timeIntervalSince1970:))
    }
}

/// Decides whether the icon may move. It holds still whenever nobody could see it or the battery matters more.
@MainActor
final class MotionPolicy {
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private var isScreenOn = true, isSessionActive = true, isVisible = true
    var isHovering = false { didSet { if oldValue != isHovering { update() } } }
    var motion: Preferences.Motion = .always { didSet { if oldValue != motion { update() } } }
    private(set) var isMoving = false
    private let onChange: (Bool) -> Void

    init(onChange: @escaping (Bool) -> Void) { self.onChange = onChange }

    func start(window: NSWindow?, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        isScreenOn = CGDisplayIsAsleep(CGMainDisplayID()) == 0
        let center = NotificationCenter.default
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.isScreenOn = false }
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.isScreenOn = true }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.isSessionActive = false }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.isSessionActive = true }
        on(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { _ in }
        on(center, .NSProcessInfoPowerStateDidChange) { _ in }
        on(center, ProcessInfo.thermalStateDidChangeNotification) { _ in }
        // Occlusion only means something on the desktop.
        if let window {
            on(center, NSWindow.didChangeOcclusionStateNotification, window) { [weak window] in $0.isVisible = window?.occlusionState.contains(.visible) ?? true }
        }
        update()
    }

    private func on(_ center: NotificationCenter, _ name: Notification.Name, _ object: AnyObject? = nil, _ change: @escaping @MainActor (MotionPolicy) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { change(self); self.update() } }
        }
        observers.append((center, token))
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    static var lowPowerForTests: Bool?

    /// Reduce Motion can still show one drawing on stage. Nothing runs in the background
    /// when the Mac is hot or saving power.
    static func allowsMotion(_ setting: Preferences.Motion, still: Bool = false) -> Bool {
        let info = ProcessInfo.processInfo
        return setting != .never && (still || !Motion.isReduced)
            && !(lowPowerForTests ?? info.isLowPowerModeEnabled) && info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    private func update() {
        let wanted = motion == .always || (motion == .hover && isHovering)
        let now = wanted && isScreenOn && isSessionActive && isVisible && Self.allowsMotion(motion)
        if now != isMoving { isMoving = now; onChange(now) }
    }
}
