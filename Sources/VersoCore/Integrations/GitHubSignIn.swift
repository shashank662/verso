import Foundation

/// A renewed sign-in still belongs to the same watch and account. Its lists and history stay put.
@MainActor
package final class GitHubSignIn {
    private let store: Store, secrets: any Secrets
    var ask: @Sendable (String, String?) async -> String? = { await GitHubTool.token(for: $0, user: $1) }
    var now: () -> ContinuousClock.Instant = { .now }
    private var later = [Int: (version: Int, until: ContinuousClock.Instant)]()
    private var pending = [Connection: Task<String?, Never>]()
    package private(set) var revision = [Int: Int]()

    init(_ store: Store, _ secrets: any Secrets) { (self.store, self.secrets) = (store, secrets) }

    nonisolated static func fromGh(_ token: String) -> Bool { token.hasPrefix("gho_") || token.hasPrefix("ghu_") }

    private struct Connection: Hashable {
        let id: Int, version: Int, source: WatchSource, paused: Bool, user: String?

        init(_ watch: Watch) {
            (id, version, source, paused) = (watch.id, watch.headerVersion, watch.source, watch.paused)
            let previous = watch.state.accountVersion
            user = previous == nil || previous == version ? watch.state.github?.account : nil
        }
    }

    package func failed(_ watch: Watch) {
        let start = now()
        later = later.filter { $0.value.until > start }
        later[watch.id] = (watch.headerVersion, start + .seconds(600))
    }

    package func renew(_ watch: Watch, refused token: String, manual: Bool, get: @escaping Pin.Source.Get) async -> String? {
        let key = Connection(watch), id = watch.id, user = key.user
        func current() -> Bool { store.watches.contains { $0.id == id && Connection($0) == key } }
        guard !Task.isCancelled, Self.fromGh(token), watch.hasHeaders, current(),
              case .github(let server, _) = watch.source, GitHub.isServer(server),
              let url = Fetcher.webURL(server), let name = url.host(),
              user.map(GitHubTool.valid) ?? true else { return nil }
        if let work = pending[key] {
            let answer = await work.value
            return current() && answer != token ? answer : nil
        }
        if !manual, let wait = later[id], wait.version == key.version, wait.until > now() { return nil }
        let host = name + (url.port.map { ":\($0)" } ?? "")
        let work = Task<String?, Never> {
            defer { pending[key] = nil }
            // An earlier request may already have renewed it while this 401 was on its way.
            let savedToken = await Task.detached(priority: .utility) { [secrets] in
                GitHub.token(in: secrets.headers(for: id, at: server))
            }.value
            guard let savedToken, current() else { return nil }
            if savedToken != token {
                guard Self.fromGh(savedToken) else { return nil }
                revision[id, default: 0] += 1
                return savedToken
            }
            let answer = await ask(host, user)
            guard current() else { return nil }
            guard let replacement = answer, !replacement.isEmpty, replacement != token else {
                failed(watch)
                return nil
            }
            if let user {
                let source = GitHub.Source(server: server, token: replacement, get: get)
                guard let login = try? await source.account(nil), login.lowercased() == user.lowercased() else {
                    failed(watch)
                    return nil
                }
            }
            guard current() else { return nil }
            let saved = await Task.detached(priority: .utility) { [secrets] in
                secrets.replace(GitHub.headers(token), with: GitHub.headers(replacement), for: id, at: server)
            }.value
            guard current() else { return nil }
            guard saved else { failed(watch); return nil }
            later[id] = nil
            revision[id, default: 0] += 1
            return replacement
        }
        pending[key] = work
        return await work.value
    }
}
