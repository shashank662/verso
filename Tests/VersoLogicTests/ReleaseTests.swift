import Foundation
import Testing
@testable import VersoCore

@Suite("A newer Verso")
struct ReleaseTests {
    private func answer(_ tag: String, draft: Bool = false, small: Bool = false, file: String? = "Verso.dmg") -> Data {
        Data(#"{"tag_name": "\#(tag)", "draft": \#(draft), "prerelease": \#(small), "html_url": "https://example.com/elsewhere", "assets": [\#(file.map { #"{"name": "\#($0)", "size": 5}"# } ?? "")]}"#.utf8)
    }

    @Test func onlyWhatIsNewer() throws {
        #expect(try Release(answer("v3.0"), after: "2.0")?.number == "3.0" && Release(answer("v3"), after: "2.9.1")?.number == "3")
        #expect(try Release(answer("v2.10"), after: "2.9") != nil, "ten comes after nine")
        #expect(try Release(answer("v1.2.0"), after: "1.1.0") != nil && Release(answer("v1.2.0"), after: "1.1.7") != nil && Release(answer("v1.1.0"), after: "1.1.3") == nil && Release(answer("v1.10.0"), after: "1.9.0") != nil)
        for (tag, installed) in [("v2.0", "2.0"), ("v2.0", "2"), ("v2", "2.0"), ("v2.0", "2.1"), ("v1.0", "2.0")] { #expect(try Release(answer(tag), after: installed) == nil, "\(tag) after \(installed)") }
    }

    @Test func onlyWhatIsStableAndThere() throws {
        #expect(try Release(answer("v3.0", small: true), after: "2.0") == nil && Release(answer("v3.0", draft: true), after: "2.0") == nil)
        #expect(try Release(answer("v3.0", file: nil), after: "2.0") == nil && Release(answer("v3.0", file: "notes.txt"), after: "2.0") == nil, "nothing to download yet")
    }

    @Test func aStrangeAnswerIsNone() throws {
        for tag in ["", "v", "3.0", "v3.", "v3.x", "v-3", "v3/../../evil", "v٣", "v99999999999999999999", "v1.2.3.4.5"] { #expect(try Release(answer(tag), after: "0.1") == nil, "\(tag)") }
        for text in ["", "<html>Sign in to the Wi-Fi</html>", "{}", "[]", #"{"message": "API rate limit exceeded"}"#] { #expect(throws: Release.NoAnswer.self, "it isn’t from GitHub, so it doesn’t count") { try Release(Data(text.utf8), after: "1.0") } }
        #expect(try Release(answer("v3.0"), after: "") == nil && Release(answer("v3.0"), after: "2.0 beta") == nil)
    }

    @Test func itsPageIsOnGitHub() throws { #expect(try Release(answer("v3.0"), after: "2.0")?.page.absoluteString == "https://github.com/shashank662/verso/releases/tag/v3.0", "whatever the answer says") }
}
