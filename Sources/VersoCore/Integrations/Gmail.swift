import Foundation
import Network

/// Gmail, the way mail programs talk to it. Only ever read.
///
/// They speak IMAP (RFC 3501), and Google has added a few words of its own:
/// https://developers.google.com/workspace/gmail/imap/imap-extensions
///
/// Every look is one short conversation on a connection of its own. EXAMINE opens the inbox in a way that can't change anything
/// in it, and PEEK keeps what is fetched from counting as read.
public struct Gmail: MailLine {
    private let host: String, port: UInt16, isSecure: Bool, silence: Double, total: Double

    public init() { self.init(host: "imap.gmail.com", port: 993, isSecure: true) }

    /// Gives up after `silence` seconds without hearing anything, or when the whole thing takes longer than `total`.
    init(host: String, port: UInt16, isSecure: Bool, silence: Double = 20, total: Double = 45) {
        (self.host, self.port, self.isSecure, self.silence, self.total) = (host, port, isSecure, silence, total)
    }

    public func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook {
        guard let address = Self.quoted(address.trimmingCharacters(in: CharacterSet(charactersIn: " "))) else {
            throw .refused("Please check the address. It has to be the whole one, like name@gmail.com.")
        }
        // Google shows it in groups of four, and what is copied from a web page can have other spaces in it than the usual one.
        guard let password = Self.quoted(password.filter { $0.unicodeScalars.first?.properties.generalCategory != .spaceSeparator }) else {
            throw .refused("Please copy the app password once more. It is 16 letters and nothing else.")
        }
        let wire = Wire(host, port, isSecure: isSecure, silence: silence, total: total)
        let outcome: Result<MailLook, MailTrouble> = await withTaskCancellationHandler {
            wire.open()
            do throws(MailTrouble) { return .success(try await Self.converse(wire, "LOGIN \(address) \(password)", picks, known)) } catch { return .failure(error) }
        } onCancel: { wire.hangUp() }
        if case .failure = outcome { wire.hangUp() }
        return try outcome.get()
    }

