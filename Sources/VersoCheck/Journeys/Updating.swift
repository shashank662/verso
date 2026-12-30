import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// A new stable version is offered once, and again after a week.
    static func updating() async throws {
        func release(_ number: String) throws -> Release? { try Release(Data(#"{"tag_name": "v\#(number)", "draft": false, "prerelease": false, "assets": [{"name": "Verso.dmg"}]}"#.utf8), after: "1.1.0") }
        let controller = try await makeController(demo: false), model = controller.model, desk = model.updates
        defer { finish(controller) }
        controller.prefs.usesBubble = true
        var asked = 0, isOnline = false, newest = "1.2.0", visited: [String] = []
        model.browse = { visited.append($0.absoluteString) }
        desk.waits = [0.02, 0.02, 0.02, 60]
        desk.find = { asked += 1; if !isOnline { throw CheckProblem("offline") }; return try release(newest) }
        controller.start()
        await eventually("it asks three times without a network") { asked == 3 }
        await pause(150)
        expect(asked == 3 && controller.notes.isEmpty && desk.newer == nil, "and then keeps quiet about it")
        isOnline = true
        controller.sleep()
        desk.lookDaily(); await pause(100)
        expect(asked == 3, "nobody asks behind a closed lid")
        controller.wake()
        await eventually("the next time it finds one") { controller.notes.contains { $0.title == "Verso 1.2.0 is here" } }
        controller.wake(); await pause(200)
        expect(asked == 4 && controller.notes.count == 1, "one answer a day is enough", "\(asked)")
        await eventually("the figure says it") { controller.bubble?.isVisible == true }
        guard let bubble = controller.bubble else { return }
        await pause(500)
        if let look = ProcessInfo.processInfo.environment["VERSO_LOOK"] { Shell2.shoot(bubble, look + "/update.png") }
        await Hands(window: bubble).click("Later", role: kAXButtonRole as String)
        await eventually("Later puts it away") { controller.notes.isEmpty }
        let day = Date.now
        func look(in days: Double) async { desk.lookDaily(now: day.addingTimeInterval(days * 86_400)); await pause(150) }
        await look(in: 1)
        expect(asked == 5 && controller.notes.isEmpty, "the next day it doesn’t ask again", "\(asked)")
        newest = "1.3.0"
        await look(in: 2)
        expect(controller.notes.map(\.title) == ["Verso 1.3.0 is here"], "but an even newer one is news")
        let waiting = controller.notes.first?.id
        await look(in: 3)
        expect(controller.notes.map(\.id) == [waiting], "which waits for an answer, and isn’t said again")
        await pause(300)
        await Hands(window: bubble).click("Download", role: kAXButtonRole as String)
        await eventually("Download opens its page") { visited == ["https://github.com/shashank662/verso/releases/tag/v1.3.0"] && controller.notes.isEmpty }
        desk.putOff("1.3.0", now: day.addingTimeInterval(-8 * 86_400))
        await look(in: 4)
        expect(controller.notes.count == 1, "a week later it asks again")
        controller.notes.forEach(controller.dismiss)
        controller.showPanel(settings: true); await pause(500)
        guard let panel = controller.panel else { return expect(false, "Settings open") }
        let hands = Hands(window: panel)
        await hands.click("Download 1.3.0")
        await eventually("Settings offer it as well") { visited.count == 2 }
        // GitHub asks for patience, and the lid closes and opens in between.
        let find = desk.find, before = asked
        desk.find = { asked += 1; throw Release.NoAnswer(wait: 1.2) }
        await look(in: 5)
        for _ in 0..<2 { desk.sleep(); desk.wake(); await pause(150) }
        expect(asked == before + 1, "a nap is no reason to ask again sooner", "\(asked - before)")
        desk.find = find
        await pause(1300)
        newest = "1.1.0"
        await look(in: 6)
        expect(desk.newer == nil, "until it is the one that runs")
    }
}
