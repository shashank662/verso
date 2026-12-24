import AppKit
import QuartzCore

/// How a figure stands in a picture, in points from the picture's bottom left corner.
struct Stance: Sendable, Equatable {
    var height: CGFloat
    var bottom: CGFloat
    /// The middle of its feet. More telling than the middle of everything, which an outstretched arm would move.
    var middle: CGFloat

    init(height: CGFloat, bottom: CGFloat, middle: CGFloat) { (self.height, self.bottom, self.middle) = (height, bottom, middle) }

    /// Measured on the first picture, where a figure usually stands still.
    init?(of frames: IconFrames) {
        guard let first = frames.images.first, let pixels = SpriteSheet.Pixels(first), let area = pixels.content(in: (0..<pixels.width, 0..<pixels.height)) else { return nil }
        let feet = pixels.content(in: (area.x, area.y.upperBound - max(1, area.y.count / 10)..<area.y.upperBound)) ?? area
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

    /// Where the feet are, measured from the middle of the picture.
    var foot: CGPoint { CGPoint(x: stance.middle - frame.width / 2, y: stance.bottom - frame.height / 2) }

    /// Makes the figure as tall as the one it takes over from and puts it on the same spot. Fitted into the icon's square
    /// like any other picture, it would shrink whenever there is a sword or a jump in one of the frames.
    static func load(_ url: URL, pose: Pose? = nil, size: CGFloat, scale: CGFloat, takingOverFrom usual: Stance) throws -> Act {
        var frames = try IconLoader.load(url, size: size, scale: scale, background: .keep)
        // One that somebody brought along can be any length.
        let limit = pose?.rounds.map { Pose.longest / Double($0) } ?? .infinity
        frames = frames.hurried(within: limit)
        guard var own = Stance(of: frames), own.height > 0 else { throw IconProblem.unreadable }
        let factor = min(max(usual.height / own.height, 0.4), 4)
        if abs(factor - 1) > 0.02 {
            frames = try IconLoader.load(url, size: size * factor, scale: scale, background: .keep).hurried(within: limit)
            own = Stance(of: frames) ?? own
        }
        // The moves are written for the seven pictures of a sheet. An animation from somewhere else has its own.
        let body = frames.durations.count == 7 ? pose.flatMap(Choreography.of) : nil
        return Act(frames: frames, frame: CGRect(origin: CGPoint(x: usual.middle - own.middle, y: usual.bottom - own.bottom), size: frames.pointSize), stance: own, body: body)
    }
}

/// Where animations for occasions play: a window of its own right above the icon. A wide slash or a high jump gets the room it
/// needs, while the icon takes up no more of the screen than before. Clicks go straight through it to the icon.
final class Stage: FloatingPanel {
    private let picture = CALayer()

    init() {
        super.init(size: CGSize(width: 10, height: 10))
        takesKeys = false
        hasShadow = false
        ignoresMouseEvents = true
        let view = NSView()
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.addSublayer(picture)
        contentView = view
    }

    override func isAccessibilityElement() -> Bool { false }

    /// As solid as the icon it stands in for.
    var opacity: Float { get { picture.opacity } set { picture.opacity = newValue } }

    /// Starts playing. Everything is handed to the window server at once, so this process sleeps while it runs.
    /// Returns how long it takes, or nil if it goes on until it is cleared.
    func play(_ act: Act, at place: CGPoint, rounds: Int?) -> Double? {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        // A leap goes far beyond the picture it is drawn in.
        let room = act.body?.room(height: act.stance.height) ?? NSEdgeInsets(top: act.stance.height * 0.25, left: 0, bottom: 0, right: 0)
        setFrame(CGRect(x: place.x + act.frame.minX - room.left, y: place.y + act.frame.minY - room.bottom, width: act.frame.width + room.left + room.right, height: act.frame.height + room.top + room.bottom), display: false)
        for key in ["act", "body"] { picture.removeAnimation(forKey: key) }
        picture.frame = CGRect(origin: CGPoint(x: room.left, y: room.bottom), size: act.frame.size)
        picture.contentsScale = act.frames.scale
        // With Reduce Motion on, one telling picture from the middle is shown for a moment instead.
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        picture.contents = isStill ? act.frames.images[act.frames.images.count / 2] : act.frames.images.last
        guard !isStill else { return rounds.map { _ in 2.5 } }
        let foot = act.foot
        guard let animation = act.frames.animation() else {
            // A single picture at least jumps in.
            picture.add(Hop.animation(height: act.stance.height * 0.16, foot: foot), forKey: "body")
            return rounds.map { _ in 2.5 }
        }
        animation.repeatCount = rounds.map(Float.init) ?? .infinity
        picture.add(animation, forKey: "act")
        if let body = act.body?.animation(durations: act.frames.durations, height: act.stance.height, foot: foot) {
            body.repeatCount = animation.repeatCount
            picture.add(body, forKey: "body")
        }
        return rounds.map { act.frames.length * Double($0) }
    }

    /// The figure talks while it does whatever it is doing.
    func speak(for seconds: Double, _ act: Act) {
        picture.add(Talking.animation(for: seconds, foot: act.foot), forKey: "talk")
    }

    func clear() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        picture.removeAllAnimations()
        picture.contents = nil
    }
}
