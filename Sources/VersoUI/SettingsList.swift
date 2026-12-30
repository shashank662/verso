import SwiftUI
import VersoCore

/// One setting, as the search in Settings knows it.
struct SettingEntry {
    /// The same as the title of its row. That is how the two find each other.
    let title: String
    /// What stands under the title, so that its words can be found as well.
    let note: String
    /// What else people call it, or want from it.
    let words: String
    /// The setting that has to be chosen first. It is shown as long as this one isn't there.
    let under: String?
    /// The feature that brings it, if that isn't the one of its section.
    let page: Feature?
    /// Whether the page shows it right now.
    let isThere: @MainActor (AppModel) -> Bool

    init(_ title: String, note: String = "", words: String, under: String? = nil, page: Feature? = nil, isThere: @escaping @MainActor (AppModel) -> Bool = { _ in true }) {
        (self.title, self.note, self.words, self.under, self.page, self.isThere) = (title, note, words, under, page, isThere)
    }
}

/// A section of Settings.
struct SettingsPart {
    let title: String
    /// Its other title. Some depend on what is switched on.
    let also: String?
    /// The feature that brings the section, if it isn't there.
    let page: Feature?
    let isThere: @MainActor (AppModel) -> Bool
    let entries: [SettingEntry]

    init(_ title: String, also: String? = nil, page: Feature? = nil, isThere: (@MainActor (AppModel) -> Bool)? = nil, _ entries: [SettingEntry]) {
        (self.title, self.also, self.page, self.entries) = (title, also, page, entries)
        self.isThere = isThere ?? { model in page.map(model.prefs.isOn) ?? true }
    }
}

