import Accelerate
@preconcurrency import AVFoundation
import Darwin
import Foundation
import Speech

/// Writes sound to disk as it arrives.
///
/// The file is a stream of self-contained AAC packets (ADTS). Unlike .m4a, which is unreadable until it is properly
/// closed, everything up to the last instant survives a crash or a flat battery.
public final class VoiceWriter: @unchecked Sendable {
    public static let sampleRate = 24_000.0
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var frames: AVAudioFramePosition = 0
    /// Set when writing fails, for example because the disk is full. What was written before stays.
    private var failure: (any Error)?
    private let onLevel: @Sendable (Float) -> Void

    public init(url: URL, onLevel: @escaping @Sendable (Float) -> Void = { _ in }) throws {
        self.onLevel = onLevel
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
        ])
    }

    public var seconds: Double { lock.withLock { Double(frames) / Self.sampleRate } }
    public var error: (any Error)? { lock.withLock { failure } }

    /// Accepts any sample rate and channel count, and copes with both changing midway, as happens when headphones connect.
    public func write(_ buffer: AVAudioPCMBuffer) {
        var level = Self.loudness(buffer)
        lock.withLock {
            guard let file, failure == nil, buffer.frameLength > 0 else { return }
            do {
                if converter?.inputFormat != buffer.format {
                    guard let fresh = AVAudioConverter(from: buffer.format, to: file.processingFormat) else { return }
                    // Interfaces with many inputs have no sensible mix, so the first microphone is used.
                    if buffer.format.channelCount > 2 { fresh.channelMap = [0] } else { fresh.downmix = true }
                    converter = fresh
                }
                guard let converter else { return }
                let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.sampleRate / buffer.format.sampleRate) + 64
                guard let out = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity) else { return }
                nonisolated(unsafe) var given = false
                nonisolated(unsafe) let input = buffer
                var problem: NSError?
                converter.convert(to: out, error: &problem) { _, status in
                    if given { status.pointee = .noDataNow; return nil }
                    given = true
                    status.pointee = .haveData
                    return input
                }
                if let problem { throw problem }
                guard out.frameLength > 0 else { return }
                if buffer.floatChannelData == nil { level = Self.loudness(out) }    // whole-number samples, readable only now
                try file.write(from: out)
                frames += AVAudioFramePosition(out.frameLength)
            } catch { failure = error }
        }
        onLevel(level)
    }

    public func close() {
        lock.withLock { file?.close(); file = nil; converter = nil }
    }

    /// 0 for silence to 1 for loud, on a scale that matches how loudness is heard.
    static func loudness(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, buffer.stride, &rms, vDSP_Length(buffer.frameLength))
        return scaled(rms)
    }

    static func scaled(_ amplitude: Float) -> Float {
        guard amplitude > 0 else { return 0 }
        return min(max((20 * log10(amplitude) + 50) / 45, 0), 1)
    }
}

/// Listens to the microphone.
public final class Microphone: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let writer: VoiceWriter
    private var observer: (any NSObjectProtocol)?
    private let onLost: @Sendable () -> Void

    public init(writer: VoiceWriter, onLost: @escaping @Sendable () -> Void) { (self.writer, self.onLost) = (writer, onLost) }

    public func start() throws {
        // Plugging in headphones stops the engine. Carry on with whatever the input is now, in the same file. Set up first,
        // because switching the microphone on is just when a Bluetooth headset changes over.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self else { return }
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            do { try listen() } catch { onLost() }
        }
        do { try listen() } catch {
            stopObserving()
            throw error
        }
    }

    private func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func listen() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Installing a tap on a missing input raises an exception that cannot be caught, so look first.
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CheckProblem("No microphone was found") }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [writer] buffer, _ in writer.write(buffer) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
    }

    public func stop() {
        stopObserving()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        writer.close()
    }
}

/// Looks after the files of finished recordings.
public enum VoiceFiles {
    public struct Finished: Sendable, Hashable {
        public var file: String
        public var duration: Double
        public var peaks: [UInt8]
    }

    static let peakCount = 72
    /// Anything shorter was a slip of the finger.
    public static let shortest = 0.4

    /// Too small to hold even the shortest recording.
    private static let nothing = 1000
    static let unfinished = "recording-"

