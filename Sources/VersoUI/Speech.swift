import AppKit
import VersoCore
import SwiftUI

/// What Verso says, in a dialog over its head: painted into the air, or in a speech bubble.
struct SpeechNote: Identifiable, Equatable {
    struct Choice: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var isMain = false
        /// Whether pressing it settles the matter. A reminder that could not be ticked off, because the disk is full for
        /// example, must not vanish along with its bubble. Those go by themselves once the reminder has really changed.
        var closes = true
        var action: @MainActor () -> Void
        static func == (a: Choice, b: Choice) -> Bool { a.id == b.id }
    }
    var id = UUID()
    var title: String
    var text = ""
    var details: [Detail] = []
    var tint: Color?
    var choices: [Choice] = []
    /// Seconds until it goes away by itself. nil waits for an answer.
    var lasts: Double?
    /// Shows today's open items under the text.
    var isWrapUp = false
    /// The special day it is about. What there is to see comes and goes with it.
    var festival: Festival?
    /// The reminders this is about, as they were when they rang. Once those have changed, the note is out of date.
    var reminders: [Reminder] = []
    /// The alerts this is about.
    var alerts: [Int] = []
    /// What it says from the calendars. It is only there for as long as that may be said: not when it is over or deleted, and
    /// nothing personal while work is on.
    var mentions: [Mention] = []
    /// The answer of an assistant this is about.
    var answer: Int?
    /// About this very moment, so it doesn't wait until somebody is done with something else.
    var isUrgent: Bool { isWrapUp || !reminders.isEmpty || mentions.contains { $0.start != nil } }
    /// Has been said out loud. When it comes back, after the icon was moved for example, it is simply there again.
    var isSaid = false
    /// Was already waiting when the panel was opened. It waits on until the panel closes, instead of covering it.
    var isAside = false
    static func == (a: SpeechNote, b: SpeechNote) -> Bool { a.id == b.id }
    /// Every dialog has brush strokes of its own.
    var seed: UInt64 { UInt64(truncatingIfNeeded: id.hashValue) }

    /// The parts that are said, in this order. What there is to press is there from the start.
    fileprivate var parts: [String] { [title, text] + details.prefix(3).map { "\($0.label)  \($0.value)" } }
    private var letters: Int { parts.reduce(0) { $0 + $1.count } }

    /// How long it takes to say. Quicker than a voice, or reading along would be a wait.
    var speakingTime: Double { min(max(Double(letters) / 62, 0.5), 2.4) }
}

/// Shows a text as far as it has been said. The last few letters are still floating into place.
private struct SpokenWords: TextRenderer {
    static let everything = 1_000_000.0
    /// How many letters.
    var said: Double
    var animatableData: Double { get { said } set { said = newValue } }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard said < Self.everything else { for line in layout { context.draw(line) }; return }
        var index = 0.0
        for line in layout {
            for run in line {
                for letter in run {
                    let shown = min(max((said - index) / 6, 0), 1)
                    index += 1
                    guard shown > 0 else { return }
                    guard shown < 1 else { context.draw(letter); continue }
                    var soft = context
                    soft.opacity = shown
                    soft.translateBy(x: 0, y: 3 * (1 - shown))
                    soft.draw(letter)
                }
            }
        }
    }
}

/// What is written in the bubble.
struct SpeechBubble: View {
    static let corner: CGFloat = 16
    let note: SpeechNote
    let model: AppModel
    /// Whether it is being said right now, word by word. Otherwise all of it is simply there.
    var isSpoken = false
    var isPainted = false
    let close: () -> Void
    /// This one and everything behind it.
    var clearAll: () -> Void = {}
    /// Something was pressed, and Verso is about to do it.
    var answered: () -> Void = {}
    /// A hand has hold of it and moves, or lets go.
    var dragged: (_ isOver: Bool) -> Void = { _ in }
    var showAll: () -> Void = {}
    var resized: () -> Void = {}
    @State private var said = 0.0
    @State private var isSaid = false
    @State private var isReady = false
    /// The brush is a moment ahead of the words.
    private var pause: Double { isPainted ? 0.26 : 0 }

    /// The part of the text up to here belongs to what was said before it.
    private func words(_ part: Int) -> SpokenWords {
        guard isSpoken, !isSaid else { return SpokenWords(said: SpokenWords.everything) }
        return SpokenWords(said: said - Double(note.parts.prefix(part).reduce(0) { $0 + $1.count }))
    }

