import Testing
import VersoCore
@testable import VersoUI

@Suite("Setting up GitHub")
struct WatchDraftTests {
    let server = "https://github.com"

    @Test func newToken() {
        var draft = WatchDraft(kind: .github)
        #expect(draft.source == .github(server: server) && draft.every == 120 && draft.finalName == "GitHub")
        #expect(draft.newToken?.absoluteString == server + "/settings/personal-access-tokens/new?name=Verso&description=Read-only%3A%20workflow%20runs%2C%20pull%20requests%20and%20their%20comments&expires_in=366&actions=read&pull_requests=read&issues=read")
        draft.token = "  "
        #expect(draft.headers.isEmpty && draft.missing == "Enter a token for this server")
        draft.token = "  pretend  "
        draft.comments = false
        #expect(draft.missing == nil && draft.headers == ["Authorization": "Bearer pretend"] && draft.source == .github(server: server, comments: false))
        draft.target = "code.example.org/"
        #expect(draft.newToken?.host() == "code.example.org" && draft.newToken?.path() == "/settings/personal-access-tokens/new")
        draft.target = "http://github.com"
        #expect(draft.newToken == nil && draft.missing == "The address has to start with https")
    }

    @Test func savedAndBorrowed() {
        let watch = Watch(id: 5, name: "Ours", source: .github(server: server, comments: false), rule: .everything, headerVersion: 1)
        let headers = GitHub.headers("pretend")
        var borrowed = WatchDraft(kind: .github)
        borrowed.use(token: "pretend", for: server)
        let saved = WatchDraft(watch, headers: headers)
        #expect(saved.source == watch.source && !saved.comments && saved.finalName == "Ours")
        for var draft in [borrowed, saved] {
            #expect(draft.token == "pretend" && draft.headers == headers)
            for address in ["https://github.com.example.org", "https://github.com:444", "http://github.com"] {
                draft.target = address
                #expect(draft.headers.isEmpty)
                draft.addressChanged()
                #expect(draft.token.isEmpty && draft.whereItWent?.contains("belongs to github.com,") == true && draft.missing != nil)
                draft.target = server
                draft.addressChanged()
                #expect(draft.headers == headers && draft.whereItWent == nil && draft.missing == nil)
            }
        }
        let missing = WatchDraft(watch, headers: [:])
        #expect(missing.whereItWent?.contains("missing from your Keychain") == true && missing.missing != nil)
    }
}
