import Foundation
import Testing
@testable import VersoCore

@Suite("Fetcher")
struct FetcherTests {
    private func failure(_ body: () async throws -> FetchReply) async -> FetchFailure? {
        do { _ = try await body(); return nil } catch { return error as? FetchFailure }
    }

    @Test func sessionReleasesFetcher() async throws {
        var fetcher: Fetcher? = Fetcher()
        weak var reference = fetcher
        fetcher = nil
        #expect(reference == nil, "an unused session must release its owner")

        let server = try TestServer { _ in .text("done") }
        fetcher = Fetcher()
        reference = fetcher
        let reply = try await fetcher?.get(server.url())
        #expect(reply?.status == 200)
        fetcher = nil
        #expect(reference == nil, "a completed request must release its owner")
    }

    @Test func plainPages() async throws {
        let server = try TestServer { request in
            switch request.path {
            case "/empty": .text("")
            case "/missing": .text("no", status: 404)
            case "/broken": .text("oops", status: 500)
            case "/none": .text("", status: 204)
            default: .text("hello 🕷️", headers: ["ETag": "\"v1\""])
            }
        }
        let fetcher = Fetcher()
        let page = try await fetcher.get(server.url("/page"), headers: ["X-Token": "secret", "Accept": "text/plain"])
        #expect(page.status == 200 && page.body == Data("hello 🕷️".utf8) && page.etag == "\"v1\"" && page.retryAfter == nil)
        #expect(server.requests[0].headers["x-token"] == "secret")
        // An ordinary browser line: which app is asking is nobody's business.
        #expect(server.requests[0].headers["user-agent"].map { $0.hasPrefix("Mozilla/5.0 (Macintosh)") && !$0.contains("Verso") } == true)
        #expect(server.requests[0].headers["cookie"] == nil)
        let empty = try await fetcher.get(server.url("/empty"))
        #expect(empty.status == 200 && empty.body.isEmpty)
        #expect(try await fetcher.get(server.url("/missing")).status == 404)
        #expect(try await fetcher.get(server.url("/broken")).status == 500)
        #expect(try await fetcher.get(server.url("/none")).status == 204)
    }

    @Test func unchangedPagesAnswer304() async throws {
        let server = try TestServer { $0.headers["if-none-match"] == "\"v1\"" ? Reply(status: 304, headers: ["ETag": "\"v1\""]) : .text("body", headers: ["ETag": "\"v1\""]) }
        let fetcher = Fetcher()
        let first = try await fetcher.get(server.url())
        #expect(first.status == 200)
        let second = try await fetcher.get(server.url(), etag: first.etag)
        #expect(second.status == 304 && second.body.isEmpty)
        #expect(try await fetcher.get(server.url(), etag: "\"old\"").status == 200)
        #expect(try await fetcher.get(server.url()).status == 200, "nothing is cached behind our back")
        #expect(server.requests.count == 4)
    }

    @Test func nothingIsRememberedBetweenRequests() async throws {
        let server = try TestServer { _ in .text("x", headers: ["Set-Cookie": "id=1; Path=/", "Cache-Control": "max-age=3600"]) }
        let fetcher = Fetcher()
        for _ in 0..<3 { _ = try await fetcher.get(server.url()) }
        #expect(server.requests.count == 3)
        #expect(server.requests.allSatisfy { $0.headers["cookie"] == nil })
    }

    @Test(arguments: [("120", 120), (" 7 ", 7), ("0", 0), ("99999999999", 86400), ("nan", nil), ("inf", nil), ("-5", nil), ("soon", nil), ("", nil)] as [(String, Double?)])
    func retryAfterIsAlwaysSensible(_ header: String, _ expected: Double?) async throws {
        let server = try TestServer { _ in .text("slow down", status: 429, headers: ["Retry-After": header]) }
        let reply = try await Fetcher().get(server.url())
        #expect(reply.status == 429)
        #expect(reply.retryAfter == expected, "a wait that never ends would silence the watch for good")
    }

