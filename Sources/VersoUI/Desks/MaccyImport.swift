import Foundation
import Observation
import VersoCore

@MainActor @Observable
final class MaccyImport {
    private(set) var folders: [URL] = []
    /// Every app found on this Mac that Verso can read.
    private(set) var sources: [ClipSource] = []
    var chosen: ClipSource?
    var source: ClipSource? { chosen.flatMap { sources.contains($0) ? $0 : nil } ?? sources.first }
    private(set) var message: String?
    private(set) var task: Task<Void, Never>?
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var abandoned: [Int: Task<Void, Never>] = [:]
    /// Whether quitting has to wait for a moment.
    var isBusy: Bool { task != nil || !abandoned.isEmpty }
    @ObservationIgnored private var generation = 0
    @ObservationIgnored var open: @Sendable ([URL]) async throws -> MaccyReader = { try await MaccyReader.open($0) }
    @ObservationIgnored var clock: () -> ContinuousClock.Instant = { .now }
    @ObservationIgnored var match: @MainActor (StandingPins, Copied) async throws -> Int? = { try await $0.match($1) }

    func find(in library: URL) async {
        let found = await MaccyReader.folders(in: library), others = await ClipSource.found(in: library)
        if !Task.isCancelled, task == nil { (folders, sources) = (found, (found.isEmpty ? [] : [.maccy]) + others) }
    }

    func choose(_ source: ClipSource) { (chosen, message) = (source, nil) }

    func stop() {
        guard let task else { return }
        task.cancel()
        // macOS may still be asking for access. The abandoned call owns only its snapshot.
        if opening {
            abandoned[generation] = task
            generation &+= 1
            self.task = nil
            message = "Stopped. Bring over again to finish."
        }
    }

    func stopForQuit(wait: Duration = .seconds(2)) async {
        stop()
        // One that was given up may hold everything the other app has, in a folder of ours. It removes that when it ends.
        let tasks = abandoned.values + [task].compactMap(\.self)
        guard !tasks.isEmpty else { return }
        let (done, signal) = AsyncStream<Void>.makeStream()
        let alarm = Task { try await Task.sleep(for: wait); signal.finish() }
        Task {
            for task in tasks { await task.value }
            signal.finish()
        }
        for await _ in done {}
        alarm.cancel()
    }

    /// `file` is what somebody exported, for an app that can’t be read directly.
    func start(_ desk: NotebookDesk, from source: ClipSource = .maccy, file: URL? = nil) {
        let places = source.needsFile ? [file].compactMap(\.self) : source.places(in: desk.library)
        guard task == nil, source == .maccy ? !folders.isEmpty : !places.isEmpty, desk.present(), !desk.store.isReadOnly else { return }
        if !desk.running { desk.start() }
        guard desk.running else { return }
        message = "Looking for copies…"
        opening = true
        task = Task { [weak desk, folders, open, generation] in
            defer {
                if generation == self.generation {
                    task = nil
                    if Task.isCancelled { message = "Stopped. Bring over again to finish." }
                }
            }
            var opened: MaccyReader?
            do {
                try Task.checkCancellation()
                let reader = if source == .maccy { try await open(folders) } else { try await MaccyReader.open(source, places) }
                opened = reader
                try Task.checkCancellation()
                opening = false
                guard let desk else { await reader.close(); return }
                await desk.ready()
                await desk.pruning?.value
                guard let clips = desk.clips else { throw CheckProblem("Open Notebook and try again.") }
                let result = try await bringOver(reader, desk, clips, source.title)
                try Task.checkCancellation()
                message = [result, reader.refusal].compactMap(\.self).joined(separator: " ")
                desk.readPictures()
            } catch {
                if !Task.isCancelled { message = (error as? CheckProblem)?.message ?? "Check the space on your Mac and try again." }
            }
            await opened?.close()
            abandoned[generation] = nil
        }
    }

