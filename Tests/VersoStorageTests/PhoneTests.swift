import Foundation
import Synchronization
import Testing
@testable import VersoCore

/// Nobody's codes. The first two are the examples from Pushover's own documentation.
private let access = PhoneAccess(user: "uQiRzpo4DXghDmr9QzzfQu27cmVRsG", token: "azGDORePK8gMaC0QOYAMyEEuzJnyUi", key: "00112233445566778899aabbccddeeff0123456789abcdef0123456789abcdef")!

private typealias Reply = TestServer.Reply

/// Opens a field the way the phone has to, step by step as Pushover describes it, and with nothing but the tools that come with
/// macOS. None of this is Verso's own code.
private func opened(_ field: String, key: String = access.key, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    let folder = FileManager.default.temporaryDirectory.appending(path: "verso-phone-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func file(_ name: String) -> String { folder.appending(path: name).path }
    func openssl(_ arguments: String...) throws -> String {
        let result = try launch(URL(filePath: "/usr/bin/openssl"), arguments)
        #expect(result.status == 0, "\(result.err)", sourceLocation: sourceLocation)
        return result.out
    }
    func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    let raw = try #require(Data(base64Encoded: field), "it is Base64", sourceLocation: sourceLocation)
    try #require(raw.count >= 16 + 16 + 32 && raw.count % 16 == 0, "IV, whole blocks and HMAC", sourceLocation: sourceLocation)
    let iv = Data(raw.prefix(16)), locked = Data(raw.dropFirst(16).dropLast(32)), proof = Data(raw.suffix(32))
    try (iv + locked).write(to: URL(filePath: file("signed")))
    // The HMAC is over IV and ciphertext. The phone looks at it first, and goes no further when it is wrong.
    guard try openssl("dgst", "-sha256", "-mac", "HMAC", "-macopt", "hexkey:\(key)", file("signed")).split(whereSeparator: \.isWhitespace).last.map(String.init) == hex(proof) else { throw CheckProblem("The HMAC is wrong") }
    try locked.write(to: URL(filePath: file("locked")))
    _ = try openssl("enc", "-d", "-aes-256-cbc", "-K", key, "-iv", hex(iv), "-in", file("locked"), "-out", file("packed.gz"))
    let result = try launch(URL(filePath: "/usr/bin/gunzip"), ["-c", file("packed.gz")])
    #expect(result.status == 0, "\(result.err)", sourceLocation: sourceLocation)
    return result.out
}

/// The parts of a form, taken apart again.
private func form(_ body: Data?) -> [String: String] {
    let pairs = String(decoding: body ?? Data(), as: UTF8.self).split(separator: "&").map { $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init) }
    return Dictionary(pairs.map { ($0[0], $0[1].removingPercentEncoding ?? "?") }, uniquingKeysWith: { _, _ in "twice" })
}

/// Every way in which these words could still be read by somebody in between.
private func disguises(_ words: String) -> [String] {
    let bytes = Array(words.utf8), hex = bytes.map { String(format: "%02x", $0) }
    // In Base64 the letters depend on how many bytes come before, and the outermost ones on what is next to them.
    let base64 = (0..<3).map { shift in String(Data([UInt8](repeating: 0, count: shift) + bytes).base64EncodedString().dropFirst([0, 2, 3][shift]).dropLast(4)) }
    return [words, words.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, words.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!, words.replacing(" ", with: "+"),
            hex.joined(), hex.joined().uppercased(), hex.map { "%" + $0.uppercased() }.joined()] + base64 + base64.map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
}