    /// The way a text is handed over, or nil when it can't be right. A line break in it would begin a command of its own.
    private static func quoted(_ text: String) -> String? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
        return "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
    }

    // MARK: The conversation

    private static func converse(_ wire: Wire, _ login: String, _ picks: MailPicks, _ known: Set<String>?) async throws(MailTrouble) -> MailLook {
        var talk = IMAPTalk(wire: wire)
        try await talk.begin()
        _ = try await talk.ask(login, otherwise: refusal)
        // A mail may arrive between opening and searching. Its number must not move the next look past it.
        let opening = try await order(talk.ask("EXAMINE INBOX"))
        var uids = Set<UInt32>()
        for question in questions(picks) {
            for answer in try await talk.ask("UID SEARCH CHARSET UTF-8 X-GM-RAW {\(question.utf8.count)}", then: question) { uids.formUnion(answer.numbers) }
        }
        // Whatever comes in gets a higher number than everything before it. If there are more than these, older ones move up once
        // some have been read, and are not known then either. Their UIDs tell them apart from new ones.
        let latest = Array(uids.sorted(by: >).prefix(200))
        let found = try await talk.fetch("X-GM-MSGID X-GM-THRID INTERNALDATE", of: latest)
        var seen = Set<String>()
        let all: [(uid: UInt32, mail: Mail)] = latest.compactMap { uid in
            guard let items = found[uid], let id = number(items["X-GM-MSGID"]), let thread = number(items["X-GM-THRID"]),
                  let date = items["INTERNALDATE"].flatMap({ dates.date(from: String(decoding: $0, as: UTF8.self)) }), seen.insert(id).inserted else { return nil }
            return (uid, Mail(id: id, thread: thread, sender: "", subject: "", date: date))
        }
        let new = known.map { known in all.filter { !known.contains($0.mail.id) }.prefix(50) } ?? all.prefix(1)
        let headers = try await talk.fetch("BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)]", of: new.map(\.uid))
        talk.end()
        let mails = new.compactMap { uid, mail in
            headers[uid]?["BODY"].map { header in
                var mail = mail
                (mail.sender, mail.subject) = Letterhead.read(header)
                return mail
            }
        }
        // What has gone since the first question, or can't be had right now, isn't there. If it comes back, it is news then.
        let missing = Set(new.map(\.mail.id)).subtracting(mails.map(\.id))
        let present = all.filter { !missing.contains($0.mail.id) }
        var look = MailLook(ids: present.map(\.mail.id), mails: mails)
        look.uids = Dictionary(uniqueKeysWithValues: present.map { ($0.mail.id, $0.uid) })
        // For that, the next look mustn't take it for one that was there before.
        let unread = Set(latest).subtracting(present.map(\.uid)).min() ?? .max
        look.order = opening.map { MailOrder(validity: $0.validity, next: min($0.next, unread)) }
        return look
    }

    /// Only the two response codes together tell us anything. A guess here could hide new mail.
    private static func order(_ answers: [Answer]) -> MailOrder? {
        var validity: UInt32?, next: UInt32?
        for answer in answers where answer.kind == "OK" && !answer.isNumbered {
            let text = String(decoding: answer.rest.prefix(32), as: UTF8.self).uppercased()
            guard let code = text.prefixMatch(of: /\[(UIDVALIDITY|UIDNEXT) ([1-9][0-9]{0,9})\](?: |$)/), let number = UInt32(code.2) else { continue }
            if code.1 == "UIDVALIDITY" {
                guard validity == nil else { return nil }
                validity = number
            } else {
                guard next == nil else { return nil }
                next = number
            }
        }
        guard let validity, let next else { return nil }
        return MailOrder(validity: validity, next: next)
    }

    /// What to search for, in the words of Gmail's own search field. The second question is about people whose mail always counts.
    static func questions(_ picks: MailPicks) -> [String] {
        let unread = "in:inbox is:unread newer_than:7d", people = picks.people.map(plain).filter { !$0.isEmpty }
        let main = unread + " -category:promotions -category:social -category:updates -category:forums" + (picks.isAll ? "" : " is:important")
        return people.isEmpty ? [main] : [main, "\(unread) {\(people.map { "from:\"\($0)\"" }.joined(separator: " "))}"]
    }

    /// What is left of a name once nothing in it can end the quotes around it or mean something of its own. Empty when that is
    /// nothing to search for.
    static func plain(_ name: String) -> String {
        var kept = String.UnicodeScalarView()
        for letter in name.unicodeScalars {
            switch letter.properties.generalCategory {
            // Can't be seen. Two of them hold letters together in some languages, the others came along when it was copied.
            case .format: if letter == "\u{200C}" || letter == "\u{200D}" { kept.append(letter) }
            case .control, .lineSeparator, .paragraphSeparator, .openPunctuation, .closePunctuation: kept.append(" ")
            default: kept.append("\\<>".unicodeScalars.contains(letter) || letter.properties.isQuotationMark && letter != "'" && letter != "’" ? " " : letter)
            }
        }
        let words = String(kept).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.contains { $0.isLetter || $0.isNumber } ? words : ""
    }

    /// Google counts in 64 bits.
    private static func number(_ digits: [UInt8]?) -> String? { digits.flatMap { UInt64(String(decoding: $0, as: UTF8.self)) }.map { String($0) } }

    /// "17-Jul-1996 02:44:25 -0700"
    private static let dates: DateFormatter = {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), .gmt, "dd-MMM-yyyy HH:mm:ss Z")
        return format
    }()

    // MARK: What can go wrong

    static let garbled = MailTrouble.failed("It didn’t answer the way Gmail does")
    static let busy = MailTrouble.failed("Gmail isn’t working right now")

    /// Whether any of these words come up, however they are written.
    static func said(_ words: String..., in answers: [Answer]) -> Bool {
        answers.contains { answer in
            let text = String(decoding: answer.rest, as: UTF8.self).lowercased()
            return words.contains { text.contains($0) }
        }
    }

    /// Why Google doesn't let Verso in. Its own words are only looked at and never passed on, because the address can be in them.
    static func refusal(_ answers: [Answer]) -> MailTrouble? {
        // These pass by themselves. To say that the password is wrong would send somebody off to make a new one for nothing.
        if said("too many simultaneous connections", "[unavailable", "[overquota", "bandwidth limits", "system error", "temporar", in: answers) { return .failed("Gmail isn’t letting anybody in right now") }
        if said("application-specific password required", in: answers) { return .refused("Google wants an app password here, not your usual one.") }
        if said("not enabled for imap", "imap access is disabled", in: answers) { return .refused("IMAP is switched off for this account. If it is one from work, ask whoever looks after it.") }
        if said("[webalert", "web login required", "log in via your web browser", in: answers) { return .refused("Google wants you to sign in to this account in your browser once.") }
        return .refused("Gmail doesn’t accept this app password. Changing your Google password ends all of them, so make a new one.")
    }

    /// In the same words as everywhere else in Verso. Without an error the other side has simply stopped talking.
    static func explain(_ error: NWError?, isOnline: Bool = true) -> MailTrouble {
        let code: URLError.Code = switch error {
        case _ where !isOnline: .notConnectedToInternet
        case .posix(.ENETDOWN), .posix(.ENETUNREACH): .notConnectedToInternet
        case .posix(.ETIMEDOUT): .timedOut
        case .posix(.ECONNREFUSED), .posix(.EHOSTUNREACH), .posix(.EHOSTDOWN): .cannotConnectToHost
        case .dns: .cannotFindHost
        case .tls: .secureConnectionFailed
        default: .networkConnectionLost
        }
        return switch Fetcher.explain(URLError(code)) { case .offline: .offline; case .failed(let why): .failed(why) }
    }
}

