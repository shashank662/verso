import Foundation
import Testing
import Synchronization
import WebKit
@testable import VersoCore
@testable import VersoUI

@MainActor private final class Portal: DayOffSource {
    var answer = [DayOff]()
    var fails: PortalProblem?
    var reads = 0
    func address(_ input: String) -> URL? { GreytHR().address(input) }
    func read(_ company: URL, session: [String: String]?) async throws -> DayOffReport {
        reads += 1
        if let fails { throw fails }
        return DayOffReport(days: answer, session: ["test": "simulation"])
    }
    func cancel() {}
}

@Suite("The leave calendar", .serialized) @MainActor
struct GreytHRTests {
    private let company = URL(string: "https://example.invalid")!

    @Test func onlyTheOldRulesGo() throws {
        let library = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), manager = FileManager.default
        defer { try? manager.removeItem(at: library) }
        let files = ["local.verso", "another.app"].flatMap { app in ["VersoDaysOff", "Other"].map { library.appending(path: "WebKit/\(app)/ContentRuleLists/ContentRuleList-\($0)") } }
        for file in files {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        GreytHR.forgetOldRules(in: library, app: nil)
        for _ in 0..<2 { GreytHR.forgetOldRules(in: library, app: "local.verso") }
        #expect(files.map { manager.fileExists(atPath: $0.path) } == [false, true, true, true])
    }

