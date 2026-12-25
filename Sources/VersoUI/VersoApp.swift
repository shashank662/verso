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

    static func needsMoving(path: String, readOnly: Bool, customHome: Bool) -> Bool {
        !customHome && (readOnly || path.contains("/AppTranslocation/"))
    }

    public static func main() {
        let customHome = ProcessInfo.processInfo.environment["VERSO_HOME"] != nil
        let bundle = Bundle.main.bundleURL
        let readOnly = try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly
        // Explain even if an installed copy is running, before handing over to it or opening any data.
        if needsMoving(path: bundle.path, readOnly: readOnly == true, customHome: customHome) {
            let app = NSApplication.shared
            // With a place in the Dock it can be found again when another window covers it.
            app.setActivationPolicy(.regular)
            let alert = NSAlert()
            alert.messageText = "Move Verso to your Applications folder first"
            alert.informativeText = "Then open it from there. It couldn’t start with your Mac from here."
            alert.addButton(withTitle: "Quit")
            app.activate()
            alert.runModal()
            exit(0)
        }
        SmoothJob.runIfAsked()
        let app = NSApplication.shared
        keepItSimple()
        // A second copy would fight over the same data. The first one is brought forward instead. With its own data folder
        // it can do no harm, which is how a new build is tried out next to the installed one.
        if !customHome, let id = Bundle.main.bundleIdentifier,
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
        signals = Self.quitOnSignal()
        controller?.start()
    }

    static func quitOnSignal() -> [any DispatchSourceSignal] {
        [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                // AppKit can wait for a save in a nested run loop. Leave the main queue free for the reply.
                RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            }
            source.resume()
            return source
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller?.unhide()
        controller?.showPanel()
        return false
    }

    private var byHand = false

    @objc func quitByHand(_ sender: Any?) {
        byHand = true
        NSApp.terminate(sender)
        byHand = false
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        let model = controller.model, manual = byHand
        model.flush()
        guard model.events.busy else { return .terminateNow }
        model.settleEvents()
        Task {
            if await model.events.finish(byHand: manual) {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            NSApp.activate()
            let alert = Self.quitQuestion()
            let quit = alert.runModal() == .alertSecondButtonReturn
            if !quit { controller.showPanel(.calendar) }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    static func quitQuestion() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Keep editing your event?"
        alert.informativeText = "Quitting will discard your unsaved changes."
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Discard changes and quit")
        alert.window.level = AppModel.abovePanel
        return alert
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
        submenu("Verso", [("Quit Verso", #selector(VersoApp.quitByHand(_:)), "q")])
        submenu("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                         ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        return main
    }
}
