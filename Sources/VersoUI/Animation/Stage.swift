import AppKit
import QuartzCore

/// How a figure stands in a picture, in points from the picture's bottom left corner.
struct Stance: Sendable, Equatable, Codable {
    var height: CGFloat
    var bottom: CGFloat
    /// The middle of its feet. More telling than the middle of everything, which an outstretched arm would move.
    var middle: CGFloat

    init(height: CGFloat, bottom: CGFloat, middle: CGFloat) { (self.height, self.bottom, self.middle) = (height, bottom, middle) }

    /// Measured on the first picture, where a figure usually stands still.
    init?(of frames: IconFrames, carry: Outfit.Carry? = nil) {
        guard let first = frames.images.first, let pixels = SpriteSheet.Pixels(first), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height)) else { return nil }
        if let carry {
            height = CGFloat(area.y.count) * carry.height / frames.scale
            bottom = (CGFloat(pixels.height - area.y.upperBound) + carry.foot.y * CGFloat(area.y.count)) / frames.scale
            middle = (CGFloat(area.x.lowerBound) + carry.foot.x * CGFloat(area.x.count)) / frames.scale
            return
        }
        let feet = pixels.feet(of: area)
        height = CGFloat(area.y.count) / frames.scale
        bottom = CGFloat(pixels.height - area.y.upperBound) / frames.scale
        middle = CGFloat(feet.x.lowerBound + feet.x.upperBound) / 2 / frames.scale
    }
}

/// An animation for an occasion, ready to take over from the icon's usual picture.
struct Act: Sendable {
    let frames: IconFrames
    /// Where it goes, measured from the bottom left of the icon's own square.
    let frame: CGRect
    /// How the figure stands in it, and how it moves on top of what is drawn.
    let stance: Stance
    let body: Choreography?
    let isOneWay: Bool
    var smooth: Film?
    var isGesture = false

    /// Where the feet are, measured from the middle of the picture.
    var foot: CGPoint { CGPoint(x: stance.middle - frame.width / 2, y: stance.bottom - frame.height / 2) }

    /// The outfit fills the icon and its margin. Its feet were measured from inside that margin.
    static func gesture(_ drawings: IconFrames, stance: Stance, film: Film? = nil) -> Act? {
        let frames: IconFrames
        if film != nil { frames = drawings } else {
            // One picture at rest, then drawings four to seven.
            guard drawings.images.count == 5 else { return nil }
            frames = IconFrames(images: Resting.gesture.map { drawings.images[$0.frame - 3] }, durations: Resting.gesture.map(\.seconds), scale: drawings.scale)
        }
        let margin = IconWindow.margin
        let own = Stance(height: stance.height, bottom: stance.bottom + margin, middle: stance.middle + margin)
        return Act(frames: frames, frame: CGRect(origin: CGPoint(x: -margin, y: -margin), size: frames.pointSize), stance: own, body: nil, isOneWay: false, smooth: film, isGesture: true)
    }

    /// Makes the figure as tall as the one it takes over from and puts it on the same spot. Fitted into the icon's square
    /// like any other picture, it would shrink whenever there is a sword or a jump in one of the frames.
    static func load(_ url: URL, pose: Pose? = nil, size: CGFloat, scale: CGFloat, takingOverFrom usual: Stance, like idle: URL? = nil, cartoon: Bool = false) throws -> Act {
        var frames = try IconLoader.load(url, size: size, scale: scale, background: .keep, cartoon: cartoon)
        // One that somebody brought along can be any length.
        let limit = pose?.rounds.map { Pose.longest / Double($0) } ?? .infinity
        frames = frames.hurried(within: limit)
        // One scale and anchor for the entire loop. Keep effects in the picture outside the stance.
        let carry = pose == .held ? idle.flatMap { Outfit.Carry(move: url, idle: $0) } : nil
        guard var own = Stance(of: frames, carry: carry), own.height > 0 else { throw IconProblem.unreadable }
        // On a special day there can be a hat. It goes on top, and nobody shrinks to make room for it.
        var body = 1.0
        if let idle, let pose, Pose.festive.contains(pose), Resting.applies(to: idle), let first = try? Outfit.pictures(url).first, let face = try? Outfit.pictures(idle) { body = Outfit.body(in: first, like: face) ?? 1 }
        let factor = min(max(usual.height / (own.height * body), 0.4), 4)
        if abs(factor - 1) > (carry == nil ? 0.02 : 0.005) {
            frames = try IconLoader.load(url, size: size * factor, scale: scale, background: .keep, cartoon: cartoon).hurried(within: limit)
            own = Stance(of: frames, carry: carry) ?? own
        }
        // The moves are written for the seven pictures of a sheet. An animation from somewhere else has its own.
        let dance = frames.durations.count == 7 ? pose.flatMap(Choreography.of) : nil
        return Act(frames: frames, frame: CGRect(origin: CGPoint(x: usual.middle - own.middle, y: usual.bottom - own.bottom), size: frames.pointSize), stance: own, body: dance, isOneWay: pose?.isOneWay == true)
    }
}

