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

    static func containsSecret(_ text: String) -> Bool {
        guard let secrets else { return true }
        return secrets.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
