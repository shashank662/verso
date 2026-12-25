import Foundation
import Testing
@testable import VersoCore

@Suite("Checker")
struct CheckerTests {
    /// What Yahoo answers, cut down to the shape the code reads.
    static func chart(price: String = "1235.5", close: String = "1262.4", currency: String = "INR") -> String {
        """
        {"chart":{"result":[{"meta":{"currency":"\(currency)","symbol":"RELIANCE.NS","exchangeName":"NSI","fullExchangeName":"NSE","instrumentType":"EQUITY","firstTradeDate":820467900,
        "regularMarketTime":1766483999,"hasPrePostMarketData":false,"gmtoffset":19800,"timezone":"IST","regularMarketPrice":\(price),"fiftyTwoWeekHigh":1600.0,"regularMarketDayHigh":1270.0,
        "regularMarketDayLow":1230.25,"regularMarketVolume":5421220,"longName":"Reliance Industries Limited","shortName":"RELIANCE INDUSTRIES LTD","chartPreviousClose":\(close),"priceHint":2,
        "validRanges":["1d","5d"]},"timestamp":[1766483999],"indicators":{"quote":[{"close":[\(price)],"open":[1262.0]}]}}],"error":null}}
        """
    }

    private func checker(_ server: TestServer, probe: String = "/probe") -> Checker {
        Checker(fetcher: Fetcher(silence: 30, total: 60), priceHost: server.url("").trimmingCharacters(in: ["/"]), onlineProbe: server.url(probe))
    }
    /// With the dot it isn't local as far as the checker knows, yet it never leaves this Mac.
    private func far(_ server: TestServer, _ path: String) -> String { server.url(path, host: "localhost.") }

    /// Only the digits of an amount. What stands between them, and on which side the currency goes, depends on the region of the Mac.
    private func digits(_ amount: some StringProtocol) -> String { amount.compactMap(\.wholeNumberValue).map(String.init).joined() }

    @Test func whatACommandComplainsAbout() async {
        // The last line that Python’s requests leaves behind.
        let line = "echo 'requests.exceptions.HTTPError: 401 Client Error: Unauthorized for url: https://api.example.com/v1/data?api_key=sk-live-1234567890abcdef' >&2; exit 1"
        let result = await Checker().check(.command(line: line, pick: ""))
        guard case .down(let reason, _) = result else { Issue.record("\(result)"); return }
        #expect(!reason.contains("sk-live-1234567890abcdef"), "\(reason)")
    }

    @Test func aLongPageIsCutWithoutAWord() async throws {
        let page = "<p>" + String(repeating: "word ", count: 45_000) + "</p><p>In stock</p>"
        let server = try TestServer { _ in .text(page, headers: ["Content-Type": "text/html"]) }
        let watch = Watch(id: 1, name: "Shop", source: .page(url: server.url("/")), rule: .lacks("In stock"))
        let result = await Checker(onlineProbe: server.url("/probe")).check(watch.source)
        guard case .found(let seen) = result else { Issue.record("The page didn’t load"); return }
        #expect(seen.value.hasSuffix("In stock"))
        #expect(WatchJudge.judge(watch, result, now: .now).1 == nil)
        var earlier = watch
        earlier.rule = .contains("In stock")
        earlier.state.digest = WatchJudge.fingerprint(String(seen.value.prefix(WatchJudge.keptText)))
        earlier.state.holds = false
        let (state, news) = WatchJudge.judge(earlier, result, now: .now)
        #expect(state.holds == true && news == nil, "the rest of an old page isn’t news")
    }

    @Test func aFeedLinksToTheWeb() throws {
        let items = try #require(FeedParser.parse(Data("<rss><channel><item><title>A</title><guid>1</guid><link>file:///Applications/Calculator.app</link></item></channel></rss>".utf8)))
        var watch = Watch(id: 1, name: "Blog", source: .feed(url: "https://example.com"), rule: .everything)
        watch.state.seenItems = []
        let alert = WatchJudge.judge(watch, .found(Finding(value: "x", items: items)), now: .now).1
        #expect(items.first?.link == nil && alert?.link == "https://example.com")
        let full = "https://x.com/" + String(repeating: "x", count: 2048 - "https://x.com/".utf8.count)
        #expect(Fetcher.webLink(full) != nil)
        for bad in [full + "x", "ssh://host", "wispr-flow://open/notetaker", "https://x.com/" + String(repeating: "é", count: 400)] {
            #expect(Fetcher.webLink(bad) == nil)
        }
    }

