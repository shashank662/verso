import VersoCore
import Foundation

extension Forge {
    var kind: WatchDraft.Kind { self == .github ? .github : .gitlab }
    var tool: String { self == .github ? "gh" : "glab" }
    var runs: String { self == .github ? "Workflows" : "Pipelines" }
    var menuTitle: String { "\(name) \(run)s" }
}

/// A watch while it is being filled in.
struct WatchDraft: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case price, site, page, json, feed, mail, gitlab, github, notion, wispr, command, file, hook
        var id: Self { self }
        var forge: Forge? { Forge(rawValue: rawValue) }
        var title: String {
            switch self {
            case .price: "Price"
            case .site: "Site up or down"
            case .page: "Web page"
            case .json: "JSON value"
            case .feed: "News feed"
            case .mail: "Gmail"
            case .gitlab: "GitLab"
            case .github: "GitHub"
            case .notion: "Notion"
            case .wispr: "Wispr Flow"
            case .command: "Command"
            case .file: "File or folder"
            case .hook: "Your scripts"
            }
        }
        var example: String {
            switch self {
            case .price: "A stock, currency or coin crosses a line"
            case .site: "It stops answering, and when it’s back"
            case .page: "The text changes, or a word appears"
            case .json: "A number or word from an API"
            case .feed: "New posts, releases or videos"
            case .mail: "Something important lands in your inbox"
            case .gitlab: "Your pipelines finish, or somebody needs you"
            case .github: "Your workflows finish, or somebody needs you"
            case .notion: "Assignments, changes and comments on your pages"
            case .wispr: "The notes of a meeting are ready, with your to-dos"
            case .command: "Whatever a shell command prints"
            case .file: "Something is added, or a log line appears"
            case .hook: "Anything that can run verso notify"
            }
        }
        var symbol: String {
            switch self {
            case .price: "chart.line.uptrend.xyaxis"
            case .site: "antenna.radiowaves.left.and.right"
            case .page: "doc.richtext"
            case .json: "curlybraces"
            case .feed: "dot.radiowaves.up.forward"
            case .mail: "envelope"
            case .gitlab: "logo.gitlab"    // drawn by Logo
            case .github: "logo.github"
            case .notion: "rectangle.split.3x3"
            case .wispr: "waveform.badge.mic"
            case .command: "terminal"
            case .file: "folder"
            case .hook: "bolt"
            }
        }
        /// The rules that make sense, most useful first.
        var rules: [Rule] {
            switch self {
            case .price: [.below, .above, .moves, .changes]
            case .site: [.outage]
            case .page: [.changes, .contains, .lacks]
            case .json, .command: [.changes, .above, .below, .moves, .contains, .lacks, .outage]
            case .feed, .mail, .gitlab, .github, .notion, .wispr, .file, .hook: [.everything]
            }
        }
    }

    enum Rule: String, CaseIterable {
        case changes, above, below, moves, contains, lacks, outage, everything
        var title: String {
            switch self {
            case .changes: "changes"
            case .above: "goes above"
            case .below: "goes below"
            case .moves: "moves by at least"
            case .contains: "starts to say"
            case .lacks: "stops saying"
            case .outage: "fails or recovers"
            case .everything: "something new happens"
            }
        }
        var needsNumber: Bool { [.above, .below, .moves].contains(self) }
        var needsWords: Bool { [.contains, .lacks].contains(self) }
    }

    /// Two visits to the same watch can have different requests in flight.
    let session = UUID()
    var id: Int
    /// Starting this watch failed after its paused row had already been saved.
    private(set) var pendingID: Int?
    /// What the watch had when it was opened. Another edit raises the version, renewing a sign-in does not.
    private(set) var opened: Opened?
    struct Opened: Equatable {
        let headers: [String: String], version: Int

        /// Whether the sign-in saved by now still belongs to what is in the editor. After another edit it may be somebody else's.
        /// Only GitLab and GitHub say by their address alone what a token is for.
        func fits(_ watch: Watch, _ source: WatchSource) -> Bool {
            watch.headerVersion == version ? Fetcher.isSameServer(watch.source.address ?? "", source.address ?? "")
                : source.forge != nil && watch.source.forge == source.forge && watch.source.address == source.address
        }
    }
    var kind: Kind
    var name = ""
    /// The ticker, web address, mail address, file path or hook name, depending on the kind.
    var target = ""
    var path = ""
    var command = "", pick = ""
    var matching = ""
    var ruleKind: Rule
    var amount = "", words = ""
    var every = 300.0
    var labels: [String] = []
    var headerText = ""
    /// An access token, or the app password for Gmail. Kept in the Keychain like every other header.
    var token = "" {
        didSet {
            if kind == .notion, token != oldValue { catalog = nil; person = nil; databases = [] }
        }
    }
    var catalog: Notion.Catalog?
    var person: String?
    var databases = Set<String>()

    mutating func found(_ choices: Notion.Catalog) {
        var result = choices
        if let catalog, catalog.owner == choices.owner {
            var ids = Set(result.databases.map(\.id))
            let kept = catalog.databases.filter { databases.contains($0.id) && ids.insert($0.id).inserted }
            result.databases = kept + result.databases
        } else { databases = [] }
        if let person, !result.people.contains(where: { $0.id == person }) { self.person = nil }
        catalog = result
    }

    private var notion: WatchSource? {
        guard !headers.isEmpty, let catalog, let me = catalog.owner ?? person, !databases.isEmpty, databases.count <= Notion.maxDatabases else { return nil }
        let selected = catalog.databases.filter { databases.contains($0.id) }
        guard selected.count == databases.count else { return nil }
        return .notion(.init(person: me, personalToken: catalog.owner != nil, databases: selected, onlyMine: !takesAll, profile: time))
    }
    var comments = true
    /// All new mail, and not only what is important.
    var takesAll = false
    /// Whose mail counts in any case, with commas in between.
    var people = ""
    /// When to speak up about it. nil until somebody has chosen, and until then the address decides.
    private var chosenTime: Profile??
    /// The server that the token or the headers came with, unless they were typed in just now. They must never go to another one.
    private var origin: String?
    /// Pins and saved state use the exact address that was saved, including a trailing slash.
    private var savedServer: String?
    /// Them, while the address says something else.
    private var aside: String?
    /// The watch had some, but they are not in the Keychain any more.
    private var isMissingSome = false

    static let intervals: [(title: String, seconds: Double)] = [("minute", 60), ("2 minutes", 120), ("5 minutes", 300), ("15 minutes", 900), ("hour", 3600), ("6 hours", 21600), ("day", 86400)]

    init(kind: Kind) {
        (id, self.kind, ruleKind) = (-1, kind, kind.rules[0])
        if kind == .github { target = "https://github.com" }
        every = switch kind { case .site: 60; case .mail, .gitlab, .github, .wispr: 120; case .page, .feed: 900; default: 300 }
    }

    init(_ watch: Watch, headers: [String: String]) {
        id = watch.id
        opened = .init(headers: headers, version: watch.headerVersion)
        (name, every, labels) = (watch.name, watch.every, watch.labels)
        switch watch.source {
        case .price(let symbol): kind = .price; target = symbol
        case .site(let url): kind = .site; target = url
        case .page(let url): kind = .page; target = url
        case .json(let url, let path): kind = .json; target = url; self.path = path
        case .feed(let url): kind = .feed; target = url
        case .mail(let address, let picks):
            kind = .mail; target = address; token = headers[Self.passwordHeader] ?? ""
            (takesAll, people, chosenTime) = (picks.isAll, picks.people.joined(separator: ", "), .some(picks.profile))
        case .gitlab(let server, let enabled): kind = .gitlab; comments = enabled != false; target = server; token = headers[Self.tokenHeader] ?? ""
        case .github(let server, let enabled): kind = .github; comments = enabled != false; target = server; token = GitHub.token(in: headers) ?? ""
        case .notion(let picks):
            kind = .notion; token = GitHub.token(in: headers) ?? ""
            var choices = Notion.Catalog()
            choices.databases = picks.databases
            if picks.personalToken { choices.owner = picks.person } else { person = picks.person }
            (catalog, databases, takesAll, chosenTime) = (choices, Set(picks.databases.map(\.id)), !picks.onlyMine, .some(picks.profile))
        case .wispr: kind = .wispr
        case .command(let line, let pick): kind = .command; command = line; self.pick = pick
        case .file(let path, let matching): kind = .file; target = path; self.matching = matching
        case .hook(let key): kind = .hook; target = key
        }
        switch watch.rule {
        case .changes: ruleKind = .changes
        case .above(let limit): ruleKind = .above; amount = WatchJudge.plain(limit)
        case .below(let limit): ruleKind = .below; amount = WatchJudge.plain(limit)
        case .moves(let percent): ruleKind = .moves; amount = WatchJudge.plain(percent)
        case .contains(let text): ruleKind = .contains; words = text
        case .lacks(let text): ruleKind = .lacks; words = text
        case .outage: ruleKind = .outage
        case .everything: ruleKind = .everything
        }
        if kind.forge != nil { savedServer = watch.source.address }
        headerText = headers.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        // All of Gmail is on one server.
        (origin, isMissingSome) = (headers.isEmpty || kind == .mail || kind == .notion ? nil : watch.source.address, watch.hasHeaders && headers.isEmpty)
    }

    /// "Authorization: Bearer abc", one per line. Only the first colon separates, since values may contain more.
    var headers: [String: String] {
        var result: [String: String] = [:]
        // Even if nobody has said yet that the address changed.
        if let origin, aside == nil, !Fetcher.isSameServer(origin, target) { return result }
        if kind == .notion { return Notion.headers(token) }
        if kind == .mail { return Mail.password(token).map { [Self.passwordHeader: $0] } ?? [:] }
        if let forge = kind.forge {
            let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return [:] }
            return forge == .github ? GitHub.headers(token) : [Self.tokenHeader: token]
        }
        guard [.site, .page, .json, .feed].contains(kind) else { return result }
        for line in headerText.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !value.isEmpty { result[name] = value }
        }
        return result
    }

    private static let tokenHeader = "PRIVATE-TOKEN", passwordHeader = "app-password"

    /// Whose time a mail account belongs to. Private mail can wait until after work, as long as nobody says otherwise.
    var time: Profile? {
        get { chosenTime ?? (cleanTarget.lowercased().contains(/@(gmail|googlemail)\.com$/) ? .personal : nil) }
        set { chosenTime = .some(newValue) }
    }
    private var picks: MailPicks {
        var known = Set<String>()
        let names = people.split(whereSeparator: { ",;\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && known.insert($0.lowercased()).inserted }
        return MailPicks(isAll: takesAll, people: names, profile: time)
    }

    /// Takes over a sign-in from somewhere else.
    mutating func use(token: String, for server: String) {
        let existing = savedServer.flatMap { Fetcher.isSameServer($0, server) ? $0 : nil }
        (target, self.token, origin, aside) = (existing ?? server, token, server, nil)
    }

    /// What has to stay secret, in whichever field this kind has for it.
    private var secret: String {
        get { kind.forge != nil || kind == .mail || kind == .notion ? token : headerText }
        set { if kind.forge != nil || kind == .mail || kind == .notion { token = newValue } else { headerText = newValue } }
    }

    /// A token or list of JSON values belongs only to the connection that requested it.
    func sameConnection(as other: WatchDraft) -> Bool {
        session == other.session && kind == other.kind && target == other.target && secret == other.secret && headers == other.headers
    }

    func acceptsTest(of other: WatchDraft) -> Bool { sameConnection(as: other) && source == other.source }

    mutating func retryStarting(_ watch: Watch, saved: [String: String]?) {
        opened = saved.map { .init(headers: $0, version: watch.headerVersion) }
        pendingID = watch.id
        labels = watch.labels
        if kind != .mail && kind != .notion, !headers.isEmpty {
            // What was typed can have been tidied up on saving. Another address typed since has a token of its own.
            if kind.forge != nil, source?.address == watch.source.address, let saved = watch.source.address { target = saved }
            origin = watch.source.address
            aside = nil
        }
    }

    /// To be called when the address was changed. What came with one server is taken out for any other. It is back as soon as
    /// the old address is, so a slip of the finger costs nothing.
    mutating func addressChanged() {
        guard let origin else { return }
        let isHome = Fetcher.isSameServer(origin, target)
        if isHome, let own = aside { (secret, aside) = (own, nil) }
        if !isHome, aside == nil { (aside, secret) = (secret, "") }
    }

    /// Why the field is empty although there was something in it.
    var whereItWent: String? {
        guard secret.isEmpty else { return nil }
        if isMissingSome { return "What was here is missing from your Keychain, so please enter it again." }
        guard let aside, !aside.isEmpty, let host = origin.flatMap(Fetcher.webURL)?.host() else { return nil }
        return "What was here belongs to \(host), so it isn’t used for this address."
    }

    private var cleanTarget: String { target.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// People paste the page they are looking at. GitHub never lives in a folder, so everything after the domain can go. GitLab may,
    /// but what comes from “/-/” on is always a page of a project.
    private static func server(_ url: URL, _ kind: Kind) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), url.user == nil, url.password == nil else { return url }
        (parts.query, parts.fragment) = (nil, nil)
        if kind == .github {
            parts.path = ""
            let host = parts.host?.lowercased() ?? ""
            if ["www.github.com", "api.github.com"].contains(host) { parts.host = "github.com" }
            if host.hasPrefix("api."), host.hasSuffix(".ghe.com") { parts.host = String(host.dropFirst(4)) }
        } else if let page = parts.path.range(of: "/-/") { parts.path = String(parts.path[..<page.lowerBound]) }
        return parts.url ?? url
    }

    /// What to try when a server doesn’t answer as it should. A wrong token has words of its own.
    func hint(_ result: CheckResult) -> String? {
        guard let forge = kind.forge else { return nil }
        switch result {
        case .down(let reason, let wait):
            // Somebody is there, only busy.
            if wait != nil || reason.contains("HTTP 429") || reason.contains("HTTP 5") { return nil }
        case .unreadable(let reason) where !reason.contains("token") && !reason.contains("sign") && !reason.contains("Sign"): break
        default: return nil
        }
        return "Check the address. Enter it only up to the end of the domain, such as https://\(forge.rawValue).yourcompany.com" + (forge == .gitlab ? ", with its folder if it has one." : ".")
    }

    /// The full address, with https:// added when it was left out.
    private var address: String? {
        guard let url = Fetcher.webURL(cleanTarget) else { return nil }
        guard kind.forge != nil else { return url.absoluteString }
        func trimmed(_ address: String) -> String {
            var result = address
            while result.hasSuffix("/") { result.removeLast() }
            return result
        }
        let server = trimmed(Self.server(url, kind).absoluteString)
        if let savedServer, trimmed(savedServer) == server { return savedServer }
        return server
    }

    var newToken: URL? {
        guard kind == .github, let address, GitLab.isSafe(address), let url = URL(string: address), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.path().trimmingCharacters(in: ["/"]).isEmpty else { return nil }
        let fields = "name=Verso&description=Read-only%3A%20workflow%20runs%2C%20pull%20requests%20and%20their%20comments&expires_in=366&actions=read&pull_requests=read&issues=read"
        return URL(string: "/settings/personal-access-tokens/new?" + fields, relativeTo: url)?.absoluteURL
    }

    /// Where to look, or nil while something is missing.
    var source: WatchSource? {
        switch kind {
        case .price: cleanTarget.isEmpty ? nil : .price(symbol: cleanTarget.uppercased())
        case .site: address.map { .site(url: $0) }
        case .page: address.map { .page(url: $0) }
        case .json: path.trimmingCharacters(in: .whitespaces).isEmpty ? nil : address.map { .json(url: $0, path: path.trimmingCharacters(in: .whitespaces)) }
        case .feed: address.map { .feed(url: $0) }
        case .mail: Mail.address(cleanTarget).map { .mail(address: $0, picks: picks) }
        case .gitlab: address.map { .gitlab(server: $0, comments: comments ? nil : false) }
        case .github: address.map { .github(server: $0, comments: comments ? nil : false) }
        case .notion: notion
        case .wispr: .wispr
        case .command: command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .command(line: command.trimmingCharacters(in: .whitespacesAndNewlines), pick: pick.trimmingCharacters(in: .whitespaces))
        case .file: cleanTarget.isEmpty ? nil : .file(path: (cleanTarget as NSString).expandingTildeInPath, matching: matching.trimmingCharacters(in: .whitespaces))
        case .hook: cleanTarget.isEmpty ? nil : .hook(key: cleanTarget)
        }
    }

    var rule: WatchRule? {
        let number = Extract.number(in: amount), text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        switch ruleKind {
        case .changes: return .changes
        case .above: return number.map { .above($0) }
        case .below: return number.map { .below($0) }
        case .moves: return number.flatMap { $0 > 0 ? .moves(percent: $0) : nil }
        case .contains: return text.isEmpty ? nil : .contains(text)
        case .lacks: return text.isEmpty ? nil : .lacks(text)
        case .outage: return .outage
        case .everything: return .everything
        }
    }

    /// What still has to be filled in, in words. nil when it can be saved.
    var missing: String? {
        if source == nil {
            switch kind {
            case .price: return "Enter a ticker"
            case .site, .page, .feed, .gitlab, .github: return cleanTarget.isEmpty ? "Enter a web address" : "That isn’t a web address"
            case .mail: return cleanTarget.isEmpty ? "Enter your Gmail address" : "That isn’t a mail address"
            case .json: return address == nil ? (cleanTarget.isEmpty ? "Enter a web address" : "That isn’t a web address") : "Choose a value: press Test and pick one"
            case .notion:
                if headers.isEmpty { return "Enter your token" }
                guard let catalog else { return "Press Test to see databases" }
                if catalog.owner == nil && person == nil { return "Choose who you are" }
                return "Choose a database"
            case .wispr: return nil
            case .command: return "Enter a command"
            case .file: return "Choose a file or folder"
            case .hook: return "Give it a short name"
            }
        }
        if kind.forge != nil, let address, !GitLab.isSafe(address) { return "The address has to start with https" }
        if kind.forge != nil, headers.isEmpty { return "Enter a token for this server" }
        if kind == .mail, headers.isEmpty { return token.isEmpty ? "Enter an app password" : "An app password has 16 letters" }
        if rule == nil { return ruleKind.needsNumber ? "Enter a number" : "Enter the words to look for" }
        if kind == .command, !pick.isEmpty, (try? NSRegularExpression(pattern: pick)) == nil { return "The pattern isn’t a valid regular expression" }
        return nil
    }

    /// The typed name, or one that says what it is.
    var finalName: String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? suggestedName : typed
    }

    var suggestedName: String {
        switch kind {
        case .price: cleanTarget.uppercased()
        case .site, .page, .feed: address.flatMap { URL(string: $0)?.host() }?.replacing(/^www\./, with: "") ?? "Watch"
        case .mail: Mail.address(cleanTarget) ?? "Gmail"
        case .gitlab: "GitLab"
        case .github: "GitHub"
        case .notion: "Notion"
        case .wispr: "Wispr Flow"
        case .json: path.split(separator: ".").last.map(String.init) ?? "Value"
        case .command: WatchJudge.clip(String(command.split(whereSeparator: \.isNewline).first ?? "Command"), to: 40)
        case .file: (cleanTarget as NSString).lastPathComponent
        case .hook: cleanTarget
        }
    }
}

