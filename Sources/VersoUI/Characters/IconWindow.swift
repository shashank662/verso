import AppKit
import VersoCore

/// The floating icon: click to open, drag to move, drop a picture on it to change it.
final class IconWindow: FloatingPanel {
    /// Room around the picture for the badge and for hopping.
    nonisolated static let margin: CGFloat = 12
    let icon: IconView
    /// Only there while an animation for an occasion plays.
    private(set) var stage: Stage?
    private(set) var performance: Task<Void, Never>?
    private(set) var playing: Act?
    /// Over once the one who was here has gone, or something else has come in between.
    private(set) var departure: Task<Void, Never>?
    /// The one who was here is on the way out or gone, and the next one hasn't come yet.
    var isLeaving: Bool { departure != nil }
    /// An animation came to its own end.
    var onPerformed: () -> Void = {}
    /// A raised prop or a jump can extend past the standing figure.
    var onStageChanged: () -> Void = {}

    init(size: CGFloat) {
        icon = IconView(size: size)
        super.init(size: icon.frame.size)
        takesKeys = false
        contentView = icon
        title = "Verso"
    }

    /// The picture's own area on screen.
    var pictureFrame: CGRect { frame.insetBy(dx: Self.margin, dy: Self.margin) }
    /// The same, once it has come to rest. Other windows line up with this one.
    var anchor: CGRect { CGRect(origin: icon.destination ?? pictureFrame.origin, size: pictureFrame.size) }
    /// The figure itself inside of that, which is where a speech bubble points.
    var figure: CGRect {
        let place = anchor, stance = icon.screenStance, middle = place.minX + stance.middle
        let usual = CGRect(x: middle - place.width * 0.36, y: place.minY + stance.bottom, width: place.width * 0.72, height: max(stance.height, 10))
        guard var outfit = icon.outfitExtent else { return usual }
        if icon.isTurned { outfit.origin.x = place.width - outfit.maxX }
        let all = usual.union(outfit.offsetBy(dx: place.minX, dy: place.minY))
        // As far to one side as to the other. A flag in one hand must not make him speak past his own head.
        let reach = max(middle - all.minX, all.maxX - middle)
        return CGRect(x: middle - reach, y: all.minY, width: 2 * reach, height: all.height)
    }

    func face(_ turned: Bool, animated: Bool) {
        let animate = animated && isVisible && !Motion.isReduced && icon.travel != .powered
        icon.turn.face(turned, animated: animate)
        if let playing { stage?.face(like: icon, playing, animated: animate) }
    }

    var isPerforming: Bool { stage != nil && !isSettling }
    /// Done, and only on his way back to standing there. Anything else may begin.
    private(set) var isSettling = false

    /// A carried figure leans with the icon until it lands. A timed preview stays upright.
    func perform(_ act: Act, rounds: Int?, travel: CarryStyle = .still) {
        guard isVisible else { return }
        let stage = takeStage()
        icon.travel = travel
        let length = stage.play(act, at: pictureFrame, like: icon, rounds: rounds, travel: travel)
        show(act, on: stage, travel: travel)
        // It may be in the middle of a sentence.
        if talkingUntil > .now, icon.mayHop, !Motion.isReduced { stage.speak(for: talkingUntil.timeIntervalSinceNow, act) }
        guard let length else { return }
        finish(after: length)
    }

    /// Whoever leaves stays gone until the next one comes, or anything else happens here.
    func perform(_ crossing: Crossing) {
        guard isVisible else { return }
        let stage = takeStage()
        icon.travel = .still
        let length = stage.play(crossing, at: pictureFrame, like: icon)
        if crossing.leaves { departure = Task { try? await Task.sleep(for: .seconds(length)) } }
        show(crossing.act, on: stage, travel: .still)
        // Should nobody come after all, the usual picture is better than an empty spot.
        finish(after: crossing.leaves ? length + 5 : length)
    }

    private func takeStage() -> Stage {
        performance?.cancel()
        performance = nil
        departure?.cancel()
        departure = nil
        isSettling = false
        let stage = stage ?? Stage()
        stage.opacity = icon.currentOpacity
        icon.onFade = { [weak self] in self?.stage?.opacity = $0 }
        return stage
    }

    private func show(_ act: Act, on stage: Stage, travel: CarryStyle) {
        stage.lean(travel == .still ? 0 : icon.swing.value)
        icon.onLean = { [weak stage] in if travel != .still { stage?.lean($0) } }
        playing = act
        if self.stage == nil {
            self.stage = stage
            // Moves along when the icon is dragged.
            addChildWindow(stage, ordered: .above)
        }
        icon.isAway = true
        onStageChanged()
    }

