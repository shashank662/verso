import Foundation

public struct FetchReply: Sendable {
    public var status: Int
    public var body: Data
    public var etag: String?
    public var retryAfter: TimeInterval?
    /// How the server says the text is encoded, such as "iso-8859-1".
    var charset: String?
    /// What time it was on the server.
    var date: Date?
    var rateLimited = false

    /// The body as text. UTF-8, unless the server says otherwise and that fits.
    var text: String {
        if let charset, case let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString), encoding != kCFStringEncodingInvalidId,
           let text = String(data: body, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) { return text }
        return String(decoding: body, as: UTF8.self)
    }
}

public enum FetchFailure: Error, Hashable, Sendable {
    case offline
    case failed(String)
    static let tooLarge = FetchFailure.failed("The response is larger than \(Fetcher.maxBytes / Fetcher.megabyte) MB")
}

/// A request with a size limit. No cookies, no cache on disk, nothing kept between requests.
public final class Fetcher: NSObject, Sendable {
    static let megabyte = 1024 * 1024
    public static let maxBytes = 5 * megabyte
    static let silence: TimeInterval = 20
    static let agent = "Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 (KHTML, like Gecko)"

    // A session keeps its delegate until invalidation. The delegate owns only the requests,
    // so the last owner can release this fetcher even if a callback is still finishing.
    private let delegate = FetchDelegate()
    private let session: URLSession

    public override convenience init() { self.init(silence: Self.silence, total: 45) }

    /// Gives up after `silence` seconds without hearing anything, or when the whole thing takes longer than `total`.
    init(silence: TimeInterval, total: TimeInterval, protocols: [AnyClass]? = nil) {
        let config = URLSessionConfiguration.ephemeral
        if let protocols { config.protocolClasses = protocols }
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = silence
        config.timeoutIntervalForResource = total
        config.httpMaximumConnectionsPerHost = 2
        config.waitsForConnectivity = false
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
        super.init()
    }

    deinit { session.finishTasksAndInvalidate() }

    public func get(_ address: String, headers: [String: String] = [:], etag: String? = nil) async throws -> FetchReply {
        try await send(address, headers: headers, etag: etag)
    }

    /// With `cutsShort`, a response that is too large is cut off instead of failing. For when it only matters that there is one.
    func send(_ address: String, headers: [String: String], etag: String? = nil, cutsShort: Bool = false, post: Data? = nil, redirects: Bool = true) async throws -> FetchReply {
        guard let url = Self.webURL(address) else { throw FetchFailure.failed("“\(AssistantTools.redacted(address))” isn’t a web address") }
        var request = URLRequest(url: url)
        if let post { request.httpMethod = "POST"; request.httpBody = post }
        request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let task = session.dataTask(with: request)
        task.priority = URLSessionTask.lowPriority
        return try await delegate.send(task, cutsShort: cutsShort, redirects: redirects)
    }

    /// Accepts "example.com" as well as full addresses. Only http and https.
    public static func webURL(_ address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// A link someone else supplied must lead to a web page. Count the encoded address too.
    public static let linkLimit = 2048
    public static func webLink(_ address: String) -> URL? {
        guard address.utf8.count <= linkLimit, let url = URL(string: address),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false, url.user == nil, url.password == nil, url.absoluteString.utf8.count <= linkLimit else { return nil }
        return url
    }

    static func server(of address: String) -> String? { server(webURL(address)) }
    public static func isSameServer(_ a: String, _ b: String) -> Bool { server(of: a) != nil && server(of: a) == server(of: b) }

    /// "https://example.com:443". A different port is a different server.
    fileprivate static func server(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return nil }
        return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }

    static let longestWait: TimeInterval = 86400

    /// Seconds or a date. Never more than a day, or one careless answer would silence a watch for good.
    static func wait(_ header: String, now: Date = .now) -> TimeInterval? {
        let text = header.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(text) { return seconds.isFinite && seconds >= 0 ? min(seconds, longestWait) : nil }
        return date(text).map { min(max($0.timeIntervalSince(now), 0), longestWait) }
    }