// MARK: - Talking

/// One question after the other, and everything that is said in between.
private struct IMAPTalk {
    let wire: Wire
    private var answers = Gmail.Answers(), count = 0

    init(wire: Wire) { self.wire = wire }

    private mutating func next() async throws(MailTrouble) -> Gmail.Answer {
        while true {
            if let answer = try answers.next() { return answer }
            answers.add(try await wire.receive())
        }
    }

    /// The server speaks first. Nothing is told to one that doesn't.
    mutating func begin() async throws(MailTrouble) {
        let hello = try await next()
        guard hello.mark == "*", hello.kind == "OK" else { throw hello.kind == "BYE" ? Gmail.busy : Gmail.garbled }
    }

    /// Returns everything that is said until the question counts as answered. `text` follows once the server is ready for it.
    /// `otherwise` says what a no means. nil is for one that changes nothing.
    mutating func ask(_ question: String, then text: String? = nil, otherwise: ([Gmail.Answer]) -> MailTrouble? = { _ in Gmail.busy }) async throws(MailTrouble) -> [Gmail.Answer] {
        count += 1
        answers.startOver()
        let mark = "V\(count)"
        var text = text, said: [Gmail.Answer] = []
        wire.send("\(mark) \(question)\r\n")
        while true {
            let answer = try await next()
            switch (answer.mark, answer.kind) {
            case ("*", "BYE"): throw .failed("Gmail ended the connection")
            case ("*", _): said.append(answer)
            case ("+", _):
                guard let more = text else { throw Gmail.garbled }
                text = nil
                wire.send(more + "\r\n")
            case (mark, "OK"):
                guard text == nil else { throw Gmail.garbled }
                return said
            case (mark, "NO"):
                if let trouble = otherwise(said + [answer]) { throw trouble }
                return said
            case (mark, _): throw Gmail.busy
            default: continue
            }
        }
    }

    /// What there is to know about these mails, by their number in the inbox. Those that have gone meanwhile are not in it.
    mutating func fetch(_ what: String, of uids: [UInt32]) async throws(MailTrouble) -> [UInt32: [String: [UInt8]]] {
        guard !uids.isEmpty else { return [:] }
        // Google says no when a single one of them is damaged, after it has handed out all the others.
        let answers = try await ask("UID FETCH \(uids.map { String($0) }.joined(separator: ",")) (UID \(what))", otherwise: { Gmail.said("could not be fetched", in: $0) ? nil : Gmail.busy })
        var found: [UInt32: [String: [UInt8]]] = [:]
        for answer in answers where answer.kind == "FETCH" {
            // Without a UID it is about something else, such as that a mail was read in the meantime.
            let items = answer.items
            guard let uid = items["UID"].flatMap({ UInt32(String(decoding: $0, as: UTF8.self)) }) else { continue }
            found[uid, default: [:]].merge(items) { $1 }
        }
        return found
    }