    private func finish(after length: Double) {
        performance = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length))
            guard !Task.isCancelled else { return }
            self?.endPerformance()
            self?.onPerformed()
        }
    }

    private(set) var talkingUntil = Date.distantPast
    /// Moves as if it were saying something, whichever picture is showing.
    func speak(for seconds: Double) {
        guard isVisible, icon.mayHop, !Motion.isReduced else { return }
        talkingUntil = .now.addingTimeInterval(seconds)
        icon.speak(for: seconds)
        if let playing = self.playing { stage?.speak(for: seconds, playing) }
    }

    /// The end of a flight. His arms and legs come down as smoothly as they went up.
    func settle() {
        guard isPerforming, let stage, let playing, let length = stage.settle(playing) else { if !isSettling { endPerformance() }; return }
        isSettling = true
        icon.travel = .still
        performance?.cancel()
        performance = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { self?.endPerformance() }
        }
    }

    func endPerformance() {
        isSettling = false
        icon.onLean = { _ in }
        icon.travel = .still
        playing = nil
        performance?.cancel()
        performance = nil
        departure?.cancel()
        departure = nil
        guard let stage else { return }
        // The usual picture is back before the other one goes, so there is never a gap.
        icon.isAway = false
        self.stage = nil
        removeChildWindow(stage)
        stage.orderOut(nil)
        stage.clear()
        stage.close()
        onStageChanged()
    }

    override func orderOut(_ sender: Any?) {
        endPerformance()
        icon.point(at: false)    // nobody tells a hidden window that the pointer has left
        icon.halt()
        super.orderOut(sender)
    }
}

final class IconView: NSView {
    var onClick: () -> Void = {}
    var onMoved: () -> Void = {}
    /// Every step of the way, in a hand and in the air.
    var onTravel: () -> Void = {}
    /// It has set out, or it stands still in the hand. Landing is told by `onMoved`.
    var onUnderway: (Bool) -> Void = { _ in }
    var onDragStart: () -> Void = {}
    var onHover: (Bool) -> Void = { _ in }
    var onPicture: (URL) -> Void = { _ in }
    var onFolder: (URL) -> Void = { _ in }
    var onText: (String) -> Void = { _ in }
    var makeMenu: () -> NSMenu = { NSMenu() }