    private func press(_ choice: SpeechNote.Choice) {
        if choice.isMain { answered() }
        choice.action()
        if choice.closes { close() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let tint = note.tint, !isPainted { Circle().fill(tint).frame(width: 7, height: 7) }
                Text(note.title).font(isPainted ? .system(size: 14.5, weight: .semibold, design: .serif) : .system(size: 13.5, weight: .semibold, design: .rounded)).textRenderer(words(0)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if model.notesWaiting > 0 {
                    Button("Clear all \(model.notesWaiting + 1)", action: clearAll).buttonStyle(.plain).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1).fixedSize()
                        .help("\(model.notesWaiting) more after this one. All of it stays in its list")
                }
                IconButton(symbol: "xmark", name: "Dismiss", tint: Theme.ink3, size: 18, action: close)
            }
            if !note.text.isEmpty { Text(note.text).font(.system(size: 12.5)).foregroundStyle(Theme.ink2).textRenderer(words(1)).lineLimit(4).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(note.details.prefix(3).enumerated()), id: \.offset) { i, detail in
                Text("\(Text(detail.label).foregroundStyle(Theme.ink3))  \(Text(detail.value).foregroundStyle(Theme.ink2))").font(.system(size: 11)).textRenderer(words(2 + i)).lineLimit(1)
            }
            if note.isWrapUp { WrapUpList(model: model, showAll: showAll) }
            if !note.choices.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(Array(note.choices.enumerated()), id: \.element.id) { i, choice in
                        let button = Button(choice.title) { press(choice) }
                        if isPainted {
                            // One dab after the other.
                            button.buttonStyle(DabButtonStyle(isMain: choice.isMain, seed: note.seed &+ UInt64(i)))
                                .scaleEffect(isReady ? 1 : 0.7, anchor: .leading).opacity(isReady ? 1 : 0)
                                .animation(.spring(duration: 0.34, bounce: 0.3).delay(0.2 + 0.07 * Double(i)), value: isReady)
                        } else if choice.isMain { button.buttonStyle(PrimaryButtonStyle()) } else { button.buttonStyle(QuietButtonStyle()) }
                    }
                }
                .padding(.top, 3)
            }
        }
        .padding(.leading, isPainted ? Brush.margin : 15).padding(.trailing, isPainted ? Brush.margin : 11).padding(.vertical, isPainted ? 11 : 10)
        .frame(width: (note.isWrapUp ? 300 : 246) + (isPainted ? 32 : 0))
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 7, coordinateSpace: .global).onChanged { _ in dragged(false) }.onEnded { _ in dragged(true) })
        .foregroundStyle(Theme.ink)
        .environment(\.accent, model.accent).tint(model.accent.color)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in resized() }
        .accessibilityElement(children: .contain)
        .task {
            guard isSpoken, !isSaid else { var now = Transaction(); now.disablesAnimations = true; withTransaction(now) { isReady = true }; return }
            isReady = true
            withAnimation(.linear(duration: note.speakingTime).delay(pause)) { said = Double(note.parts.reduce(0) { $0 + $1.count }) + 6 }
            try? await Task.sleep(for: .seconds(note.speakingTime + pause + 0.05))
            isSaid = true
        }
    }
}

// MARK: The bubble

/// What is around the words: a few strokes of paint with a line that leads to whoever is speaking, or a bubble with a tail.
///
/// It is solid and not made of glass like the other windows. It has to be readable at a glance over anything, however see-through
/// the panel is, and it belongs to the character more than to the Mac.
final class Balloon: NSView {
    /// On which side of the words the speaker is.
    enum Side { case below, above, left, right }
    nonisolated static let tail = CGSize(width: 26, height: 14)
    /// See-through space all around, for whatever reaches beyond the box: the tail, loose bristles and the shadow.
    static let room: CGFloat = 44

