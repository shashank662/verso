import CommonCrypto
import CryptoKit
import Foundation
import Synchronization
import zlib

/// Something for the user's iPhone, in words.
public struct PhoneMessage: Hashable, Sendable {
    public var title: String
    public var text: String
    /// Only web addresses are passed on. A file or an app on this Mac means nothing to the phone.
    public var link: String?
    /// When it happened, which can be a while ago.
    public var date: Date

    public init(title: String, text: String = "", link: String? = nil, date: Date = .now) {
        (self.title, self.text, self.link, self.date) = (title, text, link, date)
    }
}

/// What it takes to reach the user's iPhone through the app Pushover.
public struct PhoneAccess: Hashable, Sendable {
    /// Whose phone.
    public let user: String
    /// Which app is calling.
    public let token: String
    /// 256 bits, as 64 hex digits. Only this Mac and the phone know them.
    public let key: String

    /// nil when this can't be right. Spaces and line breaks that came along when it was copied don't matter.
    public init?(user: String, token: String, key: String) {
        guard let user = Self.code(user), let token = Self.code(token), let key = Self.key(key) else { return nil }
        (self.user, self.token, self.key) = (user, token, key)
    }

    /// The user key and the API token: 30 letters and digits.
    public static func code(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.utf8.count == 30 && code.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) } ? code : nil
    }

    static func key(_ text: String) -> String? {
        let key = text.filter { !$0.isWhitespace }.lowercased()
        return key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } ? key : nil
    }

    public static func newKey() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } }

    var bytes: [UInt8] {
        let digits = Array(key.utf8).map { $0 < 58 ? $0 - 48 : $0 - 87 }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
    }
}

/// Locks a text so that only the phone can read it, the way Pushover describes it under "End-to-End Encryption" on
/// https://pushover.net/api
enum Seal {
    /// nil when a step fails. Then nothing is sent, least of all the text as it is.
    static func close(_ text: String, key: [UInt8]) -> String? {
        let iv = SymmetricKey(size: .bits128).withUnsafeBytes { Array($0) }
        guard let packed = gzip(Array(text.utf8)), let locked = encrypt(packed, key: key, iv: iv) else { return nil }
        let proof = HMAC<SHA256>.authenticationCode(for: iv + locked, using: SymmetricKey(data: key))
        return Data(iv + locked + Array(proof)).base64EncodedString()
    }

    private static func gzip(_ data: [UInt8]) -> [UInt8]? {
        // It keeps a pointer to itself, so it needs a fixed place in memory.
        let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        stream.initialize(to: z_stream())
        defer { stream.deinitialize(count: 1); stream.deallocate() }
        // 16 on top of the window size asks for the gzip format.
        guard deflateInit2_(stream, Z_BEST_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(stream) }
        var input = data, output = [UInt8](repeating: 0, count: Int(deflateBound(stream, uLong(data.count))))
        let status = input.withUnsafeMutableBufferPointer { from in
            output.withUnsafeMutableBufferPointer { to in
                (stream.pointee.next_in, stream.pointee.avail_in) = (from.baseAddress, uInt(from.count))
                (stream.pointee.next_out, stream.pointee.avail_out) = (to.baseAddress, uInt(to.count))
                return deflate(stream, Z_FINISH)
            }
        }
        return status == Z_STREAM_END ? Array(output.prefix(Int(stream.pointee.total_out))) : nil
    }

    /// AES-256 in CBC mode, with PKCS7 padding.
    private static func encrypt(_ data: [UInt8], key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else { return nil }
        let room = data.count + kCCBlockSizeAES128
        var output = [UInt8](repeating: 0, count: room), count = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, iv, data, data.count, &output, room, &count)
        return status == kCCSuccess ? Array(output.prefix(count)) : nil
    }
}

public enum PhoneOutcome: Hashable, Sendable {
    /// Pushover has it and passes it on.
    case delivered
    /// Pushover doesn't want it, however often it is sent.
    case refused(String)
    /// It can be tried again later. It may have arrived all the same, unless it never left this Mac.
    case failed(String, mayHaveArrived: Bool)
}

