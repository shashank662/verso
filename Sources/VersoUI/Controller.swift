import AppKit
import VersoCore
import SwiftUI

/// Lets the first click on a floating window count, instead of only bringing it forward.
final class ClickThroughHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the windows and connects them to the store, the watch engine and macOS.
@MainActor
public final class Controller {
    public let store: Store
    let engine: WatchEngine
    let prefs: Preferences
    let voice: VoiceDesk
    let phone: PhoneDesk
    let model: AppModel
    let notifier: any Notifier
    let iconWindow: IconWindow
    let lockScreen = LockScreen()
    private(set) var panel: FloatingPanel?
    private(set) var bubble: SpeechWindow?
    private(set) var capture: FloatingPanel?
    private(set) var doing: FloatingPanel?
    private var doingSince = Date.distantPast
    private var doingIsOver = true
    /// For so long a keyboard that is lost is taken back. After that somebody has gone on somewhere else.
    var doingSettles = 0.4
    private(set) var pill: FloatingPanel?
    /// The questions of the first start. There for as long as somebody isn't through with them, also while something else is in its place.
    private(set) var welcome: FloatingPanel?
    private weak var leavingSetup: FloatingPanel?
    private(set) var notes: [SpeechNote] = [] { didSet { rememberNotes(); settlePhone(oldValue) } }

    private let hotkeys = Hotkeys()
    private(set) lazy var clipboard = {
        let window = ClipWindow(model.notebook, testing: isTest)
        window.onPasted = { [weak self] in self?.actOutPaste() }
        return window
    }()

    /// Never over something he is saying or a voice note, and never while somebody drags him.
    private func actOutPaste() {
        guard model.notebook.options.actsOutPastes, open.isEmpty, !voice.isRecording, !iconWindow.icon.isHeld else { return }
        wardrobe.perform([.paste], else: .happy)
    }

    func toggleClipboard() {
        guard model.notebook.present(), model.notebook.options.enabled, !isSleeping else { return }
        // Whoever types in one of Verso's own windows wants it there. Otherwise it goes to the app behind them.
        let own = clipboard.open ? nil : [capture, doing, panel].compactMap { $0 }.first { $0.isOpen && hasKeyboard($0) }
        clipboard.toggle(over: own, keyboard: giveKeyboard)
    }
    private var motion: MotionPolicy?
    private var reducedMotion = Motion.isReduced
    private let launchGuard: LaunchGuard
    /// After repeated crashes, leave outside files and unfinished work alone until asked.
    var isCareful: Bool { model.resumeAfterCrash != nil }
    /// Tests drive the windows themselves and must not register shortcuts or watch the whole Mac.
    private let isTest: Bool

