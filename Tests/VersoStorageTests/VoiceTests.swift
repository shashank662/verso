@preconcurrency import AVFoundation
import Darwin
import Foundation
import Speech
import Testing
@testable import VersoCore

/// Made-up sound, so that no test ever needs the microphone.
private func tone(_ seconds: Double, rate: Double, channels: AVAudioChannelCount = 1, hertz: Double = 440, volume: Float = 0.5,
                  format: AVAudioCommonFormat = .pcmFormatFloat32) -> [AVAudioPCMBuffer] {
    // More than two channels need to be told what they are.
    let layout = switch channels { case 1: kAudioChannelLayoutTag_Mono; case 2: kAudioChannelLayoutTag_Stereo; default: kAudioChannelLayoutTag_DiscreteInOrder | channels }
    let sound = AVAudioFormat(commonFormat: format, sampleRate: rate, interleaved: false, channelLayout: AVAudioChannelLayout(layoutTag: layout)!)
    let total = Int(seconds * rate)
    return stride(from: 0, to: total, by: 2048).map { start in
        let count = min(2048, total - start), buffer = AVAudioPCMBuffer(pcmFormat: sound, frameCapacity: 2048)!
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(channels) {
            for i in 0..<count {
                // Only the first microphone hears the tone; the others hear nothing.
                let sample = channel == 0 || channels <= 2 ? volume * Float(sin(2 * .pi * hertz * Double(start + i) / rate)) : 0
                if format == .pcmFormatInt16 { buffer.int16ChannelData![channel][i] = Int16(sample * 32767) } else { buffer.floatChannelData![channel][i] = sample }
            }
        }
        return buffer
    }
}

/// The whole recording as numbers.
private func samples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    var all: [Float] = []
    while file.framePosition < file.length {
        try file.read(into: buffer)
        if buffer.frameLength == 0 { break }
        all += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
    }
    return all
}

/// How often the sound crosses zero, which for a plain tone is twice its pitch.
private func pitch(_ samples: ArraySlice<Float>, rate: Double = VoiceWriter.sampleRate) -> Double {
    let crossings = zip(samples, samples.dropFirst()).count { ($0 < 0) != ($1 < 0) }
    return Double(crossings) / 2 / (Double(samples.count) / rate)
}

