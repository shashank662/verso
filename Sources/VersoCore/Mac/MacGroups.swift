import Foundation

/// What somebody would call it: an app with all its helpers, a build in a folder, or a part of macOS.
public struct MacGroup: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// The path of its bundle.
        case app(String)
        /// Commands, and the app they were started in.
        case job(in: String)
        /// What a terminal does for others: sessions that go on without a window, and commands that are over already. Nothing here can be ended.
        case terminal(in: String)
        case system
    }
    public let id: String, name: String, kind: Kind
}

extension MacGroup {
    private static let shells: Set = ["zsh", "bash", "sh", "fish", "dash", "tcsh", "ksh", "login"]
    /// They hold the sessions of a terminal together, also when its window is gone. Everything in them ends with them.
    private static let keepers: Set = ["tmux", "screen", "zellij", "abduco", "dtach", "mosh-server"]

    static func isShell(_ path: String) -> Bool {
        let name = (path.split(separator: "/").last.map(String.init) ?? "").trimmingCharacters(in: ["-"])
        return shells.contains(name) || isKeeper(name)
    }
    static func isShell(_ process: MacProcess) -> Bool { isShell(process.path) }
    private static func isKeeper(_ name: String) -> Bool { keepers.contains(name) || name.hasPrefix("iTermServer") }

    /// The outermost bundle a file is in. Helpers are apps inside of an app. A project folder can be called `todo.app` as well, but only
    /// a bundle has these inside, or nothing at all in between in the Simulator.
    static func bundle(of path: String) -> String? {
        var rest = path[...]
        while let end = rest.range(of: ".app/") {
            let inside = path[end.upperBound...]
            if inside.hasPrefix("Contents/") || inside.hasPrefix("Wrapper/") || path.contains("/CoreSimulator/") { return path[..<end.lowerBound] + ".app" }
            rest = inside
        }
        return nil
    }

    private static func isPart(_ path: String) -> Bool {
        if let app = bundle(of: path) { return app.contains("/System/Library/") }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) || !path.contains("/")
    }

    /// A command, also one that Xcode brings along. Python is an app inside of itself.
    static func isTool(_ process: MacProcess) -> Bool {
        if isPart(process.path) { return false }
        return bundle(of: process.path) == nil || ["/Contents/Developer/", "/Python.framework/", "/Python3.framework/"].contains(where: process.path.contains)
    }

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

    private static func folder(_ path: String, home: String) -> String { path == home || path == "/" ? "" : path.split(separator: "/").last.map(String.init) ?? "" }

    /// What a shell in a terminal has started and what was over before anybody could see it.
    static func passing(of shell: MacProcess, in group: MacGroup, home: String = NSHomeDirectory()) -> MacGroup {
        let place = folder(shell.folder, home: home), name = "Short commands"
        return MacGroup(id: "passing \(shell.folder) in \(group.id)", name: place.isEmpty ? name : "\(name) · \(place)", kind: .terminal(in: group.name))
    }

    /// Who each process works for.
    static func groups(_ processes: [MacProcess], home: String = NSHomeDirectory()) -> [MacProcess.ID: MacGroup] {
        let byNumber = Dictionary(processes.map { ($0.pid, $0) }) { a, b in a.isMine ? a : b }
        func app(_ path: String) -> MacGroup { MacGroup(id: path, name: String(path.split(separator: "/").last?.dropLast(4) ?? "?"), kind: .app(path)) }
        func host(of process: MacProcess) -> String? {
            guard process.responsible != process.pid, let host = byNumber[process.responsible], !isPart(host.path), !isTool(host) else { return nil }
            return bundle(of: host.path)
        }
        /// Whatever has started it, the nearest first.
        func parents(of process: MacProcess, while goesOn: (MacProcess) -> Bool = { _ in true }) -> [MacProcess] {
            var found: [MacProcess] = [], last = process
            // Numbers are given out again, so they can go round in a circle.
            while found.count < 40, let next = byNumber[last.parent], next.pid != last.pid, goesOn(next) { found.append(next); last = next }
            return found
        }
        func keeper(of process: MacProcess) -> MacProcess? { ([process] + parents(of: process)).first { isKeeper($0.name) } }
        func sessions(_ keeper: MacProcess) -> MacGroup {
            let name = keeper.name.hasPrefix("iTermServer") ? "iTerm sessions" : keeper.name
            return MacGroup(id: "sessions \(name)", name: name, kind: .terminal(in: ""))
        }
        /// Such as `ssh-agent`. It is somebody's own as soon as a shell, an app or another tool has started it.
        func isKeptByMacOS(_ process: MacProcess) -> Bool {
            func isPlain(_ path: String) -> Bool { (path.hasPrefix("/usr/bin/") || path.hasPrefix("/bin/")) && !isShell(path) }
            guard isPlain(process.path) else { return false }
            return ([process] + parents(of: process)).allSatisfy { one in
                let answers = one.responsible == one.pid || byNumber[one.responsible].map { isPart($0.path) || isPlain($0.path) } ?? false
                return answers && (isPart(one.path) || isPlain(one.path))
            }
        }
        func job(_ process: MacProcess) -> MacGroup {
            // Up to the command somebody has typed: what a shell or an app has started.
            let root = parents(of: process) { isTool($0) && !isShell($0) }.last ?? process
            let name = title(of: root), folder = folder(root.folder, home: home)
            let place = (host(of: root) ?? host(of: process)).map(app) ?? keeper(of: root).map(sessions)
            // The same command in the same folder, but in another app, is other work.
            return MacGroup(id: "job \(name) \(root.folder) in \(place?.id ?? "")", name: folder.isEmpty ? name : "\(name) · \(folder)", kind: .job(in: place?.name ?? ""))
        }
        func group(_ process: MacProcess) -> MacGroup {
            if isTool(process), !isKeptByMacOS(process) {
                // A shell that waits for the next command is part of the terminal.
                if isShell(process) {
                    if let host = host(of: process) { return app(host) }
                    if let keeper = keeper(of: process) { return sessions(keeper) }
                }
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
