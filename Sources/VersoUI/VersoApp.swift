import AppKit
import VersoCore

/// The application itself: no Dock icon and no windows of its own beyond the floating ones.
@MainActor
public final class VersoApp: NSObject, NSApplicationDelegate {
    private var controller: Controller?
    private var signals: [any DispatchSourceSignal] = []

    /// Two copies still launching can see each other. They must agree on which one stays.
    static func yields(to other: pid_t, launched: Bool, own: pid_t) -> Bool {
        other != own && (launched || other < own)
    }

    public static func main() {
        SmoothJob.runIfAsked()
        let app = NSApplication.shared
        keepItSimple()
        // A second copy would fight over the same data. The first one is brought forward instead. With its own data folder
        // it can do no harm, which is how a new build is tried out next to the installed one.
        if ProcessInfo.processInfo.environment["VERSO_HOME"] == nil, let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated && yields(to: $0.processIdentifier, launched: $0.isFinishedLaunching, own: getpid()) }) {
            other.activate()
            exit(0)
        }
        let delegate = VersoApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = menu()
        withExtendedLifetime(delegate) { app.run() }
    }

    /// Two habits of macOS that are in the way here. This only counts for this app, and does no harm should macOS stop asking for it.
    ///
    /// Whenever a text field gets the keyboard, it looks for login codes to fill in, and makes a window for them each time. Nothing
    /// here is a login. And while a mouse is connected, scroll bars are always there: they take their width from a window that is
    /// small already, so texts wrap and end below its edge. Whoever has chosen that in System Settings still gets them.
    static func keepItSimple() { UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicControllerEnabled": false, "AppleShowScrollBars": "WhenScrolling"]) }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        do { controller = try Controller() } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Verso can’t open its data"
            if error is Controller.NewerDatabase {
                alert.informativeText = "A newer version of Verso saved this database. Update Verso to open it. Your data is still in \(Home.standard.root.path)."
            } else {
                alert.informativeText = "\(error)\n\nThe folder is \(Home.standard.root.path). Check that the disk isn’t full and that you can write there."
            }
            alert.addButton(withTitle: "Show Folder")
            alert.addButton(withTitle: "Quit")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Home.standard.root) }
            // Counts as a normal exit, so it is not started again and again.
            exit(0)
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Being told to stop from outside, by an update or when logging out, ends the app properly, with everything saved.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.resume()
            signals.append(source)
        }
        controller?.start()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller?.unhide()
        controller?.showPanel()
        return false
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        let model = controller.model
        model.flush()
        guard model.events.busy else { return .terminateNow }
        model.settleEvents()
        Task {
            let done = await model.events.finish()
            // A calendar draft cannot join the other drafts on disk. Give its owner the last word.
            if model.events.unfinished {
                let alert = NSAlert()
                alert.messageText = "Keep working on your calendar?"
                alert.informativeText = "Unfinished event drafts stay in memory. Quitting will discard them."
                alert.addButton(withTitle: "Keep editing")
                alert.addButton(withTitle: "Discard drafts and quit")
                if alert.runModal() == .alertSecondButtonReturn {
                    sender.reply(toApplicationShouldTerminate: true)
                    return
                }
                if !model.events.capture.isEmpty { controller.showCapture(.event) }
                else { controller.showPanel(.calendar) }
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            if !done { controller.showPanel(.calendar) }
            sender.reply(toApplicationShouldTerminate: done)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) { controller?.stop() }
    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Never seen, but it is what makes ⌘C, ⌘V and ⌘Z work in text fields.
    static func menu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [(String, Selector, String)]) {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            item.submenu = menu
            main.addItem(item)
        }
        submenu("Verso", [("Quit Verso", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                         ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        return main
    }
}
