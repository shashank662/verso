import AppKit
import VersoCore
import SwiftUI

/// What Verso says, in a balloon over its head.
struct SpeechNote: Identifiable, Equatable {
    struct Choice: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var isMain = false
        /// Whether pressing it settles the matter. A reminder that could not be ticked off, because the disk is full for
        /// example, must not vanish along with its bubble. Those go by themselves once the reminder has really changed.
        var closes = true
        var action: @MainActor () -> Void
        @MainActor func press(close: () -> Void) {
            action()
            if closes { close() }
        }
        static func == (a: Choice, b: Choice) -> Bool { a.id == b.id }
    }
    var id = UUID()
    var saidAt = Date.now
    var title: String
    var text = ""
    var details: [Detail] = []
    var mood: Mood?
    var choices: [Choice] = []
    /// Seconds until it goes away by itself. nil waits for an answer.
    var lasts: Double?
    /// Shows today's open items under the text.
    var isWrapUp = false
    var automaticWrapUp = false
    /// Its day. It isn’t carried over into the next.
    var askedAt = Date.now
    /// The special day it is about. What there is to see comes and goes with it.
    var festival: Festival?
    /// The reminders this is about, as they were when they rang. Once those have changed, the note is out of date.
    var reminders: [Reminder] = []
    /// The alerts this is about.
    var alerts: [Int] = []
    var work: [WorkNews] = []
    /// What it says from the calendars. It is only there for as long as that may be said: not when it is over or deleted, and
    /// nothing personal while work is on.
    var mentions: [Mention] = []
    /// The answer of an assistant this is about.
    var answer: Int?
    /// These have no row to look up after a restart.
    enum Warning: Codable, Hashable { case repaired(String), calendars }
    var warning: Warning?
    var owner: Feature?
    var offersFeature: Feature?
    /// About this very moment, so it doesn't wait until somebody is done with something else.
    var isUrgent: Bool { isWrapUp || !reminders.isEmpty || mentions.contains { $0.start != nil } }
    /// Has been said out loud. When it comes back, after the icon was moved for example, it is simply there again.
    var isSaid = false
    var wasAnnounced = false
    /// Was already waiting when the panel was opened. It waits on until the panel closes, instead of covering it.
    var isAside = false
    static func == (a: SpeechNote, b: SpeechNote) -> Bool { a.id == b.id }

    func unanswered(in calendar: Calendar) -> [Preferences.Unanswered] {
        if let warning { return [.init(warning: warning)] }
        if isWrapUp, lasts == nil { return [.init(wrapUp: true)] }
        if !alerts.isEmpty { return alerts.enumerated().map { .init(alert: $0.element, work: work.indices.contains($0.offset) ? work[$0.offset] : nil) } }
        return reminders.map { reminder in
            let when = reminder.snoozedUntil ?? reminder.due?.date(calendar: calendar)
            return .init(reminder: reminder.id, rang: when.map { Due($0, hasTime: true, calendar: calendar).text })
        }
    }

    var lineLimit: Int { reminders.count > 1 ? 6 : text.hasSuffix(Talk.quietMessage) ? 10 : 4 }

    /// How good or bad it is. Most things are neither.
    enum Mood { case good, warn, late }
    @MainActor var tint: Color? {
        switch mood {
        case .good: Theme.good
        case .warn: Theme.warn
        case .late: Theme.late
        case nil: festival.map { Color(nsColor: Theme.hex($0.tint)) }
        }
    }

    /// What is on its star, if it is more than a passing remark.
    var sign: String?
    /// The new version of Verso it offers.
    var release: String?
    var symbol: String? {
        if let sign { return sign }
        if let festival { return festival.pose.symbol }
        if isWrapUp { return Pose.leaving.symbol }
        if !reminders.isEmpty { return "bell" }
        if let first = mentions.first { return first.start == nil ? "gift" : "calendar" }
        if let mood { return mood == .good ? "checkmark" : "exclamationmark" }
        return answer != nil ? "sparkles" : alerts.isEmpty ? nil : "bell"
    }

    /// The parts that are said, in this order. What there is to press is there from the start.
    fileprivate var parts: [String] { [title, text] + details.prefix(3).map { "\($0.label)  \($0.value)" } }
    var announcement: String { parts.filter { !$0.isEmpty }.joined(separator: "\n") }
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