    /// A crash during export can leave both copies. A retry may find either one already gone.
    static func remove(_ name: String, in folder: URL, keeping needed: Set<String>) -> Bool {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0") else { return false }
        func removeFile(_ file: String) -> Bool {
            needed.contains(file) || unlink(folder.appending(path: file).path) == 0 || errno == ENOENT
        }
        if needed.contains(name) { return true }
        if name.hasSuffix(".m4a"), !removeFile(unfinished + name.dropLast(4) + ".aac") { return false }
        return removeFile(name)
    }

    /// "recording-…" marks one that is still being made.
    public static func newURL(in folder: URL, now: Date = .now) -> URL {
        let stamp = now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current.gregorian))
        return folder.appending(path: "\(unfinished)\(stamp)-\(UUID().uuidString.prefix(4)).aac")
    }

    /// Repackages a raw recording as .m4a without re-encoding it. If that fails, the raw file is kept, since it plays fine too.
    /// Returns nil when there is nothing worth keeping, or when it cannot be read right now. In that case the file stays,
    /// and turns up again as an orphan at the next start.
    public static func finish(_ raw: URL) async -> Finished? {
        guard let done = await finishOpenly(raw) else { return nil }
        let file = raw.deletingLastPathComponent().appending(path: done.file)
        // Should the disk be full, it is encrypted at the next start.
        if Sealed.key(for: file.path) != nil, !Sealed.isSealedFile(file) {
            try? Vault.replace(file, with: Sealed.pack(Data(contentsOf: file), for: file))
        }
        return done
    }

    /// Whether a recording is encrypted, so that no other app could play it.
    public static func isSealed(_ url: URL) -> Bool { Sealed.isSealedFile(url) }

    /// The sound itself.
    public static func contents(_ url: URL) throws -> Data { try Sealed.unpack(Data(contentsOf: url), from: url) }

    /// macOS reads and transcribes sound only from a file. An encrypted recording gets a readable copy for just that long.
    static func open(_ url: URL) throws -> (file: URL, close: () -> Void) {
        guard Sealed.isSealedFile(url) else { return (url, {}) }
        let copy = url.deletingLastPathComponent().appending(path: ".\(UUID()).opened.\(url.pathExtension)")
        let data = try contents(url)
        guard FileManager.default.createFile(atPath: copy.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CheckProblem("The recording couldn’t be opened.") }
        return (copy, { unlink(copy.path) })
    }

    private static func finishOpenly(_ raw: URL) async -> Finished? {
        guard let (duration, peaks) = measure(raw) else {
            if let size = try? FileManager.default.attributesOfItem(atPath: raw.path)[.size] as? Int, size < nothing { unlink(raw.path) }
            return nil
        }
        guard duration >= shortest else {
            try? FileManager.default.removeItem(at: raw)
            return nil
        }
        // Finished before, but the app stopped before it was filed.
        if raw.pathExtension == "m4a" { return Finished(file: raw.lastPathComponent, duration: duration, peaks: peaks) }
        let name = raw.deletingPathExtension().lastPathComponent.replacing(unfinished, with: "")
        let folder = raw.deletingLastPathComponent()
        let target = folder.appending(path: name + ".m4a"), partial = folder.appending(path: "." + name + ".partial.m4a")
        // Or it stopped even earlier, with a good copy made and only the original left to remove.
        if let copy = measure(target), abs(copy.duration - duration) < 0.5 {
            try? FileManager.default.removeItem(at: raw)
            return Finished(file: target.lastPathComponent, duration: duration, peaks: peaks)
        }
        try? FileManager.default.removeItem(at: partial)
        if let export = AVAssetExportSession(asset: AVURLAsset(url: raw), presetName: AVAssetExportPresetPassthrough),
           (try? await export.export(to: partial, as: .m4a)) != nil,
           // Never drop the original before the copy has proven itself.
           let copy = measure(partial), abs(copy.duration - duration) < 0.5,
           (try? FileManager.default.moveItem(at: partial, to: target)) != nil {
            try? FileManager.default.removeItem(at: raw)
            return Finished(file: target.lastPathComponent, duration: duration, peaks: peaks)
        }
        try? FileManager.default.removeItem(at: partial)
        let kept = folder.appending(path: name + ".aac")
        guard (try? FileManager.default.moveItem(at: raw, to: kept)) != nil else { return Finished(file: raw.lastPathComponent, duration: duration, peaks: peaks) }
        return Finished(file: kept.lastPathComponent, duration: duration, peaks: peaks)
    }

    /// Length and waveform, read in small pieces so an hour-long recording needs no more memory than a short one.
    static func measure(_ url: URL) -> (duration: Double, peaks: [UInt8])? {
        guard let opened = try? open(url) else { return nil }
        defer { opened.close() }
        let url = opened.file
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let duration = Double(file.length) / file.fileFormat.sampleRate
        let perPeak = max(1, AVAudioFrameCount(file.length / Int64(peakCount)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: perPeak) else { return (duration, []) }
        var peaks: [UInt8] = []
        while peaks.count < peakCount, file.framePosition < file.length, (try? file.read(into: buffer, frameCount: perPeak)) != nil, buffer.frameLength > 0 {
            var top: Float = 0
            vDSP_maxmgv(buffer.floatChannelData![0], buffer.stride, &top, vDSP_Length(buffer.frameLength))
            peaks.append(UInt8(VoiceWriter.scaled(top) * 255))
        }
        return (duration, peaks)
    }

    /// Recordings that exist on disk but were never filed, because the app stopped at a bad moment.
    public static func orphans(in folder: URL, known: Set<String>) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let names = Set(files.map(\.lastPathComponent))
        return files.filter { file in
            let name = file.lastPathComponent, base = file.deletingPathExtension().lastPathComponent
            guard ["aac", "m4a"].contains(file.pathExtension), !known.contains(name) else { return false }
            // A crash can leave both the original and the finished copy behind. They are one recording: finishing the original
            // takes care of both, and once the copy is filed there is nothing left to do.
            guard base.hasPrefix(unfinished) else { return !names.contains(unfinished + base + ".aac") }
            let finished = base.dropFirst(unfinished.count)
            return !known.contains(finished + ".m4a") && !known.contains(finished + ".aac")
        }.sorted { $0.path < $1.path }
    }
}

