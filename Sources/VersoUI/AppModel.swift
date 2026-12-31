import AppKit
import LocalAuthentication
import VersoCore
import Observation
import SwiftUI

/// SwiftUI has an Alert of its own. In this module the word always means something a watch noticed.
typealias Alert = VersoCore.Alert

/// A short message at the bottom of the panel, usually with a way back.
struct Toast: Equatable, Identifiable {
    static let undoTime: Duration = .seconds(7)
    let id = UUID()
    var text: String
    var undo: (@MainActor () -> Void)?
    var deletedWatch: Int?
    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// What the windows show, and everything a click can do.
@MainActor @Observable
public final class AppModel {
    typealias Tab = Feature
    enum WatchPage { case list, alerts, mac }

    @ObservationIgnored let store: Store
    @ObservationIgnored let engine: WatchEngine
    @ObservationIgnored let prefs: Preferences
    let voice: VoiceDesk
    let ask: AskDesk
    let calendars: CalendarDesk
    let events: EventBook
    let daysOff: DayOffDesk
    let backups: BackupDesk
    private(set) var pins: PinDesk?
    let notebook: NotebookDesk
    let phone: PhoneDesk
    let mac = MacDesk()
    let updates: UpdateDesk
    let player = Player()

    var tab = Tab.ideas { didSet { if tab != oldValue { notebook.dismissOverlays(); clearNotice(); actions.tabChanged() } } }
    /// The tabs in the user's own order. Asking is left out where there is nobody to ask.
    var tabs: [Tab] {
        let pages = tabOrder.filter { prefs.isOn($0) && ($0 != .ask || ask.isAvailable) }
        return pages.isEmpty ? [.done] : pages
    }
    var confirming: Feature?
    var featuresRequest = 0 { didSet { settingsText = "" } }
    var hasWatchDraft: Bool { editingWatch != nil && editingWatch != watchBefore || interrupted != nil }
    var tabOrder: [Tab] {
        var seen: Set<Tab> = []
        var order = prefs.tabs.compactMap(Tab.init)
        if !order.contains(.calendar), let index = order.firstIndex(of: .reminders) { order.insert(.calendar, at: index + 1) }
        if !order.contains(.notebook), let index = order.firstIndex(of: .watch) { order.insert(.notebook, at: index + 1) }
        return (order + Tab.allCases).filter { seen.insert($0).inserted }
    }
    /// Puts the tabs into another order.
    func arrange(_ order: [Tab]) {
        // Reorder only visible slots. Hidden tabs retain their old position.
        var visible = order.makeIterator()
        let names = tabOrder.map { tab in (order.contains(tab) ? visible.next() ?? tab : tab).rawValue }
        if names != prefs.tabs { prefs.tabs = names == Tab.allCases.map(\.rawValue) ? [] : names }
    }
    /// The panel can be seen. Its views also exist shortly before it opens and for a while after it was closed.
    var isOpen = false { didSet { if !isOpen { notebook.dismissOverlays(); events.revealed = false; stopRecordingShortcut(); clearNotice() } } }
    /// How many more things there are to say after the one in the speech bubble.
    var notesWaiting = 0
    var watchPage = WatchPage.list { didSet { if watchPage != oldValue { clearNotice() } } }
    var ideaFilter = Filter<IdeaGroup>()
    var issueFilter = Filter<IssueGroup>()
    var reminderFilter = Filter<ReminderGroup>()
    var watchFilter = Filter<WatchGroup>()
    var isSearching = false { didSet { if isSearching != oldValue { notebook.dismissOverlays(); clearNotice() } } }
    var searchText = ""
    var showsSettings = false { didSet { if showsSettings != oldValue { notebook.dismissOverlays(); clearNotice(); settingsText = "" } } }
    /// What somebody looks for in Settings.
    var settingsText = "" {
        didSet {
            guard settingsText != oldValue else { return }
            settingsFound = SettingsFound(settingsText, in: self)
            guard isFindingSettings != (settingsFound != nil) else { return }
            isFindingSettings.toggle()
            // A question on the page underneath can't be seen any more, and Escape would answer it first.
            notebook.clearing = false
        }
    }
    /// What fits it. Nil while the whole page is there.
    private(set) var settingsFound: SettingsFound?
    /// Changes only when a search begins or ends, so that the page underneath isn't drawn again for each letter.
    private(set) var isFindingSettings = false
    /// Changes whenever the search field there should take the keyboard.
    var settingsFocus = 0
    /// Opening a task takes the keyboard away from the board first. Left to itself, macOS would pass it on to the task's
    /// title, and reading a task would turn into editing it.
    var openIssue: Int? { didSet { if openIssue != nil, oldValue != openIssue { Keyboard.rest() } } }
    var openReminder: Int?
    /// Scroll to the row opened from a notification or search.
    var findIdea: Int?
    var findReminder: Int?
    var findWatch: Int?
    /// The watch being edited. A negative id is a new one.
    var editingWatch: WatchDraft?
    /// Reading an alert can interrupt a form. Keep it here, never on disk with its credentials.
    private var interrupted: (draft: WatchDraft, before: WatchDraft?)?
    var interruptedWatch: WatchDraft? { interrupted?.draft }
    var notionList: Int?
    /// The same before anything was changed.
    @ObservationIgnored private var watchBefore: WatchDraft?
    @ObservationIgnored private var discardedWatch: UUID?
    var isPinned = false
    /// A file dialog is open. Clicks in it belong to another process and must not count as clicking away.
    var isChoosing = false { didSet { if !isChoosing { stepBack() } } }
    @ObservationIgnored var returnKeyboard: () -> Void = {
        if NSApp.isActive, NSApp.keyWindow == nil, NSApp.modalWindow == nil { NSApp.deactivate() }
    }
    static let abovePanel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    /// Tests answer for somebody.
    @ObservationIgnored var picked: (NSOpenPanel) -> URL? = { $0.url }
    @ObservationIgnored var presentPicker: (NSOpenPanel, @escaping (NSApplication.ModalResponse) -> Void) -> Void = { picker, completion in
        NSApp.activate()
        picker.begin(completionHandler: completion)
        picker.level = AppModel.abovePanel
    }

    var focusRequest = 0

    /// Half-written text, kept while the panel is closed or another tab is open.
    var ideaDraft = "" { didSet { saveDraftsSoon() } }
    var issueDraft = "" { didSet { saveDraftsSoon() } }
    var reminderDraft = "" { didSet { saveDraftsSoon() } }
    var captureDraft = "" { didSet { saveDraftsSoon() } }
    /// Notes and checklist steps not added yet, by task.
    var noteDrafts: [Int: String] = [:] { didSet { saveDraftsSoon() } }
    var stepDrafts: [Int: String] = [:] { didSet { saveDraftsSoon() } }
    enum CaptureKind: String, CaseIterable, Codable { case idea, task, reminder, event, ask; var title: String { rawValue.capitalized } }
    var captureKind = CaptureKind.idea { didSet { saveDraftsSoon() } }
    // A draft for a switched-off page must never turn into a question for an assistant.
    private var savedCaptures: [String: String] = [:]
    func prepareCapture(_ requested: CaptureKind) {
        let kinds = captureKinds
        guard let first = kinds.first else { return }
        if !captureDraft.isEmpty {
            guard !kinds.contains(captureKind) else { return }
            // Someone can change the kind on another half-written capture while this one is parked.
            let key = captureKind.rawValue
            if let previous = savedCaptures[key], !previous.isEmpty {
                let both = previous + "\n\n" + captureDraft
                guard store.accepts(both, as: "draft") else { return }
                savedCaptures[key] = both
            } else { savedCaptures[key] = captureDraft }
            captureDraft = ""
        }
        if let waiting = kinds.first(where: { savedCaptures[$0.rawValue] != nil }) {
            captureKind = waiting
            captureDraft = savedCaptures.removeValue(forKey: waiting.rawValue) ?? ""
        } else { captureKind = kinds.contains(requested) ? requested : first }
    }
    var captureKinds: [CaptureKind] {
        let visible = tabs
        return CaptureKind.allCases.filter { visible.contains($0.feature) }
    }

