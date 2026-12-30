import AppKit
import SwiftUI
import Testing
@testable import VersoCore
@testable import VersoUI

/// Draws the real page, without a window, and holds it against the list of what can be found.
@Suite("Everything in Settings can be found", .serialized) @MainActor
final class SettingsListTests {
    private final class QuietNotifier: Notifier {
        var onResponse: (NotificationResponse) -> Void = { _ in }
        func isAllowed() async -> Bool? { false }
        func ask() async -> Bool { false }
        func hasBooked(_ ring: PlannedRing) -> Bool { false }
        func plan(_ rings: [PlannedRing], sound: Bool, replacing: Bool) {}
        func post(_ alert: VersoCore.Alert, sound: Bool, refused: @escaping @MainActor () -> Void) {}
        func post(summary: String, body: String, sound: Bool, refused: @escaping @MainActor () -> Void) {}
        func showWhileLocked(_ copies: [LockedCopy]) {}
        func clearReminders(where isOver: @escaping @MainActor (Int, String) -> Bool) {}
    }
    private struct NoPhone: PhoneLine {
        func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome { .delivered }
    }
    private struct SomeCalendars: CalendarSource {
        func access() async -> CalendarAccess { .full }
        func ask() async {}
        func look(in windows: [DateInterval]) async -> (accounts: [CalendarAccount], events: [CalendarEvent]) {
            ([CalendarAccount(id: "a", title: "Home", calendars: ["Family"])], [])
        }
        func follow(_ changed: @escaping @MainActor @Sendable () -> Void) async {}
    }

    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-settings-\(UUID())", directoryHint: .isDirectory))
    private let controller: Controller
    private var model: AppModel { controller.model }

    init() throws {
        controller = try Controller(home: home, notifier: QuietNotifier(), secrets: MemorySecrets(), pushover: NoPhone(), isTest: true)
    }
    isolated deinit {
        SettingsList.drawn = nil
        controller.stop()
        try? FileManager.default.removeItem(at: home.root)
    }

    private struct Row: Hashable { let part: String, title: String }

    /// What the page really draws, and the notes under it.
    private func draw() -> (rows: Set<Row>, notes: [Row: String], strays: Set<String>) {
        var rows: Set<Row> = [], notes: [Row: String] = [:], strays: Set<String> = []
        SettingsList.drawn = { part, title, note in
            let name = SettingsList.parts.first { $0.also == part }?.title ?? part
            guard let title else { strays.insert(name); return }
            rows.insert(Row(part: name, title: title))
            if let note { notes[Row(part: name, title: title)] = note }
        }
        let view = NSHostingView(rootView: SettingsView(model: model, languages: [Locale(identifier: "en_GB")], found: .everything))
        view.frame = CGRect(x: 0, y: 0, width: 480, height: 14_000)
        view.layoutSubtreeIfNeeded()
        SettingsList.drawn = nil
        return (rows, notes, strays)
    }

    /// The ones that only the page itself knows about.
    private let uncertain: Set<String> = ["Copies from another app", "Language"]
    /// How things stand is said under these, and not always the same.
    private let changing: Set<String> = ["Back up everything", "Folder", "greytHR"]

    private func compare(_ state: String) {
        let (rows, notes, strays) = draw()
        #expect(!rows.isEmpty, "\(state): nothing was drawn")
        #expect(strays.isEmpty, "\(state): something in \(strays) is no row. Say which entry it belongs to with .setting(…)")
        let known = Set(SettingsList.all.map { Row(part: $0.part.title, title: $0.entry.title) })
        for row in rows.subtracting(known) { Testing.Issue.record("\(state): “\(row.title)” in “\(row.part)” can’t be found. Give it an entry in SettingsList.swift.") }
        for (part, entry) in SettingsList.all where !uncertain.contains(entry.title) {
            let isDrawn = rows.contains(Row(part: part.title, title: entry.title)), isThere = part.isThere(model) && entry.isThere(model)
            #expect(isDrawn == isThere, "\(state): “\(entry.title)” in “\(part.title)” is \(isDrawn ? "" : "not ")on the page, and its entry says otherwise")
        }
        // Whatever stands under a setting finds it too.
        for (row, note) in notes where !changing.contains(row.title) {
            guard let i = SettingsList.all.firstIndex(where: { $0.part.title == row.part && $0.entry.title == row.title }) else { continue }
            let missing = People.words(note).filter { $0.count > 4 && !$0.contains(where: \.isNumber) && SettingsList.search.find($0)?[i] == nil }
            #expect(missing.isEmpty, "\(state): the note of “\(row.title)” says \(missing), and its entry doesn’t")
        }
    }

