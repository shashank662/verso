@preconcurrency import AVFoundation
import AppKit
import VersoCore
import Observation

/// Records voice notes and turns them into text.
@MainActor @Observable
public final class VoiceDesk {
    enum State: Hashable {
        case idle, starting
        case recording(since: Date)
        case blocked    // the user said no to the microphone
        case failed(String)
    }

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let prefs: Preferences
    /// Only set from outside by tests, which must not ask for the microphone.
    var state = State.idle
    /// The last few seconds of loudness, for the moving bars.
    private(set) var levels = [Float](repeating: 0, count: 28)
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var writer: VoiceWriter?
    @ObservationIgnored var file: URL?
    @ObservationIgnored private var keeping: [String: Task<Int?, Never>] = [:]
    @ObservationIgnored private var pickingUp = false
    @ObservationIgnored private var take = 0
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var labels: [String] = []
    @ObservationIgnored private var lastLevel = Date.distantPast
    private(set) var transcribing: Set<Int> = []
    @ObservationIgnored private var readings: [Int: Task<String, Error>] = [:]

    func pause() {
        stop()
        dismissProblem()
        for task in readings.values { task.cancel() }
    }
    /// Tells the icon to look as if it is listening.
    @ObservationIgnored var onChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var onSaved: (Int) -> Void = { _ in }
    @ObservationIgnored var onInterrupted: () -> Void = {}

    /// Forgetting to stop must not fill the disk.
    static let longest: Duration = .seconds(3600)

    public init(store: Store, prefs: Preferences) { (self.store, self.prefs) = (store, prefs) }

    var isRecording: Bool { if case .recording = state { true } else { false } }

    func toggle(labels: [String] = []) { isRecording ? stop() : start(labels: labels) }

