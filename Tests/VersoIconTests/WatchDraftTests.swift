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

@Suite("Company addresses")
struct CompanyAddressTests {
    @Test(arguments: [
        (WatchDraft.Kind.github, "github.com/team/book/pull/3", "https://github.com"), (.github, "https://www.github.com/", "https://github.com"),
        (.github, "https://api.github.com", "https://github.com"), (.github, "acme.ghe.com/orgs/team?x=1", "https://acme.ghe.com"),
        (.github, "https://api.acme.ghe.com/user", "https://acme.ghe.com"), (.github, "https://code.example.org:8443/api/v3", "https://code.example.org:8443"),
        (.gitlab, "gitlab.example.org", "https://gitlab.example.org"), (.gitlab, "https://example.org/gitlab/", "https://example.org/gitlab"),
        (.gitlab, "https://example.org/gitlab/team/book/-/merge_requests/3?tab=a#note", "https://example.org/gitlab/team/book"),
    ])
    func whatComesAfterTheDomain(_ kind: WatchDraft.Kind, _ typed: String, _ server: String) {
        var draft = WatchDraft(kind: kind)
        draft.target = typed
        #expect(draft.source?.address == server)
    }

    @Test func aHintOnlyWhereTheAddressCanBeWrong() {
        for kind in [WatchDraft.Kind.github, .gitlab] {
            let draft = WatchDraft(kind: kind)
            #expect(draft.hint(.down("The address couldn’t be found"))?.contains("https://\(kind.forge!.rawValue).yourcompany.com") == true)
            #expect(draft.hint(.unreadable("It didn’t answer the way GitLab does")) != nil)
            #expect(draft.hint(.unreadable("GitLab doesn’t accept its token any more")) == nil)
            #expect(draft.hint(.offline) == nil)
            // Somebody with the right address must not start changing it.
            for busy in [CheckResult.down("Too many requests (HTTP 429)"), .down("The server had an error (HTTP 503)"), .down("GitHub didn’t answer", retryAfter: 60)] { #expect(draft.hint(busy) == nil) }
            #expect(draft.hint(.down("The page wasn’t found (HTTP 404)"))?.contains("folder") == (kind == .gitlab))
        }
        #expect(WatchDraft(kind: .site).hint(.down("x")) == nil)
    }

    @Test func theTidiedAddressIsShownAfterAFailedStart() throws {
        var draft = WatchDraft(kind: .github)
        (draft.target, draft.token) = ("https://api.acme.ghe.com/user", "pretend")
        let watch = Watch(id: 3, name: "GitHub", source: try #require(draft.source), rule: .everything)
        draft.retryStarting(watch, saved: nil)
        #expect(draft.target == "https://acme.ghe.com" && !draft.headers.isEmpty)
        // Meanwhile somebody has typed another server and its token.
        (draft.target, draft.token) = ("https://code.example.org", "another")
        draft.retryStarting(watch, saved: nil)
        #expect(draft.target == "https://code.example.org" && draft.headers.isEmpty)
    }
}
