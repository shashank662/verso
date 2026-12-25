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
    let days: [DayOff]
    let session: [String: String]
}

enum PortalProblem: Error {
    case expired, cancelled, unavailable, changed(String)
}

@MainActor final class GreyHR: NSObject, DayOffSource, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    nonisolated private static let login = "/uas/portal/auth/login", portal = "/v3/portal/ess/"
    enum Page: String, CaseIterable {
        case holidays = "leave/holiday-calendar", leave = "leave/leave-workflow/history"
        var path: String { GreyHR.portal + rawValue }
    }

    func address(_ input: String) -> URL? {
        guard input.utf8.count <= 100, input.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = text.wholeMatch(of: /https:\/\/([a-z0-9-]+)\.greythr\.com\/?/).map { String($0.1) } ?? text
        guard name.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/) != nil else { return nil }
        return URL(string: "https://\(name).greythr.com")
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
            guard domain == host || domain == "greythr.com" else { continue }
            guard cookie.name.utf8.count + cookie.value.utf8.count + cookie.path.utf8.count <= 8192, kept.count < 64 else { throw PortalProblem.unavailable }
            kept.append(Cookie(name: cookie.name, value: cookie.value, path: cookie.path, expires: cookie.expiresDate, httpOnly: cookie.isHTTPOnly))
        }
        guard !kept.isEmpty else { throw PortalProblem.expired }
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

    private var windows = [NSWindow]()
    private var web: WKWebView?
    private var company: URL?
    private var problem: PortalProblem?
    private var loaded = false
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

    private func visit(_ company: URL, _ session: [String: String]?) async throws -> DayOffReport {
        let saved: [String: String]
        if let session { saved = session }
        else {
            limit(300)
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let login = show(configuration)
            login.load(URLRequest(url: company.appending(path: Self.login)))
            while !windows.contains(where: { window in
                guard let url = (window.contentView as? WKWebView)?.url else { return false }
                return sameHost(url) && url.path.hasPrefix(Self.portal)
            }) {
                if let problem { throw problem }
                try await Task.sleep(for: .milliseconds(300))
            }
            limit(15)
            saved = try Self.session(await configuration.websiteDataStore.httpCookieStore.allCookies(), for: company)
            try Task.checkCancellation()
            closeWindows()
        }

        limit(15)
        let configuration = try await Self.restricted(to: company)
        for cookie in try Self.cookies(saved, for: company) {
            try Task.checkCancellation()
            await configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        }
        try Task.checkCancellation()
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 850, height: 700), configuration: configuration)
        web = view
        view.navigationDelegate = self
        var days = [DayOff]()
        for page in Page.allCases {
            limit(25)
            expected = page
            loaded = false
            view.load(URLRequest(url: company.appending(path: page.path), timeoutInterval: 18))
            while !loaded {
                if let problem { throw problem }
                try await Task.sleep(for: .milliseconds(200))
            }
            days += try await Self.readPage(page, in: view, company: company)
            try Task.checkCancellation()
            if let problem { throw problem }
        }
        let cookies = await configuration.websiteDataStore.httpCookieStore.allCookies()
        if let problem { throw problem }
        return try DayOffReport(days: days, session: Self.session(cookies, for: company))
    }

    /// Navigation delegates don't see images, scripts, fetch or XHR. The content rules apply before those requests leave WebKit.
    static func restricted(to company: URL) async throws -> WKWebViewConfiguration {
        guard let host = company.host(), host.wholeMatch(of: /[a-z0-9.-]+/) != nil else { throw PortalProblem.unavailable }
        let pattern = "^https://" + host.replacingOccurrences(of: ".", with: "[.]") + "/"
        let rules = #"""
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"\#(pattern)"},"action":{"type":"ignore-previous-rules"}}]
        """#
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "VersoDaysOff", encodedContentRuleList: rules)
        guard let list else { throw PortalProblem.unavailable }
        configuration.userContentController.add(list)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        return configuration
    }

    private func sameHost(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == company?.host() && url.user == nil && url.password == nil && url.port == nil
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, answer != nil else { return .cancel }
        if view !== web { return url.scheme == "https" || url.absoluteString == "about:blank" ? .allow : .cancel }
        guard sameHost(url), action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET",
              expected?.path == url.path else {
            if action.targetFrame?.isMainFrame == true { problem = sameHost(url) && url.path.hasPrefix(Self.login) ? .expired : .unavailable }
            return .cancel
        }
        return .allow
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { if view === web { loaded = true } }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if view === web && problem == nil { problem = .unavailable }
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if view === web && problem == nil { problem = .unavailable }
    }

    private func show(_ configuration: WKWebViewConfiguration) -> WKWebView {
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 620, height: 620), configuration: configuration)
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

extension GreyHR {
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
        return '!' + Array.from(groups, ([k, v]) => k + ' x' + v[0] + ', ' + v[1] + ' characters').join('\n');
      };
      if (all.length > 20000) return shape();
      if (root.querySelector('input[type=password],form[action*="/auth/login"]')) return 'login';
      if (root.querySelector('[aria-busy=true],.loading,.spinner,progress,.load-more,.pagination .next:not(.disabled),[rel=next]')) return shape();
      // Never assemble a page-sized string to check its length.
      function words(node, limit = 120) {
        if (!node) throw 0;
        const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
        let value = '', t;
        while (t = walker.nextNode()) {
          if (t.length > limit - value.length) throw 0;
          value += t.data;
        }
        return value.trim().replace(/\s+/g, ' ');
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
        const days = [];
        if (location.pathname.endsWith('/holiday-calendar')) {
          const months = many(root, '.holiday-calendar-month'), seen = new Set();
          if (!months.length || months.length > 24 || months.length !== many(root, '.month-title').length) throw 0;
          for (const block of months) {
            const m = month(words(one(block, '.month-title')));
            if (seen.has(m)) throw 0;
            seen.add(m);
            for (const item of many(block, '.month-holiday-list-item')) {
              const d = date(m, words(one(item, '.holiday-date')));
              const name = words(one(item, item.querySelector('text-ellipsis') ? 'text-ellipsis' :
                item.querySelector('.text-ellipsis') ? '.text-ellipsis' : 'span.text-secondary'), 100);
              if (!name || days.length >= 200) throw 0;
              days.push([d, d, name, 'whole']);
            }
          }
          if (!days.length && !root.querySelector('.holiday-calendar-empty,.holiday-calendar-month .no-holidays')) throw 0;
          if (days.length !== many(root, '.holiday-date').length || days.length !== many(root, '.month-holiday-list-item').length) throw 0;
        } else {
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
            const state = words(badge).toUpperCase(), dates = many(range, '.date').map(full);
            if (dates.length < 1 || dates.length > 2 || dates[0] > dates[dates.length-1]) throw 0;
            if (/REJECT|CANCEL|WITHDRAW|LAPSE/.test(state) || /^(PENDING|APPLIED|SUBMITTED|AWAITING APPROVAL)$/.test(state)) continue;
            if (state !== 'APPROVED') throw 0;
            const sessions = many(card, '.session,.leave-session,[class*="session"],.half-day');
            const hint = [words(range, 300), ...sessions.map(n => words(n))].join(' ');
            const first = /\b(first|1st)\s*(half|session)\b|\bsession\s*1\b|\bforenoon\b/i.test(hint);
            const second = /\b(second|2nd)\s*(half|session)\b|\bsession\s*2\b|\bafternoon\b/i.test(hint);
            if (first && second || (!first && !second && /half|0\.5|session/i.test(hint))) throw 0;
            if ((first || second) && dates[0] !== dates[dates.length-1]) throw 0;
            days.push([dates[0], dates[dates.length-1], 'Leave', first ? 'first' : second ? 'second' : 'whole']);
          }
        }
        return JSON.stringify(days);
      } catch { return shape(); }
    })()
    """#

    /// A page load only means the shell arrived. Wait for the scripts to settle, and require a recognisable empty state.
    static func readPage(_ page: Page, in view: WKWebView, company: URL, patience: Duration = .seconds(12)) async throws -> [DayOff] {
        let end = ContinuousClock.now + patience
        var previous: String?, shape = ""
        repeat {
            try Task.checkCancellation()
            guard let url = view.url, url.scheme == "https", url.host() == company.host(), url.port == nil else { throw PortalProblem.unavailable }
            if url.path.hasPrefix(login) { throw PortalProblem.expired }
            guard url.path == page.path else { throw PortalProblem.unavailable }
            let text = try await view.evaluateJavaScript(inspect, in: nil, contentWorld: .defaultClient) as? String ?? ""
            guard text.utf8.count <= 128000 else { throw PortalProblem.unavailable }
            if text == "login" { throw PortalProblem.expired }
            if text.hasPrefix("!") { shape = String(text.dropFirst()) }
            if text.hasPrefix("["), text == previous, !view.isLoading, view.url == url {
                guard let rows = try? JSONDecoder().decode([[String]].self, from: Data(text.utf8)), rows.count <= DayOff.limit else { throw PortalProblem.changed(shape) }
                return try rows.map { row in
                    guard row.count == 4, let first = Due(text: row[0]), let last = Due(text: row[1]),
                          let day = DayOff(first, through: last, title: page == .leave ? "Leave" : row[2], source: .greytHR,
                                           part: row[3] == "first" ? .first : row[3] == "second" ? .second : .whole) else { throw PortalProblem.changed(shape) }
                    return day
                }
            }
            previous = text
            try await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(80))
        } while ContinuousClock.now < end
        throw PortalProblem.changed(shape)
    }
}
