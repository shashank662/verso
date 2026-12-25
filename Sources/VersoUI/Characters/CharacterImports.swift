import Foundation
import VersoCore

extension Controller {
    /// Sheets that belong together, and whose they are.
    struct SheetSet: Sendable, Equatable { var name: String; var sheets: [Pose: URL]; var rests: [Pose: URL] = [:] }

    /// They are named after their occasions, the way they come from whoever made them. They can be in the folder itself, in
    /// "sheets" inside of it, or in one folder for each character.
    nonisolated static func sheetSets(in folder: URL, childrenOnly: Bool = false) -> [SheetSet] {
        func inside(_ folder: URL) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []).sorted { $0.path < $1.path } }
        func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        func set(_ folder: URL) -> SheetSet? {
            // "sheets" is not a name. The folder it is in has one.
            let owner = folder.lastPathComponent.lowercased() == "sheets" ? folder.deletingLastPathComponent() : folder
            for place in [folder, folder.appending(path: "sheets", directoryHint: .isDirectory)] {
                var set = SheetSet(name: owner.lastPathComponent, sheets: [:])
                for url in inside(place) where !isFolder(url) {
                    guard let (pose, resting) = Pose.sheet(url.deletingPathExtension().lastPathComponent) else { continue }
                    if resting { set.rests[pose] = set.rests[pose] ?? url } else { set.sheets[pose] = set.sheets[pose] ?? url }
                }
                if !set.sheets.isEmpty || !set.rests.isEmpty { return set }
            }
            return nil
        }
        if !childrenOnly, let own = set(folder) { return [own] }
        return inside(folder).filter(isFolder).prefix(40).compactMap(set)
    }

    /// Copies a picture into Verso's folder, cutting it into frames if it is a sprite sheet. Proves that it can be shown
    /// before anything old is replaced. Returns the name of the new file.
    nonisolated static func importPicture(_ url: URL, pose: Pose, into folder: URL, background: IconBackground) async -> Result<String, CheckProblem> {
        await Task.detached(priority: .userInitiated) {
            do {
                let target: URL
                if let converted = try SpriteSheet.convert(url, into: folder, pose: pose) { target = converted } else {
                    target = folder.appending(path: "\(pose.rawValue)-\(UUID().uuidString.prefix(8)).\(url.pathExtension.lowercased())")
                    try FileManager.default.copyItem(at: url, to: target)
                }
                do {
                    // One that is meant for resting must not take the place of a celebration.
                    if !Resting.applies(to: target), let (day, isForRest) = Pose.sheet(url.deletingPathExtension().lastPathComponent), day == pose, isForRest {
                        throw CheckProblem("Its first three pictures have to be the same drawing, and only the eyelids may change.")
                    }
                    _ = try IconLoader.load(target, size: 76, scale: 2, background: background)
                } catch {
                    try? FileManager.default.removeItem(at: target)
                    throw error
                }
                return .success(target.lastPathComponent)
            } catch { return .failure(error as? CheckProblem ?? CheckProblem((error as? IconProblem)?.message ?? error.localizedDescription)) }
        }.value
    }
}

/// A new file is private to the import until Preferences has saved its name. A failed write always
/// leaves the previous picture on disk, including when another character is still using it.
@MainActor
final class CharacterImports {
    private let prefs: Preferences
    private let home: URL
    private struct Pending {
        let name: String
        var keys: Set<String>
        let job: Task<Void, Never>
    }
    private var serial = 0
    private var pending: [Int: Pending] = [:]

    init(_ prefs: Preferences, in home: URL) {
        self.prefs = prefs
        self.home = home
    }

    func discard(_ files: [String]) {
        guard !files.isEmpty else { return }
        let kept = Set(prefs.personas.flatMap(\.files))
        for file in Set(files).subtracting(kept) {
            guard !file.isEmpty, file != ".", file != "..", !file.contains("/") else { continue }
            try? FileManager.default.removeItem(at: home.appending(path: file))
        }
    }

    /// Renaming or removing a character frees its name for someone else.
    func cancel(_ name: String? = nil) {
        for drop in pending.values where name == nil || drop.name == name { drop.job.cancel() }
    }

    /// A folder can touch any of the slots, so finish earlier individual drops before reading it.
    func finishPictures() async {
        for drop in pending.values { await drop.job.value }
    }