    @Test func aSiteThatAsksForTime() async throws {
        let server = try TestServer { _ in .text("", status: 429, headers: ["Retry-After": "600"]) }
        let result = await Checker(onlineProbe: server.url("/probe")).check(.site(url: server.url("/")))
        guard case .down(_, let wait) = result else { Issue.record("\(result)"); return }
        #expect(wait == 600)
    }

    @Test func aServerThatAsksForTime() {
        let watch = Watch(id: 1, name: "API", source: .json(url: "https://example.com", path: "a"), rule: .outage, every: 60)
        var state = WatchState()
        state.failures = 1
        #expect(WatchJudge.delay(after: .down("Too many requests (HTTP 429)", retryAfter: 600), for: watch, state: state) >= 600)
        state.failures = 5
        #expect(WatchJudge.delay(after: .down("Too many requests (HTTP 429)", retryAfter: 600), for: watch, state: state) >= 600)
    }

    @Test func aBrokenFeedIsNotAShorterOne() async throws {
        let items = (1...6).map { "<item><title>Post \($0)</title><guid>\($0)</guid></item>" }.joined()
        let feed = "<rss><channel>\(items)</channel></rss>"
        let server = try TestServer { _ in .text(feed.replacing("Post 4", with: "Post 4\u{8}")) }
        var watch = Watch(id: 1, name: "Blog", source: .feed(url: server.url("/")), rule: .everything)
        let broken = await checker(server).check(watch.source)
        guard case .unreadable = broken else { Issue.record("A partial feed was accepted"); return }
        watch.state = WatchJudge.judge(watch, broken, now: .now).0
        server.answer { _ in .text(feed) }
        let whole = await checker(server).check(watch.source)
        let (state, alert) = WatchJudge.judge(watch, whole, now: .now)
        #expect(state.seenItems?.count == 6 && alert == nil)
    }