    private(set) var content: NSView?
    // The view that pops up. A part of its own, because a window's outermost view is not Verso's to transform.
    private var cloud = NSView(), shape = CAShapeLayer(), line = CAShapeLayer()
    private(set) var side = Side.below
    /// Where the speaker's mouth is, in this view.
    private(set) var tip = CGPoint.zero
    /// Colours the outline, or the line under the paint.
    var tint: NSColor? { didSet { repaint() } }
    /// The number that makes the strokes. nil for a bubble.
    var paint: UInt64? { didSet { if paint != oldValue { surface = nil; lay() } } }
    /// The strokes for a box of this size, since they take a moment to make.
    private var surface: (size: CGSize, path: CGPath)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        prepare()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Created in code only") }

    private func prepare() {
        (cloud, shape, line) = (NSView(), CAShapeLayer(), CAShapeLayer())
        cloud.wantsLayer = true
        cloud.autoresizesSubviews = false
        addSubview(cloud)
        shape.zPosition = -1
        shape.lineJoin = .round
        line.zPosition = -2
        cloud.layer?.addSublayer(line)
        cloud.layer?.addSublayer(shape)
    }

    /// Hands over the picture with everything in it, and starts again with an empty one.
    func detach() -> NSView {
        let old = cloud
        old.removeFromSuperview()
        content = nil
        prepare()
        return old
    }

    func fill(with view: NSView?) {
        content?.removeFromSuperview()
        content = view
        if let view { cloud.addSubview(view) }
        lay()
    }

