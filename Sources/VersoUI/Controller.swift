import AppKit
import VersoCore
import SwiftUI
import UniformTypeIdentifiers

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
    private(set) var pill: FloatingPanel?
    /// The questions of the first start. There for as long as somebody isn't through with them, also while something else is in its place.
    private(set) var welcome: FloatingPanel?
    private weak var leavingSetup: FloatingPanel?
    private(set) var notes: [SpeechNote] = [] { didSet { rememberNotes(); settlePhone(oldValue) } }

    private let hotkeys = Hotkeys()
    private var motion: MotionPolicy?
    private var reducedMotion = Motion.isReduced
    private let launchGuard: LaunchGuard
    /// Set after repeated crashes: starts without the custom icon and the watchlist.
    private var isCareful: Bool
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
    private var iconLoad: Task<Void, Never>?
    private var outfitDate = Date.now
    private var outfitPose: Pose?
    private var trying: (pose: Pose, day: String)?
    private var tryOn: Task<Void, Never>?
    var tryOnTime = Duration.seconds(8)
    private var fitting: Outfit.Fitting?
    var smoothing: Smoothing?
    private var restingJob: SmoothJob?
    private var actLoad: Task<Void, Never>?
    private var glassWatch: NSKeyValueObservation?, nightWatch: NSKeyValueObservation?
    private var resizeWatch: (any NSObjectProtocol)?
    /// The colour found in the user's icon.
    private var iconAccent: Accent?
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []
    private var lastLook = Date.now
    private(set) var wrapUpSnooze: Date?
    /// Lets a window take typing. Tests replace this, so that nobody using this Mac loses their keyboard.
    var giveKeyboard: (NSWindow) -> Void = { $0.makeKey() }
    /// Whether somebody is at the Mac. Tests answer for themselves.
    var isHere: () -> Bool = Presence.isHere
    /// Seconds since a key, a button or the pointer was last touched.
    var idleTime: () -> Double = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .mouseMoved) }
    /// How long it takes to notice that somebody is back.
    var patience = Duration.seconds(10)
    private var returnWatch: Task<Void, Never>?
    private var lastTidyDay = ""
    /// What macOS said about notifications: nil if the user was never asked.
    private var permission: Bool?
    private var knowsPermission = false
    private var isAsking = false, hasAsked = false
    private var isWatching = false, isLeaving = false, isStopped = false

    init(home: Home, notifier: any Notifier, secrets: any Secrets, pushover: any PhoneLine, line: (any AssistantLine)? = nil, mail: (any MailLine)? = nil, isTest: Bool = false) throws {
        store = try Store(home: home)
        self.notifier = notifier
        self.isTest = isTest
        if !isTest { smoothing = Smoothing() }
        launchGuard = LaunchGuard(file: home.root.appending(path: "starts"))
        isCareful = isTest ? false : launchGuard.isCrashLooping()
        prefs = Preferences(store: store)
        // A test must never look into the notes or the mail of whoever runs it.
        engine = WatchEngine(store: store, checker: isTest ? Checker(wispr: home.root.appending(path: "Wispr Flow", directoryHint: .isDirectory), mail: mail ?? NoMail()) : Checker(), secrets: secrets)
        voice = VoiceDesk(store: store, prefs: prefs)
        phone = PhoneDesk(line: pushover, secrets: secrets, saved: store.setting, save: store.set)
        // A test must never ask anybody anything either.
        model = AppModel(store: store, engine: engine, prefs: prefs, voice: voice, ask: AskDesk(store: store, prefs: prefs, line: line ?? (isTest ? DeadLine() : AssistantTools(home: home))), phone: phone)
        iconWindow = IconWindow(size: prefs.iconSize)
        if !isTest {
            model.calendars.source = SystemCalendars()
            lockScreen.lift = { SkyLight.shared?.lift($0) == true }
        }
    }

    /// The app as installed.
    public convenience init() throws {
        try self.init(home: .standard, notifier: SystemNotifier(), secrets: KeychainSecrets(home: .standard), pushover: Pushover())
        phone.reachOut { [weak model] in model?.visit($0) }
    }

    // MARK: Starting

    public func start(now: Date = .now) {
        outfitDate = now
        connect()
        if prefs.usesBubble, let until = prefs.announcedUntil { lastLook = min(until, .now) } else { prefs.announcedUntil = lastLook }
        applyLook()
        placeIcon()
        loadIcon()
        iconWindow.orderFrontRegardless()
        observePreferences()
        if !isCareful { Task { await model.findLocalCharacters() } }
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
        Task { await voice.pickUp() }
        model.ask.pickUp()
        greet()
        // Not in the first moment, when everything else starts as well.
        if !isTest { Task { try? await Task.sleep(for: .seconds(4)); celebrate() } }
    }

    private func startWatching() {
        guard !isCareful, !isWatching, !isStopped else { return }
        isWatching = true
        engine.start()
        model.calendars.start()
    }

    /// Everything typed is saved and a running recording is kept.
    public func stop() {
        // What it has only just found is said after the next start.
        isLeaving = true
        engine.stop()
        isStopped = true
        lockScreen.hide()
        smoothing?.stop()
        stopTrying()
        actLoad?.cancel()
        model.flush()
        model.saveDrafts()
        prefs.announcedUntil = lastLook
        prefs.flush()
        if voice.isRecording { voice.stop() }
        model.ask.leave()
        model.calendars.stop()
        model.pins?.stop()
        phone.stop()
        hotkeys.clear()
        iconLoad?.cancel()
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
        icon.onClick = { [weak self] in self?.lockScreen.check(); self?.togglePanel() }
        icon.onDragStart = { [weak self] in
            guard let self else { return }
            lockScreen.check()
            closePanel(); makeWay(briefly: true); putWindowsAway(); clearScenery()
            isCarried = true
            perform([.held], else: nil)
        }
        icon.onMoved = { [weak self] in self?.iconMoved() }
        // Past the middle he turns at once, and not only when he has landed.
        icon.onTravel = { [weak self] in self?.faceIcon() }
        icon.onHover = { [weak self] isHovering in self?.motion?.isHovering = isHovering; self?.prepare(isHovering); if isHovering { self?.lockScreen.check(); self?.wakeUp() } }
        icon.onPicture = { [weak self] in self?.useIcon($0) }
        icon.onFolder = { [weak self] in self?.learnMoves(in: $0) }
        icon.onText = { [weak self] text in
            guard let self else { return }
            if model.addIdea(text) { say(SpeechNote(title: "Saved to Ideas", text: WatchJudge.clip(text, to: 120), lasts: 3, sign: Pose.idea.symbol)) }
        }
        icon.makeMenu = { [weak self] in self?.lockScreen.check(); return self?.menu() ?? NSMenu() }

        model.closePanel = { [weak self] in self?.closePanel() }
        // The window stays exactly as it is, whichever tab is open.
        model.tabChanged = { [weak self] in if self?.panel?.isOpen == true { self?.showNote() } }
        model.askToNotify = { [weak self] in self?.askToNotify() }
        model.chooseIcon = { [weak self] in self?.chooseIcon() }
        model.chooseFolder = { [weak self] in self?.chooseFolder() }
        model.ask.answered = { [weak self] in self?.tell($1, in: $0) }
        model.useIcon = { [weak self] in self?.useIcon($0) }
        model.learnMoves = icon.onFolder
        // Quietly while somebody is setting up, where it can be seen anyway.
        model.happy = { [weak self] in if self?.welcome?.isOpen != true { self?.perform($0, else: .happy) } }
        model.removeResting = { [weak self] pose in
            guard let self else { return }
            wear(nil, for: pose, prefs.persona.name, resting: true)
        }
        model.usePose = { [weak self] in self?.usePose($0, $1) }
        model.choosePose = { [weak self] in self?.choosePose($0) }
        // One that would go on for as long as something takes is only shown for a moment.
        model.tryPose = { [weak self] in self?.perform([$0], else: .happy, for: $0.rounds == nil ? 2 : nil) }
        model.become = { [weak self] in self?.pick($0) }
        model.chooseSpider = { [weak self] in self?.chooseSpider() }
        model.forget = { [weak self] in self?.forget($0) }
        model.setUp = { [weak self] in self?.setUp() }
        model.connect = { [weak self] kind in
            switch kind {
            case .gitlab: await self?.connectGitLab()
            case .github: await self?.connectGitHub()
            default: self?.connectWispr()
            }
        }
        model.tryFestival = { [weak self] festival in
            guard let self else { return }
            if trying != nil { actLoad?.cancel(); actLoad = nil; iconWindow.endPerformance() }
            clearScenery()
            show(festival, on: festival.next(from: .now, calendar: store.calendar).map { WrapUp.day($0, self.store.calendar) } ?? "")
            tryOutfit(festival.pose, for: festival)
        }
        model.recordShortcut = { [weak self] isRecording in
            guard let self, !isTest else { return }
            if isRecording { hotkeys.clear() } else { registerShortcuts() }
        }
        voice.onChange = { [weak self] isRecording in
            icon.setListening(isRecording)
            if isRecording { self?.perform([.listening], else: nil) } else { self?.iconWindow.endPerformance() }
            self?.updatePill()
        }
        // An alert in the middle of a recording interrupts the listening only for a moment.
        iconWindow.onPerformed = { [weak self] in
            guard let self else { return }
            if voice.isRecording { perform([.listening], else: nil); return }
            // The paint is up, and he goes on with what he was saying.
            let rest = speakingUntil.timeIntervalSinceNow
            if rest > 0.4, gesture == nil { perform([.speaking], else: nil, for: rest) }
        }
        voice.onInterrupted = { [weak self] in self?.perform([.trouble, .news], else: .alert) }
        voice.onSaved = { [weak self] _ in
            guard let self else { return }
            perform([.idea], else: .happy)
            guard panel?.isOpen != true else { return }
            say(SpeechNote(title: "Voice note saved", lasts: 2.5, sign: Pose.listening.symbol))
        }
        connectPhone()
        engine.announce = { [weak self] in self?.announce($0) }
        engine.opens = { [weak self] in self?.model.opens($0) }
        engine.added = { [weak self] in self?.scriptsAdded($0) }
        store.remindersChanged = { [weak self] in self?.planReminders() }
        model.calendars.changed = { [weak self] in self?.lookAtClock() }
        model.calendars.lost = { [weak self] in
            self?.say(SpeechNote(title: "I can’t see your calendars any more", text: "So I can’t tell you about birthdays. The settings say what to do, under Calendars.", mood: .warn, choices: [.init(title: "Settings", isMain: true) { [weak self] in self?.showPanel(settings: true) }]))
        }
        notifier.onResponse = { [weak self] in self?.respond(to: $0) }
        hotkeys.onPress = { [weak self] action in
            switch action {
            case .capture: self?.toggleCapture()
            case .voice: self?.toggleVoice()
            case .panel: self?.togglePanel()
            case .ask: if self?.model.ask.isAvailable == true { self?.toggleCapture(.ask) }
            }
        }
    }

    private func greet() {
        if let note = store.recoveryNote { say(SpeechNote(title: "Your data was repaired", text: note, mood: .warn)) }
        if isCareful {
            say(SpeechNote(title: "Starting carefully", text: "Verso closed unexpectedly a few times in a row, so this time it left out your custom icon, the watchlist and your calendars.", mood: .warn, choices: [
                .init(title: "Turn them back on", isMain: true) { [weak self] in self?.isCareful = false; self?.loadIcon(); self?.startWatching() },
            ]))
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
        if window.isOpen { giveKeyboard(window); perform([.hello], else: .happy) }
    }

    private func endSetup(_ farewell: SpeechNote?) {
        guard let window = welcome else { return }
        showWelcome(false)
        leavingSetup?.orderOut(nil)
        leavingSetup = window
        (welcome, model.remark) = (nil, nil)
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
            if welcome.isOpen { welcome.leave(); stepBack() }
            return
        }
        model.notesWaiting = open.count
        welcome.appear(at: Placement.speech(size: WelcomeView.size, speaker: iconWindow.anchor, in: area(for: iconWindow)).box, outOf: iconWindow.figure, accent: model.accent)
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
    private func resumeTyping() {
        if resumesTyping, let welcome, welcome.isOpen { giveKeyboard(welcome) }
        resumesTyping = false
    }

    /// Calls `apply` whenever one of these values changes, for as long as the app runs. Only what `read` looks at counts:
    /// whatever `apply` looks at besides does not wake it up.
    private func observe(_ read: @escaping @MainActor () -> [AnyHashable], _ apply: @escaping @MainActor (Controller) -> Void) {
        follow(read, Latest(read()), apply)
    }

    @MainActor private final class Latest {
        var values: [AnyHashable]
        init(_ values: [AnyHashable]) { self.values = values }
    }

    private func follow(_ read: @escaping @MainActor () -> [AnyHashable], _ latest: Latest, _ apply: @escaping @MainActor (Controller) -> Void) {
        let new = withObservationTracking(read) { [weak self] in Task { @MainActor in self?.follow(read, latest, apply) } }
        guard new != latest.values else { return }
        latest.values = new
        apply(self)
    }

    private func observePreferences() {
        let prefs = prefs, model = model, voice = voice, store = store
        observe({ [prefs.looksInward, prefs.persona.isReversed ?? false] }) { controller in
            guard controller.shownFile == prefs.iconFile else { return }
            controller.faceIcon()
            controller.fitBubble()
        }
        observe({ [prefs.iconSize] }) { $0.resizeIcon(); $0.loadIcon() }
        observe({ [prefs.celebrates, prefs.dressesUp, prefs.skippedDays, prefs.poses] }) { $0.refreshOutfit() }
        observe({ [prefs.poses, prefs.motion] }) { $0.planMoves() }
        observe({ [prefs.iconBackground, prefs.isCartoon] }) { $0.loadIcon() }
        iconWindow.icon.opacity = prefs.iconOpacity
        observe({ [prefs.iconOpacity] }) { $0.iconWindow.icon.opacity = prefs.iconOpacity; $0.lockScreen.refresh($0.iconWindow) }
        observe({ [prefs.staysWhenLocked] }) { if !prefs.staysWhenLocked { $0.lockScreen.hide() } }
        iconWindow.icon.mayHop = prefs.motion != .never
        observe({ [prefs.motion] }) { $0.motionChanged() }
        observe({ [prefs.theme, prefs.appearance, prefs.accentFromIcon, prefs.opacity] }) { $0.applyLook() }
        observe({ [prefs.usesBubble, prefs.hasSound] }) { $0.planReminders(rebuild: true) }
        observe({ [prefs.wrapsUp] }) { controller in
            if !prefs.wrapsUp {
                controller.wrapUpSnooze = nil
                controller.notes.removeAll { $0.isWrapUp }
                controller.showNote()
            }
            controller.planReminders()
        }
        observe({ [prefs.wrapUpMinutes] }) { $0.planReminders() }
        observe({ [prefs.calendarChoices, prefs.dayProfile] }) { $0.lookAtClock(); $0.engine.hoursChanged() }
        observe({ [model.hasTimedWatches] }) { $0.planReminders() }
        observe({ [store.alerts.map(\.id)] }) { if $0.notes.contains(where: $0.isGone) { $0.showNote() } }
        observe({ [model.ask.isAvailable] }) { controller in
            if !model.ask.isAvailable, model.tab == .ask { model.tab = model.tabs.first ?? .ideas }
            if !controller.isTest { controller.registerShortcuts() }
        }
        observe({ [prefs.shortcuts] }) { if !$0.isTest { $0.registerShortcuts() } }
        observe({ [prefs.poses[Pose.doze.rawValue]] }) { $0.keepVigil() }
        keepVigil()
        observe({ [voice.state] }) { $0.updatePill() }
        observe({ [model.waiting] }) { $0.iconWindow.icon.setBadge(model.waiting) }
        iconWindow.icon.setBadge(model.waiting)
        // The panel shows problems itself.
        observe({ [store.problem] }) { if $0.panel?.isOpen != true { $0.sayProblem() } }
    }

    private func sayProblem() {
        guard let problem = store.problem else { return }
        say(SpeechNote(title: "That didn’t work", text: problem, mood: .warn, lasts: 8))
    }

    var activeShortcuts: [String: Shortcut] {
        var keys = prefs.shortcuts
        if !model.ask.isAvailable { keys[Shortcut.Action.ask.rawValue] = nil }
        return keys
    }

    private func registerShortcuts() { model.refusedShortcuts = hotkeys.register(activeShortcuts) }

    private func startMotion() {
        let policy = MotionPolicy { [weak self] in self?.iconWindow.icon.setMoving($0) }
        policy.motion = prefs.motion
        policy.start(window: iconWindow)
        motion = policy
    }

    func displayOptionsChanged() {
        applyLook()
        planMoves()
        if reducedMotion != Motion.isReduced { motionChanged() }
    }

    private func motionChanged() {
        reducedMotion = Motion.isReduced
        motion?.motion = prefs.motion
        lockScreen.motion?.motion = prefs.motion
        iconWindow.icon.mayHop = prefs.motion != .never
        // A new act may already be loading. It checks the current setting before taking the stage.
        speakingUntil = .distantPast
        iconWindow.endPerformance()
        iconWindow.icon.stopReacting()
        clearScenery()
        keepVigil()
        if voice.isRecording {
            iconWindow.icon.setListening(true)
            perform([.listening], else: nil)
        }
    }

    func lockChanged(_ isLocked: Bool) {
        guard isLocked else { lockScreen.unlock(); return }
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
        on(DistributedNotificationCenter.default(), [Notification.Name("com.apple.screenIsLocked")]) { $0.leftAt = .now; $0.phone.look(isGone: true); $0.lockChanged(true) }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.screensDidSleepNotification]) { $0.phone.look(isGone: true) }
        on(DistributedNotificationCenter.default(), [Notification.Name("com.apple.screenIsUnlocked")]) { controller in
            controller.lockChanged(false)
            // Once the desktop is there to be seen.
            Task { try? await Task.sleep(for: .seconds(1.5)); controller.celebrate(); controller.welcomeBack() }
        }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.willSleepNotification]) { $0.sleep() }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.didWakeNotification]) { controller in
            controller.model.pins?.wake()
            controller.phone.wake()    // before anything that came due in the meantime
            controller.lookAtClock(); controller.engine.wake(); controller.tidyOncePerDay(); controller.celebrate()
            if controller.panel?.isOpen == true { controller.startClock() }
            Task { await controller.refreshPermission() }
        }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification]) { $0.displayOptionsChanged() }
        on(.default, [.NSProcessInfoPowerStateDidChange]) { $0.planMoves() }
        // Moving the Liquid Glass slider in System Settings changes an open window right away.
        glassWatch = UserDefaults.standard.observe(\.NSGlassTintAmount) { [weak self] _, _ in Task { @MainActor in self?.applyLook() } }
        // macOS changing between light and dark, for example at sunset.
        nightWatch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in Task { @MainActor in self?.applyLook() } }
        on(.default, [NSApplication.didBecomeActiveNotification]) { controller in
            Task { await controller.refreshPermission() }
            controller.stepBack()
        }
        // Launching can make an app active all by itself.
        stepBack()
    }

    /// Nothing runs while the lid is closed, not even in the short moments macOS wakes up by itself. Reminders are
    /// already with macOS, which shows them on waking.
    func sleep() {
        model.flush()
        prefs.flush()
        if voice.isRecording { voice.stop() }
        engine.sleep()
        ringTimer?.invalidate(); ringTimer = nil
        clock?.invalidate(); clock = nil
        clearScenery()
        // Whoever closes the lid has left. The question would be stale by the time it opens again.
        notes.removeAll { $0.isWrapUp }
        showNote()
        phone.sleep()
        // Only now, because the iPhone is told what is in them.
        model.calendars.sleep()
        model.pins?.sleep()
    }

    /// Verso floats next to the app you are in and never takes its place. macOS sometimes makes it the active app anyway, for
    /// example right after launch, and then your typing would go nowhere. Unless a window or dialog needs it, focus goes back.
    private func stepBack() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, NSApp.isActive, NSApp.keyWindow == nil, NSApp.modalWindow == nil, !model.isChoosing else { return }
            NSApp.deactivate()
        }
    }

    private func tidyOncePerDay() {
        let now = Date.now, calendar = store.calendar
        let day = Due(now, hasTime: false, calendar: calendar).text
        guard day != lastTidyDay else { return }
        lastTidyDay = day
        store.tidy()
        let home = store.home
        Task.detached(priority: .background) { [weak self] in
            do { try home.backUp(now: now, calendar: calendar) } catch { await self?.backupFailed(error) }
        }
    }

    private func backupFailed(_ error: any Error) { store.problem = "Today’s backup didn’t work. \(error)" }

    // MARK: The icon

    private var screens: [(id: String, frame: CGRect, visible: CGRect)] {
        // The main screen first, since that is where the icon goes when its own display is gone.
        let main = NSScreen.screens.first
        return ([main].compactMap { $0 } + NSScreen.screens.filter { $0 != main }).map { (Placement.id(of: $0), $0.frame, $0.visibleFrame) }
    }

    private var shownFile: String?
    private var onRight: Bool?
    private var iconScreen: (id: String, frame: CGRect, visible: CGRect)? {
        let picture = iconWindow.pictureFrame
        return screens.max(by: { overlap($0.frame, picture) < overlap($1.frame, picture) })
    }

    private func faceIcon(animated: Bool = true) {
        // On the lock screen he already stands where he will land.
        defer { if !iconWindow.icon.isHeld { lockScreen.refresh(iconWindow) } }
        guard let screen = iconScreen else { return }
        let right = Placement.onRight(iconWindow.pictureFrame, in: screen.frame, was: onRight)
        onRight = right
        iconWindow.face(shownFile != nil && prefs.persona.turned(onRight: right, inward: prefs.looksInward), animated: animated)
    }

    /// Where the icon belongs. `slides` is for when somebody is watching.
    func placeIcon(slides: Bool = false) {
        defer { iconWindow.icon.placeBadge() }
        let size = CGSize(width: prefs.iconSize, height: prefs.iconSize), origin = Placement.origin(for: prefs.place, size: size, screens: screens)
        if slides {
            iconWindow.icon.fly(to: origin)
            faceIcon()
            // Put away until it lands. If it is there already, they come along at once.
            updatePill()
            showNote()
            return
        }
        iconWindow.icon.halt()
        iconWindow.setFrameOrigin(CGPoint(x: origin.x - IconWindow.margin, y: origin.y - IconWindow.margin))
        faceIcon()
    }

    /// The icon has come to rest, after it was dragged, thrown or sent somewhere.
    private func iconMoved() {
        if isCarried {
            isCarried = false
            if prefs.poses[Pose.held.rawValue] != nil { iconWindow.endPerformance() }
        }
        rememberPlace()
        // Between two displays there can be a corner that belongs to neither.
        if iconWindow.icon.isHeld { return }
        faceIcon()
        updatePill()
        showNote()
        resumeTyping()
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
    private func applyLook() {
        let wasSolid = Look.shared.isSolid
        Look.shared.use(prefs.theme, opacity: Glass.opacity(chosen: prefs.opacity))
        let accent = (prefs.accentFromIcon ? iconAccent : nil) ?? Look.shared.accent
        if model.accent != accent { model.accent = accent }
        let appearance: NSAppearance? = switch prefs.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
        Look.shared.use(isDark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        for window in [panel, capture, pill, welcome] { if wasSolid != Look.shared.isSolid { window?.layGlass() } else { window?.surface?.repaint() } }
        if let balloon = bubble?.balloon {
            balloon.accent = accent
            balloon.tint = showing?.tint.map { NSColor($0) }
            balloon.repaint()
        }
        iconWindow.icon.wear(Look.shared.isDark ? accent.dark : accent.light, rim: Theme.hex(Look.shared.side.ground))
    }

    private var season: Pose? {
        guard prefs.celebrates, prefs.dressesUp, !isCareful else { return nil }
        return trying?.pose ?? Festival.outfit(on: outfitDate, calendar: store.calendar, but: prefs.skippedDays)?.pose
    }

    private func refreshOutfit() {
        if !prefs.dressesUp || !prefs.celebrates || trying.map({ prefs.skippedDays.contains($0.day) }) == true { stopTrying() }
        let pose = season, file = pose.flatMap(prefs.persona.outfit)
        if prefs.iconFile == nil ? pose != outfitPose : file != fitting?.festive.lastPathComponent { loadIcon() }
    }

    private func stopTrying() {
        tryOn?.cancel()
        tryOn = nil
        trying = nil
    }

    /// Show the gesture when the celebration is over and the outfit is ready. Nothing is saved.
    private func tryOutfit(_ pose: Pose, for day: Festival? = nil) {
        stopTrying()
        guard !isStopped, !isCareful, prefs.celebrates, prefs.dressesUp, prefs.iconFile != nil, prefs.persona.outfit(pose) != nil else { refreshOutfit(); return }
        trying = (pose, day?.rawValue ?? pose.rawValue)
        loadIcon()
        tryOn = Task { [weak self, actLoad, iconLoad, tryOnTime] in
            await actLoad?.value
            guard !Task.isCancelled else { return }
            await self?.iconWindow.performance?.value
            await iconLoad?.value
            guard !Task.isCancelled else { return }
            self?.perform([], else: nil, telling: true)
            try? await Task.sleep(for: tryOnTime)
            guard !Task.isCancelled, let self else { return }
            stopTrying()
            refreshOutfit()
        }
    }

    private func loadIcon() {
        guard !isStopped else { return }
        smoothing?.stop()
        if iconWindow.playing?.isGesture == true { iconWindow.endPerformance() }
        restingJob = nil
        outfitPose = season
        guard let name = prefs.iconFile, !isCareful else {
            iconLoad?.cancel()
            fitting = nil
            iconWindow.icon.showMascot(wearing: outfitPose)
            shownFile = nil
            faceIcon(animated: false)
            fitBubble()
            iconAccent = nil
            applyLook()
            arrive()
            return
        }
        let url = store.home.icon.appending(path: name), size = prefs.iconSize, background = prefs.iconBackground, isCartoon = prefs.isCartoon
        let scale = iconWindow.screen?.backingScaleFactor ?? 2, isResting = Resting.applies(to: url) && background != .circle
        if let pose = outfitPose, let file = prefs.persona.outfit(pose) {
            let festive = store.home.icon.appending(path: file)
            if fitting?.idle != url || fitting?.festive != festive { fitting = Outfit.Fitting(idle: url, festive: festive) }
        } else { fitting = nil }
        let fitting = fitting
        // Measure the feet at 2× like the helper, even on a 1× display.
        let referenceScale = fitting?.festive.lastPathComponent.hasSuffix(Resting.mark) == true ? 2 : scale
        iconLoad?.cancel()
        iconLoad = Task { [weak self] in
            // Dragging the size slider asks many times a second. Only the last one is worth decoding.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let loaded = await Task.detached(priority: .userInitiated) { () -> (IconFrames, Accent?)? in
                guard let frames = try? isResting ? Resting.load(url, size: size, scale: referenceScale, cartoon: isCartoon)
                    : IconLoader.load(url, size: size, scale: referenceScale, background: background, cartoon: isCartoon) else { return nil }
                return (frames, IconLoader.accent(of: frames).map { Accent(light: NSColor(cgColor: $0.light) ?? Theme.accentLight, dark: NSColor(cgColor: $0.dark) ?? Theme.accentDark) })
            }.value
            guard !Task.isCancelled else { return }
            var dressed: Outfit.Dressed?
            if let fitting, let loaded {
                let stance = IconView.stance(of: loaded.0, at: size)
                dressed = try? await fitting.dress(stance, size: size, scale: scale, margin: IconWindow.margin, cartoon: isCartoon)
            }
            guard let self, !Task.isCancelled else { return }
            guard let loaded else {
                iconWindow.icon.showMascot()
                shownFile = nil
                faceIcon(animated: false)
                iconAccent = nil
                applyLook()
                say(SpeechNote(title: "Your icon couldn’t be opened", text: "Its file may be damaged, so I’m standing in for it.", lasts: 6))
                return
            }
            iconWindow.icon.show(loaded.0, isResting: isResting, outfit: dressed)
            shownFile = name
            restingJob = SmoothJob(root: store.home.root, idle: name, outfit: dressed == nil ? nil : fitting?.festive.lastPathComponent, size: size, cartoon: isCartoon, background: background.rawValue)
            planMoves()
            faceIcon(animated: false)
            fitBubble()
            iconAccent = loaded.1
            applyLook()
            arrive()
        }
    }

    private var canSmooth: Bool {
        smoothing != nil && !isStopped && prefs.motion != .never && !Motion.isReduced && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var gesture: Outfit.Fitting? {
        restingJob?.outfit?.hasSuffix(Resting.mark) == true ? fitting : nil
    }

    private func moveJob(_ pose: Pose?) -> SmoothJob? {
        guard canSmooth, var job = restingJob else { return nil }
        guard let pose else { return job }
        guard let move = prefs.poses[pose.rawValue] else { return nil }
        job.move = move
        job.pose = pose.rawValue
        return job
    }

    private func planMoves() {
        guard let smoothing else { return }
        guard canSmooth, let rest = restingJob else { smoothing.stop(); return }
        var jobs = [SmoothJob]()
        if gesture != nil { jobs.append(rest) }
        let moves = Pose.allCases.compactMap { pose -> SmoothJob? in
            guard let job = moveJob(pose) else { return nil }
            if !Pose.festive.contains(pose) || (pose == outfitPose && rest.outfit != nil) { jobs.append(job) }
            return job
        }
        // A few days with a different character or a festive hat must not throw away the usual moves.
        var others = [SmoothJob]()
        for persona in prefs.personas {
            guard let idle = persona.file else { continue }
            for outfit in Set([nil, outfitPose.flatMap(persona.outfit)]) {
                var look = SmoothJob(root: rest.root, idle: idle, outfit: outfit, size: rest.size, cartoon: persona.isCartoon, background: persona.background)
                if look == rest { continue }
                others.append(look)
                for (key, move) in persona.poses where Pose(rawValue: key) != nil {
                    look.pose = key
                    look.move = move
                    others.append(look)
                }
            }
        }
        smoothing.plan(jobs, keeping: Set(([rest] + moves).map(\.name)), others: others)
    }

    /// Copies the picture, so the original can be moved or deleted. nil goes back to the spider.
    func useIcon(_ url: URL?) {
        let who = prefs.persona.name, folder = store.home.icon
        guard let url else { wear(nil, for: .idle, who); return }
        let background = prefs.iconBackground
        Task {
            switch await Self.importPicture(url, pose: .idle, into: folder, background: background) {
            case .success(let file):
                wear(file, for: .idle, who)
                iconWindow.icon.react(.happy)
            case .failure(let problem): say(SpeechNote(title: "I can’t wear that", text: problem.message, mood: .warn, lasts: 6))
            }
        }
    }

    // MARK: Characters

    /// Somebody was chosen. Whoever has newer pictures in the folder than the ones that were taken over brings them along.
    func pick(_ name: String) {
        let known = prefs.persona(named: name)
        let taken = known?.file.flatMap { try? store.home.icon.appending(path: $0).resourceValues(forKeys: [.creationDateKey]).creationDate }
        guard let pack = model.localCharacters.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }),
              taken.map({ $0 < pack.changed ?? .distantPast }) ?? true else { become(known?.name ?? name); return }
        learnMoves { [pack.sheets] }
    }

    /// Changes over to another one, with everything that belongs to it.
    func become(_ name: String) {
        guard name != prefs.persona.name, prefs.persona(named: name) != nil else { return }
        actLoad?.cancel(); actLoad = nil
        iconWindow.endPerformance()
        stopTrying()
        prefs.become(name)
        isArriving = true
        loadIcon()
    }

    /// Somebody new is here, or somebody who hasn't been for a while.
    private var isArriving = false
    private func arrive() {
        guard isArriving else { return }
        isArriving = false
        // Where somebody is carried, spoken to or recorded, that goes on with the new one.
        if voice.isRecording { perform([.listening], else: nil) } else { perform([.hello], else: .happy) }
    }

    /// The built-in spider, who needs no files at all.
    func chooseSpider() {
        prefs.add(Persona(name: Persona.spider))
        if prefs.persona(named: Persona.spider)?.file != nil { return }
        become(Persona.spider)
    }

    func forget(_ name: String) {
        guard prefs.personas.count > 1, let gone = prefs.persona(named: name) else { return }
        let wasHere = prefs.persona.name == gone.name
        if wasHere { stopTrying(); actLoad?.cancel(); actLoad = nil; iconWindow.endPerformance() }
        prefs.forget(gone.name)
        gone.files.forEach(removePicture)
        if wasHere { isArriving = true; loadIcon() }
    }

    private func removePicture(_ name: String) { try? FileManager.default.removeItem(at: store.home.icon.appending(path: name)) }

    /// Gives a character a new picture for an occasion, or none, and throws the old one away.
    private func wear(_ file: String?, for pose: Pose, _ who: String, resting: Bool = false) {
        // Gone while the picture was being read.
        guard let before = prefs.persona(named: who) else { file.map(removePicture); return }
        var old: String?
        prefs.change(before.name) { old = $0.wear(file, for: pose, resting: resting) }
        if pose == .idle, before.name == prefs.persona.name { stopTrying(); loadIcon() }
        old.map(removePicture)
    }

    // MARK: Animations for occasions

    /// Plays the first of these that the user has made, or else the built-in reaction. `seconds` is for one that repeats for
    /// as long as something takes. When he has news, the gesture in his outfit takes precedence.
    func perform(_ poses: [Pose], else reaction: MascotLayer.Mood?, for seconds: Double? = nil, telling: Bool = false) {
        let outfit = telling ? gesture : nil
        guard outfit != nil || !poses.isEmpty else { return }
        if outfit != nil, iconWindow.icon.isHeld || !iconWindow.isVisible { return }
        wakeUp()
        let pose = outfit == nil ? poses.first { prefs.poses[$0.rawValue] != nil } : nil
        guard pose != nil || outfit != nil, prefs.motion != .never, !isCareful else {
            if let reaction, outfit == nil { iconWindow.icon.react(reaction) }
            return
        }
        let folder = store.home.icon, size = prefs.iconSize, scale = iconWindow.screen?.backingScaleFactor ?? 2
        let job = moveJob(pose), idle = prefs.iconFile.map { folder.appending(path: $0) }, cartoon = prefs.isCartoon
        let stance = pose?.isOneWay == true ? iconWindow.icon.screenStance : iconWindow.icon.stance
        let name = pose.flatMap { prefs.poses[$0.rawValue] }
        actLoad?.cancel()
        actLoad = Task { [weak self] in
            // Read when needed instead of kept in memory: these moments are rare.
            let act = await Task.detached(priority: .userInitiated) { () -> Act? in
                if let ready = job?.read() { return ready }
                if let outfit {
                    guard let drawings = try? await outfit.dress(stance, size: size, scale: scale, margin: IconWindow.margin, cartoon: cartoon, drawingsOnly: true) else { return nil }
                    return Act.gesture(drawings.frames, stance: stance)
                }
                guard let name else { return nil }
                return try? Act.load(folder.appending(path: name), pose: pose, size: size, scale: scale, takingOverFrom: stance, like: idle)
            }.value
            guard let self, !Task.isCancelled else { return }
            actLoad = nil
            if let outfit, outfit !== gesture || iconWindow.icon.isHeld || size != prefs.iconSize { return }
            if let job, act?.smooth == nil, job == moveJob(pose) { smoothing?.request(job) }
            guard prefs.motion != .never else { return }
            // The recording may have ended while its animation was being read.
            if pose == .listening, !voice.isRecording { return }
            if pose == .held, !isCarried { return }
            if pose == .doze, seconds == nil {
                guard act != nil else { vigil?.cancel(); return }    // a damaged picture is no better the next time
                if idleTime() < 5 { return }
                isDozing = true
            }
            if let act {
                let rounds = seconds.map { max(1, Int(($0 / max(act.frames.length, 0.1)).rounded())) } ?? pose?.rounds
                iconWindow.perform(act, rounds: act.isGesture ? 1 : rounds, swings: pose == .held)
            } else if let reaction, outfit == nil { iconWindow.icon.react(reaction) }
        }
    }

    /// Sets or, with nil, clears the animation for an occasion. Accepts sprite sheets, animations and single pictures.
    func usePose(_ pose: Pose, _ url: URL?) {
        if pose == .idle { useIcon(url); return }
        let who = prefs.persona.name, folder = store.home.icon
        guard let url else { wear(nil, for: pose, who); return }
        Task {
            switch await Self.importPicture(url, pose: pose, into: folder, background: .keep) {
            case .success(let name):
                wear(name, for: pose, who)
                guard who == prefs.persona.name else { return }
                if name.hasSuffix(Resting.mark), let festival = Festival.allCases.first(where: { $0.pose == pose }) { model.tryFestival(festival) }
                else { perform([pose], else: nil, for: pose.rounds == nil ? 2 : nil) }
            case .failure(let problem): say(SpeechNote(title: "I can’t use that one", text: problem.message, mood: .warn, lasts: 6))
            }
        }
    }

    /// Sheets that belong together, and whose they are.
    struct SheetSet: Sendable, Equatable { var name: String; var sheets: [Pose: URL]; var rests: [Pose: URL] = [:] }

    /// They are named after their occasions, the way they come from whoever made them. They can be in the folder itself, in
    /// "sheets" inside of it, or in one folder for each character.
    nonisolated static func sheetSets(in folder: URL, childrenOnly: Bool = false) -> [SheetSet] {
        func inside(_ folder: URL) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []).sorted { $0.path < $1.path } }
        func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        func set(_ folder: URL) -> SheetSet? {
            // "sheets" is not a name. The folder it is in has one.
            let owner = folder.lastPathComponent.lowercased() == "sheets" ? folder.deletingLastPathComponent() : folder
            for place in [folder, folder.appending(path: "sheets", directoryHint: .isDirectory)] {
                var set = SheetSet(name: owner.lastPathComponent, sheets: [:])
                for url in inside(place) where !isFolder(url) {
                    guard let (pose, resting) = Pose.sheet(url.deletingPathExtension().lastPathComponent) else { continue }
                    if resting { set.rests[pose] = set.rests[pose] ?? url } else { set.sheets[pose] = set.sheets[pose] ?? url }
                }
                if !set.sheets.isEmpty || !set.rests.isEmpty { return set }
            }
            return nil
        }
        if !childrenOnly, let own = set(folder) { return [own] }
        return inside(folder).filter(isFolder).prefix(40).compactMap(set)
    }

    /// Takes over a whole folder of sheets. With an "idle" among them it is somebody new, named after the folder. Without one, they
    /// are new moves for whoever is here.
    func learnMoves(in folder: URL) {
        learnMoves { Self.sheetSets(in: folder) }
    }

    private func learnMoves(_ collect: @escaping @Sendable () -> [SheetSet]) {
        let current = prefs.persona.name, home = store.home.icon
        guard !model.isDressing else { return }
        model.isDressing = true
        Task {
            defer { model.isDressing = false }
            let sets = await Task.detached { collect() }.value
            guard !sets.isEmpty else {
                say(SpeechNote(title: "I can’t find any moves in there", text: "The pictures have to be named after their occasion, such as speaking.png.", mood: .warn, lasts: 8))
                return
            }
            var refused: [String] = [], learned: [Pose] = [], arrived: [String] = [], who = current
            var preview: (who: String, pose: Pose)?
            for set in sets {
                let isKnown = prefs.persona(named: set.name) != nil
                func add(_ pose: Pose, _ url: URL) async -> String? {
                    switch await Self.importPicture(url, pose: pose, into: home, background: .keep) {
                    case .success(let file): return file
                    case .failure: refused.append(sets.count > 1 ? "\(set.name)/\(url.lastPathComponent)" : url.lastPathComponent); return nil
                    }
                }
                who = prefs.persona(named: set.name)?.name ?? current
                if let idle = set.sheets[.idle], let file = await add(.idle, idle) {
                    if isKnown { wear(file, for: .idle, who) } else {
                        who = set.name
                        prefs.add(Persona(name: who, file: file))
                    }
                    arrived.append(who)
                } else if set.sheets[.idle] != nil, !isKnown {
                    // Without a picture to stand there with, the others would end up with somebody else.
                    continue
                }
                for (pose, url) in (Array(set.sheets) + Array(set.rests)).sorted(by: { $0.key.rawValue < $1.key.rawValue }) where pose != .idle {
                    if let file = await add(pose, url) {
                        wear(file, for: pose, who)
                        learned.append(pose)
                        if file.hasSuffix(Resting.mark) { preview = (who, pose) }
                    }
                }
            }
            let trouble = refused.isEmpty ? "" : "These didn’t work: \(refused.prefix(6).joined(separator: ", "))\(refused.count > 6 ? " and \(refused.count - 6) more" : "")."
            if let last = arrived.last {
                become(last)
                let moves = learned.isEmpty ? "" : "\(learned.count) \(learned.count == 1 ? "move" : "moves") learned. "
                say(SpeechNote(title: arrived.count == 1 ? "\(last) is here" : "\(arrived.count) characters are here", text: (moves + trouble).trimmingCharacters(in: .whitespaces), mood: refused.isEmpty ? .good : .warn, lasts: 8))
            } else {
                say(SpeechNote(title: learned.isEmpty ? "I can’t use these" : learned.count == 1 ? "\(who) has a new move" : "\(who) has \(learned.count) new moves", text: trouble, mood: learned.isEmpty ? .warn : .good, lasts: 8))
                if preview == nil, who == prefs.persona.name, let first = learned.first(where: { $0.rounds != nil }) { perform([first], else: nil) }
            }
            if let preview, preview.who == prefs.persona.name {
                // Keep the count of new moves in the bubble.
                perform([preview.pose], else: nil)
                tryOutfit(preview.pose)
            }
        }
    }

    private func choosePose(_ pose: Pose) {
        choosePicture(prompt: "Use for “\(pose.title)”") { [weak self] in self?.usePose(pose, $0) }
    }

    /// Copies a picture into Verso's folder, cutting it into frames if it is a sprite sheet. Proves that it can be shown
    /// before anything old is replaced. Returns the name of the new file.
    nonisolated static func importPicture(_ url: URL, pose: Pose, into folder: URL, background: IconBackground) async -> Result<String, CheckProblem> {
        await Task.detached(priority: .userInitiated) {
            do {
                let target: URL
                if let converted = try SpriteSheet.convert(url, into: folder, pose: pose) { target = converted } else {
                    target = folder.appending(path: "\(pose.rawValue)-\(UUID().uuidString.prefix(8)).\(url.pathExtension.lowercased())")
                    try FileManager.default.copyItem(at: url, to: target)
                }
                do {
                    // One that is meant for resting must not take the place of a celebration.
                    if !Resting.applies(to: target), let (day, isForRest) = Pose.sheet(url.deletingPathExtension().lastPathComponent), day == pose, isForRest {
                        throw CheckProblem("Its first three pictures have to be the same drawing, and only the eyelids may change.")
                    }
                    _ = try IconLoader.load(target, size: 76, scale: 2, background: background)
                } catch {
                    try? FileManager.default.removeItem(at: target)
                    throw error
                }
                return .success(target.lastPathComponent)
            } catch { return .failure(error as? CheckProblem ?? CheckProblem((error as? IconProblem)?.message ?? error.localizedDescription)) }
        }.value
    }

    private func chooseIcon() { choosePicture(prompt: "Use as icon") { [weak self] in self?.useIcon($0) } }

    /// A project that T3 Code can be asked about.
    private func chooseFolder() {
        let picker = NSOpenPanel()
        (picker.canChooseFiles, picker.canChooseDirectories) = (false, true)
        picker.message = "Choose the folder of a project that you have in T3 Code."
        if !model.ask.folder.isEmpty { picker.directoryURL = URL(filePath: model.ask.folder).deletingLastPathComponent() }
        choose(with: picker, prompt: "Choose") { [weak self] in self?.model.ask.folder = $0.path }
    }

    private func choosePicture(prompt: String, use: @escaping (URL) -> Void) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image, .pdf]
        choose(with: picker, prompt: prompt, use: use)
    }

    private func choose(with picker: NSOpenPanel, prompt: String, use: @escaping (URL) -> Void) {
        picker.prompt = prompt
        NSApp.activate()
        model.isChoosing = true
        picker.begin { [weak self] response in
            self?.model.isChoosing = false
            if response == .OK, let url = picker.url { use(url) }
        }
        picker.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ shortcut: Shortcut.Action? = nil, _ action: @escaping @MainActor () -> Void) {
            // The key is shown as a reminder only. The shortcut itself is registered with the system.
            let keys = shortcut.flatMap { prefs.shortcuts[$0.rawValue]?.label }
            menu.addItem(MenuAction.item(title, keys: keys, action))
        }
        model.pins?.add(to: menu, model: model)
        add("Write something down", .capture) { [weak self] in self?.showCapture() }
        add(voice.isRecording ? "Stop recording" : "Record a voice note", .voice) { [weak self] in self?.toggleVoice() }
        if model.ask.isAvailable { add("Ask an assistant", .ask) { [weak self] in self?.showCapture(.ask) } }
        for forge in Forge.allCases {
            if let server = model.pinServer(for: forge) { add(forge.menuTitle + "…") { [weak self] in self?.showPanel(.watch); self?.model.pickPipeline(server) } }
        }
        menu.addItem(.separator())
        for tab in model.tabs { add(tab.title) { [weak self] in self?.showPanel(tab) } }
        menu.addItem(.separator())
        add("Wrap up the day") { [weak self] in self?.wrapUp() }
        let who = NSMenuItem(title: "Character", action: nil, keyEquivalent: ""), names = NSMenu()
        func list(_ name: String, isHere: Bool = false, _ action: @escaping @MainActor () -> Void) { let item = MenuAction.item(name, keys: nil, action); item.state = isHere ? .on : .off; names.addItem(item) }
        for persona in prefs.personas { list(persona.name, isHere: persona.name == prefs.persona.name) { [weak self] in self?.pick(persona.name) } }
        for guest in model.localGuests { list(guest.name) { [weak self] in self?.pick(guest.name) } }
        // By the time somebody is chosen, it is known whether there are newer pictures.
        if !isCareful { Task { await model.findLocalCharacters() } }
        if prefs.persona(named: Persona.spider) == nil { list(Persona.spider) { [weak self] in self?.chooseSpider() } }
        who.submenu = names
        menu.addItem(who)
        if let profile = model.calendars.menuItem(cares: model.hasTimedWatches) { menu.addItem(profile) }
        add("Change icon…") { [weak self] in self?.chooseIcon() }
        add("Back to the corner") { [weak self] in self?.prefs.place = nil; self?.closePanel(); self?.placeIcon(slides: true) }
        add("Hide for an hour") { [weak self] in self?.hide(for: .seconds(3600)) }
        add("Settings…") { [weak self] in self?.showPanel(settings: true) }
        menu.addItem(.separator())
        add("Quit Verso") { NSApp.terminate(nil) }
        return menu
    }

    private func putWindowsAway() {
        if !isStopped, capture?.isOpen == true { model.saveDrafts() }
        for window in [panel, capture, pill, welcome, leavingSetup] { window?.orderOut(nil) }
    }

    private func hide(for time: Duration) {
        closePanel()
        closeCapture()
        clearScenery()
        lockScreen.hide()
        iconWindow.orderOut(nil)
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

    private func area(for window: NSWindow) -> CGRect { (iconWindow.screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900) }

    func togglePanel() { panel?.isOpen == true ? closePanel() : showPanel() }

    func showPanel(_ tab: AppModel.Tab? = nil, settings: Bool = false) {
        if let tab { model.show(tab) }
        if settings { model.isSearching = false; model.showsSettings = true }
        if tab == nil || tab == .watch, !settings { turnToNews(isFree: tab == nil) }
        model.now = .now
        model.isOpen = true
        applyLook()
        // Not repeated after the panel closes, when it would be old news. The rest waits until then.
        notes.removeAll { $0.lasts != nil && ($0.alerts.isEmpty || $0.isSaid) && !isHeldBack($0) }
        for i in notes.indices { notes[i].isAside = true }
        if let capture, capture.isOpen { model.saveDrafts(); capture.leave() }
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
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { if let self, !self.model.isPinned, !self.model.isChoosing { self.closePanel() } }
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
        Placement.frame(size: prefs.panelSize ?? Preferences.usualPanel, beside: iconWindow.anchor, in: area(for: iconWindow))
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

    /// Opens where something is waiting to be read.
    private func turnToNews(isFree: Bool) {
        guard model.alerts.contains(where: { !$0.seen }) else { return }
        if isFree { model.tab = .watch }
        model.watchPage = .alerts
    }

    func preparePanel() {
        guard panel == nil, !isStopped, !iconWindow.icon.isHeld else { return }
        turnToNews(isFree: true)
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
        resizeWatch = NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated { if let self, let window { self.prefs.panelSize = window.frame.size } }
        }
        return window
    }

    /// Escape steps back one level at a time, and only through what is on screen.
    private func escape() {
        if model.showsSettings { model.showsSettings = false }
        else if model.isSearching { model.isSearching = false }
        else if model.tab == .tasks, model.openIssue != nil { model.flush(); model.openIssue = nil }
        else if model.tab == .reminders, model.openReminder != nil { model.flush(); model.openReminder = nil }
        else if model.tab == .watch, model.pins?.picking != nil { model.pins?.picking = nil }
        else if model.tab == .watch, model.editingWatch != nil { model.cancelWatch() }
        else if model.tab == .ask, model.ask.open != nil { model.ask.show(nil) }
        else { closePanel() }
    }

    func closePanel() {
        guard let panel, panel.isOpen else { return }
        model.flush()
        if !isStopped { model.saveDrafts() }
        prefs.flush()
        model.isOpen = false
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

    func toggleCapture(_ kind: AppModel.CaptureKind = .idea) { capture?.isOpen == true ? closeCapture() : showCapture(kind) }

    private func closeCapture() {
        guard let capture, capture.isOpen else { return }
        // Not when they have gone on somewhere else and left it open.
        resumesTyping = resumesTyping && capture.isKeyWindow
        model.saveDrafts()
        capture.leave()
        updatePill()
        // Something may have been waiting for its place.
        showNote()
        resumeTyping()
    }

    func showCapture(_ kind: AppModel.CaptureKind = .idea) {
        closePanel()
        makeWay(briefly: true)
        model.now = .now
        applyLook()
        model.lookAround()
        // Starts as an idea, unless something half-written is waiting to be finished.
        if model.captureDraft.isEmpty || !model.captureKinds.contains(model.captureKind) { model.captureKind = model.captureKinds.contains(kind) ? kind : .idea }
        let window = capture ?? {
            let window = FloatingPanel(size: CGSize(width: 440, height: 130))
            window.onCancel = { [weak self] in self?.closeCapture() }
            window.onTab = { [weak self] step in
                guard let self else { return }
                let all = model.captureKinds, index = all.firstIndex(of: model.captureKind) ?? 0
                model.captureKind = all[(index + step + all.count) % all.count]
            }
            return window
        }()
        capture = window
        window.fill(with: ClickThroughHost(rootView: CaptureView(model: model, close: { [weak self] in self?.closeCapture() }, resized: { [weak self] in
            // Grows upwards as lines and the preview are added, so it never slides over the icon.
            if let self, let capture, capture.isOpen { fit(capture) }
        })), corner: 16)
        fit(window)
        updatePill()
        giveKeyboard(window)
    }

    func toggleVoice() {
        voice.toggle()
        updatePill()
    }

    /// Shows the recorder next to the icon while the panel is closed.
    private func updatePill() {
        guard voice.state != .idle, panel?.isOpen != true, capture?.isOpen != true, iconWindow.isVisible, !iconWindow.icon.isHeld else {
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
        window.appear(at: Placement.frame(size: size, beside: iconWindow.anchor, in: area(for: iconWindow)), outOf: iconWindow.figure, accent: model.accent)
    }

    // MARK: Speaking

    func say(_ note: SpeechNote) {
        // The setup has a line of its own for what needs no answer. What went well can be seen in it.
        if isSettingUp, note.alerts.isEmpty, note.choices.isEmpty, !note.isUrgent { model.remark = note.mood == .good ? nil : note; return }
        if note.lasts != nil, note.alerts.isEmpty {
            // A passing remark is about this moment. It goes first, briefly, and what needs an answer returns after it.
            notes.removeAll { $0.lasts != nil && $0.alerts.isEmpty }
            notes.insert(note, at: 0)
        } else { notes.append(note) }
        showNote()
    }

    private func showNote() {
        if notes.contains(where: isGone) { notes.removeAll(where: isGone) }
        let isCovered = panel?.isOpen == true, isFree = capture?.isOpen != true && pill?.isOpen != true && iconWindow.isVisible && !iconWindow.icon.isHeld
        // While somebody is setting up, only what is about right now goes first. The rest is said afterwards.
        let open = open, next = open.first { isSettingUp ? $0.isUrgent : !isCovered || !$0.isAside }
        showWelcome(isSettingUp && isFree && next == nil)
        guard let note = next, isFree else { hideBubble(); return }
        model.notesWaiting = open.count - 1
        let window = bubble ?? SpeechWindow(), isAnother = showing != note
        bubble = window
        if window.isVisible, let showing, showing == note, showing.title == note.title, showing.text == note.text, showing.details == note.details { fitBubble(); return }
        noteTimer?.cancel()
        returnWatch?.cancel()
        showing = note
        let isSpoken = !note.isSaid && !Motion.isReduced
        if let i = notes.firstIndex(of: note) { notes[i].isSaid = true }
        let host = ClickThroughHost(rootView: SpeechBubble(note: note, model: model, isSpoken: isSpoken, close: { [weak self] in self?.dismiss(note) }, clearAll: { [weak self] in self?.dismissAll() },
                                                           dragged: { [weak self] in self?.bubbleDragged(note, isOver: $0) },
                                                           showAll: { [weak self] in self?.dismiss(note); self?.showPanel(.tasks) },
                                                           resized: { [weak self] in self?.fitBubble() }))
        // The next one pops up while the last one is still on its way out.
        if isAnother, !Motion.isReduced { window.part(thrown: push) }
        push = nil
        window.say(host, accent: model.accent, tint: note.tint.map { NSColor($0) }, symbol: note.symbol, isNew: isSpoken, speaker: iconWindow.figure, in: area(for: iconWindow), avoiding: isCovered ? panel?.home : nil)
        if isSpoken { speak(for: note.speakingTime) }
        // Somebody who dresses up for the day needs no scenery.
        if let festival = note.festival, prefs.poses[festival.pose.rawValue] == nil { decorate(festival) }
        if let lasts = note.lasts {
            noteTimer = Task { [weak self] in try? await Task.sleep(for: .seconds(lasts + (isSpoken ? note.speakingTime : 0))); if !Task.isCancelled { self?.pass(note) } }
        }
    }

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
        guard isHere(), idleTime() < 45 else { waitForSomebody(); return }
        note.alerts.forEach(store.markAlertSeen)
        dismiss(note)
    }

    /// Looks now and then whether the Mac is in use again, however that happens. Much more rarely while it is locked.
    private func waitForSomebody() {
        returnWatch?.cancel()
        returnWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let isLocked = !isHere()
                if !isLocked, idleTime() < 45 { somebodyIsBack(); return }
                try? await Task.sleep(for: patience * (isLocked ? 6 : 1), tolerance: patience / 2)
            }
        }
    }

    private func somebodyIsBack() {
        returnWatch = nil
        guard showing?.lasts != nil else { return }
        // Its time starts again.
        showing = nil
        showNote()
    }

    private func fitBubble() {
        guard let bubble, bubble.isVisible else { return }
        bubble.fit(speaker: iconWindow.figure, in: area(for: iconWindow), avoiding: panel?.isOpen == true ? panel?.home : nil)
    }

    private func hideBubble() {
        noteTimer?.cancel()
        returnWatch?.cancel()
        // One that only makes way for something else comes back as it is.
        let isOver = !notes.contains { $0.id == showing?.id }, push = push
        (showing, self.push) = (nil, nil)
        guard let bubble, bubble.isVisible else { return }
        if isOver { bubble.part(thrown: push) } else { bubble.leave() }
        // Its picture is still fading away. After that, what it takes up is given back.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if let bubble = self?.bubble, !bubble.isVisible { bubble.balloon.fill(with: nil) }
        }
    }

    /// How fast the dialog on screen is being thrown away, and where to.
    private var push: CGVector?
    private var speakingUntil = Date.distantPast
    private var isCarried = false

    func bubbleDragged(_ note: SpeechNote, isOver: Bool, hand: CGPoint = NSEvent.mouseLocation, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let bubble, bubble.isVisible else { return }
        guard isOver else { bubble.drag(to: hand, at: now); return }
        guard let push = bubble.letGo(at: now) else { return }
        self.push = push
        dismiss(note)
    }

    /// Moves the icon as if it were saying this. An animation made for the occasion goes first and does its own thing.
    private func speak(for seconds: Double) {
        let isBusy = gesture != nil || iconWindow.isPerforming || actLoad != nil
        speakingUntil = .now.addingTimeInterval(seconds)
        if !isBusy, prefs.poses[Pose.paint.rawValue] != nil { perform([.paint], else: nil); return }
        if !isBusy, prefs.poses[Pose.speaking.rawValue] != nil { perform([.speaking], else: nil, for: seconds) } else { iconWindow.speak(for: seconds) }
    }

    func dismiss(_ note: SpeechNote) {
        model.calendars.settle(notes.first { $0.id == note.id }?.mentions ?? [])
        notes.removeAll { $0.id == note.id }
        showNote()
    }

    /// Everything that is waiting to be said goes at once. It all stays in its list: a reminder isn't ticked off by this, and what an
    /// assistant has answered still counts as new. What belongs to the other part of the day isn't mentioned, and comes when it is time.
    func dismissAll() {
        let all = open, gone = Set(all.map(\.id))
        model.calendars.settle(all.flatMap(\.mentions))
        all.flatMap(\.alerts).forEach(store.markAlertSeen)
        notes.removeAll { gone.contains($0.id) }
        showNote()
    }

    /// True when alerts have to come from the icon itself: because that was chosen, or because macOS doesn't show them.
    private var speaksUp: Bool { prefs.usesBubble || permission != true }

    func note(for alert: Alert) -> SpeechNote {
        var choices: [SpeechNote.Choice] = []
        let id = UUID(), mine = alert.waiting(.mine), others = alert.waiting(.unclear)
        if !mine.isEmpty { choices.append(.init(title: mine.count == 1 ? "Add my to-do" : "Add my \(mine.count) to-dos", isMain: true, closes: false) { [weak self] in self?.takeOn(mine, from: alert, id) }) }
        else if !others.isEmpty { choices.append(.init(title: "Pick to-dos", isMain: true) { [weak self] in self?.showPanel(.watch) }) }
        if let place = alert.link.flatMap(AppModel.destination) { choices.append(.init(title: place.isFileURL ? "Show in Finder" : "Open", isMain: choices.isEmpty) { [weak self] in self?.model.open(alert); self?.store.markAlertSeen(alert.id) }) }
        if choices.count < 2 || !mine.isEmpty { choices.append(.init(title: "Details", isMain: choices.isEmpty) { [weak self] in self?.showPanel(.watch) }) }
        let steps = mine.map { Detail("You", alert.todos[$0].text) } + (mine.isEmpty && !others.isEmpty ? [Detail("To-dos", "\(others.count), but it isn’t clear for whom")] : [])
        return SpeechNote(id: id, title: alert.title, text: alert.body, details: steps + alert.details.filter { !alert.body.contains($0.value) },
                          mood: alert.level == .warning ? .late : alert.level == .good ? .good : nil, choices: choices,
                          lasts: lasts(alert), alerts: [alert.id], sign: alert.level == .info ? Pose.candidates(for: alert, source: store.watches.first { $0.id == alert.watchID }?.source).first?.symbol : nil)
    }

    /// The user's to-dos from a meeting go on the board. The bubble only goes once they are there.
    private func takeOn(_ picks: [Int], from alert: Alert, _ note: UUID) {
        guard let tasks = model.addTasks(from: alert, picks) else { return }    // what went wrong has been said
        store.markAlertSeen(alert.id)
        notes.removeAll { $0.id == note }
        guard !tasks.isEmpty else { return showNote() }    // they are there already
        say(SpeechNote(title: tasks.count == 1 ? "It’s on your board" : "They’re on your board", text: model.project?.name ?? "", mood: .good,
                       choices: [.init(title: "Undo") { [store] in store.takeBack(tasks, from: alert.id) }], lasts: 6))
    }

    // MARK: What is still to be said

    /// Notes about an alert or a reminder outlive the app: whatever has not been answered comes back after a restart.
    private func rememberNotes() {
        guard remembersNotes, !isStopped else { return }
        prefs.unanswered = notes.flatMap { note in
            note.alerts.map { Preferences.Unanswered(alert: $0) }
                + note.reminders.map { Preferences.Unanswered(reminder: $0.id, rang: ($0.snoozedUntil ?? $0.due?.date(calendar: store.calendar)).map { Due($0, hasTime: true, calendar: store.calendar).text }) }
        }
    }

    private func restoreNotes() {
        let left = prefs.unanswered
        let alerts = left.compactMap { entry in store.alerts.first { $0.id == entry.alert && !$0.seen } }
        let reminders = left.compactMap { entry in store.reminders.first { $0.id == entry.reminder && !isOver($0.id, entry.rang ?? "") } }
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
        let mail = alerts.filter(model.isMail), others = alerts.filter { !model.isMail($0) }
        if others.count > 3 { say(summary(of: others)) } else { others.forEach { say(note(for: $0)) } }
        mail.forEach { say(note(for: $0)) }
    }

    private func summary(of alerts: [Alert]) -> SpeechNote {
        SpeechNote(title: "\(alerts.count) things happened", text: alerts.prefix(4).map(\.title).joined(separator: "\n"), mood: alerts.contains { $0.level == .warning } ? .late : nil, choices: [.init(title: "Show me", isMain: true) { [weak self] in self?.showPanel(.watch) }],
                   lasts: alerts.allSatisfy { $0.level == .good } ? Self.goodNewsLasts : nil, alerts: alerts.map(\.id))
    }

    func announce(_ all: [Alert]) {
        defer { all.forEach { tellPhone(.init(alert: $0.id)) } }
        if isLeaving { notes += all.map(note(for:)); return }
        // Without a word, until it is their turn. Hardly anything looks for these before that.
        all.filter(model.isHeldBack).forEach { say(note(for: $0)) }
        let alerts = all.filter { !model.isHeldBack($0) }
        guard !alerts.isEmpty else { return }
        // The first alert can come from a script, before anything on screen had a reason to ask.
        if knowsPermission, permission == nil { askToNotify() }
        // The one that matters most sets the mood when several arrive together.
        let main = alerts.first { $0.level == .warning } ?? alerts[0]
        let source = main.watchID.flatMap { id in store.watches.first { $0.id == id }?.source }
        perform(Pose.candidates(for: main, source: source), else: alerts.allSatisfy { $0.level == .good } ? .happy : .alert, telling: main.level != .warning)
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
        let candidates = events.map { event -> [Pose] in
            switch event.type {
            case .task: let task = model.parser.issue(event.title); return Pose.candidates(adding: task.kind, task.priority)
            case .remind: return [.noted]
            case .connect: return [.guarding]
            case .idea, .notify: return [.idea]
            }
        }
        for event in events where event.type == .connect {
            let title = event.title.lowercased()
            if title.hasPrefix("wispr") { connectWispr() }
            else if title.hasPrefix("github") { Task { await connectGitHub() } }
            else { Task { await connectGitLab() } }
        }
        if let biggest = candidates.max(by: { $0.count < $1.count }) { perform(biggest, else: .happy) }
    }

    func connectGitLab(_ signIns: [GitLabTool.SignIn]? = nil) async {
        let known = if let signIns { signIns } else { await model.glab.signIns() }
        connect(.gitlab, known.map { ($0.server, $0.token) })
    }

    func connectGitHub() async {
        connect(.github, await model.gh.signIns().map { ($0.server, $0.token) })
    }

    /// The token goes from the command line tool straight into the Keychain.
    private func connect(_ forge: Forge, _ known: [(server: String, token: String)]) {
        guard !known.isEmpty else {
            say(SpeechNote(title: "I can’t find your \(forge.name) sign-in", text: "Sign in with \(forge.tool) auth login, or add \(forge.name) with a token of your own under Watch.", mood: .warn))
            return
        }
        let servers = known.filter { model.watch(forge, server: $0.server, token: $0.token) }.map(\.server)
        guard let first = servers.first else { return }    // whatever went wrong has been said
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
                       }], lasts: 12))
    }

    /// Watches the notes that Wispr Flow makes of meetings, if it is here.
    func connectWispr() {
        guard Wispr.isInstalled(in: engine.checker.wispr) else {
            say(SpeechNote(title: "I can’t find Wispr Flow", text: "Its notes would have to be on this Mac.", mood: .warn))
            return
        }
        guard model.watchMeetings() else { return }    // whatever went wrong has been said
        say(SpeechNote(title: "Wispr Flow is connected", text: "I’ll tell you when the notes of a meeting are ready, and put your to-dos on your board if you like.", mood: .good, lasts: 10))
    }

    /// macOS turned a notification down after all, for example because it was switched off a moment ago.
    private func refused(_ note: SpeechNote) {
        say(note)
        Task { await refreshPermission() }
    }

    private func chime(_ name: String) { if prefs.hasSound, !isTest { NSSound(named: name)?.play() } }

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
        let (title, text) = news(answer, in: chat, longest: 260)
        var note = SpeechNote(title: title, text: text, mood: answer.state == .done ? nil : .warn, lasts: answer.state == .done ? 20 : answer.state == .asks ? 30 : 15, answer: answer.id)
        note.choices = [.init(title: "Show", isMain: true) { [weak self] in self?.model.ask.show(chat.id); self?.showPanel(.ask) }]
        if answer.state == .done { note.choices.append(.init(title: "Copy") { [weak self] in self?.model.copy(answer.body) }) }
        perform([], else: nil, telling: true)
        say(note)
        tellPhone(.init(answer: answer.id))
        chime("Pop")
    }

    // MARK: Reminders

    /// Hands the coming reminders to macOS and sets the one timer that updates what is on screen.
    func planReminders(rebuild: Bool = false) {
        model.now = .now
        let rings = ReminderPlan.rings(for: store.reminders, now: .now, calendar: store.calendar)
        // Until macOS has said whether it shows notifications, what is already booked stays as it is.
        if knowsPermission {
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
            return shorter
        }
        if notes.map(\.reminders.count) != before.map(\.reminders.count) { showNote() }
        var next = min(ReminderPlan.nextChange(for: store.reminders, issues: store.issues, now: .now, calendar: store.calendar), rings.first?.date ?? .distantFuture)
        // One that came due a moment ago, just before its timer. The new timer must not skip it.
        if let due = ReminderPlan.rings(for: store.reminders, now: min(lastLook, .now), calendar: store.calendar, limit: 1).first, due.date <= .now { next = .now }
        if prefs.wrapsUp { next = min(next, WrapUp.next(after: .now, minutes: prefs.wrapUpMinutes, handled: prefs.wrappedUpDay, snoozedUntil: wrapUpSnooze, calendar: store.calendar)) }
        next = min(next, model.calendars.next(showing: notes.flatMap(\.mentions)), model.nextTurn)
        ringTimer?.invalidate()
        let timer = Timer(fire: next.addingTimeInterval(0.2), interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.lookAtClock() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        ringTimer = timer
    }

    /// Whether a ring is about something that has been dealt with since: ticked off, moved, snoozed or deleted.
    func isOver(_ id: Int, _ rang: String) -> Bool {
        guard let reminder = store.reminders.first(where: { $0.id == id }) else { return true }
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
        return SpeechNote(title: reminder.title, text: reminder.notes, choices: [
            .init(title: "Done", isMain: true, closes: false) { [weak self] in self?.model.finish(reminder) },
            .init(title: "10 minutes", closes: false) { [weak self] in self?.model.snooze(reminder, .tenMinutes) },
            .init(title: "1 hour", closes: false) { [weak self] in self?.model.snooze(reminder, .hour) },
        ], reminders: reminders)
    }

    /// Reacts to reminders that came due since the last look.
    func lookAtClock(now: Date = .now) {
        // The same plan macOS gets, so a repeating reminder rings again even when the last time was never answered.
        let rung = ReminderPlan.rings(for: store.reminders, now: min(lastLook, now), calendar: store.calendar, limit: .max).filter { $0.date <= now }
        let due = store.reminders.filter { reminder in rung.contains { $0.reminderID == reminder.id } }
        // macOS shows them, except when it can't, or when there were more than it takes on.
        let shown = speaksUp ? [] : Set(rung.filter(notifier.hasBooked).map(\.reminderID))
        lastLook = now
        if !due.isEmpty { prefs.announcedUntil = now }
        // Yesterday's question does not carry over into a new day.
        if notes.contains(where: \.isWrapUp), prefs.wrappedUpDay != WrapUp.day(now, store.calendar) { notes.removeAll { $0.isWrapUp }; showNote() }
        if prefs.wrapsUp, isHere(), WrapUp.isTime(now: now, minutes: prefs.wrapUpMinutes, handled: prefs.wrappedUpDay, snoozedUntil: wrapUpSnooze, calendar: store.calendar) {
            wrapUpSnooze = nil
            // Already done for today: nothing to ask.
            if model.openToday(at: now).isEmpty { prefs.wrappedUpDay = WrapUp.day(now, store.calendar) } else { wrapUp(now: now) }
        }
        lookAtCalendars()
        // What was private during work can go to the iPhone after it.
        phone.lookSoon()
        planReminders()
        // Mail may have its turn now, or have had it.
        if notes.contains(where: { !$0.alerts.isEmpty }) { showNote() }
        guard !due.isEmpty else { return }
        defer { rung.forEach { tellPhone(.init(reminder: $0.reminderID, rang: $0.rang)) } }
        perform([.reminder], else: .alert, telling: true)
        // A crash right after saying one can make it come up twice.
        let unsaid = due.filter { reminder in !shown.contains(reminder.id) && !notes.contains { $0.reminders.contains { $0.id == reminder.id && $0.due == reminder.due } } }
        guard !unsaid.isEmpty else { return }
        if unsaid.count > 3 { say(ringing(unsaid)) } else { unsaid.forEach { say(ringing([$0])) } }
        chime("Glass")
    }

    /// Asks whether everything is closed out, with the open items ready to tick.
    func wrapUp(now: Date = .now) {
        prefs.wrappedUpDay = WrapUp.day(now, store.calendar)
        model.now = now
        notes.removeAll { $0.isWrapUp }
        if panel?.isOpen == true { closePanel() }
        let isClear = model.openToday(at: now).isEmpty
        var note = SpeechNote(title: isClear ? "Nothing left open" : "Logging out?", text: isClear ? "" : "Check and close out your tasks before leaving.", lasts: isClear ? 4 : nil, isWrapUp: true)
        if !isClear {
            note.choices = [
                .init(title: "I’m done for today", isMain: true) {},
                .init(title: "In 15 minutes") { [weak self] in
                    guard let self else { return }
                    wrapUpSnooze = Date.now.addingTimeInterval(15 * 60)
                    planReminders()
                },
            ]
        }
        // In front of anything else that is waiting: this one is about right now.
        notes.insert(note, at: 0)
        perform([.leaving], else: .alert, telling: true)
        showNote()
        chime("Pop")
    }

    /// Says what the calendars have for this moment, and takes back what isn't for it: what is over or deleted, and what is personal
    /// once work has started. Unless somebody has closed it, that comes again when its time does.
    private func lookAtCalendars() {
        guard !isStopped else { return }
        let desk = model.calendars, (kept, new) = desk.update(notes.map(\.mentions)), before = notes
        notes = zip(notes, kept).compactMap { note, left in
            guard left != note.mentions else { return note }    // also everything that isn't from a calendar
            guard !left.isEmpty else { return nil }
            // Still the same note, only in other words. It is not said all over again.
            var other = desk.note(about: left)
            (other.id, other.isAside, other.isSaid) = (note.id, note.isAside, note.isSaid)
            return other
        }
        if notes.map(\.mentions) != before.map(\.mentions) { showNote() }
        guard !new.isEmpty else { return }
        defer { for mention in new { tellPhone(.init(mention: mention.keys.min())) } }
        perform([.reminder], else: new.allSatisfy(\.kind.isHappy) ? .happy : .alert, telling: true)
        let said = Mention.bundles(new).map(desk.note)
        // What is about to start goes in front of anything else that is waiting. A birthday can wait its turn.
        notes = said.filter { $0.mentions[0].start != nil } + notes + said.filter { $0.mentions[0].start == nil }
        showNote()
        chime("Glass")
    }

    func respond(to response: NotificationResponse) {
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
            if let alert = store.alerts.first(where: { $0.id == id }), alert.link != nil { model.open(alert); store.markAlertSeen(id) } else { showPanel(.watch) }
        case .openAlerts: showPanel(.watch)
        }
    }

    // MARK: Nobody around

    private var isDozing = false
    private var vigil: Task<Void, Never>?
    private static let nodsOffAfter = 300.0

    /// Nods off after five minutes in which nobody has touched the Mac, if there is an animation for that. It looks as rarely as it
    /// can: the next time is when those minutes could be over at the earliest.
    private func keepVigil() {
        vigil?.cancel()
        wakeUp()
        guard prefs.poses[Pose.doze.rawValue] != nil, prefs.motion != .never else { return }
        vigil = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let idle = idleTime(), isAlone = idle >= Self.nodsOffAfter && isHere()
                if isDozing, !isAlone { wakeUp() }
                else if !isDozing, isAlone, actLoad == nil, !iconWindow.isPerforming, !voice.isRecording, open.isEmpty, panel?.isOpen != true, motion?.isMoving ?? true { perform([.doze], else: nil) }
                // Somebody who comes back should not have to wait for him.
                let wait = isDozing || actLoad != nil ? 2 : idle < Self.nodsOffAfter ? max(Self.nodsOffAfter - idle, 5) : 60
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 10))
            }
        }
    }

    private func wakeUp() {
        guard isDozing else { return }
        isDozing = false
        iconWindow.endPerformance()
    }

    // MARK: Coming back

    /// When the screen was locked.
    var leftAt: Date?

    /// Glad to see somebody again after a while. Only with an animation for it, and when there is nothing more important to say.
    func welcomeBack(now: Date = .now) {
        defer { leftAt = nil }
        guard let leftAt, now.timeIntervalSince(leftAt) > 30 * 60, open.isEmpty, panel?.isOpen != true, !voice.isRecording else { return }
        perform([.hello], else: nil)
    }

    // MARK: Special days

    private(set) var scenery: SceneryWindow?

    /// Dresses for what is coming, and greets a special day, once, as soon as somebody is there.
    func celebrate(now: Date = .now) {
        outfitDate = now
        refreshOutfit()
        let day = WrapUp.day(now, store.calendar)
        guard prefs.celebrates, prefs.celebratedDay != day, !isStopped, !isCareful, welcome == nil, let festival = Festival.on(day, but: prefs.skippedDays), isHere() else { return }
        prefs.celebratedDay = day
        show(festival, on: day)
        chime("Glass")
    }

    /// What he has to say about it, his own animation for it if there is one, and everything around him.
    func show(_ festival: Festival, on day: String) {
        let (title, text) = festival.greeting(on: day, but: prefs.skippedDays.subtracting([festival.rawValue]))
        perform([festival.pose], else: .happy)
        say(SpeechNote(title: title, text: text, lasts: 3, festival: festival))
    }

    private func decorate(_ festival: Festival) {
        guard prefs.motion != .never, !Motion.isReduced, iconWindow.isVisible, !iconWindow.icon.isHeld else { return }
        clearScenery()
        let window = SceneryWindow(festival, around: iconWindow.figure, in: (iconWindow.screen ?? NSScreen.main)?.frame ?? iconWindow.frame)
        scenery = window
        window.begin { [weak self, weak window] in if self?.scenery === window { self?.scenery = nil } }
    }

    private func clearScenery() {
        scenery?.vanish()
        scenery = nil
    }

    // MARK: Permission

    func refreshPermission() async {
        let answer = await notifier.isAllowed()
        guard !knowsPermission || answer != permission else { return }
        (permission, knowsPermission) = (answer, true)
        // Nobody is told off for something they were never asked.
        model.canNotify = answer != false
        planReminders()
    }

    /// Asks the first time something needs it, when the reason is obvious. At most once per start, whatever the answer.
    private func askToNotify() {
        guard !prefs.usesBubble, !isAsking, !hasAsked else { return }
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