@Suite("Phone codes")
struct PhoneAccessTests {
    @Test func onlyWhatCanBeRight() {
        let user = access.user, token = access.token, key = access.key
        #expect(PhoneAccess(user: " \(user)\n", token: "\t\(token) ", key: "\n" + key.uppercased() + " ") == access, "what came along with it when it was copied doesn’t matter")
        for bad in ["", "x", String(user.dropLast()), user + "a", String(user.dropLast()) + "-", String(user.dropLast()) + "é", String(user.prefix(15)) + " " + String(user.suffix(15)), "https://pushover.net/dashboard"] {
            #expect(PhoneAccess.code(bad) == nil && PhoneAccess(user: bad, token: token, key: key) == nil && PhoneAccess(user: user, token: bad, key: key) == nil, "\(bad)")
        }
        for bad in ["", String(key.dropLast()), key + "0", String(key.dropLast()) + "g", String(repeating: "é", count: 32)] { #expect(PhoneAccess(user: user, token: token, key: bad) == nil, "\(bad)") }
        #expect(access.bytes.prefix(4) == [0x00, 0x11, 0x22, 0x33] && access.bytes.suffix(2) == [0xcd, 0xef] && access.bytes.count == 32)
    }

    @Test func everyKeyIsNew() {
        let keys = (0..<50).map { _ in PhoneAccess.newKey() }
        #expect(Set(keys).count == 50 && keys.allSatisfy { PhoneAccess(user: access.user, token: access.token, key: $0)?.key == $0 && $0.count == 64 })
    }

    @Test func livesNextToTheWatches() {
        let secrets = MemorySecrets()
        #expect(secrets.phone == .missing)
        secrets.set(["A": "1"], for: 1, at: Pushover.address)
        #expect(secrets.setPhone(access) && secrets.phone == .ready(access))
        #expect(secrets.headers(for: 1, at: Pushover.address) == ["A": "1"], "watches keep theirs")
        #expect(secrets.headers(for: 0, at: "https://pushover.net") == [:] && secrets.headers(for: 0, at: "http://api.pushover.net") == [:], "nobody else ever gets it")
        #expect(secrets.setPhone(nil) && secrets.phone == .missing && secrets.headers(for: 1, at: Pushover.address) == ["A": "1"])
        secrets.set(["user": access.user, "token": "half", "key": access.key], for: 0, at: Pushover.address)
        #expect(secrets.phone == .missing, "what makes no sense is no access")
        #expect(LockedSecrets().phone == .notNow && !LockedSecrets().setPhone(access), "a locked Keychain is something else than an empty one")
    }

    private final class LockedSecrets: Secrets {
        func entry(for watch: Int) -> SecretEntry?? { nil }
        func headers(for watch: Int, at address: String) -> [String: String]? { nil }
        func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
        func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { false }
    }
}

@Suite("Phone encryption")
struct SealTests {
    /// First the example from the documentation, word for word, to be sure that the steps above are the right ones.
    @Test func opensWhatTheDocumentationSeals() throws {
        let script = """
            encrypt() {
              IV=$(openssl rand -hex 16)
              CT=$(echo -n "$1" | gzip -9 | \\
                openssl enc -aes-256-cbc -K "$KEY" -iv "$IV" | xxd -p | tr -d '\\n')
              HMAC=$(echo -n "${IV}${CT}" | xxd -r -p | \\
                openssl dgst -sha256 -mac HMAC -macopt hexkey:"$KEY" | awk '{print $NF}')
              echo -n "${IV}${CT}${HMAC}" | xxd -r -p | openssl base64 -A
            }
            encrypt "This has been encrypted"
            """
        let example = try launch(URL(filePath: "/bin/bash"), ["-c", script], environment: ["KEY": access.key, "PATH": "/usr/bin:/bin"])
        #expect(try opened(example.out) == "This has been encrypted")
    }

    @Test(arguments: ["x", "This has been encrypted", "Grüße, “quoted” & 100% =+/ \\ \"\n\tsecond line", "मीटिंग के नोट्स तैयार हैं", "🕷️👨‍👩‍👧‍👦🇮🇳", String(repeating: "again ", count: 4000), "\u{0}\u{1}\u{7f}"])
    func opensAgain(_ text: String) throws {
        let one = try #require(Seal.close(text, key: access.bytes)), two = try #require(Seal.close(text, key: access.bytes))
        #expect(try opened(one) == text && opened(two) == text)
        #expect(one != two && one.prefix(20) != two.prefix(20), "the same words never look the same twice")
    }

    @Test func isOpenToNobodyElse() throws {
        let sealed = try #require(Seal.close("secret", key: access.bytes)), other = PhoneAccess.newKey()
        #expect(throws: CheckProblem("The HMAC is wrong")) { try opened(sealed, key: other) }
        var touched = Array(sealed)
        touched[30] = touched[30] == "A" ? "B" : "A"
        #expect(throws: CheckProblem("The HMAC is wrong"), "nor can anybody change it on the way") { try opened(String(touched)) }
    }

    @Test func withoutAProperKeyThereIsNothing() {
        for count in [0, 1, 16, 24, 31, 33, 64] { #expect(Seal.close("secret", key: [UInt8](repeating: 7, count: count)) == nil, "\(count) bytes") }
    }
}

@Suite("Phone messages")
struct PushoverTests {
    private static let secretWords = PhoneMessage(title: "Pipeline failed: checkout", text: "Customer invoices were exported twice, see the numbers below", link: "https://git.example.com/shop/pipelines/4711?tab=failures&job=export",
                                                  date: Date(timeIntervalSince1970: 1_790_000_000.7))

