@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

@MainActor final class VoiceDeskTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-voice-\(UUID().uuidString)", directoryHint: .isDirectory))
    private let store: Store, prefs: Preferences, voice: VoiceDesk

    init() throws {
        store = try Store(home: home)
        prefs = Preferences(store: store)
        voice = VoiceDesk(store: store, prefs: prefs)
        voice.read = { _, _ in "Words" }
    }

    deinit { try? FileManager.default.removeItem(at: home.root) }

    private func record(_ writer: VoiceWriter, seconds: Int) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: VoiceWriter.sampleRate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048))
        buffer.frameLength = 2048
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<2048 { samples[i] = 0.4 * sin(Float(i) * 0.1) }
        for _ in 0..<(seconds * Int(VoiceWriter.sampleRate) / 2048) { writer.write(buffer) }
    }

    @Test(arguments: [true, false])
    func recoveryLeavesTheCurrentRecordingAlone(_ stillRecording: Bool) async throws {
        try FileManager.default.createDirectory(at: home.voice, withIntermediateDirectories: true)
        prefs.transcribes = false
        let file = VoiceFiles.newURL(in: home.voice), writer = try VoiceWriter(url: file)
        (voice.file, voice.state) = (file, .recording(since: .now - 20))
        try record(writer, seconds: 5)
        if stillRecording { await voice.pickUp() }
        try record(writer, seconds: 15)
        writer.close()
        var saved = 0
        voice.onSaved = { _ in saved += 1 }
        voice.stop()
        await voice.pickUp()
        let deadline = ContinuousClock.now + .seconds(5)
        while saved == 0 && voice.state == .idle && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        await voice.pickUp()
        #expect(saved == 1)
        #expect(store.ideas.count == 1)
        let note = try #require(store.ideas.first)
        #expect(note.duration > 19)
        #expect(!note.labels.contains("recovered"))
        #expect(voice.state == .idle && store.problem == nil)
    }

    @Test func savingDuringRecoveryKeepsOnlyOneCopy() async throws {
        try FileManager.default.createDirectory(at: home.voice, withIntermediateDirectories: true)
        prefs.transcribes = false
        let old = VoiceFiles.newURL(in: home.voice, now: .now - 300)
        let current = VoiceFiles.newURL(in: home.voice)
        for url in [old, current] {
            let writer = try VoiceWriter(url: url)
            try record(writer, seconds: 2)
            writer.close()
        }
        (voice.file, voice.state) = (current, .recording(since: .now - 2))
        let finish = Task { voice.stop() }
        await voice.pickUp()
        await finish.value
        await voice.pickUp()
        #expect(store.ideas.count == 2)
        #expect(store.ideas.count { $0.labels.contains("recovered") } == 1)
        #expect(Set(store.ideas.compactMap(\.audioFile)).count == 2)
    }

    @Test(arguments: [true, false])
    func playbackThatCannotStartOrResumeStopsRightAway(_ resuming: Bool) throws {
        final class Mute: AVAudioPlayer {
            var starts = false
            override var isPlaying: Bool { starts }
            override func play() -> Bool { starts }
            override func pause() { starts = false }
        }
        try FileManager.default.createDirectory(at: home.voice, withIntermediateDirectories: true)
        let file = VoiceFiles.newURL(in: home.voice), writer = try VoiceWriter(url: file)
        try record(writer, seconds: 1)
        writer.close()
        let player = Player(), mute = try Mute(contentsOf: file)
        player.open = { _ in mute }
        if resuming {
            mute.starts = true
            #expect(player.toggle(1, file))
            player.seek(1, to: 0.5)
            #expect(player.toggle(1, file) && player.isPaused)
        }
        #expect(!player.toggle(1, file))
        #expect(player.playing == nil && !player.isPaused && player.progress == 0)
    }

    @Test func switchingIdeasBackOnWhileTranscribing() async throws {
        prefs.transcribes = true
        let id = try #require(store.addVoice(file: "first.m4a", duration: 2, peaks: []))
        var calls = 0
        voice.read = { _, _ in
            calls += 1
            if calls == 1 {
                _ = self.prefs.setFeature(.ideas, on: false)
                self.voice.pause()
                _ = self.prefs.setFeature(.ideas, on: true)
                await self.voice.pickUp()
            }
            return "Finished"
        }
        await voice.pickUp()
        #expect(calls == 2 && store.ideas.first { $0.id == id }?.body == "Finished")
    }

    @Test func aMissingLanguageWaitsWithoutHoldingUpOtherNotes() async throws {
        prefs.transcribes = true
        let second = try #require(store.addVoice(file: "second.m4a", duration: 2, peaks: []))
        let first = try #require(store.addVoice(file: "first.m4a", duration: 2, peaks: []))
        voice.read = { file, _ in
            if file.lastPathComponent == "first.m4a" { throw Transcriber.Problem.needsDownload }
            return "Next"
        }
        await voice.pickUp()
        #expect(store.ideas.first { $0.id == first }?.transcript == .pending)
        #expect(store.ideas.first { $0.id == second }?.body == "Next")
        voice.read = { _, _ in "Back online" }
        await voice.pickUp()
        #expect(store.ideas.first { $0.id == first }?.body == "Back online")
    }

    @Test func aRecordingThatCannotBeKept() async throws {
        try FileManager.default.createDirectory(at: home.voice, withIntermediateDirectories: true)
        let file = VoiceFiles.newURL(in: home.voice)
        try Data(repeating: 7, count: 50_000).write(to: file)
        (voice.file, voice.state) = (file, .recording(since: .now - 300))
        var saved = 0
        voice.onSaved = { _ in saved += 1 }
        voice.stop()
        for _ in 0..<300 where saved == 0 && voice.state == .idle && store.problem == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(saved == 1 || voice.state != .idle || store.problem != nil, "nothing says that it is lost")
    }
}