/// What is written in the balloon.
struct SpeechBubble: View {
    let note: SpeechNote
    let model: AppModel
    /// Whether it is being said right now, word by word. Otherwise all of it is simply there.
    var isSpoken = false
    let close: () -> Void
    /// This one and everything behind it.
    var clearAll: () -> Void = {}
    /// A hand has hold of it and moves, or lets go.
    var dragged: (_ isOver: Bool) -> Void = { _ in }
    var resetPosition: () -> Void = {}
    var showAll: () -> Void = {}
    var resized: () -> Void = {}
    @State private var said = 0.0
    @State private var isSaid = false
    /// The balloon is a moment ahead of the words.
    private let pause = 0.12

    /// The part of the text up to here belongs to what was said before it.
    private func words(_ part: Int) -> SpokenWords {
        guard isSpoken, !isSaid else { return SpokenWords(said: SpokenWords.everything) }
        return SpokenWords(said: said - Double(note.parts.prefix(part).reduce(0) { $0 + $1.count }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(note.title).font(.system(size: 14, weight: .bold, design: .rounded)).textRenderer(words(0)).lineLimit(6).fixedSize(horizontal: false, vertical: true).padding(.leading, note.symbol == nil ? 0 : 13)
                    .onTapGesture(count: 2, perform: resetPosition)
                    .help("Drag to move. Double-click the title for automatic placement.")
                    .accessibilityAction(named: "Reset position", resetPosition)
                Spacer(minLength: 4)
                if model.notesWaiting > 0 {
                    Button("Clear all \(model.notesWaiting + 1)", action: clearAll).buttonStyle(.plain).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1).fixedSize()
                        .help("\(model.notesWaiting) more after this one. All of it stays in its list")
                }
                IconButton(symbol: "xmark", name: "Dismiss", tint: Theme.ink3, size: 18, hitPadding: 3, action: close)
            }
            if !note.text.isEmpty { Text(note.text).font(.system(size: 12.5)).foregroundStyle(Theme.ink2).textRenderer(words(1)).lineLimit(note.lineLimit).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(note.details.prefix(3).enumerated()), id: \.offset) { i, detail in
                Text("\(Text(detail.label).foregroundStyle(Theme.ink3))  \(Text(detail.value).foregroundStyle(Theme.ink2))").font(.system(size: 11)).textRenderer(words(2 + i)).lineLimit(1)
            }
            if note.isWrapUp { WrapUpList(model: model, showAll: showAll) }
            if !note.choices.isEmpty {
                FlowLayout(spacing: 6) { ForEach(note.choices) { choice in Button(choice.title) { choice.press(close: close) }.buttonStyle(InkButtonStyle(isMain: choice.isMain)) } }.padding(.top, 4)
            }
        }
        .padding(.leading, 15).padding(.trailing, 11).padding(.vertical, 11)
        .frame(width: note.isWrapUp ? 306 : 258)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 7, coordinateSpace: .global).onChanged { _ in dragged(false) }.onEnded { _ in dragged(true) })
        .foregroundStyle(Theme.ink)
        .environment(\.accent, model.accent).tint(model.accent.color)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in resized() }
        .accessibilityElement(children: .contain)
        .task {
            guard isSpoken, !isSaid else { return }
            withAnimation(.linear(duration: note.speakingTime).delay(pause)) { said = Double(note.parts.reduce(0) { $0 + $1.count }) + 6 }
            try? await Task.sleep(for: .seconds(note.speakingTime + pause + 0.05))
            isSaid = true
        }
    }
}

// MARK: The window

/// The window of the dialog. Everything around it lets clicks through to what is underneath.
final class SpeechWindow: FloatingPanel {
    let balloon = Balloon()
    private var offset: CGSize?
    private var prefersSide = false
    private var noteID: UUID?
    private var pressedNote: UUID?
    private var acceptsPressAfter = 0.0

