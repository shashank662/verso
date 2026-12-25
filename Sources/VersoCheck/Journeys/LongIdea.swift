import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Before the limit, a dropped log could turn into one enormous idea, still there on the next launch.
    static func longIdea() async throws {
        let controller = try await makeController(demo: false)
        defer { finish(controller) }
        let store = controller.store, model = controller.model
        let text = String(repeating: "A line in the log with https://example.com/page and a few more words.\n", count: 75_000)
        controller.start()
        let log = String(repeating: text, count: 5)
        let start = ContinuousClock.now
        controller.iconWindow.icon.onText(log)
        let drop = (ContinuousClock.now - start) / .milliseconds(1)
        expect(store.ideas.isEmpty && store.problem?.contains("too long") == true, "a large drop is refused with a reason")
        expect(drop < 300, "a drop does not hold up the app", "\(drop) ms")
        store.problem = nil
        try store.db.run("INSERT INTO ideas (kind, body, labels, created_at) VALUES ('text', ?, '', ?)", text, Date.now)
        try store.reloadAll()
        controller.showPanel(.ideas)
        guard let panel = controller.panel else { return expect(false, "a panel") }
        await eventually("the long idea has a way to read the rest") { Hands(window: panel).find("Show all") != nil }
        await pause(400)
        var keys: [Double] = []
        for _ in 0..<12 {
            let began = ContinuousClock.now
            model.ideaDraft += "a"
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            keys.append((ContinuousClock.now - began) / .milliseconds(1))
            await pause(40)
        }
        let median = keys.sorted()[keys.count / 2]
        print(String(format: "    large drop %.1f ms, key with a 5 MB idea: median %.1f ms, worst %.1f ms", drop, median, keys.max() ?? 0))
        #if !DEBUG
        expect(median < 16, "a key takes less than a frame")
        #endif
        expect(store.ideas.first?.body == text, "a preview leaves the full text intact")
    }
}