    /// The way dates are written in headers.
    static func date(_ header: String) -> Date? {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), .gmt, "EEE, dd MMM yyyy HH:mm:ss 'GMT'")
        return format.date(from: header.trimmingCharacters(in: .whitespaces))
    }

    static func explain(_ error: any Error, silence: TimeInterval = silence) -> FetchFailure {
        let code = (error as? URLError)?.code
        switch code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive: return .offline
        case .timedOut: return .failed("It took longer than \(WatchJudge.wait(silence)) to answer")
        case .cannotFindHost, .dnsLookupFailed: return .failed("The address couldn’t be found")
        case .cannotConnectToHost: return .failed("The server refused the connection")
        case .networkConnectionLost: return .failed("The connection dropped")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .secureConnectionFailed:
            return .failed("The secure connection failed")
        default: return .failed(AssistantTools.redacted(error.localizedDescription))
        }
    }
}

private final class FetchDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Pending {
        var body = Data()
        var response: HTTPURLResponse?
        var tooLarge = false
        /// What to do with a response over the limit: hand over the beginning, or treat it as a failure.
        var cutsShort: Bool, redirects: Bool
        var continuation: CheckedContinuation<FetchReply, any Error>
    }

    // Guarded by `lock`: delegate calls arrive on the session's queue, `send` runs anywhere.
    private var pending: [Int: Pending] = [:]
    private let lock = NSLock()

    func send(_ task: URLSessionDataTask, cutsShort: Bool, redirects: Bool) async throws -> FetchReply {
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { pending[task.taskIdentifier] = Pending(cutsShort: cutsShort, redirects: redirects, continuation: continuation) }
                task.resume()
                // Called off before there was anything to call off.
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            if lock.withLock({ pending[task.taskIdentifier] != nil }) { task.cancel() }
        }
    }

    // Header values such as tokens must not follow a redirect to another server.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard lock.withLock({ pending[task.taskIdentifier]?.redirects == true }),
              let original = task.originalRequest, let server = Fetcher.server(original.url) else { return completionHandler(nil) }
        // URLSession drops Authorization even when a server only adds a trailing slash.
        let same = server == Fetcher.server(request.url)
        var next = request
        for (name, value) in original.allHTTPHeaderFields ?? [:] { next.setValue(same ? value : nil, forHTTPHeaderField: name) }
        if !same { next.setValue(Fetcher.agent, forHTTPHeaderField: "User-Agent") }
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let tooLarge = response.expectedContentLength > Int64(Fetcher.maxBytes)
        lock.withLock {
            pending[dataTask.taskIdentifier]?.response = response as? HTTPURLResponse
            pending[dataTask.taskIdentifier]?.tooLarge = tooLarge
        }
        completionHandler(tooLarge ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let tooLarge = lock.withLock {
            guard var entry = pending[dataTask.taskIdentifier] else { return false }
            pending[dataTask.taskIdentifier] = nil    // avoids copying the buffer on every append
            entry.body.append(data)
            entry.tooLarge = entry.body.count > Fetcher.maxBytes
            pending[dataTask.taskIdentifier] = entry
            return entry.tooLarge
        }
        if tooLarge { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let entry = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        if entry.tooLarge, !entry.cutsShort { return entry.continuation.resume(throwing: FetchFailure.tooLarge) }
        if let error, !entry.tooLarge { return entry.continuation.resume(throwing: Fetcher.explain(error, silence: session.configuration.timeoutIntervalForRequest)) }
        guard let response = entry.response else { return entry.continuation.resume(throwing: FetchFailure.failed("No response")) }
        entry.continuation.resume(returning: FetchReply(
            status: response.statusCode, body: entry.body, etag: response.value(forHTTPHeaderField: "ETag"),
            retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap { Fetcher.wait($0) }, charset: response.textEncodingName,
            date: response.value(forHTTPHeaderField: "Date").flatMap(Fetcher.date), rateLimited: response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"))
    }
}
