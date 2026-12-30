import AppKit
import VersoCore

/// The application itself: no Dock icon and no windows of its own beyond the floating ones.
@MainActor
public final class VersoApp: NSObject, NSApplicationDelegate {
    private var controller: Controller?
    /// Here early, because macOS hands over a click on a notification as soon as the app has started.
    private lazy var notifier = SystemNotifier()
    private var startsAgain = false
    /// What this start has done about a backup.
    private var change = Restore.Change.none
    private var signals: [any DispatchSourceSignal] = []

    /// On a disk image, or in the place where macOS runs a fresh download, start at login would point to something that is gone
    /// tomorrow.
    static func needsMoving(path: String, readOnly: Bool) -> Bool { readOnly || path.contains("/AppTranslocation/") }

    /// Said whenever somebody opens a Verso that can stay where it is, for the notice below.
    private static let opened = Notification.Name("local.verso.opened")
    private static func sayOpened() { DistributedNotificationCenter.default().postNotificationName(opened, object: nil, userInfo: nil, deliverImmediately: true) }

    /// Before anything is opened, and even if an installed copy is running. Without a place in the Dock this is above all other
    /// windows. With one, macOS shows it only once Verso is in front.
    private static func askToBeMoved() -> Never {
        let app = NSApplication.shared, alert = NSAlert()
        alert.messageText = "Move Verso to your Applications folder first"
        alert.informativeText = "Then open it from there. It couldn’t start with your Mac from here."
        alert.addButton(withTitle: "Quit")
        DistributedNotificationCenter.default().addObserver(forName: opened, object: nil, queue: .main) { _ in exit(0) }
        app.activate()
        alert.runModal()
        exit(0)
    }

    public static func main() {
        Outside.unlock()
        let bundle = Bundle.main.bundleURL, volume = try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        if !Home.isTrial, needsMoving(path: bundle.path, readOnly: volume?.volumeIsReadOnly == true) { askToBeMoved() }
        SmoothJob.runIfAsked()
        let app = NSApplication.shared
        keepItSimple()
        sayOpened()
        // A second copy would fight over the same data. The first one is brought forward instead. With its own data folder
        // it can do no harm, which is how a new build is tried out next to the installed one.
        let others = (Bundle.main.bundleIdentifier.map(NSRunningApplication.runningApplications(withBundleIdentifier:)) ?? []).filter { $0.processIdentifier != getpid() }
        if !(Home.standard.claim() ?? others.allSatisfy { !$0.isFinishedLaunching && getpid() < $0.processIdentifier }) {
            for other in others { other.activate() }
            // It may be on its way out and still saving something.
            guard Home.standard.claim(within: EventBook.patience + 3) == true else { exit(0) }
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
        _ = notifier
        // An encrypted folder has to be unlocked first. macOS asks for that only once the app is running.
        do { change = try Restore.finish(.standard) } catch { cannotOpen(error) }
        // Neither are passwords from a backup brought into the Keychain while the app stands still.
        if (try? Vault.state()) == .off, !Restore.owesSignIns(.standard) { open() }
    }

    private func open() {
        do { controller = try Controller(notifier: notifier) } catch { cannotOpen(error) }
    }

    private func cannotOpen(_ error: any Error) -> Never {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Verso can’t open its data"
        if error is Controller.NewerDatabase {
            alert.informativeText = "A newer version of Verso saved this database. Update Verso to open it. Your data is still in \(Home.standard.root.path)."
        } else {
            alert.informativeText = "\(error.plainReason)\n\nThe folder is \(Home.standard.root.path)." + (error.knownReason == nil ? " Check that the disk isn’t full and that you can write there." : "")
        }
        alert.addButton(withTitle: "Show Folder")
        alert.addButton(withTitle: "Quit")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { Outside.open(Home.standard.root) }
        // Counts as a normal exit, so it is not started again and again.
        exit(0)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await MaccyReader.clean() }
        signals = Self.quitOnSignal()
        if let controller { controller.start(); tellAboutFailure() } else { Task { await unlock() } }
    }

    private func unlock() async {
        let home = Home.standard
        await Unlocking.run(home)
        var trouble: (any Error)?
        do { try await Unlocking.away { try Vault.settle(home) } } catch { trouble = error }
        // Before anything looks for a token.
        let signIns = await Task.detached { Restore.bringSignIns(home, to: KeychainSecrets(home: home)) }.value
        open()
        controller?.start()
        if change == .restored { controller?.tellAboutRestore(signIns) } else if [.done, .lost].contains(signIns) { controller?.tellAboutSignIns(signIns) }
        tellAboutFailure()
        if let trouble { controller?.tellAboutConverting(trouble) }
    }

    private func tellAboutFailure() { if change == .failed { controller?.tellAboutFailedRestore() } }

    func restart() {
        // Moved or thrown away meanwhile, there would be nothing to start again.
        guard let program = Bundle.main.executablePath, FileManager.default.isExecutableFile(atPath: program) else {
            controller?.model.say("Quit Verso and open it again to finish.")
            return
        }
        startsAgain = true
        NSApp.terminate(nil)
    }

    /// The new one waits until this one has let go of the data. Whoever macOS keeps running is started by macOS again, which it does
    /// after every exit that isn’t a success.
    private func startAgain() {
        if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == LoginItem.label { exit(1) }
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = ["-n", Bundle.main.bundlePath]
        try? open.run()
        open.waitUntilExit()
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
        Self.sayOpened()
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
        guard model.events.busy || model.notebook.hasUnsavedEdit || model.notebook.maccy.isBusy else { return .terminateNow }
        if model.events.busy { model.settleEvents() }
        Task {
            await model.notebook.maccy.stopForQuit()
            let eventsSaved = model.events.busy ? await model.events.finish(byHand: manual) : true
            let notebook = model.notebook.hasUnsavedEdit
            if eventsSaved && !notebook {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            NSApp.activate()
            let alert = Self.quitQuestion(notebook: notebook)
            let quit = alert.runModal() == .alertSecondButtonReturn
            if !quit {
                if notebook {
                    model.notebook.dismissOverlays()
                    model.notebook.query = ""
                    model.notebook.inBooks = true
                }
                controller.showPanel(notebook ? .notebook : .calendar)
            }
            if !quit { startsAgain = false }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    static func quitQuestion(notebook: Bool = false) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = notebook ? "Your notebook changes couldn’t be saved." : "Keep editing your event?"
        alert.informativeText = "Quitting will discard your unsaved changes."
        alert.addButton(withTitle: notebook ? "Go back" : "Keep editing")
        alert.addButton(withTitle: "Discard changes and quit")
        alert.window.level = AppModel.abovePanel
        return alert
    }

    public func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        if startsAgain { startAgain() }
    }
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