    private var outsideClicks: Any?
    private var clock: Timer?
    private(set) var ringTimer: Timer?
    private var noteTimer: Task<Void, Never>?
    private var panelRelease: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    /// The note in the speech bubble.
    private var showing: SpeechNote?
    /// Set once the notes from the last time are back. Until then an empty list means nothing.
    private var remembersNotes = false
    private var hiding: Task<Void, Never>?
    private(set) var wardrobe: Wardrobe!
    private var glassWatch: NSKeyValueObservation?, nightWatch: NSKeyValueObservation?
    private var resizeWatch: (any NSObjectProtocol)?
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []
    private var lastLook = Date.now
    private var missedSince: Date?
    private(set) var wrapUpSnooze: Date? {
        get { prefs.wrapUpSnooze }
        set { if newValue != prefs.wrapUpSnooze { prefs.wrapUpSnooze = newValue } }
    }
    var lightUp: () -> Void = Presence.lightUp
    /// The question is only back after a restart. The screen went on for it before.
    private var isAskedAgain = false
    /// Only the installed app posts announcements to the system.
    var playSound: (String) -> Void = { _ in }
    var announceToVoiceOver: (String) -> Void = { _ in }
    private(set) var screenLocked = false
    /// What macOS says about the lock right now. The notices about it can come late, or while Verso isn’t running.
    /// nil in tests that only send the notices.
    var isScreenLocked: (() -> Bool)?
    /// What somebody has had in sight before the Mac was locked. They needn’t be told that again.
    private var seenBeforeLock: Set<UUID> = []
    /// The same when the Mac fell asleep, for a lock that is only found out about on waking.
    private var seenBeforeSleep: Set<UUID>?
    private var unlockedAt = Date.distantPast
    /// Notes that wait for their hours. They are said when those have come.
    private var heldBack: Set<UUID> = []
    /// What was said after the last key or click may have been said to an empty chair.
    private var seen: Set<UUID> { let touched = Date.now.addingTimeInterval(-idleTime()); return Set(open.filter { $0.saidAt <= touched.addingTimeInterval(1) }.map(\.id)) }
    /// Tests leave the keyboard with whoever is using this Mac.
    var giveKeyboard: (NSWindow) -> Void = { $0.makeKey() }
    var hasKeyboard: (NSWindow) -> Bool = { $0.isKeyWindow }
    /// Whether somebody is at the Mac. Tests answer for themselves.
    var isHere: () -> Bool = Presence.isHere
    /// Seconds since a key, a button or the pointer was last touched.
    var idleTime: () -> Double = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .mouseMoved) }
    /// How long it takes to notice that somebody is back.
    var patience = Duration.seconds(10)
    private var returnWatch: Task<Void, Never>?
    private var lastTidyDay = ""
    private(set) var backup: Task<Void, Never>?
    /// What macOS said about notifications: nil if the user was never asked.
    private var permission: Bool?
    private var knowsPermission = false
    private var isAsking = false, hasAsked = false
    private var isWatching = false, isLeaving = false
    private(set) var isStopped = false

    struct NewerDatabase: Error {}

    init(home: Home, notifier: any Notifier, secrets: any Secrets, pushover: any PhoneLine, line: (any AssistantLine)? = nil, mail: (any MailLine)? = nil, notion: Notion? = nil, isTest: Bool = false, board: NSPasteboard = NSPasteboard(name: .init("verso-\(UUID())"))) throws {
        let outfitDate = Date.now
        // Warm the small signed catalogue while the database opens. No picture is needed at launch.
        Task.detached(priority: .userInitiated) { _ = CharacterTraits.defaults }
        store = try Store(home: home)
        // Reading an archive is safe. Running reminders, cleanup or sync against it requires a compatible app.
        guard !store.isReadOnly else { throw NewerDatabase() }
        self.notifier = notifier
        self.isTest = isTest
        if isTest { lightUp = {} }
        let smoothing = isTest ? nil : Smoothing()
        launchGuard = LaunchGuard(file: home.root.appending(path: "starts"))
        prefs = Preferences(store: store)
        let pictures = CharacterImports(prefs, in: home.icon)
        // A test must never look into the notes or the mail of whoever runs it.
        engine = WatchEngine(store: store, checker: isTest ? Checker(wispr: home.root.appending(path: "Wispr Flow", directoryHint: .isDirectory), mail: mail ?? NoMail(), notion: notion) : Checker(), secrets: secrets)
        voice = VoiceDesk(store: store, prefs: prefs)
        phone = PhoneDesk(line: pushover, secrets: secrets, saved: store.setting, save: store.set)
        // A test must never ask anybody anything either.
        model = AppModel(store: store, engine: engine, prefs: prefs, voice: voice, ask: AskDesk(store: store, prefs: prefs, line: line ?? (isTest ? DeadLine() : AssistantTools(home: home))), phone: phone, board: board)
        iconWindow = IconWindow(size: prefs.iconSize)
        wardrobe = Wardrobe(self, pictures: pictures, smoothing: smoothing, outfitDate: outfitDate)
        if isTest { model.notebook.origin = { ("Writer", "test.writer") } }
        // What is open on somebody's Mac is no business of a test, and none of it may be ended by one.
        if isTest {
            model.mac.read = { nil }
            model.mac.finish = { _, _, _ in }
            model.mac.findRoom = { nil }
            model.mac.findApps = { [:] }
            model.updates.find = { nil }
        }
        model.updates.tell = { [weak self] in self?.offer($0) }
        model.notebook.present = { [weak self] in
            guard let self else { return false }
            return !screenLocked && !isStopped && isHere()
        }
        if isTest ? ProcessInfo.processInfo.environment["VERSO_CAREFUL"] == "1" : launchGuard.isCrashLooping() {
            model.pins?.sleep()
            model.resumeAfterCrash = .init(title: "Turn them back on", isMain: true) { [weak self] in self?.resumeAfterCrash() }
        }
        if !isTest {
            announceToVoiceOver = SpeechWindow.announce
            playSound = { NSSound(named: $0)?.play() }
            isScreenLocked = Presence.isLocked
            model.calendars.source = SystemCalendars()
            model.daysOff.source = GreytHR()
            GreytHR.forgetOldRules()
            lockScreen.lift = { SkyLight.shared?.lift($0) == true }
        }
    }

    /// The app as installed.
    convenience init(notifier: any Notifier) throws {
        try self.init(home: .standard, notifier: notifier, secrets: KeychainSecrets(home: .standard), pushover: Pushover(), board: .general)
        phone.reachOut { [weak model] in model?.visit($0) }
    }

    // MARK: Starting

    public func start(now: Date = .now) {
        wardrobe.dress(on: now)
        screenLocked = isScreenLocked?() ?? false
        connect()
        if let until = prefs.announcedUntil {
            if prefs.usesBubble { lastLook = min(until, .now) }
            else { missedSince = min(until, .now) }
        } else { prefs.announcedUntil = lastLook }
        applyLook()
        placeIcon()
        wardrobe.loadIcon()
        iconWindow.orderFrontRegardless()
        observePreferences()
        // The first alerts have to know whether macOS shows them. Should it not answer, the watchlist starts all the same.
        Task { await refreshPermission(); startWatching() }
        Task { try? await Task.sleep(for: .seconds(3)); startWatching() }
        restoreNotes()
        // Whatever came due while Verso was not running. Reminders never wait for an answer from macOS.
        if isTest { planReminders() } else { lookAtClock() }
        if !isTest {
            startMotion()
            registerShortcuts()
            observeSystem()
            LoginItem.repair()
            Task { try? await Task.sleep(for: .seconds(60)); launchGuard.isFine() }
        }
        tidyOncePerDay()
        if !isCareful { pickUp() }
        greet()
        notifier.isReady()
        // Not in the first moment, when everything else starts as well.
        if !isTest { Task { try? await Task.sleep(for: .seconds(4)); celebrate() } }
    }

    private func pickUp() {
        if prefs.isOn(.notebook) { model.notebook.start() }
        lookAtMac()
        wardrobe.start()
        Task { await model.findLocalCharacters() }
        Task { await voice.pickUp() }
        model.ask.pickUp()
    }

    /// Nothing looks while Watch or its switch is off, and nothing while nobody could see it.
    private func lookAtMac() {
        model.mac.rest(isSleeping || screenLocked || !outOfSight.isEmpty)
        if prefs.isOn(.watch), prefs.watchesMac, !isCareful, !isStopped { model.mac.start() } else { model.mac.stop() }
    }

    private func resumeAfterCrash() {
        guard let resume = model.resumeAfterCrash, !isStopped else { return }
        model.resumeAfterCrash = nil
        if let note = notes.first(where: { $0.choices.contains(resume) }) { dismiss(note) }
        wardrobe.loadIcon()
        if prefs.isOn(.watch) { model.pins?.wake() }
        startWatching()
        pickUp()
    }

    private func startWatching() {
        guard !isCareful, !isWatching, !isStopped, !isSleeping else { return }
        isWatching = true
        engine.start()
        if prefs.isOn(.calendar) { model.calendars.start() }
    }

    /// Everything typed is saved and a running recording is kept.
    public func stop() {
        // What it has only just found is said after the next start.
        isLeaving = true
        engine.stop()
        model.updates.stop()
        rememberNotes(until: lastLook)
        isStopped = true
        tellLockScreen()
        wardrobe.stopImports()
        lockScreen.hide()
        wardrobe.stopAnimations()
        model.flush()
        model.settleEvents()
        model.saveDrafts()
        model.takeBackCopy()
        prefs.flush()
        if voice.isRecording { voice.stop() }
        model.ask.leave()
        model.calendars.stop()
        model.notebook.stop()
        model.mac.stop()
        model.daysOff.cancel()
        model.pins?.stop()
        phone.stop()
        hotkeys.clear()
        wardrobe.stopLoading()
        motion?.stop()
        closePanel()
        putWindowsAway()
        returnWatch?.cancel()
        vigil?.cancel()
        clearScenery()
        tokens.forEach { $0.0.removeObserver($0.1) }
        launchGuard.isFine()
    }

    private func connect() {
        let icon = iconWindow.icon
        icon.onClick = { [weak self] in self?.resumeIfNeeded(); self?.lockScreen.check(); self?.togglePanel() }
        icon.onDragStart = { [weak self] in
            guard let self else { return }
            resumeIfNeeded()
            lockScreen.check()
            closePanel(); makeWay(briefly: true); putWindowsAway(); clearScenery()
            isCarried = true
            loadCarry()
        }
        icon.onUnderway = { [weak self] _ in self?.showCarry() }
        icon.onMoved = { [weak self] in self?.iconMoved() }
        // He looks where he is going, and into the screen again once he has landed.
        icon.onTravel = { [weak self] in self?.faceIcon() }
        icon.onHover = { [weak self] isHovering in self?.motion?.isHovering = isHovering; self?.prepare(isHovering); if isHovering { self?.resumeIfNeeded(); self?.lockScreen.check(); self?.wakeUp() } }
        icon.onPicture = { [weak self] in self?.wardrobe.useIcon($0) }
        icon.onFolder = { [weak self] in self?.wardrobe.learnMoves(in: $0) }
        icon.onText = { [weak self] text in
            guard let self else { return }
            lastProblem = nil    // A new drop deserves an answer even during a run of failed background saves.
            if model.addIdea(text), prefs.isOn(.ideas) { say(SpeechNote(title: "Saved to Ideas", text: WatchJudge.clip(text, to: 120), lasts: 3, owner: .ideas, sign: Pose.idea.symbol)) }
        }
        icon.makeMenu = { [weak self] in self?.resumeIfNeeded(); self?.lockScreen.check(); return self?.menu() ?? NSMenu() }

        model.ask.answered = { [weak self] in self?.tell($1, in: $0) }
        model.ask.prompts.finished = { [weak self] in self?.tellAboutPrompt(before: $0) }
        model.backups.signInsCame = { [weak self] in self?.tellAboutSignIns($0) }
        model.actions = AppActions(
            // Only automatic retries should be quiet. A second press deserves a fresh answer.
            featureChanged: { [weak self] in self?.featureChanged($0, on: $1) },
            savedWhileOff: { [weak self] in self?.savedWhileOff($0) },
            willAnswer: { [weak self] in self?.lastProblem = nil },
            onActivity: { [weak self] in self?.resumeIfNeeded() },
            quitByHand: { (NSApp.delegate as? VersoApp)?.quitByHand(nil) },
            restart: { (NSApp.delegate as? VersoApp)?.restart() },
            closePanel: { [weak self] in self?.closePanel() },
            // The window stays exactly as it is, whichever tab is open.
            tabChanged: { [weak self] in if self?.panel?.isOpen == true { self?.showNote() } },
            askToNotify: { [weak self] in self?.askToNotify() },
            chooseIcon: { [weak self] in self?.wardrobe.chooseIcon() },
            chooseFolder: { [weak self] in self?.chooseFolder() },
            useIcon: { [weak self] in self?.wardrobe.useIcon($0) },
            learnMoves: icon.onFolder,
            // Quietly while somebody is setting up, where it can be seen anyway.
            happy: { [weak self] in if self?.welcome?.isOpen != true { self?.wardrobe.perform($0, else: .happy) } },
            removeAnimations: { [weak self] in self?.wardrobe.removeAnimations() },
            removeResting: { [weak self] in self?.wardrobe.removeResting($0) },
            renameCharacter: { [weak self] in self?.wardrobe.renameCharacter($0, $1) ?? false },
            usePose: { [weak self] in self?.wardrobe.usePose($0, $1) },
            choosePose: { [weak self] in self?.wardrobe.choosePose($0) },
            // One that would go on for as long as something takes is only shown for a moment.
            tryPose: { [weak self] in self?.wardrobe.preview($0) },
            become: { [weak self] in self?.wardrobe.pick($0) },
            chooseSpider: { [weak self] in self?.wardrobe.chooseSpider() },
            forget: { [weak self] in self?.wardrobe.forget($0) },
            setUp: { [weak self] in self?.setUp() },
            connect: { [weak self] kind in
                switch kind {
                case .gitlab: await self?.connectGitLab()
                case .github: await self?.connectGitHub()
                default: await self?.connectWispr()
                }
            },
            tryFestival: { [weak self] in self?.wardrobe.tryFestival($0) },
            recordShortcut: { [weak self] isRecording in
                guard let self, !isTest else { return }
                if isRecording { hotkeys.clear() } else { registerShortcuts() }
            },
            isAttended: { [phone] in phone.isSomebodyHere },
            reveal: { [weak self] in self?.reveal($0) },
            edit: { [weak self] target, isNew in self?.showCard(target, isNew: isNew) },
            saidElsewhere: { [weak self] text, undo in
                self?.say(SpeechNote(title: text, mood: .good, choices: [.init(title: "Undo", action: undo)], lasts: 8))
            },
            setUpPhone: { [weak self] in
                // Settings may be open at another place.
                self?.closePanel(); self?.releasePanel()
                self?.phone.isLookedFor = true
                self?.showPanel(settings: true)
            }
        )
        voice.onChange = { [weak self] isRecording in
            icon.setListening(isRecording)
            if isRecording { self?.wardrobe.perform([.listening], else: nil) } else if icon.travel == .still { self?.iconWindow.endPerformance() }    // a flight goes on
            self?.updatePill()
            if !isRecording { self?.showNote() }
        }
        iconWindow.onStageChanged = { [weak self] in self?.fitBubble() }
        // An alert in the middle of a recording interrupts the listening only for a moment.
        iconWindow.onPerformed = { [weak self] in
            guard let self else { return }
            if voice.isRecording { wardrobe.perform([.listening], else: nil); return }
            // The paint is up, and he goes on with what he was saying.
            let rest = speakingUntil.timeIntervalSinceNow
            if rest > 0.4, !wardrobe.hasGesture { wardrobe.perform([.speaking], else: nil, for: rest) }
        }
        voice.onInterrupted = { [weak self] in self?.wardrobe.perform([.trouble, .news], else: .alert) }
        voice.onSaved = { [weak self] _ in
            guard let self, prefs.isOn(.ideas) else { return }
            wardrobe.perform([.idea], else: .happy)
            guard panel?.isOpen != true else { return }
            say(SpeechNote(title: "Voice note saved", lasts: 2.5, owner: .ideas, sign: Pose.listening.symbol))
        }
        connectPhone()
        engine.announce = { [weak self] in self?.announce($0) }
        engine.opens = { [weak self] in self?.model.opens($0) }
        engine.resting = { [weak self] in self?.model.rest($0.source) != nil }
        engine.returning = { [weak self] in self?.model.returning($0) == true }
        engine.welcomeBack = { [weak self] alerts, kinds in self?.announce(alerts, returning: kinds) }
        engine.added = { [weak self] in self?.scriptsAdded($0) }
        engine.connect = { [weak self] event in
            guard let self else { return }
            let title = event.title.lowercased()
            if title.hasPrefix("wispr") { await self.connectWispr() }
            else if title.hasPrefix("github") { await self.connectGitHub() }
            else { await self.connectGitLab() }
        }
        store.remindersChanged = { [weak self] in self?.planReminders() }
        model.daysOff.isHere = { [weak self] in guard let self else { return false }; return isHere() && idleTime() < 120 }
        model.daysOff.tell = { [weak self] message in
            guard let self, !isStopped, model.usesWorkHours else { return }
            if panel?.isOpen == true { model.say(message) }
            else { say(SpeechNote(title: "Days off", text: message)) }
        }
        model.calendars.changed = { [weak self] in self?.lookAtClock() }
        model.calendars.lost = { [weak self] in self?.warn(.calendars) }
        notifier.onResponse = { [weak self] in self?.respond(to: $0) }
        hotkeys.onPress = { [weak self] action in
            switch action {
            case .clipboard: self?.toggleClipboard()
            case .capture: self?.toggleCapture()
            case .doing: self?.toggleDoing()
            case .voice: self?.toggleVoice()
            case .panel: self?.togglePanel()
            case .ask: if self?.model.ask.isAvailable == true { self?.toggleCapture(.ask) }
            }
        }
    }

    private func savedWhileOff(_ feature: Feature) {
        guard prefs.offerOnce(feature) else { return }
        offerToTurnOn(feature, title: "Saved. \(feature.title) is turned off, so you won’t see it")
    }

    private func offerToTurnOn(_ feature: Feature, title: String) {
        guard !notes.contains(where: { $0.offersFeature == feature }) else { return }
        let turnOn = SpeechNote.Choice(title: "Turn on", isMain: true) { [weak self] in
            self?.model.setFeature(feature, on: true)
        }
        say(SpeechNote(title: title, choices: [turnOn], offersFeature: feature))
    }

    private func featureChanged(_ feature: Feature, on: Bool) {
        guard !isStopped else { return }
        if on {
            notes.removeAll { $0.offersFeature == feature }
            if feature == .reminders { lastLook = .now; missedSince = nil }
            if !isCareful {
                switch feature {
                case .calendar: if isWatching { model.calendars.start() }
                case .notebook: model.notebook.start()
                case .watch: if !isSleeping { model.pins?.wake() }
                case .ideas: Task { await voice.pickUp() }
                case .ask: model.ask.pickUp()
                default: break
                }
            }
        } else {
            if !model.hasPlans { wrapUpSnooze = nil }
            if feature == .tasks || feature == .reminders || feature == .calendar, let i = notes.firstIndex(where: \.isWrapUp) {
                if model.openToday(at: .now).isEmpty, !asksAnyway { notes.remove(at: i) }
                else if !notes[i].text.isEmpty { notes[i].text = wrapUpText(at: .now) }
            }
            phone.settle { $0.feature == feature }
            notes.removeAll { $0.feature == feature }
            if model.remark?.feature == feature { model.remark = nil }
            if !model.captureKinds.contains(model.captureKind) { closeCapture() }
            if !model.uses(.doing) { closeDoing() }
        }
        if feature == .tasks {
            // Buttons in a waiting meeting bubble were built when the alert came in.
            for i in notes.indices {
                guard notes[i].alerts.count == 1, let alert = store.alerts.first(where: { $0.id == notes[i].alerts.first }),
                      !alert.todos.isEmpty else { continue }
                let old = notes[i]
                var fresh = note(for: alert)
                (fresh.isAside, fresh.isSaid, fresh.wasAnnounced) = (old.isAside, old.isSaid, old.wasAnnounced)
                notes[i] = fresh
            }
        }
        showNote()
        if !isTest { registerShortcuts() }
        planReminders(rebuild: feature == .reminders)
    }

    private func greet() {
        if let resume = model.resumeAfterCrash {
            say(SpeechNote(title: "Starting carefully", text: "After a few crashes I left the watchlist, calendars and custom icon off. Unfinished recordings and questions are waiting too.", mood: .warn, choices: [resume]))
        }
        // After a crash there are other worries. It can wait for the next start.
        guard !prefs.hasMet, !isCareful else { return }
        prefs.hasMet = true
        // Whoever had data to repair has been here before.
        if store.recoveryNote == nil { setUp(isFirst: true) }
    }

    // MARK: Setting up

    /// Asks the few questions of the first start. Every answer counts at once, so it can be left at any point.
    func setUp(isFirst: Bool = false) {
        applyLook()
        var hasSeenAll = false
        let window = welcome ?? FloatingPanel(size: WelcomeView.size), close: @MainActor () -> Void = { [weak self] in
            // Said once. Whoever comes from Settings knows the way there.
            self?.endSetup(isFirst && !hasSeenAll ? SpeechNote(title: "The rest is in Settings", text: "Right-click me to get there, whenever you like.", lasts: 6, sign: "gearshape") : nil)
        }
        window.title = "Set up Verso"
        window.onCancel = close
        window.fill(with: ClickThroughHost(rootView: WelcomeView(model: model, isFirst: isFirst, sawAll: { hasSeenAll = true }, close: close)), corner: 16)
        (welcome, model.remark) = (window, nil)
        // Only now, or whatever is waiting to be said would take the panel's place for a moment.
        model.showsSettings = false
        closePanel()
        showNote()
        // Unless a recording is in its place. Then it follows as soon as that has ended.
        if window.isOpen { giveKeyboard(window); wardrobe.perform([.hello], else: .happy) }
    }

    private func endSetup(_ farewell: SpeechNote?) {
        guard let window = welcome else { return }
        showWelcome(false)
        leavingSetup?.orderOut(nil)
        leavingSetup = window
        resumesTyping = false
        (welcome, model.remark) = (nil, nil)
        model.confirming = nil
        if let farewell { say(farewell) } else { showNote() }
        // It is still on its way back. After that, what it takes up is given back.
        Task { try? await Task.sleep(for: .milliseconds(600)); window.empty(); window.close() }
    }

    /// Whether the place over his head belongs to the setup. The panel has its own, where things are said as always.
    private var isSettingUp: Bool { welcome != nil && panel?.isOpen != true }

    /// Next to him, or put away until the place is free again.
    private func showWelcome(_ isFree: Bool) {
        guard let welcome else { return }
        guard isFree else {
            if welcome.isOpen { welcome.leave(); model.stepBack() }
            return
        }
        model.notesWaiting = open.count
        welcome.appear(at: Placement.speech(size: WelcomeView.size, speaker: iconWindow.anchor, in: visibleArea).box, outOf: iconWindow.figure, accent: model.accent)
        if resumesTyping { giveKeyboard(welcome); resumesTyping = false }
    }

    /// Something else takes the place over his head, or a hand has hold of him. `showNote` brings back what was there.
    private func makeWay(briefly: Bool = false) {
        resumesTyping = briefly && welcome?.isKeyWindow == true
        hideBubble()
        showWelcome(false)
    }

    /// Somebody goes through the setup with the keyboard, and only did something else in between. Without it, their next Return
    /// would end up in another app.
    private var resumesTyping = false

    /// Calls `apply` whenever one of these values changes, for as long as the app runs. Only what `read` looks at counts:
    /// whatever `apply` looks at besides does not wake it up. The observed objects keep both closures, so
    /// they must get their inputs from the controller argument instead of capturing those objects.
    private func observe(_ read: @escaping @MainActor (Controller) -> [AnyHashable], _ apply: @escaping @MainActor (Controller) -> Void) {
        follow(read, Latest(read(self)), apply)
    }

    @MainActor private final class Latest {
        var values: [AnyHashable]
        init(_ values: [AnyHashable]) { self.values = values }
    }

    private func follow(_ read: @escaping @MainActor (Controller) -> [AnyHashable], _ latest: Latest, _ apply: @escaping @MainActor (Controller) -> Void) {
        guard !isStopped else { return }
        let new = withObservationTracking { read(self) } onChange: { [weak self] in
            Task { @MainActor in self?.follow(read, latest, apply) }
        }
        guard new != latest.values else { return }
        latest.values = new
        apply(self)
    }

    func observePreferences() {
        observe({ [$0.prefs.looksInward, $0.prefs.persona.isReversed ?? false] }) { controller in
            guard controller.wardrobe.isShowingSelection else { return }
            controller.faceIcon()
            controller.fitBubble()
        }
        // Something due may have been waiting behind the dialog. The window it belongs to first gets the keyboard back.
        observe({ [$0.model.isChoosing] }) { controller in
            guard !controller.model.isChoosing else { return }
            if let capture = controller.capture, capture.isOpen { controller.giveKeyboard(capture) }
            Task { [weak controller] in try? await Task.sleep(for: .milliseconds(300)); controller?.showNote() }
        }
        observe({ [$0.prefs.iconSize] }) {
            $0.resizeIcon()
            // The next character is on the way already, and looks at the size again on arriving. Starting over with every step
            // of the slider would keep the place empty.
            if !$0.wardrobe.isChangingOver { $0.wardrobe.loadIcon() }
        }
        observe({ [$0.prefs.celebrates, $0.prefs.dressesUp, $0.prefs.skippedDays, $0.prefs.poses] }) { $0.wardrobe.refreshOutfit() }
        observe({ [$0.prefs.poses, $0.prefs.motion] }) { $0.wardrobe.planMoves() }
        observe({ [$0.prefs.iconBackground, $0.prefs.isCartoon] }) { $0.wardrobe.loadIcon() }
        iconWindow.icon.opacity = prefs.iconOpacity
        observe({ [$0.prefs.iconOpacity] }) { controller in
            controller.iconWindow.icon.opacity = controller.prefs.iconOpacity
            controller.lockScreen.refresh(controller.iconWindow)
        }
        observe({ [$0.prefs.staysWhenLocked] }) { if !$0.prefs.staysWhenLocked { $0.lockScreen.hide() } }
        iconWindow.icon.mayHop = allowsMotion
        observe({ [$0.prefs.motion] }) { $0.motionChanged() }
        observe({ controller in
            let prefs = controller.prefs
            return [prefs.theme, prefs.appearance, prefs.accentFromIcon, prefs.opacity, prefs.theme == .character ? controller.model.characterTheme : nil]
        }) { $0.applyLook() }
        observe({ [$0.prefs.usesBubble, $0.prefs.hasSound] }) { $0.planReminders(rebuild: true) }
        observe({ [$0.prefs.wrapsUp] }) { controller in
            if !controller.model.usesWorkHours { controller.model.daysOff.cancel() }
            if !controller.prefs.wrapsUp {
                controller.wrapUpSnooze = nil
                controller.notes.removeAll { $0.isWrapUp }
                controller.showNote()
            }
            controller.planReminders()
        }
        observe({ [$0.prefs.watchesMac, $0.prefs.isOn(.watch)] }) { $0.lookAtMac() }
        observe({ [$0.prefs.wrapUpMinutes, $0.prefs.tellsWhenLocked ? 1 : 0] }) { $0.planReminders() }
        observe({ [$0.prefs.wrapsUpEveryDay] }) { controller in
            if !controller.prefs.wrapsUpEveryDay, controller.model.openToday(at: .now).isEmpty { controller.notes.removeAll { $0.isWrapUp }; controller.showNote() }
        }
        observe({ [$0.prefs.calendarChoices, $0.prefs.dayProfile] }) { $0.lookAtClock(); $0.engine.hoursChanged() }
        observe({ [$0.model.daysOff.busy, $0.model.daysOff.connected] }) { $0.planReminders() }
        observe({ [$0.model.hasTimedWatches] }) { $0.planReminders() }
        observe({ [$0.store.alerts.map(\.id)] }) { if $0.notes.contains(where: $0.isGone) { $0.showNote() } }
        observe({ [$0.model.ask.isAvailable] }) { controller in
            let model = controller.model
            if !model.ask.isAvailable, model.tab == .ask { model.tab = model.tabs.first ?? .ideas }
            if !controller.isTest { controller.registerShortcuts() }
        }
        observe({ [$0.model.notebook.options.enabled, $0.model.notebook.watch.state == .watching, $0.prefs.isOn(.notebook)] }) { controller in
            if !controller.model.notebook.options.enabled || !controller.prefs.isOn(.notebook) { controller.clipboard.close() }
            else if controller.model.notebook.watch.state == .watching { controller.clipboard.prepare() }
            if !controller.isTest { controller.registerShortcuts() }
        }
        observe({ [$0.prefs.shortcuts] }) { if !$0.isTest { $0.registerShortcuts() } }
        observe({ [$0.prefs.poses[Pose.doze.rawValue]] }) { $0.keepVigil() }
        keepVigil()
        observe({ [$0.voice.state] }) { $0.updatePill() }
        observe({ [$0.model.waiting] }) { $0.iconWindow.icon.setBadge($0.model.waiting) }
        iconWindow.icon.setBadge(model.waiting)
        observe({ [$0.model.ask.prompts.isWriting] }) { $0.iconWindow.icon.isMagic = $0.model.ask.prompts.isWriting }
        // The panel shows problems itself.
        observe({ [$0.store.problemVersion] }) { if $0.panel?.isOpen != true { $0.sayProblem() } }
    }

    private var lastProblem: (note: SpeechNote, at: ContinuousClock.Instant)?

    private func sayProblem() {
        guard let problem = store.problem else { return }
        // A check that keeps failing should not speak again on every retry.
        if let lastProblem, lastProblem.note.text == problem, ContinuousClock.now - lastProblem.at < .seconds(30) {
            self.lastProblem?.at = .now
            return
        }
        let note = SpeechNote(title: "That didn’t work", text: problem, mood: .warn, lasts: 8)
        lastProblem = (note, .now)
        say(note)
    }

    var activeShortcuts: [String: Shortcut] {
        prefs.shortcuts.filter { Shortcut.Action(rawValue: $0.key).map(model.shortcutIsActive) == true }
    }

    private func registerShortcuts() {
        guard !isStopped, model.recordingShortcut == nil else { return }
        model.refusedShortcuts = hotkeys.register(activeShortcuts)
    }

    private func startMotion() {
        let policy = MotionPolicy { [weak self] in self?.iconWindow.icon.setMoving($0) }
        policy.motion = prefs.motion
        policy.start(window: iconWindow)
        motion = policy
    }

    func displayOptionsChanged() {
        applyLook()
        wardrobe.planMoves()
        if reducedMotion != Motion.isReduced { motionChanged() }
    }

    var allowsMotion: Bool { MotionPolicy.allowsMotion(prefs.motion) }

    func powerChanged() {
        model.notebook.readPictures()
        wardrobe.planMoves()
        if iconWindow.icon.mayHop != allowsMotion { motionChanged() }
    }

    private func motionChanged() {
        reducedMotion = Motion.isReduced
        motion?.motion = prefs.motion
        lockScreen.motion?.motion = prefs.motion
        iconWindow.icon.mayHop = allowsMotion
        // A new act may already be loading. It checks the current setting before taking the stage.
        speakingUntil = .distantPast
        if !isCarried || prefs.motion == .never { iconWindow.endPerformance() }
        iconWindow.icon.stopReacting()
        clearScenery()
        keepVigil()
        if voice.isRecording {
            iconWindow.icon.setListening(true)
            wardrobe.perform([.listening], else: nil)
        }
    }

    private func releaseIfNeeded() {
        guard isTest || NSEvent.pressedMouseButtons == 0 else { return }
        iconWindow.icon.cancelPress()
        if bubble?.isDragging == true { bubble?.letGoOfIt(); fitBubble() }
    }

    func lockChanged(_ isLocked: Bool) {
        if isLocked { model.flush(); model.saveDrafts(); model.events.revealed = false }
        // The notice can come after the wake that has found out already.
        if isLocked != screenLocked { seenBeforeLock = isLocked ? seenBeforeSleep ?? seen : [] }
        screenLocked = isLocked
        if !isLocked { unlockedAt = .now; outOfSight = [] }
        lookAtMac()
        tellLockScreen()
        // It may have been changed in System Settings since.
        if isLocked, prefs.tellsWhenLocked { Task { await refreshPermission() } }
        if isLocked { clipboard.close(); closeDoing() }
        // The two unlock observers may run in either order.
        if prefs.isOn(.notebook), model.notebook.options.enabled { model.notebook.watch.refresh() }
        releaseIfNeeded()
        // Somebody has unlocked it, even if macOS should still say otherwise for a moment.
        guard isLocked else { lockScreen.unlock(); if isSleeping { resume(asksAboutLock: false) }; return }
        guard prefs.staysWhenLocked, iconWindow.isVisible, !isStopped else { lockScreen.hide(); return }
        lockScreen.show(iconWindow, movement: prefs.motion)
    }

    private func observeSystem() {
        func on(_ center: NotificationCenter, _ names: [Notification.Name], _ action: @escaping @MainActor (Controller) -> Void) {
            for name in names {
                tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { action(self) } } }))
            }
        }
        on(.default, [NSApplication.didChangeScreenParametersNotification]) { controller in
            controller.releaseIfNeeded()
            controller.clearScenery()
            controller.placeIcon()
            controller.closePanel()
            controller.putWindowsAway()
            // It may have been in the air, with these put away until it landed.
            controller.updatePill()
            controller.showNote()
        }
        on(.default, [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange]) { $0.planReminders(rebuild: true); $0.lookAtClock(); $0.engine.hoursChanged(); $0.tidyOncePerDay(); $0.celebrate() }
        // macOS tells everybody when the screen is locked and when it is not any more.
        on(DistributedNotificationCenter.default(), [Notification.Name("com.apple.screenIsLocked")]) { $0.leftAt = .now; $0.model.daysOff.cancel(); $0.phone.look(isGone: true); $0.lockChanged(true) }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.screensDidSleepNotification]) { $0.phone.look(isGone: true); $0.clipboard.close(); $0.sightChanged(NSWorkspace.screensDidSleepNotification, isGone: true) }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.sessionDidResignActiveNotification]) { $0.clipboard.close(); $0.sightChanged(NSWorkspace.sessionDidResignActiveNotification, isGone: true) }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.sessionDidBecomeActiveNotification]) { $0.sightChanged(NSWorkspace.sessionDidResignActiveNotification, isGone: false) }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.screensDidWakeNotification]) { controller in
            controller.sightChanged(NSWorkspace.screensDidSleepNotification, isGone: false)
            controller.checkLock()
            controller.resumeIfNeeded(isUsed: false)
            if let showing = controller.showing { controller.readIfNeeded(showing) }
        }
        on(DistributedNotificationCenter.default(), [Notification.Name("com.apple.screenIsUnlocked")]) { controller in
            controller.lockChanged(false)
            // Once the desktop is there to be seen.
            Task { try? await Task.sleep(for: .seconds(1.5)); controller.celebrate(); controller.welcomeBack(); controller.lookAtClock() }
        }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.willSleepNotification]) { $0.sleep() }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.didWakeNotification]) { $0.wake() }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.didMountNotification]) { if !$0.isCareful { $0.model.backups.look() } }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification]) { $0.displayOptionsChanged() }
        on(.default, [.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification]) { $0.powerChanged() }
        // Moving the Liquid Glass slider in System Settings changes an open window right away.
        glassWatch = UserDefaults.standard.observe(\.NSGlassTintAmount) { [weak self] _, _ in Task { @MainActor in self?.applyLook() } }
        // macOS changing between light and dark, for example at sunset.
        nightWatch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in Task { @MainActor in self?.applyLook() } }
        on(.default, [NSApplication.didBecomeActiveNotification]) { controller in
            Task { await controller.refreshPermission() }
            controller.model.stepBack()
        }
        // Launching can make an app active all by itself.
        model.stepBack()
    }

    private var isSleeping = false
    /// The display is off, or somebody else uses the Mac.
    private var outOfSight: Set<Notification.Name> = []

    func sightChanged(_ name: Notification.Name, isGone: Bool) {
        if isGone { outOfSight.insert(name) } else { outOfSight.remove(name) }
        lookAtMac()
    }

    /// A cancelled sleep has no matching wake notification. One sign of life is enough.
    /// A display that comes on is none for the other notices: it can be somebody else who uses the Mac.
    func resumeIfNeeded(isUsed: Bool = true) {
        if isSleeping { resume() }
        if isUsed, !outOfSight.isEmpty { outOfSight = []; lookAtMac() }
    }

    /// A hover can arrive between the sleep notice and sleep itself. Always check again on a real wake.
    func wake() {
        guard !isStopped else { return }
        releaseIfNeeded()
        resume()
        tidyOncePerDay()
        celebrate()
    }

    /// The notices about the lock can come late, or get lost across sleep.
    private func checkLock() {
        guard let isLocked = isScreenLocked?(), isLocked != screenLocked else { return }
        // Whoever has just unlocked it is right. macOS may still say otherwise for a moment.
        if isLocked, Date.now.timeIntervalSince(unlockedAt) < 5 { return }
        lockChanged(isLocked)
    }

    private func resume(asksAboutLock: Bool = true) {
        guard !isStopped else { return }
        isSleeping = false
        // Before anything is said about the time in between.
        if asksAboutLock { checkLock() }
        seenBeforeSleep = nil
        lookAtMac()
        tellLockScreen()
        if !isCareful, prefs.isOn(.watch) { model.pins?.wake() }
        model.ask.sessions.wake()
        model.updates.wake()
        if !isCareful { model.ask.sessions.lookDaily() }
        phone.wake()    // before anything that came due in the meantime
        lookAtClock()
        if let showing { readIfNeeded(showing) }
        if isWatching { engine.wake() } else { startWatching() }
        if panel?.isOpen == true { startClock() }
        Task { await refreshPermission() }
    }

    /// Nothing runs while the lid is closed, not even in the short moments macOS wakes up by itself. Reminders are
    /// already with macOS, which shows them on waking.
    func sleep() {
        releaseIfNeeded()
        if !screenLocked, !isSleeping { seenBeforeSleep = seen }
        unlockedAt = .distantPast
        isSleeping = true
        model.ask.sessions.sleep()
        model.updates.sleep()
        clipboard.close()
        closeDoing()
        model.flush()
        model.settleEvents()
        model.saveDrafts()
        model.events.revealed = false
        prefs.flush()
        if voice.isRecording { voice.stop() }
        engine.sleep()
        lookAtMac()
        ringTimer?.invalidate(); ringTimer = nil
        clock?.invalidate(); clock = nil
        clearScenery()
        // Whoever closes the lid has left. The question would be stale by the time it opens again, unless it was asked to wait.
        if !asksWhileAway { notes.removeAll { $0.isWrapUp } }
        showNote()
        phone.sleep()
        // Only now, because the iPhone is told what is in them.
        model.calendars.sleep()
        model.daysOff.cancel()
        model.pins?.sleep()
    }

    private func tidyOncePerDay() {
        // Also after a few crashes: the new version may be the cure.
        model.updates.lookDaily()
        // Not once a day: its folder may only be there later.
        if !isCareful { model.backups.look(); model.ask.sessions.lookDaily() }
        let now = Date.now, calendar = store.calendar
        let day = Due(now, hasTime: false, calendar: calendar).text
        guard day != lastTidyDay else { return }
        lastTidyDay = day
        Task { await model.ask.sessions.tidy() }
        prefs.calendarChoices.forgetOldDays(at: now, calendar: calendar)
        store.tidy()
        if prefs.isOn(.watch) { Task { await model.tidyWatchTokens() } }
        let home = store.home
        backup = Task.detached(priority: .background) { [weak self] in
            do { try home.backUp(now: now, calendar: calendar) } catch { await self?.backupFailed(error) }
        }
    }

    private func backupFailed(_ error: any Error) { store.problem = "Today’s backup didn’t work. \(error.plainReason)" + (error.isDamage ? "" : " Verso tries again tomorrow, or when you restart it.") }

    // MARK: The icon

    /// A smaller Mac than the one the test runs on.
    var screenForTests: (frame: CGRect, visible: CGRect)?
    private var screens: [(id: String, frame: CGRect, visible: CGRect)] {
        if let screenForTests { return [("test", screenForTests.frame, screenForTests.visible)] }
        // The main screen first, since that is where the icon goes when its own display is gone.
        let main = NSScreen.screens.first
        return ([main].compactMap { $0 } + NSScreen.screens.filter { $0 != main }).map { (Placement.id(of: $0), $0.frame, $0.visibleFrame) }
    }

    private var onRight: Bool?
    private var iconScreen: (id: String, frame: CGRect, visible: CGRect)? {
        let picture = iconWindow.pictureFrame
        return screens.max(by: { overlap($0.frame, picture) < overlap($1.frame, picture) })
    }

    func faceIcon(animated: Bool = true) {
        // On the lock screen he already stands where he will land.
        defer { if !iconWindow.icon.isHeld { lockScreen.refresh(iconWindow) } }
        if let left = iconWindow.icon.goesLeft {
            iconWindow.face(wardrobe.hasPicture && prefs.persona.turned(goingLeft: left), animated: animated)
            return
        }
        if iconWindow.icon.isHeld { return }
        // Whoever is still leaving goes the way they set out.
        guard let screen = iconScreen, wardrobe.isShowingSelection || !wardrobe.isChangingOver else { return }
        let right = Placement.onRight(iconWindow.pictureFrame, in: screen.frame, was: onRight)
        onRight = right
        iconWindow.face(wardrobe.hasPicture && prefs.persona.turned(onRight: right, inward: prefs.looksInward), animated: animated)
    }

    /// Where the icon belongs. `slides` is for when somebody is watching.
    func placeIcon(slides: Bool = false) {
        defer { iconWindow.icon.placeBadge() }
        let size = CGSize(width: prefs.iconSize, height: prefs.iconSize), origin = Placement.origin(for: prefs.place, size: size, screens: screens)
        if slides {
            iconWindow.icon.fly(to: origin)
            if iconWindow.icon.isHeld, prefs.poses[Pose.held.rawValue] != nil {
                isCarried = true
                loadCarry()
            } else { endCarry() }
            faceIcon()
            // Put away until it lands. If it is there already, they come along at once.
            updatePill()
            showNote()
            return
        }
        iconWindow.icon.halt()
        if !iconWindow.icon.isHeld { endCarry(smoothly: false) }
        iconWindow.setFrameOrigin(CGPoint(x: origin.x - IconWindow.margin, y: origin.y - IconWindow.margin))
        faceIcon()
    }

    /// A display change can interrupt the trip before the usual landing callback.
    private func endCarry(smoothly: Bool = true) {
        // He may have landed only just now.
        if !smoothly, iconWindow.isSettling { iconWindow.endPerformance() }
        guard isCarried else { return }
        isCarried = false
        carry = nil
        guard iconWindow.icon.travel != .still else { return }
        if smoothly { iconWindow.settle() } else { iconWindow.endPerformance() }
    }

    private func loadCarry() {
        carry = nil
        // Whatever he was doing stops when somebody takes hold of him.
        wardrobe.prepareToCarry()
        wardrobe.perform([.held], else: nil)
    }

    /// He only flies while he is on the way. Held still, he stands as usual.
    func showCarry() {
        guard isCarried, let carry else { return }
        if iconWindow.icon.isUnderway, prefs.motion != .never { iconWindow.perform(carry.act, rounds: nil, travel: carry.travel) }
        else if iconWindow.icon.travel != .still { iconWindow.settle() }
    }

    /// The icon has come to rest, after it was dragged, thrown or sent somewhere.
    private func iconMoved() {
        endCarry()
        rememberPlace()
        // Between two displays there can be a corner that belongs to neither.
        if iconWindow.icon.isHeld { return }
        faceIcon()
        updatePill()
        showNote()
        if voice.isRecording, !iconWindow.isPerforming { wardrobe.perform([.listening], else: nil) }
    }

    private func rememberPlace() {
        defer { iconWindow.icon.placeBadge() }
        let picture = iconWindow.pictureFrame
        guard let screen = iconScreen else { return }
        let origin = Placement.clamped(picture.origin, picture.size, screen.frame)
        prefs.place = Placement.place(of: CGRect(origin: origin, size: picture.size), on: (screen.id, screen.frame))
        if hypot(origin.x - picture.minX, origin.y - picture.minY) > 0.5 { iconWindow.icon.fly(to: origin) }
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let common = a.intersection(b); return common.isNull ? 0 : common.width * common.height }

    private func resizeIcon() {
        guard iconWindow.icon.size != prefs.iconSize else { return }
        iconWindow.icon.land()
        // Grows and shrinks around its middle, so the size slider does not make it wander.
        let middle = CGPoint(x: iconWindow.frame.midX, y: iconWindow.frame.midY)
        iconWindow.icon.resize(to: prefs.iconSize)
        let side = prefs.iconSize + 2 * IconWindow.margin
        iconWindow.setFrame(CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side), display: true)
        if prefs.place != nil { rememberPlace(); faceIcon() } else { placeIcon() }
        fitBubble()
        // Its slider is in there, so it stays, and moves up and down with his head.
        if welcome?.isOpen == true { showWelcome(true) }
    }

    /// Theme, light or dark, and accent.
    func applyLook() {
        let wasSolid = Look.shared.isSolid
        let palette = model.palette
        if palette.id == .character, palette != Look.shared.palette, allowsMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.18
            for window in [panel, capture, doing, pill, welcome, bubble] where window?.isOpen == true {
                window?.contentView?.layer?.add(fade, forKey: "colours")
            }
        }
        Look.shared.use(palette, opacity: Glass.opacity(chosen: prefs.opacity))
        let accent = (prefs.theme != .character && prefs.accentFromIcon ? wardrobe.iconAccent?.checked(on: Look.shared.tones) : nil) ?? Look.shared.accent
        if model.accent != accent { model.accent = accent }
        let appearance: NSAppearance? = switch prefs.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
        Look.shared.use(isDark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        for window in [panel, capture, doing, pill, welcome, clipboard.panel, clipboard.notice] {
            window?.surface?.accent = accent
            if wasSolid != Look.shared.isSolid { window?.layGlass() } else { window?.surface?.repaint() }
        }
        if let balloon = bubble?.balloon {
            balloon.accent = accent
            balloon.tint = showing?.tint.map { NSColor($0) }
            balloon.repaint()
        }
        iconWindow.icon.wear(Look.shared.isDark ? accent.dark : accent.light, rim: Theme.hex(Look.shared.side.ground))
    }

    /// A project that T3 Code can be asked about.
    private func chooseFolder() {
        let picker = NSOpenPanel()
        (picker.canChooseFiles, picker.canChooseDirectories) = (false, true)
        picker.message = "Choose the folder of a project that you have in T3 Code."
        if !model.ask.folder.isEmpty { picker.directoryURL = URL(filePath: model.ask.folder).deletingLastPathComponent() }
        model.choose(with: picker, prompt: "Choose") { [weak self] in self?.model.ask.folder = $0.path }
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ shortcut: Shortcut.Action? = nil, _ action: @escaping @MainActor () -> Void) {
            // The key is shown as a reminder only. The shortcut itself is registered with the system.
            let keys = shortcut.flatMap { model.refusedShortcuts.contains($0) ? nil : prefs.shortcuts[$0.rawValue]?.label }
            menu.addItem(MenuAction.item(title, keys: keys, action))
        }
        if let showing, canRead(showing) {
            bubble?.addMessage(to: menu, note: showing, waiting: model.notesWaiting,
                               current: { [weak self] in self?.canRead(showing) == true },
                               close: { [weak self] in self?.dismiss(showing) }, clear: { [weak self] in self?.dismissAll() })
        }
        if prefs.isOn(.watch) { model.pins?.add(to: menu, model: model) }
        if prefs.isOn(.notebook), model.notebook.present(), model.notebook.options.enabled {
            if model.notebook.watch.state == .watching {
                add("Open the clipboard", .clipboard) { [weak self] in self?.toggleClipboard() }
                add("Skip the next copy") { [weak self] in self?.model.notebook.watch.skipNext() }
                add("Pause for an hour") { [weak self] in self?.model.notebook.pause() }
            } else if case .paused = model.notebook.watch.state {
                add("Resume keeping copies") { [weak self] in self?.model.notebook.resume() }
            }
            menu.addItem(.separator())
        }
        if prefs.isOn(.notebook), model.notebook.present(), let pins = try? store.pins(limit: 8, previews: true), !pins.isEmpty {
            for pin in pins {
                let id = pin.id
                add(pin.menuTitle) { [weak self] in
                    guard let self, prefs.isOn(.notebook), model.notebook.present() else { return }
                    if case .page = id { showPanel(.notebook) }
                    model.notebook.run { [weak self] in try await self?.model.notebook.copy(.item(id)) }
                }
            }
            menu.addItem(.separator())
        }
        if model.uses(.capture) { add("Write something down", .capture) { [weak self] in self?.showCapture() } }
        if model.uses(.doing) { add("Add, edit or tick off something", .doing) { [weak self] in self?.showDoing() } }
        if model.uses(.voice) { add(voice.isRecording ? "Stop recording" : "Record a voice note", .voice) { [weak self] in self?.toggleVoice() } }
        if model.ask.isAvailable { add("Ask an assistant", .ask) { [weak self] in self?.showCapture(.ask) } }
        for forge in Forge.allCases {
            if let server = model.pinServer(for: forge) { add(forge.menuTitle + "…") { [weak self] in self?.showPanel(.watch); self?.model.pickPipeline(server) } }
        }
        menu.addItem(.separator())
        for tab in model.tabs { add(tab.title) { [weak self] in self?.showPanel(tab) } }
        menu.addItem(.separator())
        if model.hasPlans { add("Wrap up the day") { [weak self] in self?.closePanel(); self?.wrapUp() } }
        let who = NSMenuItem(title: "Character", action: nil, keyEquivalent: ""), names = NSMenu()
        func list(_ name: String, isHere: Bool = false, _ action: @escaping @MainActor () -> Void) { let item = MenuAction.item(name, keys: nil, action); item.state = isHere ? .on : .off; names.addItem(item) }
        for persona in prefs.personas { list(persona.name, isHere: persona.name == prefs.persona.name) { [weak self] in self?.wardrobe.pick(persona.name) } }
        for guest in model.localGuests { list(guest.name) { [weak self] in self?.wardrobe.pick(guest.name) } }
        // By the time somebody is chosen, it is known whether there are newer pictures.
        if !isCareful { Task { await model.findLocalCharacters() } }
        if prefs.persona(named: Persona.spider) == nil { list(Persona.spider) { [weak self] in self?.wardrobe.chooseSpider() } }
        if prefs.persona(named: Persona.spider)?.file != nil { list(Persona.restoreSpider) { [weak self] in self?.wardrobe.chooseSpider() } }
        who.submenu = names
        menu.addItem(who)
        if let profile = model.calendars.menuItem(cares: model.hasTimedWatches) { menu.addItem(profile) }
        add("Change icon…") { [weak self] in self?.wardrobe.chooseIcon() }
        add("Back to the corner") { [weak self] in self?.prefs.place = nil; self?.closePanel(); self?.placeIcon(slides: true) }
        add("Hide for an hour") { [weak self] in self?.hide(for: .seconds(3600)) }
        add("Settings…") { [weak self] in self?.showPanel(settings: true) }
        menu.addItem(.separator())
        add("Quit Verso", nil, model.actions.quitByHand)
        return menu
    }

    private func putWindowsAway() {
        clipboard.close()
        if !isStopped, capture?.isOpen == true { model.saveDrafts(); model.endCard() }
        for window in [panel, capture, doing, pill, welcome, leavingSetup] { window?.orderOut(nil) }
    }

    private func hide(for time: Duration) {
        resumesTyping = false
        closePanel()
        closeCapture()
        clearScenery()
        lockScreen.hide()
        iconWindow.orderOut(nil)
        // Nothing lands that is out of sight.
        endCarry()
        putWindowsAway()
        updatePill()
        showNote()
        hiding?.cancel()
        hiding = Task { [weak self] in try? await Task.sleep(for: time); if !Task.isCancelled { self?.unhide() } }
    }

    /// Opening the app again also brings the icon back.
    public func unhide() {
        hiding?.cancel()
        iconWindow.orderFrontRegardless()
        updatePill()
        showNote()
    }

    // MARK: The panel

    private var visibleArea: CGRect { screenForTests?.visible ?? (iconWindow.screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900) }

    func togglePanel() { panel?.isOpen == true ? closePanel() : showPanel() }

    func showPanel(_ tab: AppModel.Tab? = nil, settings: Bool = false, alerts: Bool = false) {
        resumeIfNeeded()
        model.now = .now
        if settings { model.isSearching = false; model.showsSettings = true; model.settingsText = "" }
        else if prefs.isOn(.watch), alerts || ((tab == nil || tab == .watch) && model.alerts.contains(where: { !$0.seen })) { model.showAlerts() }
        else if let tab { model.show(tab) }
        resumesTyping = false
        model.isOpen = true
        applyLook()
        // What has been added is said in the window that opens now, so before the bubble's own notices are cleared.
        model.endCard()
        // Not repeated after the panel closes, when it would be old news. The rest waits until then.
        notes.removeAll { $0.lasts != nil && ($0.alerts.isEmpty || $0.isSaid) && !isHeldBack($0) }
        for i in notes.indices { notes[i].isAside = true }
        if let capture, capture.isOpen { model.saveDrafts(); capture.leave() }
        doing?.leave()
        clipboard.close()
        panelRelease?.cancel()
        let window = panel ?? makePanel()
        panel = window
        model.focusRequest += 1
        window.appear(at: panelFrame(), outOf: iconWindow.figure, accent: model.accent)
        giveKeyboard(window)
        showNote()
        updatePill()
        Task { await refreshPermission() }
        startClock()
        if outsideClicks == nil, !isTest {
            var click = OutsideClick()
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, !self.model.isPinned, !self.model.isChoosing else { click = OutsideClick(); return }
                    if click.closesPanel(event.type) { self.closePanel() }
                }
            }
        }
    }

    /// "5 minutes ago" only has to be right while somebody can read it.
    private func startClock() {
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.now = .now } }
        clock?.tolerance = 5
    }

    private func panelFrame() -> CGRect {
        Placement.frame(size: prefs.panelSize ?? Preferences.usualPanel, beside: iconWindow.anchor, in: visibleArea)
    }

    /// Somebody who points at the icon is probably about to click it. Building the panel takes longer than one frame, so it is
    /// done now, and the click only has to show it.
    private func prepare(_ isHovering: Bool) {
        preparation?.cancel()
        guard isHovering, panel == nil, !isTest else { return }
        preparation = Task { [weak self] in
            // Not for a pointer that is just passing by.
            try? await Task.sleep(for: .milliseconds(70))
            if !Task.isCancelled { self?.preparePanel() }
        }
    }

    func preparePanel() {
        guard panel == nil, !isStopped, !iconWindow.icon.isHeld else { return }
        model.now = .now
        let window = makePanel()
        panel = window
        window.put(at: panelFrame())
        window.contentView?.layoutSubtreeIfNeeded()
        releasePanelLater()
    }

    private func makePanel() -> FloatingPanel {
        let window = FloatingPanel(size: Preferences.usualPanel, resizable: true)
        window.title = "Verso"
        window.minSize = Preferences.smallestPanel
        let page = ClickThroughHost(rootView: PanelRoot(model: model, window: window)), header = ClickThroughHost(rootView: PanelHeader(model: model))
        (page.sizingOptions, header.sizingOptions) = ([], [])
        window.fill(with: page, corner: 16, header: header, top: PanelHeader.height)
        window.onCancel = { [weak self] in self?.escape() }
        window.onCommand = { [weak model] in model?.holdsCommand($0) }
        window.onArrow = { [weak model] step in
            guard let model, model.tab == .notebook, !model.showsSettings, !model.isSearching else { return false }
            let desk = model.notebook
            guard desk.destination == nil, desk.preview == nil, let request = desk.request(desk.query),
                  desk.search.shows(request), !desk.search.hits.isEmpty else { return false }
            desk.search.step(step)
            return true
        }
        resizeWatch = NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated { if let self, let window { self.prefs.panelSize = window.frame.size } }
        }
        return window
    }

    /// Escape steps back one level at a time, and only through what is on screen.
    private func escape() {
        if model.confirming != nil { model.confirming = nil }
        else if model.showsSettings, model.notebook.clearing { model.notebook.clearing = false }
        else if model.showsSettings, !model.settingsText.isEmpty { model.settingsText = "" }
        else if model.showsSettings { model.showsSettings = false }
        else if model.isSearching { model.isSearching = false }
        else if model.tab == .notebook, model.notebook.preview != nil { model.notebook.preview = nil }
        else if model.tab == .notebook, model.notebook.destination != nil { model.notebook.destination = nil }
        else if model.tab == .notebook, model.notebook.clearing { model.notebook.clearing = false }
        else if model.tab == .tasks, model.openIssue != nil { model.flush(); model.openIssue = nil }
        else if model.tab == .reminders, model.openReminder != nil { model.flush(); model.openReminder = nil }
        else if model.tab == .calendar, let edit = model.events.edit { model.flush(); if !edit.dirty && !edit.saving { model.events.edit = nil } }
        else if model.tab == .watch, model.notionList != nil { model.notionList = nil }
        else if model.tab == .watch, model.pins?.picking != nil { model.pins?.picking = nil }
        else if model.tab == .watch, model.editingWatch != nil { model.cancelWatch() }
        else if model.tab == .ask, model.ask.open != nil { model.ask.show(nil) }
        else if model.tab == .ask, model.ask.sessions.isShown, !model.ask.sessions.text.isEmpty { model.ask.sessions.text = "" }
        else { closePanel() }
    }

    func closePanel() {
        guard let panel, panel.isOpen else { return }
        model.flush()
        if !isStopped { model.saveDrafts() }
        model.confirming = nil
        prefs.flush()
        model.isOpen = false
        model.holdsCommand(false)
        panel.leave()
        clock?.invalidate(); clock = nil
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        if NSApp.isActive { NSApp.deactivate() }
        guard !isStopped else { return }
        updatePill()
        showNote()
        releasePanelLater()
    }

    /// Kept briefly in case it is opened again, then let go, which gives back most of the memory the interface uses.
    private func releasePanelLater() {
        panelRelease?.cancel()
        panelRelease = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, let self, self.panel?.isOpen != true else { return }
            releasePanel()
        }
    }

    func releasePanel() {
        if let resizeWatch { NotificationCenter.default.removeObserver(resizeWatch) }
        resizeWatch = nil
        panel?.empty()
        panel?.close()
        panel = nil
        malloc_zone_pressure_relief(nil, 0)
    }

    // MARK: Capture and voice

    func toggleCapture(_ kind: AppModel.CaptureKind = .idea) { capture?.isOpen == true ? closeCard() : showCapture(kind) }

    private func closeCapture() {
        guard let capture, capture.isOpen else { return }
        // Not when they have gone on somewhere else and left it open.
        resumesTyping = resumesTyping && capture.isKeyWindow
        model.saveDrafts()
        capture.leave()
        model.endCard()
        updatePill()
        // Something may have been waiting for its place.
        showNote()
    }

    func showCapture(_ kind: AppModel.CaptureKind = .idea) {
        model.lookAround()
        guard !model.captureKinds.isEmpty else { return }
        model.endCard()
        resumeIfNeeded()
        closePanel()
        closeDoing()
        clipboard.close()
        makeWay(briefly: true)
        model.now = .now
        applyLook()
        // Starts as an idea, unless something half-written is waiting to be finished.
        model.prepareCapture(kind)
        guard model.captureKinds.contains(model.captureKind) else { showPanel(settings: true); return }
        let window = smallWindow()
        window.onTab = { [weak self] step in
            guard let self else { return }
            let all = model.captureKinds, index = all.firstIndex(of: model.captureKind) ?? 0
            guard !all.isEmpty else { return }
            model.captureKind = all[(index + step + all.count) % all.count]
        }
        fill(window, with: CaptureView(model: model, close: { [weak self] in self?.closeCapture() }, resized: { [weak self] in self?.fitCapture() }))
    }

    /// Everything about one item, where quick capture is otherwise. It is saved while somebody types, so it can stay open for as long
    /// as they look something up in another app, and can go at any time.
    func showCard(_ target: Doing.Target, isNew: Bool) {
        model.endCard()
        guard model.openCard(target, isNew: isNew), let card = model.card else { return }
        resumeIfNeeded()
        closePanel()
        closeDoing(isOver: true)
        clipboard.close()
        makeWay(briefly: true)
        model.now = .now
        applyLook()
        let window = smallWindow()
        // From field to field, as in any form.
        window.onTab = nil
        fill(window, with: CardView(model: model, card: card, close: { [weak self] in self?.closeCard() }, resized: { [weak self] in self?.fitCapture() }))
    }

    private func closeCard() { if model.card == nil || model.canCloseCard() { closeCapture() } }

    private func fitCapture() { if let capture, capture.isOpen { fit(capture) } }

    private func fill(_ window: FloatingPanel, with view: some View) {
        capture = window
        window.fill(with: ClickThroughHost(rootView: view), corner: 16)
        // Grows upwards as lines and the preview are added, so it never slides over the icon.
        fit(window)
        giveKeyboard(window)
        updatePill()
    }

    private func smallWindow() -> FloatingPanel {
        capture ?? {
            let window = FloatingPanel(size: CGSize(width: 440, height: 130))
            window.onCancel = { [weak self] in self?.closeCard() }
            window.isKept = false
            // Something due may have been waiting for whoever was typing here.
            window.onResignKey = { [weak self, weak window] in
                Task {
                    try? await Task.sleep(for: .milliseconds(50))
                    if let self, let window, window.isOpen, !self.hasKeyboard(window), !self.clipboard.open { self.showNote() }
                }
            }
            return window
        }()
    }

    // MARK: Doing something

    func toggleDoing() { doing?.isOpen == true ? closeDoing() : showDoing() }

    /// `isOver` once it is done, or somebody has given it up.
    private func closeDoing(isOver: Bool = false) {
        guard let doing, doing.isOpen else { return }
        doingIsOver = isOver
        resumesTyping = resumesTyping && doing.isKeyWindow
        doing.leave()
        updatePill()
        showNote()
    }

    func showDoing() {
        guard model.uses(.doing) else { return }
        resumeIfNeeded()
        closePanel()
        closeCapture()
        clipboard.close()
        makeWay(briefly: true)
        applyLook()
        model.startDoing(afresh: doingIsOver)
        // A window can also go without being asked, for the main one or while he is dragged.
        doingIsOver = false
        doingSince = .now
        let window = doing ?? {
            let window = FloatingPanel(size: CGSize(width: 440, height: 130))
            window.onCancel = { [weak self] in self?.closeDoing(isOver: true) }
            window.onArrow = { [weak self] step in self?.model.moveChoice(by: step); return true }
            window.onTab = { [weak self] step in self?.model.moveChoice(by: step) }
            window.onBack = { [weak self] in self?.model.emptyBlank() == true }
            window.takesHeldReturn = false
            window.isKept = false
            // What needs saying would wait behind it. Words for something new are there again the next time.
            window.onResignKey = { [weak self, weak window] in
                // The keyboard can go for a moment while the window before this one is still leaving.
                Task {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, let window, window.isOpen, !self.hasKeyboard(window), !self.clipboard.open else { return }
                    if Date.now.timeIntervalSince(self.doingSince) < self.doingSettles { self.giveKeyboard(window) } else { self.closeDoing() }
                }
            }
            return window
        }()
        doing = window
        window.fill(with: ClickThroughHost(rootView: DoingView(model: model, isOpen: { [weak window] in window?.isOpen == true }, close: { [weak self] in self?.closeDoing(isOver: true) }, resized: { [weak self] in
            if let self, let doing, doing.isOpen { fit(doing) }
        })), corner: 16)
        fit(window)
        updatePill()
        giveKeyboard(window)
        // On a busy Mac SwiftUI can give up on its field while the window before this one is still leaving. Without the cursor in it
        // the window would be good for nothing.
        Task { [weak self, weak window] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, let window, window.isOpen, self.doing === window else { return }
                if !(window.firstResponder is NSTextView), let field = window.contentView.flatMap(Self.field) {
                    window.makeFirstResponder(field)
                    // AppKit selects all of it, and the next letter would take its place.
                    _ = Keyboard.unselect(self.model.doing.text)
                }
            }
        }
    }

    private static func field(in view: NSView) -> NSTextField? {
        (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first
    }

    func toggleVoice() {
        guard prefs.isOn(.ideas) else { return }
        resumeIfNeeded()
        voice.toggle()
        updatePill()
    }

    /// Shows the recorder next to the icon while the panel is closed.
    private func updatePill() {
        guard prefs.isOn(.ideas), !isStopped, voice.state != .idle, panel?.isOpen != true, capture?.isOpen != true, doing?.isOpen != true, !iconWindow.icon.isHeld else {
            guard let pill, pill.isOpen else { return }
            pill.leave()
            showNote()
            return
        }
        if pill == nil {
            let window = FloatingPanel(size: CGSize(width: 340, height: 48))
            window.takesKeys = false
            window.fill(with: ClickThroughHost(rootView: RecorderPill(model: model)), corner: 12)
            pill = window
        }
        makeWay()
        if let pill { fit(pill) }
    }

    /// Shows a window next to the icon, as large as what is in it.
    private func fit(_ window: FloatingPanel) {
        guard let content = window.surface?.content else { return }
        content.layoutSubtreeIfNeeded()
        // AppKit rounds the window to whole points. Lay out for that same size.
        let size = CGRect(origin: .zero, size: content.fittingSize).integral.size
        window.appear(at: Placement.frame(size: size, beside: iconWindow.anchor, in: visibleArea), outOf: iconWindow.figure, accent: model.accent)
    }

    // MARK: Speaking

    func say(_ note: SpeechNote) {
        if let feature = note.feature, !prefs.isOn(feature) { return }
        // The setup has a line of its own for what needs no answer. What went well can be seen in it.
        if isSettingUp, note.warning == nil, note.alerts.isEmpty, note.choices.isEmpty, !note.isUrgent { model.remark = note.mood == .good ? nil : note; return }
        if note.lasts != nil, note.alerts.isEmpty {
            // A passing remark is about this moment. It goes first, briefly, and what needs an answer returns after it.
            // An assistant’s answer waits for whoever comes back to a locked Mac, and doesn’t go with the first hello.
            let keepsAnswers = screenLocked || Date.now.timeIntervalSince(unlockedAt) < 30
            notes.removeAll { $0.lasts != nil && $0.alerts.isEmpty && !(keepsAnswers && $0.answer != nil) }
            notes.insert(note, at: 0)
        } else if !note.reminders.isEmpty {
            // It is about right now. An old notice nobody has answered must not stand in front of it, nor the question of the evening,
            // which can be there for hours. A passing remark still goes first.
            notes.insert(note, at: notes.firstIndex { ($0.isWrapUp || !$0.isUrgent) && ($0.lasts == nil || !$0.alerts.isEmpty) } ?? notes.endIndex)
        } else { notes.append(note) }
        showNote()
    }

    private func canRead(_ note: SpeechNote) -> Bool {
        guard !isStopped, !isSleeping, !screenLocked, isHere(), bubble?.isVisible == true, showing == note, !isGone(note), !isHeldBack(note) else { return false }
        guard !note.mentions.isEmpty else { return true }
        let due = model.calendars.due()
        return note.mentions.allSatisfy(due.contains)
    }

    private func readIfNeeded(_ note: SpeechNote) {
        guard let i = notes.firstIndex(of: note), !notes[i].wasAnnounced, canRead(note) else { return }
        notes[i].wasAnnounced = true
        announceToVoiceOver(note.announcement)
    }

    private func showNote() {
        if notes.contains(where: isGone) { notes.removeAll(where: isGone) }
        // Left open for something else. What was written is kept, and what is due must not wait behind it. This comes back here.
        if let capture, capture.isOpen, !hasKeyboard(capture), capture.childWindows?.isEmpty != false, !model.isChoosing, !voice.isRecording, voice.state != .starting, open.contains(where: \.isUrgent) { closeCapture(); return }
        let held = Set(notes.filter(isHeldBack).map(\.id))
        for i in notes.indices where heldBack.contains(notes[i].id) && !held.contains(notes[i].id) { notes[i].saidAt = .now }
        heldBack = held
        let isCovered = panel?.isOpen == true, isFree = capture?.isOpen != true && doing?.isOpen != true && pill?.isOpen != true && iconWindow.isVisible && !iconWindow.icon.isHeld
        // While somebody is setting up, only what is about right now goes first. The rest is said afterwards.
        let open = open, next = open.first { isSettingUp ? $0.isUrgent : !isCovered || !$0.isAside }
        tellLockScreen()
        // A reminder interrupts the questions even when somebody is typing through them.
        if isSettingUp, isFree, next != nil, welcome?.isOpen == true { resumesTyping = welcome?.isKeyWindow == true }
        showWelcome(isSettingUp && isFree && next == nil)
        guard let note = next, isFree else { hideBubble(); return }
        model.notesWaiting = open.count - 1
        let window = bubble ?? SpeechWindow(), isAnother = showing != note
        bubble = window
        if window.isVisible, let showing, showing == note, showing.title == note.title, showing.text == note.text, showing.details == note.details { fitBubble(); readIfNeeded(note); return }
        noteTimer?.cancel()
        returnWatch?.cancel()
        showing = note
        let isSpoken = !note.isSaid && allowsMotion
        if let i = notes.firstIndex(of: note) { notes[i].isSaid = true }
        let host = ClickThroughHost(rootView: SpeechBubble(note: note, model: model, isSpoken: isSpoken, close: { [weak self] in self?.dismiss(note) }, clearAll: { [weak self] in self?.dismissAll() },
                                                           dragged: { [weak self] in self?.bubbleDragged(note, isOver: $0) },
                                                           resetPosition: { [weak self] in self?.resetBubblePosition() },
                                                           showAll: { [weak self] in self?.dismiss(note); self?.showPanel(self?.prefs.isOn(.tasks) == true ? .tasks : .reminders) },
                                                           resized: { [weak self] in self?.fitBubble() }))
        // The next one pops up while the last one is still on its way out.
        window.configure(prefs, note: note.id, icon: iconWindow)
        if isAnother, allowsMotion { window.part(thrown: push) }
        push = nil
        window.say(host, accent: model.accent, tint: note.tint.map { NSColor($0) }, symbol: note.symbol, isNew: isSpoken, speaker: iconWindow.figure, in: visibleArea, avoiding: isCovered ? panel?.home : nil)
        readIfNeeded(note)
        if isSpoken { speak(for: note.speakingTime) }
        // Somebody who dresses up for the day needs no scenery.
        if let festival = note.festival, prefs.poses[festival.pose.rawValue] == nil { decorate(festival) }
        timeNote(note, after: isSpoken ? note.speakingTime : 0)
    }

    /// Nobody sees a speech bubble behind the lock screen, so macOS shows a copy there, for those who want that. It always shows
    /// just what is waiting right now: what has been dealt with, and what is private once work begins, goes from there as well.
    private func tellLockScreen() {
        guard screenLocked, prefs.usesBubble, prefs.tellsWhenLocked, permission == true, !isStopped else { notifier.showWhileLocked([]); return }
        // Nobody is awake to take away what has its hours, so it comes back on waking, if it still may.
        func hasHours(_ note: SpeechNote) -> Bool { !note.mentions.isEmpty || store.alerts.contains { note.alerts.contains($0.id) && model.isTimed($0) } }
        // A passing remark is about a moment nobody was there for.
        let waiting = open.filter { ($0.isWrapUp || !seenBeforeLock.contains($0.id)) && ($0.lasts == nil || !$0.alerts.isEmpty || $0.answer != nil) && !isGone($0) && !(isSleeping && hasHours($0)) && !($0.isWrapUp && !asksAnyway && model.openToday(at: .now).isEmpty) }
        notifier.showWhileLocked(waiting.map { note in
            let details = note.details.filter { !note.text.contains($0.value) }.prefix(3).map { "\($0.label): \($0.value)" }
            // Something may have been ticked off since it was asked.
            let text = note.isWrapUp ? wrapUpText(at: .now) : note.text
            return LockedCopy(id: note.id, title: note.title, body: ([text] + details).filter { !$0.isEmpty }.joined(separator: "\n"))
        })
    }

    private func timeNote(_ note: SpeechNote, after delay: Double = 0) {
        guard let lasts = note.lasts else { return }
        noteTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(lasts + delay))
            if !Task.isCancelled { self?.pass(note) }
        }
    }

    private static let awayAfter = 45.0
    private static let goodNewsLasts = 8.0, mailLasts = 20.0
    /// Good news is glad to be heard, and mail waits in the inbox anyway. Neither needs an answer. Anything else does.
    private func lasts(_ alert: Alert) -> Double? { alert.level == .good ? Self.goodNewsLasts : alert.level == .info && model.isMail(alert) ? Self.mailLasts : nil }

    /// It belongs to the other part of the day, so it stays in the list until that has come.
    private func isHeldBack(_ note: SpeechNote) -> Bool { !note.alerts.isEmpty && store.alerts.contains { note.alerts.contains($0.id) && model.isHeldBack($0) } }
    /// What it was about has been cleared away, or went with its watch.
    private func isGone(_ note: SpeechNote) -> Bool { !note.alerts.isEmpty && !store.alerts.contains { note.alerts.contains($0.id) } }
    /// Everything that may be said now.
    private var open: [SpeechNote] { notes.filter { !isHeldBack($0) } }

    /// A remark that needs no answer has been up for long enough. Unless nobody was there to read it: then it stays until
    /// somebody is back, and leaves after the usual time.
    private func pass(_ note: SpeechNote) {
        if bubble?.isDragging == true {
            noteTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { self?.pass(note) }
            }
            return
        }
        guard isHere(), idleTime() < Self.awayAfter else { waitForSomebody(); return }
        store.markAlertsSeen(on: Set(note.alerts))
        removeNote(note)
    }

    /// Looks now and then whether the Mac is in use again, however that happens. Much more rarely while it is locked.
    private func waitForSomebody() {
        returnWatch?.cancel()
        returnWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let isLocked = !isHere()
                if !isLocked, idleTime() < Self.awayAfter { somebodyIsBack(); return }
                try? await Task.sleep(for: patience * (isLocked ? 6 : 1), tolerance: patience / 2)
            }
        }
    }

    private func somebodyIsBack() {
        returnWatch = nil
        if let showing { timeNote(showing) }
    }

    func fitBubble() {
        guard let bubble, bubble.isVisible else { return }
        bubble.configure(prefs, note: showing?.id, icon: iconWindow)
        bubble.fit(speaker: iconWindow.figure, in: visibleArea, avoiding: panel?.isOpen == true ? panel?.home : nil)
    }

    func resetBubblePosition() {
        prefs.bubbleOffset = nil
        fitBubble()
    }

    private func hideBubble() {
        noteTimer?.cancel()
        returnWatch?.cancel()
        // One that only makes way for something else comes back as it is.
        let isOver = !notes.contains { $0.id == showing?.id }, push = push
        (showing, self.push) = (nil, nil)
        guard let bubble, bubble.isVisible else { return }
        if isOver, allowsMotion { bubble.part(thrown: push) } else { bubble.leave() }
        // Its picture is still fading away. After that, what it takes up is given back.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if let bubble = self?.bubble, !bubble.isVisible { bubble.balloon.fill(with: nil) }
        }
    }

    /// How fast the dialog on screen is being thrown away, and where to.
    private var push: CGVector?
    private var speakingUntil = Date.distantPast
    private(set) var isCarried = false
    /// How he looks on the way, ready for whenever he sets out.
    var carry: (act: Act, travel: CarryStyle)?

    func bubbleDragged(_ note: SpeechNote, isOver: Bool, hand: CGPoint = NSEvent.mouseLocation, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard showing == note, let bubble, bubble.isVisible else { return }
        guard isOver else { bubble.drag(to: hand, at: now); return }
        guard bubble.isDragging else { return }
        if let push = bubble.letGo(at: now) {
            self.push = push
            dismiss(note)
        } else {
            let speaker = iconWindow.figure
            prefs.bubbleOffset = CGSize(width: bubble.frame.midX - speaker.midX, height: bubble.frame.midY - speaker.midY)
            fitBubble()
        }
    }

    /// Moves the icon as if it were saying this. An animation made for the occasion goes first and does its own thing.
    private func speak(for seconds: Double) {
        let isBusy = wardrobe.isBusy
        speakingUntil = .now.addingTimeInterval(seconds)
        if !isBusy, prefs.poses[Pose.paint.rawValue] != nil { wardrobe.perform([.paint], else: nil); return }
        if !isBusy, prefs.poses[Pose.speaking.rawValue] != nil { wardrobe.perform([.speaking], else: nil, for: seconds) } else { iconWindow.speak(for: seconds) }
    }

    func dismiss(_ note: SpeechNote) {
        if lastProblem?.note == note { lastProblem = nil }
        closedAnswers([note])
        removeNote(note)
    }

    private func removeNote(_ note: SpeechNote) {
        model.calendars.settle(notes.first { $0.id == note.id }?.mentions ?? [])
        if let number = note.release { model.updates.putOff(number) }
        notes.removeAll { $0.id == note.id }
        showNote()
    }

    /// Everything that is waiting to be said goes at once. It all stays in its list: a reminder isn't ticked off by this, and what an
    /// assistant has answered still counts as new. What belongs to the other part of the day isn't mentioned, and comes when it is time.
    func dismissAll() {
        let all = open, gone = Set(all.map(\.id))
        if let lastProblem, gone.contains(lastProblem.note.id) { self.lastProblem = nil }
        closedAnswers(all)
        model.calendars.settle(all.flatMap(\.mentions))
        all.compactMap(\.release).forEach { model.updates.putOff($0) }
        store.markAlertsSeen(on: Set(all.flatMap(\.alerts)))
        notes.removeAll { gone.contains($0.id) }
        showNote()
    }

    /// True when alerts have to come from the icon itself: because that was chosen, or because macOS doesn't show them.
    private var speaksUp: Bool { prefs.usesBubble || permission != true }

    func note(for alert: Alert) -> SpeechNote {
        var choices: [SpeechNote.Choice] = []
        let id = UUID(), mine = prefs.isOn(.tasks) ? alert.waiting(.mine) : [], others = prefs.isOn(.tasks) ? alert.waiting(.unclear) : []
        if !mine.isEmpty { choices.append(.init(title: mine.count == 1 ? "Add my to-do" : "Add my \(mine.count) to-dos", isMain: true, closes: false) { [weak self] in self?.takeOn(mine, from: alert, id) }) }
        else if !others.isEmpty { choices.append(.init(title: "Pick to-dos", isMain: true) { [weak self] in self?.showPanel(alerts: true) }) }
        if let place = model.destination(for: alert) { choices.append(.init(title: place.isFileURL ? "Show in Finder" : "Open", isMain: choices.isEmpty) { [weak self] in self?.lastProblem = nil; self?.model.open(alert); self?.store.markAlertSeen(alert.id) }) }
        if choices.count < 2 || !mine.isEmpty { choices.append(.init(title: "Details", isMain: choices.isEmpty) { [weak self] in self?.showPanel(alerts: true) }) }
        let steps = mine.map { Detail("You", alert.todos[$0].text) } + (mine.isEmpty && !others.isEmpty ? [Detail("To-dos", "\(others.count), but it isn’t clear for whom")] : [])
        return SpeechNote(id: id, title: alert.title, text: alert.body, details: steps + alert.details.filter { !alert.body.contains($0.value) },
                          mood: WatchJudge.isOnlyUnchecked(alert) ? .warn : alert.level == .warning ? .late : alert.level == .good ? .good : nil, choices: choices,
                          lasts: lasts(alert), alerts: [alert.id], sign: alert.level == .info ? Pose.candidates(for: alert, source: store.watches.first { $0.id == alert.watchID }?.source).first?.symbol : nil)
    }

    /// Nothing is loaded or replaced without somebody: the page says how.
    private func offer(_ release: Release) {
        // It is waiting for an answer already. A new note would be said, and shown on the lock screen, all over again.
        if notes.contains(where: { $0.release == release.number }) { return }
        notes.removeAll { $0.release != nil }
        say(SpeechNote(title: "Verso \(release.number) is here", text: "A new stable version. What you wrote down stays as it is.", mood: .good, choices: [
            .init(title: "Download", isMain: true) { [weak self] in self?.model.visit(release.page) },
            .init(title: "Later") {},
        ], sign: "arrow.down", release: release.number))
    }

    /// The user's to-dos from a meeting go on the board. The bubble only goes once they are there.
    private func takeOn(_ picks: [Int], from alert: Alert, _ note: UUID) {
        guard let tasks = model.addTasks(from: alert, picks) else { return }    // what went wrong has been said
        store.markAlertSeen(alert.id)
        notes.removeAll { $0.id == note }
        guard prefs.isOn(.tasks), !tasks.isEmpty else { return showNote() }    // they are there already
        say(SpeechNote(title: tasks.count == 1 ? "It’s on your board" : "They’re on your board", text: model.project?.name ?? "", mood: .good,
                       choices: [.init(title: "Undo") { [weak self] in self?.lastProblem = nil; self?.store.takeBack(tasks, from: alert.id) }], lasts: 6, owner: .tasks))
    }

    // MARK: What is still to be said

    private func warn(_ warning: SpeechNote.Warning) {
        guard !notes.contains(where: { $0.warning == warning }) else { return }
        switch warning {
        case .repaired(let text):
            say(SpeechNote(title: "Your data was repaired", text: text, mood: .warn, warning: warning))
        case .calendars:
            say(SpeechNote(title: "I can’t see your calendars any more", text: "So I can’t tell you about birthdays. The settings say what to do, under Calendars.", mood: .warn,
                           choices: [.init(title: "Settings", isMain: true) { [weak self] in self?.showPanel(settings: true) }], warning: warning))
        }
    }

    func tellAboutConverting(_ problem: any Error) {
        let words = Unlocking.words(converting: problem)
        say(SpeechNote(title: words.title, text: words.text, mood: .warn))
    }

    func tellAboutRestore(_ signIns: Restore.Outcome) {
        guard signIns != .lost else { tellAboutSignIns(.lost); return }
        say(SpeechNote(title: "Your backup is back", text: "What was here before is in Verso’s folder, under “Before restore”." + (signIns == .later(hasSignIns: true) ? " Your passwords and tokens follow once the Keychain is unlocked." : ""), mood: .good))
    }

    func tellAboutFailedRestore() {
        say(SpeechNote(title: "Your backup couldn’t be restored", text: "Verso was updated in between. Restore it once more in Settings. Should anything of yours be missing now, it is in Verso’s folder, under “Before restore”.", mood: .warn))
    }

    func tellAboutSignIns(_ outcome: Restore.Outcome) {
        say(outcome == .done ? SpeechNote(title: "Your passwords and tokens are back", text: "They belong to the backup you restored.", mood: .good)
            : SpeechNote(title: "Your passwords and tokens are missing", text: "The rest of your backup is back. Restore it once more, or sign in again under Watch.", mood: .warn))
    }

    private func rememberNotes(until: Date? = nil) {
        guard remembersNotes, !isStopped else { return }
        let left = notes.flatMap { $0.unanswered(in: store.calendar) }
        prefs.remember(left, until: missedSince == nil ? until : nil)
    }

    private func restoreNotes() {
        phone.settle { $0.feature.map(prefs.isOn) == false }
        let left = prefs.unanswered.filter { $0.feature.map(prefs.isOn) != false }
        if let text = store.recoveryNote { warn(.repaired(text)) }
        for warning in left.compactMap(\.warning) {
            if case .repaired = warning, store.recoveryNote != nil { continue }
            warn(warning)
        }
        let waiting = left.compactMap { entry in store.alerts.first { $0.id == entry.alert && !$0.seen }.map { ($0, entry.work) } }
        let back = waiting.filter { $0.1 != nil }
        if !back.isEmpty { whileAway(back.map(\.0), back.compactMap(\.1)) }
        let alerts = waiting.filter { $0.1 == nil }.map(\.0)
        let reminders = left.compactMap { entry in store.reminders.first { $0.id == entry.reminder && !isOver($0.id, entry.rang ?? "") } }
        if left.contains(where: { $0.wrapUp == true }), prefs.wrappedUpDay == WrapUp.day(.now, store.calendar) { 
            // Not yet answered is the same as put off until now.
            (isAskedAgain, wrapUpSnooze) = (prefs.litDay == prefs.wrappedUpDay, max(.now, store.calendar.startOfDay(for: .now) + WrapUp.later))
        }
        tell(alerts)
        if reminders.count > 3 { say(ringing(reminders)) } else { reminders.forEach { say(ringing([$0])) } }
        // Only now: with the first of them back, the list would otherwise forget the others for a moment.
        remembersNotes = true
        rememberNotes()
        // What the iPhone hasn't been told yet goes on waiting.
        phone.look()
    }

    /// After a long list it is kinder to say how many there are. Mail is always told by itself, because it may have to wait for its
    /// part of the day.
    private func tell(_ alerts: [Alert]) {
        func separate(_ alert: Alert) -> Bool { model.isMail(alert) || model.isTimed(alert) }
        let separateAlerts = alerts.filter(separate), others = alerts.filter { !separate($0) }
        if others.count > 3 { say(summary(of: others)) } else { others.forEach { say(note(for: $0)) } }
        separateAlerts.forEach { say(note(for: $0)) }
    }

    private func summary(of alerts: [Alert]) -> SpeechNote {
        SpeechNote(title: "\(alerts.count) things happened", text: alerts.prefix(4).map(\.title).joined(separator: "\n"), mood: alerts.contains { $0.level == .warning } ? .late : nil, choices: [.init(title: "Show me", isMain: true) { [weak self] in self?.showPanel(alerts: true) }],
                   lasts: alerts.allSatisfy { $0.level == .good } ? Self.goodNewsLasts : nil, alerts: alerts.map(\.id))
    }

    private func whileAway(_ alerts: [Alert], _ kinds: [WorkNews]) {
        var note = SpeechNote(title: "While you were off", text: WorkNews.summary(kinds), choices: [
            .init(title: "Show me", isMain: true) { [weak self] in self?.showPanel(alerts: true) }
        ], alerts: alerts.map(\.id))
        note.work = kinds
        if isLeaving { notes.append(note) } else { say(note) }
    }

    func announce(_ all: [Alert], returning kinds: [WorkNews]? = nil) {
        guard prefs.isOn(.watch) else { return }
        defer { all.forEach { tellPhone(.init(alert: $0.id)) } }
        if isLeaving {
            if let kinds { whileAway(all, kinds) } else { notes += all.map(note(for:)) }
            return
        }
        // Without a word, until it is their turn. Hardly anything looks for these before that.
        all.filter(model.isHeldBack).forEach { say(note(for: $0)) }
        let alerts = all.filter { !model.isHeldBack($0) }
        guard !alerts.isEmpty else { return }
        // The first alert can come from a script, before anything on screen had a reason to ask.
        if knowsPermission, permission == nil { askToNotify() }
        // The one that matters most sets the mood when several arrive together.
        let main = alerts.first { $0.level == .warning } ?? alerts[0]
        let source = main.watchID.flatMap { id in store.watches.first { $0.id == id }?.source }
        wardrobe.perform(Pose.candidates(for: main, source: source), else: alerts.allSatisfy { $0.level == .good } ? .happy : .alert, telling: main.level != .warning)
        if let kinds {
            whileAway(alerts, zip(all, kinds).compactMap { model.isHeldBack($0.0) ? nil : $0.1 })
            chime("Pop")
            return
        }
        // macOS keeps what it has shown in a list of its own, where private things would still be when work begins. So he always
        // says those himself.
        let own = speaksUp ? alerts : alerts.filter(model.isTimed), others = speaksUp ? [] : alerts.filter { !model.isTimed($0) }
        if !own.isEmpty { tell(own); chime("Pop") }
        if others.count > 3 {
            let note = summary(of: others)
            notifier.post(summary: note.title, body: note.text, sound: prefs.hasSound) { [weak self] in self?.refused(note) }
        } else { for alert in others { notifier.post(alert, sound: prefs.hasSound) { [weak self] in guard let self else { return }; refused(note(for: alert)) } } }
    }

    /// What a script adds gets the same reaction as if it had been typed. Several at once get one, for the biggest of them.
    private func scriptsAdded(_ events: [InboxEvent]) {
        for feature in Set(events.map(\.feature)) where !prefs.isOn(feature) { savedWhileOff(feature) }
        let candidates = events.filter { prefs.isOn($0.feature) }.map { event -> [Pose] in
            switch event.type {
            case .task: let task = model.parser.issue(event.title); return Pose.candidates(adding: task.kind, task.priority)
            case .remind: return [.noted]
            case .connect: return [.guarding]
            case .idea, .notify: return [.idea]
            }
        }
        if let biggest = candidates.max(by: { $0.count < $1.count }) { wardrobe.perform(biggest, else: .happy) }
    }

    func connectGitLab(_ signIns: [GitLabTool.SignIn]? = nil) async {
        let known = if let signIns { signIns } else { await model.glab.signIns() }
        await connect(.gitlab, known.map { ($0.server, $0.token) })
    }

    func connectGitHub() async {
        await connect(.github, model.gh.signIns().map { ($0.server, $0.token) })
    }

    /// The token goes from the command line tool straight into the Keychain.
    private func connect(_ forge: Forge, _ known: [(server: String, token: String)]) async {
        guard !known.isEmpty else {
            say(SpeechNote(title: "I can’t find your \(forge.name) sign-in", text: "Sign in with \(forge.tool) auth login, or add \(forge.name) with a token of your own under Watch.", mood: .warn, owner: .watch))
            return
        }
        var servers = [String]()
        for signIn in known {
            guard !isStopped, !Task.isCancelled else { return }
            if await model.watch(forge, server: signIn.server, token: signIn.token) { servers.append(signIn.server) }
        }
        guard !isStopped, !Task.isCancelled else { return }
        guard let first = servers.first else { return }    // whatever went wrong has been said
        guard prefs.isOn(.watch) else { return }
        let server = servers.first { $0 == prefs.pinServer } ?? first
        let names = servers.compactMap { URL(string: $0)?.host() }.joined(separator: " or ")
        let github = forge == .github
        let text = github ? "I’ll tell you when your workflows finish, when somebody asks for your review, and about comments and approvals on your pull requests."
                          : "I’ll tell you when a pipeline of yours on \(names) passes or fails, and when somebody needs you there."
        say(SpeechNote(title: "\(forge.name) is connected", text: text, mood: .good,
                       // While somebody is setting up, one thing comes after the other.
                       choices: isSettingUp ? [] : [.init(title: github ? "Show my pull requests" : "Show my pipelines", isMain: true) { [weak self] in
                           self?.showPanel(.watch)
                           if github { self?.prefs.gitLabPages[server] = .init(requests: true, author: .me) }
                           self?.model.pickPipeline(server, pipelines: !github)
                       }], lasts: 12, owner: .watch))
    }

    /// Watches the notes that Wispr Flow makes of meetings, if it is here.
    func connectWispr() async {
        guard Wispr.isInstalled(in: engine.checker.wispr) else {
            say(SpeechNote(title: "I can’t find Wispr Flow", text: "Its notes would have to be on this Mac.", mood: .warn, owner: .watch))
            return
        }
        guard await model.watchMeetings() else { return }    // whatever went wrong has been said
        guard prefs.isOn(.watch) else { return }
        say(SpeechNote(title: "Wispr Flow is connected", text: "I’ll tell you when the notes of a meeting are ready, and put your to-dos on your board if you like.", mood: .good, lasts: 10, owner: .watch))
    }

    /// macOS turned a notification down after all, for example because it was switched off a moment ago.
    private func refused(_ note: SpeechNote) {
        say(note)
        Task { await refreshPermission() }
    }

    private func chime(_ name: String) { if prefs.hasSound { playSound(name) } }

    // MARK: Assistants

    /// What there is to say about an answer, or about the reason why there is none.
    func news(_ answer: ChatMessage, in chat: Chat, longest: Int) -> (title: String, text: String) {
        let who = chat.assistant.title, words = WatchJudge.clip(Markdown.plain(answer.body).split(whereSeparator: \.isNewline).joined(separator: "\n"), to: longest)
        return switch answer.state {
        case .failed: ("\(who) couldn’t answer", answer.problem)
        case .asks: ("\(who) has a question", words.isEmpty ? chat.title : words)
        case .done, .running: (WatchJudge.clip(chat.title, to: 46), words)
        }
    }

    /// An answer has come, or won't, while nobody was looking at it. He says how it begins. The whole of it is in the panel, which
    /// goes on counting it as new.
    private func tell(_ answer: ChatMessage, in chat: Chat) {
        guard prefs.isOn(.ask) else { return }
        let (title, text) = news(answer, in: chat, longest: 260)
        var note = SpeechNote(title: title, text: text, mood: answer.state == .done ? nil : .warn, lasts: answer.state == .done ? 20 : answer.state == .asks ? 30 : 15, answer: answer.id)
        note.choices = [.init(title: "Show", isMain: true) { [weak self] in self?.model.ask.show(chat.id); self?.showPanel(.ask) }]
        if answer.state == .done { note.choices.append(.init(title: "Copy") { [weak self] in self?.model.copy(answer.body) }) }
        wardrobe.perform([], else: nil, telling: true)
        say(note)
        tellPhone(.init(answer: answer.id))
        chime("Pop")
    }

    /// A prompt is ready, or won't come.
    private func tellAboutPrompt(before: String) {
        guard prefs.isOn(.ask) else { return }
        let prompts = model.ask.prompts
        // It has taken the place of one that somebody may have worked on.
        if prompts.problem == nil, !before.isEmpty, before != prompts.text { model.say("New prompt") { prompts.text = before } }
        guard !(model.ask.isWatched() && model.ask.open == nil) else { return }
        var note = SpeechNote(title: prompts.problem == nil ? "Your prompt is ready" : "No prompt this time", text: prompts.problem ?? WatchJudge.clip(prompts.text.split(whereSeparator: \.isNewline).joined(separator: "\n"), to: 200),
                              mood: prompts.problem == nil ? nil : .warn, lasts: 20, sign: "sparkles")
        note.choices = [.init(title: "Show", isMain: prompts.problem != nil) { [weak self] in self?.model.ask.show(nil); self?.showPanel(.ask) }]
        if prompts.problem == nil { note.choices.insert(.init(title: "Copy", isMain: true) { [weak self] in self?.model.copyPrompt() }, at: 0) }
        wardrobe.perform([], else: nil, telling: true)
        say(note)
        chime("Pop")
    }

    // MARK: Reminders

    private var reminders: [Reminder] { prefs.isOn(.reminders) ? store.reminders : [] }

    /// Hands the coming reminders to macOS and sets the one timer that updates what is on screen.
    func planReminders(rebuild: Bool = false) {
        model.now = .now
        let rings = ReminderPlan.rings(for: reminders, now: .now, calendar: store.calendar)
        // Until macOS has said whether it shows notifications, what is already booked stays as it is.
        if knowsPermission || !prefs.isOn(.reminders) {
            // A script can add the first reminder, so this is where permission gets asked for.
            if !rings.isEmpty, permission == nil { askToNotify() }
            notifier.plan(speaksUp ? [] : rings, sound: prefs.hasSound, replacing: rebuild)
            notifier.clearReminders { [weak self] in self?.isOver($0, $1) ?? false }
        }
        // A bubble about a reminder goes when the reminder is ticked off, moved or deleted somewhere else.
        let before = notes
        notes = notes.compactMap { note in
            guard !note.reminders.isEmpty else { return note }
            let left = note.reminders.filter { about in store.reminders.contains { $0.id == about.id && $0.due == about.due && $0.snoozedUntil == about.snoozedUntil } }
            guard left.count < note.reminders.count else { return note }
            if left.isEmpty { return nil }
            // Still the same note, only shorter. It is not said all over again.
            var shorter = ringing(left)
            (shorter.id, shorter.isAside, shorter.isSaid) = (note.id, note.isAside, note.isSaid)
            (shorter.wasAnnounced, shorter.saidAt) = (note.wasAnnounced, note.saidAt)
            return shorter
        }
        if notes.map(\.reminders.count) != before.map(\.reminders.count) { showNote() }
        var next = min(ReminderPlan.nextChange(for: reminders, issues: prefs.isOn(.tasks) ? store.issues : [], now: .now, calendar: store.calendar), rings.first?.date ?? .distantFuture)
        // One that came due a moment ago, just before its timer. The new timer must not skip it.
        if let due = ReminderPlan.rings(for: reminders, now: min(lastLook, .now), calendar: store.calendar, limit: 1).first, due.date <= .now { next = .now }
        if model.hasPlans, prefs.wrapsUp || wrapUpSnooze != nil { next = min(next, WrapUp.next(after: .now, minutes: prefs.wrapUpMinutes, handled: prefs.wrappedUpDay, snoozedUntil: wrapUpSnooze, calendar: store.calendar, choices: prefs.calendarChoices, patience: wrapUpPatience)) }
        if model.usesWorkHours, !isCareful { next = min(next, model.daysOff.next(after: .now)) }
        if prefs.isOn(.calendar) { next = min(next, model.calendars.next(showing: notes.flatMap(\.mentions))) }
        next = min(next, model.nextTurn)
        ringTimer?.invalidate()
        let timer = Timer(fire: next.addingTimeInterval(0.2), interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.lookAtClock() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        ringTimer = timer
    }

    /// Whether a ring is about something that has been dealt with since: ticked off, moved, snoozed or deleted.
    func isOver(_ id: Int, _ rang: String) -> Bool {
        guard let reminder = reminders.first(where: { $0.id == id }) else { return true }
        if let snoozed = reminder.snoozedUntil {
            if snoozed > .now { return true }
            // Put off to a time before it was even due. That is the ring that counts.
            if Due(snoozed, hasTime: true, calendar: store.calendar).text == rang { return false }
        }
        return !reminder.isAbout(rang, calendar: store.calendar)
    }

    /// The bubble for reminders that are due.
    private func ringing(_ reminders: [Reminder]) -> SpeechNote {
        guard reminders.count == 1, let reminder = reminders.first else {
            // As many as fit, and how many more there are.
            let lines = reminders.prefix(5).map { WatchJudge.clip($0.title, to: 40) } + (reminders.count > 5 ? ["and \(reminders.count - 5) more"] : [])
            return SpeechNote(title: "\(reminders.count) reminders are due", text: lines.joined(separator: "\n"),
                              choices: [.init(title: "Show me", isMain: true) { [weak self] in self?.showPanel(.reminders) }], reminders: reminders)
        }
        return SpeechNote(title: reminder.title, text: reminder.notes.withoutMarks, choices: [
            .init(title: "Done", isMain: true, closes: false) { [weak self] in self?.model.finish(reminder) },
            .init(title: "10 minutes", closes: false) { [weak self] in self?.model.snooze(reminder, .tenMinutes) },
            .init(title: "1 hour", closes: false) { [weak self] in self?.model.snooze(reminder, .hour) },
        ], reminders: reminders)
    }

    /// Reacts to reminders that came due since the last look.
    func lookAtClock(now: Date = .now) {
        model.notebook.prune(now: now)
        // The same plan macOS gets, so a repeating reminder rings again even when the last time was never answered.
        let rung = ReminderPlan.rings(for: reminders, now: min(lastLook, now), calendar: store.calendar, limit: .max).filter { $0.date <= now }
        let due = reminders.filter { reminder in rung.contains { $0.reminderID == reminder.id } }
        // macOS shows them, except when it can't, or when there were more than it takes on.
        let shown = speaksUp ? [] : Set(rung.filter(notifier.hasBooked).map(\.reminderID))
        if now < lastLook { rememberNotes(until: now) }
        lastLook = now
        // Yesterday's question does not carry over into a new day.
        if let until = wrapUpSnooze, !WrapUp.isFromToday(until, now: now, calendar: store.calendar) || now >= until.addingTimeInterval(wrapUpPatience) { wrapUpSnooze = nil }
        if let question = notes.first(where: \.isWrapUp), !store.calendar.isDate(question.askedAt, inSameDayAs: now) || question.automaticWrapUp && WrapUp.skips(now, store.calendar, prefs.calendarChoices) {
            removeNote(question)
        }
        if model.hasPlans, prefs.wrapsUp || wrapUpSnooze != nil, isHere() || asksWhileAway && !isSleeping && Presence.isOnConsole(), WrapUp.isTime(now: now, minutes: prefs.wrapUpMinutes, handled: prefs.wrappedUpDay, snoozedUntil: wrapUpSnooze, calendar: store.calendar, choices: prefs.calendarChoices, patience: wrapUpPatience) {
            let automatic = wrapUpSnooze == nil
            wrapUpSnooze = nil
            // Already done for today: nothing to ask. In the afternoon that may still change.
            if model.openToday(at: now).isEmpty, !asksAnyway {
                if now >= WrapUp.start(on: now, minutes: prefs.wrapUpMinutes, calendar: store.calendar) { prefs.wrappedUpDay = WrapUp.day(now, store.calendar) }
            } else {
                wrapUp(now: now, automatic: automatic, always: asksAnyway)
                // Only for something to see there, and not on a day off, when somebody asked for it by hand.
                let isWork = store.calendar.isWorkday(now) && !WrapUp.skips(now, store.calendar, prefs.calendarChoices)
                if asksWhileAway, isWork, !isAskedAgain, !screenLocked || permission == true {
                    lightUp()
                    prefs.litDay = WrapUp.day(now, store.calendar)
                }
            }
            isAskedAgain = false
        }
        lookAtCalendars()
        model.pins?.hoursChanged()
        if model.usesWorkHours, !isCareful, !isStopped, model.daysOff.connected { model.daysOff.look(present: model.daysOff.isHere()) }
        // What was private during work can go to the iPhone after it.
        phone.lookSoon()
        planReminders()
        // Mail may have its turn now, or have had it.
        if notes.contains(where: { !$0.alerts.isEmpty }) { showNote() }
        guard !due.isEmpty else { return }
        // Save all the notes together, with the time last. A crash before that leaves the previous time intact.
        let wasRemembering = remembersNotes
        remembersNotes = false
        defer {
            remembersNotes = wasRemembering
            rung.forEach { tellPhone(.init(reminder: $0.reminderID, rang: $0.rang)) }
            rememberNotes(until: now)
        }
        wardrobe.perform([.reminder], else: .alert, telling: true)
        // A crash right after saying one can make it come up twice.
        let unsaid = due.filter { reminder in !shown.contains(reminder.id) && !notes.contains { $0.reminders.contains { $0.id == reminder.id && $0.due == reminder.due } } }
        guard !unsaid.isEmpty else { return }
        if unsaid.count > 3 { say(ringing(unsaid)) } else { unsaid.forEach { say(ringing([$0])) } }
        chime("Glass")
    }

    /// The question at the end of the day also comes while the Mac is locked or its screen is off, and stays until somebody answers.
    private var asksWhileAway: Bool { prefs.tellsWhenLocked && prefs.usesBubble }
    /// On every working day, also with nothing open.
    private var asksAnyway: Bool { model.hasPlans && prefs.wrapsUp && prefs.wrapsUpEveryDay }
    private var wrapUpPatience: TimeInterval { asksWhileAway ? WrapUp.allEvening : WrapUp.patience }

    private func wrapUpText(at now: Date) -> String {
        var question = model.openToday(at: now).isEmpty ? "Time to call it a day." : prefs.isOn(.tasks) ? "Check and close out your tasks before leaving." : "Check your reminders before leaving."
        let tomorrow = Due(now, hasTime: false, calendar: store.calendar).adding(days: 1, calendar: store.calendar)
        if let off = prefs.calendarChoices.daysOff.first(where: { $0.includes(tomorrow) && $0.part == .whole }) {
            let name = tomorrow.date(calendar: store.calendar).formatted(Date.FormatStyle(calendar: store.calendar, timeZone: store.calendar.timeZone).weekday(.wide))
            question += " \(name) is off: \(WatchJudge.clip(off.title, to: 40))."
        }
        return question
    }

    /// Asks whether everything is closed out, with the open items ready to tick.
    func wrapUp(now: Date = .now, automatic: Bool = false, always: Bool = false) {
        guard model.hasPlans else { return }
        wrapUpSnooze = nil
        let isClear = !always && model.openToday(at: now).isEmpty
        // Looking by hand in the afternoon isn’t the answer to the question in the evening.
        let isEvening = now >= WrapUp.start(on: now, minutes: prefs.wrapUpMinutes, calendar: store.calendar)
        if automatic || isEvening && (!isClear || !asksAnyway) { prefs.wrappedUpDay = WrapUp.day(now, store.calendar) }
        model.now = now
        notes.removeAll { $0.isWrapUp }
        var note = SpeechNote(title: isClear ? "Nothing left open" : "Logging out?", text: isClear ? "" : wrapUpText(at: now), lasts: isClear ? 4 : nil, isWrapUp: true, automaticWrapUp: automatic)
        note.askedAt = now
        if !isClear {
            note.choices = [
                .init(title: "I’m done for today", isMain: true) { [weak self] in
                    guard let self else { return }
                    prefs.wrappedUpDay = WrapUp.day(now, store.calendar)
                },
                .init(title: "In 15 minutes") { [weak self] in
                    guard let self else { return }
                    wrapUpSnooze = Date.now.addingTimeInterval(WrapUp.later)
                    planReminders()
                },
            ]
        }
        // In front of anything else that is waiting: this one is about right now.
        notes.insert(note, at: 0)
        wardrobe.perform([.leaving], else: .alert, telling: true)
        showNote()
        chime("Pop")
    }

    /// Says what the calendars have for this moment, and takes back what isn't for it: what is over or deleted, and what is personal
    /// once work has started. Unless somebody has closed it, that comes again when its time does.
    private func lookAtCalendars() {
        guard !isStopped, prefs.isOn(.calendar) else { return }
        let desk = model.calendars, (kept, new) = desk.update(notes.map(\.mentions)), before = notes
        notes = zip(notes, kept).compactMap { note, left in
            if note.warning == .calendars, desk.access == .full { return nil }
            guard left != note.mentions else { return note }    // also everything that isn't from a calendar
            guard !left.isEmpty else { return nil }
            // Still the same note, only in other words. It is not said all over again.
            var other = desk.note(about: left)
            (other.id, other.isAside, other.isSaid) = (note.id, note.isAside, note.isSaid)
            (other.wasAnnounced, other.saidAt) = (note.wasAnnounced, note.saidAt)
            return other
        }
        if notes.map(\.mentions) != before.map(\.mentions) { showNote() }
        guard !new.isEmpty else { return }
        defer { for mention in new { tellPhone(.init(mention: mention.keys.min())) } }
        wardrobe.perform([.reminder], else: new.allSatisfy(\.kind.isHappy) ? .happy : .alert, telling: true)
        let said = Mention.bundles(new).map(desk.note)
        // What is about to start goes in front of anything else that is waiting. A birthday can wait its turn.
        notes = said.filter { $0.mentions[0].start != nil } + notes + said.filter { $0.mentions[0].start == nil }
        showNote()
        chime("Glass")
    }

    private func reveal(_ target: Doing.Target) {
        switch target {
        case .issue(let id):
            guard let issue = store.issue(id) else { return }
            model.openProject(issue.projectID)
            showPanel(.tasks)
            model.openIssue = id
        case .reminder(let id):
            model.reminderFilter = Filter()
            showPanel(.reminders)
            if store.reminders.contains(where: { $0.id == id }) { model.openReminder = id; model.findReminder = id }
        case .idea(let id):
            model.ideaFilter = Filter()
            model.findIdea = id
            showPanel(.ideas)
        }
    }

    func respond(to response: NotificationResponse) {
        lastProblem = nil
        let feature: Feature = switch response {
        case .openAlert, .openAlerts: .watch
        default: .reminders
        }
        guard prefs.isOn(feature) else {
            offerToTurnOn(feature, title: "\(feature.title) is turned off")
            return
        }
        switch response {
        case .openReminder(let id):
            phone.settle { $0.reminder == id }
            model.reminderFilter = Filter()
            showPanel(.reminders)
            if store.reminders.contains(where: { $0.id == id }) { model.openReminder = id; model.findReminder = id }
        case .finishReminder(let id, let rang):
            if !isOver(id, rang), let reminder = store.reminders.first(where: { $0.id == id }) { model.finish(reminder) }
        case .snoozeReminder(let id, let rang, let minutes):
            if !isOver(id, rang) { store.snooze(id, until: .now.addingTimeInterval(Double(minutes) * 60)) }
        case .openAlert(let id):
            if let alert = store.alerts.first(where: { $0.id == id }), alert.link != nil { model.open(alert); store.markAlertSeen(id) } else { showPanel(alerts: true) }
        case .openAlerts: showPanel(alerts: true)
        }
    }

    // MARK: Nobody around

    var isDozing = false
    private(set) var vigil: Task<Void, Never>?
    private static let nodsOffAfter = 300.0

    /// Nods off after five minutes in which nobody has touched the Mac, if there is an animation for that. It looks as rarely as it
    /// can: the next time is when those minutes could be over at the earliest.
    private func keepVigil() {
        vigil?.cancel()
        wakeUp()
        guard prefs.poses[Pose.doze.rawValue] != nil, allowsMotion else { return }
        vigil = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let idle = idleTime(), isAlone = idle >= Self.nodsOffAfter && isHere()
                if isDozing, !isAlone { wakeUp() }
                else if !isDozing, isAlone, !wardrobe.isLoadingAct, !iconWindow.isPerforming, !voice.isRecording, open.isEmpty, panel?.isOpen != true, motion?.isMoving ?? true { wardrobe.perform([.doze], else: nil) }
                // Somebody who comes back should not have to wait for him.
                let wait = isDozing || wardrobe.isLoadingAct ? 2 : idle < Self.nodsOffAfter ? max(Self.nodsOffAfter - idle, 5) : 60
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 10))
            }
        }
    }

    func wakeUp() {
        guard isDozing else { return }
        isDozing = false
        iconWindow.endPerformance()
    }

    // MARK: Coming back

    /// When the screen was locked.
    var leftAt: Date?

    /// Glad to see somebody again after a while. Only with an animation for it, and when there is nothing more important to say.
    func welcomeBack(now: Date = .now) {
        resumeIfNeeded()
        if let showing { readIfNeeded(showing) }
        defer { leftAt = nil }
        guard let leftAt, now.timeIntervalSince(leftAt) > 30 * 60, open.isEmpty, panel?.isOpen != true, !voice.isRecording else { return }
        wardrobe.perform([.hello], else: nil)
    }

    // MARK: Special days

    private(set) var scenery: SceneryWindow?

    /// Dresses for what is coming, and greets a special day, once, as soon as somebody is there.
    func celebrate(now: Date = .now) {
        wardrobe.dress(on: now)
        wardrobe.refreshOutfit()
        let day = WrapUp.day(now, store.calendar)
        guard prefs.celebrates, prefs.celebratedDay != day, !isStopped, !isCareful, welcome == nil, let festival = Festival.on(day, but: prefs.skippedDays), isHere() else { return }
        prefs.celebratedDay = day
        show(festival, on: day)
        chime("Glass")
    }

    /// What he has to say about it, his own animation for it if there is one, and everything around him.
    func show(_ festival: Festival, on day: String) {
        let (title, text) = festival.greeting(on: day, but: prefs.skippedDays.subtracting([festival.rawValue]))
        wardrobe.perform([festival.pose], else: .happy)
        say(SpeechNote(title: title, text: text, lasts: 3, festival: festival))
    }

    private func decorate(_ festival: Festival) {
        guard allowsMotion, iconWindow.isVisible, !iconWindow.icon.isHeld else { return }
        clearScenery()
        let window = SceneryWindow(festival, around: iconWindow.figure, in: (iconWindow.screen ?? NSScreen.main)?.frame ?? iconWindow.frame)
        scenery = window
        window.begin { [weak self, weak window] in if self?.scenery === window { self?.scenery = nil } }
    }

    func clearScenery() {
        scenery?.vanish()
        scenery = nil
    }

    // MARK: Permission

    func refreshPermission() async {
        let answer = await notifier.isAllowed()
        guard !isStopped, !knowsPermission || answer != permission else { return }
        (permission, knowsPermission) = (answer, true)
        // Nobody is told off for something they were never asked.
        model.canNotify = answer != false
        tellLockScreen()
        // What was booked before this start is no longer in memory. Only replay it if macOS couldn’t show it.
        if let missedSince {
            self.missedSince = nil
            if speaksUp {
                lastLook = min(lastLook, missedSince)
                lookAtClock()
                return
            }
            rememberNotes(until: lastLook)
        }
        planReminders()
    }

    /// Asks the first time something needs it, when the reason is obvious. At most once per start, whatever the answer.
    private func askToNotify() {
        guard !prefs.usesBubble || prefs.tellsWhenLocked, !isAsking, !hasAsked else { return }
        isAsking = true
        Task {
            if await notifier.isAllowed() == nil { hasAsked = true; _ = await notifier.ask() }
            isAsking = false
            await refreshPermission()
        }
    }
}

extension UserDefaults {
    /// Only so that it can be observed. Read it through `Glass.systemTint()`.
    @objc dynamic var NSGlassTintAmount: Any? { object(forKey: Glass.systemKey) }
}

/// Lets a menu item run a closure.
@MainActor
final class MenuAction: NSObject {
    private let run: () -> Void
    private init(_ run: @escaping () -> Void) { self.run = run }
    @objc private func fire() { run() }

    static func item(_ title: String, keys: String?, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action    // a menu item does not keep its target alive
        if let keys {
            let text = NSMutableAttributedString(string: title + "   ")
            text.append(NSAttributedString(string: keys, attributes: [.foregroundColor: NSColor.tertiaryLabelColor, .font: NSFont.menuFont(ofSize: 12)]))
            item.attributedTitle = text
        }
        return item
    }
}

/// No inbox at the other end.
struct NoMail: MailLine {
    func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook { throw .offline }
}
