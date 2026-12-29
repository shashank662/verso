import AppKit
import VersoCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Wardrobe {
    private unowned let controller: Controller
    private let iconWindow: IconWindow
    private let prefs: Preferences
    private let model: AppModel
    private let store: Store
    let pictures: CharacterImports
    private var sampling: Task<Void, Never>?

    private var iconLoad: Task<Void, Never>?
    /// The character before is still on the way out. The next one waits for that.
    private var farewell: Task<Void, Never>?
    private var outfitDate: Date
    private var outfitPose: Pose?
    private var trying: (pose: Pose, day: String)?
    private var tryOn: Task<Void, Never>?
    var tryOnTime = Duration.seconds(8)
    private var fitting: Outfit.Fitting?
    var smoothing: Smoothing?
    private var restingJob: SmoothJob?
    private var actLoad: Task<Void, Never>?
    private var shownFile: String?
    /// The colour found in the user's icon.
    private(set) var iconAccent: Accent?

    init(_ controller: Controller, pictures: CharacterImports, smoothing: Smoothing?, outfitDate: Date) {
        self.smoothing = smoothing
        self.outfitDate = outfitDate
        self.controller = controller
        iconWindow = controller.iconWindow
        prefs = controller.prefs
        model = controller.model
        store = controller.store
        self.pictures = pictures
    }

    func start() {
        sampling = Task { [pictures] in await pictures.sampleOldPictures() }
        pictures.finishRemovals()
    }

    func stopImports() {
        pictures.cancel()
        sampling?.cancel()
    }

    func stopAnimations() {
        smoothing?.stop()
        stopTrying()
        actLoad?.cancel()
    }

    func stopLoading() {
        farewell?.cancel()
        iconLoad?.cancel()
    }

    func endAct() {
        actLoad?.cancel(); actLoad = nil
    }

    func endFitting() {
        if trying != nil { endAct(); iconWindow.endPerformance() }
    }

    func prepareToCarry() {
        if isChangingOver || prefs.poses[Pose.held.rawValue] != nil { farewell?.cancel(); iconWindow.endPerformance() }
    }

    func dress(on date: Date) {
        outfitDate = date
    }

    var isShowingSelection: Bool { shownFile == prefs.iconFile }
    var hasPicture: Bool { shownFile != nil }
    var hasGesture: Bool { gesture != nil }
    var isLoadingAct: Bool { actLoad != nil }
    var isBusy: Bool { gesture != nil || iconWindow.isPerforming || actLoad != nil || isChangingOver }
    var iconLoadTask: Task<Void, Never>? { iconLoad }

    private var season: Pose? {
        guard prefs.celebrates, prefs.dressesUp, !controller.isCareful else { return nil }
        return trying?.pose ?? Festival.outfit(on: outfitDate, calendar: store.calendar, but: prefs.skippedDays)?.pose
    }

    func refreshOutfit() {
        if !prefs.dressesUp || !prefs.celebrates || trying.map({ prefs.skippedDays.contains($0.day) }) == true { stopTrying() }
        let pose = season, file = pose.flatMap(prefs.persona.outfit)
        if prefs.iconFile == nil ? pose != outfitPose : file != fitting?.festive.lastPathComponent { loadIcon() }
    }

    func stopTrying() {
        tryOn?.cancel()
        tryOn = nil
        trying = nil
    }

    /// Show the gesture when the celebration is over and the outfit is ready. Nothing is saved.
    func tryOutfit(_ pose: Pose, for day: Festival? = nil) {
        stopTrying()
        guard !controller.isStopped, !controller.isCareful, prefs.celebrates, prefs.dressesUp, prefs.iconFile != nil, prefs.persona.outfit(pose) != nil else { refreshOutfit(); return }
        trying = (pose, day?.rawValue ?? pose.rawValue)
        loadIcon()
        tryOn = Task { [weak self, actLoad, iconLoad, tryOnTime] in
            await actLoad?.value
            guard !Task.isCancelled else { return }
            await self?.iconWindow.performance?.value
            await iconLoad?.value
            // Somebody who has just come in gets to land first.
            await self?.iconWindow.performance?.value
            guard !Task.isCancelled else { return }
            self?.perform([], else: nil, telling: true)
            try? await Task.sleep(for: tryOnTime)
            guard !Task.isCancelled, let self else { return }
            stopTrying()
            refreshOutfit()
        }
    }

    /// One picture travels between displays. Keep Retina detail and measure the feet at the motion helper's scale.
    nonisolated static func standby(_ url: URL, size: CGFloat, background: IconBackground, cartoon: Bool) throws -> (frames: IconFrames, isResting: Bool, accent: Accent?) {
        let isResting = Resting.applies(to: url) && background != .circle
        let frames = try isResting ? Resting.load(url, size: size, scale: 2, cartoon: cartoon)
            : IconLoader.load(url, size: size, scale: 2, background: background, cartoon: cartoon)
        let accent = IconLoader.accent(of: frames).map { Accent(light: NSColor(cgColor: $0.light) ?? Theme.accentLight, dark: NSColor(cgColor: $0.dark) ?? Theme.accentDark) }
        return (frames, isResting, accent)
    }

    /// The character theme is ready when the selection changes. Don't redraw the panel
    /// again when its picture finishes decoding, or when a festive outfit arrives.
    private func useIconAccent(_ accent: Accent?) {
        iconAccent = accent
        if prefs.theme != .character && prefs.accentFromIcon { controller.applyLook() }
    }

    func loadIcon() {
        guard !controller.isStopped else { return }
        smoothing?.stop()
        if iconWindow.playing?.isGesture == true { iconWindow.endPerformance() }
        restingJob = nil
        outfitPose = season
        guard let name = prefs.iconFile, !controller.isCareful else {
            iconLoad?.cancel()
            iconLoad = nil
            fitting = nil
            guard let farewell else { return showSpider() }
            iconLoad = Task { [weak self] in
                await farewell.value
                if !Task.isCancelled { self?.showSpider() }
            }
            return
        }
        let url = store.home.icon.appending(path: name), size = prefs.iconSize, background = prefs.iconBackground, isCartoon = prefs.isCartoon
        if let pose = outfitPose, let file = prefs.persona.outfit(pose) {
            let festive = store.home.icon.appending(path: file)
            if fitting?.idle != url || fitting?.festive != festive { fitting = Outfit.Fitting(idle: url, festive: festive) }
        } else { fitting = nil }
        let fitting = fitting, character = prefs.persona, root = store.home.root
        iconLoad?.cancel()
        iconLoad = Task { [weak self] in
            // Dragging the size slider asks many times a second. Only the last one is worth decoding.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let loaded = await IconLoader.decode {
                try? Wardrobe.standby(url, size: size, background: background, cartoon: isCartoon)
            }
            guard !Task.isCancelled else { return }
            var dressed: Outfit.Dressed?
            if let fitting, let loaded {
                let stance = IconView.stance(of: loaded.frames, at: size)
                dressed = try? await fitting.dress(stance, size: size, scale: loaded.frames.scale, margin: IconWindow.margin, cartoon: isCartoon)
            }
            let rest = SmoothJob(root: root, idle: name, outfit: dressed == nil ? nil : fitting?.festive.lastPathComponent, size: size, cartoon: isCartoon, background: background.rawValue)
            // Read while the one before is still leaving, so nobody waits in front of an empty spot.
            var entrance: Act?
            if let loaded, self?.farewell != nil || self?.iconWindow.isLeaving == true {
                entrance = await self?.drawings(.held, of: character, resting: rest, takingOverFrom: IconView.stance(of: loaded.frames, at: size))
            }
            await self?.farewell?.value
            guard let self, !Task.isCancelled else { return }
            guard let loaded else {
                iconWindow.icon.showMascot()
                shownFile = nil
                iconWindow.face(false, animated: false)
                controller.faceIcon(animated: false)
                useIconAccent(nil)
                arrive(nil)
                controller.say(SpeechNote(title: "Your icon couldn’t be opened", text: "Its file may be damaged, so I’m standing in for it.", lasts: 6))
                return
            }
            iconWindow.icon.show(loaded.frames, isResting: loaded.isResting, outfit: dressed)
            shownFile = name
            restingJob = rest
            planMoves()
            controller.faceIcon(animated: false)
            arrive(size == prefs.iconSize ? entrance : nil)
            controller.fitBubble()
            useIconAccent(loaded.accent)
            if size != prefs.iconSize { return loadIcon() }
            if controller.voice.isRecording, !iconWindow.isPerforming { perform([.listening], else: nil) }
        }
    }

    private func showSpider() {
        iconWindow.icon.showMascot(wearing: outfitPose)
        shownFile = nil
        controller.faceIcon(animated: false)
        arrive(nil)
        controller.fitBubble()
        useIconAccent(nil)
        if controller.voice.isRecording, !iconWindow.isPerforming { perform([.listening], else: nil) }
    }

    // MARK: From one character to the next

    var isChangingOver: Bool { farewell != nil || iconWindow.isLeaving }

    private var mayCross: Bool {
        !controller.isStopped && !controller.isCareful && !controller.screenLocked && controller.allowsMotion && iconWindow.isVisible && !iconWindow.icon.isHeld && !controller.voice.isRecording && controller.welcome?.isOpen != true
    }

    /// The drawings of a character who may not be the one in `prefs` any more.
    private func drawings(_ pose: Pose, of character: Persona, resting: SmoothJob?, takingOverFrom stance: Stance) async -> Act? {
        guard let move = character.poses[pose.rawValue] else { return nil }
        var job = canSmooth ? resting : nil
        job?.move = move
        job?.pose = pose.rawValue
        let folder = store.home.icon, size = prefs.iconSize, idle = character.file.map { folder.appending(path: $0) }, cartoon = character.isCartoon
        return await IconLoader.decode { [job] in
            job?.read() ?? (try? Act.load(folder.appending(path: move), pose: pose, size: size, scale: 2, takingOverFrom: stance, like: idle, cartoon: cartoon))
        }
    }

    private func sayGoodbye(_ character: Persona) {
        // Only the one who is really standing there can leave.
        guard mayCross, shownFile == character.file else { return }
        let resting = restingJob, stance = iconWindow.icon.stance
        farewell = Task { [weak self] in
            defer { self?.farewell = nil }
            let act = await self?.drawings(.leaving, of: character, resting: resting, takingOverFrom: stance)
            guard let self, !Task.isCancelled, mayCross, !iconWindow.isPerforming else { return }
            // Chosen again, or removed, before anybody moved.
            guard prefs.iconFile != shownFile else { return }
            // From here on he shows by himself that somebody else is coming.
            iconWindow.icon.isImporting = false
            if let act { iconWindow.perform(.leaving(act)) }
            else if let still = iconWindow.icon.still { iconWindow.perform(Crossing(act: still, leaves: true, hangs: iconWindow.icon.hangs)) }
            await iconWindow.departure?.value
        }
    }

    /// The new one is in place, still out of sight.
    private func arrive(_ act: Act?) {
        guard iconWindow.isLeaving else { return }
        guard mayCross else { return iconWindow.endPerformance() }
        if let act { iconWindow.perform(.arriving(act)) }
        else if let still = iconWindow.icon.still { iconWindow.perform(Crossing(act: still, leaves: false, hangs: iconWindow.icon.hangs)) }
        else { iconWindow.endPerformance() }
    }

    private var canSmooth: Bool {
        smoothing != nil && !controller.isStopped && controller.allowsMotion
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

    func planMoves() {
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

    func showCharacter(after old: Persona? = nil) {
        actLoad?.cancel(); actLoad = nil
        // Somebody new doesn't fly like the one before.
        controller.carry = nil
        // Somebody who clicks through them doesn't have to watch the same goodbye again. Only who comes next changes.
        if farewell == nil, !iconWindow.isLeaving {
            iconWindow.endPerformance()
            if let old { sayGoodbye(old) }
        }
        stopTrying()
        loadIcon()
    }

    // MARK: Animations for occasions

    /// Demonstrating a loop in Settings neither starts a recording nor picks up the figure.
    func preview(_ pose: Pose) {
        perform([pose], else: .happy, for: pose.rounds == nil ? 2 : nil, previewing: true)
    }

    /// Plays the first of these that the user has made, or else the built-in reaction. `seconds` is for one that repeats for
    /// as long as something takes. When he has news, the gesture in his outfit takes precedence.
    func perform(_ poses: [Pose], else reaction: MascotLayer.Mood?, for seconds: Double? = nil, telling: Bool = false, previewing: Bool = false) {
        let outfit = telling ? gesture : nil
        guard outfit != nil || !poses.isEmpty else { return }
        if outfit != nil, iconWindow.icon.isHeld || !iconWindow.isVisible { return }
        // On the way he does nothing else. It would also throw out the flight that is still being read.
        if controller.isCarried, !previewing, !poses.contains(.held) { return }
        controller.wakeUp()
        let pose = outfit == nil ? poses.first { prefs.poses[$0.rawValue] != nil } : nil
        // A hand can carry him across screens even while automatic movement is paused.
        func canPlay() -> Bool {
            if pose == .held, !previewing, controller.isCarried { return prefs.motion != .never }
            return MotionPolicy.allowsMotion(prefs.motion, still: pose != .doze)
        }
        guard canPlay() else { return }
        guard pose != nil || outfit != nil, !controller.isCareful else {
            if let reaction, outfit == nil { iconWindow.icon.react(reaction) }
            return
        }
        // Like standby, an act can cross displays while it is playing.
        let folder = store.home.icon, scale: CGFloat = 2, idle = prefs.iconFile.map { folder.appending(path: $0) }, cartoon = prefs.isCartoon
        let name = pose.flatMap { prefs.poses[$0.rawValue] }
        // Something has happened, or a hand is here. That doesn't wait for a goodbye, only for the one it is meant for.
        let next = shownFile != prefs.iconFile ? iconLoad : nil
        if next != nil {
            farewell?.cancel()
            if iconWindow.isLeaving { iconWindow.endPerformance() }
        }
        actLoad?.cancel()
        actLoad = Task { [weak self] in
            var waited = next
            while let load = waited {
                await load.value
                guard let self, !Task.isCancelled else { return }
                waited = shownFile != prefs.iconFile && iconLoad != load ? iconLoad : nil
            }
            guard let (job, stance, size) = self?.footing(for: pose), !Task.isCancelled else { return }
            // Read when needed instead of kept in memory: these moments are rare.
            let act = await IconLoader.decode { () -> Act? in
                if let ready = job?.read() { return ready }
                if let outfit {
                    guard let drawings = try? await outfit.dress(stance, size: size, scale: scale, margin: IconWindow.margin, cartoon: cartoon, drawingsOnly: true) else { return nil }
                    return Act.gesture(drawings.frames, stance: stance)
                }
                guard let name else { return nil }
                return try? Act.load(folder.appending(path: name), pose: pose, size: size, scale: scale, takingOverFrom: stance, like: idle, cartoon: cartoon)
            }
            guard let self, !Task.isCancelled else { return }
            actLoad = nil
            if let outfit, outfit !== gesture || iconWindow.icon.isHeld || size != prefs.iconSize { return }
            if let job, act?.smooth == nil, job == moveJob(pose) { smoothing?.request(job) }
            guard canPlay() else { return }
            // The recording may have ended while its animation was being read.
            if !previewing {
                if pose == .listening, !controller.voice.isRecording { return }
                if pose == .held, !controller.isCarried { return }
            }
            if pose == .doze, seconds == nil {
                guard act != nil else { controller.vigil?.cancel(); return }    // a damaged picture is no better the next time
                if controller.idleTime() < 5 { return }
                controller.isDozing = true
            }
            if let act {
                if pose == .held, !previewing {
                    controller.carry = (act, CarryStyle(character: prefs.persona.appearanceName, traits: prefs.persona.traits))
                    controller.showCarry()
                    return
                }
                let rounds = seconds.map { max(1, Int(($0 / max(act.frames.length, 0.1)).rounded())) } ?? pose?.rounds
                iconWindow.perform(act, rounds: act.isGesture ? 1 : rounds)
            } else if let reaction, outfit == nil { iconWindow.icon.react(reaction) }
        }
    }

    /// Where an act starts from: the figure as it stands now.
    private func footing(for pose: Pose?) -> (job: SmoothJob?, stance: Stance, size: Double) {
        (moveJob(pose), pose?.isOneWay == true ? iconWindow.icon.screenStance : iconWindow.icon.stance, prefs.iconSize)
    }
}