    @ObservationIgnored var askForAccess: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }

    func start(labels: [String] = []) {
        guard prefs.isOn(.ideas), !store.isReadOnly, state != .starting, !isRecording else { return }
        take += 1
        self.labels = labels
        state = .starting
        Task { [take] in
            let allowed = await askForAccess()
            guard self.take == take, state == .starting else { return }    // cancelled or started over while the question was on screen
            guard allowed else { state = .blocked; return }
            do {
                let url = VoiceFiles.newURL(in: store.home.voice)
                let (writer, microphone) = try open(url)
                (self.file, self.writer, self.microphone) = (url, writer, microphone)
                try microphone.start()
                levels = levels.map { _ in 0 }
                state = .recording(since: .now)
                onChange(true)
                limit = Task { try? await Task.sleep(for: Self.longest); if !Task.isCancelled { interrupted(.hour) } }
            } catch {
                discard()
                state = .failed((error as? CheckProblem)?.message ?? "Recording couldn’t start. \(error.localizedDescription)")
            }
        }
    }

    private func open(_ url: URL) throws -> (VoiceWriter, Microphone) {
        let writer = try VoiceWriter(url: url) { [weak self] level in Task { @MainActor in self?.heard(level) } }
        return (writer, Microphone(writer: writer) { [weak self] in Task { @MainActor in if self?.file == url { self?.interrupted(.microphone) } } })
    }

    private func heard(_ level: Float) {
        if writer?.error != nil { interrupted(.disk); return }
        // Ten updates a second look smooth and cost little.
        guard isRecording, Date.now.timeIntervalSince(lastLevel) > 0.09 else { return }
        lastLevel = .now
        levels.removeFirst()
        levels.append(level)
    }

    enum Interruption: String {
        case microphone = "The microphone went away."
        case disk = "The disk is full."
        case hour = "An hour is the longest a recording can be."
    }

    func interrupted(_ reason: Interruption) { finish(reason) }
    func stop() { finish(nil) }

    private func finish(_ reason: Interruption?) {
        guard case .recording(let since) = state, let file else { return }
        let labels = labels, take = take, wasBrief = Date.now.timeIntervalSince(since) < VoiceFiles.shortest
        end()
        let saving = keep(file, labels: labels)
        Task {
            let id = await saving.value
            if let reason {
                // Saving can take a moment. Never cover up a new recording with news of the last one.
                if self.take == take, state == .idle {
                    state = .failed(reason.rawValue + (id == nil ? " Nothing of it could be saved." : " Everything up to then is saved."))
                    onInterrupted()
                }
            } else if let id { onSaved(id) }
            else if !wasBrief {
                let problem = "I couldn’t save this recording. Check the space on your disk and try again."
                if prefs.isOn(.ideas), self.take == take, state == .idle { state = .failed(problem); onInterrupted() }
                else if store.problem == nil { store.problem = problem }
            }
            if let id { await transcribe(id, automatically: true) }
        }
    }

    /// Stops and throws the recording away.
    func cancel() {
        if state == .starting { state = .idle; return }
        guard isRecording else { return }
        discard()
    }

    func dismissProblem() { if !isRecording { state = .idle } }

    private func end() {
        limit?.cancel()
        microphone?.stop()
        (microphone, writer, file, limit) = (nil, nil, nil, nil)
        state = .idle
        onChange(false)
    }

    private func discard() {
        let unwanted = file
        end()
        if let unwanted { store.discardRecording(unwanted.lastPathComponent) }
    }

    /// Reserve the name before handing off to the exporter. Recovery can start as soon as Save returns.
    private func keep(_ raw: URL, labels: [String]) -> Task<Int?, Never> {
        let name = raw.lastPathComponent
        let saving = Task<Int?, Never> {
            defer { keeping[name] = nil }
            guard let done = await VoiceFiles.finish(raw) else { return nil }
            return store.addVoice(file: done.file, duration: done.duration, peaks: done.peaks, labels: labels)
        }
        keeping[name] = saving
        return saving
    }

    /// Finishes what an earlier run could not: recordings cut off by a crash, and ones still waiting for text.
    func pickUp() async {
        guard prefs.isOn(.ideas), !pickingUp else { return }
        pickingUp = true
        defer { pickingUp = false }
        // An export can already have its final name on disk without a row yet.
        while let saving = keeping.values.first { _ = await saving.value }
        guard var known = store.knownRecordings() else { return }
        if let file { known.insert(file.lastPathComponent) }
        for raw in VoiceFiles.orphans(in: store.home.voice, known: known) {
            guard prefs.isOn(.ideas), !Task.isCancelled else { return }
            let name = raw.lastPathComponent
            guard name != file?.lastPathComponent, keeping[name] == nil else { continue }
            _ = await keep(raw, labels: ["recovered"]).value
        }
        var last = 0
        while prefs.isOn(.ideas), !Task.isCancelled, let note = store.nextPendingRecording(after: last) {
            last = note.id
            await transcribe(note.id, file: note.file, automatically: true)
            await Task.yield()
        }
    }

    @ObservationIgnored var read: (URL, Locale) async throws -> String = { try await Transcriber.transcribe($0, language: $1) }

    func transcribe(_ id: Int, automatically: Bool = false) async {
        guard let name = store.ideas.first(where: { $0.id == id })?.audioFile else { return }
        await transcribe(id, file: name, automatically: automatically)
    }

    private func transcribe(_ id: Int, file name: String, automatically: Bool) async {
        guard prefs.isOn(.ideas), !store.isReadOnly, !name.isEmpty, !name.contains("/"), !name.contains("\0"), transcribing.insert(id).inserted else { return }
        defer { transcribing.remove(id); readings[id] = nil }
        guard !automatically || prefs.transcribes else { store.setTranscript(id, .none); return }
        if !automatically { store.setTranscript(id, .pending) }
        while prefs.isOn(.ideas), !Task.isCancelled {
            let task = Task {
                try Task.checkCancellation()
                return try await read(store.home.voice.appending(path: name), Locale(identifier: prefs.language))
            }
            readings[id] = task
            let result = await task.result
            // A quick off/on can start recovery while this note still belongs to the old reader.
            if task.isCancelled { continue }
            guard prefs.isOn(.ideas) else { return }
            switch result {
            case .success(let text): store.setTranscript(id, .done, text: text)
            case .failure(Transcriber.Problem.needsDownload): break  // Retry on the next start or click.
            case .failure: store.setTranscript(id, .failed)
            }
            return
        }
    }
}

/// Plays voice notes, one at a time.
@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private(set) var playing: Int?
    private(set) var isPaused = false
    private(set) var progress = 0.0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    @ObservationIgnored var open: (URL) throws -> AVAudioPlayer = { try VoiceFiles.isSealed($0) ? AVAudioPlayer(data: VoiceFiles.contents($0)) : AVAudioPlayer(contentsOf: $0) }

    /// Returns false when the file can't be played.
    func toggle(_ id: Int, _ file: URL) -> Bool {
        if playing == id {
            guard player?.isPlaying == true else { return resume() }
            player?.pause(); ticker?.cancel(); isPaused = true
            return true
        }
        stop()
        guard let player = try? open(file) else { return false }
        player.delegate = self
        self.player = player
        playing = id
        return resume()
    }

    private func resume() -> Bool {
        guard player?.play() == true else { stop(); return false }
        isPaused = false
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { return }
                progress = player.duration > 0 ? player.currentTime / player.duration : 0
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
        return true
    }

    func seek(_ id: Int, to fraction: Double) {
        guard playing == id, let player else { return }
        player.currentTime = min(max(fraction, 0), 0.999) * player.duration
        progress = fraction
    }

    func stop() {
        ticker?.cancel()
        player?.stop()
        (player, playing, progress, isPaused) = (nil, nil, 0, false)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak player] in
            if let player, self.player === player { stop() }
        }
    }
}
