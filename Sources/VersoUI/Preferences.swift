import AppKit
import VersoCore
import Observation

/// Where the icon sits: a distance from the nearest corner of a particular display, so it stays put when the
/// resolution changes and returns when an external display is plugged back in.
struct IconPlace: Codable, Equatable {
    var display: String
    var fromRight: Bool, fromTop: Bool
    var x: CGFloat, y: CGFloat
}

/// Somebody the icon can be: a picture, and an animation for every occasion there is one for.
struct Persona: Codable, Equatable, Identifiable {
    var name: String
    /// The usual picture. nil is the built-in spider.
    var file: String?
    /// A celebration and its resting sheet can sit side by side, e.g. “christmas” and “christmas.rest”.
    var poses: [String: String] = [:]
    var background = IconBackground.keep.rawValue
    /// Gives a picture a hand-drawn finish.
    var isCartoon = false
    var isReversed: Bool?
    /// Latest modification time of the local pack at the last successful import.
    var importedAt: Date?
    /// Finder keeps the original dates when adding more pictures to an existing folder.
    var sheetFingerprint: String?
    /// Preserve the original look when somebody gives the character a nickname.
    var originalName: String?
    var traits: CharacterTraits?
    var sample: CharacterColours?
    var characterTheme: CharacterTheme { .init(name: name, colours: colours) }
    var colours: CharacterColours { (sample ?? .quiet).applying(CharacterTraits.named(appearanceName)).applying(traits) }
    var appearanceName: String { originalName ?? name }
    var fromSheet: Bool { file.map { Resting.applies(to: URL(filePath: $0)) } ?? false }

    func turned(onRight: Bool, inward: Bool) -> Bool {
        guard file != nil else { return false }
        let reversed = isReversed ?? false
        return inward && fromSheet ? onRight != reversed : reversed
    }

    /// On the way he looks ahead, whether or not he looks into the screen at rest. A picture that isn't a sheet stays as it is.
    func turned(goingLeft: Bool) -> Bool { turned(onRight: goingLeft, inward: true) }

    var id: String { name }
    var files: [String] { [file].compactMap { $0 } + poses.values }

    /// Return just the file this one replaces, so none of the others is thrown away.
    mutating func wear(_ name: String?, for pose: Pose, resting: Bool = false) -> String? {
        if pose == .idle { let old = file; file = name; sample = nil; return old }
        let key = resting || name?.hasSuffix(Resting.mark) == true ? pose.restKey : pose.rawValue
        let old = poses[key]
        poses[key] = name
        return old
    }

    func outfit(_ pose: Pose) -> String? { poses[pose.restKey] ?? poses[pose.rawValue] }

    static let spider = "Spider"
    static let restoreSpider = "Back to the built-in spider"
}

/// Choices that survive a restart. Each is saved the moment it changes, except for those a slider or a hand is still moving.
@MainActor @Observable
public final class Preferences {
    enum Motion: String, CaseIterable { case always, hover, never }

    @ObservationIgnored private let store: Store

    /// Pictures somebody removed whose files are still there, because Undo could bring them back.
    var leavingPictures: Set<String> { didSet { if leavingPictures != oldValue { store.set("icon.leaving", encoded(leavingPictures.sorted())) } } }

    @ObservationIgnored private var damagedPersonas: String?

    /// Everybody the icon can be, and who it is now. There is always at least one. Everything about a character is in one place,
    /// so changing over is a single step that either happens or doesn't.
    private(set) var personas: [Persona]
    private(set) var personaName: String
    var persona: Persona {
        get { personas.first { $0.name == personaName } ?? personas[0] }
        set { change(persona.name) { $0 = newValue } }
    }
    // The one who is here now
    var iconFile: String? { get { persona.file } set { persona.file = newValue } }
    var poses: [String: String] { get { persona.poses } set { persona.poses = newValue } }
    var iconBackground: IconBackground { get { IconBackground(rawValue: persona.background) ?? .keep } set { persona.background = newValue.rawValue } }
    var isCartoon: Bool { get { persona.isCartoon } set { persona.isCartoon = newValue } }

