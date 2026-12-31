import Foundation
import Testing
@testable import VersoCore

struct PrivateCopyTests {
    /// Whatever it looks like, a copy is kept.
    @Test func keysAndTokensAreKeptToo() {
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
            #expect(Copied(text: sample)?.text == sample)
            #expect(Copied(text: "surrounding text\n\(sample)\nmore text") != nil && !Copied.isPrivate(sample, patterns: []))
        }
        #expect(Copied(text: "abcd efgh ijkl mnop") != nil && Copied(text: " abcd efgh ijkl mnop\n") != nil)
    }

    /// Verso's own codes as well. Only an expression that somebody has added leaves something out.
    @Test func recoveryCodesAreKeptUnlessSomebodySaysOtherwise() {
        let code = RecoveryCode.new().text
        for copy in [code, "Verso recovery code: " + code, code.replacingOccurrences(of: "-", with: "")] {
            #expect(Copied(text: copy)?.text == copy && !Copied.isPrivate(copy, patterns: []))
        }
        #expect(Copied.isPrivate(code, patterns: ["([A-Z0-9]{4}-){12}"]))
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
