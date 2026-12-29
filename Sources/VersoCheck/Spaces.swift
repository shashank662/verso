import AppKit
import VersoCore

/// Does to a hidden window what macOS does now and then. There is no public way, so this is only for the checks.
@MainActor
enum Spaces {
    static func leaveOut(_ window: NSWindow) async throws {
        typealias Connection = @convention(c) () -> Int32
        typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
        typealias Remove = @convention(c) (Int32, CFArray, CFArray) -> Void
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "CGSMainConnectionID"), let displays = dlsym(library, "CGSCopyManagedDisplaySpaces"),
              let remove = dlsym(library, "CGSRemoveWindowsFromSpaces") else { throw CheckProblem("macOS has no way any more to leave a window out of a space") }
        let id = unsafeBitCast(connection, to: Connection.self)()
        let all = unsafeBitCast(displays, to: Displays.self)(id)?.takeRetainedValue() as? [[String: Any]] ?? []
        let current = all.compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int }
        // macOS 27 takes no window out that belongs on every space, and needs a moment to hear that this one no longer does.
        window.collectionBehavior = []
        try? await Task.sleep(for: .milliseconds(150))
        unsafeBitCast(remove, to: Remove.self)(id, [window.windowNumber] as CFArray, current as CFArray)
        // AppKit hears of it a moment later.
        for _ in 0..<40 where window.isOnActiveSpace { try? await Task.sleep(for: .milliseconds(50)) }
        guard !window.isOnActiveSpace else { throw CheckProblem("The window stayed where it was") }
    }
}
