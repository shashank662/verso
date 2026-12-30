import AppKit

/// Every way from Verso to the browser, the Finder and other apps goes through here.
///
/// It is shut until the installed app opens it. A test that forgets its stand-in then opens nothing on somebody's screen.
@MainActor
enum Outside {
    private(set) static var isOpen = false
    /// Only for the app itself.
    static func unlock() { isOpen = true }

    @discardableResult
    static func open(_ link: URL) -> Bool { isOpen && NSWorkspace.shared.open(link) }

    /// In this app, or in the usual one. False when that didn't work.
    static func open(_ link: URL, in app: URL?) async -> Bool {
        guard isOpen else { return false }
        let how = NSWorkspace.OpenConfiguration()
        if let app { return (try? await NSWorkspace.shared.open([link], withApplicationAt: app, configuration: how)) != nil }
        return (try? await NSWorkspace.shared.open(link, configuration: how)) != nil
    }

    static func start(_ app: URL) async -> Bool {
        guard isOpen else { return false }
        return (try? await NSWorkspace.shared.openApplication(at: app, configuration: .init())) != nil
    }

    /// Selects them in the Finder.
    static func show(_ files: [URL]) { if isOpen { NSWorkspace.shared.activateFileViewerSelecting(files) } }
}