/// Everything that can be found in Settings.
///
/// A new row needs an entry here, in the part with the title of its section:
///
///     .init("Title of the row", note: "What stands under it.", words: "what else people call it"),
///
/// A new section needs a part of its own. What isn't a row, such as a grid, says which entry it belongs to with `.setting("Title")`.
/// `SettingsListTests` says what is missing.
@MainActor
enum SettingsList {
    static let parts: [SettingsPart] = [
        .init("Features", Feature.allCases.map { .init($0.title, note: $0.detail, words: words(for: $0) + " page tab feature hide show order enable disable") }),
        .init("Character", [
            .init("Character", note: "For somebody new, drop a folder of sheets onto the icon. It has the name of the character and at least an idle in it.",
                  words: "who figure mascot persona avatar pet spider rename name choose restore"),
        ]),
        .init("Icon", [
            .init("Picture", note: "Drop a GIF, WebP, APNG or any picture here or straight onto the icon. A folder of sheets works too.",
                  words: "image photo own custom built-in spider choose logo look figure"),
            .init("Background", words: "keep remove circle transparent cut out round green", under: "Picture") { $0.prefs.iconFile != nil },
            .init("Direction", note: "Drawn facing the other way? Turn it around.", words: "looks into the screen flip mirror left right reverse", under: "Picture") { $0.prefs.iconFile != nil },
            .init("Finish", words: "cartoon comic style outline as it is", under: "Picture") { $0.prefs.iconFile != nil },
            .init("Size", words: "bigger smaller larger big small tiny huge scale"),
            .init("Opacity", note: "Always solid while you point at it.", words: "transparent transparency see-through fade faint invisible hide"),
            .init("Movement", note: "It always holds still in Low Power Mode and when the screen is off.",
                  words: "always when I point never move motion moving animation animate still stop pause freeze calm distracting battery reduce"),
            .init("On the lock screen", note: "Only the figure. Nothing you wrote down, and nothing that came in.", words: "locked away visible") { _ in SkyLight.shared != nil },
        ]),
        .init("Animations", [
            .init("Animations", note: "Give each occasion its own. Drop a sprite sheet on plain green, a GIF or a picture on a slot. An image generator such as Gemini can draw the sheets: each slot has a button that copies its prompt.",
                  words: "moves copy one prompt for all of them remove ai"),
        ] + Pose.slots.map { pose in
            .init(pose.title, words: pose == .gitlab ? "github" : pose == .leaving ? "log out" : "", page: pose.page) { $0.uses(pose) }
        }),
        .init("Special days", [
            .init("Celebrate them", note: "A greeting on the day, and an outfit from three days before. Off means none of it.", words: "holiday festival party celebration"),
            .init("Dress up", note: "Without it, there is only the greeting.", words: "outfit costume clothes hat", under: "Celebrate them") { $0.prefs.celebrates },
            .init("Which days", note: "Choose a day to see it now. Use its menu to skip it. Right-click the ones you don’t celebrate.",
                  words: Festival.allCases.map(\.title).joined(separator: " ") + " holiday festival copy prompt resting states skip add", under: "Celebrate them") { $0.prefs.celebrates },
        ]),
        .init("Theme", [
            .init("Colours", words: "color colour palette scheme skin design whoever is here " + Palette.all.map(\.title).joined(separator: " ")),
            .init("Light or dark", words: "dark mode light mode night day black white bright appearance follow macOS system automatic"),
            .init("Glass", note: "Follows the Liquid Glass slider in System Settings, Appearance.", words: "match macOS my own transparent transparency see-through translucent blur window"),
            .init("Opacity", note: "Text can get hard to read over a bright window.", words: "transparent transparency see-through translucent solid glass", under: "Glass") { $0.prefs.opacity != nil },
            .init("Highlight colour", words: "accent color from the theme from my icon", under: "Colours") { $0.prefs.theme != .character && $0.prefs.iconFile != nil },
        ]),
        .init("Assistants", page: .ask, Assistant.allCases.map { who in
            .init(who.title, note: "Questions go through the tools signed in on this Mac. \(who.whereToGet) \(who.howToSignIn) " + (who == .t3code ? "Threads work in your real projects, as if you had started them there." : "Can’t see your files."),
                  words: "ai chat bot llm model login sign in account ready " + maker(of: who))
        } + [
            .init("Sessions on this Mac", note: "Ask lists what you began in Claude Code, Codex and T3 Code. Verso looks once a day and saves none of it.",
                  words: "existing threads chats conversations resume continue open history recent list terminal"),
        ]),
        .init("Notebook", page: .notebook, [
            .init("Keep what I copy", note: "Passwords marked as private and well-known kinds of keys are skipped.", words: "clipboard history copies paste manager record save password"),
            // Whether there is one is only known once the row above has looked.
            .init("Copies from another app", words: "import bring over move clipboard " + ClipSource.allCases.map(\.title).joined(separator: " "), under: "Keep what I copy") { _ in false },
            .init("Open the clipboard", words: "clipboard position where window " + ClipPosition.allCases.map(\.title).joined(separator: " ")),
            .init("Paste right away", note: "Turn off to copy with Return.", words: "automatic insert clipboard enter"),
            .init("Act out each paste", note: "A second of your character’s own style. Not while animations are paused.", words: "animation clipboard", under: "Paste right away") { $0.notebook.options.pasteRightAway },
            .init("Copies from my iPhone", words: "universal clipboard handoff sync phone ipad"),
            .init("Never keep text that matches", words: "regular expression regex pattern filter ignore exclude private secret password clipboard"),
            .init("Keep unpinned copies for", words: "days forever how long delete expire clipboard history"),
            .init("Keep at most", note: "Up to 500 MB of pictures altogether.", words: "limit count number of copies space storage disk clipboard history"),
            .init("Read words in pictures", words: "ocr text recognition image screenshot clipboard"),
            .init("Never from these apps", words: "exclude ignore skip block private password choose clipboard"),
            .init("Clear unpinned copies", words: "delete erase remove empty wipe clipboard history"),
        ]),
        .init("Shortcuts that work in every app", Shortcut.Action.allCases.map { action in
            .init(action.title, note: action == .clipboard ? "Replaces ⇧⌘V for plain paste in other apps while keeping copies." : "", words: "hotkey keyboard key combination keys global " + words(for: action), page: action.page) { $0.uses(action) }
        }),
        .init("Alerts and reminders", also: "Alerts", page: .reminders, isThere: { $0.hasAlerts || $0.hasPlans }, [
            .init("Who tells you", note: "Drag a bubble to move it. Double-click its title to reset. Flick to dismiss. In the top right corner, also while Verso isn’t running.",
                  words: "notification notifications speech banner popup macOS permission"),
            .init("Also while locked", note: "As a notification on the lock screen, until you unlock. System Settings decides whether the words show there.", words: "away notifications", under: "Who tells you") { $0.prefs.usesBubble },
            .init("Sound", words: "noise noisy quiet mute silent silence loud volume ring beep audio alert notification do not disturb"),
        ]),
        .init("Watch", page: .watch, [
            .init("This Mac", note: "What slows it down, now and in the last six hours. Verso looks once a minute, and keeps it in memory only.",
                  words: "slow slowdown speed performance busy activity monitor process processes processor cpu memory ram disk apps task manager quit force stop end"),
        ]),
        .init("Tasks", page: .tasks, [
            .init(SettingWords.people, note: SettingWords.leads, words: "assign assignee team owner people lead"),
        ]),
        .init("Calendars", page: .calendar, [
            .init("Your calendars", note: "Allow full access to see events and hear about birthdays and anniversaries. You sign in on Google’s own page there.",
                  words: "google icloud outlook exchange account connect add sync permission access personal work everything events forget contacts"),
            .init("Birthdays and anniversaries", words: "on the day before a week early ahead remind birthday", under: "Your calendars") { $0.hasCalendars },
            .init("Before an event", words: "minutes min early ahead remind meeting lead", under: "Your calendars") { $0.hasCalendars && $0.saysEvents },
        ] + hours),
        .init("Work hours and days off", isThere: { $0.usesWorkHours && !$0.prefs.isOn(.calendar) }, hours),
        .init("iPhone", page: .reminders, isThere: { $0.hasPhoneNews }, [
            .init("Alerts on your iPhone", note: "What Verso has to say can reach your iPhone through the app Pushover, readable only there. Nothing can be sent while this Mac sleeps.",
                  words: "phone mobile push notification send away always when to send test connect disconnect user key api token encryption copy"),
        ]),
        .init("Before you leave", page: .tasks, isThere: { $0.hasPlans }, [
            .init("Ask me to close out my tasks", note: "Monday to Friday, unless you have the day or afternoon off. Skipped when nothing is open or your Mac is asleep or locked.",
                  words: "ask about open reminders evening end of day log out logout logging wrap up time wrap-up"),
            .init("Also when nothing is open", note: "A reminder to log out on every working day.", words: "logout every evening", under: "Ask me to close out my tasks") { $0.prefs.wrapsUp },
        ]),
        .init("Voice notes", page: .ideas, [
            .init("Turn speech into text", note: "Done on this Mac. Recordings are never sent anywhere.", words: "transcribe transcription dictation microphone recording audio private"),
            // Which ones there are is only known once macOS has said so.
            .init("Language", words: "english german hindi french spanish speech transcription accent", under: "Turn speech into text") { _ in false },
        ]),
        .init("Backup", [
            .init("Back up everything", note: "One encrypted file with all you keep here. It brings Verso back on a new Mac.",
                  words: "whatsapp style automatic cloud icloud drive sync save export data copy password code secure turn on now move transfer"),
            .init("How often", note: "One that was missed is made up for.", words: "daily weekly monthly every day automatic schedule frequency", under: "Back up everything") { $0.backups.isOn },
            .init("Folder", note: "The last three from this Mac are kept.", words: "where location change disk icloud drive", under: "Back up everything") { $0.backups.isOn },
            .init("Also include", note: "Ideas, tasks, reminders, notebook and settings are always in it.", words: "passwords and tokens clipboard recordings characters", under: "Back up everything") { $0.backups.isOn },
            .init("Turn off backups", words: "stop disable", under: "Back up everything") { $0.backups.isOn },
            .init("Restore a backup", note: "What you have now is kept in a folder of its own.", words: "import bring back recover new Mac move transfer whatsapp"),
        ]),
        .init("Verso", [
            .init("Start at login", note: "From your next login, macOS restarts Verso if it crashes.", words: "start with my Mac launch start up startup open automatically boot autostart run"),
            .init("First steps", note: "The few questions from the first start.", words: "set up again setup welcome onboarding tour tutorial introduction begin"),
            .init("Terminal command", note: "Lets scripts send alerts, ideas, tasks and reminders. Try: verso help", words: "install remove uninstall cli shell command line script automation"),
            .init("Your data", note: "This Mac keeps your recordings and daily database backups. Nothing is uploaded. Messages to your iPhone are encrypted. Ask sends your chat to your chosen assistant.",
                  words: "show in finder files folder database where location privacy private delete erase export"),
            .init("Encrypt my data", note: "Other programs can’t read Verso’s files then. Asks for Touch ID or your password each time it starts.",
                  words: "encryption login password lock protect secure security fingerprint recovery code private privacy vault"),
            .init("Version", words: "quit exit close number about new newer newest latest update updates upgrade release download check build"),
        ]),
    ]