extension CALayer {
    /// Turn like a paper figure. A chart only slides across to follow the feet.
    func face(_ turned: Bool, animated: Bool, shift: CGFloat? = nil) {
        let next = shift.map { CATransform3DMakeTranslation($0, 0, 0) } ?? CATransform3DMakeScale(turned ? -1 : 1, 1, 1)
        if !animated { removeAnimation(forKey: "turn") }
        guard !CATransform3DEqualToTransform(transform, next) else { return }
        let now = presentation()?.transform ?? transform
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        transform = next
        guard animated else { return }
        let change = CABasicAnimation(keyPath: shift == nil ? "transform.scale.x" : "transform.translation.x")
        change.fromValue = shift == nil ? now.m11 : now.m41
        change.toValue = shift ?? next.m11
        change.duration = 0.3
        change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        add(change, forKey: "turn")
    }
}

/// A picture as it is on the screen at this moment, inside of the icon's own square.
@MainActor
struct Glimpse {
    let contents: Any, bounds: CGRect, position: CGPoint, transform: CATransform3D, gravity: CALayerContentsGravity, opacity: Float

    init?(_ layer: CALayer) {
        let now = layer.presentation() ?? layer
        guard let contents = now.contents else { return nil }
        (self.contents, bounds, position, transform, gravity, opacity) = (contents, now.bounds, now.position, now.transform, now.contentsGravity, now.opacity)
    }
}

/// Where animations for occasions play: a window of its own right above the icon. A wide slash or a high jump gets the room it
/// needs, while the icon takes up no more of the screen than before. Clicks go straight through it to the icon.
final class Stage: FloatingPanel {
    private let hook = CALayer()
    let turn = CALayer(), picture = CALayer()
    /// What was there a moment ago, going away over what plays now.
    private let trace = CALayer()
    /// When the film that plays now has begun, in the time of its picture.
    private var began = 0.0
    private var isOneWay = false
    private(set) var thruster: BackThruster?
    private weak var icon: IconView?

    init() {
        super.init(size: CGSize(width: 10, height: 10))
        takesKeys = false
        ignoresMouseEvents = true
        let view = NSView()
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.addSublayer(hook)
        hook.addSublayer(turn)
        turn.addSublayer(picture)
        trace.opacity = 0
        turn.addSublayer(trace)
        contentView = view
    }

    override func isAccessibilityElement() -> Bool { false }

    /// As solid as the icon it stands in for.
    var opacity: Float { get { hook.opacity } set { hook.opacity = newValue } }

    func face(like icon: IconView, _ act: Act, animated: Bool) {
        // The jet follows the bank, but he looks where the journey goes. A short way back tilts him without turning him round.
        if let thruster { turn.face(icon.goesLeft ?? thruster.facesLeft ?? icon.isTurned, animated: false); return }
        let shift = act.isOneWay ? icon.screenStance.middle - (act.frame.minX + act.stance.middle) : nil
        turn.face(icon.isTurned, animated: animated, shift: shift)
    }

    /// Swings from its top edge, just as the icon does. Whatever is at the feet then trails behind the movement.
    func lean(_ angle: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        hook.setValue(angle, forKeyPath: "transform.rotation.z")
        thruster?.lean(angle)
        if let thruster, let left = icon?.goesLeft ?? thruster.facesLeft, left != (turn.transform.m11 < 0) {
            turn.face(left, animated: false)
        }
    }

