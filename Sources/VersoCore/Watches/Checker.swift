import Foundation
import Synchronization

/// Performs one check for the kinds of watch that have to go and look.
public struct Checker: Sendable {
    private let fetcher: Fetcher
    private let priceHost: String
    private let onlineProbe: String
    /// Where Wispr Flow keeps its notes.
    public let wispr: URL
    public let notion: Notion
    private let mailbox: any MailLine
    package var signIn: (github: GitHubSignIn, watch: Watch, manual: Bool)?

    /// The addresses, the folder and the way to the mail can lead to something made up in tests.
    public init(fetcher: Fetcher = Fetcher(), priceHost: String = "https://query1.finance.yahoo.com",
                onlineProbe: String = "http://captive.apple.com/hotspot-detect.html", wispr: URL = Wispr.folder, mail: any MailLine = Gmail(), notion: Notion? = nil) {
        self.notion = notion ?? Notion(fetcher: fetcher)
        (self.fetcher, self.priceHost, self.onlineProbe, self.wispr, self.mailbox) = (fetcher, priceHost, onlineProbe, wispr, mail)
    }

    /// Performs the check. Before blaming the other side for a failure, makes sure this Mac is really online: hotel
    /// sign-in pages and half-dead Wi-Fi look exactly like an outage.
    /// `known` is what the watch remembers from last time.
    public func check(_ source: WatchSource, headers: [String: String] = [:], etag: String? = nil, known: WatchState = WatchState()) async -> CheckResult {
        let result = await look(source, headers, etag, known)
        if case .notion = source, case .down(_, .some) = result { return result }    // Never discard Notion’s Retry-After.
        guard case .down = result, let address = source.address, let host = Fetcher.webURL(address)?.host(), !Self.isLocal(host) else { return result }
        return await isOnline() ? result : .offline
    }

    /// The same address macOS itself uses to detect Wi-Fi sign-in pages.
    private func isOnline() async -> Bool {
        guard let reply = try? await fetcher.get(onlineProbe) else { return false }
        return reply.status == 200 && String(decoding: reply.body.prefix(2000), as: UTF8.self).contains("Success")
    }