    /// Says goodbye. There is nothing to wait for.
    mutating func end() {
        count += 1
        wire.leave("V\(count) LOGOUT\r\n")
    }
}

/// A connection for one conversation. Everything about it happens on a queue of its own, one thing after the other. So whoever
/// waits for something is told exactly once: that it is there, or that nothing will come any more.
private final class Wire: @unchecked Sendable {
    private let connection: NWConnection, silence: Double, total: Double
    private let queue = DispatchQueue(label: "verso.mail", qos: .utility)
    private var waiting: CheckedContinuation<Result<[UInt8], MailTrouble>, Never>?
    /// Why nothing will come any more.
    private var end: MailTrouble?
    private var clock: (any DispatchSourceTimer)?
    private var lastHeard = DispatchTime.now()

    init(_ host: String, _ port: UInt16, isSecure: Bool, silence: Double, total: Double) {
        let tls = isSecure ? NWProtocolTLS.Options() : nil
        // macOS checks the certificate, and nothing in here could keep it from doing so.
        if let tls { sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12) }
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .imaps, using: NWParameters(tls: tls))
        (self.silence, self.total) = (silence, total)
    }

    func open() {
        queue.async { [self] in
            guard end == nil else { return }    // called off before it began
            connection.stateUpdateHandler = { [weak self] state in
                // Left to itself it would wait for a better moment, however long that takes.
                switch state {
                case .waiting(let error), .failed(let error): self?.finish(error)
                default: break
                }
            }
            let clock = DispatchSource.makeTimerSource(queue: queue), last = DispatchTime.now() + total
            clock.setEventHandler { [weak self] in self?.checkTime(last) }
            (self.clock, lastHeard) = (clock, .now())
            checkTime(last)
            clock.activate()
            connection.start(queue: queue)
        }
    }

    /// Comes when it would have been quiet for too long, or when all of it takes too long. If something was heard in the meantime,
    /// it comes again.
    private func checkTime(_ last: DispatchTime) {
        let next = min(lastHeard + silence, last)
        if .now() < next { clock?.schedule(deadline: next, leeway: .milliseconds(100)) } else { finish(.posix(.ETIMEDOUT)) }
    }

    /// The next piece of what the server says, however small.
    func receive() async throws(MailTrouble) -> [UInt8] {
        try await withCheckedContinuation { (continuation: CheckedContinuation<Result<[UInt8], MailTrouble>, Never>) in
            queue.async { [self] in
                if let end { return continuation.resume(returning: .failure(end)) }
                waiting = continuation
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, _, error in
                    guard let data, !data.isEmpty else { return finish(error) }
                    lastHeard = .now()
                    waiting?.resume(returning: .success([UInt8](data)))
                    waiting = nil
                }
            }
        }.get()
    }

    /// Whether it arrives shows in what comes back.
    func send(_ text: String) { connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in }) }

    /// Sends the last words, and closes as soon as they are on their way. Any sooner, and they would be lost.
    func leave(_ text: String) { connection.send(content: Data(text.utf8), completion: .contentProcessed { [self] in finish($0) }) }

    /// Closes at once, from anywhere and at any time.
    func hangUp() { queue.async { [self] in finish(.failed("It was called off")) } }

    private func finish(_ error: NWError?) { finish(Gmail.explain(error, isOnline: connection.currentPath.map { $0.status == .satisfied } ?? true)) }

    /// Only the first reason counts. Closing makes the connection complain about whatever is still under way.
    private func finish(_ trouble: MailTrouble) {
        guard end == nil else { return }
        end = trouble
        clock?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        waiting?.resume(returning: .failure(trouble))
        waiting = nil
    }
}

// MARK: - Understanding

