import AppKit

/// Does to a hidden window what macOS does now and then. There is no public way, so this is only for the checks.
@MainActor
enum Spaces {
    static func leaveOut(_ window: NSWindow) async -> Bool {
        typealias Connection = @convention(c) () -> Int32
        typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
        typealias Remove = @convention(c) (Int32, CFArray, CFArray) -> Void
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "CGSMainConnectionID"), let displays = dlsym(library, "CGSCopyManagedDisplaySpaces"),
              let remove = dlsym(library, "CGSRemoveWindowsFromSpaces") else { return false }
        let id = unsafeBitCast(connection, to: Connection.self)()
        let all = unsafeBitCast(displays, to: Displays.self)(id)?.takeRetainedValue() as? [[String: Any]] ?? []
        let current = all.compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int }
        guard !current.isEmpty else { return false }
        unsafeBitCast(remove, to: Remove.self)(id, [window.windowNumber] as CFArray, current as CFArray)
        // AppKit hears of it a moment later.
        for _ in 0..<40 where window.isOnActiveSpace { try? await Task.sleep(for: .milliseconds(50)) }
        return !window.isOnActiveSpace
    }
}