    @Test func theRequest() throws {
        // The real one, which is only looked at and never sent.
        let message = Self.secretWords, request = try #require(Pushover().request(message, with: access)), fields = form(request.httpBody)
        #expect(request.url?.absoluteString == "https://api.pushover.net/1/messages.json" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(Set(fields.keys) == ["token", "user", "encrypted", "message", "title", "url", "timestamp"], "nothing else, such as a priority or a sound")
        #expect(fields["token"] == access.token && fields["user"] == access.user && fields["encrypted"] == "1" && fields["timestamp"] == "1790000000")
        #expect(try opened(fields["message"]!) == message.text && opened(fields["title"]!) == message.title && opened(fields["url"]!) == message.link)
    }

    @Test func whatIsMissingIsLeftOut() throws {
        let line = Pushover()
        func fields(_ message: PhoneMessage) -> [String: String] { form(line.request(message, with: access)?.httpBody) }
        let reminder = fields(PhoneMessage(title: " Call back\n"))
        #expect(Set(reminder.keys) == ["token", "user", "encrypted", "message", "timestamp"], "without a text the title is the message, and Pushover puts the name of the app above it")
        #expect(try opened(reminder["message"]!) == "Call back")
        #expect(try opened(fields(PhoneMessage(title: "", text: "Only words"))["message"]!) == "Only words")
        for link in ["file:///Users/somebody/report.pdf", "wispr-flow://open/notetaker/shared/abc", "ssh://host", "javascript://x", "", " "] { #expect(fields(PhoneMessage(title: "x", link: link))["url"] == nil, "\(link)") }
        #expect(try opened(fields(PhoneMessage(title: "x", link: "http://example.com/a b"))["url"]!) == "http://example.com/a%20b")
        #expect(line.request(PhoneMessage(title: " ", text: "\n"), with: access) == nil, "without any words there is nothing to send")
        // Clocks that are wrong
        let now = Date.now
        for (date, wanted) in [(now + 5000, now.timeIntervalSince1970), (.distantPast, 0), (Date(timeIntervalSince1970: .nan), 0), (Date(timeIntervalSince1970: -.infinity), 0), (Date(timeIntervalSince1970: .infinity), now.timeIntervalSince1970)] {
            let sent = try #require(fields(PhoneMessage(title: "x", date: date))["timestamp"].flatMap(Double.init))
            #expect(abs(sent - wanted) < 60, "\(date)")
        }
    }

    /// Whoever sees the whole request sees none of it.
    @Test func nothingInItCanBeRead() async throws {
        let server = try TestServer { _ in .text(#"{"status":1,"request":"x"}"#) }, message = Self.secretWords
        #expect(await Pushover(address: server.url("/1/messages.json")).send(message, with: access) == .delivered)
        let request = try #require(server.requests.first)
        #expect(request.method == "POST" && request.path == "/1/messages.json" && request.headers["content-type"] == "application/x-www-form-urlencoded" && request.headers["cookie"] == nil)
        #expect(request.headers["accept-language"] == "en" && request.headers["user-agent"]?.contains("Verso") == false, "nor does it say more about this Mac than it has to")
        #expect(form(request.body).count == 7)
        let raw = String(decoding: request.body, as: UTF8.self), head = "\(request.path)\n\(request.headers)"
        let everything = [raw, raw.removingPercentEncoding!, head] + form(request.body).values.compactMap { Data(base64Encoded: $0) }.map { String(decoding: $0, as: UTF8.self) }
        let words = [message.title, message.text, message.link!] + ["Pipeline", "checkout", "Customer", "invoices", "exported", "numbers", "example.com", "pipelines/4711", "failures"]
        for word in words { for disguise in disguises(word) { for place in everything { #expect(!place.contains(disguise), "“\(word)” can be read as “\(disguise)”") } } }
        #expect(!everything.contains { $0.contains(access.key) || $0.contains(Data(access.bytes).base64EncodedString()) }, "and the key stays here")
        #expect(disguises("Customer").contains { Data("xCustomer invoices".utf8).base64EncodedString().contains($0) }, "(such a search does find something)")
    }

    @Test func alwaysFits() throws {
        var random = SeededRandom(11)
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,-"), hindi = ["मीटिंग", "रिपोर्ट", "भुगतान", "बिजली", "कल", "सुबह", "ग्राहक", "समीक्षा", "ज़रूरी", "परीक्षा", "ऑनलाइन", "क्षमता"]
        let emoji = ["👨‍👩‍👧‍👦", "🇮🇳", "🕷️", "👩🏽‍🚀", "🎉", "❤️‍🔥", "🧑‍💻", "1️⃣", "🏳️‍🌈", "✅"]
        func many(_ count: Int, _ next: () -> String) -> String { (0..<count).map { _ in next() }.joined() }
        // One letter with thousands of marks on it, as some pages have to annoy others.
        let endless = "e" + String(String.UnicodeScalarView((0..<3000).map { _ in Unicode.Scalar(UInt32(0x300 + Int.random(in: 0..<0x70, using: &random)))! }))
        let texts = [("noise", many(5000) { String(letters.randomElement(using: &random)!) }), ("Hindi", many(1500) { hindi.randomElement(using: &random)! + " " }), ("emoji", many(3000) { emoji.randomElement(using: &random)! }),
                     ("repetition", String(repeating: "all work and no play ", count: 500)), ("an endless letter", endless), ("two of them", "a " + endless)]
        let line = Pushover()
        for (name, text) in texts {
            let fields = form(line.request(PhoneMessage(title: text, text: text, link: "https://example.com/?q=" + text), with: access)?.httpBody)
            for (field, limit) in [("message", 1024), ("title", 250)] {
                let sealed = try #require(fields[field]), words = try opened(sealed)
                #expect(sealed.count <= limit && words.unicodeScalars.count <= limit, "\(name) in the \(field): \(words.unicodeScalars.count), and \(sealed.count) once it is locked")
                #expect(words.hasSuffix("…") && text.hasPrefix(String(words.dropLast())), "\(name) in the \(field) is cut off, and says so")
                if words.count > 4 { #expect(max(sealed.count, words.unicodeScalars.count) > limit * 3 / 4, "\(name) uses the room there is: \(words.unicodeScalars.count) and \(sealed.count) of \(limit)") }
            }
            #expect(fields["url"].map { $0.count <= 512 } ?? true, "\(name) in the link")
        }
        // At the very edge
        for length in 150...1100 {
            let text = many(length) { String(letters.randomElement(using: &random)!) }, fields = form(line.request(PhoneMessage(title: text, text: text, link: "https://example.com/" + text.filter(\.isLetter)), with: access)?.httpBody)
            #expect(fields["message"]!.count <= 1024 && fields["title"]!.count <= 250 && (fields["url"]?.count ?? 0) <= 512, "\(length) letters")
            if length <= 280 { #expect(fields["url"] != nil, "an ordinary link of \(length) letters comes along") }
        }
        let title = "Remind the landlord about the broken heating and ask when somebody will come to have a look at it"
        #expect(try opened(form(line.request(PhoneMessage(title: title, text: "x"), with: access)?.httpBody)["title"]!) == title, "an ordinary title is never cut")
    }

    @Test func withoutEncryptionThereIsNoRequest() async throws {
        let server = try TestServer { _ in .text(#"{"status":1}"#) }, message = Self.secretWords
        for part in [message.title, message.text, message.link!] {
            let line = Pushover(address: server.url()) { text, key in text == part ? nil : Seal.close(text, key: key) }
            #expect(line.request(message, with: access) == nil, "“\(part)” could not be locked")
            #expect(await line.send(message, with: access) == .refused("It couldn’t be encrypted, so it wasn’t sent."))
        }
        #expect(server.requests.isEmpty, "and nothing at all was sent")
    }

    @Test(arguments: [true, false])
    func anOversizedAnswerLeavesDeliveryUncertain(_ hidesLength: Bool) async throws {
        let reply = Reply(status: hidesLength ? 200 : 400, body: Data((#"{"status":1}"# + String(repeating: " ", count: 128 * 1024)).utf8),
                          hidesLength: hidesLength, pieces: 4)
        let server = try TestServer { _ in reply }
        let outcome = await Pushover(address: server.url()).send(PhoneMessage(title: "x"), with: access)
        guard case .failed(_, mayHaveArrived: true) = outcome else { Issue.record("A partial reply settled delivery"); return }
        #expect(server.requests.count == 1)
    }

    @Test func answers() async throws {
        func outcome(_ reply: Reply) async throws -> PhoneOutcome {
            let server = try TestServer { _ in reply }
            defer { #expect(server.requests.count == 1, "nothing is tried again in here") }
            return await Pushover(address: server.url()).send(PhoneMessage(title: "x"), with: access)
        }
        #expect(try await outcome(.text(#"{"status":1,"request":"647d2300-702c-4b38-8b2f-d56326ae460b"}"#)) == .delivered)
        #expect(try await outcome(.text(#"{"status":0,"errors":["something is wrong"]}"#)) == .refused("Pushover says: something is wrong."))
        #expect(try await outcome(.text(#"{"status":0}"#)) == .refused("Pushover turned it down (200)."))
        #expect(try await outcome(.text(#"{"user":"invalid","errors":["user identifier is invalid"],"status":0,"request":"5042853c"}"#, status: 400)) == .refused("Pushover says: user identifier is invalid."))
        #expect(try await outcome(.text(#"{"errors":["token \#(access.token) is not known for \#(access.user)"],"status":0}"#, status: 400)) == .refused("Pushover says: token … is not known for …."), "codes are never repeated")
        #expect(try await outcome(.text("<html>no</html>", status: 403)) == .refused("Pushover turned it down (403)."))
        #expect(try await outcome(.text(#"{"status":0,"errors":["over the limit"]}"#, status: 429)) == .refused("This month’s messages are used up. Pushover counts from zero again on the 1st."))
        for status in [408, 503] { #expect(try await outcome(.text("", status: status)) == .failed("Pushover isn’t working right now (\(status)).", mayHaveArrived: false)) }
        for status in [500, 502, 504, 302, 204] { #expect(try await outcome(.text("", status: status)) == .failed("Pushover isn’t working right now (\(status)).", mayHaveArrived: true)) }
        for garbage in ["", "OK", "<html>Welcome to the hotel</html>", "[1]", #"{"request":"x"}"#, "{"] { #expect(try await outcome(.text(garbage)) == .failed("Pushover isn’t working right now (200).", mayHaveArrived: true), "\(garbage)") }
        #expect(try await outcome(.text(#"{"status":1}"#, status: 500)) == .failed("Pushover isn’t working right now (500).", mayHaveArrived: true), "a yes that comes with an error is none")
    }

    /// Should an answer ever repeat what Verso has sent, nobody gets to read a code in it, not even a part of one.
    @Test func codesAreNeverRepeated() throws {
        func said(_ reasons: String...) throws -> String {
            let body = try JSONSerialization.data(withJSONObject: ["status": 0, "errors": reasons])
            guard case .refused(let why) = Pushover.outcome(400, body, hiding: access) else { throw CheckProblem("It is a refusal") }
            return why
        }
        let codes = [access.token, access.user, access.key]
        /// Six letters in a row of any code, whatever their case.
        func pieces(_ text: String) -> Set<String> { let text = Array(text.lowercased()); return Set(text.indices.dropLast(5).map { String(text[$0..<$0 + 6]) }) }
        let secret = codes.map(pieces).reduce(Set()) { $0.union($1) }
        #expect(!pieces("xx" + access.token.dropFirst(3).prefix(6).uppercased() + "yy").isDisjoint(with: secret), "(such a search does find something)")

        func encoded(_ code: String, _ sign: String = "%") -> String { code.utf8.map { sign + String(format: "%02X", $0) }.joined() }
        let disguises: [(String, (String) -> String)] = [
            ("as it is", { $0 }), ("in capitals", { $0.uppercased() }), ("in small letters", { $0.lowercased() }), ("percent-encoded", { encoded($0) }), ("encoded in small letters", { encoded($0).lowercased() }),
            ("encoded in part", { encoded(String($0.prefix(4))) + $0.dropFirst(4) }), ("encoded twice", { encoded($0, "%25") }), ("next to something that isn’t encoded properly", { "%zz" + encoded($0) + "%" }),
            ("the first half", { String($0.prefix($0.count / 2)) }), ("the last half", { String($0.suffix($0.count / 2)) }), ("within a word", { "id" + $0 + "x" }),
        ]
        for code in codes {
            for (name, disguise) in disguises { #expect(try said("The code \(disguise(code)) is not valid") == "Pushover says: The code … is not valid.", "\(name)") }
            for sign in ["=", ":", "_", "/", "\"", "-"] { #expect(try said("a\(sign)\(code)\(sign)b") == "Pushover says: a\(sign)…\(sign)b.", "after “\(sign)”") }
            // Wherever the reason is cut off
            for length in 0...130 {
                let why = try said(String(repeating: ".", count: length) + code + " is not valid", code)
                #expect(pieces(why).isDisjoint(with: secret), "after \(length) others: \(why)")
            }
        }
        // What it really says stays as it is.
        for reason in ["application token is invalid, see https://pushover.net/api", "user identifier is not a valid user, group, or subscribed user key", "message cannot be blank", "100% of 10000 messages used, internationalization is off", "expected %d, got %zz"] {
            #expect(try said(reason) == "Pushover says: \(reason).")
        }
        #expect(try said(String(repeating: "a long story ", count: 30)).count < 150, "and doesn’t get too long")
    }

    /// Whether it may have arrived is not guessed from the kind of error. What counts is whether any of it has left.
    @Test func brokenConnections() async throws {
        let gate = Gate()
        defer { gate.open() }
        let server = try TestServer { $0.path == "/silent" ? Reply(gate: gate) : .hangUp }, message = PhoneMessage(title: "x")
        // Only as impatient as it has to be, or a busy Mac looks like a silent server.
        func send(_ address: String, silence: Double = 20) async -> PhoneOutcome { await Pushover(address: address, silence: silence, total: silence * 2).send(message, with: access) }
        #expect(await send(server.url("/silent"), silence: 2) == .failed("It took longer than 2 seconds to answer.", mayHaveArrived: true), "it was sent, and there was no answer")
        #expect(await send(server.url("/drop")) == .failed("The connection dropped.", mayHaveArrived: true))
        #expect(server.requests.count == 2)
        // This server knows nothing of encryption and never answers the greeting.
        #expect(await send("https://127.0.0.1:\(server.port)/", silence: 2) == .failed("It took longer than 2 seconds to answer.", mayHaveArrived: false), "without a secure connection nothing has left")
        // Only the system could take port 1, so nobody ever answers there.
        #expect(await send("http://127.0.0.1:1/") == .failed("The server refused the connection.", mayHaveArrived: false))
        #expect(Pushover.outcome(URLError(.notConnectedToInternet), hasLeft: false) == .failed("This Mac is offline.", mayHaveArrived: false))
        if case .failed(let why, _) = Pushover.outcome(URLError(.unknown), hasLeft: true) { #expect(!why.hasSuffix("..") && why.hasSuffix(".")) } else { Issue.record("an unknown error is one that passes") }
    }

    /// Right before the Mac sleeps, the main thread does nothing but hold that up until this is through.
    @Test @MainActor func needsNothingFromTheMainThread() throws {
        let server = try TestServer { _ in Reply(body: Data(#"{"status":1}"#.utf8), pause: 0.1) }, line = Pushover(address: server.url()), group = DispatchGroup(), outcome = Mutex<PhoneOutcome?>(nil)
        final class SlowSecrets: Secrets {
            func entry(for watch: Int) -> SecretEntry?? { nil }
            func headers(for watch: Int, at address: String) -> [String: String]? {
                Thread.sleep(forTimeInterval: 0.05)
                return ["user": access.user, "token": access.token, "key": access.key]
            }
            func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool { false }
            func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { false }
        }
        group.enter()
        Task.detached {
            defer { group.leave() }
            guard case .ready(let kept) = SlowSecrets().phone else { return }
            let result = await line.send(Self.secretWords, with: kept)
            outcome.withLock { $0 = result }
        }
        #expect(group.wait(timeout: .now() + 5) == .success && outcome.withLock { $0 } == .delivered)
    }

    @Test func staysWhereItIs() async throws {
        let other = try TestServer { _ in .text(#"{"status":1}"#) }, elsewhere = other.url("/1/messages.json")
        let server = try TestServer { request in
            let status = Int(request.path.dropFirst()) ?? 302
            return Reply(status: status, headers: ["Location": status == 303 ? "/1/messages.json" : elsewhere, "Set-Cookie": "id=1; Path=/", "Cache-Control": "max-age=3600"])
        }
        for status in [301, 302, 303, 307, 308] {
            let line = Pushover(address: server.url("/\(status)"))
            for _ in 0..<2 { #expect(await line.send(Self.secretWords, with: access) == .failed("Pushover isn’t working right now (\(status)).", mayHaveArrived: true)) }
        }
        #expect(other.requests.isEmpty, "the access goes nowhere else")
        #expect(server.requests.map(\.path) == ["/301", "/301", "/302", "/302", "/303", "/303", "/307", "/307", "/308", "/308"], "each is asked once every time, and nothing is kept")
        #expect(server.requests.allSatisfy { $0.headers["cookie"] == nil && $0.method == "POST" })
    }
}