    /// Starts playing. Everything is handed to the window server at once, so this process sleeps while it runs.
    /// Returns how long it takes, or nil if it goes on until it is cleared.
    func play(_ act: Act, at place: CGRect, like icon: IconView, rounds: Int?, travel: CarryStyle = .still) -> Double? {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        thruster?.layer.removeFromSuperlayer()
        thruster = nil
        self.icon = icon
        // The drawings start from somebody who stands straight. He may be leaning, breathing in, or in the middle of something else.
        let last = Motion.isReduced || (act.isOneWay || isOneWay) && icon.isTurned ? nil : icon.isAway ? Glimpse(picture) : icon.glimpse
        isOneWay = act.isOneWay
        // A leap goes far beyond the picture it is drawn in.
        let room = act.body?.room(height: act.stance.height) ?? NSEdgeInsets(top: act.stance.height * 0.25, left: 0, bottom: 0, right: 0)
        // Leave room on both sides of the icon's middle so the window stays put when the figure turns.
        let half = place.width / 2
        let reach = act.isOneWay ? abs(icon.stance.middle - half) + max(act.stance.middle + room.left, act.frame.width - act.stance.middle + room.right)
            : max(half - act.frame.minX + room.left, act.frame.maxX - half + room.right)
        var area = CGRect(x: place.midX - reach, y: place.minY + act.frame.minY - room.bottom, width: 2 * reach, height: act.frame.height + room.top + room.bottom)
        var pivot = place.maxY
        if travel == .powered, !Motion.isReduced {
            // Rotate about the helmet, keeping the grip stable. Allow the whole picture and the plume to turn.
            let height = act.stance.height, sole = place.minY + act.frame.minY + act.stance.bottom
            pivot = sole + height * 0.73
            let center = act.frame.minX + act.stance.middle - half
            let radius = max(hypot(reach, max(pivot - area.minY, area.maxY - pivot)), abs(center) + 1.2 * height)
            area = CGRect(x: place.midX - radius, y: pivot - radius, width: 2 * radius, height: 2 * radius)
            let jet = BackThruster(at: CGPoint(x: center, y: sole + height * 0.43 - pivot), height: height)
            hook.insertSublayer(jet.layer, below: turn)
            thruster = jet
        } else if travel == .swing {
            // Out to both sides, as far as it leans and a little beyond, where the spring carries it.
            let far = sin(1.45 * IconView.mostSwing)
            area = area.insetBy(dx: -far * max(place.maxY - area.minY, area.maxY - place.maxY), dy: -far * reach)
        }
        setFrame(area.integral, display: false)
        hook.position = CGPoint(x: place.midX - frame.minX, y: pivot - frame.minY)
        turn.bounds = CGRect(origin: .zero, size: place.size)
        turn.position = CGPoint(x: 0, y: place.midY - pivot)
        face(like: icon, act, animated: false)
        put(act)
        // With Reduce Motion on, one telling picture from the middle is shown for a moment instead.
        let isStill = Motion.isReduced
        picture.contents = isStill ? act.frames.images[act.frames.images.count / 2] : act.frames.images.last
        guard !isStill else { return rounds.map { _ in 2.5 } }
        if let last { fade(last) }
        if let film = act.smooth { return play(film, act, rounds: rounds) }
        let foot = act.foot
        // An open-ended loop can also be previewed once, before a smoothed version is ready.
        let frames = rounds.map { act.frames.hurried(within: Pose.longest / Double(max(1, $0))) } ?? act.frames
        guard let animation = frames.animation() else {
            // A single picture at least jumps in.
            picture.add(Hop.animation(height: act.stance.height * 0.16, foot: foot), forKey: "body")
            return rounds.map { _ in 2.5 }
        }
        animation.repeatCount = rounds.map(Float.init) ?? .infinity
        picture.add(animation, forKey: "act")
        if let body = act.body?.animation(durations: frames.durations, height: act.stance.height, foot: foot) {
            body.repeatCount = animation.repeatCount
            picture.add(body, forKey: "body")
        }
        return rounds.map { frames.length * Double($0) }
    }

    private func put(_ act: Act) {
        for key in ["act", "again", "end", "body", "talk", "fade"] { picture.removeAnimation(forKey: key) }
        trace.removeAllAnimations()
        trace.contents = nil
        hook.removeAnimation(forKey: "upright")
        picture.frame = act.frame
        picture.contentsScale = act.frames.scale
    }

    private func fade(_ look: Glimpse) {
        (trace.contents, trace.bounds, trace.position, trace.transform, trace.contentsGravity) = (look.contents, look.bounds, look.position, look.transform, look.gravity)
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (look.opacity, 0, 0.12)
        trace.add(fade, forKey: "fade")
    }