    @Test func aFreshStart() { compare("fresh") }

    @Test func everythingSwitchedOn() async throws {
        let prefs = controller.prefs
        for feature in Feature.allCases { _ = prefs.setFeature(feature, on: true) }
        (prefs.iconFile, prefs.theme, prefs.opacity) = ("mine.png", .verso, 0.5)
        (prefs.celebrates, prefs.wrapsUp, prefs.usesBubble, prefs.tellsWhenLocked, prefs.transcribes) = (true, true, true, true, true)
        prefs.skippedDays = [Festival.holi.rawValue]
        model.calendars.source = SomeCalendars()
        await model.calendars.look()
        model.calendars.claim(model.calendars.accounts, .work)
        prefs.calendarChoices.accounts["a"]?.saysEverything = true
        let safe = FileManager.default.temporaryDirectory.appending(path: "verso-safe-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: safe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: safe) }
        #expect(model.backups.turnOn(RecoveryCode.new(), in: safe))
        await model.backups.settle()
        #expect(model.hasCalendars && model.saysEvents && model.backups.isOn)
        compare("everything on")
    }

    @Test func almostEverythingSwitchedOff() {
        let prefs = controller.prefs
        for feature in Feature.allCases { _ = prefs.setFeature(feature, on: feature == .done || feature == .watch) }
        (prefs.celebrates, prefs.wrapsUp, prefs.usesBubble, prefs.transcribes) = (false, false, false, false)
        compare("almost everything off")
        _ = prefs.setFeature(.watch, on: false)
        compare("only Done")
    }

    @Test func noEntryTwice() {
        for part in SettingsList.parts { #expect(Set(part.entries.map(\.title)).count == part.entries.count, "\(part.title)") }
        for (part, entry) in SettingsList.all where entry.under != nil {
            #expect(part.entries.contains { $0.title == entry.under }, "\(entry.title)")
        }
    }

    // MARK: Finding

    /// What is shown for some words, the best first in every section.
    private func found(_ text: String) -> [String: [String]] {
        (SettingsFound(text, in: model)?.ranks ?? [:]).mapValues { ranks in ranks.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key) }
    }

    @Test(arguments: [
        ("dark mode", "Theme", "Light or dark"), ("quiet", "Alerts and reminders", "Sound"), ("noise", "Alerts and reminders", "Sound"),
        ("mute", "Alerts and reminders", "Sound"), ("hotkey", "Shortcuts that work in every app", "Open or close Verso"),
        ("password", "Verso", "Encrypt my data"), ("password", "Backup", "Back up everything"), ("size", "Icon", "Size"),
        ("transparent", "Theme", "Glass"), ("transparent", "Icon", "Opacity"), ("start with my Mac", "Verso", "Start at login"),
        ("google", "Calendars", "Your calendars"), ("whatsapp style backup", "Backup", "Back up everything"),
        ("GITHUB", "Animations", "GitLab"), ("tokyo", "Theme", "Colours"), ("rose pine", "Theme", "Colours"),
        ("diwali", "Special days", "Which days"), ("maccy", "Notebook", "Copies from another app"), ("transcirbe", "Voice notes", "Turn speech into text"),
        ("quit", "Verso", "Version"), ("pushover", "iPhone", "Alerts on your iPhone"), ("vacation", "Calendars", "Days off"),
    ])
    func byWhatSomebodyWants(_ text: String, _ part: String, _ title: String) {
        #expect(found(text)[part]?.contains(title) == true, "\(found(text))")
    }

    @Test func theBestIsFirstInItsSection() {
        #expect(found("size")["Icon"]?.first == "Size")
        #expect(found("clipboard")["Notebook"]?.first == "Open the clipboard")
        #expect(found("size")["Backup"] == nil)
    }

    @Test func whatHasToBeChosenFirstIsShownInstead() {
        controller.prefs.celebrates = false
        #expect(found("costume")["Special days"] == ["Celebrate them", "Dress up"])
        controller.prefs.celebrates = true
        #expect(found("costume")["Special days"] == ["Dress up"], "it is there, so there is nothing to choose first")
    }

    @Test func aSwitchedOffPageOffersItself() {
        model.setFeature(.notebook, on: false)
        let search = SettingsFound("regex", in: model)
        #expect(search?.offers == [.notebook: 1] && search?.ranks["Features"]?["Notebook"] != nil && search?.isEmpty == false)
        model.setFeature(.notebook, on: true)
        #expect(SettingsFound("regex", in: model)?.offers == [:])
        // These two are found elsewhere, whether or not there is a calendar.
        model.setFeature(.calendar, on: false)
        #expect(SettingsFound("greythr", in: model)?.offers == [:])
        #expect(SettingsFound("birthdays anniversaries", in: model)?.offers == [.calendar: 2])
    }

    @Test(arguments: [
        ("voice shortcut", Feature.ideas), ("clipboard shortcut", .notebook), ("launcher", .tasks), ("task animation", .tasks),
        ("bug fixed", .tasks), ("pasted animation", .notebook), ("ask shortcut", .ask), ("meeting notes animation", .watch),
    ])
    func aShortcutOrAnimationOfSuchAPageOffersItToo(_ text: String, _ feature: Feature) {
        for other in Feature.allCases { _ = controller.prefs.setFeature(other, on: other == .done) }
        let search = SettingsFound(text, in: model)
        #expect(search?.offers[feature] != nil && search?.ranks["Features"]?[feature.title] != nil && search?.isEmpty == false, "\(String(describing: search?.offers))")
    }

    @Test func aPageThatIsOffStaysOutOfTheWay() {
        for other in Feature.allCases { _ = controller.prefs.setFeature(other, on: other == .done) }
        for text in ["shortcut", "hotkey", "keyboard"] { #expect(SettingsFound(text, in: model)?.offers == [:], "\(text)") }
        #expect(SettingsFound("stop animations", in: model)?.offers == [.notebook: 1], "that one has a setting of its own for it")
    }

    /// The titles as they stand on the page, from top to bottom.
    private func rows(_ text: String) -> [String] {
        guard let search = SettingsFound(text, in: model) else { return [] }
        return SettingsList.parts.flatMap { part -> [String] in
            let ranks = search.ranks[part.title] ?? [:]
            let shown = part.entries.enumerated().filter { ranks[$0.element.title] != nil && part.isThere(model) && $0.element.isThere(model) }
            return shown.sorted { (ranks[$0.element.title]!, $0.offset) < (ranks[$1.element.title]!, $1.offset) }.map { "\(part.title) > \($0.element.title)" }
        }
    }

    /// Everyday searches, and a row that has to be among the first five.
    @Test(arguments: [
        // One or many
        ("characters", "Character > Character"), ("passwords", "Verso > Encrypt my data"), ("backups", "Backup > Restore a backup"),
        ("backups", "Backup > Back up everything"), ("holidays", "Special days > Celebrate them"), ("holidays", "Calendars > Days off"),
        ("pictures", "Icon > Picture"), ("shortcut", "Shortcuts that work in every app > Write something down"), ("birthday", "Calendars > Birthdays and anniversaries"),
        ("tabs", "Features > Ideas"), ("assistant", "Features > Ask"), ("colour", "Theme > Colours"), ("reminder", "Features > Reminders"),
        // What to do with it is said in passing
        ("disable sound", "Alerts and reminders > Sound"), ("stop animations", "Icon > Movement"), ("enable notifications", "Alerts and reminders > Who tells you"),
        ("hide icon", "Icon > Opacity"), ("show version", "Verso > Version"), ("don’t disturb", "Alerts and reminders > Sound"), ("don't disturb", "Calendars > Work"),
        ("do not disturb", "Calendars > Work"), ("mute notifications", "Alerts and reminders > Sound"),
        // Other names
        ("working hours", "Calendars > Work"), ("office hours", "Calendars > Work"), ("delete data", "Verso > Your data"), ("export data", "Backup > Back up everything"),
        ("login password", "Verso > Encrypt my data"), ("sync", "Backup > Back up everything"), ("start up", "Verso > Start at login"), ("startup", "Verso > Start at login"),
        ("autostart", "Verso > Start at login"), ("start with my Mac", "Verso > Start at login"), ("uninstall", "Verso > Terminal command"), ("quit", "Verso > Version"),
        ("tutorial", "Verso > First steps"), ("set up", "Verso > First steps"), ("setup", "Verso > First steps"), ("set up backup", "Backup > Back up everything"), ("how do i set up a backup", "Backup > Back up everything"), ("set up notifications", "Alerts and reminders > Who tells you"), ("dark mode", "Theme > Light or dark"), ("auto dark mode", "Theme > Light or dark"), ("transparent window", "Theme > Glass"),
        ("bigger icon", "Icon > Size"), ("lock screen", "Icon > On the lock screen"), ("google calendar", "Calendars > Your calendars"),
        ("vacation", "Calendars > Days off"), ("clipboard history", "Notebook > Keep what I copy"), ("clear clipboard", "Notebook > Clear unpinned copies"),
        ("voice language", "Voice notes > Turn speech into text"), ("dictation", "Voice notes > Turn speech into text"), ("push notifications", "iPhone > Alerts on your iPhone"),
        ("whatsapp style backup", "Backup > Back up everything"), ("icloud backup", "Backup > Back up everything"), ("notion", "Features > Watch"),
        ("chatgpt", "Assistants > ChatGPT"), ("hotkeys", "Shortcuts that work in every app > Write something down"), ("log out reminder", "Before you leave > Ask me to close out my tasks"),
    ])
    func everydaySearches(_ text: String, _ row: String) async {
        model.calendars.source = SomeCalendars()
        await model.calendars.look()
        _ = controller.prefs.setFeature(.ask, on: true)
        #expect(rows(text).prefix(5).contains(row), "“\(text)”: \(rows(text).prefix(9))")
    }

    @Test func aBetterRowIsNotBehindAnother() {
        #expect(found("start up")["Verso"]?.first == "Start at login")
        #expect(found("uninstall")["Features"] == nil, "it is not a mistake for “installed”")
        for text in ["slack", "xylophone", "blok"] { #expect(rows(text).isEmpty, "“\(text)”: \(rows(text))") }
        #expect(found("notion")["Icon"] == nil, "nor is this one for “motion”")
    }

    @Test func nothingFoundSaysSoAndItsExampleAlwaysHelps() {
        #expect(SettingsFound("xylophone", in: model)?.isEmpty == true)
        #expect(SettingsFound("  ", in: model) == nil)
        for feature in Feature.allCases { _ = controller.prefs.setFeature(feature, on: feature == .done) }
        #expect(SettingsFound(SettingsList.example, in: model)?.isEmpty == false)
    }

    @Test func leavingSettingsEndsTheSearch() {
        model.showsSettings = true
        model.notebook.clearing = true
        model.settingsText = "sound"
        #expect(model.isFindingSettings)
        #expect(!model.notebook.clearing, "a question underneath would take the first Escape for itself")
        model.showsSettings = false
        #expect(model.settingsText.isEmpty && model.settingsFound == nil && !model.isFindingSettings)
        model.showsSettings = true
        model.settingsText = "sound"
        model.featuresRequest += 1
        #expect(model.settingsText.isEmpty, "Choose features… leads to the features")
    }
}