    /// `mouth` in this view's own coordinates.
    func point(at mouth: CGPoint, side: Side) {
        (tip, self.side) = (mouth, side)
        lay()
    }

    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); lay() }

    var body: CGRect { bounds.insetBy(dx: Self.room, dy: Self.room) }
    var route: (path: CGPath, width: CGFloat) { Brush.route(body, side: side, tip: tip) }

    private func lay() {
        // In the middle of being painted it would now be the wrong way.
        if cloud.frame != bounds { cloud.layer?.mask = nil }
        cloud.frame = bounds
        guard body.width > 40, body.height > 20 else { return }
        content?.frame = body
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        (shape.frame, line.frame) = (bounds, bounds)
        if let paint {
            if surface?.size != body.size { surface = (body.size, Brush.surface(CGRect(origin: .zero, size: body.size), seed: paint)) }
            var place = CGAffineTransform(translationX: body.minX, y: body.minY)
            shape.path = surface?.path.copy(using: &place)
            line.path = Brush.line(body, side: side, tip: tip, seed: paint)
            shape.lineWidth = 1
        } else {
            shape.path = Self.outline(body.insetBy(dx: 0.75, dy: 0.75), corner: SpeechBubble.corner, side: side, tip: tip)
            line.path = nil
            shape.lineWidth = 1.5
        }
        shape.shadowPath = paint == nil ? nil : shape.path
        repaint()
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); repaint() }

    func repaint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, tones = isDark ? Look.shared.tones.dark : Look.shared.tones.light
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        shape.fillColor = Theme.hex(tones.raised).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = tint ?? Theme.hex(tones.accent)
            line.fillColor = color.cgColor
            // A thin rim lifts the paint off a background of the same colour.
            shape.strokeColor = paint == nil ? color.withAlphaComponent(0.75).cgColor : Theme.hex(tones.ink).withAlphaComponent(0.13).cgColor
        }
        (shape.shadowColor, shape.shadowOpacity, shape.shadowRadius, shape.shadowOffset) = (.black, paint == nil ? 0 : isDark ? 0.42 : 0.2, 9, CGSize(width: 0, height: -3))
    }

    /// The colours its flakes have.
    var colors: [CGColor] { [shape.fillColor, line.fillColor].compactMap { $0 } }

    // MARK: Painting it

    /// Paints it on, from the figure back and forth. Handed to the window server, so it stays smooth whatever this app is doing.
    func brushOn() {
        guard let layer = cloud.layer, !Motion.isReduced else { fadeIn(); return }
        let route = route, mask = CAShapeLayer(), stroke = CABasicAnimation(keyPath: "strokeEnd")
        (mask.frame, mask.path) = (cloud.bounds, route.path)
        (mask.fillColor, mask.strokeColor, mask.lineWidth, mask.lineJoin, mask.lineCap) = (nil, .black, route.width, .round, .round)
        (stroke.fromValue, stroke.toValue, stroke.duration) = (0, 1, min(0.26 + 0.11 * Double(Brush.rows(in: body)), 0.8))
        stroke.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.4, 0.35, 1)
        stroke.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        CATransaction.begin(); defer { CATransaction.commit() }
        CATransaction.setCompletionBlock { [weak layer, weak mask] in if let mask, layer?.mask === mask { layer?.mask = nil } }
        mask.add(stroke, forKey: "paint")
        layer.mask = mask
    }

    func fadeIn() {
        let appear = CABasicAnimation(keyPath: "opacity")
        (appear.fromValue, appear.toValue, appear.duration) = (0, 1, 0.12)
        cloud.layer?.add(appear, forKey: "appear")
    }

    /// A rounded box, drawn in one line with the tail.
    static func outline(_ box: CGRect, corner: CGFloat, side: Side, tip: CGPoint) -> CGPath {
        let path = CGMutablePath(), corner = min(corner, box.height / 2), half = tail.width / 2
        /// Goes along one edge from the middle of the box's previous corner, with a detour to the speaker if it is that edge.
        func edge(_ here: Side, _ end: CGPoint, _ next: CGPoint) {
            if here == side {
                let isLevel = side == .below || side == .above, low = isLevel ? box.minX : box.minY, high = isLevel ? box.maxX : box.maxY
                let middle = min(max(isLevel ? tip.x : tip.y, low + corner + half + 2), high - corner - half - 2)
                // The direction this edge is drawn in.
                let way: CGFloat = isLevel ? (end.x > box.midX ? 1 : -1) : (end.y > box.midY ? 1 : -1)
                /// A place along the edge, and how far out from it towards the speaker.
                func spot(_ along: CGFloat, _ out: CGFloat = 0) -> CGPoint {
                    let far = out * (isLevel ? tip.y - end.y : tip.x - end.x)
                    return isLevel ? CGPoint(x: middle + along * way, y: end.y + far) : CGPoint(x: end.x + far, y: middle + along * way)
                }
                // Drawn like in a comic: full where it leaves the box, and then to a point.
                path.addLine(to: spot(-half))
                path.addQuadCurve(to: tip, control: spot(-half * 0.36, 0.22))
                path.addQuadCurve(to: spot(half), control: spot(half * 0.36, 0.22))
            }
            path.addArc(tangent1End: end, tangent2End: next, radius: corner)
        }
        let (a, b, c, d) = (CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY))
        path.move(to: CGPoint(x: box.minX + corner, y: box.minY))
        edge(.below, b, c); edge(.right, c, d); edge(.above, d, a); edge(.left, a, b)
        path.closeSubpath()
        return path
    }

    // MARK: Popping up

    /// Shoots out of the speaker's mouth and swings into its size. Handed to the window server, so it stays smooth whatever
    /// this app is doing.
    func pop() {
        fadeIn()
        guard let layer = cloud.layer, !Motion.isReduced else { return }
        let grow = CASpringAnimation(perceptualDuration: 0.38, bounce: 0.34)
        grow.keyPath = "transform"
        grow.fromValue = NSValue(caTransform3D: scaled(0.25)); grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        grow.duration = grow.settlingDuration
        grow.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        layer.add(grow, forKey: "grow")
    }

    /// Scales around the tip of the tail. A view's layer turns around its corner, so the tip is brought back to where it was.
    private func scaled(_ scale: CGFloat) -> CATransform3D {
        CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(tip.x, tip.y, 0), scale, scale, 1), -tip.x, -tip.y, 0)
    }
}

/// The window of the dialog. Everything around it lets clicks through to what is underneath.
final class SpeechWindow: FloatingPanel {
    let balloon = Balloon()

    init() {
        super.init(size: CGSize(width: 300, height: 80))
        takesKeys = false
        hasShadow = false
        title = "Verso says"
        contentView = balloon
    }

    /// `speaker` is the figure it belongs to, and `busy` an area that should stay free if there is any other way. `paint` is the
    /// number for its strokes, or nil for a bubble. What has been said before is simply there again.
    func say(_ view: NSView, tint: NSColor?, paint: UInt64?, isNew: Bool, speaker: CGRect, in screen: CGRect, avoiding busy: CGRect?) {
        let isUp = isVisible
        letGoOfIt()
        balloon.paint = paint
        balloon.fill(with: view)
        balloon.tint = tint
        fit(speaker: speaker, in: screen, avoiding: busy)
        guard !isUp else { return }
        animationBehavior = .none
        balloon.layoutSubtreeIfNeeded()
        orderFrontRegardless()
        if !isNew { balloon.fadeIn() } else if paint == nil { balloon.pop() } else { balloon.brushOn() }
    }

