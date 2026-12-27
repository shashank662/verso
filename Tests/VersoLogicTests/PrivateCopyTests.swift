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
        // Fifty-two letters, but words
        #expect(!Copied.isPrivate("remind Peter to bring the red tickets for the meeting on Friday", patterns: []))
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
