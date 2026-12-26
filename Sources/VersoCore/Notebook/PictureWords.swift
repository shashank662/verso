import Foundation
import Vision

public actor PictureWords {
    public static let shared = PictureWords()
    private static let limit = 4000
    private let lowPower: @Sendable () -> Bool
    private let recognise: @Sendable (Data) async throws -> String
    private var last: Task<Void, Never>?

    public init(lowPower: @escaping @Sendable () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
                recognise: (@Sendable (Data) async throws -> String)? = nil) {
        self.lowPower = lowPower
        self.recognise = recognise ?? Self.vision
    }

    public var available: Bool { !lowPower() }

    public func read(_ picture: Data, patterns: [String] = []) async -> String? {
        guard !Task.isCancelled, !lowPower(), picture.count <= Copied.pictureLimit else { return nil }
        // An actor can take the next call while Vision is still busy. Wait for the whole request.
        let job = Task.detached(priority: .utility) { [last, lowPower, recognise] () -> String? in
            await last?.value
            guard !Task.isCancelled, !lowPower(), Copied.header(picture) != nil,
                  let words = try? await recognise(picture), !Task.isCancelled, !lowPower() else { return nil }
            let isPrivate = Copied.isPrivate(words, patterns: patterns) || words.split(whereSeparator: \.isNewline).contains { Copied.containsSecret(String($0)) }
            return isPrivate ? "" : String(words.prefix(Self.limit))
        }
        last = Task.detached(priority: .utility) { _ = await job.value }
        let center = NotificationCenter.default
        let token = center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil) { [lowPower] _ in
            if lowPower() { job.cancel() }
        }
        defer { center.removeObserver(token) }
        return await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
    }

    private static func vision(_ data: Data) async throws -> String {
        var request = RecognizeTextRequest()
        request.automaticallyDetectsLanguage = true
        var text = ""
        for line in try await request.perform(on: data) {
            try Task.checkCancellation()
            guard let best = line.topCandidates(1).first else { continue }
            if !text.isEmpty { text += "\n" }
            text += best.string
        }
        return text
    }
}