@Suite("Voice")
final class VoiceTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "verso-voice-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    private func record(_ buffers: [AVAudioPCMBuffer], to url: URL? = nil) throws -> URL {
        let url = url ?? VoiceFiles.newURL(in: folder), writer = try VoiceWriter(url: url)
        buffers.forEach(writer.write)
        #expect(writer.error == nil)
        writer.close()
        return url
    }

    // MARK: Writing

    @Test(arguments: [(48_000, 2), (44_100, 1), (16_000, 1), (48_000, 4), (96_000, 1), (24_000, 1), (8_000, 1)] as [(Double, AVAudioChannelCount)])
    func everyKindOfInput(rate: Double, channels: AVAudioChannelCount) throws {
        let url = VoiceFiles.newURL(in: folder), writer = try VoiceWriter(url: url)
        tone(2, rate: rate, channels: channels).forEach(writer.write)
        #expect(writer.error == nil)
        #expect(abs(writer.seconds - 2) < 0.05)
        writer.close()
        let sound = try samples(url)
        #expect(abs(Double(sound.count) / VoiceWriter.sampleRate - 2) < 0.15)
        let middle = sound[(sound.count / 4)..<(sound.count * 3 / 4)]
        #expect(abs(pitch(middle) - 440) < 8, "neither too fast nor too slow")
        #expect((middle.max() ?? 0) > 0.35 && (middle.max() ?? 0) < 0.65, "as loud as it was")
    }

    @Test func theInputMayChangeMidway() throws {
        // Built-in microphone, then headphones, then an audio interface, then back.
        let inputs: [(Double, AVAudioChannelCount)] = [(48_000, 1), (16_000, 1), (44_100, 2), (48_000, 4), (48_000, 1)]
        let url = try record(inputs.flatMap { tone(1, rate: $0.0, channels: $0.1) })
        let sound = try samples(url), second = Int(VoiceWriter.sampleRate)
        #expect(abs(Double(sound.count) / VoiceWriter.sampleRate - 5) < 0.3)
        for i in 0..<5 { #expect(abs(pitch(sound[(i * second + second / 4)..<(i * second + second * 3 / 4)]) - 440) < 10, "second \(i)") }
    }

    @Test func wholeNumberSamplesAndOddBuffers() throws {
        let url = VoiceFiles.newURL(in: folder), writer = try VoiceWriter(url: url)
        let empty = tone(0.1, rate: 48_000)[0]
        empty.frameLength = 0
        writer.write(empty)
        tone(1, rate: 48_000, format: .pcmFormatInt16).forEach(writer.write)
        for size in [1, 2, 3, 7] as [AVAudioFrameCount] { let tiny = tone(0.1, rate: 44_100)[0]; tiny.frameLength = size; writer.write(tiny) }
        #expect(writer.error == nil)
        writer.close()
        writer.close()
        writer.write(tone(0.1, rate: 48_000)[0])
        #expect(abs(pitch(try samples(url)[6000..<18000]) - 440) < 8)
    }

    @Test func loudness() throws {
        let heard = Collector<Float>()
        let writer = try VoiceWriter(url: folder.appending(path: "x.aac")) { heard.add($0) }
        for volume in [0, 0.001, 0.01, 0.1, 1] as [Float] { writer.write(tone(0.03, rate: 48_000, volume: volume)[0]) }
        #expect(heard.all.first == 0 && heard.all == heard.all.sorted() && heard.all.last! > 0.9)
        #expect(heard.all.allSatisfy { (0...1).contains($0) })
        writer.write(tone(0.03, rate: 48_000, volume: 1, format: .pcmFormatInt16)[0])
        #expect(heard.all.last! > 0.9, "whole-number samples are heard too")
        for odd in [Float.nan, .infinity, -1, 0] { #expect((0...1).contains(VoiceWriter.scaled(odd))) }
    }

    @Test func aRecordingSurvivesBeingKilled() async throws {
        let raw = VoiceFiles.newURL(in: folder), notes = folder.appending(path: "seconds.txt")
        await #expect(processExitsWith: .signal(SIGKILL)) { [raw = raw as URL, notes = notes as URL] in
            let writer = try VoiceWriter(url: raw)
            for buffer in tone(8, rate: 48_000) { writer.write(buffer); try Data("\(writer.seconds)".utf8).write(to: notes) }
            dieNow()
        }
        let written = try #require(Double(String(contentsOf: notes, encoding: .utf8)))
        #expect(written > 7.5)
        #expect(abs(Double(try samples(raw).count) / VoiceWriter.sampleRate - written) < 0.5, "at most the last moment is missing")
        #expect(VoiceFiles.orphans(in: folder, known: []).map(\.lastPathComponent) == [raw.lastPathComponent])
        let finished = try #require(await VoiceFiles.finish(raw))
        #expect(abs(finished.duration - written) < 0.5)
        #expect(abs(Double(try samples(folder.appending(path: finished.file)).count) / VoiceWriter.sampleRate - written) < 0.5)
        #expect(names == [finished.file, "seconds.txt"].sorted())
    }

    @Test func aFullDiskKeepsWhatWasRecordedBefore() async throws {
        let raw = VoiceFiles.newURL(in: folder)
        await #expect(processExitsWith: .success) { [raw = raw as URL] in
            signal(SIGXFSZ, SIG_IGN)
            var limit = rlimit(rlim_cur: 12_000, rlim_max: 12_000)    // about three seconds
            setrlimit(RLIMIT_FSIZE, &limit)
            let writer = try VoiceWriter(url: raw)
            tone(20, rate: 48_000).forEach(writer.write)
            #expect(writer.error != nil, "the user has to be told")
            writer.close()
        }
        let finished = try #require(await VoiceFiles.finish(raw))
        #expect(finished.duration > 1.5)
        #expect(try samples(folder.appending(path: finished.file)).count > 24_000)
    }

    // MARK: Finishing

    @Test func finishing() async throws {
        let raw = try record(tone(3, rate: 48_000))
        #expect(raw.lastPathComponent.hasPrefix("recording-"))
        let finished = try #require(await VoiceFiles.finish(raw))
        #expect(finished.file.hasSuffix(".m4a") && !finished.file.contains("recording"))
        #expect(abs(finished.duration - 3) < 0.15)
        #expect(finished.peaks.count == VoiceFiles.peakCount && finished.peaks.max()! > 200)
        #expect(names == [finished.file], "nothing else is left lying around")
        #expect(abs(pitch(try samples(folder.appending(path: finished.file))[12_000..<60_000]) - 440) < 8)
        #expect(VoiceFiles.orphans(in: folder, known: [finished.file]) == [])
    }

    @Test func aSlipOfTheFingerIsForgotten() async throws {
        #expect(await VoiceFiles.finish(try record(tone(0.2, rate: 48_000))) == nil)
        #expect(await VoiceFiles.finish(try record([])) == nil)
        #expect(await VoiceFiles.finish(folder.appending(path: "recording-missing.aac")) == nil)
        #expect(names == [])
        #expect(await VoiceFiles.finish(try record(tone(0.8, rate: 48_000))) != nil)
    }

    /// "Can't be read" is not the same as "empty". Someone's words may still be in there.
    @Test func aRecordingThatCannotBeReadIsNotDeleted() async throws {
        let raw = try record(tone(3, rate: 48_000))
        chmod(raw.path, 0)
        #expect(await VoiceFiles.finish(raw) == nil)
        #expect(names == [raw.lastPathComponent])
        chmod(raw.path, 0o600)
        #expect(await VoiceFiles.finish(raw) != nil, "and later it works after all")
        let odd = folder.appending(path: "recording-odd.aac")
        try Data(repeating: 0x5A, count: 40_000).write(to: odd)
        #expect(await VoiceFiles.finish(odd) == nil)
        #expect(names.contains("recording-odd.aac"))
    }

    /// The app may stop after a recording was repackaged but before it was filed.
    @Test func aFinishedRecordingThatWasNeverFiled() async throws {
        let finished = try #require(await VoiceFiles.finish(try record(tone(2, rate: 48_000))))
        let orphan = try #require(VoiceFiles.orphans(in: folder, known: []).first), before = try Data(contentsOf: orphan)
        let again = try #require(await VoiceFiles.finish(orphan))
        #expect(again == finished)
        #expect(names == [finished.file])
        #expect(try Data(contentsOf: orphan) == before, "it was fine as it was")
    }

    @Test func aCrashBetweenCopyAndCleanUpDoesNotFileItTwice() async throws {
        let raw = try record(tone(2, rate: 48_000)), copy = try Data(contentsOf: raw)
        let finished = try #require(await VoiceFiles.finish(raw))
        try copy.write(to: raw)    // as if the app had stopped just before removing the original
        let orphans = VoiceFiles.orphans(in: folder, known: [])
        #expect(orphans.count == 1, "one recording, not two: \(orphans.map(\.lastPathComponent))")
        for orphan in orphans { #expect(await VoiceFiles.finish(orphan)?.file == finished.file) }
        #expect(names == [finished.file])
        try copy.write(to: raw)
        #expect(VoiceFiles.orphans(in: folder, known: [finished.file]) == [], "it is already in the list")
    }

    @Test func orphans() throws {
        for name in ["b.m4a", "a.aac", "known.m4a", ".hidden.partial.m4a", "notes.txt", "recording-c.aac"] { try Data([1]).write(to: folder.appending(path: name)) }
        #expect(VoiceFiles.orphans(in: folder, known: ["known.m4a"]).map(\.lastPathComponent) == ["a.aac", "b.m4a", "recording-c.aac"])
        #expect(VoiceFiles.orphans(in: folder.appending(path: "nowhere"), known: []) == [])
    }

    @Test func fileNames() {
        let first = VoiceFiles.newURL(in: folder, now: Date(timeIntervalSince1970: 1_766_500_000)), second = VoiceFiles.newURL(in: folder, now: Date(timeIntervalSince1970: 1_766_500_000))
        #expect(first != second, "two in one second")
        #expect(first.lastPathComponent.wholeMatch(of: /recording-\d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d-[0-9A-F]{4}\.aac/) != nil, "\(first.lastPathComponent)")
        #expect(VoiceFiles.newURL(in: folder, now: Date(timeIntervalSince1970: 1_766_600_000)).lastPathComponent > first.lastPathComponent)
    }

    @Test func aLongRecordingIsMeasuredInPieces() async throws {
        let raw = VoiceFiles.newURL(in: folder), writer = try VoiceWriter(url: raw), minute = tone(60, rate: 24_000)
        for _ in 0..<10 { minute.forEach(writer.write) }
        writer.close()
        let finished = try #require(await VoiceFiles.finish(raw))
        #expect(abs(finished.duration - 600) < 1)
        #expect(finished.peaks.count == VoiceFiles.peakCount && finished.peaks.min()! > 200, "sound from beginning to end")
    }

    // MARK: Speech to text

    /// One that is always the same, since the list comes in a different order every time.
    private static func english() async -> [Locale] {
        await SpeechTranscriber.installedLocales.filter { $0.language.languageCode == .english }.sorted { $0.identifier < $1.identifier }
    }

    @Test(.enabled("English speech recognition is not installed on this Mac") { await !english().isEmpty }, .timeLimit(.minutes(1)))
    func speechBecomesText() async throws {
        let spoken = folder.appending(path: "spoken.aiff")
        #expect(try launch(URL(filePath: "/usr/bin/say"), ["-o", spoken.path, "Remember to buy milk and call the dentist tomorrow morning."]).status == 0)
        let raw = VoiceFiles.newURL(in: folder), writer = try VoiceWriter(url: raw), file = try AVAudioFile(forReading: spoken)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
        while file.framePosition < file.length { try file.read(into: buffer, frameCount: 4096); writer.write(buffer) }
        writer.close()
        let finished = try #require(await VoiceFiles.finish(raw))

        // An app may hold on to five languages. Whoever has tried out that many must still be able to use a sixth.
        let installed = await Self.english(), locale = installed[0]
        for other in installed.dropFirst() where await AssetInventory.reservedLocales.count < AssetInventory.maximumReservedLocales { _ = try? await AssetInventory.reserve(locale: other) }
        let text = try await Transcriber.transcribe(folder.appending(path: finished.file), language: locale, mayDownload: false).lowercased()
        for other in installed.dropFirst() { await AssetInventory.release(reservedLocale: other) }
        #expect(text.contains("milk") && text.contains("dentist"), "\(text)")

        // Silence has no words, and must neither hang nor fail.
        let quiet = try #require(await VoiceFiles.finish(try record(tone(1.5, rate: 48_000, volume: 0))))
        #expect(try await Transcriber.transcribe(folder.appending(path: quiet.file), language: locale, mayDownload: false).count < 5)
        await #expect(throws: (any Error).self) { try await Transcriber.transcribe(self.folder.appending(path: "missing.m4a"), language: locale, mayDownload: false) }
    }

    @Test func aDownloadThatDoesNotStopOnCancellation() async throws {
        let began = ContinuousClock.now
        await #expect(throws: Transcriber.Problem.needsDownload) {
            try await Transcriber.install(within: .milliseconds(40)) {
                // An installer outside the app may not respond to cancellation.
                try await Task.detached { try await Task.sleep(for: .seconds(60)) }.value
            }
        }
        #expect(ContinuousClock.now - began < .seconds(30))
        try await Transcriber.install(within: .seconds(30)) {}
    }

    @Test func languages() async {
        let known = await Transcriber.languages()
        #expect(known.map(Transcriber.name) == known.map(Transcriber.name).sorted())
        await #expect(throws: Transcriber.Problem.unsupportedLanguage) { try await Transcriber.transcribe(self.folder, language: Locale(identifier: "tlh"), mayDownload: false) }
    }
}