    /// They are in either of two sections.
    private static let hours: [SettingEntry] = [
        .init("Work", note: "Personal alerts wait until it’s over. Work alerts wait until it starts.", words: "hours time working day workday weekend monday friday shift office quiet do not disturb schedule"),
        .init("On days off", note: "The earliest time for personal alerts.", words: "weekend morning sleep start"),
        .init("Days off", words: "vacation holiday leave time off add absence sick"),
        .init("greytHR", note: "Holidays and leave from greytHR.", words: "vacation holiday leave company hr portal connect sign in"),
        .init("Pause work watches on days off", words: "vacation holiday rest stop quiet"),
    ]

    private static func words(for feature: Feature) -> String {
        switch feature {
        case .ideas: "note notes voice recording audio thought memo"
        case .tasks: "todo to-do board kanban project issue"
        case .reminders: "reminder alarm notification"
        case .calendar: "calendars event events meeting google birthday"
        case .watch: "watches monitor website price github gitlab notion gmail mail alert pin pins"
        case .notebook: "clipboard notes copy paste books snippets"
        case .done: "history finished completed archive"
        case .ask: "ai claude chatgpt assistant question"
        }
    }

    private static func words(for action: Shortcut.Action) -> String {
        switch action {
        case .capture: "capture new note idea task quick"
        case .voice: "record recording microphone dictate"
        case .panel: "show hide window toggle"
        case .ask: "ai claude chatgpt question"
        case .clipboard: "paste history copies"
        case .doing: "command palette launcher search complete"
        }
    }