/// The way to the user's iPhone. Tests have one that leads nowhere.
public protocol PhoneLine: Sendable {
    func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome
}

/// Hands messages to Pushover, which shows them on the iPhone. macOS can't pass on what an app on the Mac has to say.
///
/// Pushover learns whom a message is for and when it happened. What it says is locked with a key that only this Mac and the
/// phone have, and there is no way in here to send it without.
public final class Pushover: PhoneLine {
    public static let address = "https://api.pushover.net/1/messages.json"

    /// Keeps an eye on one request.
    private final class Trip: NSObject, URLSessionTaskDelegate, Sendable {
        /// Whether any of it has left this Mac. What never left can't have arrived either, however the attempt ended.
        let hasLeft = Mutex(false)
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytes: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) { hasLeft.withLock { $0 = true } }
        // The access must not follow to another address.
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private let address: String
    private let session: URLSession
    private let seal: @Sendable (_ text: String, _ key: [UInt8]) -> String?

    public convenience init() { self.init(address: Self.address) }

    init(address: String, silence: TimeInterval = Fetcher.silence, total: TimeInterval = 40, seal: @escaping @Sendable (_ text: String, _ key: [UInt8]) -> String? = { Seal.close($0, key: $1) }) {
        (self.address, self.seal) = (address, seal)
        let config = URLSessionConfiguration.ephemeral
        (config.urlCache, config.httpCookieStorage, config.httpShouldSetCookies) = (nil, nil, false)
        (config.timeoutIntervalForRequest, config.timeoutIntervalForResource) = (silence, total)
        // The app as a whole may talk to old servers, because somebody may want to watch one. This is not one of them.
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    /// Pushover counts letters and doesn't say whether before or after they are locked. So it has to fit either way.
    private func fits(_ sealed: String, _ text: String, _ limit: Int) -> Bool { max(sealed.utf8.count, text.unicodeScalars.count) <= limit }

    /// As much of the text as fits.
    private func locked(_ text: String, _ key: [UInt8], limit: Int) -> String? {
        var text = WatchJudge.clip(text, to: limit)
        while !text.isEmpty, let sealed = seal(text, key) {
            if fits(sealed, text, limit) { return sealed }
            guard text != "…" else { return nil }
            // A single letter can be endless, with hundreds of marks on it.
            text = text.count > 1 ? WatchJudge.clip(text, to: text.count * 9 / 10) : "…"
        }
        return nil
    }

    /// nil when there is nothing to say, or when any part of it could not be locked.
    func request(_ message: PhoneMessage, with access: PhoneAccess) -> URLRequest? {
        guard let url = URL(string: address) else { return nil }
        let key = access.bytes, title = message.title.trimmingCharacters(in: .whitespacesAndNewlines), text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // It has to have a text. If need be the title takes its place, and then Pushover puts the name of the app above it.
        guard let sealed = locked(text.isEmpty ? title : text, key, limit: 1024) else { return nil }
        var fields = [("token", access.token), ("user", access.user), ("encrypted", "1"), ("message", sealed)]
        if !text.isEmpty, !title.isEmpty {
            guard let sealed = locked(title, key, limit: 250) else { return nil }
            fields.append(("title", sealed))
        }
        if let link = message.link.flatMap(Fetcher.webLink)?.absoluteString {
            guard let sealed = seal(link, key) else { return nil }
            // Half an address leads nowhere, so one that is too long is left out.
            if fits(sealed, link, 512) { fields.append(("url", sealed)) }
        }
        fields.append(("timestamp", String(Int(max(0, min(message.date, .now).timeIntervalSince1970)))))

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(Fetcher.agent, forHTTPHeaderField: "User-Agent")
        // Otherwise macOS adds the languages and the region of this Mac.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        request.httpBody = Data(fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&").utf8)
        return request
    }

    public func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
        guard let request = request(message, with: access) else { return .refused("It couldn’t be encrypted, so it wasn’t sent.") }
        let trip = Trip()
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: trip)
            let limit = 64 * 1024
            func tooLong() -> PhoneOutcome {
                bytes.task.cancel()
                return .failed("Pushover’s answer was too long to read.", mayHaveArrived: true)
            }
            guard response.expectedContentLength <= limit else { return tooLong() }
            var body = Data()
            for try await byte in bytes {
                guard body.count < limit else { return tooLong() }
                body.append(byte)
            }
            return Self.outcome((response as? HTTPURLResponse)?.statusCode ?? 0, body, hiding: access)
        } catch { return Self.outcome(error, hasLeft: trip.hasLeft.withLock { $0 }, silence: session.configuration.timeoutIntervalForRequest) }
    }

    /// What an answer means. After a 4xx the same again makes no sense. Everything that is not a clear answer is a bad moment.
    static func outcome(_ status: Int, _ body: Data, hiding access: PhoneAccess) -> PhoneOutcome {
        let answer = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        switch status {
        case 200 where answer?["status"] as? Int == 1: return .delivered
        // These two say that nobody has looked at it yet.
        case 408, 503: return .failed("Pushover isn’t working right now (\(status)).", mayHaveArrived: false)
        case 429: return .refused("This month’s messages are used up. Pushover counts from zero again on the 1st.")
        case 200 where answer?["status"] != nil, 400..<500:
            // Without the codes first, or half of one could be left at the end.
            let reasons = (answer?["errors"] as? [String] ?? []).prefix(3).map { WatchJudge.clip(AssistantTools.redacted(hide(access, in: $0)), to: 120) }.joined(separator: ", ")
            return .refused(reasons.isEmpty ? "Pushover turned it down (\(status))." : "Pushover says: \(reasons).")
        default: return .failed("Pushover isn’t working right now (\(status)).", mayHaveArrived: true)
        }
    }

    /// Should Pushover ever repeat what it was given, that is not for a window: not whole and not in part, not in other letters and
    /// not percent-encoded either.
    private static func hide(_ access: PhoneAccess, in text: String) -> String {
        let codes = [access.token, access.user, access.key].map { $0.lowercased() }
        return text.replacing(/[A-Za-z0-9%]{6,}/) { run in
            var word = run.output.lowercased()
            // “%61” is an “a”. “%2561” becomes one the second time.
            while case let plain = word.replacing(/%([0-9a-f]{2})/, with: { String(UnicodeScalar(UInt8($0.output.1, radix: 16) ?? 0)).lowercased() }), plain != word { word = plain }
            let letters = Array(word)
            // Six in a row are no accident.
            let isCode = letters.indices.dropLast(5).contains { i in codes.contains { $0.contains(String(letters[i..<i + 6])) } }
            return isCode ? "…" : String(run.output)
        }
    }

    static func outcome(_ error: any Error, hasLeft: Bool, silence: TimeInterval = Fetcher.silence) -> PhoneOutcome {
        let reason = switch Fetcher.explain(error, silence: silence) { case .offline: "This Mac is offline"; case .failed(let why): why }
        return .failed(reason.hasSuffix(".") ? reason : reason + ".", mayHaveArrived: hasLeft)
    }
}

/// The access to the phone, as far as the Keychain knows it.
public enum PhoneKeys: Hashable, Sendable {
    case ready(PhoneAccess), missing
    /// The Keychain can't say right now.
    case notNow
}

/// It lives next to the headers of the watches. Those are numbered from 1, which leaves 0 for this.
extension Secrets {
    public var phone: PhoneKeys {
        guard let saved = headers(for: SecretNumber.phone, at: Pushover.address) else { return .notNow }
        return PhoneAccess(user: saved["user"] ?? "", token: saved["token"] ?? "", key: saved["key"] ?? "").map(PhoneKeys.ready) ?? .missing
    }

    /// nil forgets it. Returns false when that didn't work.
    @discardableResult public func setPhone(_ access: PhoneAccess?) -> Bool {
        set(access.map { ["user": $0.user, "token": $0.token, "key": $0.key] } ?? [:], for: SecretNumber.phone, at: Pushover.address)
    }
}
