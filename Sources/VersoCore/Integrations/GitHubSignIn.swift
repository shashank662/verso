import Foundation

/// A renewed sign-in still belongs to the same watch and account. Its lists and history stay put.
@MainActor
package final class GitHubSignIn {
    private let store: Store, secrets: any Secrets
    var ask: @Sendable (String, String?) async throws -> String? = { try await GitHubTool.questions.token($0, user: $1) }
    /// Sleep doesn't count: the network is often not back yet when the Mac wakes up.
    var now: () -> SuspendingClock.Instant = { .now }
    private var later = [Int: (version: Int, until: SuspendingClock.Instant)]()
    private var pending = [Connection: Task<String?, Error>]()
    /// Since when gh has had nothing to offer. One bad answer can be the network it renews over.
    private var silent = [Connection: SuspendingClock.Instant]()
    package private(set) var revision = [Int: Int]()

    init(_ store: Store, _ secrets: any Secrets) { (self.store, self.secrets) = (store, secrets) }

    nonisolated static func fromGh(_ token: String) -> Bool { token.hasPrefix("gho_") || token.hasPrefix("ghu_") }

    private struct Connection: Hashable {
        let id: Int, version: Int, server: String?, user: String?

        init(_ watch: Watch) {
            (id, version, server) = (watch.id, watch.headerVersion, watch.source.address)
            let previous = watch.state.accountVersion
            user = previous == nil || previous == version ? watch.state.github?.account : nil
        }
    }

    private func current(_ key: Connection) -> Bool {
        store.watches.contains { $0.id == key.id && Connection($0) == key }
    }

    package func failed(_ watch: Watch) {
        guard current(Connection(watch)) else { return }
        let start = now()
        later = later.filter { $0.value.until > start }
        later[watch.id] = (watch.headerVersion, start + .seconds(600))
    }

    /// GitHub took the sign-in, so whatever gh failed to say before no longer counts.
    func worked(_ watch: Watch) { silent[Connection(watch)] = nil }

    struct Unavailable: Error { let retryAfter: TimeInterval? }

    /// Passing trouble at first. After five minutes, or when somebody asks, it counts as an answer.
    private func nothing(_ watch: Watch, _ key: Connection, final: Bool) throws {
        let start = silent[key] ?? now()
        silent[key] = start
        guard final || now() - start >= .seconds(300) else { throw Unavailable(retryAfter: nil) }
        failed(watch)
    }

    package func renew(_ watch: Watch, refused token: String, manual: Bool, get: @escaping Pin.Source.Get) async throws -> String? {
        let key = Connection(watch), id = watch.id
        guard !Task.isCancelled, Self.fromGh(token), watch.hasHeaders, current(key),
              case .github(let server, _) = watch.source, GitHub.isServer(server),
              let url = Fetcher.webURL(server), let name = url.host(),
              // gh may have another account by now. Without a name to ask for, somebody has to connect it again.
              let user = key.user, GitHubTool.valid(user) else { return nil }
        if let work = pending[key] {
            let answer = try await work.value
            return current(key) && answer != token ? answer : nil
        }
        if !manual, let wait = later[id], wait.version == key.version, wait.until > now() { return nil }
        later[id] = nil
        let host = name + (url.port.map { ":\($0)" } ?? "")
        let work = Task<String?, Error> {
            defer { pending[key] = nil }
            // An earlier request may already have renewed it while this 401 was on its way.
            let savedToken = await Task.detached(priority: .utility) { [secrets] in
                GitHub.token(in: secrets.headers(for: id, at: server))
            }.value
            guard let savedToken, current(key) else { return nil }
            if savedToken != token {
                guard Self.fromGh(savedToken) else { return nil }
                revision[id, default: 0] += 1
                return savedToken
            }
            let answer: String?, isBusy: Bool
            do { (answer, isBusy) = (try await ask(host, user), false) }
            catch { (answer, isBusy) = (nil, true) }
            guard current(key) else { return nil }
            guard let replacement = answer, !replacement.isEmpty, replacement != token else {
                try nothing(watch, key, final: manual && !isBusy)
                return nil
            }
            let source = GitHub.Source(server: server, token: replacement, get: get)
            do throws(Pin.Problem) {
                let login = try await source.account(nil)
                guard login.lowercased() == user.lowercased() else { failed(watch); return nil }
            } catch {
                if error.isRefusal { failed(watch); return nil }
                throw Unavailable(retryAfter: await source.retryAfter)
            }
            guard current(key) else { return nil }
            let saved = await Task.detached(priority: .utility) { [secrets] in
                secrets.replace(GitHub.headers(token), with: GitHub.headers(replacement), for: id, at: server)
            }.value
            guard current(key) else { return nil }
            // The sign-in is fine. The Keychain may be locked for the moment.
            guard saved else { throw Unavailable(retryAfter: nil) }
            silent[key] = nil
            revision[id, default: 0] += 1
            return replacement
        }
        pending[key] = work
        return try await work.value
    }
}