/// Lets bytes be compared with letters.
private func == (byte: UInt8, letter: Unicode.Scalar) -> Bool { byte == UInt8(ascii: letter) }
private func != (byte: UInt8, letter: Unicode.Scalar) -> Bool { byte != UInt8(ascii: letter) }
private func ~= (letter: Unicode.Scalar, byte: UInt8) -> Bool { byte == UInt8(ascii: letter) }
private func isBlank(_ byte: UInt8) -> Bool { byte == " " || byte == "\t" || byte == "\r" || byte == "\n" }

extension Gmail {
    /// One thing the server has said.
    struct Answer: Equatable {
        /// "*" for news, "+" for go on, or the mark of the question that is answered by now.
        var mark: String
        /// "OK", "SEARCH", "FETCH" and so on, in capitals.
        var kind: String
        /// What follows. A zero stands for each of the literals, because that is the one byte an answer never contains.
        var rest: [UInt8]
        var literals: [[UInt8]]
        var isNumbered: Bool

        init(_ line: [UInt8], _ literals: [[UInt8]] = []) {
            var words = line[...]
            func word() -> String {
                let word = words.prefix { $0 != " " }
                words = words.dropFirst(word.count + 1)
                return String(decoding: word, as: UTF8.self)
            }
            mark = word()
            kind = word().uppercased()
            // "17 EXISTS" or "4 FETCH (…)". That number counts from the top and changes whenever a mail goes, so it is of no use.
            isNumbered = mark == "*" && UInt64(kind) != nil
            if isNumbered { kind = word().uppercased() }
            (rest, self.literals) = (Array(words), literals)
        }

        /// Says how something went, in words for people.
        var isStatus: Bool { mark == "+" || ["OK", "NO", "BAD", "BYE", "PREAUTH"].contains(kind) }

        /// What a search has found. Whatever is no such number is passed over.
        var numbers: [UInt32] { kind == "SEARCH" ? rest.split(separator: UInt8(ascii: " ")).compactMap { UInt32(String(decoding: $0, as: UTF8.self)) }.filter { $0 > 0 } : [] }

        /// What is said about a mail, by name and in any order: "(UID 5 X-GM-MSGID 17 BODY[HEADER.FIELDS (FROM)] {42} …)". What is
        /// NIL is left out.
        ///
        /// Lists are only passed over, and nothing goes down into them. So it doesn't matter how many brackets are inside of each other.
        var items: [String: [UInt8]] {
            guard let first = rest.first, first == "(" else { return [:] }
            var items: [String: [UInt8]] = [:], i = 1, count = 0
            func quoted() -> [UInt8] {
                var text: [UInt8] = []
                i += 1
                while i < rest.count, rest[i] != "\"" {
                    if rest[i] == "\\", i + 1 < rest.count { i += 1 }
                    text.append(rest[i])
                    i += 1
                }
                i = min(i + 1, rest.count)    // it may never be closed
                return text
            }
            /// There is none at the end. For NIL there is one, and that is nil.
            func next() -> [UInt8]?? {
                while i < rest.count, rest[i] == " " { i += 1 }
                guard i < rest.count, rest[i] != ")" else { return .none }
                if rest[i] == "\"" { return quoted() }
                if rest[i] == 0 {
                    (i, count) = (i + 1, count + 1)
                    return .some(literals.indices.contains(count - 1) ? literals[count - 1] : nil)
                }
                let start = i
                var depth = 0
                while i < rest.count, depth > 0 || (rest[i] != " " && rest[i] != ")") {
                    switch rest[i] {
                    case "(", "[": depth += 1
                    case ")", "]": depth = max(0, depth - 1)
                    case "\"": _ = quoted(); continue
                    case 0: count += 1
                    default: break
                    }
                    i += 1
                }
                let word = Array(rest[start..<i])
                return .some(String(decoding: word, as: UTF8.self).uppercased() == "NIL" ? nil : word)
            }
            while let name = next(), let value = next() {
                if let name, let value { items[String(decoding: name.prefix { $0 != "[" }, as: UTF8.self).uppercased()] = value }
            }
            return items
        }
    }

