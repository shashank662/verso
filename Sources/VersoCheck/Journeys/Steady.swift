import AppKit
@testable import VersoUI

extension Drive {
    /// The words stay where they were while the hand was outstretched, even after it drops.
    static func steady() async throws {
        let controller = try await makeController(demo: false), window = controller.iconWindow
        defer { finish(controller) }
        controller.prefs.wrapsUp = false
        controller.prefs.poses = ["done": "wave.png"]
        controller.start()
        await pause(200)
        let side = window.pictureFrame.width
        let picture = Sheets.draw(1, 1, count: 1, size: CGSize(width: 160, height: 100), backdrop: .clear)
        let frames = IconFrames(images: [picture, picture], durations: [0.5, 0.5], scale: 2)
        let wave = Act(frames: frames, frame: CGRect(x: -side / 2, y: 0, width: 2 * side, height: side), stance: window.icon.stance, body: nil, isOneWay: false)
        let note = SpeechNote(title: "Ready to read")
        controller.say(note)
        guard let bubble = controller.bubble else { return expect(false, "a message") }
        let usual = bubble.frame.origin
        window.perform(wave, rounds: 1)
        let clear = bubble.frame.origin
        expect(clear != usual && !bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room).intersects(window.stage?.frame ?? .null), "the wave has room")
        let start = ContinuousClock.now
        var origins = [CGPoint]()
        while window.isPerforming && start.duration(to: .now) < .seconds(4) {
            if start.duration(to: .now) >= .milliseconds(300) { origins.append(bubble.frame.origin) }
            await pause(16)
        }
        await pause(150)
        origins.append(bubble.frame.origin)
        expect(!window.isPerforming && bubble.isVisible && origins.allSatisfy { $0 == clear }, "the message stays put until dismissed", "\(clear) → \(bubble.frame.origin)")
        controller.dismiss(note)
        controller.say(SpeechNote(title: note.title))
        expect(bubble.frame.origin == usual, "the next message starts afresh")
    }
}
