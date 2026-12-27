import Foundation

extension Copied {
    // Only automatic capture and picture recognition use this filter. Never inspect a manual edit.
    private static let secrets: NSRegularExpression? = {
        let shapes: [String] = [
            #"gh[pousr]_[a-zA-Z0-9]{20,}|github_pat_[a-zA-Z0-9_]{20,}"#,
            #"(?:gl(?:pat|ptt|rt|agent|cbt|dt|imt|ft|soat|wt|ffct|rtr|deploy|oauth|oas|wht)-|GR1348941)[\w-]{10,}"#,
            #"ntn_[a-zA-Z0-9_-]{20,}|secret_[a-zA-Z0-9]{43}"#,
            #"xox[a-z]-[\w-]{10,}|(?<![a-zA-Z0-9])sk-[a-zA-Z0-9_-]{20,}"#,
            #"(?:AKIA|ASIA)[A-Z0-9]{16}|(?i:aws_secret_access_key)"#,
            #"AIza[a-zA-Z0-9_-]{35}|ya29\.[\w.-]{10,}"#,
            #"(?:sk|rk|pk)_live_[a-zA-Z0-9]{16,}|npm_[a-zA-Z0-9]{20,}"#,
            #"(?<![\w-])eyJ[\w-]+\.[\w-]+\.[\w-]+"#,
            #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----"#,
            #"://[^\s/@:]*:[^\s/@]+@"#,
            // An app password of Google, only on its own: "they have been told" stands in many a sentence.
            #"\A\s*[a-z]{4}(?: [a-z]{4}){3}\s*\z"#
        ]
        return try? NSRegularExpression(pattern: shapes.joined(separator: "|"))
    }()

    public static let patternLimit = 5
    public static func validPattern(_ pattern: String) -> Bool {
        !pattern.isEmpty && pattern.utf8.count <= 256 && (try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)) != nil
    }

    /// Stop on the first match, an invalid rule or a timeout. A slow rule must never let a copy through.
    public static func isPrivate(_ text: String, patterns: [String], budget: Duration = .milliseconds(100),
                                 timedOut: () -> Void = {}) -> Bool {
        guard text.utf8.count <= textLimit, !text.utf8.contains(0), patterns.count <= patternLimit, !containsSecret(text) else { return true }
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

    /// Thirteen groups of four, or all of it in one piece.
    /// Looked for at every word: the ones before it may have four letters too.
    private static let recoveryCodes = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9])(?=((?:[A-Za-z0-9]{4}[\s\u2010-\u2015\u2212-]{1,3}){12}[A-Za-z0-9]{4}|[A-Za-z0-9]{52})(?![A-Za-z0-9]))"#)

    private static func isPlain(_ byte: UInt8) -> Bool { 0x30...0x39 ~= byte || 0x61...0x7A ~= byte | 0x20 }

    /// Nearly every copy lacks the pieces a code is made of. One look at the bytes is much quicker than the expression.
    private static func mayHoldCode(_ text: String) -> Bool {
        var run = 0, groups = 0
        for byte in text.utf8 {
            if isPlain(byte) { run += 1; continue }
            if run == 52 { return true }
            if run == 4 { groups += 1 }
            if groups == 13 { return true }
            run = 0
        }
        return run == 52 || run == 4 && groups == 12
    }

    static func containsSecret(_ text: String) -> Bool {
        guard let secrets else { return true }
        // Verso's own, copied again from wherever it was put, with or without a line about what it is.
        let whole = NSRange(text.startIndex..., in: text), source = text as NSString
        var found = false
        if mayHoldCode(text) {
            recoveryCodes?.enumerateMatches(in: text, range: whole) { match, _, stop in
                guard let match else { return }
                let words = source.substring(with: match.range(at: 1))
                // One in sixteen passes the code's own check by accident. A list of rooms, years or hex uses few different letters and
                // digits. A code has more than sixteen, but for one in ten million.
                guard words.utf8.contains(where: { 0x30...0x39 ~= $0 }), Set(words.uppercased().utf8.filter(isPlain)).count > 16, RecoveryCode(words) != nil else { return }
                found = true
                stop.pointee = true
            }
        }
        if found { return true }
        return secrets.firstMatch(in: text, range: whole) != nil
    }
}