    /// The sentence in the window that does something with what is there already, and the line chosen in its list.
    var doing = Doing()
    /// What is open in the small window for editing.
    var card: Card?
    var doingChoice: Doing.Effect?
    /// What there was to see when that line was chosen.
    @ObservationIgnored var doingSeen: (text: String, at: Date, reminders: [Reminder]) = ("", .distantPast, [])
    /// Why Return did nothing.
    var doingRemark: String?
    @ObservationIgnored var doingStock: Doing.Stock?

    private(set) var toast: Toast? {
        didSet {
            // The line can time out, be replaced, or leave because Undo was pressed. Whatever waited for it goes on now.
            if let id = oldValue?.id { events.finishDeletion(id) }
            if let id = oldValue?.deletedWatch, !store.watches.contains(where: { $0.id == id }) {
                Task { await removeToken(id) }
            }
        }
    }
    func settleEvents() {
        if events.isNotice(toast?.id) { toastTimer?.cancel(); toast = nil }
    }
    /// A reply field or buttons sit at the bottom of the page. What is said there stands above them.
    var hasBar: Bool { !showsSettings && !isSearching && (tab == .ask ? ask.open != nil : tab == .watch && editingWatch != nil || tab == .notebook && notebook.inBooks) }
    /// Used for every "in 5 minutes" and "late by 2 days" on screen. Moves only while something is showing.
    var now = Date.now
    var accent = Accent()
    var canNotify = true
    var resumeAfterCrash: SpeechNote.Choice?
    var refusedShortcuts: Set<Shortcut.Action> = []
    var recordingShortcut: Shortcut.Action?
    var shortcutHint: String?
    @ObservationIgnored var shortcutMonitor: Any?
    /// Where the keyboard was when the recording began.
    @ObservationIgnored var shortcutRest: Set<ObjectIdentifier> = []

    @ObservationIgnored var actions = AppActions.none

    func checkNow(_ id: Int) { actions.onActivity(); engine.checkNow(id) }
    /// Tests bring a chip that doesn’t ask for a finger.
    @ObservationIgnored var chip = Vault.Chip.real
    @ObservationIgnored private var privateCopy: Int?
    /// Opens a page or another app. Tests only write down which.
    @ObservationIgnored var browse: (URL) -> Void = { Outside.open($0) }
    /// Opens a link in this app and no other.
    @ObservationIgnored var visitIn: (_ link: URL, _ app: URL) -> Void = { link, app in Task { await Outside.open(link, in: app) } }
    /// The app that opens such a link right now, and its identifier.
    @ObservationIgnored var app: (_ link: URL) -> (place: URL, id: String)? = { link in
        NSWorkspace.shared.urlForApplication(toOpen: link).flatMap { place in Bundle(url: place)?.bundleIdentifier.map { (place, $0) } }
    }
    /// Opens a session, in this app or in whichever is the usual one. False when that didn't work.
    @ObservationIgnored var launch: (_ link: URL, _ app: URL?) async -> Bool = { await Outside.open($0, in: $1) }
    /// The command line tool of an assistant.
    @ObservationIgnored var tool: (Assistant) -> String? = \.tool
    /// What Verso would like to remark while somebody is setting up. It is written there then, and not said over his head.
    var remark: SpeechNote?
    // These reach out of Verso's own folder, so tests put something else here.
    @ObservationIgnored var login: (isOn: () -> Bool, set: (Bool) throws -> Void) = ({ LoginItem.isOn }, LoginItem.set)
    @ObservationIgnored var glab: (servers: @Sendable () -> [String], signIns: @Sendable () async -> [GitLabTool.SignIn]) = ({ GitLabTool.servers }, { await GitLabTool.signIns() })
    @ObservationIgnored var gh: (servers: @Sendable () -> [String], signIns: @Sendable () async -> [GitHubTool.SignIn]) = ({ GitHubTool.servers }, { await GitHubTool.signIns() })
    @ObservationIgnored var ghToken: @Sendable (String) async -> String? = { await GitHubTool.token(for: $0) }
    /// macOS is asked every time, and whoever shows it hears about a change.
    var startsAtLogin: Bool { access(keyPath: \.startsAtLogin); return login.isOn() }
    func startAtLogin(_ on: Bool) throws { try withMutation(keyPath: \.startsAtLogin) { try login.set(on) } }
    /// A character is on its way. Reading all its pictures takes a moment.
    var isDressing = false
    @ObservationIgnored private var toastTimer: Task<Void, Never>?
    /// An edit that is still being typed, or that could not be saved yet.
    struct Unsaved {
        let text: String
        /// Returns false when it has to be tried again.
        let save: @MainActor () -> Bool
    }
    /// Saved early when the window closes or the app quits, and kept until saving works.
    @ObservationIgnored var unsaved: [String: Unsaved] = [:]

    init(store: Store, engine: WatchEngine, prefs: Preferences, voice: VoiceDesk, ask: AskDesk, phone: PhoneDesk, board: NSPasteboard = NSPasteboard(name: .init("verso-\(UUID())"))) {
        (self.store, self.engine, self.prefs, self.voice, self.ask, self.phone) = (store, engine, prefs, voice, ask, phone)
        updates = UpdateDesk(store: store)
        notebook = NotebookDesk(store, board: board)
        calendars = CalendarDesk(store: store, prefs: prefs)
        events = EventBook(calendars, prefs, store)
        daysOff = DayOffDesk(store, prefs, engine.secrets)
        backups = BackupDesk(store, engine.secrets)
        engine.setChecking(prefs.isOn(.watch))
        if !prefs.pins.isEmpty {
            pins = PinDesk(store, prefs, engine)
            if !prefs.isOn(.watch) { pins?.sleep() }
        }
        if let text = store.setting("drafts"), let saved = try? JSONDecoder().decode(Drafts.self, from: Data(text.utf8)) {
            (ideaDraft, issueDraft, reminderDraft) = (saved.idea, saved.issue, saved.reminder)
            (captureDraft, captureKind) = (saved.capture, saved.kind)
            savedCaptures = saved.savedCaptures ?? [:]
            events.line = saved.event ?? ""
            (noteDrafts, stepDrafts, ask.drafts) = (saved.notes, saved.steps, saved.questions)
            ask.prompts.restore(saved.prompt)
        }
        // What somebody put first is what they want to see first.
        tab = tabs.first ?? .ideas
        notebook.model = self
        ask.draftChanged = { [weak self] in self?.saveDraftsSoon() }
        ask.prompts.changed = { [weak self] in self?.saveDraftsSoon() }
        events.draftChanged = { [weak self] in self?.saveDraftsSoon() }
        ask.retrying = { [weak phone] in phone?.retrying($0) }
        ask.isWatched = { [weak self] in self.map { $0.isOpen && $0.tab == .ask && !$0.showsSettings && !$0.isSearching } ?? false }
    }

