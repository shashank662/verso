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
        func clearReminders(where isOver: @escaping @MainActor (Int, String) -> Bool) {}
    }

    private struct NoPhone: PhoneLine {
        func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
            Testing.Issue.record("Unexpected phone message")
            return .delivered
        }
    }

    @Test func onlyTemporaryCopiesNeedMoving() {
        let external = "/Volumes/My drive/Verso.app"
        let moved = "/private/var/folders/x/AppTranslocation/123/d/Verso.app"
        #expect(VersoApp.needsMoving(path: external, readOnly: true, customHome: false))
        #expect(VersoApp.needsMoving(path: moved, readOnly: false, customHome: false))
        #expect(!VersoApp.needsMoving(path: moved, readOnly: true, customHome: true))
        #expect(!VersoApp.needsMoving(path: external, readOnly: false, customHome: false))
        #expect(!VersoApp.needsMoving(path: "/Applications/MyAppTranslocation/Verso.app", readOnly: false, customHome: false))
    }

    @Test func onlyOneCopyStays() {
        #expect(!VersoApp.yields(to: 90, launched: false, own: 80))
        #expect(VersoApp.yields(to: 80, launched: false, own: 90))
        #expect(VersoApp.yields(to: 90, launched: true, own: 80))
        #expect(!VersoApp.yields(to: 80, launched: true, own: 80))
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