    /// Puts together what arrives in pieces, wherever they are cut, and takes it apart into answers.
    struct Answers {
        /// Nothing honest comes near these. Only a subject can be endless, because anybody can send one. It is cut off instead,
        /// or a single mail could keep all the others from being seen.
        static let longestLine = 1024 * 1024, longestLiteral = 64 * 1024, most = 2 * 1024 * 1024

        private var arrived: [UInt8] = [], position = 0
        private var line: [UInt8] = [], literals: [[UInt8]] = []
        /// How much of the last literal is still on its way.
        private var missing = 0
        /// How much was kept since the last question.
        private var size = 0

        mutating func add(_ bytes: [UInt8]) { (arrived, position) = (Array(arrived[position...]) + bytes, 0) }
        mutating func startOver() { size = 0 }

        /// nil when there is no whole one yet.
        mutating func next() throws(MailTrouble) -> Answer? {
            while position < arrived.count {
                let rest = arrived[position...]
                if missing > 0 {
                    let last = literals.count - 1, part = rest.prefix(missing), kept = part.prefix(Self.longestLiteral - literals[last].count)
                    literals[last].append(contentsOf: kept)
                    (position, missing, size) = (position + part.count, missing - part.count, size + kept.count)
                    guard size <= Self.most else { throw Gmail.garbled }
                    continue
                }
                let end = rest.firstIndex(of: UInt8(ascii: "\n")), part = rest[..<(end ?? rest.endIndex)]
                line.append(contentsOf: part)
                (position, size) = (position + part.count + (end == nil ? 0 : 1), size + part.count + 1)
                guard line.count <= Self.longestLine, size <= Self.most, !part.contains(0) else { throw Gmail.garbled }
                guard end != nil else { return nil }
                if line.last == 13 { line.removeLast() }
                // Only data has literals. At the end of a sentence, {5} is just part of it.
                if let start = Self.announcement(line), !literals.isEmpty || !Answer(line).isStatus {
                    guard let length = Int(String(decoding: line[(start + 1)..<(line.count - 1)], as: UTF8.self)), length <= Self.most else { throw Gmail.garbled }
                    line.replaceSubrange(start..., with: [0])
                    literals.append([])
                    missing = length
                    continue
                }
                defer { (line, literals) = ([], []) }
                return Answer(line, literals)
            }
            return nil
        }

        /// Where a line says how long the literal is that follows it: {42}
        private static func announcement(_ line: [UInt8]) -> Int? {
            guard let last = line.last, last == "}", let start = line.dropLast().lastIndex(where: { !(0x30...0x39).contains($0) }), line[start] == "{", start < line.count - 2 else { return nil }
            return start
        }
    }

    /// What stands at the top of a mail, made readable: names and lines after RFC 5322, letters after RFC 2047.
    enum Letterhead {
        static func read(_ bytes: [UInt8]) -> (sender: String, subject: String) {
            var fields: [String: [UInt8]] = [:], name: String?
            for var line in bytes.split(separator: UInt8(ascii: "\n")) {
                if line.last == 13 { line.removeLast() }
                // A line that begins with a space goes on with the one before.
                if let first = line.first, isBlank(first) {
                    if let name { fields[name]?.append(contentsOf: line) }
                    continue
                }
                name = nil
                guard let colon = line.firstIndex(of: UInt8(ascii: ":")) else { continue }
                let key = String(decoding: line[..<colon], as: UTF8.self).trimmingCharacters(in: .whitespaces).lowercased()
                guard fields[key] == nil else { continue }    // the first one counts
                (name, fields[key]) = (key, Array(line[(colon + 1)...]))
            }
            return (sender(fields["from"] ?? []), short(text(fields["subject"] ?? [])))
        }