    @Test func addressesAndCookies() throws {
        let source = GreytHR()
        let url = try #require(source.address("acme"))
        #expect(url.absoluteString == "https://acme.greythr.com")
        #expect(source.address("https://Acme.greythr.com/") == url)
        // Copied from the browser, with whatever comes after the domain
        for typed in ["acme.greythr.com", " https://acme.greythr.com/v3/portal/ess/home?tab=1#top "] { #expect(source.address(typed) == url, "\(typed)") }
        // A company may have an address of its own.
        for typed in ["hr.example.com", "https://hr.example.com/uas/portal/auth/login"] { #expect(source.address(typed)?.absoluteString == "https://hr.example.com", "\(typed)") }
        for own in ["greythr.example.com", "greythr.example.co.in", "greythr.abc.com", "greythr.xyz.in", "my-greythr.example.org"] { #expect(source.address(own)?.host() == own, "\(own)") }
        for wrong in ["", "http://acme.greythr.com", "https://acme.greythr.com.evil.com", "https://acme.greythr.com:443", "https://acme-greythr.com", "https://my.greythr.co",
                      "https://a@acme.greythr.com", "https://greythr.com", "www.greythr.com", "www", "greythr.co.in", "acme.greythr.co.in", "login.acme-greythr.com", "https://a.b.greythr.com", "a.b", "10.0.0.1", "-foo", "a-", "a..com", "acme greythr"] {
            #expect(source.address(wrong) == nil, "\(wrong)")
        }
        let hosts = ["acme.greythr.com", ".greythr.com", "other.greythr.com", "example.invalid", "notgreythr.com"]
        let cookies = hosts.enumerated().compactMap { i, host in
            HTTPCookie(properties: [.domain: host, .name: "example\(i)", .path: "/", .value: "simulation", .secure: "TRUE", .init("HttpOnly"): "TRUE"])
        }
        let saved = try GreytHR.session(cookies, for: url)
        let accepted = try GreytHR.cookies(saved, for: url)
        let scoped = accepted.count == 2 && accepted.allSatisfy { $0.domain == url.host() && $0.isSecure && $0.isHTTPOnly }
        #expect(scoped)
        let wrong = URL(string: "https://other.greythr.com")!
        let rejected = (try? GreytHR.cookies(saved, for: wrong)) == nil
        #expect(rejected)
        // What greytHR set for everybody has no business at another address.
        let own = URL(string: "https://hr.example.com")!
        let theirs = try GreytHR.cookies(GreytHR.session(cookies + [#require(HTTPCookie(properties: [.domain: "hr.example.com", .name: "own", .path: "/", .value: "simulation", .secure: "TRUE"]))], for: own), for: own)
        #expect(theirs.map(\.name) == ["own"])
        // A successful first visit can stand on its own, even with no reusable cookies.
        let none = try GreytHR.session([], for: url)
        do { _ = try GreytHR.cookies(none, for: url); Testing.Issue.record("An empty session must ask for sign-in") }
        catch PortalProblem.expired {}
    }

    /// Without this the empty window would stay for five minutes, and nobody would say why.
    @Test func anAddressWhereNobodyLives() {
        let source = GreytHR()
        #expect(!source.givesUp(on: URLError(.cancelled), isFirst: true))
        #expect(source.givesUp(on: URLError(.cannotFindHost), isFirst: true) && !source.givesUp(on: URLError(.cannotFindHost), isFirst: false))
        #expect(source.givesUp(on: NSError(domain: NSURLErrorDomain, code: -1003), isFirst: true) && !source.givesUp(on: NSError(domain: NSURLErrorDomain, code: -999), isFirst: true))
        #expect(!source.givesUp(on: NSError(domain: "WebKitErrorDomain", code: 102), isFirst: true))
    }

    @Test func assetsAndSignIn() async throws {
        let rules = try GreytHR.contentRules(for: company)
        _ = try await GreytHR.rules(for: company)
        // WebKit's own file with the address in it is gone again.
        #expect(await WKContentRuleListStore.default().availableIdentifiers()?.contains("VersoDaysOff") != true)
        let list = try #require(JSONSerialization.jsonObject(with: Data(rules.utf8)) as? [[String: [String: Any]]])
        func allowed(_ url: String, _ type: String) -> Bool {
            var allowed = true
            for rule in list {
                guard let trigger = rule["trigger"], let pattern = trigger["url-filter"] as? String,
                      url.range(of: pattern, options: .regularExpression) != nil else { continue }
                if let types = trigger["resource-type"] as? [String], !types.contains(type) { continue }
                allowed = rule["action"]?["type"] as? String == "ignore-previous-rules"
            }
            return allowed
        }
        #expect(allowed("https://example.invalid/api", "fetch"))
        for host in ["linckia.cdn.greythr.com", "uas.cdn.greythr.com", "cafe.cdn.greytip.com", "cdn.ai.greythr.com", "api.greythr.com"] {
            for kind in ["image", "script", "font", "style-sheet", "fetch"] { #expect(allowed("https://\(host)/asset", kind)) }
            for url in ["http://\(host)/", "https://\(host).invalid/", "https://\(host)@other.invalid/", "https://\(host):8080/", "https://else.invalid/https://\(host)/"] {
                #expect(!allowed(url, "script"))
            }
        }
        for url in ["https://analytics.invalid/a", "https://static.hotjar.com/c/x.js", "https://www.google-analytics.com/collect", "https://notgreythr.com/a", "https://my.appcues.com/x"] { #expect(!allowed(url, "image")) }
        #expect(GreytHR.configuration().applicationNameForUserAgent == "Version/26.0 Safari/605.1.15")
        let login = GreytHR.signIn(company)
        #expect(URLComponents(url: login, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == GreytHR.Page.holidays.path)
        let redirected = try #require(URL(string: login.absoluteString.replacingOccurrences(of: "https:", with: "http:")))
        #expect(GreytHR.secure(redirected, for: company) == login)
        #expect(GreytHR.secure(redirected, for: URL(string: "https://else.invalid")!) == nil)
    }

    @Test func failedSaveKeepsTheAddress() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let store = try Store(home: home), prefs = Preferences(store: store), secrets = MemorySecrets()
        let desk = DayOffDesk(store, prefs, secrets)
        desk.source = Portal()
        desk.input = "acme"
        try store.db.run("PRAGMA query_only = 1")
        desk.connect(); await desk.finished()
        let missing = secrets.headers(for: SecretNumber.daysOff, at: "https://acme.greythr.com")?.isEmpty == true
        #expect(missing && !desk.connected && desk.input == "acme" && !desk.message.isEmpty)
    }

    @Test func lockedWhileSavingAnExistingSignIn() async throws {
        final class Saving: Secrets, Sendable {
            func entry(for watch: Int) -> SecretEntry?? { nil }
            let writes = Mutex(0), hold = DispatchSemaphore(value: 0)
            func headers(for watch: Int, at address: String) -> [String: String]? { [:] }
            func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
            func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool {
                if writes.withLock({ $0 += 1; return $0 }) == 2 { _ = hold.wait(timeout: .now() + 5) }
                return true
            }
        }
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let store = try Store(home: home), secrets = Saving()
        let desk = DayOffDesk(store, Preferences(store: store), secrets)
        desk.source = Portal()
        desk.input = "acme"
        desk.connect(); await desk.finished()
        #expect(desk.connected && desk.message.isEmpty)
        desk.connect()
        while desk.busy && secrets.writes.withLock({ $0 }) < 2 { await Task.yield() }
        desk.cancel()
        secrets.hold.signal()
        await desk.finished()
        #expect(!desk.busy && desk.connected && desk.message.isEmpty)
    }

    @Test func visits() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.root) }
        let store = try Store(home: home), prefs = Preferences(store: store), secrets = MemorySecrets(), portal = Portal()
        let desk = DayOffDesk(store, prefs, secrets)
        func at(_ text: String) -> Date { Due(text: text)!.date(calendar: store.calendar) }
        var now = at("2026-12-22T10:00"), told = 0
        desk.source = portal; desk.clock = { now }; desk.tell = { _ in told += 1 }
        let day = Due(text: "2027-01-01")!
        let holiday = try #require(DayOff(day, through: day, title: "New Year", source: .greytHR))
        portal.answer = [holiday]
        desk.input = "acme"
        desk.connect(); desk.connect(); await desk.finished()
        #expect(portal.reads == 1 && told == 1 && prefs.calendarChoices.daysOff == [holiday])
        let here = "https://acme.greythr.com"
        let scoped = secrets.headers(for: SecretNumber.daysOff, at: here)?.isEmpty == false && secrets.headers(for: SecretNumber.daysOff, at: "https://other.greythr.com")?.isEmpty == true
        #expect(scoped)
        let privateData = try Data(contentsOf: home.database).range(of: Data("simulation".utf8))
        #expect(privateData == nil)
        desk.look(present: true)
        now = at("2026-12-26T10:00"); desk.look(present: true)
        now = at("2026-12-28T10:00"); desk.look(present: false)
        #expect(portal.reads == 1 && !desk.busy)
        portal.fails = .changed("div x2")
        desk.look(present: true); await desk.finished()
        desk.look(present: true); await desk.finished()
        #expect(portal.reads == 2 && desk.shape == "div x2" && prefs.calendarChoices.daysOff == [holiday])
        now = at("2026-12-29T10:00"); portal.fails = nil; portal.answer = []
        desk.look(present: true); await desk.finished()
        #expect(prefs.calendarChoices.daysOff.isEmpty)
        now = at("2026-12-30T10:00"); portal.fails = .expired
        desk.look(present: true); await desk.finished()
        #expect(desk.expired && told == 1)
        now = at("2027-01-14T10:00"); desk.look(present: true); desk.look(present: true)
        #expect(told == 2)
        portal.fails = nil
        let today = Due(now, hasTime: false, calendar: store.calendar)
        portal.answer = [DayOff(today, through: today, title: "Leave", source: .greytHR)!]
        desk.connect(); await desk.finished()
        #expect(!prefs.calendarChoices.daysOff.isEmpty)
        desk.disconnect(); await desk.finished()
        let gone = secrets.headers(for: SecretNumber.daysOff, at: here)?.isEmpty == true
        #expect(gone && !desk.connected && prefs.calendarChoices.daysOff.isEmpty)
    }

    /// Even the initial navigation is simulated. Never send a request or show a window.
    private func read(_ page: GreytHR.Page, _ html: String, path: String? = nil, fast: Bool = false) async throws -> GreytHR.PageRead {
        let config = GreytHR.configuration()
        config.userContentController.add(try await GreytHR.rules(for: company))
        let view = WKWebView(frame: .zero, configuration: config)
        defer { view.stopLoading() }
        view.loadSimulatedRequest(URLRequest(url: company.appending(path: path ?? page.path)), responseHTML: html)
        let end = ContinuousClock.now + .seconds(6)
        while (view.url == nil || view.isLoading) && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(25)) }
        return try await GreytHR.readPage(page, in: view, company: company, patience: fast ? .milliseconds(250) : .seconds(3))
    }

    @Test func pages() async throws {
        func month(_ title: String) -> String {
            "<div class=holiday-calendar-month><div class=month-title>\(title)</div><div class=month-holiday-list-item><b class=holiday-date>2</b><text-ellipsis>Founders Day</text-ellipsis></div></div>"
        }
        func card(_ status: String, _ session: String = "", _ end: String = "") -> String {
            "<section><header class=leave-workflow-card-header-item-status>\(status)</header><gt-leave-range><i class=date>12 Oct 2026</i>\(end)</gt-leave-range><b class=session>\(session)</b><p>Sensitive reason</p></section>"
        }
        let holidays = try await read(.holidays, month("Oct 2026") + month("Jan 2027"))
        #expect(holidays.days.map(\.first.text) == ["2026-10-02", "2027-01-02"])
        let leave = try await read(.leave, card("APPROVED", "First half") + card("Approved", "Session 2") + card("APPROVED", "", "<i class=date>14 Oct 2026</i>") + card("CANCELLED") + card("APPROVED - WITHDRAWN"))
        #expect(leave.days.map(\.part) == [.first, .second, .whole] && leave.days.last?.last.text == "2026-10-14" && leave.days.allSatisfy { $0.title == "Leave" })
        let optional = ["<button>Apply</button>", "<a href='/apply'>Go</a>", "Restricted", "Optional", "RH", "<i class='holiday-rh'></i>"]
        let restricted = optional.map { "<div class=month-holiday-list-item><b class=holiday-date>2</b><text-ellipsis>Spring</text-ellipsis>\($0)</div>" }.joined()
        let optionalMonth = "<div class=holiday-calendar-month><div class=month-title>Jan 2027</div>\(restricted)</div>"
        let general = try await read(.holidays, month("Oct 2026") + optionalMonth)
        #expect(general.days == [holidays.days[0]])
        let allOptional = try await read(.holidays, optionalMonth)
        #expect(allOptional.days.isEmpty)
        let accepted = try await read(.leave, "<div class=loading hidden></div><div class=spinner style='visibility:hidden'></div>" + card("Accepted"))
        #expect(accepted.isWhole && accepted.days.count == 1 && accepted.days.first?.isLeave == true)
        for more in ["<button>Load more</button>", "<a rel=next></a>", card("Unfamiliar"), card("Cancellation requested")] {
            let part = try await read(.leave, card("Accepted") + more)
            #expect(!part.isWhole && part.days == accepted.days && part.withdrawn.isEmpty)
        }
        let removed = try await read(.leave, "<div class=load-more></div>" + card("Withdrawn") + card("Cancelled") + card("Rejected"))
        #expect(!removed.isWhole && removed.withdrawn.count == 3)
        let other = try #require(DayOff(holidays.days[0].first, through: holidays.days[0].first, title: "Leave", source: .greytHR, isLeave: true))
        let old = accepted.days + [other] + holidays.days
        let partial = DayOffReport(days: [], session: [:], isWhole: false, withdrawn: removed.withdrawn)
        #expect(partial.updating(old) == [other])
        #expect(DayOffReport(days: [], session: [:]).updating(old).isEmpty)
        #expect(try JSONDecoder().decode([DayOff].self, from: JSONEncoder().encode(old)) == old)
        let empty = try await read(.leave, "<div class=leave-workflow-empty></div>")
        #expect(empty.days.isEmpty)
        for (page, html) in [(GreytHR.Page.holidays, "<div>Sensitive reason</div>"), (.holidays, month("Not 2026")), (.holidays, month("Oct 2026") + "<div class=holiday-date>2</div>"),
                            (.leave, card("APPROVED") + "<gt-leave-range></gt-leave-range>"), (.leave, card("APPROVED", "half day")),
                            (.leave, "<progress></progress>" + card("APPROVED")), (.leave, String(repeating: "<div></div>", count: 21000) + card("APPROVED"))] {
            do { _ = try await read(page, html, fast: true); Testing.Issue.record("Incomplete page accepted") }
            catch PortalProblem.changed(let structure) { #expect(!structure.contains("Sensitive reason") && structure.utf8.count < 20000) }
        }
        do {
            _ = try await read(.leave, "<script>void 0</script><progress></progress>" + card("Accepted"), fast: true)
            Testing.Issue.record("Visible spinner")
        } catch PortalProblem.changed(let text) {
            #expect(text.hasPrefix("Leave history") && text.contains("months 0, cards 1, ranges 1, dates 1, statuses 1, scripts loaded yes"))
            #expect(!text.contains("Sensitive") && !text.contains("Accepted"))
        }
        do { _ = try await read(.leave, "", path: "/uas/portal/auth/login", fast: true); Testing.Issue.record("Expected sign-in") }
        catch PortalProblem.expired {}
    }
}