    /// From wherever the loop is, back to the figure at rest. Returns how long that takes, or nil without drawings for it.
    func settle(_ act: Act) -> Double? {
        guard !Motion.isReduced, let film = act.smooth, film.timeline.swing != nil, let last = Glimpse(picture) else { return nil }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        // Not even in the air yet, he goes back from where he is.
        var gone = picture.convertTime(CACurrentMediaTime(), from: nil) - began, out = [Timeline.Step]()
        for step in film.timeline.first where gone > 0 { out.append(step); gone -= step.seconds }
        let end = film.frames(out.last?.picture.from == 0 ? out.reversed() : film.timeline.end)
        guard let animation = end.animation() else { return nil }
        put(act)
        if let thruster {
            // The jet is off. He comes upright on his own, and may turn round again like anybody else.
            thruster.layer.removeFromSuperlayer()
            self.thruster = nil
            let upright = CABasicAnimation(keyPath: "transform.rotation.z")
            (upright.fromValue, upright.toValue, upright.duration) = (hook.value(forKeyPath: "transform.rotation.z"), 0, end.length)
            upright.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            hook.add(upright, forKey: "upright")
        }
        fade(last)
        picture.contents = end.images.last
        animation.repeatCount = 1
        picture.add(animation, forKey: "end")
        return end.length
    }

    /// Goes, or comes. Whoever has left stays gone until something else plays here.
    func play(_ crossing: Crossing, at place: CGRect, like icon: IconView) -> Double {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        thruster?.layer.removeFromSuperlayer()
        thruster = nil
        self.icon = icon
        let act = crossing.act, room = crossing.room(height: act.stance.height), half = place.width / 2
        let reach = max(half - act.frame.minX + room.left, act.frame.maxX - half + room.right)
        setFrame(CGRect(x: place.midX - reach, y: place.minY + act.frame.minY - room.bottom, width: 2 * reach, height: act.frame.height + room.top + room.bottom).integral, display: false)
        hook.position = CGPoint(x: place.midX - frame.minX, y: place.maxY - frame.minY)
        turn.bounds = CGRect(origin: .zero, size: place.size)
        turn.position = CGPoint(x: 0, y: -place.height / 2)
        face(like: icon, act, animated: false)
        put(act)
        picture.contents = act.frames.images.first
        if let drawings = act.frames.animation() {
            drawings.repeatCount = 1
            drawings.fillMode = .forwards
            picture.add(drawings, forKey: "act")
        }
        for (key, animation) in zip(["body", "fade"], crossing.animations(foot: act.foot, height: act.stance.height)) { picture.add(animation, forKey: key) }
        return crossing.seconds
    }

    private func play(_ film: Film, _ act: Act, rounds: Int?) -> Double? {
        let line = film.timeline, first = film.frames(line.first), again = film.frames(line.again), end = film.frames(line.end)
        let repeats = rounds.map { max(0, $0 - 1) }
        let length = line.length(rounds: rounds ?? 1)
        let pace = line.pace(rounds: rounds)
        let start = picture.convertTime(CACurrentMediaTime(), from: nil)
        began = start
        picture.contents = first.images.first
        func show(_ frames: IconFrames, _ key: String, after: Double, count: Float = 1) {
            guard count > 0, let animation = frames.animation() else { return }
            animation.beginTime = start + after * pace
            animation.duration *= pace
            animation.repeatCount = count
            picture.add(animation, forKey: key)
        }
        show(first, "act", after: 0)
        show(again, "again", after: first.length, count: repeats.map(Float.init) ?? .infinity)
        if let repeats { show(end, "end", after: first.length + again.length * Double(repeats)) }
        if let body = act.body?.animation(durations: line.beats, height: act.stance.height, foot: act.foot) {
            body.beginTime = start + line.lead * pace
            body.duration *= pace
            body.repeatCount = rounds.map(Float.init) ?? .infinity
            picture.add(body, forKey: "body")
        } else if line.beats.count == 1 {
            picture.add(Hop.animation(height: act.stance.height * 0.16, foot: act.foot), forKey: "body")
        }
        return rounds.map { _ in min(length, Pose.longest) }
    }

    /// The figure talks while it does whatever it is doing.
    func speak(for seconds: Double, _ act: Act) {
        picture.add(Talking.animation(for: seconds, foot: act.foot), forKey: "talk")
    }

    func clear() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        thruster?.layer.removeFromSuperlayer()
        thruster = nil
        hook.removeAnimation(forKey: "upright")
        for layer in [picture, trace] { layer.removeAllAnimations(); layer.contents = nil }
    }
}