    @Test func prices() async throws {
        let server = try TestServer { $0.path.contains("/v8/finance/chart/RELIANCE.NS") ? .text(Self.chart()) : .text(#"{"chart":{"result":null,"error":{"code":"Not Found"}}}"#, status: 404) }
        guard case .found(let seen) = await checker(server).check(.price(symbol: " reliance.ns ")) else { Issue.record("no price"); return }
        #expect(seen.number == 1235.5)
        #expect(digits(seen.value) == "123550" && seen.value.contains("₹"))
        #expect(seen.details.map(\.label) == ["Name", "Today", "Day range", "As of"])
        #expect(seen.details[0].value == "Reliance Industries Limited")
        let today = seen.details[1].value
        #expect(today.hasPrefix("−2.1% from ") && digits(today.dropFirst(11)) == "126240" && today.contains("₹"))
        #expect(await checker(server).check(.price(symbol: "nope")) == .unreadable("There’s no ticker called NOPE"))
        #expect(await checker(server).check(.price(symbol: "  ")) == .unreadable("Enter a ticker such as RELIANCE.NS"))
        _ = await checker(server).check(.price(symbol: "^NSEI"))
        #expect(server.requests.last?.path.hasPrefix("/v8/finance/chart/%5ENSEI?") == true)
        #expect(server.count("/probe") == 0, "an answer is an answer")
    }

    @Test func aVeryLongShareNameFitsInOneDetail() async throws {
        let chart = Self.chart().replacing("Reliance Industries Limited", with: String(repeating: "n", count: 1_000_000))
        let server = try TestServer { _ in .text(chart) }
        guard case .found(let seen) = await checker(server).check(.price(symbol: "X")) else { Issue.record("no price"); return }
        let name = try #require(seen.details.first { $0.label == "Name" }?.value)
        #expect(name.count <= 200 && name.hasSuffix("…"))
    }

    @Test func oddPriceAnswers() async throws {
        let server = try TestServer { _ in .text(Self.chart(price: "null")) }
        #expect(await checker(server).check(.price(symbol: "X")) == .unreadable("The price source changed its format"))
        server.answer { _ in .text("<html>Sorry</html>") }
        #expect(await checker(server).check(.price(symbol: "X")) == .unreadable("The price source changed its format"))
        server.answer { _ in .text(Self.chart(close: "0")) }
        guard case .found(let seen) = await checker(server).check(.price(symbol: "X")) else { Issue.record("no price"); return }
        #expect(!seen.details.contains { $0.label == "Today" }, "no dividing by zero")
    }

    /// London quotes in pence ("GBp"). Printing that as pounds would be wrong by a factor of 100.
    @Test func moneyInItsOwnUnit() {
        #expect(Checker.money(7250.5, "GBp") == "7,250.5 GBp")
        #expect(Checker.money(12.25, "ZAc") == "12.25 ZAc")
        #expect(digits(Checker.money(7250.5, "GBP")) == "725050" && Checker.money(7250.5, "GBP").contains("£"))
        #expect(digits(Checker.money(0.000123, "USD")) == "0000123")
        #expect(digits(Checker.money(0, "USD")) == "000")
        #expect(Checker.money(5, nil) == "5")
        #expect(Checker.money(5, "") == "5")
    }

    @Test func pages() async throws {
        let server = try TestServer { request in
            switch request.path {
            case "/same": Reply(status: 304)
            case "/empty": .text("")
            case "/gone": .text("x", status: 410)
            case "/busy": .text("x", status: 429, headers: ["Retry-After": "90"])
            default: .text("<html><head><title>Shop</title><script>x()</script></head><body><p>In stock</p></body></html>", headers: ["ETag": "\"e\""])
            }
        }
        let checker = checker(server)
        #expect(await checker.check(.page(url: server.url("/shop"))) == .found(Finding(value: "Shop In stock", link: server.url("/shop"), etag: "\"e\"")))
        #expect(await checker.check(.page(url: server.url("/same")), etag: "\"e\"") == .same)
        #expect(server.requests.last?.headers["if-none-match"] == "\"e\"")
        #expect(await checker.check(.page(url: server.url("/empty"))) == .found(Finding(value: "", link: server.url("/empty"))))
        #expect(await checker.check(.page(url: server.url("/gone"))) == .down("The page wasn’t found (HTTP 410)"))
        #expect(await checker.check(.page(url: server.url("/busy"))) == .down("Too many requests (HTTP 429)", retryAfter: 90))
        #expect(await checker.check(.page(url: "not a : web address")) != .same)
    }

    @Test func pagesInOtherEncodings() async throws {
        let words = "Café à Zürich: 5 €", server = try TestServer { request in
            let (name, encoding): (String, String.Encoding) = switch request.path {
            case "/western": ("windows-1252", .windowsCP1252)
            case "/wide": ("utf-16", .utf16)
            case "/quoted": ("\"UTF-8\"", .utf8)
            case "/made-up": ("klingon-8", .utf8)
            case "/mistaken": ("us-ascii", .utf8)
            default: ("", .utf8)
            }
            return Reply(headers: ["Content-Type": "text/html" + (name.isEmpty ? "" : "; charset=\(name)")], body: words.data(using: encoding)!)
        }
        for path in ["/western", "/wide", "/quoted", "/made-up", "/mistaken", "/silent"] {
            guard case .found(let seen) = await checker(server).check(.page(url: server.url(path))) else { Issue.record("nothing found at \(path)"); continue }
            #expect(seen.value == words, "\(path)")
        }
    }

    @Test func jsonAndFeeds() async throws {
        let server = try TestServer { request in
            switch request.path {
            case "/json": .text(#"{"data": [{"price": "₹1,234.50"}]}"#)
            case "/feed": .text("<rss><channel><item><title>New</title><guid>2</guid></item><item><title>Old</title><guid>1</guid></item></channel></rss>")
            case "/no-entries": .text("<rss><channel></channel></rss>")
            default: .text("plain words")
            }
        }
        let checker = checker(server)
        #expect(await checker.check(.json(url: server.url("/json"), path: "data[0].price"), headers: ["X-Key": "k"]) == .found(Finding(value: "₹1,234.50", number: 1234.5)))
        #expect(server.requests.last?.headers["x-key"] == "k")
        #expect(await checker.check(.json(url: server.url("/json"), path: "data[5].price")) == .unreadable("“data[5].price” is not in the response"))
        #expect(await checker.check(.json(url: server.url("/words"), path: "a")) == .unreadable("The response isn’t JSON"))
        guard case .found(let feed) = await checker.check(.feed(url: server.url("/feed"))) else { Issue.record("no feed"); return }
        #expect(feed.items?.map(\.id) == ["2", "1"] && feed.value == "New")
        #expect(await checker.check(.feed(url: server.url("/no-entries"))) == .found(Finding(value: "No entries yet", items: [])))
        #expect(await checker.check(.feed(url: server.url("/words"))) == .unreadable("That address isn’t a complete RSS or Atom feed"))
    }

    @Test func sites() async throws {
        let big = Data(repeating: 65, count: Fetcher.maxBytes + 10)
        let server = try TestServer { request in
            switch request.path {
            case "/broken": .text("x", status: 503)
            case "/private": .text("x", status: 401)
            case "/hang-up": .hangUp
            case "/big": Reply(body: big)
            case "/big-hidden": Reply(body: big, hidesLength: true)
            case "/big-broken": Reply(status: 500, body: big)
            default: .text("up")
            }
        }
        let checker = checker(server)
        func up(_ path: String) async -> Bool { if case .found(let f) = await checker.check(.site(url: server.url(path))) { f.value.hasPrefix("Up, ") && f.number != nil } else { false } }
        #expect(await up("/"))
        // It is about whether a site answers at all, not about how much it says.
        #expect(await up("/big"))
        #expect(await up("/big-hidden"))
        #expect(await checker.check(.site(url: server.url("/big-broken"))) == .down("The server had an error (HTTP 500)"))
        #expect(await checker.check(.site(url: server.url("/broken"))) == .down("The server had an error (HTTP 503)"))
        #expect(await checker.check(.site(url: server.url("/private"))) == .down("It refused access (HTTP 401)"))
        #expect(await checker.check(.site(url: server.url("/hang-up"))) == .down("The connection dropped"))
    }

    @Test func commands() async throws {
        let checker = try checker(TestServer { _ in .hangUp })
        #expect(await checker.check(.command(line: "echo 42 apples", pick: "")) == .found(Finding(value: "42 apples", number: 42)))
        #expect(await checker.check(.command(line: "echo 42 apples and 7 pears", pick: #"(\d+) pears"#)) == .found(Finding(value: "7", number: 7)))
        #expect(await checker.check(.command(line: "echo nothing", pick: #"\d+"#)) == .unreadable(#"Nothing matched “\d+”"#))
        #expect(await checker.check(.command(line: "echo first >&2; echo why >&2; exit 3", pick: "")) == .down("It exited with 3: why"))
        #expect(await checker.check(.command(line: "exit 4", pick: "")) == .down("It exited with 4"))
        #expect(await checker.check(.file(path: "/x", matching: "")) == .same)
        #expect(await checker.check(.hook(key: "x")) == .same)
    }

    // MARK: Is it them or us?

    @Test func aFailureIsOnlyBelievedWhenThisMacIsOnline() async throws {
        let server = try TestServer { $0.path == "/probe" ? .text("<HTML><BODY>Success</BODY></HTML>") : .text("x", status: 500) }
        let checker = checker(server), broken = CheckResult.down("The server had an error (HTTP 500)")
        #expect(await checker.check(.price(symbol: "X")) == broken)
        #expect(await checker.check(.site(url: far(server, "/"))) == broken)
        #expect(server.count("/probe") == 2)

        // A hotel's sign-in page answers everything, just not with what was asked for.
        server.answer { $0.path == "/probe" ? .text("<html>Welcome to the hotel</html>") : .text("x", status: 500) }
        #expect(await checker.check(.price(symbol: "X")) == .offline)
        #expect(await checker.check(.site(url: far(server, "/"))) == .offline)
        server.answer { $0.path == "/probe" ? .redirect(to: "/login") : $0.path == "/login" ? .text("Sign in") : .text("x", status: 500) }
        #expect(await checker.check(.page(url: far(server, "/"))) == .offline)
        server.answer { $0.path == "/probe" ? .hangUp : .text("x", status: 500) }
        #expect(await checker.check(.feed(url: far(server, "/"))) == .offline)
        server.answer { $0.path == "/probe" ? .text("Success", status: 500) : .hangUp }
        #expect(await checker.check(.json(url: far(server, "/"), path: "a")) == .offline)
    }

    @Test func localAddressesAreNeverSecondGuessed() async throws {
        let server = try TestServer { _ in .hangUp }
        let checker = checker(server)
        for host in ["127.0.0.1", "localhost"] {
            #expect(await checker.check(.site(url: server.url("/", host: host))) == .down("The connection dropped"))
        }
        #expect(await checker.check(.command(line: "exit 1", pick: "")) == .down("It exited with 1"))
        #expect(server.count("/probe") == 0)
    }

    @Test func whatCountsAsLocal() {
        for host in ["localhost", "LOCALHOST", "nas", "printer.local", "Mac.Local", "127.0.0.1", "10.0.0.1", "192.168.1.20", "172.16.0.1", "172.31.255.255", "::1", "[::1]", "fe80::1", "fd12:3456::1", "169.254.1.1"] {
            #expect(Checker.isLocal(host), "\(host)")
        }
        for host in ["example.com", "8.8.8.8", "172.32.0.1", "172.15.0.1", "10.example.com", "127.example.com", "192.168.example.com", "2606:4700::1111", "11.0.0.1", "local.example.com"] {
            #expect(!Checker.isLocal(host), "\(host)")
        }
    }
}

private typealias Reply = TestServer.Reply
