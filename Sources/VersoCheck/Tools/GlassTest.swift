import AppKit
import SwiftUI
@testable import VersoCore
@testable import VersoUI

/// Photographs the panel over backdrops of its own, to judge the glass. The backdrop covers everything in the picture,
/// so nothing else on the screen is ever captured.
@MainActor
enum GlassTest {
    static func run(folder: String, theme: String, opacities: [Double?]) async throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let controller = try await makeController()
        controller.prefs.appearance = theme == "dark" ? .dark : .light
        controller.start()
        for (name, view) in [("white", AnyView(Color.white)), ("black", AnyView(Color.black)), ("busy", AnyView(BusyPage()))] {
            controller.showPanel(.reminders)
            guard let panel = controller.panel else { return }
            let area = panel.home.insetBy(dx: -24, dy: -24)
            let backdrop = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            backdrop.level = NSWindow.Level(rawValue: panel.level.rawValue - 1)
            backdrop.contentView = NSHostingView(rootView: view)
            backdrop.orderFrontRegardless()
            panel.orderFrontRegardless()
            for opacity in opacities {
                controller.prefs.opacity = opacity
                try? await Task.sleep(for: .milliseconds(500))
                let top = NSScreen.screens[0].frame.height - area.maxY
                let camera = Process()
                camera.executableURL = URL(filePath: "/usr/sbin/screencapture")
                let label = opacity.map { String(Int($0 * 100)) } ?? "system"
                camera.arguments = ["-x", "-R", "\(Int(area.minX)),\(Int(top)),\(Int(area.width)),\(Int(area.height))", "\(folder)/\(theme)-\(name)-\(label).png"]
                try camera.run(); camera.waitUntilExit()
            }
            backdrop.orderOut(nil)
        }
        print("opacity that matches macOS: \(Glass.opacity(chosen: nil)), slider at \(Glass.systemTint())")
        controller.stop()
        try? FileManager.default.removeItem(at: controller.store.home.root)
    }
}

extension GlassTest {
    static func speechShots(in folder: URL, icon: String) throws -> [(wait: Int, file: URL)] {
        let shots = [60, 60, 90, 250, 500, 1700].enumerated().map { i, wait in (wait: wait, file: folder.appending(path: "\(i).png")) }
        try SheetTool.protect([icon], from: shots.map(\.file))
        return shots
    }

    /// How the speech bubble pops up and is filled with words. The backdrop covers everything that is photographed.
    static func speech(folder: String, icon: String) async throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let shots = try speechShots(in: URL(filePath: folder, directoryHint: .isDirectory), icon: icon)
        let controller = try await makeController(demo: false)
        controller.prefs.usesBubble = true
        controller.prefs.wrapsUp = false
        controller.prefs.appearance = .dark
        controller.start()
        let window = controller.iconWindow, screen = NSScreen.screens[0]
        controller.wardrobe.useIcon(URL(filePath: icon))
        window.icon.halt(); window.setFrameOrigin(CGPoint(x: screen.visibleFrame.maxX - 260, y: screen.visibleFrame.minY + 150))
        let area = CGRect(x: window.frame.midX - 260, y: window.frame.minY - 20, width: 460, height: 330).intersection(screen.frame)
        let backdrop = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backdrop.level = NSWindow.Level(rawValue: window.level.rawValue - 1)
        backdrop.contentView = NSHostingView(rootView: BusyPage())
        backdrop.orderFrontRegardless()
        window.orderFrontRegardless()
        window.icon.setMoving(true)
        try? await Task.sleep(for: .seconds(2.5))
        func shoot(_ file: URL) {
            let camera = Process()
            camera.executableURL = URL(filePath: "/usr/sbin/screencapture")
            camera.arguments = ["-x", "-R", "\(Int(area.minX)),\(Int(NSScreen.screens[0].frame.height - area.maxY)),\(Int(area.width)),\(Int(area.height))", file.path]
            try? camera.run()
        }
        for (i, shot) in shots.enumerated() {
            if i == 0 {
                controller.say(SpeechNote(title: "quiz: pipeline passed", text: "Preload the next question while the student is still answering", details: [Detail("Branch", "feature/preload"), Detail("Took", "4 min")],
                                          mood: .good, choices: [.init(title: "Open", isMain: true) {}, .init(title: "Details") {}]))
            }
            try? await Task.sleep(for: .milliseconds(shot.wait))
            shoot(shot.file)
        }
        try? await Task.sleep(for: .milliseconds(500))
        controller.stop()
        backdrop.orderOut(nil)
        try? FileManager.default.removeItem(at: controller.store.home.root)
    }
}

private struct BusyPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(0..<40, id: \.self) { i in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hue: Double(i) / 14, saturation: 0.8, brightness: 0.9)).frame(width: 60 + CGFloat(i * 37 % 120), height: 12)
                    Text("Row \(i) of an ordinary bright document with plenty of text in it").font(.system(size: 13)).foregroundStyle(.black)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(8).background(.white)
    }
}
