import Foundation

/// What somebody would call it: an app with all its helpers, a build in a folder, or a part of macOS.
public struct MacGroup: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// The path of its bundle.
        case app(String)
        /// Commands, and the app they were started in.
        case job(in: String)
        case system
    }
    public let id: String, name: String, kind: Kind
}

extension MacGroup {
    private static let shells: Set = ["zsh", "bash", "sh", "fish", "dash", "tcsh", "ksh", "login", "tmux", "screen"]

    static func isShell(_ process: MacProcess) -> Bool { shells.contains(process.name.trimmingCharacters(in: ["-"])) }

    /// The outermost bundle a file is in. Helpers are apps inside of an app.
    static func bundle(of path: String) -> String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }

    private static func isPart(_ path: String) -> Bool {
        if let app = bundle(of: path) { return app.contains("/System/Library/") }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) || !path.contains("/")
    }

    /// A command, also one that Xcode brings along.
    static func isTool(_ process: MacProcess) -> Bool { !isPart(process.path) && (bundle(of: process.path) == nil || process.path.contains("/Contents/Developer/")) }

    /// The people who look at this don't know that `mds_stores` is Spotlight.
    private static let parts: [(names: Set<String>, title: String)] = [
        (["mds", "mds_stores", "mdworker", "mdworker_shared", "mdbulkimport", "corespotlightd", "spotlightknowledged"], "Spotlight, indexing files"),
        (["WindowServer"], "Drawing the screen"),
        (["backupd", "backupd-helper"], "Time Machine"),
        (["photoanalysisd", "photolibraryd", "mediaanalysisd"], "Photos, looking through pictures"),
        (["bird", "cloudd", "fileproviderd"], "iCloud, syncing"),
        (["softwareupdated", "installd", "system_installd"], "Installing updates"),
        (["XProtectService", "XprotectService", "syspolicyd", "XProtectRemediator"], "Checking apps for malware"),
        (["coreaudiod"], "Sound"),
        (["VTDecoderXPCService", "VTEncoderXPCService"], "Playing or recording video"),
        (["Finder"], "Finder"),
    ]
    private static let tools: [(names: Set<String>, title: String)] = [
        (["swift", "swift-build", "swift-test", "swift-frontend", "swift-driver", "swiftc", "swift-run", "swift-package", "swift-plugin-server"], "Swift build"),
        (["xcodebuild", "XCBBuildService", "SWBBuildService", "clang", "ld", "ibtoold", "actool"], "Xcode build"),
        (["node", "npm", "npx", "yarn", "pnpm", "bun", "deno", "esbuild"], "Node"),
        (["java", "gradle", "mvn", "kotlinc"], "Java"),
        (["cargo", "rustc"], "Rust build"),
        (["go", "compile", "link"], "Go"),
        (["codex"], "Codex"),
        (["claude"], "Claude Code"),
        (["git", "git-remote-https"], "Git"),
    ]

    static func title(of tool: MacProcess) -> String {
        // It is called after its version there.
        if tool.path.contains("/claude/versions/") { return "Claude Code" }
        let name = tool.name
        if name.lowercased().hasPrefix("python") { return "Python" }
        return tools.first { $0.names.contains(name) }?.title ?? name
    }

    /// Who each process works for.
    static func groups(_ processes: [MacProcess], home: String = NSHomeDirectory()) -> [MacProcess.ID: MacGroup] {
        let byNumber = Dictionary(processes.map { ($0.pid, $0) }) { a, b in a.isMine ? a : b }
        func app(_ path: String) -> MacGroup { MacGroup(id: path, name: String(path.split(separator: "/").last?.dropLast(4) ?? "?"), kind: .app(path)) }
        func host(of process: MacProcess) -> String? {
            guard process.responsible != process.pid, let host = byNumber[process.responsible], !isPart(host.path), !isTool(host) else { return nil }
            return bundle(of: host.path)
        }
        func job(_ process: MacProcess) -> MacGroup {
            // Up to the command somebody has typed: what a shell or an app has started.
            var root = process, steps = 0
            while steps < 40, let parent = byNumber[root.parent], parent.pid != root.pid, isTool(parent), !isShell(parent) { root = parent; steps += 1 }
            let folder = root.folder == home || root.folder == "/" ? "" : root.folder.split(separator: "/").last.map(String.init) ?? ""
            let name = title(of: root), place = host(of: process).map { app($0).name } ?? ""
            return MacGroup(id: "job \(name) \(root.folder)", name: folder.isEmpty ? name : "\(name) · \(folder)", kind: .job(in: place))
        }
        func group(_ process: MacProcess) -> MacGroup {
            if isTool(process) {
                // A shell that waits for the next command is part of the terminal.
                if isShell(process), let host = host(of: process) { return app(host) }
                return job(process)
            }
            if !isPart(process.path), let own = bundle(of: process.path) { return app(own) }
            // The pages of Safari are drawn by macOS, for Safari.
            if let host = host(of: process) { return app(host) }
            let title = parts.first { $0.names.contains(process.name) }?.title ?? rest.name
            return MacGroup(id: "system \(title)", name: title, kind: .system)
        }
        return Dictionary(processes.map { ($0.id, group($0)) }) { a, _ in a }
    }

    /// Whatever has no name anybody knows, and what can't be seen.
    public static let rest = MacGroup(id: "system macOS", name: "macOS", kind: .system)
}