    var calendar: Calendar { store.calendar }

    @ObservationIgnored var lastTheme: (choice: CharacterTheme, palette: Palette)?
    @ObservationIgnored private var characterScan: Task<Void, Never>?
    private(set) var localCharacters: [LocalCharacter] = []
    var localGuests: [LocalCharacter] {
        localCharacters.filter { $0.portrait != nil && prefs.persona(named: $0.name) == nil }
    }

    func findLocalCharacters() async {
        // Launch, the menu and Settings can all be waiting for the same portraits.
        if let characterScan { await characterScan.value; return }
        let folder = store.home.characters, known = localCharacters, pin = prefs.pinned
        let saved = Set(prefs.personas.map { $0.name.lowercased() })
        let scan = Task {
            let (found, current) = await Task.detached(priority: .utility) {
                let found = LocalCharacter.inFolder(folder, known: known, saved: saved)
                return (found, pin.flatMap { LocalCharacter.refresh($0, from: found, in: folder) })
            }.value
            characterScan = nil
            localCharacters = found
            if let pin, prefs.pinned == pin, prefs.persona(named: pin.name) == nil, pin != current { prefs.refreshPin(current) }
        }
        characterScan = scan
        await scan.value
    }

    /// A watch draft can contain a token. Only the writing fields belong on disk.
    private struct Drafts: Codable {
        let idea, issue, reminder, capture: String
        let event: String?
        let kind: CaptureKind
        let savedCaptures: [String: String]?
        let notes, steps, questions: [Int: String]
        /// What a prompt was made from, and the prompt.
        let prompt: [String]?
    }

    /// After a crash, what was sent must not be waiting to be sent again.
    func sent(_ draft: Binding<String>) {
        draft.wrappedValue = ""
        saveDrafts()
    }

    @ObservationIgnored private var draftTimer: Task<Void, Never>?

