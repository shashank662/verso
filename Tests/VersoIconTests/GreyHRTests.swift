import Foundation
import Testing
import WebKit
@testable import VersoCore
@testable import VersoUI

@MainActor private final class Portal: DayOffSource {
    var answer = [DayOff]()
    var fails: PortalProblem?
    var reads = 0
    func address(_ input: String) -> URL? { GreyHR().address(input) }
    func read(_ company: URL, session: [String: String]?) async throws -> DayOffReport {
        reads += 1
        if let fails { throw fails }
        return DayOffReport(days: answer, session: ["test": "simulation"])
    }
    func cancel() {}
}

@Suite("The leave calendar", .serialized) @MainActor
struct GreyHRTests {
    private let company = URL(string: "https://example.invalid")!

    @Test func addressesAndCookies() throws {
        let source = GreyHR()
        let url = try #require(source.address("acme"))
        #expect(url.absoluteString == "https://acme.greythr.com")
        #expect(source.address("https://Acme.greythr.com/") == url)
        for wrong in ["", "http://acme.greythr.com", "https://acme.greythr.com.evil.com", "https://acme.greythr.com:443",
                      "https://a@acme.greythr.com", "https://greythr.com", "https://a.greythr.com?x", "a.b", "-foo", "a-", "https://a.greythr.com/path"] {
            #expect(source.address(wrong) == nil)
        }
        let hosts = ["acme.greythr.com", ".greythr.com", "other.greythr.com", "example.invalid", "notgreythr.com"]
        let cookies = hosts.enumerated().compactMap { i, host in
            HTTPCookie(properties: [.domain: host, .name: "example\(i)", .path: "/", .value: "simulation", .secure: "TRUE", .init("HttpOnly"): "TRUE"])
        }
        let saved = try GreyHR.session(cookies, for: url)
        let accepted = try GreyHR.cookies(saved, for: url)
        let scoped = accepted.count == 2 && accepted.allSatisfy { $0.domain == url.host() && $0.isSecure && $0.isHTTPOnly }
        #expect(scoped)
        let wrong = URL(string: "https://other.greythr.com")!
        let rejected = (try? GreyHR.cookies(saved, for: wrong)) == nil
        #expect(rejected)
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
        let missing = secrets.headers(for: DayOffDesk.secret, at: "https://acme.greythr.com")?.isEmpty == true
        #expect(missing && !desk.connected && desk.input == "acme" && !desk.message.isEmpty)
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
        let scoped = secrets.headers(for: DayOffDesk.secret, at: here)?.isEmpty == false && secrets.headers(for: DayOffDesk.secret, at: "https://other.greythr.com")?.isEmpty == true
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
        let gone = secrets.headers(for: DayOffDesk.secret, at: here)?.isEmpty == true
        #expect(gone && !desk.connected && prefs.calendarChoices.daysOff.isEmpty)
    }

    /// Even the initial navigation is simulated. Never send a request or show a window.
    private func read(_ page: GreyHR.Page, _ html: String, path: String? = nil, fast: Bool = false) async throws -> [DayOff] {
        let config = try await GreyHR.restricted(to: company)
        let view = WKWebView(frame: .zero, configuration: config)
        defer { view.stopLoading() }
        view.loadSimulatedRequest(URLRequest(url: company.appending(path: path ?? page.path)), responseHTML: html)
        let end = ContinuousClock.now + .seconds(6)
        while (view.url == nil || view.isLoading) && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(25)) }
        return try await GreyHR.readPage(page, in: view, company: company, patience: fast ? .milliseconds(250) : .seconds(3))
    }

    @Test func pages() async throws {
        func month(_ title: String) -> String {
            "<div class=holiday-calendar-month><div class=month-title>\(title)</div><div class=month-holiday-list-item><b class=holiday-date>2</b><text-ellipsis>Founders Day</text-ellipsis></div></div>"
        }
        func card(_ status: String, _ session: String = "", _ end: String = "") -> String {
            "<section><header class=leave-workflow-card-header-item-status>\(status)</header><gt-leave-range><i class=date>12 Oct 2026</i>\(end)</gt-leave-range><b class=session>\(session)</b><p>Sensitive reason</p></section>"
        }
        let holidays = try await read(.holidays, month("Oct 2026") + month("Jan 2027"))
        #expect(holidays.map(\.first.text) == ["2026-10-02", "2027-01-02"])
        let leave = try await read(.leave, card("APPROVED", "First half") + card("Approved", "Session 2") + card("APPROVED", "", "<i class=date>14 Oct 2026</i>") + card("CANCELLED") + card("APPROVED - WITHDRAWN"))
        #expect(leave.map(\.part) == [.first, .second, .whole] && leave.last?.last.text == "2026-10-14" && leave.allSatisfy { $0.title == "Leave" })
        let empty = try await read(.leave, "<div class=leave-workflow-empty></div>")
        #expect(empty.isEmpty)
        for (page, html) in [(GreyHR.Page.holidays, "<div>Sensitive reason</div>"), (.holidays, month("Not 2026")), (.holidays, month("Oct 2026") + "<div class=holiday-date>2</div>"),
                            (.leave, card("APPROVED") + "<gt-leave-range></gt-leave-range>"), (.leave, card("APPROVED", "half day")),
                            (.leave, "<progress></progress>" + card("APPROVED")), (.leave, String(repeating: "<div></div>", count: 21000) + card("APPROVED"))] {
            do { _ = try await read(page, html, fast: true); Testing.Issue.record("Incomplete page accepted") }
            catch PortalProblem.changed(let structure) { #expect(!structure.contains("Sensitive reason") && structure.utf8.count < 20000) }
        }
        do { _ = try await read(.leave, "", path: "/uas/portal/auth/login", fast: true); Testing.Issue.record("Expected sign-in") }
        catch PortalProblem.expired {}
    }
}