/// Speech to text on the Neural Engine. Nothing leaves this Mac.
public enum Transcriber {
    public enum Problem: Error, Hashable, Sendable {
        case unsupportedLanguage
        case needsDownload
    }

    /// Languages that can be transcribed here, sorted by name.
    public static func languages() async -> [Locale] {
        await SpeechTranscriber.supportedLocales.sorted { name($0) < name($1) }
    }

    public static func name(_ locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// macOS lets an app hold on to only a few languages at a time. Lets go of one that is not needed now, because after
    /// trying out a handful of them no new one would ever work again.
    private static func makeRoom(for locale: Locale) async {
        let held = await AssetInventory.reservedLocales
        guard held.count >= AssetInventory.maximumReservedLocales, !held.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }),
              let other = held.first else { return }
        await AssetInventory.release(reservedLocale: other)
    }

    /// The installer may still be winding down after cancellation. Don't make other recordings wait for it.
    static func install(within limit: Duration = .seconds(120), _ download: @escaping @Sendable () async throws -> Void) async throws {
        let (answers, reply) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let work = Task {
            do { try await download(); reply.yield(true) }
            catch { reply.yield(false) }
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            reply.yield(false)
        }
        defer { work.cancel(); timer.cancel(); reply.finish() }
        var next = answers.makeAsyncIterator()
        guard await next.next() == true else { throw Problem.needsDownload }
    }

    /// `mayDownload` allows fetching the language model from Apple the first time a language is used.
    public static func transcribe(_ url: URL, language: Locale, mayDownload: Bool = true) async throws -> String {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { throw Problem.unsupportedLanguage }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        await makeRoom(for: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            guard mayDownload else { throw Problem.needsDownload }
            try await install { try await request.downloadAndInstall() }
        }
        let opened = try VoiceFiles.open(url)
        // Once it is open the readable copy needs no name, so nothing stays behind however this ends.
        let file: AVAudioFile
        do { defer { opened.close() }; file = try AVAudioFile(forReading: opened.file) }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        // Collected at the same time as the file is read, or the analyzer would wait forever for someone to take its results.
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        do {
            if let end = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: end) }
            else { await analyzer.cancelAndFinishNow() }
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return try await text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