    /// Something on this Mac or this network, which can be reached or not regardless of the internet.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") { return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") }
        // Only real addresses: "10.example.com" is a name like any other.
        if host.wholeMatch(of: /[\d.]+/) != nil { return host.firstMatch(of: /^(127|10|192\.168|169\.254|172\.(1[6-9]|2\d|3[01]))\./) != nil }
        return !host.contains(".") || host.hasSuffix(".local")
    }

    private func look(_ source: WatchSource, _ headers: [String: String], _ etag: String?, _ known: WatchState) async -> CheckResult {
        do {
            switch source {
            case .price(let symbol): return try await price(symbol)
            case .site(let url): return try await site(url, headers)
            case .page(let url):
                let reply = try await fetcher.get(url, headers: headers, etag: etag)
                return answer(reply) { .found(Finding(value: Extract.readableText(html: $0.text), link: url, etag: $0.etag)) }
            case .json(let url, let path):
                let reply = try await fetcher.get(url, headers: headers, etag: etag)
                return answer(reply) { reply in
                    switch Extract.value(at: path, in: reply.body) {
                    case .success(let value): .found(Finding(value: value, number: Extract.number(in: value), etag: reply.etag))
                    case .failure(let problem): .unreadable(problem.message)
                    }
                }
            case .feed(let url):
                let reply = try await fetcher.get(url, headers: headers, etag: etag)
                return answer(reply) { reply in
                    guard reply.status != 206, let items = FeedParser.parse(reply.body) else { return .unreadable("That address isn’t a complete RSS or Atom feed") }
                    return .found(Finding(value: items.first?.title ?? "No entries yet", etag: reply.etag, items: items))
                }
            case .gitlab(let server, let comments): return try await gitlab(server, headers, known, comments != false)
            case .github(let server, let comments): return try await github(server, headers, known, comments != false)
            case .mail(let address, let picks): return await mail(address, picks, headers, known)
            case .notion(let picks): return await notion.check(picks, headers: headers, known: known)
            case .wispr: return Wispr.check(in: wispr, etag: etag, known: known)
            case .command(let line, let pick): return await command(line, pick)
            case .file, .hook: return .same
            }
        } catch FetchFailure.offline {
            return .offline
        } catch FetchFailure.failed(let reason) {
            return .down(reason)
        } catch {
            return .down(AssistantTools.redacted(error.localizedDescription))
        }
    }

    private func answer(_ reply: FetchReply, _ read: (FetchReply) -> CheckResult) -> CheckResult {
        if reply.status == 304 { return .same }
        guard (200..<300).contains(reply.status) else { return .down(Self.explain(reply.status), retryAfter: reply.retryAfter) }
        return read(reply)
    }

    static func explain(_ status: Int) -> String {
        switch status {
        case 401, 403: "It refused access (HTTP \(status))"
        case 404, 410: "The page wasn’t found (HTTP \(status))"
        case 429: "Too many requests (HTTP 429)"
        case 500...: "The server had an error (HTTP \(status))"
        default: "It answered HTTP \(status)"
        }
    }

    private func site(_ url: String, _ headers: [String: String]) async throws -> CheckResult {
        let start = ContinuousClock.now
        let reply = try await fetcher.send(url, headers: headers, cutsShort: true)    // a large answer is an answer
        let took = Int((ContinuousClock.now - start) / .milliseconds(1))
        guard reply.status < 400 else { return .down(Self.explain(reply.status), retryAfter: reply.retryAfter) }
        return .found(Finding(value: "Up, \(took) ms", number: Double(took), details: [Detail("Answered in", "\(took) ms"), Detail("Status", "HTTP \(reply.status)")], link: url))
    }

    private func github(_ server: String, _ headers: [String: String], _ known: WatchState, _ enabled: Bool, retry: Bool = false) async throws -> CheckResult {
        guard let token = GitHub.token(in: headers) else { return .unreadable("It needs a token") }
        guard GitLab.isSafe(server) else { return .unreadable("The address has to start with https, or others could read the token on its way") }
        guard GitHub.isServer(server) else { return .unreadable("That isn’t a web address") }
        // Pins only need to know that the server is away. A watch can also tell when the Mac is offline.
        let failure = Mutex<(any Error)?>(nil), trouble = Mutex<Int?>(nil)
        let get: Pin.Source.Get = { address, headers in
            do {
                let reply = try await fetcher.get(address, headers: headers)
                if reply.status >= 500 { trouble.withLock { $0 = reply.status } }
                return reply
            }
            catch {
                // A missing job list is retried separately from the rest of the watch.
                if !address.hasSuffix(GitHub.jobsPath) { failure.withLock { $0 = error } }
                throw error
            }
        }
        let source = GitHub.Source(server: server, token: token, get: get)
        do {
            let finding = try await source.look(known.github, now: .now, known: known.seenItems, comments: enabled).finding
            if let signIn { await signIn.github.worked(signIn.watch) }
            return .found(finding)
        }
        catch {
            if error.isRefusal, let wait = await source.retryAfter { return .down("GitHub didn’t answer", retryAfter: wait) }
            if error == .signIn {
                guard let signIn else { return .unreadable(error.rawValue) }
                if retry { await signIn.github.failed(signIn.watch); return .unreadable(error.rawValue) }
                let next: String?
                do { next = try await signIn.github.renew(signIn.watch, refused: token, manual: signIn.manual, get: get) }
                catch {
                    if let reason = failure.withLock({ $0 }) { throw reason }
                    return .down("GitHub didn’t answer", retryAfter: (error as? GitHubSignIn.Unavailable)?.retryAfter)
                }
                guard let next, !Task.isCancelled else { return .unreadable(error.rawValue) }
                return try await github(server, GitHub.headers(next), known, enabled, retry: true)
            }
            if error == .refused { return .unreadable("GitHub doesn’t accept its token any more") }
            // Discussions have their own retry queue. A failed transfer matters here only if the look itself failed.
            if let reason = failure.withLock({ $0 }) { throw reason }
            return .down(trouble.withLock { $0 }.map(Self.explain) ?? "GitHub didn’t answer", retryAfter: await source.retryAfter)
        }
    }

    private func gitlab(_ server: String, _ headers: [String: String], _ known: WatchState, _ enabled: Bool) async throws -> CheckResult {
        guard let token = headers.values.first, !token.isEmpty else { return .unreadable("It needs a token") }
        guard GitLab.isSafe(server) else { return .unreadable("The address has to start with https, or others could read the token on its way") }
        typealias Reply = (content: GitLab.Answer.Content, isWhole: Bool, date: Date?)
        var retry: TimeInterval?
        func get(_ address: String) async throws -> FetchReply {
            guard retry == nil else { throw FetchFailure.failed(Self.explain(429)) }
            let reply = try await fetcher.get(address, headers: headers)
            if let wait = reply.retryAfter, wait > 0 { retry = wait }
            return reply
        }
        func ask(_ question: String) async throws -> Result<Reply, Refusal> {
            guard let address = GitLab.address(server, question) else { return .failure(Refusal(.unreadable("That isn’t a web address"))) }
            let reply = try await get(address)
            if reply.status == 401 || reply.status == 403 { return .failure(Refusal(.unreadable("GitLab doesn’t accept its token any more"))) }
            guard (200..<300).contains(reply.status) else { return .failure(Refusal(.down(Self.explain(reply.status), retryAfter: reply.retryAfter))) }
            return GitLab.read(reply.body).map { ($0.content, $0.isWhole, reply.date) }.mapError { Refusal(.unreadable($0.message)) }
        }
        var user = known.gitlab?.account
        // Twice at most: the token may belong to somebody else by now, whose pipelines have to be asked for by name.
        for _ in 0..<2 {
            if user == nil {
                switch try await ask(GitLab.whoAmI) {
                case .failure(let refusal): return refusal.result
                case .success(let me): user = me.content.currentUser?.username
                }
            }
            guard let name = user else { break }
            let memory = known.gitlab.flatMap { $0.account == name ? $0 : nil }
            let size = GitLab.Size.fitting(memory, now: .now)
            var answer = try await ask(GitLab.question(user: name, memory: memory, size: size, now: .now, comments: enabled))
            // More has happened than fits in. That is rare, and then it is asked for in one go.
            if case .success(let short) = answer, short.content.isCutShort, short.content.currentUser?.username == name {
                // A failed second question must not erase a failure we already know about.
                let question = GitLab.question(user: name, memory: memory, size: .most, now: .now, comments: enabled)
                if case .success(let larger) = try? await ask(question), larger.isWhole { answer = .success(larger) }
                else { answer = .success((short.content, false, short.date)) }
            }
            switch answer {
            case .failure(let refusal): return refusal.result
            case .success(let now) where now.content.currentUser?.username == name:
                let observed = Date.now, served = now.date ?? observed
                let pending = GitLab.pending(now.content, known: memory == nil ? nil : known.seenItems, server: server, parents: memory?.following(at: served) ?? [])
                var steps: [String: Pin.Pipeline] = [:], asked = Set<String>(), deleted = Set<String>()
                for start in stride(from: 0, to: min(pending.count, GitLab.perLook), by: GitLab.stepsPerQuestion) {
                    let part = Array(pending[start...].prefix(GitLab.stepsPerQuestion))
                    guard retry == nil, let question = GitLab.steps(part) else { break }
                    asked.formUnion(part.map(\.id))
                    guard let reply = try? await GitLab.jobReply(question, server: server, get: get), (200..<300).contains(reply.status), let found = GitLab.steps(reply.body, for: part, deleted: &deleted) else { break }
                    for pipeline in part { steps[pipeline.id] = found[pipeline.id] }
                }
                let changed = enabled ? GitLab.changed(now.content, memory) : []
                let comments = await notes(Array(changed.prefix(GitLab.commentBatch)), server: server, user: name, get: get)
                var finding = GitLab.finding(now.content, server: server, memory: memory, isWhole: now.isWhole, served: served, pending: memory == nil ? [] : Set(pending.filter { !$0.known }.map(\.id)), asked: asked, deleted: deleted, steps: steps, comments: comments, enabled: enabled)
                finding.retryAfter = retry
                for i in finding.conversations.indices { finding.conversations[i].observed = now.date == nil ? finding.conversations[i].served : observed }
                return GitLab.gives(away: token, finding) ? .unreadable("Its answer can’t be used") : .found(finding)
            case .success: user = nil
            }
        }
        return .unreadable("GitLab’s answers don’t fit together")
    }

    /// A single bot report can fill the response limit. Retry each request separately just once.
    private func notes(_ ids: [String], server: String, user: String, get: (String) async throws -> FetchReply) async -> [String: [Remark]] {
        func read(_ batch: [String]) async throws -> [String: [Remark]] {
            guard !Task.isCancelled, let query = GitLab.comments(batch), let address = GitLab.address(server, query) else { return [:] }
            let reply = try await get(address)
            guard reply.status == 200 else { throw FetchFailure.failed(Self.explain(reply.status)) }
            return GitLab.comments(reply.body, for: batch, user: user)
        }
        guard !ids.isEmpty else { return [:] }
        do {
            let answers = try await read(ids)
            if !answers.isEmpty || ids.count == 1 { return answers }
        } catch let failure as FetchFailure where failure == .tooLarge {
            guard ids.count > 1 else { return [:] }
        } catch { return [:] }
        var answers = [String: [Remark]]()
        for id in ids {
            do { answers[id] = try await read([id])[id] }
            catch let failure as FetchFailure where failure == .tooLarge { continue }
            catch { break }
        }
        return answers
    }

    private func mail(_ address: String, _ picks: MailPicks, _ headers: [String: String], _ known: WatchState) async -> CheckResult {
        guard let password = headers.values.first, !password.isEmpty else { return .unreadable("It needs an app password") }
        do {
            let look = try await mailbox.look(address, password: password, picks: picks, known: known.seenItems.map(Set.init))
            return .found(Mail.finding(look, address, picks, known: known))
        } catch {
            return switch error { case .offline: .offline; case .refused(let why): .unreadable(why); case .failed(let why): .down(why) }
        }
    }

    /// A check that ended early, with its outcome.
    private struct Refusal: Error { let result: CheckResult; init(_ result: CheckResult) { self.result = result } }

    private func command(_ line: String, _ pick: String) async -> CheckResult {
        let output = await Shell.run(line)
        if output.timedOut { return .down("The command ran for over \(WatchJudge.wait(Shell.commandLimit)) and was stopped") }
        guard output.status == 0 else {
            let reason = (output.err.isEmpty ? output.out : output.err).split(whereSeparator: \.isNewline).last.map { WatchJudge.clip(AssistantTools.redacted(String($0)), to: 200) }
            return .down("It exited with \(output.status)" + (reason.map { ": \($0)" } ?? ""))
        }
        var value = output.out
        if !pick.isEmpty {
            switch Extract.match(pick, in: value) {
            case .success(let picked): value = picked
            case .failure(let problem): return .unreadable(problem.message)
            }
        }
        return .found(Finding(value: value, number: Extract.number(in: value)))
    }

    private struct Chart: Decodable {
        struct Body: Decodable { var result: [Entry]? }
        struct Entry: Decodable { var meta: Meta }
        struct Meta: Decodable {
            var symbol: String, currency: String?, regularMarketPrice: Double?, chartPreviousClose: Double?, regularMarketTime: Double?
            var regularMarketDayLow: Double?, regularMarketDayHigh: Double?, longName: String?, shortName: String?, fullExchangeName: String?
        }
        var chart: Body
    }

    private func price(_ symbol: String) async throws -> CheckResult {
        let ticker = symbol.trimmingCharacters(in: .whitespaces).uppercased()
        guard !ticker.isEmpty, let safe = ticker.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-="))) else {
            return .unreadable("Enter a ticker such as RELIANCE.NS")
        }
        let reply = try await fetcher.get("\(priceHost)/v8/finance/chart/\(safe)?interval=1d&range=1d")
        if reply.status == 404 { return .unreadable("There’s no ticker called \(ticker)") }
        return answer(reply) { reply in
            guard let meta = (try? JSONDecoder().decode(Chart.self, from: reply.body))?.chart.result?.first?.meta, let price = meta.regularMarketPrice else {
                return .unreadable("The price source changed its format")
            }
            func money(_ value: Double) -> String { Self.money(value, meta.currency) }
            var details: [Detail] = []
            if let name = meta.longName ?? meta.shortName { details.append(Detail("Name", name)) }
            if let close = meta.chartPreviousClose, close != 0 {
                details.append(Detail("Today", "\(WatchJudge.signedPercent((price - close) / close * 100)) from \(money(close))"))
            }
            if let low = meta.regularMarketDayLow, let high = meta.regularMarketDayHigh { details.append(Detail("Day range", "\(money(low)) to \(money(high))")) }
            if let time = meta.regularMarketTime {
                details.append(Detail("As of", Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .shortened)))
            }
            return .found(Finding(value: money(price), number: price, details: details))
        }
    }

    static func money(_ value: Double, _ currency: String?) -> String {
        guard let currency, !currency.isEmpty else { return WatchJudge.plain(value) }
        // London and Johannesburg quote in hundredths ("GBp", "ZAc"). Written as pounds, that would be a hundred times too much.
        guard currency == currency.uppercased() else { return "\(WatchJudge.plain(value)) \(currency)" }
        let digits = abs(value) >= 1 || value == 0 ? 2 : 6
        return value.formatted(.currency(code: currency).precision(.fractionLength(digits)))
    }
}