        /// The name of whoever is mentioned first, or else the address.
        static func sender(_ bytes: [UInt8]) -> String {
            var words: [UInt8] = [], note: [UInt8] = [], group: [UInt8] = [], address: [UInt8]?, isAddress = false, i = 0
            let hasGroups = bytes.contains(UInt8(ascii: ";"))
            scan: while i < bytes.count {
                // Taken as a whole, because a comma within it separates nothing.
                if let end = word(in: bytes, at: i)?.end { words += bytes[i..<end]; i = end; continue }
                let byte = bytes[i]
                i += 1
                switch byte {
                case "\"":
                    while i < bytes.count, bytes[i] != "\"" {
                        if bytes[i] == "\\", i + 1 < bytes.count { i += 1 }
                        words.append(bytes[i])
                        i += 1
                    }
                    i += 1
                case "(":
                    // A comment, which can have others in it.
                    var depth = 1
                    if !note.isEmpty { note.append(UInt8(ascii: " ")) }
                    while i < bytes.count {
                        if bytes[i] == "(" { depth += 1 } else if bytes[i] == ")" { depth -= 1 } else if bytes[i] == "\\", i + 1 < bytes.count { i += 1 }
                        i += 1
                        if depth == 0 { break }
                        note.append(bytes[i - 1])
                    }
                    if !words.isEmpty { words.append(UInt8(ascii: " ")) }
                case "<":
                    let end = bytes[i...].firstIndex(of: UInt8(ascii: ">")) ?? bytes.count
                    (address, i) = (Array(bytes[i..<end]), end + 1)
                case ",", ";":
                    if address != nil || isAddress { break scan }
                    // No address yet, so it belongs to the name. Without quotes that is not allowed, and common: Schmidt, Anna <…>
                    if byte == ",", !words.isEmpty { words.append(byte) }
                case ":" where hasGroups && address == nil && !isAddress: (group, words) = (words, [])
                default:
                    if byte == "@" { isAddress = true }
                    if !words.isEmpty || !isBlank(byte) { words.append(byte) }
                }
            }
            // In front of the address is a name. After one without brackets it was once given as a comment.
            let names = address != nil ? [words, note] : isAddress ? [note] : [words, note, group]
            let plain = short(guess(address ?? (isAddress ? words : [])))
            return names.lazy.map { short(text($0)) }.first { !$0.isEmpty } ?? (plain.isEmpty ? "Somebody" : plain)
        }

        private struct Piece {
            /// nil for what is written as it is.
            var charset: String?
            var bytes: [UInt8], raw: [UInt8]
        }

        /// Encoded words next to each other belong together, even if a letter is split over two of them.
        static func text(_ bytes: [UInt8]) -> String {
            var pieces: [Piece] = [], i = 0
            while i < bytes.count {
                if let (word, end) = word(in: bytes, at: i) {
                    // The space between two of them is only there because one of them must not be too long.
                    if let gap = pieces.last, gap.charset == nil, pieces.count > 1, gap.bytes.allSatisfy(isBlank) { pieces.removeLast() }
                    pieces.append(word)
                    i = end
                    continue
                }
                if pieces.last.map({ $0.charset != nil }) ?? true { pieces.append(Piece(charset: nil, bytes: [], raw: [])) }
                pieces[pieces.count - 1].bytes.append(bytes[i])
                i += 1
            }
            var text = "", rest = pieces[...]
            while let first = rest.first {
                let run = rest.prefix { $0.charset == first.charset }
                rest = rest.dropFirst(run.count)
                let bytes = run.flatMap(\.bytes)
                text += first.charset.map { charset in decoded(bytes, charset) ?? run.map { decoded($0.bytes, charset) ?? guess($0.raw) }.joined() } ?? guess(bytes)
            }
            return text
        }