    static func announce(_ words: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// The figure’s menu can be opened with VoiceOver. Never let a stale menu answer the next message.
    func addMessage(to menu: NSMenu, note: SpeechNote, waiting: Int, current: @escaping @MainActor () -> Bool,
                    close: @escaping @MainActor () -> Void, clear: @escaping @MainActor () -> Void) {
        let item = NSMenuItem(title: "Message", action: nil, keyEquivalent: ""), actions = NSMenu()
        item.submenu = actions
        menu.addItem(item)
        func add(_ title: String, _ action: @escaping @MainActor () -> Void) {
            actions.addItem(MenuAction.item(title, keys: nil) { if current() { action() } })
        }
        actions.addItem(withTitle: WatchJudge.clip(note.title, to: 60), action: nil, keyEquivalent: "")
        for choice in note.choices { add(choice.title) { choice.press(close: close) } }
        add("Dismiss", close)
        if waiting > 0 { add("Clear all \(waiting + 1)", clear) }
    }

    /// A button can land under the pointer just as the previous message goes away. A double click
    /// on the same title still resets its position.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            guard event.timestamp >= acceptsPressAfter, event.clickCount == 1 || pressedNote == noteID else { return }
            pressedNote = noteID
        }
        super.sendEvent(event)
    }

    private var room = CGRect.null
    private var picture = CGRect.zero, stage: CGRect?
    private(set) var farewell = Farewell.leaves

    func configure(_ prefs: Preferences, note: UUID?, icon: IconWindow) {
        if note != noteID, isVisible { acceptsPressAfter = ProcessInfo.processInfo.systemUptime + NSEvent.doubleClickInterval }
        if note != noteID || offset != prefs.bubbleOffset { room = .null }
        noteID = note
        picture = icon.anchor
        // On his way back to standing there he needs no more room than when he does.
        stage = icon.isPerforming ? icon.stage?.frame : nil
        offset = prefs.bubbleOffset
        prefersSide = !prefs.poses.isEmpty
        farewell = Farewell(character: prefs.persona.appearanceName, traits: prefs.persona.traits)
    }

    init() {
        super.init(size: CGSize(width: 300, height: 80))
        takesKeys = false
        title = "Verso says"
        contentView = balloon
    }

    /// `speaker` is the figure it belongs to, and `busy` an area that should stay free if there is any other way. What has been said
    /// before is simply there again.
    func say(_ view: NSView, accent: Accent, tint: NSColor?, symbol: String?, isNew: Bool, speaker: CGRect, in screen: CGRect, avoiding busy: CGRect?) {
        let isUp = isVisible
        letGoOfIt()
        (balloon.accent, balloon.tint, balloon.symbol) = (accent, tint, symbol)
        balloon.fill(with: view)
        fit(speaker: speaker, in: screen, avoiding: busy)
        guard !isUp else { return }
        animationBehavior = .none
        balloon.layoutSubtreeIfNeeded()
        // The window can be shown before the next lines have run, and would flash.
        balloon.holdBack()
        orderFrontRegardless()
        if isNew { balloon.pop() } else { balloon.fadeIn() }
    }

    func fit(speaker: CGRect, in screen: CGRect, avoiding busy: CGRect?) {
        // Not while a hand has hold of it.
        guard let content = balloon.content, grip == nil else { return }
        content.layoutSubtreeIfNeeded()
        // Keep the room this message needed, in units of the icon. The stage already allows for both directions.
        let scale = CGAffineTransform(translationX: picture.minX, y: picture.minY).scaledBy(x: picture.width, y: picture.height)
        func best() -> Placement.Spot {
            Placement.speech(size: content.fittingSize, speaker: speaker, in: screen, avoiding: busy, offset: offset, prefersSide: prefersSide, stage: room.isNull ? nil : room.applying(scale))
        }
        var spot = best()
        if let stage, stage.insetBy(dx: -6, dy: -6).intersects(spot.box) {
            room = room.union(stage.applying(scale.inverted()))
            spot = best()
        }
        let place = spot.box.insetBy(dx: -Balloon.room, dy: -Balloon.room)
        setFrame(place, display: false)
        balloon.point(at: CGPoint(x: spot.tip.x - place.minX, y: spot.tip.y - place.minY), side: spot.side)
        displayIfNeeded()
    }

    // MARK: Taking it away

    /// Makes room at once, and only its picture takes a moment longer: it shrinks back into his mouth, or flies the way it was thrown.
    func part(thrown push: CGVector? = nil) {
        guard isVisible else { return }
        let place = frame, tip = balloon.tip
        Parting(balloon.detach(), at: place, tip: tip, thrown: push, style: farewell).go()
        letGoOfIt()
        animationBehavior = .none
        orderOut(nil)
    }

    // MARK: Moving or flicking it away

    private var grip: (hand: CGPoint, origin: CGPoint, began: TimeInterval)?
    var isDragging: Bool { grip != nil }
    private var speed = HandSpeed()

    func letGoOfIt() { grip = nil }

    /// Follows the hand exactly.
    func drag(to hand: CGPoint, at time: TimeInterval) {
        if grip == nil {
            grip = (hand, frame.origin, time)
            speed.forget()
        }
        guard let grip else { return }
        speed.add(hand, at: time)
        setFrameOrigin(CGPoint(x: grip.origin.x + hand.x - grip.hand.x, y: grip.origin.y + hand.y - grip.hand.y))
    }

    /// Only a quick flick dismisses a note. A long drag may end fast too, especially on a large display.
    func letGo(at time: TimeInterval) -> CGVector? {
        guard let grip else { return nil }
        letGoOfIt()
        let push = speed.velocity(at: time)
        return time - grip.began < 0.22 && hypot(push.dx, push.dy) > 800 ? push : nil
    }
}