    @Test func retryAfterMayBeADate() async throws {
        let formatter = DateFormatter()
        (formatter.locale, formatter.timeZone, formatter.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "GMT"), "EEE, dd MMM yyyy HH:mm:ss 'GMT'")
        let header = formatter.string(from: .now + 300), past = formatter.string(from: .now - 300)
        let server = try TestServer { .text("x", status: 503, headers: ["Retry-After": $0.path == "/past" ? past : header]) }
        let fetcher = Fetcher()
        let wait = try #require(try await fetcher.get(server.url()).retryAfter)
        #expect((290...301).contains(wait))
        #expect(try await fetcher.get(server.url("/past")).retryAfter == 0)
    }

    @Test func slowBodiesArriveWhole() async throws {
        let body = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) })
        let server = try TestServer { Reply(body: body, hidesLength: $0.path == "/hidden", pieces: 8, pause: 0.03) }
        #expect(try await Fetcher().get(server.url()).body == body)
        #expect(try await Fetcher().get(server.url("/hidden")).body == body)
    }

    @Test func serversThatGoQuiet() async throws {
        let gate = Gate()
        defer { gate.open() }
        let server = try TestServer { request in
            if request.path == "/silent" { return Reply(gate: gate) }
            return Reply(body: Data(repeating: 1, count: 1000), pieces: 100, pause: 0.1)    // never quiet, never done
        }
        let fetcher = Fetcher(silence: 0.4, total: 1)
        #expect(await failure { try await fetcher.get(server.url("/silent")) } == .failed("It took longer than 0.4 seconds to answer"))
        #expect(await failure { try await fetcher.get(server.url("/drip")) } == .failed("It took longer than 0.4 seconds to answer"))
    }

    @Test func droppedConnections() async throws {
        let server = try TestServer { request in
            switch request.path {
            case "/at-once": .hangUp
            default: Reply(body: Data(repeating: 1, count: 10_000), hangUpAfter: 5000)
            }
        }
        let fetcher = Fetcher()
        #expect(await failure { try await fetcher.get(server.url("/at-once")) } == .failed("The connection dropped"))
        #expect(await failure { try await fetcher.get(server.url("/halfway")) } == .failed("The connection dropped"), "half a page must never pass for a whole one")
        let address = server.url()
        server.stop()
        #expect(await failure { try await fetcher.get(address) } == .failed("The server refused the connection"))
    }

    @Test func redirects() async throws {
        let other = try TestServer { _ in .text("other") }
        let server = try TestServer { _ in .text("unused") }
        let port = server.port, otherAddress = other.url("/elsewhere")
        server.answer { request in
            switch request.path {
            case "/same": .redirect(to: "/end")
            case "/named": .redirect(to: "http://localhost:\(port)/end")
            case "/port": .redirect(to: otherAddress)
            case "/loop": .redirect(to: "/loop")
            case "/there-and-back": .redirect(to: "http://localhost:\(port)/back")
            case "/back": .redirect(to: "http://127.0.0.1:\(port)/end")
            default: .text("end")
            }
        }
        let fetcher = Fetcher(), secrets = ["X-Token": "secret", "Authorization": "Bearer secret", "Cookie": "session=secret"]
        func carried(_ request: TestServer.Request) -> [String] { ["x-token", "authorization", "cookie", "if-none-match"].filter { request.headers[$0] != nil } }

        #expect(try await fetcher.get(server.url("/same"), headers: secrets).body == Data("end".utf8))
        #expect(server.requests.last?.headers["authorization"] == "Bearer secret")
        #expect(server.requests.last?.headers["x-token"] == "secret", "the same server gets them again")
        #expect(try await fetcher.get(server.url("/named"), headers: secrets, etag: "\"v1\"").body == Data("end".utf8))
        #expect(server.requests.last?.path == "/end" && carried(server.requests.last!) == [], "another host gets none of them")
        #expect(server.requests.last?.headers["user-agent"]?.hasPrefix("Mozilla/5.0 (Macintosh)") == true)
        for name in ["User-Agent", "user-agent"] {
            _ = try await fetcher.get(server.url("/named"), headers: [name: "secret app"])
            #expect(server.requests.suffix(2).map { $0.headers["user-agent"] == "secret app" } == [true, false], "\(name) of one's own is no exception")
        }
        #expect(try await fetcher.get(server.url("/port"), headers: secrets).body == Data("other".utf8))
        #expect(carried(other.requests[0]) == [], "nor does another server on the same machine")
        _ = try await fetcher.get(server.url("/there-and-back"), headers: secrets)
        #expect(server.requests.first { $0.path == "/back" }.map(carried) == [])
        #expect(await failure { try await fetcher.get(server.url("/loop")) } != nil)
    }

    @Test func fiveMegabytesIsTheLimit() async throws {
        let full = Data(repeating: 7, count: Fetcher.maxBytes)
        let server = try TestServer { request in
            switch request.path {
            case "/full": Reply(body: full)
            case "/full-hidden": Reply(body: full, hidesLength: true)
            case "/over": Reply(body: full + [7])
            default: Reply(body: full + full, hidesLength: true)
            }
        }
        let fetcher = Fetcher()
        #expect(try await fetcher.get(server.url("/full")).body.count == full.count)
        #expect(try await fetcher.get(server.url("/full-hidden")).body.count == full.count)
        #expect(await failure { try await fetcher.get(server.url("/over")) } == .failed("The response is larger than 5 MB"))
        #expect(await failure { try await fetcher.get(server.url("/over-hidden")) } == .failed("The response is larger than 5 MB"))
    }

    /// When the Mac goes to sleep, whatever is under way is called off, at any moment and without anyone waiting forever.
    @Test(.timeLimit(.minutes(1)))
    func callingOff() async throws {
        let gate = Gate()
        defer { gate.open() }
        let server = try TestServer { $0.path == "/quick" ? .text("x") : Reply(gate: gate) }, fetcher = Fetcher()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<60 {
                group.addTask {
                    let task = Task { try await fetcher.get(server.url(i % 4 == 0 ? "/quick" : "/stuck")) }
                    if i % 3 > 0 { try? await Task.sleep(for: .milliseconds(i)) }
                    task.cancel()
                    if i % 4 != 0 { #expect(await failure { try await task.value } != nil) } else { _ = await task.result }
                }
            }
        }
        #expect(try await fetcher.get(server.url("/quick")).status == 200, "and it still works afterwards")
    }

    @Test func manyAtOnceDoNotMixUp() async throws {
        let server = try TestServer { .text("answer to \($0.path)") }
        let fetcher = Fetcher()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<60 {
                group.addTask {
                    let body = try await fetcher.get(server.url("/\(i)")).body
                    #expect(body == Data("answer to /\(i)".utf8))
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func addresses() async {
        #expect(Fetcher.webURL("example.com")?.absoluteString == "https://example.com")
        #expect(Fetcher.webURL(" http://example.com/a?b#c\n")?.absoluteString == "http://example.com/a?b#c")
        #expect(Fetcher.webURL("localhost:3000/x")?.absoluteString == "https://localhost:3000/x")
        #expect(Fetcher.webURL("HTTPS://EXAMPLE.com") != nil)
        for bad in ["", " ", "ftp://example.com", "file:///etc/passwd", "javascript://alert(1)", "http://", "https:///path"] { #expect(Fetcher.webURL(bad) == nil, "\(bad)") }
        #expect(await failure { try await Fetcher().get("ftp://example.com") } == .failed("“ftp://example.com” isn’t a web address"))
    }

    @Test func onlyAMissingConnectionCountsAsOffline() {
        for code in [URLError.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff] { #expect(Fetcher.explain(URLError(code)) == .offline) }
        for code in [URLError.timedOut, .cannotFindHost, .networkConnectionLost, .secureConnectionFailed, .badServerResponse] { #expect(Fetcher.explain(URLError(code)) != .offline) }
    }
}

private typealias Reply = TestServer.Reply
