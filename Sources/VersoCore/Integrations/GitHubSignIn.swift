import Foundation

/// A renewed sign-in still belongs to the same watch and account. Its lists and history stay put.
@MainActor
package final class GitHubSignIn {
    private let store: Store, secrets: any Secrets
    var ask: @Sendable (String, String?) async -> String? = { await GitHubTool.token(for: $0, user: $1) }
    var now: () -> Date = { .now }
    private var later = [Int: Date]()
    private var pending = [Int: Task<String?, Never>]()
    package private(set) var revision = [Int: Int]()

    init(_ store: Store, _ secrets: any Secrets) { (self.store, self.secrets) = (store, secrets) }

    nonisolated static func fromGh(_ token: String) -> Bool { token.hasPrefix("gho_") || token.hasPrefix("ghu_") }

    private func current(_ watch: Watch) -> Bool {
        store.watches.contains { $0.isSetUp(like: watch) && $0.state.github?.account == watch.state.github?.account }
    }

    package func failed(_ id: Int) {
        later = later.filter { $0.value > now() }
        later[id] = now() + 600
    }

    package func renew(_ watch: Watch, refused token: String, manual: Bool, get: @escaping Pin.Source.Get) async -> String? {
        let id = watch.id, user = watch.state.github?.account
        guard !Task.isCancelled, Self.fromGh(token), watch.hasHeaders, current(watch),
              case .github(let server, _) = watch.source, GitHub.isServer(server),
              let url = Fetcher.webURL(server), let name = url.host(),
              watch.state.accountVersion == nil || watch.state.accountVersion == watch.headerVersion,
              user.map(GitHubTool.valid) ?? true else { return nil }
        if let work = pending[id] {
            let answer = await work.value
            return current(watch) && answer != token ? answer : nil
        }
        guard manual || (later[id] ?? .distantPast) <= now() else { return nil }
        let host = name + (url.port.map { ":\($0)" } ?? "")
        let work = Task<String?, Never> {
            defer { pending[id] = nil }
            // An earlier request may already have renewed it while this 401 was on its way.
            let savedToken = await Task.detached(priority: .utility) { [secrets] in
                GitHub.token(in: secrets.headers(for: id, at: server))
            }.value
            guard let savedToken, current(watch) else { return nil }
            if savedToken != token { return Self.fromGh(savedToken) ? savedToken : nil }
            let answer = await ask(host, user)
            guard current(watch) else { return nil }
            guard let replacement = answer, !replacement.isEmpty, replacement != token else {
                failed(id)
                return nil
            }
            if let user {
                let source = GitHub.Source(server: server, token: replacement, get: get)
                guard let login = try? await source.account(nil), login.lowercased() == user.lowercased() else {
                    failed(id)
                    return nil
                }
            }
            guard current(watch) else { return nil }
            let saved = await Task.detached(priority: .utility) { [secrets] in
                secrets.replace(GitHub.headers(token), with: GitHub.headers(replacement), for: id, at: server)
            }.value
            guard current(watch) else { return nil }
            guard saved else { failed(id); return nil }
            later[id] = nil
            revision[id, default: 0] += 1
            return replacement
        }
        pending[id] = work
        return await work.value
    }
}