    func persona(named name: String) -> Persona? { personas.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame } }

    /// A caller can discard the old pictures only after both the list and the selection are safe on disk.
    private func savePersonas(_ list: [Persona], selected name: String, renamed: (old: String, new: String)? = nil, restoring: CharacterTheme? = nil) -> Bool {
        guard let text = encoded(list) else { return false }
        var changes: [(String, String?)] = [("icon.personas", text), ("icon.persona", name)]
        // Keep the original in the very transaction that replaces it, also after a failed attempt.
        if let damagedPersonas {
            changes.append(("icon.personas.damaged", damagedPersonas))
            changes.append(("icon.leaving", encoded(leavingPictures.sorted())))
        }
        // A pin follows a rename. Removal releases the name before another character can take it.
        var pin = pinned ?? restoring
        if let pinned {
            let target = renamed.flatMap { $0.old == pinned.name ? $0.new : nil } ?? pinned.name
            if let owner = list.first(where: { $0.name == target }) { pin = owner.characterTheme }
            else if persona(named: pinned.name) != nil { pin = nil }
        }
        if pin != pinned { changes.append(("look.character", pin.flatMap(encoded))) }
        guard store.setTogether(changes) else { return false }
        damagedPersonas = nil
        if pin != pinned { pinned = pin }
        personas = list
        personaName = name
        return true
    }

    /// Save the choice with its pictures. The import reports failures for the whole folder in
    /// one go, so keep any earlier panel message instead of showing a second error for this one.
    func install(_ character: Persona, select: Bool) -> Bool {
        var list = personas
        if let index = list.firstIndex(where: { $0.name == character.name }) { list[index] = character }
        else { list.append(character) }
        let previous = store.problem
        guard savePersonas(list, selected: select ? character.name : persona.name) else {
            store.problem = previous
            return false
        }
        return true
    }

    /// Does nothing when that one has gone meanwhile.
    @discardableResult
    func change(_ name: String, _ change: (inout Persona) -> Void) -> Bool {
        guard let i = personas.firstIndex(where: { $0.name == name }) else { return false }
        var list = personas
        change(&list[i])
        if list[i].name != name, list[i].originalName == nil { list[i].originalName = name }
        guard list[i] != personas[i] else { return true }
        if let other = persona(named: list[i].name), other.name != name { return false }
        return savePersonas(list, selected: persona.name == name ? list[i].name : persona.name, renamed: (name, list[i].name))
    }

    @discardableResult
    func add(_ persona: Persona) -> Bool {
        guard self.persona(named: persona.name) == nil else { return false }
        return savePersonas(personas + [persona], selected: self.persona.name)
    }

    @discardableResult
    func become(_ name: String) -> Bool {
        guard personas.contains(where: { $0.name == name }) else { return false }
        return persona.name == name || savePersonas(personas, selected: name)
    }

    func restore(_ character: Persona, at index: Int, select: Bool, pin: Bool) -> Bool {
        var restored = character, list = personas
        // Another folder may have used that name during the undo period.
        var suffix = 2
        while persona(named: restored.name) != nil {
            restored.originalName = character.appearanceName
            restored.name = "\(character.name) \(suffix)"
            suffix += 1
        }
        list.insert(restored, at: min(index, list.count))
        return savePersonas(list, selected: select ? restored.name : persona.name, restoring: pin ? restored.characterTheme : nil)
    }

    /// The last one can't go.
    @discardableResult
    func forget(_ name: String) -> Bool {
        let list = personas.filter { $0.name != name }
        guard let first = list.first, list.count < personas.count else { return false }
        return savePersonas(list, selected: persona.name == name ? first.name : persona.name)
    }
    /// How solid the icon is while nobody points at it.
    var iconOpacity: Double { didSet { saveSoon("icon.opacity", String(iconOpacity)) } }
    var looksInward: Bool { didSet { store.set("icon.inward", looksInward ? "1" : "0") } }
    var iconSize: Double { didSet { saveSoon("icon.size", String(iconSize)) } }
    var motion: Motion { didSet { store.set("icon.motion", motion.rawValue) } }
    var staysWhenLocked: Bool { didSet { store.set("icon.locked", staysWhenLocked ? "1" : "0") } }
    var place: IconPlace? { didSet { if place != oldValue { saveSoon("icon.place", encoded(place)) } } }

    /// Choosing “Whoever is here” can leave the pin nil and still supersede Undo.
    @ObservationIgnored private(set) var colourChoice = 0
    private var chosenTheme: Palette.ID { didSet { colourChoice += 1 } }
    private(set) var pinned: CharacterTheme?
    var theme: Palette.ID {
        get { chosenTheme }
        set {
            if newValue != chosenTheme, store.setTogether([("look.theme", newValue.rawValue)]) { chosenTheme = newValue }
        }
    }

    func chooseTheme(_ id: Palette.ID) {
        guard id != .character else { theme = id; return }
        let fromIcon = id == .verso
        guard store.setTogether([("look.theme", id.rawValue), ("look.accentFromIcon", fromIcon ? "1" : "0")]) else { return }
        chosenTheme = id
        useIconAccent = fromIcon
    }

    func refreshPin(_ character: CharacterTheme?) {
        if store.setTogether([("look.character", character.flatMap(encoded))]) { pinned = character }
    }

    func chooseColours(_ character: CharacterTheme?) {
        guard store.setTogether([("look.theme", Palette.ID.character.rawValue), ("look.character", character.flatMap(encoded))]) else { return }
        pinned = character
        chosenTheme = .character
    }
    enum Appearance: String, CaseIterable { case system, light, dark }
    var appearance: Appearance { didSet { store.set("look.appearance", appearance.rawValue) } }
    /// The user's own opacity, or nil to match the Liquid Glass setting of macOS.
    var opacity: Double? { didSet { saveSoon("look.opacity", opacity.map { String($0) }) } }
    /// Buttons and highlights take their colour from the user's own icon instead of the theme.
    private var useIconAccent: Bool
    var accentFromIcon: Bool {
        get { useIconAccent }
        set { if store.setTogether([("look.accentFromIcon", newValue ? "1" : "0")]) { useIconAccent = newValue } }
    }

    /// Verso says alerts and reminders itself, in a speech bubble. Otherwise they are macOS notifications.
    var usesBubble: Bool { didSet { store.set("alerts.bubble", usesBubble ? "1" : "0") } }
    /// While the Mac is locked, what the bubble says is shown as a macOS notification as well.
    var tellsWhenLocked: Bool { didSet { store.set("alerts.locked", tellsWhenLocked ? "1" : "0") } }
    /// Distance between the centres, in screen points. A new display or character can use the same spot.
    var bubbleOffset: CGSize? { didSet { if bubbleOffset != oldValue { save("alerts.offset", bubbleOffset) } } }
    /// Every reminder that was due before this has been announced. Kept, so that one that came due while Verso was not running
    /// is still said afterwards.
    private var savedUntil: Date?
    var announcedUntil: Date? {
        get { savedUntil }
        set {
            if store.setTogether([("alerts.until", newValue.map { String($0.timeIntervalSince1970) })]) { savedUntil = newValue }
        }
    }
    /// What Verso still has to say or is waiting for an answer to, so that quitting in the middle loses nothing.
    struct Unanswered: Codable, Hashable { var alert: Int?; var reminder: Int?; var rang: String?; var mention: String?; var answer: Int?; var warning: SpeechNote.Warning?; var work: WorkNews?; var wrapUp: Bool? }
    private(set) var unanswered: [Unanswered]

    /// Never say that a reminder has rung if the note about it couldn’t be saved.
    func remember(_ left: [Unanswered], until: Date? = nil) {
        var changes: [(String, String?)] = []
        if left != unanswered {
            guard let text = encoded(left) else { store.problem = "I couldn’t save the waiting messages. Please try again."; return }
            changes.append(("alerts.unanswered", text))
        }
        if let until, until != announcedUntil { changes.append(("alerts.until", String(until.timeIntervalSince1970))) }
        guard !changes.isEmpty, store.setTogether(changes) else { return }
        unanswered = left
        if let until { savedUntil = until }
    }

    var hasSound: Bool { didSet { store.set("alerts.sound", hasSound ? "1" : "0") } }

    /// Ask on weekdays whether everything is closed out, and at what time (minutes after midnight).
    var wrapsUp: Bool { didSet { store.set("wrapup.on", wrapsUp ? "1" : "0") } }
    /// Also when nothing is open: a plain reminder to log out.
    var wrapsUpEveryDay: Bool { didSet { store.set("wrapup.always", wrapsUpEveryDay ? "1" : "0") } }
    var wrapUpMinutes: Int { didSet { store.set("wrapup.minutes", String(wrapUpMinutes)) } }
    /// The last day this was asked or answered, so a restart does not ask again.
    /// The last day the screen went on for it.
    var litDay: String { didSet { store.set("wrapup.lit", litDay) } }
    var wrappedUpDay: String { didSet { store.set("wrapup.day", wrappedUpDay) } }
    /// Put off until then. Kept, because Verso may be updated in the meantime.
    var wrapUpSnooze: Date? { didSet { store.set("wrapup.snooze", wrapUpSnooze.map { String($0.timeIntervalSince1970) }) } }

    /// Celebrates special days, and the last one that he did.
    var celebrates: Bool { didSet { store.set("days.on", celebrates ? "1" : "0") } }
    var dressesUp: Bool { didSet { store.set("days.dress", dressesUp ? "1" : "0") } }
    var celebratedDay: String { didSet { store.set("days.last", celebratedDay) } }
    /// All special days are on until somebody chooses which ones to skip.
    var skippedDays: Set<String> { didSet { save("days.skipped", skippedDays.sorted()) } }

    /// Whose calendar is whose, when work is, and what to hear about.
    private var choices: CalendarChoices
    var calendarChoices: CalendarChoices {
        get { choices }
        set { _ = saveCalendar(newValue) }
    }

    /// Only update the screen after the whole change has reached the disk.
    @discardableResult func saveCalendar(_ new: CalendarChoices, togetherWith other: [(String, String?)] = []) -> Bool {
        if new == choices && other.isEmpty { return true }
        guard new.daysOff.count <= DayOff.limit, new.dismissedDays.count <= DayOff.limit, let text = encoded(new) else {
            store.problem = "There’s room for \(DayOff.limit) days off. Remove one and try again."
            return false
        }
        guard store.setTogether([("calendar.choices", text)] + other) else { return false }
        if choices != new { choices = new }
        return true
    }
    /// They could be read the last time, so somebody may count on hearing about birthdays.
    var readsCalendars: Bool { didSet { if readsCalendars != oldValue { store.set("calendar.read", readsCalendars ? "1" : "0") } } }
    /// The profile somebody picked by hand. It only counts on that day.
    struct DayProfile: Codable, Hashable { var profile: Profile; var day: String }
    var dayProfile: DayProfile? { didSet { save("calendar.profile", dayProfile) } }
    /// What was said from the calendars and answered, and on which day. Only fingerprints, no names.
    var heard: [String: String] { didSet { if heard != oldValue { save("calendar.heard", heard) } } }

    /// Until something is pinned, a line in Watch says that it can be done.
    var offersPins: Bool { didSet { store.set("pins.offered", offersPins ? "1" : "0") } }
    var pinServer: String? { didSet { if pinServer != oldValue { store.set("pins.server", pinServer) } } }
    struct GitLabPage: Hashable, Codable {
        var requests = false, author = Pin.Author.everyone
    }
    var gitLabPages: [String: GitLabPage] { didSet { if gitLabPages != oldValue { save("pins.pages", gitLabPages) } } }
    private(set) var pins: [Pin]
    func savePins(_ new: [Pin]) {
        guard let text = encoded(new) else { return }
        store.set("pins", text)
        if store.setting("pins") == text { pins = new }
    }

    var language: String { didSet { store.set("voice.language", language) } }
    var transcribes: Bool { didSet { store.set("voice.transcribe", transcribes ? "1" : "0") } }

    /// The Ask tab, who was asked last, and the projects T3 Code can be asked about.
    var asksWhom: Assistant { didSet { store.set("ask.who", asksWhom.rawValue) } }
    var claudeModel: ClaudeModel { didSet { store.set("ask.claude", claudeModel.rawValue) } }
    var askFolder: String { didSet { store.set("ask.folder", askFolder) } }
    var askFolders: [String] { didSet { save("ask.folders", askFolders) } }
    /// Whether Ask shows what there is already in Claude Code, Codex and T3 Code. Only this is saved, never what was found.
    var findsSessions: Bool { didSet { store.set("ask.sessions", findsSessions ? "1" : "0") } }

    private(set) var disabled: Set<Feature>
    func isOn(_ feature: Feature) -> Bool { !disabled.contains(feature) }

    /// A script can write every few minutes, also across restarts. One offer per off period is enough.
    func offerOnce(_ feature: Feature) -> Bool {
        let key = "features.offered.\(feature.rawValue)"
        guard !isOn(feature), store.setting(key) == nil else { return false }
        return store.setTogether([(key, "1")])
    }

    func setFeature(_ feature: Feature, on: Bool) -> Bool {
        var next = disabled
        if on { next.remove(feature) } else { next.insert(feature) }
        guard let value = encoded(next.map(\.rawValue).sorted()) else { return false }
        var changes: [(String, String?)] = [("features.off", value)]
        if on { changes.append(("features.offered.\(feature.rawValue)", nil)) }
        if on, feature == .watch { changes.append(WatchEngine.quietStart(for: store.watches)) }
        let now = Date.now
        if on, feature == .reminders { changes.append(("alerts.until", String(now.timeIntervalSince1970))) }
        guard store.setTogether(changes) else { return false }
        if on, feature == .reminders { savedUntil = now }
        disabled = next
        return true
    }

    /// Tabs from left to right, including those temporarily hidden.
    var tabs: [String] { didSet { save("panel.tabs", tabs) } }

    var shortcuts: [String: Shortcut] {
        didSet { _ = store.setTogether([("shortcuts", encoded(shortcuts)), ("shortcuts.clipboardKnown", "1"), ("shortcuts.doingKnown", "1")]) }
    }
    /// One size for all tabs, so that nothing moves when another one is opened. nil until somebody pulls at an edge.
    var panelSize: CGSize? { didSet { saveSoon("panel.size", encoded(panelSize)) } }
    var project: Int { didSet { store.set("tasks.project", String(project)) } }
    /// Tasks say who is on them. For those who lead a team, so it is off for everybody else.
    var hasPeople: Bool { didSet { store.set("tasks.people", hasPeople ? "1" : "0") } }
    /// Looks at what this Mac is busy with, as part of Watch.
    var watchesMac: Bool { didSet { store.set("watch.mac", watchesMac ? "1" : "0") } }
    var hasMet: Bool { didSet { store.set("welcomed", hasMet ? "1" : "0") } }

    static let usualPanel = CGSize(width: 470, height: 640), smallestPanel = CGSize(width: 440, height: 380)
    static let sizes = 44.0...160.0
    static let opacities = 0.2...1.0

    public init(store: Store) {
        self.store = store
        func flag(_ key: String, _ standard: Bool) -> Bool { store.setting(key).map { $0 == "1" } ?? standard }
        func decoded<T: Decodable>(_ key: String) -> T? { store.setting(key).flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) } }
        struct Entry: Decodable {
            let persona: Persona?
            init(from decoder: Decoder) { persona = try? Persona(from: decoder) }
        }
        let text = store.setting("icon.personas")
        let entries = text.flatMap { try? JSONDecoder().decode([Entry].self, from: Data($0.utf8)) }
        let known = entries?.compactMap(\.persona) ?? []
        let damaged = text != nil && entries?.count != known.count
        // A pending removal may belong to a character we couldn't read.
        leavingPictures = damaged ? [] : decoded("icon.leaving") ?? []
        if damaged { damagedPersonas = text }
        if !known.isEmpty { personas = known } else {
            // From before there could be more than one.
            let file = store.setting("icon.file")
            personas = [Persona(name: file == nil ? Persona.spider : "Verso", file: file, poses: decoded("icon.poses") ?? [:],
                                background: store.setting("icon.background") ?? IconBackground.keep.rawValue, isCartoon: flag("icon.cartoon", false))]
        }
        personaName = store.setting("icon.persona") ?? ""
        looksInward = flag("icon.inward", true)
        let size = store.setting("icon.size").flatMap(Double.init) ?? 76
        iconSize = min(max(size.isFinite ? size : 76, Self.sizes.lowerBound), Self.sizes.upperBound)
        let solid = store.setting("icon.opacity").flatMap(Double.init) ?? 1
        iconOpacity = min(max(solid.isFinite ? solid : 1, Self.opacities.lowerBound), Self.opacities.upperBound)
        motion = store.setting("icon.motion").flatMap(Motion.init) ?? .always
        staysWhenLocked = flag("icon.locked", false)
        place = decoded("icon.place")
        chosenTheme = store.setting("look.theme").map { Palette.ID(rawValue: $0) ?? .tokyoNight } ?? .character
        pinned = decoded("look.character")
        appearance = store.setting("look.appearance").flatMap(Appearance.init) ?? .system
        opacity = store.setting("look.opacity").flatMap(Double.init).map { min(max($0, 0), 1) }
        useIconAccent = flag("look.accentFromIcon", false)
        tellsWhenLocked = flag("alerts.locked", false)
        usesBubble = flag("alerts.bubble", true)
        bubbleOffset = decoded("alerts.offset")
        savedUntil = store.setting("alerts.until").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        unanswered = decoded("alerts.unanswered") ?? []
        hasSound = flag("alerts.sound", true)
        wrapsUp = flag("wrapup.on", true)
        wrapsUpEveryDay = flag("wrapup.always", false)
        let minutes = store.setting("wrapup.minutes").flatMap(Int.init) ?? WrapUp.standardMinutes
        wrapUpMinutes = (0..<24 * 60).contains(minutes) ? minutes : WrapUp.standardMinutes
        wrappedUpDay = store.setting("wrapup.day") ?? ""
        litDay = store.setting("wrapup.lit") ?? ""
        wrapUpSnooze = store.setting("wrapup.snooze").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        celebrates = flag("days.on", true)
        dressesUp = flag("days.dress", true)
        celebratedDay = store.setting("days.last") ?? ""
        skippedDays = decoded("days.skipped") ?? []
        choices = decoded("calendar.choices") ?? CalendarChoices()
        readsCalendars = flag("calendar.read", false)
        dayProfile = decoded("calendar.profile")
        heard = decoded("calendar.heard") ?? [:]
        pinServer = store.setting("pins.server")
        gitLabPages = decoded("pins.pages") ?? [:]
        pins = store.setting("pins").map(Pin.saved) ?? []
        offersPins = flag("pins.offered", true)
        language = store.setting("voice.language") ?? Locale.current.identifier
        transcribes = flag("voice.transcribe", true)
        asksWhom = store.setting("ask.who").flatMap(Assistant.init) ?? .claude
        claudeModel = store.setting("ask.claude").flatMap(ClaudeModel.init) ?? .opus
        askFolder = store.setting("ask.folder") ?? ""
        askFolders = decoded("ask.folders") ?? []
        findsSessions = flag("ask.sessions", true)
        disabled = Feature.off(saved: decoded("features.off"), hidden: decoded("panel.hidden") ?? [], asked: flag("ask.on", true))
        tabs = decoded("panel.tabs") ?? []
        var keys = decoded("shortcuts") ?? Shortcut.standard
        // A missing key in an old dictionary means it hasn't been offered yet. Later it means "None".
        for new in [Shortcut.Action.clipboard.rawValue, Shortcut.Action.doing.rawValue]
        where store.setting("shortcuts.\(new)Known") == nil && keys[new] == nil && !keys.values.contains(where: { $0 == Shortcut.standard[new] }) {
            keys[new] = Shortcut.standard[new]
        }
        shortcuts = keys
        // Every tab used to have a size of its own. The one that most of them had is what somebody is used to.
        let sizes = Array((decoded("panel.sizes") ?? [String: CGSize]()).values)
        func rank(_ size: CGSize) -> (Int, CGFloat) { (sizes.count { $0 == size }, -size.width * size.height) }
        panelSize = decoded("panel.size") ?? sizes.max { rank($0) < rank($1) }
        project = store.setting("tasks.project").flatMap(Int.init) ?? 0
        hasPeople = store.hasPeople
        watchesMac = flag("watch.mac", true)
        hasMet = flag("welcomed", false)
    }

    private func encoded(_ value: some Encodable) -> String? { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } }
    private func save(_ key: String, _ value: some Encodable) { store.set(key, encoded(value)) }

    @ObservationIgnored private var unsaved: [String: String?] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// For what changes many times a second under a slider. Saving waits until the hand rests: every save makes sure that the
    /// disk really has it, which takes longer than a frame.
    private func saveSoon(_ key: String, _ value: String?) {
        unsaved.updateValue(value, forKey: key)
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.flush() }
        }
    }

    func flush() {
        saving?.cancel()
        let all = unsaved
        unsaved = [:]
        for (key, value) in all { store.set(key, value) }
    }
}
