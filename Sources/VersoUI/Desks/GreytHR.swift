import AppKit
import VersoCore
import WebKit

/// The portal owns the sign-in and translates its pages. Only a complete pair of pages can replace a previous visit.
@MainActor protocol DayOffSource: AnyObject {
    func address(_ input: String) -> URL?
    func read(_ company: URL, session: [String: String]?) async throws -> DayOffReport
    func cancel()
}

struct DayOffReport {
    var days: [DayOff]
    var session: [String: String]
    var isWhole = true
    var withdrawn = [DayOff]()

    func updating(_ known: [DayOff]) -> [DayOff] {
        guard !isWhole else { return days }
        return days + known.filter { old in
            old.isLeave && !withdrawn.contains { $0.first == old.first && $0.last == old.last }
        }
    }
}

enum PortalProblem: Error {
    case expired, cancelled, unavailable, changed(String)
}

@MainActor final class GreytHR: NSObject, DayOffSource, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    nonisolated private static let login = "/uas/portal/auth/login", portal = "/v3/portal/ess/"
    enum Page: String, CaseIterable {
        case holidays = "leave/holiday-calendar", leave = "leave/leave-workflow/history"
        var path: String { GreytHR.portal + rawValue }
    }

    /// The company’s name, or its whole address. Whatever comes after the domain was copied along and doesn’t matter.
    func address(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.utf8.count <= 2048, text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let name = /[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/
        guard text != "www" else { return nil }
        if text.wholeMatch(of: name) != nil { return URL(string: "https://\(text).greythr.com") }
        guard let url = URL(string: text.contains("://") ? text : "https://" + text), url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host(), host.utf8.count <= 253 else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, parts.allSatisfy({ $0.wholeMatch(of: name) != nil }), parts.last?.wholeMatch(of: /[a-z][a-z0-9-]+/) != nil else { return nil }
        if host == "greythr.com" || host.hasSuffix(".greythr.com") { return parts.count == 3 && parts[0] != "www" ? URL(string: "https://" + host) : nil }
        // A company may call its own address greythr.company.com. A domain that is only named after greytHR belongs to somebody else.
        let ending = parts.count > 2 && parts[parts.count - 1].count == 2 && ["co", "com", "net", "org", "gov", "ac", "edu"].contains(parts[parts.count - 2]) ? 3 : 2
        guard !parts.suffix(ending).contains(where: { $0.contains("greythr") }), !host.contains("greythr.com.") else { return nil }
        return URL(string: "https://" + host)
    }

    /// Only the company and its parent can have set these. Narrow even a parent cookie to the chosen host on the way back.
    private struct Cookie: Codable {
        let name: String, value: String, path: String, expires: Date?, httpOnly: Bool
    }

    static func session(_ cookies: [HTTPCookie], for company: URL) throws -> [String: String] {
        guard let host = company.host(), cookies.count <= 256 else { throw PortalProblem.unavailable }
        var kept = [Cookie]()
        for cookie in cookies {
            let domain = cookie.domain.lowercased().trimmingPrefix(".")
            guard domain == host || domain == "greythr.com" && host.hasSuffix(".greythr.com") else { continue }
            guard cookie.name.utf8.count + cookie.value.utf8.count + cookie.path.utf8.count <= 8192, kept.count < 64 else { throw PortalProblem.unavailable }
            kept.append(Cookie(name: cookie.name, value: cookie.value, path: cookie.path, expires: cookie.expiresDate, httpOnly: cookie.isHTTPOnly))
        }
        let data = try JSONEncoder().encode(kept)
        guard data.count <= 30000 else { throw PortalProblem.unavailable }
        return ["host": host, "session": data.base64EncodedString()]
    }

    static func cookies(_ saved: [String: String], for company: URL) throws -> [HTTPCookie] {
        guard let host = company.host(), saved["host"] == host, let text = saved["session"], text.utf8.count <= 40000,
              let data = Data(base64Encoded: text), let entries = try? JSONDecoder().decode([Cookie].self, from: data), entries.count <= 64 else { throw PortalProblem.expired }
        let cookies = try entries.compactMap { entry -> HTTPCookie? in
            if let expires = entry.expires, expires <= .now { return nil }
            var fields: [HTTPCookiePropertyKey: Any] = [.domain: host, .path: entry.path, .name: entry.name, .value: entry.value, .secure: "TRUE"]
            if entry.httpOnly { fields[.init("HttpOnly")] = "TRUE" }
            if let expires = entry.expires { fields[.expires] = expires }
            guard let cookie = HTTPCookie(properties: fields), cookie.domain == host, cookie.isSecure, !entry.httpOnly || cookie.isHTTPOnly else { throw PortalProblem.unavailable }
            return cookie
        }
        guard !cookies.isEmpty else { throw PortalProblem.expired }
        return cookies
    }

    private static let safari = "Version/26.0 Safari/605.1.15"
    private var windows = [NSWindow]()
    private var web: WKWebView?
    private var company: URL?
    private var problem: PortalProblem?
    private var loaded = false
    /// Without a session the portal answers with a page of its own that leads to the sign-in.
    private var refused = false
    private var expected: Page?
    private var visitor: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var answer: CheckedContinuation<DayOffReport, Error>?

    func read(_ company: URL, session: [String: String]?) async throws -> DayOffReport {
        guard address(company.absoluteString) == company, answer == nil else { throw PortalProblem.unavailable }
        self.company = company
        problem = nil
        return try await withCheckedThrowingContinuation { reply in
            answer = reply
            visitor = Task {
                do {
                    let result = try await visit(company, session)
                    if !Task.isCancelled { finish(.success(result)) }
                } catch {
                    if !Task.isCancelled { finish(.failure(error as? PortalProblem ?? .unavailable)) }
                }
            }
        }
    }

    func cancel() { finish(.failure(PortalProblem.cancelled)) }

    private func finish(_ result: Result<DayOffReport, Error>) {
        guard let reply = answer else { return }
        answer = nil
        visitor?.cancel(); visitor = nil
        deadline?.cancel(); deadline = nil
        web?.stopLoading(); web = nil
        closeWindows()
        company = nil
        reply.resume(with: result)
    }

    /// Covers even a web process that stops answering JavaScript or cookie requests.
    private func limit(_ seconds: Int) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.finish(.failure(PortalProblem.unavailable)) }
        }
    }

    static func signIn(_ company: URL) -> URL {
        var parts = URLComponents(url: company.appending(path: login), resolvingAgainstBaseURL: false)
        parts?.percentEncodedQuery = "targetUrl=" + Page.holidays.path.replacingOccurrences(of: "/", with: "%2F")
        return parts?.url ?? company.appending(path: login)
    }

    private func visit(_ company: URL, _ session: [String: String]?) async throws -> DayOffReport {
        limit(15)
        let rules = try await Self.rules(for: company)
        try Task.checkCancellation()
        let view: WKWebView
        if let session {
            let configuration = Self.configuration()
            configuration.userContentController.add(rules)
            for cookie in try Self.cookies(session, for: company) {
                try Task.checkCancellation()
                await configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
            try Task.checkCancellation()
            view = WKWebView(frame: .init(x: 0, y: 0, width: 850, height: 700), configuration: configuration)
            view.navigationDelegate = self
        } else {
            limit(300)
            let login = show(Self.configuration())
            login.load(URLRequest(url: Self.signIn(company)))
            // Keep the tab that made it back from SSO, including its sessionStorage.
            while web == nil {
                if let problem { throw problem }
                try await Task.sleep(for: .milliseconds(200))
            }
            guard let signedIn = web else { throw PortalProblem.cancelled }
            view = signedIn
            view.configuration.userContentController.add(rules)
            for window in windows { window.orderOut(nil) }
        }
        web = view
        var report = DayOffReport(days: [], session: [:])
        for page in Page.allCases {
            limit(25)
            expected = page
            if view.url?.path != page.path {
                loaded = false
                view.load(URLRequest(url: company.appending(path: page.path), timeoutInterval: 18))
            }
            while !loaded {
                if let problem { throw problem }
                try await Task.sleep(for: .milliseconds(200))
            }
            do {
                let result = try await Self.readPage(page, in: view, company: company)
                report.days += result.days
                report.isWhole = result.isWhole
                report.withdrawn = result.withdrawn
            } catch { throw problem ?? error }
            try Task.checkCancellation()
            if let problem { throw problem }
        }
        let cookies = await view.configuration.websiteDataStore.httpCookieStore.allCookies()
        if let problem { throw problem }
        report.session = try Self.session(cookies, for: company)
        return report
    }

    static func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.applicationNameForUserAgent = Self.safari
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        return configuration
    }

    /// Navigation delegates don't see images, scripts, fetch or XHR. Whatever greytHR's own servers have is part of the
    /// portal. Those who count its visitors are not.
    static func contentRules(for company: URL) throws -> String {
        guard let host = company.host(), host.wholeMatch(of: /[a-z0-9.-]+/) != nil else { throw PortalProblem.unavailable }
        let own = [host.replacingOccurrences(of: ".", with: "[.]"), "([a-z0-9-]+[.])+greythr[.]com", "([a-z0-9-]+[.])+greytip[.]com"]
            .map { #"{"trigger":{"url-filter":"^https://\#($0)/"},"action":{"type":"ignore-previous-rules"}}"# }.joined(separator: ",\n ")
        return #"""
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         \#(own)]
        """#
    }

    /// Earlier versions left the rules behind, with the company's address in them. This doesn't start WebKit for everybody.
    static func forgetOldRules(in library: URL = .libraryDirectory, app: String? = Bundle.main.bundleIdentifier) {
        guard let app else { return }
        try? FileManager.default.removeItem(at: library.appending(path: "WebKit/\(app)/ContentRuleLists/ContentRuleList-VersoDaysOff"))
    }

    static func rules(for company: URL) async throws -> WKContentRuleList {
        let store = WKContentRuleListStore.default(), name = "VersoDaysOff"
        let list = try await store?.compileContentRuleList(forIdentifier: name, encodedContentRuleList: contentRules(for: company))
        // WebKit keeps them in a readable file of its own, with the company's address. The list in hand goes on without it.
        try? await store?.removeContentRuleList(forIdentifier: name)
        guard let list else { throw PortalProblem.unavailable }
        return list
    }

    static func secure(_ url: URL, for company: URL) -> URL? {
        guard url.host() == company.host(), url.user == nil, url.password == nil, url.port == nil,
              url.scheme == "https" || url.scheme == "http" else { return nil }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        return parts?.url
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let company, answer != nil else { return .cancel }
        let secure = Self.secure(url, for: company)
        if web == nil {
            if url.scheme == "http", let secure {
                var request = action.request
                request.url = secure
                view.load(request)
                return .cancel
            }
            return url.scheme == "https" || url.absoluteString == "about:blank" ? .allow : .cancel
        }
        guard view === web, action.targetFrame?.isMainFrame == true else { return .cancel }
        guard secure == url, action.request.httpMethod == "GET", expected?.path == url.path else {
            problem = secure?.path.hasPrefix(Self.login) == true ? .expired : .unavailable
            return .cancel
        }
        return .allow
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        refused = (response.response as? HTTPURLResponse)?.statusCode == 401
        guard view === web, refused else { return .allow }
        problem = .expired
        return .cancel
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        if web == nil, !refused, let company, let url = view.url, Self.secure(url, for: company) == url,
           url.path.hasPrefix(Self.portal), windows.contains(where: { $0.contentView === view }) {
            web = view
        }
        if view === web { loaded = true }
    }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // The very first page of the sign-in: nobody lives at that address, or not right now. Later on a page may fail and be tried again.
        let isFirst = web == nil && view === windows.first?.contentView && view.backForwardList.currentItem == nil
        if view === web || givesUp(on: error, isFirst: isFirst), problem == nil { problem = .unavailable }
    }
    func givesUp(on error: any Error, isFirst: Bool) -> Bool {
        // Stepping up to https stops the first load too, and WebKit has an error of its own for that.
        let error = error as NSError
        return isFirst && error.domain == NSURLErrorDomain && error.code != NSURLErrorCancelled
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if view === web && problem == nil { problem = .unavailable }
    }

    private func show(_ configuration: WKWebViewConfiguration) -> WKWebView {
        configuration.applicationNameForUserAgent = Self.safari
        // With room for its title bar, also on a small display.
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 620, height: min(620, (NSScreen.main?.visibleFrame.height ?? 700) - 60)), configuration: configuration)
        view.navigationDelegate = self; view.uiDelegate = self
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Sign in to greytHR"
        window.contentView = view; window.delegate = self; window.isReleasedWhenClosed = false
        windows.append(window)
        window.center(); NSApp.activate(); window.makeKeyAndOrderFront(nil)
        return view
    }
    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard web == nil, answer != nil, windows.count < 4, action.targetFrame == nil else { return nil }
        return show(configuration)
    }
    func webViewDidClose(_ view: WKWebView) { view.window?.close() }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === windows.first { cancel() } else { windows.removeAll { $0 === window } }
    }
    private func closeWindows() {
        for window in windows {
            window.delegate = nil
            (window.contentView as? WKWebView)?.stopLoading()
            window.close()
        }
        windows = []
    }
}

extension GreytHR {
    /// Read in a separate script world. No form value, card text or leave description crosses into Swift.
    private static let inspect = #"""
    (() => {
      const root = document.body, all = document.getElementsByTagName('*');
      if (!root || document.readyState !== 'complete') return '';
      const many = (node, selector) => Array.from(node.querySelectorAll(selector));
      const shape = () => {
        const groups = new Map();
        for (let i = 0; i < Math.min(all.length, 1000); i++) {
          const e = all[i], safe = word => word.length <= 46 && /^[a-z][a-z_-]{0,45}$/i.test(word) ? word : '?';
          let key = safe(e.localName);
          for (let j = 0; j < Math.min(e.classList.length, 4); j++) key += '.' + safe(e.classList.item(j));
          if (!groups.has(key) && groups.size >= 60) continue;
          const item = groups.get(key) || [0, 0];
          item[0]++;
          for (let t = e.firstChild, n = 0; t && n < 30; t = t.nextSibling, n++)
            if (t.nodeType === 3) item[1] += t.length;
          groups.set(key, item);
        }
        const n = selector => root.querySelectorAll(selector).length;
        const scripts = performance.getEntriesByType('resource').some(r => r.initiatorType === 'script' && r.responseEnd > 0)
          || Array.from(document.scripts).some(s => !s.src && s.firstChild);
        const counts = ['months ' + n('.holiday-calendar-month'), 'cards ' + n('gt-leave-workflow-card,.leave-workflow-card,section:has(gt-leave-range)'),
          'ranges ' + n('gt-leave-range'), 'dates ' + n('.date,.holiday-date'), 'statuses ' + n('.leave-workflow-card-header-item-status'),
          'scripts loaded ' + (scripts ? 'yes' : 'no')];
        return '!' + counts.join(', ') + '\n' + Array.from(groups, ([k, v]) => k + ' x' + v[0] + ', ' + v[1] + ' characters').join('\n');
      };
      if (all.length > 20000) return shape();
      if (root.querySelector('input[type=password],form[action*="/auth/login"]')) return 'login';
      const visible = e => e.checkVisibility({opacityProperty:true, visibilityProperty:true});
      if (many(root, '[aria-busy=true],.loading,.spinner,progress').some(visible)) return shape();
      // Never assemble a page-sized string to check its length.
      function words(node, limit = 120, space = '') {
        if (!node) throw 0;
        const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
        let value = '', t;
        while (t = walker.nextNode()) {
          if (t.length > limit - value.length) throw 0;
          value += space + t.data;
        }
        return value.trim().replace(/\s+/g, ' ');
      }
      // The portal also lists holidays that need a separate application.
      function restricted(item) {
        const marked = /restricted|optional|(?:^|[^a-z])rh(?:[^a-z]|$)/i;
        if (marked.test(words(item, 2048, ' ')) || marked.test(item.className)) return true;
        if (many(item, '[class]').some(n => marked.test(n.getAttribute('class')))) return true;
        return many(item, 'button,a,[role=button],[role=link]').some(n =>
          /apply/i.test([words(n), n.title, n.getAttribute('aria-label'), n.getAttribute('href'), n.className].join(' ')));
      }
      function one(node, selector) {
        const nodes = many(node, selector);
        if (nodes.length !== 1) throw 0;
        return nodes[0];
      }
      function month(text) {
        const match = /^([A-Za-z]+) (\d{4})$/.exec(text);
        if (!match) throw 0;
        const names = 'January February March April May June July August September October November December'.split(' ');
        const m = names.findIndex(n => n === match[1] || n.slice(0, 3) === match[1]) + 1;
        if (!m || Number(match[2]) < 1900 || Number(match[2]) > 2200) throw 0;
        return match[2] + '-' + String(m).padStart(2, '0');
      }
      function date(m, d) {
        if (!/^\d{1,2}$/.test(d)) throw 0;
        const day = m + '-' + d.padStart(2, '0');
        if (new Date(day).toISOString().slice(0, 10) !== day) throw 0;
        return day;
      }
      function full(node) {
        const parts = /^(\d{1,2}) (.+)$/.exec(words(node));
        if (!parts) throw 0;
        return date(month(parts[2]), parts[1]);
      }
      try {
        const days = [], withdrawn = [];
        let isWhole = true;
        const more = many(root, '.load-more,.pagination .next,[rel=next]').some(n => !n.matches(':disabled,.disabled,[aria-disabled=true]'));
        if (location.pathname.endsWith('/holiday-calendar')) {
          if (more) throw 0;
          let items = 0;
          const months = many(root, '.holiday-calendar-month'), seen = new Set();
          if (!months.length || months.length > 24 || months.length !== many(root, '.month-title').length) throw 0;
          for (const block of months) {
            const m = month(words(one(block, '.month-title')));
            if (seen.has(m)) throw 0;
            seen.add(m);
            for (const item of many(block, '.month-holiday-list-item')) {
              items++;
              if (restricted(item)) continue;
              const d = date(m, words(one(item, '.holiday-date')));
              const name = words(one(item, item.querySelector('text-ellipsis') ? 'text-ellipsis' :
                item.querySelector('.text-ellipsis') ? '.text-ellipsis' : 'span.text-secondary'), 100);
              if (!name || days.length >= 200) throw 0;
              days.push([d, d, name, 'whole']);
            }
          }
          if (!items && !root.querySelector('.holiday-calendar-empty,.holiday-calendar-month .no-holidays')) throw 0;
          if (items !== many(root, '.holiday-date').length || items !== many(root, '.month-holiday-list-item').length) throw 0;
        } else {
          isWhole = !more && !many(root, 'button,a,[role=button]').some(n => !n.matches(':disabled,.disabled,[aria-disabled=true]')
            && /^(load more|show more|next( page)?)$/i.test(n.getAttribute('aria-label') || n.innerText?.trim()));
          const ranges = many(root, 'gt-leave-range'), status = '.leave-workflow-card-header-item-status';
          const cards = many(root, 'gt-leave-workflow-card,.leave-workflow-card');
          if (cards.length && cards.length !== ranges.length) throw 0;
          if (ranges.length > 200 || ranges.length !== many(root, status).length) throw 0;
          if (!ranges.length && !root.querySelector('.leave-workflow-empty,gt-leave-workflow-history .empty-state,.leave-workflow-history .no-records')) throw 0;
          const used = new Set();
          for (const range of ranges) {
            let card = range.parentElement;
            for (let depth = 0; depth < 6 && card && !card.querySelector(status); depth++) card = card.parentElement;
            if (!card || card === root || one(card, 'gt-leave-range') !== range) throw 0;
            const badge = one(card, status);
            if (used.has(badge)) throw 0;
            used.add(badge);
            const state = words(badge).toUpperCase();
            if (/^(PENDING|APPLIED|SUBMITTED|AWAITING APPROVAL)$/.test(state)) continue;
            const cancelled = /\b(REJECTED|CANCELLED|CANCELED|WITHDRAWN|LAPSED)\b/.test(state);
            if (!cancelled && state !== 'APPROVED' && state !== 'ACCEPTED') { isWhole = false; continue; }
            const dates = many(range, '.date').map(full);
            if (dates.length < 1 || dates.length > 2 || dates[0] > dates[dates.length-1]) throw 0;
            if (cancelled) {
              withdrawn.push([dates[0], dates[dates.length-1], 'Leave', 'whole']);
              continue;
            }
            const sessions = many(card, '.session,.leave-session,[class*="session"],.half-day');
            const hint = [words(range, 300), ...sessions.map(n => words(n))].join(' ');
            const first = /\b(first|1st)\s*(half|session)\b|\bsession\s*1\b|\bforenoon\b/i.test(hint);
            const second = /\b(second|2nd)\s*(half|session)\b|\bsession\s*2\b|\bafternoon\b/i.test(hint);
            if (first && second || (!first && !second && /half|0\.5|session/i.test(hint))) throw 0;
            if ((first || second) && dates[0] !== dates[dates.length-1]) throw 0;
            days.push([dates[0], dates[dates.length-1], 'Leave', first ? 'first' : second ? 'second' : 'whole']);
          }
        }
        return JSON.stringify({days, withdrawn, isWhole});
      } catch { return shape(); }
    })()
    """#

    private struct Rows: Decodable {
        let days, withdrawn: [[String]]
        let isWhole: Bool
    }

    struct PageRead {
        let days, withdrawn: [DayOff]
        let isWhole: Bool
    }

    /// A page load only means the shell arrived. Wait for the scripts to settle, and require a recognisable empty state.
    static func readPage(_ page: Page, in view: WKWebView, company: URL, patience: Duration = .seconds(12)) async throws -> PageRead {
        let end = ContinuousClock.now + patience
        let heading = page == .holidays ? "Holiday calendar" : "Leave history"
        var previous: String?, shape = heading + "\nPage did not finish loading."
        repeat {
            try Task.checkCancellation()
            guard let url = view.url, secure(url, for: company) != nil else { throw PortalProblem.unavailable }
            if url.path.hasPrefix(login) { throw PortalProblem.expired }
            guard url.scheme == "https", url.path == page.path else { throw PortalProblem.unavailable }
            let text = try await view.evaluateJavaScript(inspect, in: nil, contentWorld: .defaultClient) as? String ?? ""
            guard text.utf8.count <= 128000 else { throw PortalProblem.unavailable }
            if text == "login" { throw PortalProblem.expired }
            if text.hasPrefix("!") { shape = heading + "\n" + text.dropFirst() }
            if text.hasPrefix("{"), text == previous, !view.isLoading, view.url == url {
                guard let rows = try? JSONDecoder().decode(Rows.self, from: Data(text.utf8)),
                      rows.days.count + rows.withdrawn.count <= DayOff.limit else { throw PortalProblem.changed(shape) }
                func entry(_ row: [String]) throws -> DayOff {
                    guard row.count == 4, let first = Due(text: row[0]), let last = Due(text: row[1]),
                          let day = DayOff(first, through: last, title: page == .leave ? "Leave" : row[2], source: .greytHR,
                                           part: row[3] == "first" ? .first : row[3] == "second" ? .second : .whole, isLeave: page == .leave) else { throw PortalProblem.changed(shape) }
                    return day
                }
                return try PageRead(days: rows.days.map(entry), withdrawn: rows.withdrawn.map(entry), isWhole: rows.isWhole)
            }
            previous = text
            try await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(80))
        } while ContinuousClock.now < end
        throw PortalProblem.changed(shape)
    }
}