    /// Independent poses may arrive together. For the same slot the last drop or removal wins,
    /// even if the first picture is still being decoded off the main thread.
    @discardableResult
    func replace(_ pose: Pose, with url: URL?, resting: Bool = false, then show: @escaping @MainActor (Result<String?, CheckProblem>) -> Void) -> Task<Void, Never>? {
        serial += 1
        let id = serial, name = prefs.persona.name
        func supersede(_ key: String) {
            for (earlier, drop) in pending where earlier < id && drop.name == name && drop.keys.contains(key) {
                pending[earlier]?.keys.remove(key)
                if drop.keys.count == 1 { drop.job.cancel() }
            }
        }
        func save(_ file: String?) {
            var old: String?
            guard prefs.change(name, { character in
                old = character.wear(file, for: pose, resting: resting)
                if pose == .idle { character.importedAt = nil }
            }) else { if let file { discard([file]) }; return }
            if let old { discard([old]) }
            if prefs.persona.name == name { show(.success(file)) }
        }
        // Idle has only one destination, even when the converted file ends in .rest.png.
        let key = resting && pose != .idle ? pose.restKey : pose.rawValue
        guard let url else { supersede(key); save(nil); return nil }
        // Unlabelled festival pictures need decoding before we know which of the two slots they replace.
        let label = Pose.sheet(url.deletingPathExtension().lastPathComponent)
        let keys: Set<String>
        if resting || !Pose.festive.contains(pose) { keys = [key] }
        else if label?.pose == pose && label?.resting == true { keys = [pose.restKey] }
        else { keys = [pose.rawValue, pose.restKey] }
        if keys.count == 1, let key = keys.first { supersede(key) }
        let background = pose == .idle ? prefs.iconBackground : .keep
        let job = Task {
            defer { pending[id] = nil }
            guard !Task.isCancelled else { return }
            let result = await Controller.importPicture(url, pose: pose, into: home, background: background)
            guard !Task.isCancelled else {
                if case .success(let file) = result { discard([file]) }
                return
            }
            switch result {
            case .success(let file):
                let destination = pose != .idle && file.hasSuffix(Resting.mark) ? pose.restKey : key
                guard pending[id]?.keys.contains(destination) == true else { discard([file]); return }
                supersede(destination)
                save(file)
            case .failure(let error): show(.failure(error))
            }
        }
        pending[id] = Pending(name: name, keys: keys, job: job)
        return job
    }

    struct Report {
        var learned: [Pose] = []
        var preview: Pose?
        var refused: [String] = []
    }

    /// An idle picture identifies a whole character. Never install it if even one of its other
    /// pictures failed. A folder of extra moves may contribute just the usable pictures.
    func install(_ set: Controller.SheetSet, for name: String, revision: Date?) async -> Report {
        let files = FileManager.default, whole = set.sheets[.idle] != nil
        let failed = Report(refused: [set.name])
        guard let staging = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true) else { return failed }
        defer { try? files.removeItem(at: staging) }
        var report = Report(), ready: [(pose: Pose, file: String)] = []
        let sheets = (Array(set.sheets) + Array(set.rests)).sorted { $0.key.rawValue < $1.key.rawValue }
        for (pose, url) in sheets {
            guard !Task.isCancelled else { return failed }
            switch await Controller.importPicture(url, pose: pose, into: staging, background: .keep) {
            case .success(let file): ready.append((pose, file))
            case .failure:
                report.refused.append(url.lastPathComponent)
                if whole { return report }
            }
        }
        guard !ready.isEmpty, !Task.isCancelled else { return report }

        // No suspension from here until publication. Merge with the current preferences, since
        // the user could have adjusted the background or direction while we were reading.
        let before = prefs.persona(named: name)
        guard whole || before != nil else { return failed }
        var character = before ?? Persona(name: name), moved: [String] = []
        defer { discard(moved) }
        for (pose, file) in ready {
            do { try files.moveItem(at: staging.appending(path: file), to: home.appending(path: file)) }
            catch { return failed }
            moved.append(file)
            _ = character.wear(file, for: pose)
            if pose != .idle {
                report.learned.append(pose)
                if file.hasSuffix(Resting.mark) { report.preview = pose }
            }
        }
        if whole { character.importedAt = revision }
        if let before {
            guard prefs.change(before.name, { $0 = character }) else { return failed }
            discard(before.files)
        } else if !prefs.add(character) { return failed }
        return report
    }
}