    func fit(speaker: CGRect, in screen: CGRect, avoiding busy: CGRect?) {
        // Not while a hand has hold of it.
        guard let content = balloon.content, grip == nil else { return }
        swing.stop()
        content.layoutSubtreeIfNeeded()
        let spot = Placement.speech(size: content.fittingSize, speaker: speaker, in: screen, avoiding: busy, gap: balloon.paint == nil ? Balloon.tail.height + 2 : Brush.reach)
        let place = spot.box.insetBy(dx: -Balloon.room, dy: -Balloon.room)
        setFrame(place, display: false)
        balloon.point(at: CGPoint(x: spot.tip.x - place.minX, y: spot.tip.y - place.minY), side: spot.side)
        displayIfNeeded()
    }

    // MARK: Taking it away

    enum Farewell: Equatable {
        /// By itself, or because it was closed.
        case blown
        /// Verso does something with it, so the paint flies to him.
        case taken
        /// Thrown away by hand, this fast.
        case flicked(CGVector)
    }

    /// Wipes the paint off. The window is gone at once, and only what is left of the paint takes a moment longer.
    func wipe(_ how: Farewell, speaker: CGRect) {
        guard isVisible else { return }
        guard balloon.paint != nil, !Motion.isReduced else { leave(); return }
        let wind: CGVector
        switch how {
        case .blown: wind = CGVector(dx: speaker.midX > frame.midX ? -85 : 85, dy: 46)
        case .taken: wind = CGVector(dx: (speaker.midX - frame.midX) * 1.5, dy: (speaker.midY - frame.midY) * 1.5)
        case .flicked(let push):
            let fast = max(hypot(push.dx, push.dy), 1), usual = min(max(fast, 160), 420)
            wind = CGVector(dx: push.dx / fast * usual, dy: push.dy / fast * usual)
        }
        let route = balloon.route, colors = balloon.colors, place = frame
        let flakes = Flakes(balloon.detach(), at: place, colors: colors, route: route, wind: wind)
        flakes.fly()
        letGoOfIt()
        animationBehavior = .none
        orderOut(nil)
    }

    // MARK: Flicking it away

    private var grip: (hand: CGPoint, origin: CGPoint)?
    private var speed = HandSpeed()
    private let swing = Motion()

    private func letGoOfIt() { grip = nil; swing.stop() }

    /// Follows the hand exactly.
    func drag(to hand: CGPoint, at time: TimeInterval) {
        if grip == nil {
            swing.stop()
            grip = (hand, frame.origin)
            speed.forget()
        }
        guard let grip else { return }
        speed.add(hand, at: time)
        setFrameOrigin(CGPoint(x: grip.origin.x + hand.x - grip.hand.x, y: grip.origin.y + hand.y - grip.hand.y))
    }

    /// Returns the way it was thrown, if it was. Otherwise it swings back to where it belongs.
    func letGo(at time: TimeInterval) -> CGVector? {
        guard let grip else { return nil }
        self.grip = nil
        let push = speed.velocity(at: time), way = CGVector(dx: frame.minX - grip.origin.x, dy: frame.minY - grip.origin.y)
        if hypot(push.dx, push.dy) > 420 { return push }
        if hypot(way.dx, way.dy) > 120 { return CGVector(dx: way.dx * 1.6, dy: way.dy * 1.6) }
        guard !Motion.isReduced, isVisible else { setFrameOrigin(grip.origin); return nil }
        var x = Sprung(frame.minX, spring: .lively), y = Sprung(frame.minY, spring: .lively)
        x.aim(at: grip.origin.x, now: 0, velocity: push.dx)
        y.aim(at: grip.origin.y, now: 0, velocity: push.dy)
        swing.run(on: balloon) { [weak self] _, now in
            x.advance(to: now); y.advance(to: now)
            let isThere = x.isAtRest() && y.isAtRest()
            self?.setFrameOrigin(isThere ? grip.origin : CGPoint(x: x.value, y: y.value))
            return !isThere
        }
        return nil
    }
}

extension Placement {
    /// A speech bubble: its box, where its tail ends, and on which side of the box the speaker is.
    struct Spot: Equatable { var box: CGRect, tip: CGPoint, side: Balloon.Side }