    private static func maker(of who: Assistant) -> String {
        switch who {
        case .claude: "anthropic code"
        case .chatgpt: "openai codex gpt"
        case .antigravity: "google gemini agy"
        case .t3code: "t3code threads projects"
        }
    }

    /// Every setting with its section, in the order of the page.
    static let all: [(part: SettingsPart, entry: SettingEntry)] = parts.flatMap { part in part.entries.map { (part, $0) } }
    /// Its title counts most, then what else people call it, then the section and the note.
    static let search = WordSearch(all.map { [$0.entry.title, $0.entry.words, [$0.part.title, $0.part.also ?? ""].joined(separator: " "), $0.entry.note] })
    /// Words that always find something, for whoever found nothing.
    static let example = "sound"

    /// The tests listen to which settings are drawn: in which section, the title and what stands under it. Without a title it is
    /// something that belongs to no entry.
    static var drawn: ((_ part: String, _ title: String?, _ note: String?) -> Void)?
}

/// What fits the words that were typed. It is worked out when they change and not when a setting does, so what somebody switches
/// on or off there stays where it is.
struct SettingsFound: Equatable {
    private(set) var text = ""
    /// How well each setting fits, by the title of its section and its own. The lower the number, the better.
    private(set) var ranks: [String: [String: Int]] = [:]
    /// Features that are off, and how many settings each of them would bring.
    private(set) var offers: [Feature: Int] = [:]
    /// None of it can be seen.
    private(set) var isEmpty = true

