import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Every window on the Macs with the smallest displays, with the figure in every corner.
    static func small() async throws {
        let look = ProcessInfo.processInfo.environment["VERSO_LOOK"]
        // A 13-inch MacBook Air as it comes, one with an older display, and one set to the largest text. Each with a Dock.
        for (name, width, height, dock) in [("air", 1470.0, 956.0, 80.0), ("older", 1440, 900, 80), ("large text", 1024, 665, 72)] {
            let screen = CGRect(x: 0, y: 0, width: width, height: height), room = CGRect(x: 0, y: dock, width: width, height: height - dock - 34)
            let controller = try await makeController()
            controller.screenForTests = (screen, room)
            controller.prefs.usesBubble = true
            controller.start()
            defer { finish(controller) }
            let model = controller.model, store = controller.store
            var shots: [String] = []
            /// All of it is on the screen, and nothing in it is cut off.
            func check(_ window: NSWindow?, _ what: String, isWhole: Bool = false) {
                guard let window = window as? FloatingPanel, window.isOpen else { return expect(false, "\(what) opens on “\(name)”") }
                expect(room.contains(window.home), "\(what) is on the screen of “\(name)”", "\(window.home) in \(room)")
                if isWhole, let content = window.surface?.content { expect(content.fittingSize.height <= window.home.height + 1, "\(what) shows all of itself on “\(name)”", "\(content.fittingSize) in \(window.home.size)") }
                expect(window.home.height >= min(330, window.surface?.content.fittingSize.height ?? 0), "\(what) has room on “\(name)”", "\(window.home.size)")
                guard let look else { return }
                let file = "small-\(name.prefix(5).trimmingCharacters(in: .whitespaces))-\(shots.count)"
                Shell2.shoot(window, look + "/\(file).png")
                shots.append("\(file) \(what.replacingOccurrences(of: " ", with: "_")) \(Int(window.home.minX)) \(Int(window.home.minY)) \(Int(controller.iconWindow.pictureFrame.minX)) \(Int(controller.iconWindow.pictureFrame.minY)) \(Int(width)) \(Int(height))")
            }
            let task = store.addIssue(title: "Write the invitation for the summer party, and ask everybody what they would like to eat", project: store.projects[0].id, details: Array(repeating: "A line of details.", count: 20).joined(separator: "\n"))
            store.addReminder(title: "Call Anna", due: Due(.now.addingTimeInterval(7200), hasTime: true, calendar: store.calendar))
            let corners: [(String, IconPlace?)] = [("bottom right", nil), ("top left", IconPlace(display: "test", fromRight: false, fromTop: true, x: 10, y: 50)),
                                                  ("the middle", IconPlace(display: "test", fromRight: false, fromTop: true, x: width / 2 - 38, y: height / 2 - 38))]
            for size in [76.0, 160] {
                controller.prefs.iconSize = size
                for (corner, place) in corners {
                    controller.prefs.place = place
                    controller.placeIcon()
                    await pause(50)
                    let isFirst = size == 76 && corner == "bottom right"
                    for tab in isFirst ? AppModel.Tab.allCases : [.tasks] where controller.prefs.isOn(tab) {
                        controller.showPanel(tab); await pause(260)
                        check(controller.panel, "\(tab) from \(corner) at \(Int(size))")
                    }
                    controller.showPanel(settings: true); await pause(260)
                    if isFirst { check(controller.panel, "Settings from \(corner)") }
                    controller.closePanel()
                    controller.showDoing(); await pause(450)
                    check(controller.doing, "the quick window from \(corner) at \(Int(size))", isWhole: true)
                    controller.toggleDoing()
                    controller.showCapture(); await pause(350)
                    check(controller.capture, "writing down from \(corner) at \(Int(size))", isWhole: true)
                    controller.toggleCapture(); await pause(200)
                    if let task { controller.showCard(.issue(task), isNew: false); await pause(500); check(controller.capture, "a task from \(corner) at \(Int(size))", isWhole: true); controller.capture?.onCancel(); await pause(200) }
                    controller.setUp(); await pause(350)
                    check(controller.welcome, "the first steps from \(corner) at \(Int(size))", isWhole: true)
                    if let window = controller.welcome { window.onCancel() }
                    await pause(250)
                    controller.notes.forEach(controller.dismiss)
                    let title = "Notes are ready, \(corner), \(Int(size))"
                    if let id = store.addWatch(name: title, source: .hook(key: title), rule: .everything),
                       let alert = store.record(id, state: WatchState(), draft: AlertDraft(title: title, body: Array(repeating: "What it was about, in many words.", count: 30).joined(separator: " "), todos: [Todo("Send the plan", whose: .mine)])) {
                        controller.announce([alert])
                        await eventually("the bubble says it") { controller.notes.contains { $0.title == title } && controller.bubble?.isVisible == true }
                        await pause(300)
                        if let bubble = controller.bubble, let content = bubble.balloon.content {
                            let box = bubble.frame.insetBy(dx: Balloon.room, dy: Balloon.room)
                            expect(room.contains(box), "the bubble from \(corner) at \(Int(size)) is on the screen of “\(name)”", "\(box) in \(room)")
                            expect(content.fittingSize.height <= box.height + 1, "and shows all of itself", "\(content.fittingSize) in \(box.size)")
                        }
                        controller.notes.forEach(controller.dismiss); await pause(200)
                    }
                }
            }
            for position in ClipPosition.allCases {
                for pointer in [CGPoint(x: 1, y: 1), CGPoint(x: width - 1, y: height - 1), CGPoint(x: width / 2, y: height / 2)] {
                    expect(room.contains(position.frame(pointer: pointer, in: room, last: CGPoint(x: 1700, y: 1000))), "the clipboard is on the screen of “\(name)”")
                }
            }
            if let look { try? shots.joined(separator: "\n").write(toFile: look + "/small-\(name.prefix(5).trimmingCharacters(in: .whitespaces)).txt", atomically: true, encoding: .utf8) }
        }
    }
}
