import CoreGraphics
import Foundation
import UniformTypeIdentifiers
import VersoCore

extension Controller {
    nonisolated static func canBePicture(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    /// Sheets that belong together, and whose they are.
    struct SheetSet: Sendable, Equatable { var name: String; var sheets: [Pose: URL]; var rests: [Pose: URL] = [:]; var traits: CharacterTraits? }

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
                for url in inside(place) where !isFolder(url) && canBePicture(url) {
                    guard let (pose, resting) = Pose.sheet(url.deletingPathExtension().lastPathComponent) else { continue }
                    if resting { set.rests[pose] = set.rests[pose] ?? url } else { set.sheets[pose] = set.sheets[pose] ?? url }
                }
                if !set.sheets.isEmpty || !set.rests.isEmpty {
                    if set.sheets[.idle] != nil {
                        set.traits = CharacterTraits.read(in: place) ?? (owner == place ? nil : CharacterTraits.read(in: owner))
                    }
                    return set
                }
            }
            return nil
        }
        if !childrenOnly, let own = set(folder) { return [own] }
        return inside(folder).filter(isFolder).prefix(40).compactMap(set)
    }

    enum PictureFailure: Error {
        case picture(CheckProblem), save, slow

        var message: String {
            switch self {
            case .picture(let reason): reason.message
            case .save: "I couldn’t save that picture. Please try again."
            case .slow: "This picture takes too long to draw. Try a simpler picture."
            }
        }
    }

    typealias PictureResult = Result<(file: String, colours: CharacterColours?), PictureFailure>

    /// AppKit can spend a long time inside one draw call. Only the waiting task can move
    /// a picture out of staging, so a late answer can never change the next choice.
    nonisolated static func stagePicture(into folder: URL, limit: Duration = .seconds(20),
                                         prepare: @escaping @Sendable (URL) async -> PictureResult) async -> PictureResult {
        let files = FileManager.default
        guard let staging = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true) else { return .failure(.save) }
        defer { try? files.removeItem(at: staging) }
        let deadline = ContinuousClock.now + limit
        let (answers, reply) = AsyncStream<PictureResult>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let work = Task.detached(priority: .userInitiated) { _ = reply.yield(await prepare(staging)) }
        let timer = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            reply.finish()
        }
        defer { work.cancel(); timer.cancel(); reply.finish() }
        var next = answers.makeAsyncIterator()
        guard let result = await next.next(), !Task.isCancelled, ContinuousClock.now < deadline else { return .failure(.slow) }
        if case .success(let picture) = result {
            do { try files.moveItem(at: staging.appending(path: picture.file), to: folder.appending(path: picture.file)) }
            catch { return .failure(.save) }
        }
        return result
    }

    nonisolated static func importPicture(_ url: URL, pose: Pose, into folder: URL, background: IconBackground) async -> PictureResult {
        await stagePicture(into: folder) { staging in
            let picture: IconLoader.Picture
            do { picture = try IconLoader.read(url) }
            catch { return .failure(.picture(CheckProblem((error as? IconProblem ?? .unreadable).message))) }
            let target: URL
            do {
                if picture.source == nil {
                    // Draw once, with room to trim transparent margins even at the largest Retina size.
                    let image: CGImage
                    do { image = try IconLoader.thumbnail(picture, side: IconLoader.stillDetail) }
                    catch { return .failure(.picture(CheckProblem(IconProblem.unreadable.message))) }
                    target = staging.appending(path: "\(pose.rawValue)-\(UUID().uuidString.prefix(8)).png")
                    try SpriteSheet.write([(image, 1)], to: target)
                } else if let converted = try SpriteSheet.convert(picture, into: staging, pose: pose) {
                    target = converted
                } else {
                    target = staging.appending(path: "\(pose.rawValue)-\(UUID().uuidString.prefix(8)).\(url.pathExtension.lowercased())")
                    try picture.data.write(to: target)
                }
            } catch let problem as CheckProblem { return .failure(.picture(problem)) }
            catch { return .failure(.save) }
            var colours: CharacterColours?
            do {
                // One that is meant for resting must not take the place of a celebration.
                if !Resting.applies(to: target), let (day, isForRest) = Pose.sheet(url.deletingPathExtension().lastPathComponent), day == pose, isForRest {
                    throw CheckProblem("Its first three pictures have to be the same drawing, and only the eyelids may change.")
                }
                let frames = try IconLoader.load(target, size: 76, scale: 2, background: background)
                if pose == .idle { colours = frames.images.first.map(CharacterColours.sample) }
            } catch {
                return .failure(.picture(error as? CheckProblem ?? CheckProblem((error as? IconProblem)?.message ?? error.localizedDescription)))
            }
            return .success((target.lastPathComponent, colours))
        }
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
    private var held: [UUID: Set<String>] = [:]

    init(_ prefs: Preferences, in home: URL) {
        self.prefs = prefs
        self.home = home
    }

    /// Characters saved by older versions don't have a sample yet. Work through them in the
    /// background, current one first, and only attach a result to the picture it came from.
    func sampleOldPictures() async {
        let first = prefs.persona
        for person in [first] + prefs.personas.filter({ $0.name != first.name }) {
            guard !Task.isCancelled else { return }
            guard person.sample == nil, let file = person.file, !file.contains("/") else { continue }
            let defaults = CharacterTraits.named(person.appearanceName)
            if (person.traits?.ground ?? defaults?.ground) != nil, (person.traits?.accent ?? defaults?.accent) != nil { continue }
            let colour = await IconLoader.decode(priority: .utility) { [home] in
                let frames = try? IconLoader.load(home.appending(path: file), size: 76, scale: 2, background: IconBackground(rawValue: person.background) ?? .keep)
                return frames?.images.first.map(CharacterColours.sample)
            }
            guard !Task.isCancelled, let colour, let current = prefs.personas.first(where: { $0.file == file && $0.sample == nil }) else { continue }
            prefs.change(current.name) { $0.sample = colour }
        }
    }

    /// A crash between moving the file and saving its name can leave a complete but unclaimed picture.
    func tidy(now: Date = .now) async {
        guard let (owned, since) = prefs.knownPictures else { return }
        let kept = owned.union(held.values.joined())
        await Task.detached(priority: .utility) { [home] in
            let files = FileManager.default, cutoff = now.addingTimeInterval(-3600)
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey]
            guard let urls = try? files.contentsOfDirectory(at: home, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return }
            let pictures = urls.filter { (try? $0.resourceValues(forKeys: keys).isRegularFile) == true }
            guard owned.isSubset(of: pictures.map(\.lastPathComponent)) else { return }
            for url in pictures where !kept.contains(url.lastPathComponent) {
                guard let match = url.lastPathComponent.wholeMatch(of: /([a-z]+)-[0-9A-F]{8}(\.rest\.png|\.[a-z0-9]+)/),
                      let pose = Pose(rawValue: String(match.1)),
                      match.2 == Resting.mark ? pose == .idle || Pose.festive.contains(pose) : Controller.canBePicture(url),
                      let info = try? url.resourceValues(forKeys: keys),
                      let made = info.creationDate, made > since, let changed = info.contentModificationDate, max(made, changed) < cutoff else { continue }
                try? files.removeItem(at: url)
            }
        }.value
    }

    /// A second removal may replace the Undo line and share a file with the first.
    /// Keep both sets safe until their own deadlines, even when a picture changes hands.
    func keepForUndo(_ files: [String]) {
        guard !files.isEmpty else { return }
        let id = UUID()
        held[id] = Set(files)
        Task { [weak self] in
            try? await Task.sleep(for: Toast.undoTime)
            guard let self, let files = held.removeValue(forKey: id) else { return }
            discard(Array(files))
        }
    }

    func discard(_ files: [String]) {
        guard !files.isEmpty else { return }
        let kept = Set(prefs.personas.flatMap(\.files)).union(held.values.joined())
        for file in Set(files).subtracting(kept) {
            guard !file.isEmpty, file != ".", file != "..", !file.contains("/") else { continue }
            try? FileManager.default.removeItem(at: home.appending(path: file))
        }
    }

    /// Renaming or removing a character frees its name for someone else.
    func cancel(_ name: String? = nil, movesOnly: Bool = false) {
        if name == nil { held.removeAll() }
        for drop in pending.values where name == nil || drop.name == name {
            if !movesOnly || !drop.keys.contains(Pose.idle.rawValue) { drop.job.cancel() }
        }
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
        func save(_ file: String?, colours: CharacterColours? = nil) {
            var old: String?
            guard prefs.change(name, { character in
                old = character.wear(file, for: pose, resting: resting)
                if pose == .idle { character.importedAt = nil; character.sheetFingerprint = nil; character.sample = colours }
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
                if case .success(let picture) = result { discard([picture.file]) }
                return
            }
            switch result {
            case .success(let picture):
                let file = picture.file
                let destination = pose != .idle && file.hasSuffix(Resting.mark) ? pose.restKey : key
                guard pending[id]?.keys.contains(destination) == true else { discard([file]); return }
                supersede(destination)
                save(file, colours: picture.colours)
            case .failure(let error): show(.failure(CheckProblem(error.message)))
            }
        }
        pending[id] = Pending(name: name, keys: keys, job: job)
        return job
    }

    /// What couldn't be taken over from one folder.
    struct Warning {
        let name: String
        let problem: Report.Problem
        let files: [String]
        var reason: CheckProblem?

        /// However many there are, it is one bubble, with what to do next in it.
        static func note(for warnings: [Warning]) -> SpeechNote? {
            let unsaved = warnings.filter { $0.problem == .save }
            let slow = warnings.first { $0.problem == .slow }
            guard let first = unsaved.first ?? slow ?? warnings.first else { return nil }
            let isOne = warnings.count == 1, who = WatchJudge.clip(first.name, to: 20)
            let files = warnings.flatMap { warning in warning.files.map { isOne ? $0 : "\(warning.name)/\($0)" } }
            let named = files.prefix(isOne ? 2 : 3).map { WatchJudge.clip($0, to: 30) }.joined(separator: ", ")
            let pictures = named + (files.count > (isOne ? 2 : 3) ? " and \(files.count - (isOne ? 2 : 3)) more" : "")
            var title = files.count == 1 ? "One picture can’t be used" : "\(files.count) pictures can’t be used"
            let text: String
            switch first.problem {
            case .save:
                let more = unsaved.count > 1 ? " + \(unsaved.count - 1)" : ""
                title = "I couldn’t save \(WatchJudge.clip(who, to: more.isEmpty ? 17 : 12))\(more)"
                if slow != nil { text = Controller.PictureFailure.slow.message }
                else if let file = files.first {
                    let extra = files.count > 1 ? " + \(files.count - 1)" : ""
                    text = "Replace \(WatchJudge.clip(file, to: 22))\(extra), then drop the folder again."
                } else { text = "Please drop the folder again." }
            case .slow:
                title = "\(WatchJudge.clip(first.files.first ?? who, to: 16)) takes too long to draw"
                text = "Try a simpler picture, then drop the folder again."
            case _ where !isOne && !files.isEmpty: text = "Replace \(pictures), then drop the folder again."
            case .missingIdle(let reason): (title, text) = ("\(who) can’t move in yet", pictures + " — " + WatchJudge.clip(reason.message, to: 90))
            case _ where files.count == 1 && first.reason != nil:
                if first.problem == .unchanged { title = "\(who) stays as before" }
                let reason = WatchJudge.clip(first.reason?.message ?? "", to: 85)
                let next = first.problem == .hops ? " I’ll hop instead." : ""
                text = pictures + " — " + reason + (reason.hasSuffix(".") ? "" : ".") + next
            case .unchanged: (title, text) = ("\(who) stays as before", "Replace \(pictures), then try again.")
            case .hops: text = "I’ll hop instead until you replace \(pictures)."
            case .skipped: text = "Replace \(pictures), then try again."
            }
            return SpeechNote(title: title, text: text, mood: .warn, lasts: 8)
        }
    }

    struct Report {
        enum Problem: Equatable {
            case hops, skipped, missingIdle(CheckProblem), unchanged, save, slow
        }
        var problem: Problem?
        var arrived = false
        var learned: [Pose] = []
        var preview: Pose?
        var refused: [String] = []
        var reason: CheckProblem?
    }

    /// A newcomer only needs idle. For a refresh, mixing two versions of a drawing would make
    /// the character change appearance halfway through a move.
    func install(_ set: Controller.SheetSet, for name: String, revision: Date?, fingerprint: String? = nil) async -> Report {
        let files = FileManager.default, whole = set.sheets[.idle] != nil
        let failed = Report(problem: .save)
        guard let staging = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true) else { return failed }
        defer { try? files.removeItem(at: staging) }
        var sample: CharacterColours?
        var report = Report(), ready: [(pose: Pose, file: String)] = []
        let sheets = (Array(set.sheets) + Array(set.rests)).sorted { $0.key.rawValue < $1.key.rawValue }
        for (pose, url) in sheets {
            guard !Task.isCancelled else { return Report() }
            switch await Controller.importPicture(url, pose: pose, into: staging, background: .keep) {
            case .success(let picture):
                ready.append((pose, picture.file))
                if pose == .idle { sample = picture.colours }
            case .failure(.save): return failed
            case .failure(.slow): return Report(problem: .slow, refused: [url.lastPathComponent])
            case .failure(.picture(let reason)):
                if pose == .idle, prefs.persona(named: name) == nil { return Report(problem: .missingIdle(reason), refused: [url.lastPathComponent]) }
                report.problem = whole ? .hops : .skipped
                report.reason = reason
                report.refused.append(url.lastPathComponent)
            }
        }
        guard !Task.isCancelled else { return Report() }
        if whole, prefs.persona(named: name) != nil, !report.refused.isEmpty { report.problem = .unchanged; return report }
        guard !ready.isEmpty else { return report }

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
        if whole {
            character.sample = sample
            character.traits = set.traits
            character.importedAt = report.refused.isEmpty ? revision : nil
            character.sheetFingerprint = report.refused.isEmpty ? fingerprint : nil
        }
        guard prefs.install(character, select: whole) else { return failed }
        report.arrived = whole
        if let before { discard(before.files) }
        return report
    }
}
