import AppKit
import QuartzCore

/// One character goes and the next one comes. Whoever is leaving plays the end of the goodbye they already have, and whoever is
/// coming travels in the way they do in somebody's hand. Without such drawings the usual picture makes the same way by itself.
struct Crossing: Sendable {
    static let goodbye = 1.5, entrance = 1.1

    let act: Act
    let leaves: Bool
    /// The drawings already show the whole way out. They only have to be gone at the end.
    var isDrawn = false
    /// The built-in spider doesn't walk. It goes up its thread and comes down again.
    var hangs = false
    var seconds: Double { leaves ? Self.goodbye : Self.entrance }

    /// Nobody checks a watch before making room for somebody else: it starts with the wave. The script has it in the third
    /// of seven pictures, and a finer sheet has it at the same moment. Any other animation is played whole.
    static func leaving(_ act: Act) -> Crossing {
        let count = act.frames.images.count, skipped = [7, 8, 14, 15, 16].contains(count) ? count * 2 / 7 : 0
        let frames = act.smooth.map { film in film.frames(film.timeline.first.filter { $0.picture.from > skipped }) }
            ?? IconFrames(images: Array(act.frames.images[skipped...]), durations: Array(act.frames.durations[skipped...]), scale: act.frames.scale)
        return Crossing(act: act.showing(frames, for: goodbye), leaves: true, isDrawn: frames.isAnimated)
    }

    static func arriving(_ act: Act) -> Crossing {
        // A film ends with the way back to the figure at rest, which is what stands there next.
        let film = act.smooth.map { film in film.frames(film.timeline.first.filter { $0.picture.from >= 1 } + film.timeline.end) }
        return Crossing(act: act.showing(film ?? act.frames, for: entrance, cut: true), leaves: false)
    }

    struct Key: Equatable { var at, x, y, size, stretch, opacity: Double }

    /// Distances are parts of the figure's height. Forward is to the right, as in the drawings.
    var way: [Key] {
        func key(_ at: Double, x: Double = 0, y: Double = 0, size: Double = 1, stretch: Double = 0, opacity: Double = 1) -> Key {
            Key(at: at, x: x, y: y, size: size, stretch: stretch, opacity: opacity)
        }
        if leaves {
            if isDrawn { return [key(0), key(0.82), key(1, opacity: 0)] }
            if hangs { return [key(0), key(0.25, y: -0.07, stretch: 0.03), key(0.75, y: 0.6), key(1, y: 0.95, opacity: 0)] }
            return [key(0), key(0.25, x: -0.05, stretch: -0.07), key(0.75, x: 0.7, y: 0.22, size: 0.6), key(1, x: 1.1, y: 0.35, size: 0.35, opacity: 0)]
        }
        let landing = [key(0.86, stretch: -0.07), key(0.94, stretch: 0.02), key(1)]
        if hangs { return [key(0, y: 0.95, opacity: 0), key(0.2, y: 0.7), key(0.74, y: -0.06, stretch: 0.03), key(0.88, y: 0.02), key(1)] }
        return [key(0, x: -1.1, y: 0.35, size: 0.35, opacity: 0), key(0.2, x: -0.8, y: 0.32, size: 0.5), key(0.76)] + landing
    }

    func animations(foot: CGPoint, height: Double) -> [CAKeyframeAnimation] {
        let move = CAKeyframeAnimation(keyPath: "transform"), fade = CAKeyframeAnimation(keyPath: "opacity")
        move.values = way.map { key in
            var place = CATransform3DMakeTranslation(foot.x + key.x * height, foot.y + key.y * height, 0)
            place = CATransform3DScale(place, key.size * (1 - key.stretch * 0.55), key.size * (1 + key.stretch), 1)
            return NSValue(caTransform3D: CATransform3DTranslate(place, -foot.x, -foot.y, 0))
        }
        fade.values = way.map(\.opacity)
        move.calculationMode = .linear
        for animation in [move, fade] {
            animation.keyTimes = way.map { NSNumber(value: $0.at) }
            animation.timingFunctions = way.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
            animation.duration = seconds
            // The next one may take a moment to be read. Until then the place stays empty.
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        return [move, fade]
    }

    /// The room the way takes around the picture.
    func room(height: Double) -> NSEdgeInsets {
        let side = (way.map { abs($0.x) }.max() ?? 0) * height, up = (way.map(\.y).max() ?? 0) * height
        return NSEdgeInsets(top: up + 0.1 * height, left: side + 0.1 * height, bottom: 0.12 * height, right: side + 0.1 * height)
    }
}

extension Act {
    /// Other drawings of the same figure, over after exactly this long.
    fileprivate func showing(_ drawings: IconFrames, for seconds: Double, cut: Bool = false) -> Act {
        var frames = drawings
        // A loop that somebody brought along can go on for long. It keeps its own pace, and the landing ends it. A goodbye is never
        // cut: at its end he leaves.
        if cut, frames.length > 2 * seconds {
            var shown = [Double]()
            for each in frames.durations {
                let left = seconds - shown.reduce(0, +)
                if left <= 0 { break }
                shown.append(min(each, left))
            }
            frames = IconFrames(images: Array(frames.images.prefix(shown.count)), durations: shown, scale: frames.scale)
        }
        let pace = frames.length > 0 ? seconds / frames.length : 1
        let paced = IconFrames(images: frames.images, durations: frames.durations.map { $0 * pace }, scale: frames.scale)
        return Act(frames: paced, frame: frame, stance: stance, body: nil, isOneWay: isOneWay)
    }
}