extension Placement {
    /// A speech bubble: its box, where its tail ends, and on which side of the box the speaker is.
    struct Spot: Equatable { var box: CGRect, tip: CGPoint, side: Balloon.Side }

    /// Over the speaker's head if there is room, otherwise wherever there is, and always fully on screen.
    static func speech(size: CGSize, speaker: CGRect, in screen: CGRect, avoiding busy: CGRect? = nil, offset: CGSize? = nil,
                       prefersSide: Bool = false, stage: CGRect? = nil, margin: CGFloat = 12, gap: CGFloat = Balloon.reach) -> Spot {
        // Only move an existing preference if the animation would hit it. Keep the saved offset relative to the standing figure.
        if let stage {
            let usual = speech(size: size, speaker: speaker, in: screen, avoiding: busy, offset: offset, prefersSide: prefersSide, margin: margin, gap: gap)
            guard stage.insetBy(dx: -6, dy: -6).intersects(usual.box) else { return usual }
            let extent = speaker.union(stage)
            let shifted = offset.map { CGSize(width: $0.width + speaker.midX - extent.midX, height: $0.height + speaker.midY - extent.midY) }
            let clear = speech(size: size, speaker: extent, in: screen, avoiding: busy, offset: shifted, prefersSide: prefersSide, margin: margin, gap: gap)
            return clear.box.intersects(extent) ? usual : clear
        }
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
        let sides = speaker.midX > screen.midX ? left + right : right + left
        var ways = prefersSide ? sides + [below, above] : [above, below] + sides
        if let offset, offset.width.isFinite, offset.height.isFinite {
            let x = across(speaker.midX + offset.width), y = up(speaker.midY + offset.height - size.height / 2)
            // On a smaller screen or with a longer message, take the closest spot clear of the figure.
            // Only a short tail points back to it, even if the user moved the note far away.
            func placed(_ a: CGFloat, _ b: CGFloat, _ side: Balloon.Side) -> Spot {
                let box = CGRect(x: a, y: b, width: size.width, height: size.height)
                let along = min(max(speaker.midX, box.minX), box.maxX), high = min(max(mouth, box.minY), box.maxY)
                let tip = switch side {
                case .above: CGPoint(x: along, y: box.maxY + gap - 2)
                case .below: CGPoint(x: along, y: box.minY - gap + 2)
                case .left: CGPoint(x: box.minX - gap + 2, y: high)
                case .right: CGPoint(x: box.maxX + gap - 2, y: high)
                }
                return Spot(box: box, tip: tip, side: side)
            }
            let custom = [placed(min(x, speaker.minX - gap - size.width), y, .right),
                          placed(max(x, speaker.maxX + gap), y, .left),
                          placed(x, max(y, above.box.minY), .below),
                          placed(x, min(y, below.box.minY), .above)]
            func distance(_ spot: Spot) -> CGFloat { hypot(spot.box.minX - x, spot.box.minY - y) }
            ways = custom.sorted { distance($0) < distance($1) } + ways
        }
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
