import Foundation

extension Copied {
    // Everything that is copied is kept, whatever it looks like: a filter that guesses only makes copies vanish. What somebody has
    // written down in Settings as never to be kept is the one exception.
    public static let patternLimit = 5
    public static func validPattern(_ pattern: String) -> Bool {
        !pattern.isEmpty && pattern.utf8.count <= 256 && (try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)) != nil
    }

    /// Stop on the first match, an invalid rule or a timeout. A slow rule must never let a copy through.
    public static func isPrivate(_ text: String, patterns: [String], budget: Duration = .milliseconds(100),
                                 timedOut: () -> Void = {}) -> Bool {
        guard text.utf8.count <= textLimit, !text.utf8.contains(0), patterns.count <= patternLimit else { return true }
        let deadline = ContinuousClock.now + budget
        for pattern in patterns {
            guard pattern.utf8.count <= 256, !pattern.isEmpty,
                  let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return true }
            var skip = false
            regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { result, flags, stop in
                if result != nil || flags.contains(.internalError) || ContinuousClock.now >= deadline {
                    skip = true
                    stop.pointee = true
                }
            }
            if ContinuousClock.now >= deadline { timedOut(); return true }
            if skip { return true }
        }
        return false
    }
}