    /// Over the speaker's head if there is room, otherwise wherever there is, and always fully on screen.
    static func speech(size: CGSize, speaker: CGRect, in screen: CGRect, avoiding busy: CGRect? = nil, margin: CGFloat = 8, gap: CGFloat = Balloon.tail.height + 2) -> Spot {
        let area = screen.insetBy(dx: margin, dy: margin), size = CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
        func across(_ middle: CGFloat) -> CGFloat { min(max(middle - size.width / 2, area.minX), area.maxX - size.width).rounded() }
        func up(_ y: CGFloat) -> CGFloat { min(max(y, area.minY), area.maxY - size.height).rounded() }
        // Next to the mouth when it can't go over the head.
        let mouth = speaker.minY + speaker.height * 0.7
        let above = Spot(box: CGRect(origin: CGPoint(x: across(speaker.midX), y: speaker.maxY + gap), size: size), tip: CGPoint(x: speaker.midX, y: speaker.maxY + 2), side: .below)
        let below = Spot(box: CGRect(origin: CGPoint(x: across(speaker.midX), y: speaker.minY - gap - size.height), size: size), tip: CGPoint(x: speaker.midX, y: speaker.minY - 2), side: .above)
        /// Level with the mouth, or moved down or up a little to make way for what is busy.
        func beside(_ x: CGFloat, _ tip: CGFloat, _ side: Balloon.Side) -> [Spot] {
            ([mouth - size.height / 2] + (busy.map { [$0.minY - 4 - size.height, $0.maxY + 4] } ?? [])).map(up).filter { (0...size.height).contains(mouth - $0) }
                .map { Spot(box: CGRect(origin: CGPoint(x: x, y: $0), size: size), tip: CGPoint(x: tip, y: mouth), side: side) }
        }
        let left = beside(speaker.minX - gap - size.width, speaker.minX - 2, .right), right = beside(speaker.maxX + gap, speaker.maxX + 2, .left)
        let ways = [above, below] + (speaker.midX > screen.midX ? left + right : right + left)
        let possible = ways.filter { area.insetBy(dx: -1, dy: -1).contains($0.box) }
        if let busy, let free = possible.first(where: { !$0.box.intersects(busy) }) { return free }
        if let first = possible.first { return first }
        // No side has enough room, so it covers a little of the speaker.
        var spot = above
        spot.box.origin.y = up(spot.box.minY)
        return spot
    }
}

// MARK: The body

/// Moves a figure as if it were talking: it stretches and nods on the beat of its words, with its feet where they are.
enum Talking {
    /// `foot` is measured from the middle of the layer, which is what a layer turns around.
    static func animation(for seconds: Double, foot: CGPoint) -> CAKeyframeAnimation {
        func pose(_ stretch: Double, _ degrees: Double) -> NSValue {
            var move = CATransform3DMakeTranslation(foot.x, foot.y, 0)
            move = CATransform3DRotate(move, degrees * .pi / 180, 0, 0, 1)
            // What it gains in height it loses in width, like anything soft.
            move = CATransform3DScale(move, 1 - stretch * 0.5, 1 + stretch, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(move, -foot.x, -foot.y, 0))
        }
        // No two beats in a row alike. Something that nods evenly looks like a machine.
        let stretches = [0.040, 0.022, 0.048, 0.018, 0.034], nods = [1.6, -1.0, 0.6, -1.9, 1.1], beat = 0.23
        let beats = max(2, Int((seconds / beat).rounded()))
        var values = [pose(0, 0)], times = [0.0]
        for i in 0..<beats {
            values += [pose(stretches[i % 5], nods[i % 5]), pose(-0.014, nods[i % 5] * 0.5)]
            times += [(Double(i) + 0.42) * beat, (Double(i) + 0.92) * beat]
        }
        values.append(pose(0, 0))
        times.append(Double(beats) * beat + 0.2)
        let talk = CAKeyframeAnimation(keyPath: "transform")
        talk.values = values
        talk.duration = times.last ?? 1
        talk.keyTimes = times.map { NSNumber(value: $0 / talk.duration) }
        talk.timingFunctions = (1..<values.count).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        // On top of whatever the figure is doing anyway.
        talk.isAdditive = true
        talk.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        return talk
    }
}