extension WatchSource {
    var symbol: String {
        let kind: WatchDraft.Kind = switch self {
        case .price: .price
        case .site: .site
        case .page: .page
        case .json: .json
        case .feed: .feed
        case .mail: .mail
        case .gitlab: .gitlab
        case .github: .github
        case .notion: .notion
        case .wispr: .wispr
        case .command: .command
        case .file: .file
        case .hook: .hook
        }
        return kind.symbol
    }
}

extension Watch {
    /// "Tells you when it goes below 1,240 · every 5 minutes"
    var summary: String {
        let when = switch rule {
        case .changes: "When it changes"
        case .above(let limit): "When above \(WatchJudge.plain(limit))"
        case .below(let limit): "When below \(WatchJudge.plain(limit))"
        case .moves(let percent): "When it moves by \(WatchJudge.plain(percent))%"
        case .contains(let text): "When it says “\(WatchJudge.clip(text, to: 30))”"
        case .lacks(let text): "When it stops saying “\(WatchJudge.clip(text, to: 30))”"
        case .outage: "When it fails or recovers"
        case .everything:
            switch source {
            case .file(_, let matching) where !matching.isEmpty: "New lines with “\(WatchJudge.clip(matching, to: 30))”"
            case .file: "Every change"
            case .hook: "Every event"
            case .mail(_, let picks): (picks.isAll ? "All new mail" : "Important mail") + (picks.profile == .personal ? ", after work" : picks.profile == .work ? ", during work" : "")
            case .gitlab: "Your pipelines and to-dos"
            case .github: "Your workflows and reviews"
            case .notion(let picks): picks.onlyMine ? "Your open pages" : "New pages and your assignments"
            case .wispr: "When meeting notes are ready"
            default: "Every new entry"
            }
        }
        guard !source.isInstant else { return when + " · instantly" }
        return when + " · every " + (WatchDraft.intervals.first { $0.seconds == every }?.title ?? "\(Int(every / 60)) minutes")
    }
}