        /// =?charset?B?…?= or =?charset?Q?…?=. nil for one that is broken. It is shown as it is then.
        private static func word(in bytes: [UInt8], at start: Int) -> (word: Piece, end: Int)? {
            guard start + 1 < bytes.count, bytes[start] == "=", bytes[start + 1] == "?" else { return nil }
            var i = start + 2
            while i < bytes.count, i < start + 60, bytes[i] != "?", bytes[i] > 32 { i += 1 }
            guard i + 2 < bytes.count, bytes[i] == "?", bytes[i + 2] == "?" else { return nil }
            // "utf-8*en" also says which language it is in.
            let charset = String(decoding: bytes[(start + 2)..<i].prefix { $0 != "*" }, as: UTF8.self).lowercased()
            let isBase64 = bytes[i + 1] == "B" || bytes[i + 1] == "b", isQuoted = bytes[i + 1] == "Q" || bytes[i + 1] == "q"
            let first = i + 3
            i = first
            // Another one that begins before this one has ended is left alone.
            while i + 1 < bytes.count, !(bytes[i] == "?" && bytes[i + 1] == "=") {
                if bytes[i] == "=", bytes[i + 1] == "?", i + 2 >= bytes.count || bytes[i + 2] != "=" { return nil }
                i += 1
            }
            guard i + 1 < bytes.count, encoding(charset) != nil, let content = isBase64 ? base64(bytes[first..<i]) : isQuoted ? unquoted(bytes[first..<i]) : nil else { return nil }
            return (Piece(charset: charset, bytes: content, raw: Array(bytes[start..<(i + 2)])), i + 2)
        }

        private static func base64(_ text: ArraySlice<UInt8>) -> [UInt8]? {
            var letters = text.filter { !isBlank($0) }
            while let last = letters.last, last == "=" { letters.removeLast() }    // often there are too many or too few
            letters += [UInt8](repeating: UInt8(ascii: "="), count: (4 - letters.count % 4) % 4)
            return Data(base64Encoded: Data(letters)).map { [UInt8]($0) }
        }

        private static func unquoted(_ text: ArraySlice<UInt8>) -> [UInt8]? {
            var bytes: [UInt8] = [], i = text.startIndex
            while i < text.endIndex {
                if text[i] == "=" {
                    guard i + 2 < text.endIndex, let high = Character(Unicode.Scalar(text[i + 1])).hexDigitValue, let low = Character(Unicode.Scalar(text[i + 2])).hexDigitValue else { return nil }
                    bytes.append(UInt8(high * 16 + low))
                    i += 3
                } else {
                    bytes.append(text[i] == "_" ? UInt8(ascii: " ") : text[i])
                    i += 1
                }
            }
            return bytes
        }

        private static func encoding(_ charset: String) -> String.Encoding? {
            let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            return encoding == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
        }

        /// Many mail programs write in the larger one of two charsets and name the smaller one.
        private static let larger = ["iso-8859-1": "windows-1252", "gb2312": "gb18030", "gbk": "gb18030", "shift_jis": "windows-31j", "euc-kr": "ks_c_5601-1987"]

        private static func decoded(_ bytes: [UInt8], _ charset: String) -> String? {
            let encodings = [larger[charset], charset].compactMap { $0.flatMap(encoding) }
            if encodings.first == .utf8 || encodings.first == .ascii { return guess(bytes) }
            return encodings.lazy.compactMap { String(data: Data(bytes), encoding: $0) }.first
        }

        /// UTF-8 can be told by looking at it. Whatever else comes without a proper name is most likely what Windows used to write.
        private static func guess(_ bytes: [UInt8]) -> String {
            if let text = String(validating: bytes, as: UTF8.self) { return text }
            // Some of it does make sense, so it was only cut off in the middle of a letter.
            let mended = String(decoding: bytes, as: UTF8.self)
            if mended.unicodeScalars.contains(where: { $0.value > 127 && $0 != "\u{FFFD}" }) { return mended }
            return String(data: Data(bytes), encoding: .windowsCP1252) ?? String(data: Data(bytes), encoding: .isoLatin1) ?? mended
        }

        /// One line of at most 200 letters, without anything that could upset what is around it.
        private static func short(_ text: String) -> String {
            var line = String.UnicodeScalarView(), isGap = false
            for letter in text.unicodeScalars where !letter.properties.isBidiControl {
                if letter.properties.isWhitespace || letter.properties.generalCategory == .control { isGap = !line.isEmpty; continue }
                if isGap { line.append(" "); isGap = false }
                line.append(letter)
            }
            var short = WatchJudge.clip(String(line), to: 200)
            // A single letter can be endless, with hundreds of marks on it.
            while short.unicodeScalars.count > 1000 { short = short.count > 1 ? WatchJudge.clip(short, to: short.count * 9 / 10) : "…" }
            return short
        }
    }
}
