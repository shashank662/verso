import AppKit
@testable import VersoCore
@testable import VersoUI

/// Weeks of use in under a minute: memory, windows, files and leaks must stay where they are.
extension Drive {
    private static var footprint: Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private static var openFiles: Int { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0 }

    static func endurance() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "verso-endurance-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sheet = try Sheets.save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 1493, height: 640), lines: true, blade: true), folder.appending(path: "sheet.png"))
        let controller = try await makeController()
        controller.start()
        let store = controller.store, model = controller.model, icon = controller.iconWindow
        controller.useIcon(sheet)
        for pose in [Pose.strike, .done, .news, .idea] { controller.usePose(pose, sheet) }
        await eventually("(getting dressed)") { model.prefs.poses.count == 4 && model.prefs.iconFile != nil }

        func round(_ i: Int) async {
            for tab in AppModel.Tab.allCases { controller.showPanel(tab); await pause(25) }
            controller.showPanel(.tasks)
            model.openIssue = store.issues.first { $0.completedAt == nil }?.id
            await pause(25)
            model.openIssue = nil
            model.showsSettings = true; await pause(25); model.showsSettings = false
            model.isSearching = true; model.searchText = "quiz"; await pause(25); model.isSearching = false
            controller.closePanel(); controller.releasePanel()
            controller.showCapture(); await pause(15); controller.toggleCapture()
            controller.say(SpeechNote(title: "Round \(i)", text: "Hello")); await pause(15)
            controller.notes.forEach(controller.dismiss)
            model.addIdea("Idea \(i) #round")
            if let idea = store.ideas.first(where: { $0.body == "Idea \(i)" }) { model.finish(idea) }
            if let issue = model.addIssue(QuickParse().issue("Task \(i) !urgent")) { model.finish(issue) }
            controller.announce([Alert(id: i, title: "Alert \(i)", body: "", details: [], level: .info, createdAt: .now, seen: true)])
            await pause(60)
            controller.lookAtClock()
            icon.endPerformance()
        }
        for i in 0..<12 { await round(i) }
        await pause(500)
        let before = (memory: footprint, windows: NSApp.windows.count, files: openFiles), start = Date.now
        var rounds = 0
        while Date.now.timeIntervalSince(start) < 32 { await round(100 + rounds); rounds += 1 }
        controller.releasePanel()
        await pause(1500)
        let after = (memory: footprint, windows: NSApp.windows.count, files: openFiles)
        print("  \(rounds) rounds: \(String(format: "%.1f → %.1f", before.memory, after.memory)) MB, windows \(before.windows) → \(after.windows), open files \(before.files) → \(after.files)")
        // macOS gives back what isn't needed any more when it likes, so single numbers jump up and down by a lot. What counts is
        // what is left after asking for it.
        malloc_zone_pressure_relief(nil, 0)
        await pause(500)
        expect(min(footprint, after.memory) - before.memory < 30, "memory stays where it is", "\(before.memory) → \(after.memory) → \(footprint)")
        expect(after.windows <= before.windows + 1, "no window is left behind", "\(before.windows) → \(after.windows)")
        expect(after.files <= before.files + 2, "no file stays open", "\(before.files) → \(after.files)")

        let leaks = Process(), pipe = Pipe()
        leaks.executableURL = URL(filePath: "/usr/bin/leaks"); leaks.arguments = ["\(getpid())"]
        leaks.standardOutput = pipe; leaks.standardError = FileHandle.nullDevice
        if (try? leaks.run()) != nil {
            let report = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            print("  " + (report.split(separator: "\n").first { $0.contains("leaks for") }.map(String.init) ?? "no leak report"))
            if let folder = ProcessInfo.processInfo.environment["VERSO_SNAPS"] { try? report.write(toFile: folder + "/leaks.txt", atomically: true, encoding: .utf8) }
        }
        finish(controller)
    }
}
