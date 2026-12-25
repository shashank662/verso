import AppKit

/// A separate click-through window so the next dialog can begin at once.
final class Parting: FloatingPanel {
    init(_ picture: NSView, at place: CGRect, tip: CGPoint, thrown push: CGVector?, style: Farewell) {
        let spread: CGFloat = push == nil ? 72 : 150, frame = place.insetBy(dx: -spread, dy: -spread)
        super.init(size: frame.size)
        takesKeys = false
        ignoresMouseEvents = true
        hasShadow = false
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        contentView = view
        setFrame(frame, display: false)
        picture.setFrameOrigin(CGPoint(x: spread, y: spread))
        view.addSubview(picture)
        guard let layer = view.layer, let paper = picture.layer else { return }
        let wind: CGVector
        if let push {
            let fast = max(hypot(push.dx, push.dy), 1)
            wind = CGVector(dx: push.dx / fast * 120, dy: push.dy / fast * 120)
            let move = CABasicAnimation(keyPath: "transform")
            let middle = CGPoint(x: place.width / 2, y: place.height / 2)
            let turn = Balloon.shrunk(to: middle, 0.92, turned: push.dx > 0 ? -0.16 : 0.16)
            move.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
            move.toValue = NSValue(caTransform3D: CATransform3DConcat(turn, CATransform3DMakeTranslation(wind.dx, wind.dy, 0)))
            move.timingFunction = CAMediaTimingFunction(name: .easeOut)
            move.duration = 0.32
            paper.add(move, forKey: "throw")
        } else {
            wind = CGVector(dx: tip.x > place.width / 2 ? -76 : 76, dy: 40)
            // The soft edge moves across the ink, in step with the little shapes lifting off it.
            let mask = CAGradientLayer(), width = place.width
            mask.frame = CGRect(x: -width, y: 0, width: 2 * width, height: place.height)
            mask.colors = [CGColor.clear, CGColor.black]
            mask.locations = [0.38, 0.5]
            mask.startPoint = CGPoint(x: 0, y: 0.42)
            mask.endPoint = CGPoint(x: 1, y: 0.58)
            let wipe = CABasicAnimation(keyPath: "position.x")
            if wind.dx < 0 {
                mask.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
                (wipe.fromValue, wipe.toValue) = (width * 1.08, -width * 0.32)
            } else {
                (wipe.fromValue, wipe.toValue) = (-width * 0.08, width * 1.32)
            }
            wipe.duration = 0.36
            paper.mask = mask
            mask.add(wipe, forKey: "wipe")
        }
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        (fade.values, fade.keyTimes, fade.duration) = ([1, 0.92, 0], [0, 0.44, 1], push == nil ? 0.36 : 0.32)
        paper.opacity = 0
        paper.add(fade, forKey: "part")
        style.scatter(on: layer, in: picture.frame.insetBy(dx: Balloon.room + 8, dy: Balloon.room + 5), wind: wind)
    }

    func go() {
        displayIfNeeded()
        orderFrontRegardless()
        CATransaction.flush()
        Task { try? await Task.sleep(for: .milliseconds(1150)); orderOut(nil); contentView = nil }
    }
}