    private(set) var size: CGFloat
    private var picture: IconFrames?
    private var isResting = false
    private var isMoving = false
    // From the outside in: tilt while dragging, facing the screen, gentle bobbing, then the picture itself.
    private let tilt = CALayer(), bob = CALayer()
    let turn = CALayer()
    var isTurned: Bool { turn.transform.m11 < 0 }
    var screenStance: Stance { Stance(height: stance.height, bottom: stance.bottom, middle: isTurned ? size - stance.middle : stance.middle) }
    private(set) var art = CALayer()
    /// The usual picture waits hidden while an animation for an occasion plays in its place.
    var isAway = false {
        didSet {
            guard isAway != oldValue else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            bob.isHidden = isAway
            if !isAway, isResting, picture != nil { applyMotion() }
        }
    }
    /// How solid the picture is while nobody points at it. Set on the picture and not on the window: the badge stays easy to
    /// see, and macOS goes on treating the whole icon as something to click.
    var opacity = 1.0 { didSet { if opacity != oldValue { fade() } } }
    private var isPointedAt = false { didSet { if isPointedAt != oldValue { fade() } } }
    /// Told when that changes, so an animation that plays in the picture's place can follow.
    var onFade: (Float) -> Void = { _ in }
    var currentOpacity: Float { Float(isPointedAt || isDragging ? 1 : opacity) }
    private func fade() {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.18); defer { CATransaction.commit() }
        tilt.opacity = currentOpacity
        onFade(currentOpacity)
    }

    /// How the figure in the usual picture stands, so that another one can take its place.
    private(set) var stance = Stance(height: 0, bottom: 0, middle: 0)
    private(set) var outfitExtent: CGRect?
    private var pin: Pose?
    private var artFrame: CGRect { outfitExtent == nil ? bob.bounds : bob.bounds.insetBy(dx: -IconWindow.margin, dy: -IconWindow.margin) }
    private let touch = CALayer(), ring = CAShapeLayer(), badge = CALayer(), badgeText = CATextLayer(), target = CAShapeLayer()
    // What a hand does with it.
    private var pressedAt: CGPoint?
    /// Where the picture was when it was taken hold of, as if there were no edges.
    private var pictureStart = CGPoint.zero
    private var isDragging = false
    private var hand = HandSpeed()
    /// On its way by itself, after it was thrown or sent somewhere.
    private var flight: (x: Glide, y: Glide)?
    private var journey = Journey()
    /// The way it is going while it is held, or nil if it hasn't gone anywhere sideways yet.
    var goesLeft: Bool? { isHeld ? journey.goesLeft : nil }
    /// Going somewhere at this moment, and not only held.
    var isUnderway: Bool { isHeld && journey.isUnderway }
    /// The press stopped it in the middle of that.
    private var wasFlying = false
    /// It was not as good as there yet, so the press was meant to catch it. Letting go is not a click.
    private var isCaught = false
    /// How far it swings to the side, as an angle.
    private(set) var swing = Sprung(0, spring: .loose)
    nonisolated static let mostSwing = 0.42
    var travel = CarryStyle.still {
        didSet {
            guard (travel == .powered) != (oldValue == .powered) else { return }
            // A damped bank returns to vertical without firing the opposite nozzle on the rebound.
            if travel == .powered {
                turn.removeAnimation(forKey: "turn")
                swing = Sprung(swing.value, spring: .quick)
            }
            else { swing = Sprung(0, spring: .loose); lean(0) }
        }
    }
    var onLean: (Double) -> Void = { _ in }
    private let motion = Motion()
    /// Where the displays are. Tests put some of their own here.
    var displays: () -> [CGRect] = { NSScreen.screens.map(\.frame) }
    /// Pulled past the edge of the screen.
    private(set) var isStretched = false

    init(size: CGFloat) {
        self.size = size
        super.init(frame: CGRect(x: 0, y: 0, width: size + 2 * IconWindow.margin, height: size + 2 * IconWindow.margin))
        layer = CALayer()
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .URL, .string])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Verso")
        setAccessibilityHelp("Opens your ideas, tasks, reminders and watchlist. Can be dragged anywhere.")
        for layer in [touch, tilt, ring, target, badge] { self.layer?.addSublayer(layer) }
        tilt.addSublayer(turn)
        turn.addSublayer(bob)
        layOut()
        showMascot()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Created in code only") }

    private var area: CGRect { CGRect(x: IconWindow.margin, y: IconWindow.margin, width: size, height: size) }
    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private func layOut() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        // Something for macOS to find, so that the gaps between the spider's legs count as part of the icon. Fully transparent
        // corners still let clicks through to whatever is underneath. One step of 255 is enough for that, and in white nobody can
        // see it on any page. Any more was visible as a faint disc.
        touch.frame = area
        touch.cornerRadius = size / 2
        touch.backgroundColor = CGColor(gray: 1, alpha: 1 / 255)
        // Hangs from its top edge, so it swings like something on a thread.
        tilt.anchorPoint = CGPoint(x: 0.5, y: 1)
        tilt.bounds = CGRect(origin: .zero, size: area.size)
        tilt.position = CGPoint(x: area.midX, y: area.maxY)
        turn.bounds = tilt.bounds
        turn.position = CGPoint(x: size / 2, y: size / 2)
        bob.frame = turn.bounds
        art.frame = artFrame
        let circle = CGPath(ellipseIn: area.insetBy(dx: -4, dy: -4), transform: nil)
        for (layer, color, width) in [(ring, NSColor.systemRed, 3.0), (target, accent, 3.0)] {
            layer.path = circle; layer.fillColor = nil; layer.strokeColor = color.cgColor; layer.lineWidth = width
        }
        ring.isHidden = !isListening
        target.isHidden = !isImporting && !isTargeted
        let height: CGFloat = 19
        badge.cornerRadius = height / 2
        badge.backgroundColor = accent.cgColor
        badge.borderColor = rim.cgColor; badge.borderWidth = 1.5
        badge.bounds.size = CGSize(width: badgeWidth, height: height)
        placeBadge()
        if badgeText.superlayer == nil { badge.addSublayer(badgeText) }
        badgeText.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        badgeText.fontSize = 11
        badgeText.alignmentMode = .center
        badgeText.foregroundColor = Theme.ink(on: accent).cgColor
        badgeText.contentsScale = scale
        badgeText.frame = CGRect(x: 0, y: -2.5, width: badgeWidth, height: height)
        badge.isHidden = count == 0
        layMagic()
    }

    // MARK: Magic

    /// Stars around the figure, as long as something is being made for somebody who may be looking elsewhere. They lean and fade with it.
    private(set) var magic: CALayer?
    var isMagic = false { didSet { if isMagic != oldValue { layMagic() } } }
    private func layMagic() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        magic?.removeFromSuperlayer()
        magic = nil
        guard isMagic else { return }
        // With movement off, the stars alone show it.
        let stars = Magic.around(size, tint: accent, rim: rim, isStill: !mayHop || Motion.isReduced)
        Magic.sharpen(stars, scale)
        tilt.addSublayer(stars)
        magic = stars
    }

    // MARK: Picture

    /// The picture that is there is stretched for the moment. One that is sharp at the new size follows when the slider rests.
    func resize(to size: CGFloat) {
        guard size != self.size else { return }
        let ratio = size / max(1, self.size)
        stance = Stance(height: stance.height * ratio, bottom: stance.bottom * ratio, middle: stance.middle * ratio)
        // The old loop fills the padded square until its replacement arrives.
        let margin = IconWindow.margin, stretch = (size + 2 * margin) / (self.size + 2 * margin)
        outfitExtent = outfitExtent?.offsetBy(dx: margin, dy: margin).applying(CGAffineTransform(scaleX: stretch, y: stretch)).offsetBy(dx: -margin, dy: -margin)
        self.size = size
        setFrameSize(CGSize(width: size + 2 * IconWindow.margin, height: size + 2 * IconWindow.margin))
        layOut()
        if art is MascotLayer { showMascot(wearing: pin) } else if isMoving, isResting { art.add(shifting(), forKey: "weight") } else if picture?.isAnimated == false { applyMotion() }
    }

    func showMascot(wearing pose: Pose? = nil) {
        picture = nil
        outfitExtent = nil
        pin = pose
        stance = Stance(height: size * 0.92, bottom: size * 0.04, middle: size / 2)
        let mascot = MascotLayer(size: size)
        if let pose { mascot.wear(pose) }
        replaceArt(mascot)
    }

    /// Other animations always take over from the usual figure, even when it is wearing a tall hat.
    func show(_ frames: IconFrames, isResting: Bool = false, outfit: Outfit.Dressed? = nil) {
        picture = outfit?.frames ?? frames
        outfitExtent = outfit?.extent
        stance = Self.stance(of: frames, at: size)
        self.isResting = isResting || outfit != nil
        showPicture()
    }

    private func showPicture() {
        let layer = CALayer()
        layer.contents = picture?.images.first
        layer.contentsGravity = .resizeAspect
        layer.contentsScale = picture?.scale ?? scale
        replaceArt(layer)
    }

    /// Share the drawings, never the layers that might be speaking, reacting or showing a number.
    func dress(like other: IconView) {
        resize(to: other.size)
        opacity = other.opacity
        turn.face(other.isTurned, animated: false)
        guard let frames = other.picture else { showMascot(wearing: other.pin); return }
        picture = frames
        isResting = other.isResting
        stance = other.stance
        outfitExtent = other.outfitExtent
        showPicture()
    }

    /// The usual picture as it stands, for somebody without drawings of a way out or in.
    var still: Act? {
        var image = picture?.images.first, room = artFrame
        if art is MascotLayer {
            let mascot = MascotLayer(size: size)
            if let pin { mascot.wear(pin) }
            let side = Int((size * 2).rounded(.up))
            let page = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            page?.scaleBy(x: 2, y: 2)
            if let page { mascot.render(in: page) }
            image = page?.makeImage()
        }
        guard let image else { return nil }
        let fit = min(room.width / Double(image.width), room.height / Double(image.height))
        room = CGRect(x: room.midX - Double(image.width) * fit / 2, y: room.midY - Double(image.height) * fit / 2, width: Double(image.width) * fit, height: Double(image.height) * fit)
        let own = Stance(height: stance.height, bottom: stance.bottom - room.minY, middle: stance.middle - room.minX)
        return Act(frames: IconFrames(images: [image], durations: [0], scale: 1 / fit), frame: room, stance: own, body: nil, isOneWay: false)
    }

    /// The usual picture as it is right now, in the middle of a breath.
    var glimpse: Glimpse? { art is MascotLayer ? nil : Glimpse(art) }

    var hangs: Bool { art is MascotLayer }

    nonisolated static func stance(of picture: IconFrames, at size: CGFloat) -> Stance {
        let fit = size / max(picture.pointSize.width, picture.pointSize.height, 1)
        return Stance(of: picture).map { own in
            Stance(height: own.height * fit, bottom: own.bottom * fit + (size - picture.pointSize.height * fit) / 2, middle: own.middle * fit + (size - picture.pointSize.width * fit) / 2)
        } ?? Stance(height: size, bottom: 0, middle: size / 2)
    }

    private func replaceArt(_ layer: CALayer) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        art.removeFromSuperlayer()
        art = layer
        art.frame = artFrame
        bob.addSublayer(art)
        applyMotion()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        // Text follows the screen. A decoded image keeps its own pixels per point across displays.
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        badgeText.contentsScale = scale
        art.contentsScale = picture?.scale ?? max(2, scale)
        if let magic { Magic.sharpen(magic, scale) }
    }

    // MARK: Movement. All of it is handed to the window server once; this process sleeps while it plays.

    func setMoving(_ moving: Bool) {
        isMoving = moving
        applyMotion()
    }

    private func applyMotion() {
        bob.removeAnimation(forKey: "bob")
        if let mascot = art as? MascotLayer {
            if isMoving { mascot.startMoving() } else { mascot.stopMoving() }
            return
        }
        art.removeAllAnimations()
        guard isMoving else { return }
        // A picture that moves by itself is left to it. A still one bobs a little.
        if let animation = picture?.animation() {
            art.add(animation, forKey: "frames")
            if isResting { art.add(shifting(), forKey: "weight") }
            return
        }
        let float = CABasicAnimation(keyPath: "transform.translation.y")
        float.fromValue = -size * 0.025; float.toValue = size * 0.025
        float.duration = 2.1
        float.autoreverses = true
        float.repeatCount = .infinity
        float.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        float.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        bob.add(float, forKey: "bob")
    }

    /// Leans a little to one side and then the other, around the feet. Takes longer than the breathing and doesn't divide
    /// evenly into it, so the two together never look like a loop.
    private func shifting() -> CAKeyframeAnimation {
        let foot = foot
        func lean(_ degrees: Double) -> NSValue {
            // The layer turns around its own middle, so the feet are brought back to where they were.
            var move = CATransform3DMakeTranslation(foot.x, foot.y, 0)
            move = CATransform3DRotate(move, degrees * .pi / 180, 0, 0, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(move, -foot.x, -foot.y, 0))
        }
        let shift = CAKeyframeAnimation(keyPath: "transform")
        shift.values = [0, 0, 1.1, 1.0, -0.2, -0.9, -0.8, 0].map(lean)
        shift.keyTimes = [0, 0.14, 0.27, 0.45, 0.58, 0.70, 0.86, 1]
        shift.timingFunctions = (0..<7).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        shift.duration = 23
        shift.repeatCount = .infinity
        shift.isRemovedOnCompletion = false
        shift.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: Float(Resting.rate), preferred: Float(Resting.rate))
        return shift
    }

    /// Whether it may jump up when something happens.
    var mayHop = true {
        didSet {
            if !mayHop {
                ring.removeAnimation(forKey: "pulse")
                (art as? MascotLayer)?.stopMoving()
                stopReacting()
            }
            layMagic()
        }
    }

    /// Where the feet are, measured from the middle of the picture.
    private var foot: CGPoint { CGPoint(x: stance.middle - size / 2, y: stance.bottom - size / 2) }

    /// Catches the eye once. Works for any picture.
    func react(_ mood: MascotLayer.Mood) {
        let isHop = mood == .alert || mood == .happy
        guard mayHop, !Motion.isReduced else { return }
        if let mascot = art as? MascotLayer { mascot.show(mood); return }
        guard isHop else { return }
        bob.add(Hop.animation(height: size * (mood == .alert ? 0.16 : 0.10), foot: foot), forKey: "hop")
    }

    /// Moves as if it were talking.
    func speak(for seconds: Double) { bob.add(Talking.animation(for: seconds, foot: foot), forKey: "talk") }
    var isTalking: Bool { bob.animation(forKey: "talk") != nil }

    func stopReacting() {
        bob.removeAnimation(forKey: "hop")
        bob.removeAnimation(forKey: "talk")
    }

    private var isListening = false
    func setListening(_ listening: Bool) {
        isListening = listening
        ring.isHidden = !listening
        ring.removeAllAnimations()
        // With movement off the ring alone shows that the microphone is on.
        react(listening ? .listening : .idle)
        guard listening, mayHop, !Motion.isReduced else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1; pulse.toValue = 0.35; pulse.duration = 0.9; pulse.autoreverses = true; pulse.repeatCount = .infinity
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        ring.add(pulse, forKey: "pulse")
    }

    private(set) var accent = Theme.accentLight
    private var rim = NSColor.white
    /// The number wears the colour of the theme. The rim keeps it apart from whatever is behind it.
    func wear(_ accent: NSColor, rim: NSColor) {
        guard accent != self.accent || rim != self.rim else { return }
        (self.accent, self.rim) = (accent, rim)
        layOut()
    }

    private var count = 0
    private var badgeWidth: CGFloat { count > 99 ? 32 : count > 9 ? 27 : 19 }

    /// The badge can straddle a seam. Try the nearest edges that leave the whole rectangle on screen.
    func placeBadge() {
        guard count > 0 else { return }
        let frame = window?.frame ?? bounds, size = badge.bounds.size
        let usual = CGRect(x: frame.maxX - size.width - 3, y: frame.maxY - size.height - 3, width: size.width, height: size.height)
        let screens = window == nil ? [] : displays().filter { $0.intersects(usual) }
        var best = usual, distance = CGFloat.infinity
        for dx in [0] + screens.map({ usual.maxX - $0.maxX }) where dx >= 0 {
            for dy in [0] + screens.map({ usual.maxY - $0.maxY }) where dy >= 0 && hypot(dx, dy) < distance {
                let box = usual.offsetBy(dx: -dx, dy: -dy)
                let covered = screens.reduce(CGFloat.zero) { sum, screen in
                    let part = screen.intersection(box)
                    return sum + (part.isNull ? 0 : part.width * part.height)
                }
                if covered > box.width * box.height - 0.5 { best = box; distance = hypot(dx, dy) }
            }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        badge.frame = best.offsetBy(dx: -frame.minX, dy: -frame.minY)
        CATransaction.commit()
    }

    func setBadge(_ count: Int) {
        guard count != self.count else { return }
        self.count = count
        badgeText.string = count > 99 ? "99+" : String(count)
        layOut()
        setAccessibilityValue(count == 0 ? "" : "\(count) waiting")
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        press(at: NSEvent.mouseLocation, time: event.timestamp)
    }

    /// The picture's area on screen.
    private var held: CGRect { (window?.frame ?? .zero).insetBy(dx: IconWindow.margin, dy: IconWindow.margin) }

    /// Takes hold of it, also in mid-flight.
    func press(at point: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // The end of a drag can get lost, for example when something else takes over the screen in the middle of it. Then it is
        // still out of place, however often it is pressed before it is let go properly.
        wasFlying = flight != nil || isDragging || (pressedAt != nil && wasFlying)
        isCaught = flight.map { hypot($0.x.velocity, $0.y.velocity) > 60 || hypot($0.x.value - $0.x.destination, $0.y.value - $0.y.destination) > 6 } ?? false
        let wasUnderway = isUnderway
        flight = nil
        pressedAt = point
        if wasFlying { journey.pause(at: held.origin) }
        if wasUnderway { onUnderway(false) }
        let now = held, room = Placement.room(around: now, hand: point, displays: displays())
        // Caught past an edge, it has to go on from there without a jump.
        pictureStart = CGPoint(x: Physics.unstretched(now.minX, in: room.minX...max(room.minX, room.maxX - size), dimension: size),
                               y: Physics.unstretched(now.minY, in: room.minY...max(room.minY, room.maxY - size), dimension: size))
        isDragging = false
        hand.forget()
        hand.add(point, at: time)
    }

    override func mouseDragged(with event: NSEvent) {
        let before = isStretched
        drag(to: NSEvent.mouseLocation, at: event.timestamp)
        // A tap under the finger at the moment it meets the edge.
        if isStretched, !before { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    func drag(to point: CGPoint, at time: TimeInterval) {
        guard var start = pressedAt, window != nil else { return }
        flight = nil    // the hand decides
        hand.add(point, at: time)
        if !isDragging {
            // A hand is never perfectly still during a click.
            let far = hypot(point.x - start.x, point.y - start.y), slack = 4.0
            guard far > slack else { return }
            isDragging = true
            // It starts from where it is, without a jump by the distance that was needed to be sure.
            start = CGPoint(x: start.x + (point.x - start.x) * slack / far, y: start.y + (point.y - start.y) * slack / far)
            pressedAt = start
            // Caught in the air it is still on the same journey.
            if !wasFlying { journey.begin(at: held.origin) }
            onDragStart()
        }
        let free = CGRect(x: pictureStart.x + point.x - start.x, y: pictureStart.y + point.y - start.y, width: size, height: size)
        let room = Placement.room(around: free, hand: point, displays: displays())
        // Follows the hand exactly, and more and more reluctantly past the edge of the screen.
        let x = Physics.rubberBand(free.minX, in: room.minX...max(room.minX, room.maxX - size), dimension: size)
        let y = Physics.rubberBand(free.minY, in: room.minY...max(room.minY, room.maxY - size), dimension: size)
        isStretched = x != free.minX || y != free.minY
        put(x, y)
        move()
    }

    override func mouseUp(with event: NSEvent) { release(clicks: event.clickCount, at: event.timestamp) }

    func release(clicks: Int, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard pressedAt != nil else { return }
        pressedAt = nil
        isStretched = false
        if isDragging {
            isDragging = false
            let speed = Motion.isReduced ? .zero : Physics.throwing(hand.velocity(at: time)), now = held, room = Placement.room(around: now, displays: displays())
            fly(Glide(now.minX, velocity: speed.dx, in: room.minX...max(room.minX, room.maxX - size), overshoot: size / 2),
                Glide(now.minY, velocity: speed.dy, in: room.minY...max(room.minY, room.maxY - size), overshoot: size / 2))
            return
        }
        if wasFlying { journey.end(); onMoved() }
        // The second half of a double-click would close what the first half just opened.
        if !isCaught, clicks < 2 { onClick() }
    }

    // MARK: Moving by itself

    /// The system took the release. Set it down without throwing it or treating the press as a click.
    func cancelPress() {
        guard pressedAt != nil else { return }
        let moved = isDragging || wasFlying
        (pressedAt, isDragging, isStretched) = (nil, false, false)
        if moved { halt(); onMoved() }
    }

    /// In a hand, or on its way after it was let go.
    var isHeld: Bool { isDragging || flight != nil }
    /// How fast it is moving by itself, in points a second.
    var speed: Double { flight.map { hypot($0.x.velocity, $0.y.velocity) } ?? 0 }
    /// Where the picture will come to rest, while it is still moving.
    var destination: CGPoint? { flight.map { CGPoint(x: $0.x.destination, y: $0.y.destination) } }

    /// Windows sit on whole points. Left to itself, macOS would always round down, and an icon would stop just short of an edge.
    private func put(_ x: Double, _ y: Double) {
        window?.setFrameOrigin(CGPoint(x: (x - IconWindow.margin).rounded(), y: (y - IconWindow.margin).rounded()))
        guard isHeld else { return }
        if flight == nil { journey.pass(CGPoint(x: x, y: y)) }
        onTravel()
    }

    /// Sends the picture somewhere, with whatever speed it has.
    func fly(to place: CGPoint) {
        let now = held
        guard let window, window.isVisible, !Motion.isReduced, hypot(now.minX - place.x, now.minY - place.y) > 1 else { halt(); put(place.x, place.y); return }
        fly(Glide(now.minX, velocity: flight?.x.velocity ?? 0, in: place.x...place.x, overshoot: size / 2), Glide(now.minY, velocity: flight?.y.velocity ?? 0, in: place.y...place.y, overshoot: size / 2))
    }

    private func fly(_ x: Glide, _ y: Glide) {
        guard !Motion.isReduced, !(x.isAtRest && y.isAtRest) else {
            put(x.destination, y.destination)
            journey.end()
            onMoved()
            move()
            return
        }
        flight = (x, y)
        journey.fly(speed: x.velocity, way: x.destination - x.value)
        // The flight's clock starts now, whatever the swinging was up to.
        motion.stop()
        swing.aim(at: 0, now: 0)
        move()
    }

    /// Stops where it is, right now.
    func halt() {
        let wasUnderway = isUnderway
        flight = nil
        journey.end()
        motion.stop()
        swing = Sprung(0, spring: .loose)
        lean(0)
        // The hand may still be there, and nothing else would tell that he has stopped.
        if wasUnderway { onUnderway(false) }
    }

    /// Straight to where it was going.
    func land() { if flight != nil { motion.finish() } }

    private func move() {
        guard !motion.isRunning, let window, window.isVisible else { return }
        guard !Motion.isReduced else { return }
        motion.run(on: self) { [weak self] before, now in self?.step(before, now) ?? false }
    }

    private func step(_ before: Double, _ time: Double) -> Bool {
        let clock = ProcessInfo.processInfo.systemUptime, pull = isDragging ? hand.velocity(at: clock) : .zero
        var speed = pull.dx, pace = hypot(pull.dx, pull.dy)
        var hasLanded = false
        if var (x, y) = flight {
            x.advance(to: time); y.advance(to: time)
            flight = (x, y)
            (speed, pace) = (x.velocity, hypot(x.velocity, y.velocity))
            if x.isAtRest, y.isAtRest { flight = nil; hasLanded = true; journey.end(); put(x.destination, y.destination) } else { put(x.value, y.value) }
        }
        // Hangs from its top and trails behind the movement, like anything held between two fingers.
        swing.aim(at: travel.angle(dx: speed), now: before)
        swing.advance(to: time)
        lean(swing.value)
        if hasLanded { onMoved() }
        if isHeld {
            let was = journey.isUnderway
            journey.look(at: held.origin, speed: pace, isFlying: flight != nil, time: clock)
            if journey.isUnderway != was { onUnderway(!was) }
        }
        return isUnderway || flight != nil || !swing.isAtRest(within: 0.002) || abs(swing.target) > 0.002
    }

    private func lean(_ angle: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        tilt.setValue(angle, forKeyPath: "transform.rotation.z")
        onLean(angle)
    }

    override func rightMouseDown(with event: NSEvent) { NSMenu.popUpContextMenu(makeMenu(), with: event, for: self) }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
    override func accessibilityPerformShowMenu() -> Bool { makeMenu().popUp(positioning: nil, at: CGPoint(x: bounds.midX, y: bounds.minY), in: self) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: area, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { point(at: true) }
    override func mouseExited(with event: NSEvent) { point(at: false) }

    func point(at isInside: Bool) {
        isPointedAt = isInside
        onHover(isInside)
    }

    // MARK: Dropping

    var isImporting = false { didSet { target.isHidden = !isImporting && !isTargeted } }
    private var isTargeted = false { didSet { target.isHidden = !isImporting && !isTargeted } }
    var showsTarget: Bool { !target.isHidden }

    private enum Dropped { case picture(URL), folder(URL), text(String) }

    private func read(_ info: any NSDraggingInfo) -> Dropped? {
        let board = info.draggingPasteboard
        if let file = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            if file.hasDirectoryPath { return .folder(file) }
            guard Wardrobe.canBePicture(file) else { return nil }
            return .picture(file)
        }
        if let link = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first { return .text(link.absoluteString) }
        if let text = board.string(forType: .string), text.contains(where: { !$0.isWhitespace }) { return .text(text) }
        return nil
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard read(sender) != nil else { return [] }
        isTargeted = true
        return .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isTargeted = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { isTargeted = false }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        switch read(sender) {
        case .picture(let url): onPicture(url); return true
        case .folder(let url): onFolder(url); return true
        case .text(let text): onText(text); return true
        case nil: return false
        }
    }
}

/// A jump that obeys gravity: it crouches, takes off fast, floats at the top, comes down faster and faster, and gives in when it lands.
enum Hop {
    static func animation(height: CGFloat, foot: CGPoint) -> CAKeyframeAnimation {
        func pose(_ up: CGFloat, _ stretch: Double) -> NSValue {
            var move = CATransform3DMakeTranslation(foot.x, foot.y + up, 0)
            move = CATransform3DScale(move, 1 - stretch * 0.6, 1 + stretch, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(move, -foot.x, -foot.y, 0))
        }
        // Up is half of a parabola and down is the other half. These two curves are exactly that.
        let up = CAMediaTimingFunction(controlPoints: 0.5, 1, 0.89, 1), down = CAMediaTimingFunction(controlPoints: 0.11, 0, 0.5, 0), soft = CAMediaTimingFunction(name: .easeInEaseOut)
        let moments: [(time: Double, pose: NSValue, curve: CAMediaTimingFunction)] = [
            (0.09, pose(0, -0.09), soft), (0.14, pose(0, 0.06), soft),
            (0.31, pose(height, 0), up), (0.48, pose(0, 0.05), down), (0.54, pose(0, -0.10), soft),
            (0.60, pose(0, 0.03), soft), (0.70, pose(height * 0.3, 0), up), (0.80, pose(0, 0.02), down), (0.86, pose(0, -0.04), soft), (1.0, pose(0, 0), soft),
        ]
        let hop = CAKeyframeAnimation(keyPath: "transform")
        hop.duration = moments.last?.time ?? 1
        hop.values = [pose(0, 0)] + moments.map(\.pose)
        hop.keyTimes = [0] + moments.map { NSNumber(value: $0.time / hop.duration) }
        hop.timingFunctions = moments.map(\.curve)
        hop.isAdditive = true
        hop.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        return hop
    }
}
