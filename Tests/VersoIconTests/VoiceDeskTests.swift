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
