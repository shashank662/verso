import AppKit
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor
struct ControllerObservationTests {
    private final class QuietNotifier: Notifier {
        var onResponse: (NotificationResponse) -> Void = { _ in }
        func isAllowed() async -> Bool? { false }
        func ask() async -> Bool { false }
        func hasBooked(_ ring: PlannedRing) -> Bool { false }
        func plan(_ rings: [PlannedRing], sound: Bool, replacing: Bool) {}
        func post(_ alert: Alert, sound: Bool, refused: @escaping @MainActor () -> Void) {}
        func post(summary: String, body: String, sound: Bool, refused: @escaping @MainActor () -> Void) {}
        func showWhileLocked(_ copies: [LockedCopy]) {}
        func clearReminders(where isOver: @escaping @MainActor (Int, String) -> Bool) {}
    }

    private struct NoPhone: PhoneLine {
        func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
            Testing.Issue.record("Unexpected phone message")
            return .delivered
        }
    }

    @Test func onlyTemporaryCopiesNeedMoving() {
        #expect(VersoApp.needsMoving(path: "/Volumes/Verso/Verso.app", readOnly: true))
        #expect(VersoApp.needsMoving(path: "/private/var/folders/x/AppTranslocation/123/d/Verso.app", readOnly: false))
        #expect(!VersoApp.needsMoving(path: "/Volumes/My drive/Verso.app", readOnly: false))
        #expect(!VersoApp.needsMoving(path: "/Applications/MyAppTranslocation/Verso.app", readOnly: false))
    }

    /// Nothing looks at the processes behind a closed lid, a locked screen or a dark display.
    @Test func thisMacRestsWhenNobodyCanSeeIt() throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-rest-\(UUID())", directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let controller = try Controller(home: home, notifier: QuietNotifier(), secrets: MemorySecrets(), pushover: NoPhone(), isTest: true)
        defer { controller.stop() }
        controller.start()
        let mac = controller.model.mac, off = NSWorkspace.screensDidSleepNotification
        #expect(mac.isOn && !mac.isResting)
        controller.lockChanged(true); #expect(mac.isResting)
        controller.lockChanged(false); #expect(!mac.isResting)
        controller.sightChanged(off, isGone: true); #expect(mac.isResting)
        controller.lockChanged(true); controller.sightChanged(off, isGone: false); #expect(mac.isResting, "the display is on, but it is still locked")
        controller.lockChanged(false); #expect(!mac.isResting)
        controller.sightChanged(NSWorkspace.sessionDidResignActiveNotification, isGone: true)
        controller.resumeIfNeeded(isUsed: false); #expect(mac.isResting, "the display comes on for somebody else")
        controller.resumeIfNeeded(); #expect(!mac.isResting, "a click here is no other person")
        controller.sleep(); #expect(mac.isResting && mac.isOn)
        controller.wake(); #expect(!mac.isResting)
    }

    @Test func capturesOnlyInheritLabelsFromTheListOnScreen() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-capture-\(UUID())", directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let controller = try Controller(home: home, notifier: QuietNotifier(), secrets: MemorySecrets(), pushover: NoPhone(), isTest: true)
        defer { controller.stop() }
        let model = controller.model, store = controller.store
        for open in [false, true] {
            model.isOpen = open
            let labels = open ? ["given", "list"] : ["given"]
            model.tab = .ideas
            model.ideaFilter.labels = ["list"]
            #expect(model.addIdea("idea #given"))
            #expect(store.ideas.first?.labels == labels)
            model.tab = .tasks
            model.issueFilter.labels = ["list"]
            #expect(model.addIssue(model.parser.issue("task #given"))?.labels == labels)
            model.tab = .reminders
            model.reminderFilter.labels = ["list"]
            #expect(model.addReminder(model.parser.reminder("note #given")))
            #expect(store.reminders.last?.labels == labels)
            model.tab = .watch
            model.watchFilter.labels = ["list"]
            var draft = WatchDraft(kind: .hook)
            draft.target = open ? "open" : "closed"
            draft.labels = ["given"]
            #expect(await model.save(draft))
            #expect(store.watches.last?.labels == labels)
        }
        model.ideaFilter.labels = ["list"]
        #expect(model.addIdea("elsewhere"))
        #expect(store.ideas.first?.labels == [])
    }

    @Test func observationRearmsAndReleasesItsSourcesOnShutdown() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-observe-\(UUID())", directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: home.root) }
        weak var prefs: Preferences?, model: AppModel?, store: Store?, engine: WatchEngine?

        // Install the actual observers without opening windows or starting the watchlist.
        func exercise() async throws {
            let controller = try Controller(home: home, notifier: QuietNotifier(), secrets: MemorySecrets(), pushover: NoPhone(), isTest: true)
            prefs = controller.prefs
            model = controller.model
            store = controller.store
            engine = controller.engine
            controller.observePreferences()
            for opacity in [0.6, 0.8] {
                controller.prefs.iconOpacity = opacity
                let end = ContinuousClock.now + .seconds(2)
                while controller.iconWindow.icon.opacity != opacity && ContinuousClock.now < end { await Task.yield() }
                #expect(controller.iconWindow.icon.opacity == opacity)
            }
            controller.stop()
        }

        try await exercise()
        let end = ContinuousClock.now + .seconds(2)
        while (prefs != nil || model != nil || store != nil || engine != nil) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(prefs == nil)
        #expect(model == nil)
        #expect(store == nil)
        #expect(engine == nil)
    }
}
