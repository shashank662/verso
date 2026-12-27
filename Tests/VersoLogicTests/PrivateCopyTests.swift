import Foundation
import Testing
@testable import VersoCore

struct PrivateCopyTests {
    @Test func skipTheWholeCopy() {
        let fake = String(repeating: "X", count: 43)
        let prefixes: [String] = ["ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_", "glpat-", "glrt-", "glptt-",
                        "gldt-", "glcbt-", "glagent-", "gloas-", "glwht-", "ntn_", "secret_", "xoxb-", "xoxp-", "sk-", "sk-proj-",
                        "sk-ant-api03-", "AKIA", "ASIA", "AIza", "ya29.", "sk_live_", "rk_live_", "pk_live_", "npm_"]
        var samples = prefixes.map { $0 + fake }
        samples += ["aws_secret_access_key = example", "AWS_SECRET_ACCESS_KEY=example", "eyJfake.abc-123.no_signature",
                    "-----BEGIN OPENSSH PRIVATE KEY-----", "-----BEGIN PRIVATE KEY-----",
                    "https://demo:madeup@example.invalid/path", "redis://:fake@host.invalid",
                    "-----BEGIN PGP PRIVATE KEY BLOCK-----"]
        for sample in samples {
            #expect(Copied(text: sample) == nil)
            #expect(Copied(text: "surrounding text\n\(sample)\nmore text") == nil)
        }
        #expect(Copied(text: "abcd efgh ijkl mnop") == nil && Copied(text: " abcd efgh ijkl mnop\n") == nil)
    }

    @Test func versoKnowsItsOwnRecoveryCode() {
        let code = RecoveryCode.new().text
        for copy in [code, "  " + code.lowercased() + "\n", code.replacingOccurrences(of: "-", with: " "), code.replacingOccurrences(of: "-", with: ""),
                     "Verso recovery code: " + code, "Verso\n" + code + "\nKeep it safe.", code + "."] { #expect(Copied.isPrivate(copy, patterns: []), "\(copy)") }
        // Words of four letters look like a part of it, and every editor has dashes of its own.
        for lead in ["Verso code ", "This code ", "My Mac\ncode\n", "Verso Mac2 "] {
            for _ in 0..<20 { #expect(Copied.isPrivate(lead + RecoveryCode.new().text + " keep it safe", patterns: []), "\(lead)") }
        }
        for dash in ["–", " - ", "-\r\n", "\u{2010}", "\u{2011}", "\u{2212}"] { #expect(Copied.isPrivate(code.replacingOccurrences(of: "-", with: dash), patterns: []), "\(dash)") }
        // Fifty-two letters, but words
        #expect(!Copied.isPrivate("remind Peter to bring the red tickets for the meeting on Friday", patterns: []))
    }

    /// One in sixteen passes the code's own check by accident.
    @Test func tablesOfNumbersAreKept() {
        let numbers = (0..<1000).map { String(1000 + $0 * 7919 % 9000) }, hex = (0..<600).map { String(format: "%04x", $0 * 40503 % 65536) }
        for size in [13, 100, 1000] { #expect(!Copied.isPrivate(numbers.prefix(size).joined(separator: "\n"), patterns: [])) }
        #expect(!Copied.isPrivate((1950...2015).map(String.init).joined(separator: "\t"), patterns: []))
        for start in 0..<200 {
            let rooms = (0..<60).map { String(format: "R%03d", ($0 * 7 + start * 3) % 1000) }.joined(separator: "\n")
            #expect(!Copied.isPrivate(rooms, patterns: []), "from \(start * 3)")
        }
        #expect(!Copied.isPrivate((1...60).map { String(format: "TC%02d", $0) }.joined(separator: " "), patterns: []))
        #expect(!Copied.isPrivate(hex.joined(separator: " "), patterns: []))
    }

    @Test func harmlessLookalikes() {
        let samples = ["593fb0489fa4b12a7b358578d192c13a8f223144", "e612cb1c-7419-46a0-9968-32363fad3205",
                       ".sk-button:hover { background: #fff; }", ".task-management-dashboard-vertical",
                       "a risk-free choice", "sk-", "secret_name", "github_pat_example", "https://user@example.invalid",
                       "abcd efgh ijkl mnopq", "ABCD EFGH IJKL MNOP", "-----BEGIN PUBLIC KEY-----",
                       "I know they have been told that the date moved.", "you will have more than four of them", "abcd efgh ijkl mnop qrst"]
        for sample in samples { #expect(Copied(text: sample)?.text == sample) }
    }
}