    private func saveDraftsSoon() {
        draftTimer?.cancel()
        draftTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.saveDrafts() }
        }
    }

    @discardableResult
    func saveDrafts() -> Bool {
        draftTimer?.cancel()
        draftTimer = nil
        let notes = noteDrafts.filter { !$0.value.isEmpty }, steps = stepDrafts.filter { !$0.value.isEmpty }, questions = ask.drafts.filter { !$0.value.isEmpty }
        if ideaDraft.isEmpty, issueDraft.isEmpty, reminderDraft.isEmpty, captureDraft.isEmpty, savedCaptures.isEmpty, events.line.isEmpty,
           notes.isEmpty, steps.isEmpty, questions.isEmpty, ask.prompts.saved == nil {
            return store.setting("drafts") == nil || store.setTogether([("drafts", nil)])
        }
        // Keep oversized pastes in their fields, out of startup and the daily backups.
        var fits = true
        func draft(_ text: String) -> String {
            guard Store.fits(text) else {
                fits = false
                store.problem = "That draft is too long to save. Copy it to a file before quitting."
                return ""
            }
            return text
        }
        let drafts = Drafts(idea: draft(ideaDraft), issue: draft(issueDraft), reminder: draft(reminderDraft), capture: draft(captureDraft),
                            event: draft(events.line), kind: captureKind, savedCaptures: savedCaptures.mapValues(draft),
                            notes: notes.mapValues(draft), steps: steps.mapValues(draft), questions: questions.mapValues(draft), prompt: ask.prompts.saved?.map(draft))
        do {
            let text = String(decoding: try JSONEncoder().encode(drafts), as: UTF8.self)
            return store.setTogether([("drafts", text)]) && fits
        } catch { store.problem = "I couldn’t save the unfinished text. Try closing the panel again."; return false }
    }

    func flush() { for key in Array(unsaved.keys) { commit(key) }; events.flush() }

    /// Returns false when it could not be saved. The words stay here then, for the next time.
    @discardableResult
    func commit(_ key: String) -> Bool {
        guard let edit = unsaved.removeValue(forKey: key), !edit.save() else { return true }
        if unsaved[key] == nil { unsaved[key] = edit }
        return false
    }

    func say(_ text: String, deletedWatch: Int? = nil, undoTime: Duration = Toast.undoTime, undo: (@MainActor () -> Void)? = nil) {
        toast = Toast(text: text, undo: undo, deletedWatch: deletedWatch)
        toastTimer?.cancel()
        toastTimer = Task {
            try? await Task.sleep(for: undo == nil ? .seconds(3) : undoTime)
            if !Task.isCancelled { toast = nil }
        }
    }

    /// A passing confirmation should never cover a new page or an error. A way back is worth keeping.
    func clearNotice() {
        guard let toast, toast.undo == nil else { return }
        toastTimer?.cancel()
        self.toast = nil
    }

    func undo() {
        guard let used = toast else { return }
        used.undo?()
        // It may have offered the way back in turn.
        if toast?.id == used.id { toast = nil }
    }

    func show(_ tab: Tab) {
        confirming = nil
        flush()
        self.tab = tabs.contains(tab) ? tab : tabs.first ?? .ideas
        showsSettings = false
        isSearching = false
        focusRequest += 1
    }

    // MARK: Without a pointer

    /// Whether ⌘ is held down, so that the pages show their keys.
    private(set) var showsKeys = false
    @ObservationIgnored private var keysSoon: Task<Void, Never>?

    /// Not at once, or they would flash with every ⌘C.
    func holdsCommand(_ holds: Bool) {
        keysSoon?.cancel()
        guard holds else { if showsKeys { showsKeys = false }; return }
        keysSoon = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.showsKeys = true }
        }
    }

    /// The parts of the open page and which of them can be seen. Nothing while something else is in front of them.
    private var parts: (all: [() -> Void], now: Int)? {
        guard !showsSettings, !isSearching else { return nil }
        switch tab {
        case .notebook:
            guard notebook.destination == nil, notebook.preview == nil else { return nil }
            return ([false, true].map { books in { [notebook] in if notebook.finishEditing() { (notebook.inBooks, notebook.query) = (books, "") } } }, notebook.inBooks ? 1 : 0)
        case .watch:
            guard editingWatch == nil, notionList == nil, pins?.picking == nil else { return nil }
            let pages: [WatchPage] = [.list, .alerts] + (prefs.watchesMac ? [.mac] : [])
            return (pages.map { page in { [weak self] in self?.watchPage = page } }, pages.firstIndex(of: watchPage) ?? 0)
        case .ask:
            guard ask.open == nil, ask.offersSessions, !ask.prompts.isShown else { return nil }
            return ([false, true].map { shown in { [ask] in ask.sessions.isShown = shown } }, ask.sessions.isShown ? 1 : 0)
        default: return nil
        }
    }

    /// The part that comes after the open one, and first again after the last.
    var nextPart: Int? { parts.map { ($0.now + 1) % $0.all.count } }

    /// ⌘ and a number. Once more on the open page goes on to its next part.
    func press(_ tab: Tab) {
        guard self.tab == tab, let parts else {
            if self.tab == tab, tab == .ask, !showsSettings, !isSearching { ask.show(nil) }
            return show(tab)
        }
        parts.all[(parts.now + 1) % parts.all.count]()
    }

    /// What to press for the next part of the open page, as long as ⌘ is held.
    func key(forPart part: Int) -> String? {
        guard showsKeys, nextPart == part, let i = tabs.firstIndex(of: tab) else { return nil }
        return "⌘\(i + 1)"
    }

    /// How many things are waiting: late reminders, and alerts and answers not looked at yet.
    var waiting: Int {
        (prefs.isOn(.reminders) ? store.reminders.count { $0.isLate(at: now, calendar: calendar) } : 0) + count(of: .watch) + (ask.isAvailable ? count(of: .ask) : 0)
    }

    func count(of tab: Tab) -> Int {
        guard prefs.isOn(tab), tab != .ask || ask.isAvailable else { return 0 }
        return switch tab {
        case .ideas: store.ideas.count
        case .tasks: store.issues.count { $0.completedAt == nil }
        case .reminders: store.reminders.count
        case .watch: store.unreadAlerts(butOf: waitingWatches)
        case .done, .calendar, .notebook: 0
        case .ask: store.chats.count { $0.isUnread }
        }
    }

    // MARK: Adding

    private func labels<G: Grouping>(from tab: Tab, _ filter: Filter<G>) -> [String] {
        isOpen && self.tab == tab && !isSearching && !showsSettings ? filter.labels.sorted() : []
    }

    /// A new item takes on the labels the list is filtered by. If it still would not show, the filter gives way, so
    /// nothing ever seems to vanish on saving.
    private func reveal<G: Grouping>(_ filter: inout Filter<G>, _ item: G.Item?, labels: [String], person: String = "") {
        if let item, !filter.allows(item, labels: labels, person: person, now: now, calendar: calendar) { filter = Filter() }
    }

    /// These return false when nothing was saved, so that the words stay where they were typed.
    @discardableResult
    func addIdea(_ text: String) -> Bool {
        guard store.accepts(text) else { return false }
        let parsed = QuickParse(calendar: calendar).idea(text)
        guard let id = store.addIdea(parsed.title, labels: parsed.labels + labels(from: .ideas, ideaFilter)) else { return false }
        let idea = store.ideas.first { $0.id == id }
        reveal(&ideaFilter, idea, labels: idea?.labels ?? [])
        if prefs.isOn(.ideas) { actions.happy([.idea]) } else { saved(.ideas) }
        return true
    }

    @discardableResult
    func addReminder(_ parsed: QuickParse.Parsed) -> Bool {
        now = .now
        guard let id = store.addReminder(title: parsed.title, due: parsed.due, repeats: parsed.repeats, labels: parsed.labels + labels(from: .reminders, reminderFilter)) else { return false }
        let reminder = store.reminders.first { $0.id == id }
        reveal(&reminderFilter, reminder, labels: reminder?.labels ?? [])
        guard prefs.isOn(.reminders) else { saved(.reminders); return true }
        if parsed.due != nil { actions.askToNotify() }
        actions.happy([.noted])
        return true
    }

    /// The project on screen. Falls back to the first one if it was deleted.
    var project: Project? { store.projects.first { $0.id == prefs.project } ?? store.projects.first }

    func openProject(_ id: Int) {
        if project?.id != id { issueFilter = Filter() }
        prefs.project = id
    }

    @discardableResult
    func addIssue(_ parsed: QuickParse.Parsed, to place: Project? = nil, details: String = "", column: Int? = nil, fromIdea: Int? = nil) -> Issue? {
        guard let project = place ?? project else { return nil }
        // What the board is narrowed to says nothing about another board.
        let isHere = project.id == self.project?.id
        // The one the board is narrowed to gets what is added there. Written down anywhere else, nobody would see whom it goes to.
        let person = parsed.person.isEmpty && isHere && isOpen && tab == .tasks ? issueFilter.person ?? "" : parsed.person
        guard let id = store.addIssue(title: parsed.title, project: project.id, column: column, kind: parsed.kind, priority: parsed.priority,
                                                   labels: parsed.labels + (isHere ? labels(from: .tasks, issueFilter) : []), due: parsed.due, details: details, person: person, fromIdea: fromIdea) else { return nil }
        let issue = store.issue(id)
        if isHere { reveal(&issueFilter, issue, labels: issue?.labels ?? [], person: issue?.person ?? "") }
        guard prefs.isOn(.tasks) else { saved(.tasks); return issue }
        actions.happy(Pose.candidates(adding: parsed.kind, parsed.priority))
        return issue
    }

    /// Puts to-dos from an alert on the board that is on screen. Returns the new tasks, or nil when that could not be saved.
    @discardableResult
    func addTasks(from alert: Alert, _ picks: [Int]) -> [Int]? {
        actions.willAnswer()
        let notion = store.watches.contains { $0.id == alert.watchID && $0.source.isNotion }
        guard let project, let tasks = store.addTasks(from: alert.id, picks, project: project.id, labels: [notion ? "notion" : "meeting"]) else { return nil }
        guard !tasks.isEmpty else { return [] }
        guard prefs.isOn(.tasks) else { saved(.tasks); return tasks }
        actions.happy([.task])
        say(tasks.count == 1 ? "Added to \(project.name)" : "\(tasks.count) tasks added to \(project.name)") { [store] in store.takeBack(tasks, from: alert.id) }
        return tasks
    }

    // MARK: Ticking off

    // Each of these first saves what was typed a moment ago, since that is part of what gets finished or deleted. A write that
    // fails shows its own message, and must not be celebrated on top.

    func finish(_ idea: Idea) {
        flush()
        if player.playing == idea.id { player.stop() }
        guard store.finishIdea(idea.id) else { return }
        actions.happy([.done])
        say("Moved to Done") { [store] in store.unfinishIdea(idea.id) }
    }

    func finish(_ issue: Issue) {
        actions.willAnswer()
        finishing(issue.id) { store.finishIssue(issue.id) }
    }

    /// Dragging a card, or picking another column for it.
    func move(_ id: Int, to column: Int, before: Int?) {
        if store.issue(id)?.completedAt == nil { finishing(id) { store.moveIssue(id, to: column, before: before) } } else { store.moveIssue(id, to: column, before: before) }
    }

    private func finishing(_ id: Int, _ move: () -> Void) {
        flush()
        guard let current = store.issue(id), current.completedAt == nil else { return }
        let hadPlans = !openToday(at: .now).isEmpty
        move()
        guard store.issue(id)?.completedAt != nil else { return }
        actions.happy(Pose.candidates(finishing: current.kind, current.priority, clearsDay: hadPlans && openToday(at: .now).isEmpty))
        say("\(current.key) moved to Done") { [store] in store.unfinishIssue(current) }
    }

    /// The reminder as it is now, unless it has moved on since. A daily one that was ticked off is already about tomorrow, and
    /// an old button must not take tomorrow away as well.
    private func same(_ reminder: Reminder) -> Reminder? {
        store.reminders.first { $0.id == reminder.id && $0.due == reminder.due }
    }

    func finish(_ reminder: Reminder) {
        actions.willAnswer()
        flush()
        guard let current = same(reminder) else { return }
        let hadPlans = !openToday(at: .now).isEmpty
        guard store.completeReminder(reminder.id) else { return }
        actions.happy([hadPlans && openToday(at: .now).isEmpty ? .cleared : nil, .done].compactMap { $0 })
        let next = store.reminders.first { $0.id == reminder.id }?.due
        say(next.map { "Done. Next: \($0.label(now: .now, calendar: calendar))" } ?? "Moved to Done") { [store] in store.uncompleteReminder(current) }
    }

    func delete(_ item: Store.Item, name: String) {
        flush()
        if case .idea(let id) = item, player.playing == id { player.stop() }
        guard store.delete(item) else { return }
        say("\(name) deleted") { [store] in store.restore(item) }
    }

    /// Turns an idea into a task or a reminder. The idea is ticked off, since it lives on as something else.
    func turn(_ idea: Idea, into tab: Tab) {
        // A context menu can outlive the edit or the idea it was opened for.
        guard commit("idea-\(idea.id)"), let idea = store.ideas.first(where: { $0.id == idea.id }) else { return }
        guard !idea.body.isEmpty else { say("There are no words in this one yet"); return }
        let firstLine = String(idea.body.split(separator: "\n").first ?? "")
        let rest = idea.body.dropFirst(firstLine.count).trimmingCharacters(in: .whitespacesAndNewlines)
        // A long spoken idea becomes a short title, with everything kept underneath.
        let isLong = firstLine.count > 90
        let head = isLong ? WatchJudge.clip(firstLine, to: 80) : firstLine
        let notes = isLong ? idea.body : rest
        if tab == .tasks {
            var parsed = parser.issue(head)
            parsed.labels += idea.labels
            guard let issue = addIssue(parsed, details: notes, fromIdea: idea.id) else { return }
            guard prefs.isOn(.tasks) else { return }
            say("Became \(issue.key)") { [store] in store.undoConversion(of: idea.id, into: .issue(issue.id)) }
        } else {
            // The date may be anywhere in what was said, but the title stays short.
            var parsed = QuickParse(calendar: calendar).reminder(firstLine)
            if isLong { parsed.title = head }
            guard let id = store.addReminder(title: parsed.title, due: parsed.due, repeats: parsed.repeats, notes: notes, labels: parsed.labels + idea.labels, fromIdea: idea.id) else { return }
            guard prefs.isOn(.reminders) else { saved(.reminders); return }
            actions.happy([.noted])
            if parsed.due != nil { actions.askToNotify() }
            say(parsed.due.map { "Reminder set: \($0.label(now: .now, calendar: calendar))" } ?? "Became a reminder without a date") { [store] in
                store.undoConversion(of: idea.id, into: .reminder(id))
            }
        }
    }

    /// Takes something over as a question. It is only sent once somebody has looked at it.
    func askAbout(_ text: String) {
        ask.show(nil)
        // Whatever was half-written there stays below it.
        ask.drafts[0] = [text, ask.drafts[0]].compactMap { $0 }.joined(separator: "\n\n")
        show(.ask)
    }

    /// Where a chat can be seen in the app it belongs to. nil when there is no such app, and without `app` it is on the web.
    private func way(to chat: Chat) -> (link: URL, app: URL?)? {
        for link in chat.assistant.links(session: chat.session, link: chat.link, question: ask.messages.last(where: \.isMine)?.body ?? "") {
            guard let found = app(link) else { continue }
            if link.scheme == "https" { return (link, nil) }
            // The question goes along, so it has to be the real app and not just any that says it opens these.
            if found.id.hasPrefix(chat.assistant.maker) { return (link, found.place) }
        }
        return nil
    }
    /// Remembered while the panel is open, because this is asked again with every word that comes in.
    func canVisit(_ chat: Chat) -> Bool {
        let key = "\(chat.assistant.rawValue) \(chat.link)"
        if let known = visitable[key] { return known }
        let can = way(to: chat) != nil
        visitable[key] = can
        return can
    }
    @ObservationIgnored private var visitable: [String: Bool] = [:]
    /// Somebody may have installed or removed something since the panel was open the last time.
    func lookAround() { ask.lookAround(); visitable = [:] }
    /// Looks once more, because another app may have taken these links over since.
    func visit(_ chat: Chat) {
        visitable = [:]
        guard let way = way(to: chat) else { return say("\(chat.assistant.title) can’t be opened. Is its app still there?") }
        if let app = way.app { visitIn(way.link, app) } else { visit(way.link) }
    }

    func deleteChat(_ chat: Int) {
        guard ask.delete(chat) else { return }
        say("Chat deleted") { [ask] in ask.restore(chat) }
    }

    func snooze(_ reminder: Reminder, _ choice: Snooze) { snooze(reminder, until: choice.date(from: .now, calendar: calendar)) }

    func snooze(_ reminder: Reminder, until: Date) {
        actions.willAnswer()
        flush()
        guard let current = same(reminder) else { return }
        store.snooze(reminder.id, until: until)
        now = .now
        func isSnoozed() -> Bool { store.reminders.first { $0.id == reminder.id }?.snoozedUntil.map { abs($0.timeIntervalSince(until)) < 1 } ?? false }
        guard isSnoozed() else { return }
        say("Snoozed until \(Due(until, hasTime: true, calendar: calendar).label(now: .now, calendar: calendar))") { [store] in
            // Only the snooze goes back. What was edited since then stays.
            if isSnoozed() { store.snooze(reminder.id, until: current.snoozedUntil) }
        }
    }

    // MARK: Opening things

    func visit(_ url: URL) {
        store.visited(url)
        browse(url)
    }

    func open(_ alert: Alert) {
        guard let place = destination(for: alert) else { return }
        // Shown in Finder instead of opened: a watched file could be a script.
        if place.isFileURL { Outside.show([place]) } else { visit(place) }
    }

    /// Where a link leads: to a file, to a page in Wispr Flow or to a web page. Nothing else, however it got here.
    /// Old alerts can carry unchecked links. Only our own file and meeting watches can open local destinations.
    func destination(for alert: Alert) -> URL? {
        guard let link = alert.link, let url = Self.destination(link) else { return nil }
        if url.isFileURL || url.scheme == "wispr-flow" {
            switch store.watches.first(where: { $0.id == alert.watchID })?.source {
            case .file where url.isFileURL, .wispr where url.scheme == "wispr-flow": return url
            default: return nil
            }
        }
        return url
    }

    static func destination(_ link: String) -> URL? {
        guard let url = URL(string: link) else { return nil }
        return url.isFileURL || (url.scheme == "wispr-flow" && url.host() == "open") ? url : Fetcher.webLink(link)
    }

    static func invitation(_ place: URL) -> String {
        if Notion.pageID(place.absoluteString) != nil || place.absoluteString == Notion.tokens { return "Open in Notion" }
        return place.isFileURL ? "Show in Finder" : place.scheme == "wispr-flow" ? "Open in Wispr Flow" : place.host() == "mail.google.com" ? "Open in Gmail" : "Open \(place.host() ?? "link")"
    }

    func copy(_ text: String) {
        notebook.put(text)
    }

    /// Other clipboard managers leave it out. After three minutes it can’t be pasted any more, or when Verso quits, except from Verso’s list.
    func copyPrivately(_ text: String, for time: Duration = .seconds(180)) {
        let count = notebook.board.putPrivately(text)
        privateCopy = count
        Task {
            try? await Task.sleep(for: time)
            if privateCopy == count { takeBackCopy() }
        }
    }
    func takeBackCopy() {
        if let privateCopy, notebook.board.changeCount == privateCopy { notebook.board.clearContents() }
        privateCopy = nil
    }

    // MARK: Encryption

    var isEncrypted: Bool { Vault.isOpen(store.home) }
    /// What the next start is going to do about it.
    var converting: Bool? { access(keyPath: \.converting); return Vault.next(store.home) }

    /// The work is done at the next start, before anything is open.
    func encrypt(_ code: RecoveryCode) -> Bool {
        do {
            try withMutation(keyPath: \.converting) { try Vault.turnOn(code, store.home, chip: chip) }
            actions.restart()
            return true
        } catch {
            say(error as? Vault.Problem == .unavailable || error is LAError ? "Encryption takes a login password and Apple’s security chip." : "That couldn’t be set up. Check the space on your Mac and try again.")
            return false
        }
    }

    func decrypt() {
        do { try withMutation(keyPath: \.converting) { try Vault.turnOff(store.home) }; actions.restart() } catch { say("That didn’t work. Check the space on your Mac and try again.") }
    }

    /// Somebody thought better of it before the restart.
    func keepAsItIs() {
        do { try withMutation(keyPath: \.converting) { if isEncrypted { try Vault.turnOff(store.home, false) } else { try Vault.forget(store.home) } } }
        catch { say("That didn’t work. Restart Verso and try again.") }
    }

    // MARK: Watches

    /// Once connected, the same choice leads straight to the page.
    func start(_ kind: WatchDraft.Kind) {
        if let forge = kind.forge, let server = pinServer(for: forge) { pickPipeline(server) }
        else { edit(WatchDraft(kind: kind)) }
    }

    var pinServer: String? { pinServer(for: nil) }
    func pinServer(for forge: Forge?) -> String? {
        guard prefs.isOn(.watch) else { return nil }
        let servers = store.watches.compactMap { forge == nil || $0.source.forge == forge ? $0.pinServer : nil }
        return servers.first { $0 == prefs.pinServer } ?? servers.first
    }

    func pickPipeline(_ server: String? = nil, pipelines: Bool = false) {
        guard prefs.isOn(.watch) else { return }
        if pins == nil { pins = PinDesk(store, prefs, engine) }
        // Where the pins are, so that they are what can be seen afterwards.
        (watchPage, watchFilter) = (.list, Filter())
        let address = server ?? pinServer
        if pipelines, let address { prefs.gitLabPages[address, default: .init()].requests = false }
        pins?.picking = address
    }

    func showAlerts() {
        pins?.picking = nil
        notionList = nil
        interruptWatch()
        watchPage = .alerts
        show(.watch)
    }

    /// The figure’s menu can open a connection over a half-filled form.
    func interruptWatch() {
        guard let draft = editingWatch else { return }
        defer { (editingWatch, watchBefore) = (nil, nil) }
        if draft != watchBefore { keep((draft, watchBefore)) }
    }

    /// There is room for one. Whichever goes can be exchanged for the other.
    private func keep(_ next: (draft: WatchDraft, before: WatchDraft?)) {
        if let previous = interrupted { say("Earlier watch draft replaced") { [weak self] in self?.keep(previous) } }
        interrupted = next
    }

    func continueWatch() {
        guard let interrupted, editingWatch == nil else { return }
        (editingWatch, watchBefore) = interrupted
        self.interrupted = nil
    }

    func edit(_ draft: WatchDraft) {
        if toast?.id == discardedWatch { toast = nil }
        notionList = nil
        if editingWatch?.session != draft.session { interruptWatch() }
        (editingWatch, watchBefore) = (draft, draft)
    }

    /// Leaves the editor. What was filled in can be brought back for a few seconds.
    func cancelWatch() {
        guard let draft = editingWatch else { return }
        let before = watchBefore
        if savingWatches.contains(draft.session) { cancelledWatches.insert(draft.session) }
        (editingWatch, watchBefore) = (nil, nil)
        guard draft != before else { return }
        say("Changes discarded") { [weak self] in
            guard let self, editingWatch == nil else { return }
            (editingWatch, watchBefore) = (draft, before)
        }
        discardedWatch = toast?.id
    }

    private static let watchChanged = "That watch changed. Open it again to see the latest settings."
    private(set) var savingWatches = Set<UUID>()
    @ObservationIgnored private var cancelledWatches = Set<UUID>()
    private(set) var openingWatch: Int?
    private(set) var changingWatches = Set<Int>()

    /// Checks can finish during a Keychain command. Only an edit invalidates the request.
    private func unchanged(_ watch: Watch) -> Bool { store.watches.contains { $0.isSetUp(like: watch) } }

    /// From how it is now. The menu of a row can stay open while something else changes the watch.
    @discardableResult
    func change(_ watch: Watch, _ edit: (inout Watch) -> Void) -> Bool {
        guard var now = store.watches.first(where: { $0.id == watch.id }) else { return false }
        edit(&now)
        return store.updateWatch(now)
    }

    /// The same tab can be showing a different draft, or a list behind Settings.
    private func watchPageStillHere() -> () -> Bool {
        let draft = editingWatch, page = watchPage, list = notionList, server = pins?.picking
        let open = isOpen, tab = tab, settings = showsSettings, searching = isSearching
        return { [self] in
            isOpen == open && self.tab == tab && showsSettings == settings && isSearching == searching
                && editingWatch == draft && watchPage == page && notionList == list && pins?.picking == server
        }
    }

    /// Returns false when something could not be saved. What that was is in `store.problem`.
    @discardableResult
    func save(_ draft: WatchDraft, activate: Bool = false) async -> Bool {
        guard let source = draft.source, let rule = draft.rule, savingWatches.insert(draft.session).inserted else { return false }
        var writing: Int?
        defer {
            savingWatches.remove(draft.session)
            cancelledWatches.remove(draft.session)
            if let writing {
                changingWatches.remove(writing)
                if deferredRemoval.remove(writing) != nil { Task { await removeToken(writing) } }
            }
        }
        // The panel may close and other pages may open while the Keychain thinks. Only typing on, or Cancel, takes it back.
        let shown = editingWatch
        func isWanted() -> Bool {
            activate || !cancelledWatches.contains(draft.session) && (editingWatch?.session != draft.session || editingWatch == shown)
        }
        func current(_ watch: Watch) -> Bool {
            guard !Task.isCancelled, isWanted() else { return false }
            guard unchanged(watch) else {
                store.problem = Self.watchChanged
                return false
            }
            return true
        }
        let name = draft.finalName, new = draft.headers
        let id: Int
        var newSignIn = !new.isEmpty
        let pending = editingWatch?.session == draft.session ? editingWatch : nil
        let pendingID = draft.pendingID ?? pending?.pendingID
        let previous = pendingID ?? draft.id
        if previous > 0 {
            guard let old = store.watches.first(where: { $0.id == previous }) else {
                store.problem = "That watch is no longer there. Open a new one to start watching."
                return false
            }
            guard changingWatches.insert(old.id).inserted else {
                store.problem = "That watch is still being saved. Try again in a moment."
                return false
            }
            writing = old.id
            guard let before = await headers(of: old) else {
                store.problem = "The Keychain can’t be read right now. Try again in a moment."
                return false
            }
            guard current(old) else { return false }
            var watch = old
            (watch.name, watch.source, watch.rule, watch.every, watch.labels) = (name, source, rule, draft.every, draft.labels)
            // Apply any changes made since the failed start and unpause in the same transaction.
            if activate || pendingID != nil { watch.paused = false }
            // The sign-in may have been renewed while the editor was open.
            let opened = draft.opened ?? pending?.opened
            let sameServer = Fetcher.isSameServer(old.source.address ?? "", source.address ?? "")
            let untouched = !new.isEmpty && opened?.headers == new
            let isKept = untouched && opened?.fits(old, source) == true || before == new && (new.isEmpty ? !old.hasHeaders : sameServer)
            if isKept { newSignIn = false } else {
                watch.headerVersion = new.isEmpty ? 0 : old.headerVersion + 1
                guard await saveHeaders(new, of: watch, else: "so this watch wasn’t changed") else { return false }
            }
            guard current(old), store.updateWatch(watch) else {
                if !isKept { await saveHeaders(before, of: old, else: "and its token has to be entered again") }
                return false
            }
            id = watch.id
        } else {
            // Paused until its headers are stored, so the first check never goes out without them.
            guard let added = store.addWatch(name: name, source: source, rule: rule, every: draft.every, labels: draft.labels + labels(from: .watch, watchFilter),
                                             paused: source.usesHeaders, headerVersion: new.isEmpty ? 0 : 1) else { return false }
            id = added
            guard let watch = store.watches.first(where: { $0.id == id }) else { return false }
            changingWatches.insert(id)
            writing = id
            let saved = await saveHeaders(new, of: watch, else: "so the watch wasn’t added", clearingOld: true)
            let valid = current(watch)
            if !saved || !valid {
                if unchanged(watch) { store.deleteWatch(id) }
                if saved, !new.isEmpty, !store.watches.contains(where: { $0.id == id }) { deferredRemoval.insert(id) }
            }
            guard saved, valid, !watch.paused || resume(id) else {
                // A failed start (or failed rollback) leaves a paused row. The next click must edit it.
                if !activate, unchanged(watch) {
                    let kept = saved ? new : nil
                    if editingWatch?.session == draft.session { editingWatch?.retryStarting(watch, saved: kept) }
                    else if interrupted?.draft.session == draft.session { interrupted?.draft.retryStarting(watch, saved: kept) }
                    else if editingWatch == nil { editingWatch = draft; editingWatch?.retryStarting(watch, saved: kept) }
                }
                return false
            }
        }
        if draft.id <= 0 {
            if case .github(let server, _) = source { prefs.gitLabPages[server] = .init(requests: true, author: .me) }
            let watch = store.watches.first { $0.id == id }
            reveal(&watchFilter, watch, labels: watch?.labels ?? [])
            if prefs.isOn(.watch) { actions.happy([.guarding]) }
        }
        if !activate {
            if editingWatch?.session == draft.session { (editingWatch, watchPage) = (nil, .list) }
            if interrupted?.draft.session == draft.session { interrupted = nil }
        }
        guard prefs.isOn(.watch) else { saved(.watch); return true }
        actions.askToNotify()
        engine.checkAfterSave(id, newSignIn: newSignIn)
        return true
    }

    /// Everything that can be watched on this Mac.
    var watchKinds: [WatchDraft.Kind] { WatchDraft.Kind.allCases.filter { $0 != .wispr || Wispr.isInstalled(in: engine.checker.wispr) } }

    /// Watches the user's meeting notes. Returns false when that could not be saved.
    func watchMeetings() async -> Bool {
        if let watch = store.watches.first(where: { $0.source == .wispr }) {
            guard resume(watch.id) else { return false }
            saved(.watch)
            return true
        }
        return await save(WatchDraft(kind: .wispr), activate: true)
    }

    /// A server that is watched already only gets the new token. Leave any open editor alone.
    func watch(_ forge: Forge, server: String, token: String) async -> Bool {
        func connected() -> Watch? { store.watches.first { $0.source.forge == forge && Fetcher.isSameServer($0.source.address ?? "", server) } }
        var draft = connected().map { WatchDraft($0, headers: [:]) } ?? WatchDraft(kind: forge.kind)
        draft.use(token: token, for: server)
        guard draft.missing == nil, await save(draft, activate: true) else { return false }
        return connected()?.paused == false
    }

    // MARK: Whose time it is

    /// When it is the turn of what belongs to one part of the day, such as private mail. nil while it is.
    func opens(_ profile: Profile?, after now: Date = .now) -> Date? { profile.flatMap { prefs.calendarChoices.opens($0, after: now, chosen: calendars.chosen, calendar: calendar) } }
    func rest(_ source: WatchSource, at now: Date = .now) -> Date? {
        source.belongsToWork ? prefs.calendarChoices.restsUntil(at: now, calendar: calendar) : nil
    }

    func opens(_ watch: Watch, after now: Date = .now) -> Date? {
        rest(watch.source, at: now) ?? opens(profile(of: watch), after: now)
    }

    func returning(_ watch: Watch, at now: Date = .now) -> Bool {
        let choices = prefs.calendarChoices
        guard choices.restsOnDaysOff, watch.source.belongsToWork, let checked = watch.checkedAt else { return false }
        let today = Due(now, hasTime: false, calendar: calendar)
        return choices.daysOff.contains { day in
            guard day.last <= today else { return false }
            let midnight = day.last.adding(days: 1, calendar: calendar).startOfDay(calendar: calendar)
            let shift = choices.hours(on: day.last, calendar)
            let back = day.part == .first ? shift?.lowerBound ?? midnight : max(midnight, shift?.upperBound ?? midnight)
            return checked < back && back <= now
        }
    }
    func value(of watch: Watch) -> String? {
        guard opens(profile(of: watch), after: max(now, .now)) == nil, watch.rule != .outage || watch.state.holds != true else { return nil }
        return watch.state.value
    }

    /// The watches from the other part of the day.
    private var waitingWatches: Set<Int> { Set(store.watches.filter { opens($0, after: max(now, .now)) != nil }.map(\.id)) }
    func isHeldBack(_ alert: Alert) -> Bool { alert.watchID.map(waitingWatches.contains) ?? false }
    /// The alerts that may be seen. Nothing shows the others, counts them or takes them for read before it is their turn.
    var alerts: [Alert] {
        guard prefs.isOn(.watch) else { return [] }
        let waiting = waitingWatches
        return waiting.isEmpty ? store.alerts : store.alerts.filter { !($0.watchID.map(waiting.contains) ?? false) }
    }
    func markAlertsSeen(_ ids: Set<Int>) { store.markAlertsSeen(on: ids, butOf: waitingWatches) }
    func clearAlerts(_ ids: Set<Int>) { store.clearAlerts(on: ids, butOf: waitingWatches) }

    /// Whether any watch cares.
    var hasTimedWatches: Bool {
        prefs.isOn(.watch) && store.watches.contains { profile(of: $0) != nil || $0.source.belongsToWork && !prefs.calendarChoices.daysOff.isEmpty }
    }
    func isTimed(_ alert: Alert) -> Bool { store.watches.contains { $0.id == alert.watchID && profile(of: $0) != nil } }
    private func profile(of watch: Watch) -> Profile? {
        switch watch.source {
        case .mail(_, let picks): picks.profile
        case .notion(let picks): picks.profile
        default: nil
        }
    }
    func isMail(_ alert: Alert) -> Bool { store.watches.contains { if case .mail = $0.source { $0.id == alert.watchID } else { false } } }
    /// The next moment at which one part of the day is over and the other begins, if anything here depends on that.
    var nextTurn: Date {
        guard hasTimedWatches || prefs.isOn(.calendar) && calendars.access == .full else { return .distantFuture }
        let turn = [Profile.work, .personal].compactMap { opens($0) }.min() ?? .distantFuture
        return min(turn, prefs.calendarChoices.restsUntil(at: .now, calendar: calendar) ?? .distantFuture)
    }

    /// “Mon to Fri, 9:30 AM to 6:45 PM”. nil without any.
    var workHours: String? {
        let choices = prefs.calendarChoices
        guard choices.hasWork else { return nil }
        let days = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }, names = calendar.shortStandaloneWeekdaySymbols
        // Days next to each other are named by the first and the last of them.
        let runs = days.reduce(into: [[Int]]()) { runs, day in
            guard choices.workdays.contains(day) else { runs.append([]); return }
            if runs.isEmpty { runs.append([]) }
            runs[runs.count - 1].append(day)
        }.filter { !$0.isEmpty }
        let when = runs.map { run in run.count > 2 ? "\(names[run[0] - 1]) to \(names[run[run.count - 1] - 1])" : run.map { names[$0 - 1] }.joined(separator: ", ") }.joined(separator: ", ")
        func clock(_ minutes: Int) -> String { Due.clock(WrapUp.start(on: .now, minutes: minutes, calendar: calendar), calendar: calendar) }
        return "\(when), \(clock(choices.from)) to \(clock(choices.until))"
    }

    @discardableResult
    private func resume(_ id: Int) -> Bool {
        guard let watch = store.watches.first(where: { $0.id == id }) else { return false }
        return change(watch) { $0.paused = false }
    }

    /// The request headers of a watch. nil when the Keychain can't be read right now.
    func headers(of watch: Watch?) async -> [String: String]? {
        guard let watch else { return nil }
        guard watch.hasHeaders, let address = watch.source.address else { return [:] }
        return await Task.detached { [secrets = engine.secrets] in secrets.headers(for: watch.id, at: address) }.value
    }

    @discardableResult
    private func saveHeaders(_ headers: [String: String], of watch: Watch, else outcome: String, clearingOld: Bool = false) async -> Bool {
        guard watch.source.usesHeaders, let address = watch.source.address else { return true }
        let saved = await Task.detached { [secrets = engine.secrets] in secrets.set(headers, for: watch.id, at: address) }.value
        // A new watch without headers ignores any stale token left by a restored backup.
        if saved || clearingOld && headers.isEmpty { return true }
        store.problem = "The headers couldn’t be \(headers.isEmpty ? "removed from" : "saved in") the Keychain, \(outcome)."
        return false
    }

    func openEditor(_ watch: Watch) {
        let stillHere = watchPageStillHere()
        Task { if stillHere() { await edit(watch) } }
    }

    /// A second click or a late reply must not replace what somebody has begun typing.
    func edit(_ watch: Watch) async {
        guard openingWatch == nil, !changingWatches.contains(watch.id),
              let watch = store.watches.first(where: { $0.id == watch.id }) else { return }
        let stillHere = watchPageStillHere()
        openingWatch = watch.id
        defer { openingWatch = nil }
        let headers = await headers(of: watch)
        guard !Task.isCancelled, stillHere() else { return }
        guard !changingWatches.contains(watch.id), unchanged(watch) else {
            store.problem = Self.watchChanged
            return
        }
        guard let headers else { store.problem = "This watch has a token that can’t be read from the Keychain right now. Try again in a moment."; return }
        edit(WatchDraft(watch, headers: headers))
    }

    func delete(_ watch: Watch) {
        guard let watch = store.watches.first(where: { $0.id == watch.id }) else { return }
        store.deleteWatch(watch.id)
        guard !store.watches.contains(where: { $0.id == watch.id }) else { return }
        if notionList == watch.id { notionList = nil }
        if editingWatch?.id == watch.id { editingWatch = nil }
        say("Stopped watching \(watch.name)", deletedWatch: watch.hasHeaders ? watch.id : nil) { [store] in
            _ = store.restoreWatch(watch.id)
        }
    }

    /// A quit or a locked Keychain may have interrupted yesterday’s cleanup.
    func tidyWatchTokens() async {
        var last = 0
        while true {
            let ids = store.deletedWatchTokens(after: last)
            guard let end = ids.last else { return }
            for id in ids { await removeToken(id) }
            last = end
        }
    }

    @ObservationIgnored private var removingTokens = Set<Int>()
    @ObservationIgnored private var deferredRemoval = Set<Int>()

    private func removeToken(_ id: Int) async {
        guard toast?.deletedWatch != id, !store.watches.contains(where: { $0.id == id }) else { return }
        // A slow replacement may still be putting the old token back.
        if changingWatches.contains(id) { deferredRemoval.insert(id); return }
        guard removingTokens.insert(id).inserted else { return }
        defer { removingTokens.remove(id) }
        let removed = await Task.detached(priority: .utility) { [secrets = engine.secrets] in
            secrets.set([:], for: id, at: "")
        }.value
        if removed { store.removedWatchToken(id) }
        else { store.problem = "I couldn’t remove a watch token from the Keychain. I’ll try again tomorrow." }
    }
}

/// The usual ways to put something off.
enum Snooze: CaseIterable {
    case tenMinutes, hour, evening, tomorrow
    var title: String {
        switch self {
        case .tenMinutes: "10 minutes"
        case .hour: "1 hour"
        case .evening: "This evening"
        case .tomorrow: "Tomorrow morning"
        }
    }

    func date(from now: Date, calendar: Calendar) -> Date {
        func next(_ hour: Int) -> Date { calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600) }
        switch self {
        case .tenMinutes: return now.addingTimeInterval(600)
        case .hour: return now.addingTimeInterval(3600)
        case .evening: return next(18)
        case .tomorrow:
            let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow, matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
        }
    }

    /// "This evening" only makes sense before the evening, and what has not rung yet is only put off by something later.
    static func choices(for reminder: Reminder, now: Date, calendar: Calendar) -> [Snooze] {
        guard let rings = reminder.ringsAt(calendar: calendar) else { return [] }
        return allCases.filter { ($0 != .evening || calendar.component(.hour, from: now) < 18) && (rings <= now || $0.date(from: now, calendar: calendar) > rings) }
    }
}