    private func bringOver(_ reader: MaccyReader, _ desk: NotebookDesk, _ clips: Clips, _ app: String) async throws -> String {
        let start = desk.options, store = desk.store, pins = StandingPins(store.home)
        var result = Result(), seen = 0
        var refresh = clock() + .milliseconds(500)
        defer { clips.publishImport() }
        while let item = try await reader.next(start) {
            try Task.checkCancellation()
            seen += 1
            if seen == 1 || seen.isMultiple(of: 20) { message = "Checked \(seen.formatted())…" }
            switch item {
            case .excluded: result.excluded += 1
            case .unreadable: result.unreadable += 1
            case .copy(let copy, let date, let isGuess, let pin, let name):
                while true {
                    try Task.checkCancellation()
                    let version = store.notebookVersion
                    let existing: Int?
                    do { existing = try await match(pins, copy) }
                    catch where version != store.notebookVersion { await Task.yield(); continue }
                    try Task.checkCancellation()
                    guard version == store.notebookVersion else { await Task.yield(); continue }
                    let now = Date.now, stamp = min(date, now)
                    if !pin.isEmpty {
                        guard let kept = try await store.bringOverPin(copy, matching: existing, version: version, date: stamp,
                            key: pin, name: name, readPictures: desk.options.readsPictures) else { await Task.yield(); continue }
                        if existing != nil { result.here += 1 }
                        else {
                            result.pins += 1
                            if pin != ClipSource.Copies.pinned { result.lettered += 1 }
                            if kept { result.letters += 1 }
                        }
                        break
                    }
                    if existing != nil { result.here += 1; break }
                    switch try await clips.bringOver(copy, date: stamp, isGuess: isGuess, readPictures: desk.options.readsPictures, now: now) {
                    case .alreadyHere: result.here += 1
                    case .outsideLimits: result.behind += 1
                    case .added(let displaced):
                        result.copies += 1
                        result.displaced += displaced
                    case .widen(let count, let oldest):
                        try Task.checkCancellation()
                        try await widen(desk, clips, count, now.timeIntervalSince(oldest))
                        continue
                    }
                    break
                }
            }
            if clock() >= refresh {
                clips.publishImport()
                refresh = clock() + .milliseconds(500)
            }
        }
        return result.summary(start, desk.options, app)
    }

    /// Save before inserting the first copy that wouldn't survive a restart.
    private func widen(_ desk: NotebookDesk, _ clips: Clips, _ count: Int, _ age: Double) async throws {
        let previous = desk.options
        desk.change {
            $0.count = max($0.count, NotebookDesk.Options.counts.first { $0 >= count } ?? 1000)
            if $0.days != 0 {
                let days = NotebookDesk.Options.days.first { Double($0) * 86400 > age } ?? 0
                $0.days = days == 0 ? 0 : max($0.days, days)
            }
        }
        await desk.pruning?.value
        guard desk.options.limits != previous.limits, clips.limits == desk.options.limits else {
            throw CheckProblem("I couldn’t change how long to keep copies. Check your settings and try again.")
        }
    }

    private struct Result {
        var copies = 0, pins = 0, lettered = 0, letters = 0, here = 0, excluded = 0, unreadable = 0, behind = 0, displaced = 0

        func summary(_ old: NotebookDesk.Options, _ new: NotebookDesk.Options, _ app: String) -> String {
            var words = ["Brought over \(copies) \(copies == 1 ? "copy" : "copies") and \(pins) \(pins == 1 ? "pin" : "pins")."]
            if pins == 1, lettered == 1 { words.append(letters == 1 ? "The pin kept its letter." : "That letter was unavailable.") }
            if pins > 1, lettered > 0 { words.append("\(letters) with their letter, \(pins - letters) without.") }
            if here > 0 { words.append("\(here) already here.") }
            if excluded > 0 { words.append("\(excluded) private or excluded.") }
            if unreadable > 0 { words.append("\(unreadable) unreadable or too large.") }
            if behind > 0 { words.append("\(behind) older \(behind == 1 ? "copy" : "copies") stayed in \(app).") }
            if displaced > 0 { words.append("\(displaced) older \(displaced == 1 ? "copy" : "copies") made room for newer ones.") }
            if new.days != old.days {
                words.append(new.days == 0 ? "Copies are now kept forever." : "Copies are now kept for \(new.days) days.")
            }
            if new.count != old.count { words.append("Now keeping up to \(new.count.formatted()) copies.") }
            words.append("Pictures still share 500 MB.")
            if !new.enabled { words.append("Turn on Keep what I copy for ⇧⌘V.") }
            return words.joined(separator: " ")
        }
    }
}