    @MainActor
    init?(_ text: String, in model: AppModel) {
        guard let hits = SettingsList.search.find(text) else { return nil }
        self.text = text
        var missing: [Feature: (titles: Set<String>, rank: Int)] = [:], seen: Set<String> = []
        func isShown(_ part: SettingsPart, _ entry: SettingEntry) -> Bool { part.isThere(model) && (entry.isThere(model) || entry.under != nil) }
        let shown = Set(hits.keys.map { SettingsList.all[$0] }.filter { isShown($0.part, $0.entry) }.map(\.part.title))
        for i in hits.keys.sorted() {
            let (part, entry) = SettingsList.all[i], rank = hits[i] ?? 0
            add(entry.title, to: part, rank)
            if isShown(part, entry) {
                if let under = entry.under, !entry.isThere(model) { add(under, to: part, rank) }
                isEmpty = false
                seen.insert(entry.title)
            } else if let page = entry.page ?? part.page, !model.prefs.isOn(page) {
                // Whoever looks for "shortcut" finds those that are there, and needs no page for one more.
                if entry.page != nil, shown.contains(part.title) { continue }
                // The first thing to do is to turn on the page. What has to be chosen after that comes with it.
                if let under = entry.under { add(under, to: part, rank) }
                let known = missing[page] ?? ([], rank)
                missing[page] = (known.titles.union([entry.title]), min(known.rank, rank))
            }
        }
        for (page, wanted) in missing {
            let titles = wanted.titles.subtracting(seen)
            guard !titles.isEmpty, let features = SettingsList.parts.first else { continue }
            offers[page] = titles.count
            add(page.title, to: features, wanted.rank)
            isEmpty = false
        }
    }

    /// The same words once more, after something was switched. What was there keeps its place, and what has to be chosen first again
    /// joins it, so that nobody who switches something off here is left with an empty page.
    @MainActor
    func now(in model: AppModel) -> SettingsFound {
        guard var now = SettingsFound(text, in: model) else { return self }
        // A switch that was offered stays under the pointer, whatever came of it.
        now.isEmpty = now.isEmpty && offers.isEmpty
        now.offers.merge(offers) { new, _ in new }
        now.ranks.merge(ranks) { new, old in new.merging(old, uniquingKeysWith: min) }
        return now
    }

    /// All there is, for the tests.
    @MainActor
    static var everything: SettingsFound {
        var all = SettingsFound()
        for (part, entry) in SettingsList.all { all.add(entry.title, to: part, 0) }
        all.isEmpty = false
        return all
    }
    private init() {}

    private mutating func add(_ title: String, to part: SettingsPart, _ rank: Int) {
        for name in [part.title, part.also].compactMap({ $0 }) {
            ranks[name, default: [:]][title] = min(ranks[name]?[title] ?? rank, rank)
        }
    }
}

extension Pose {
    /// The feature that brings the occasion. For some it is only one of several.
    var page: Feature? {
        switch self {
        case .listening, .idea: .ideas
        case .task, .story, .strike, .finisher, .bug, .squash, .done, .cleared, .leaving: .tasks
        case .noted, .reminder, .send: .reminders
        case .guarding, .news, .good, .trouble, .price, .site, .page, .json, .feed, .mail, .gitlab, .meeting, .command, .file, .hook: .watch
        case .paste: .notebook
        default: nil
        }
    }
}

extension Shortcut.Action {
    /// The same for a shortcut.
    var page: Feature? {
        switch self {
        case .capture, .voice: .ideas
        case .ask: .ask
        case .clipboard: .notebook
        case .doing: .tasks
        case .panel: nil
        }
    }
}

extension AppModel {
    /// Whether an occasion can come up at all.
    func uses(_ pose: Pose) -> Bool {
        switch pose {
        case .done, .cleared, .leaving: hasPlans
        case .send: hasPhoneNews
        default: pose.page.map(prefs.isOn) ?? true
        }
    }

    var hasCalendars: Bool { calendars.access == .full && !calendars.accounts.isEmpty }
    /// Some calendar speaks up about everything in it.
    var saysEvents: Bool { prefs.calendarChoices.accounts.values.contains { $0.profile != nil && $0.saysEverything } }
}
