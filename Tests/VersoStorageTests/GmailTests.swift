import Darwin
import Foundation
import Network
import Synchronization
import Testing
@testable import VersoCore

/// Nobody's account.
private let address = "anna@example.com", password = "abcd efgh ijkl mnop"

private let tookTooLong = MailTrouble.failed("It took longer than 20 seconds to answer"), dropped = MailTrouble.failed("The connection dropped")
private let calledOff = MailTrouble.failed("It was called off"), notWorking = MailTrouble.failed("Gmail isn’t working right now")
private let senseless = MailTrouble.failed("It didn’t answer the way Gmail does"), ended = MailTrouble.failed("Gmail ended the connection")

// MARK: - The other side

/// A small mail server on 127.0.0.1 that says exactly what a test wants it to, and writes down every line it hears.
private final class PostOffice: @unchecked Sendable {
    /// How what it says is cut up on its way.
    enum Cut: CaseIterable, Sendable { case nowhere, everywhere, anywhere }

    struct Reply: Sendable {
        /// Hanging up lets everything that was said arrive first. Breaking off may lose the end of it.
        enum Next: Sendable { case listen, hangUp, breakOff, sayNothing }
        /// Goes out as it is.
        var news: [UInt8] = []
        /// Follows after the mark of the question. nil when that doesn't count as answered yet.
        var end: String? = "OK Success"
        var next = Next.listen
        /// Sends no more than this much of it.
        var share = 1.0
        /// Waits this long before every single byte.
        var pause = 0.0

        static func say(_ news: String, _ end: String? = "OK Success") -> Reply { Reply(news: Array(news.utf8), end: end) }
    }

    struct Visit: Sendable { var heard: [String] = [], isOver = false, tooEarly = false }
    /// `heard` is every line so far on this connection. Empty is for the greeting, because the server speaks first.
    typealias Script = @Sendable (_ heard: [String]) -> Reply

    let port: UInt16
    private let door: any DispatchSourceRead, script: Script, cut: Cut
    private let seen = Mutex<[Visit]>([])

    init(_ cut: Cut = .nowhere, _ script: @escaping Script) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        var place = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        (place.sin_family, place.sin_addr.s_addr) = (sa_family_t(AF_INET), inet_addr("127.0.0.1"))
        let bound = withUnsafeMutablePointer(to: &place) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        guard listener >= 0, bound, listen(listener, 256) == 0 else { throw POSIXError(.EADDRINUSE) }
        (port, self.script, self.cut) = (UInt16(bigEndian: place.sin_port), script, cut)
        door = DispatchSource.makeReadSource(fileDescriptor: listener, queue: DispatchQueue(label: "verso.test.post"))
        door.setEventHandler { [weak self] in
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            guard let self else { close(client); return }
            Thread.detachNewThread { self.serve(client) }
        }
        // Only here is it certain that nobody uses the number any more.
        door.setCancelHandler { close(listener) }
        door.activate()
    }

    deinit { door.cancel() }

    var visits: [Visit] { seen.withLock { $0 } }
    /// Every line of the latest visit.
    var heard: [String] { visits.last?.heard ?? [] }

    private func serve(_ client: Int32) {
        let number = seen.withLock { $0.append(Visit()); return $0.count - 1 }
        defer { close(client); seen.withLock { $0[number].isOver = true } }
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(client, F_SETFD, FD_CLOEXEC)
        var heard: [String] = [], mark = "", isText = false, input: [UInt8] = [], buffer = [UInt8](repeating: 0, count: 16 * 1024), random = SeededRandom(UInt64(number))
        /// Waits for a line and writes it down. Returns false once there won't be any more.
        func listen() -> Bool {
            while true {
                if let end = input.firstIndex(of: 10) {
                    // Without the CR, which has to be there.
                    let line = String(decoding: input[..<end].dropLast(), as: UTF8.self)
                    input.removeSubrange(...end)
                    // The rest of a question has no mark of its own.
                    if !isText { mark = String(line.prefix { $0 != " " }) }
                    isText = !isText && line.wholeMatch(of: /.*\{\d+\}/) != nil
                    heard.append(line)
                    let isEarly = isText && !input.isEmpty
                    seen.withLock { [heard] in $0[number].heard = heard; if isEarly { $0[number].tooEarly = true } }
                    return true
                }
                let count = Darwin.read(client, &buffer, buffer.count)
                guard count > 0 else { return false }
                input += buffer[..<count]
            }
        }
        while true {
            let reply = script(heard), all = reply.news + (reply.end.map { Array("\(mark) \($0)\r\n".utf8) } ?? [])
            guard send(all.prefix(Int(Double(all.count) * reply.share)), reply.pause, to: client, &random) else { return }
            switch reply.next {
            case .listen: guard listen() else { return }
            case .breakOff:
                var atOnce = linger(l_onoff: 1, l_linger: 0)
                setsockopt(client, SOL_SOCKET, SO_LINGER, &atOnce, socklen_t(MemoryLayout<linger>.size))
                return
            case .hangUp, .sayNothing:
                if reply.next == .hangUp { shutdown(client, SHUT_WR) }
                while listen() {}
                return
            }
        }
    }

    private func send(_ bytes: ArraySlice<UInt8>, _ pause: Double, to client: Int32, _ random: inout SeededRandom) -> Bool {
        var rest = bytes
        while !rest.isEmpty {
            if pause > 0 { usleep(UInt32(pause * 1e6)) }
            let size = switch cut { case .nowhere: pause > 0 ? 1 : rest.count; case .everywhere: 1; case .anywhere: Int.random(in: 1...60, using: &random) }
            let count = rest.prefix(size).withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            guard count > 0 else { return false }
            rest = rest.dropFirst(count)
        }
        return true
    }
}

private typealias Reply = PostOffice.Reply

/// An inbox, the way Gmail talks about it.
private struct Inbox: Sendable {
    struct Letter: Sendable {
        var uid: Int, id: UInt64, thread: UInt64, date = "24-Dec-2026 09:30:00 +0530", header: [UInt8]
        init(_ uid: Int, from sender: String = "Anna Schmidt <anna@example.com>", _ subject: String = "Hello") {
            (self.uid, id, thread, header) = (uid, 1_800_000_000_000_000_000 + UInt64(uid), 1_700_000_000_000_000_000 + UInt64(uid), Array("From: \(sender)\r\nSubject: \(subject)\r\n\r\n".utf8))
        }
    }
    var letters: [Letter]
    /// What the first question finds, and the one about people.
    var found: [Int], fromPeople: [Int] = []
    /// Something nobody asked for. It comes before, between and after everything else.
    var chatter: [UInt8] = []

    init(_ letters: [Letter], found: [Int]? = nil, fromPeople: [Int] = []) { (self.letters, self.found, self.fromPeople) = (letters, found ?? letters.map(\.uid), fromPeople) }

    static let hello = Reply.say("* OK Gimap ready for requests from 127.0.0.1 d9443c01a7336mb\r\n", nil)
    static let small = Inbox([Letter(7, "First"), Letter(8, "Second"), Letter(9, from: "Ben <ben@example.com>", "Third")], found: [7, 8], fromPeople: [8, 9])

    func reply(_ heard: [String]) -> Reply {
        guard let last = heard.last else { return Self.hello }
        // The numbers of the mails it is about.
        let uids = Set(last.split(separator: " ").dropFirst(3).first?.split(separator: ",").compactMap { Int($0) } ?? [])
        let asked = letters.filter { uids.contains($0.uid) }.sorted { $0.uid < $1.uid }
        func numbers(_ uids: [Int]) -> String { "* SEARCH" + uids.map { " \($0)" }.joined() + "\r\n" }
        func each(_ answer: (Letter) -> [UInt8]) -> Reply { Reply(news: chatter + asked.flatMap { answer($0) + chatter }) }
        var reply: Reply = switch true {
        case last.contains(" LOGIN "): .say("* CAPABILITY IMAP4rev1 UNSELECT IDLE NAMESPACE QUOTA ID XLIST CHILDREN X-GM-EXT-1 UIDPLUS COMPRESS=DEFLATE ENABLE MOVE CONDSTORE ESEARCH UTF8=ACCEPT\r\n", "OK \(address) authenticated (Success)")
        case last.hasSuffix(" EXAMINE INBOX"): .say("* FLAGS (\\Answered \\Flagged \\Draft \\Deleted \\Seen $NotPhishing $Phishing)\r\n* OK [PERMANENTFLAGS ()] Flags permitted.\r\n* OK [UIDVALIDITY 1] UIDs valid.\r\n* \(letters.count) EXISTS\r\n* 0 RECENT\r\n* OK [UIDNEXT 9000] Predicted next UID.\r\n* OK [HIGHESTMODSEQ 1234567]\r\n", "OK [READ-ONLY] INBOX selected. (Success)")
        case last.contains(" X-GM-RAW {"): .say("+ go ahead\r\n", nil)
        case last.hasPrefix("in:inbox ") && last.contains("{from:"): .say(numbers(fromPeople), "OK SEARCH completed (Success)")
        case last.hasPrefix("in:inbox "): .say(numbers(found), "OK SEARCH completed (Success)")
        case last.contains("X-GM-MSGID"): each { Array("* \($0.uid - 5) FETCH (X-GM-THRID \($0.thread) X-GM-MSGID \($0.id) UID \($0.uid) INTERNALDATE \"\($0.date)\")\r\n".utf8) }
        case last.contains("BODY.PEEK"): each { Array("* \($0.uid - 5) FETCH (UID \($0.uid) BODY[HEADER.FIELDS (FROM SUBJECT)] {\($0.header.count)}\r\n".utf8) + $0.header + Array(")\r\n".utf8) }
        case last.hasSuffix(" LOGOUT"): Reply(news: Array("* BYE LOGOUT Requested\r\n".utf8), end: "OK 73 good day (Success)", next: .hangUp)
        default: .say("", "BAD Unknown command")
        }
        if !chatter.isEmpty { reply.news = chatter + reply.news + (reply.end == nil ? [] : chatter) }
        return reply
    }

    /// Everything that is said in a look without anybody in particular, in one go.
    var everything: [UInt8] {
        let uids = found.sorted(by: >).map(String.init).joined(separator: ",")
        let questions = ["V1 LOGIN \"a\" \"b\"", "V2 EXAMINE INBOX", "V3 UID SEARCH CHARSET UTF-8 X-GM-RAW {9}", "in:inbox ", "V4 UID FETCH \(uids) (UID X-GM-MSGID)", "V5 UID FETCH \(uids) (UID BODY.PEEK)"]
        return Self.hello.news + zip(questions, ["V1", "V2", "", "V3", "V4", "V5"]).flatMap { question, mark in
            let reply = reply([question])
            return reply.news + (reply.end.map { Array("\(mark) \($0)\r\n".utf8) } ?? [])
        }
    }
}

/// Everything that may ever be said to Gmail. None of it changes anything there.
private func isHarmless(_ line: String) -> Bool {
    line.wholeMatch(of: /V\d+ (LOGIN "(\\.|[^"\\])*" "(\\.|[^"\\])*"|EXAMINE INBOX|UID SEARCH CHARSET UTF-8 X-GM-RAW \{\d+\}|UID FETCH \d+(,\d+)* \(UID (X-GM-MSGID X-GM-THRID INTERNALDATE|BODY\.PEEK\[HEADER\.FIELDS \(FROM SUBJECT\)\])\)|LOGOUT)/) != nil
}

private typealias Outcome = Result<MailLook, MailTrouble>

private func attempt(_ port: UInt16, _ address: String = address, _ password: String = password, _ picks: MailPicks = MailPicks(people: ["Ben"]), known: Set<String>? = [],
                     isSecure: Bool = false, silence: Double = 20, total: Double = 45) async -> Outcome {
    do { return .success(try await Gmail(host: "127.0.0.1", port: port, isSecure: isSecure, silence: silence, total: total).look(address, password: password, picks: picks, known: known)) } catch { return .failure(error) }
}

/// Looks once, and then makes sure of everything that is true of every look, however it went.
@discardableResult
private func look(_ office: PostOffice, _ picks: MailPicks = MailPicks(people: ["Ben"]), known: Set<String>? = [], silence: Double = 20, total: Double = 45, sourceLocation: SourceLocation = #_sourceLocation) async -> Outcome {
    let before = office.visits.count, outcome = await attempt(office.port, address, password, picks, known: known, silence: silence, total: total)
    // On a busy Mac, one that is in a hurry can have given up before anybody has opened the door.
    await expectGoodManners(office, before..<(outcome == .failure(tookTooLong) ? office.visits.count : before + 1), outcome, sourceLocation: sourceLocation)
    return outcome
}

/// Nothing but harmless questions, and in the end the connection is closed. How it went is left open for those who have seen
/// anything between everything and nothing.
private func expectGoodManners(_ office: PostOffice, _ which: Range<Int>, _ outcome: Outcome?, sourceLocation: SourceLocation = #_sourceLocation) async {
    guard await eventually("The connection is still open", sourceLocation: sourceLocation, { office.visits.count >= which.upperBound && office.visits[which].allSatisfy(\.isOver) }) else { return }
    let visits = office.visits[which]
    for visit in visits {
        for (i, line) in visit.heard.enumerated() {
            if i > 0, let size = visit.heard[i - 1].firstMatch(of: /\{(\d+)\}$/) { #expect(line.utf8.count == Int(size.1) && line.hasPrefix("in:inbox is:unread newer_than:7d "), sourceLocation: sourceLocation) }
            else { #expect(isHarmless(line), "“\(line)” is none of the things it may say", sourceLocation: sourceLocation) }
        }
        if outcome != nil { #expect(!visit.tooEarly, "it has to wait until the server is ready for the rest", sourceLocation: sourceLocation) }
    }
    switch outcome {
    case nil: break
    case .success: #expect(visits.allSatisfy { $0.heard.last?.hasSuffix(" LOGOUT") == true }, "it says goodbye", sourceLocation: sourceLocation)
    case .failure(let trouble):
        let words = "\(trouble)"
        for secret in [address, "anna", password, "abcd", "efgh", "BYE", "[ALERT]", "http"] { #expect(!words.contains(secret), "“\(words)” gives something away", sourceLocation: sourceLocation) }
    }
}

private func id(_ uid: Int) -> String { "\(1_800_000_000_000_000_000 + uid)" }
private func mail(_ uid: Int, from sender: String = "Anna Schmidt", _ subject: String = "Hello") -> Mail {
    Mail(id: id(uid), thread: "\(1_700_000_000_000_000_000 + uid)", sender: sender, subject: subject, date: Date(timeIntervalSince1970: 1_798_084_800))
}

/// `next` is where new ones begin at the next look. The first one that couldn't be read holds that back.
private func expected(_ uids: [Int], mails: [Mail], next: UInt32 = 9000) -> MailLook {
    var look = MailLook(ids: uids.map(id), mails: mails)
    look.order = MailOrder(validity: 1, next: next)
    look.uids = Dictionary(uniqueKeysWithValues: uids.map { (id($0), UInt32($0)) })
    return look
}

// MARK: - Looking

@Suite("Gmail", .timeLimit(.minutes(1)))
struct GmailTests {
    /// Every moment at which something can go wrong, by how much the server has heard until then. 0 is before the greeting.
    private static let steps = 0...8

    /// Says something else at one step, and otherwise what a real one would say.
    private static func office(_ cut: PostOffice.Cut = .nowhere, _ inbox: Inbox = .small, at step: Int, _ change: @escaping @Sendable (Reply) -> Reply) throws -> PostOffice {
        try PostOffice(cut) { heard in heard.count == step ? change(inbox.reply(heard)) : inbox.reply(heard) }
    }

    // MARK: What is asked

    /// The real one, which is only looked at and never used.
    @Test func whereItGoes() {
        let parts = Mirror(reflecting: Gmail()).children.map { "\($0.label ?? "") \($0.value)" }
        #expect(parts == ["host imap.gmail.com", "port 993", "isSecure true", "silence 20.0", "total 45.0"])
    }

    @Test(arguments: PostOffice.Cut.allCases) private func theWholeConversation(_ cut: PostOffice.Cut) async throws {
        let office = try PostOffice(cut) { Inbox.small.reply($0) }
        let result = await look(office, MailPicks(people: ["Zoë Müller", "ben@example.com"]), known: [id(8)])
        #expect(result == .success(expected([9, 8, 7], mails: [mail(9, from: "Ben", "Third"), mail(7, "First")])))
        #expect(office.visits.map(\.heard) == [[
            #"V1 LOGIN "anna@example.com" "abcdefghijklmnop""#,
            "V2 EXAMINE INBOX",
            "V3 UID SEARCH CHARSET UTF-8 X-GM-RAW {118}",
            "in:inbox is:unread newer_than:7d -category:promotions -category:social -category:updates -category:forums is:important",
            "V4 UID SEARCH CHARSET UTF-8 X-GM-RAW {77}",
            #"in:inbox is:unread newer_than:7d {from:"Zoë Müller" from:"ben@example.com"}"#,
            "V5 UID FETCH 9,8,7 (UID X-GM-MSGID X-GM-THRID INTERNALDATE)",
            "V6 UID FETCH 9,7 (UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])",
            "V7 LOGOUT",
        ]])
    }

    @Test func theOrderAtOpening() async throws {
        let office = try PostOffice { heard in
            if heard.count == 2 { return .say("* ok [uidnext 8] Next\r\n* OK [UIDVALIDITY 4294967295]\r\n") }
            if heard.count == 4 { return .say("* OK [UIDNEXT 10] Later\r\n* SEARCH 7 8\r\n") }
            return Inbox.small.reply(heard)
        }
        let found = try await look(office).get()
        #expect(found.order == MailOrder(validity: .max, next: 8) && found.uids[id(9)] == 9)
        for answer in ["", "* OK [UIDNEXT 8]\r\n", "* OK [UIDVALIDITY 4294967296]\r\n* OK [UIDNEXT 8]\r\n"] {
            let quiet = try Self.office(at: 2) { _ in .say(answer) }
            #expect(try await look(quiet).get().order == nil)
        }
    }

    /// It is there, but its words can't be had right now. The next look still has to take it for new.
    @Test func whatCouldNotBeReadStaysNew() async throws {
        let office = try PostOffice { heard in
            var inbox = Inbox.small
            if heard.last?.contains("BODY.PEEK") == true { inbox.letters.removeAll { $0.uid == 8 } }
            return inbox.reply(heard)
        }
        let found = try await look(office).get()
        #expect(found.ids == [id(9), id(7)] && found.order == MailOrder(validity: 1, next: 8))
        #expect(try await look(try PostOffice { Inbox.small.reply($0) }).get().order == MailOrder(validity: 1, next: 9000))
    }

    @Test(arguments: ["", "* OK [UIDNEXT 0]", "* OK [UIDNEXT +1]", "* OK [UIDNEXT 01]", "* OK [UIDNEXT 4294967296]", "* OK [UIDNEXT 2",
                      "* OK [UIDNEXT 3]x", "* NO [UIDNEXT 4]", "* 1 OK [UIDNEXT 4]", "* OK Soon [UIDNEXT 5]", "* OK [UIDNEXT 6 more]", "* OK [UIDNEXT 7]\r\n* OK [UIDNEXT 8]"])
    func noOrder(_ line: String) async throws {
        let office = try Self.office(at: 2) { _ in .say("* OK [UIDVALIDITY 1]\r\n\(line)\r\n") }
        #expect(try await look(office).get().order == nil)
    }

    @Test func whatItLooksFor() {
        let unread = "in:inbox is:unread newer_than:7d", rest = " -category:promotions -category:social -category:updates -category:forums"
        #expect(Gmail.questions(MailPicks()) == [unread + rest + " is:important"])
        #expect(Gmail.questions(MailPicks(isAll: true)) == [unread + rest])
        #expect(Gmail.questions(MailPicks(people: ["Anna Schmidt", "", "ben@example.com"])) == [unread + rest + " is:important", unread + #" {from:"Anna Schmidt" from:"ben@example.com"}"#])
        #expect(Gmail.questions(MailPicks(isAll: true, people: ["Anna"])) == [unread + rest, unread + #" {from:"Anna"}"#], "somebody whose mail Gmail takes for advertising still counts")
        for nobody in ["", " ", "\n", "\"\"", "{}", "( )", "-", "…", "\u{200B}", "“”"] { #expect(Gmail.questions(MailPicks(people: [nobody])).count == 1, "“\(nobody)” is nobody to look for") }
    }

    @Test func aNameIsOnlyAName() {
        for (typed, meant) in [
            (" Anna  Schmidt\n", "Anna Schmidt"), ("Anna\nSchmidt", "Anna Schmidt"), ("Anna\r\nV9 LOGOUT", "Anna V9 LOGOUT"), ("Anna\u{2028}Schmidt\0", "Anna Schmidt"),
            (#"Anna "Annie" Schmidt"#, "Anna Annie Schmidt"), ("“Anna” «Annie» 「Ann」", "Anna Annie Ann"), (#"x"} OR is:starred {""#, "x OR is:starred"), (#"back\slash\"#, "back slash"),
            ("Anna (work) [a] {b} <anna@example.com>", "Anna work a b anna@example.com"), ("Schmidt, Anna", "Schmidt, Anna"), ("O'Brien", "O'Brien"), ("O’Brien", "O’Brien"),
            ("Anna-Maria", "Anna-Maria"), ("ben+news_2@example.com", "ben+news_2@example.com"), ("ben@example.com\u{200B}", "ben@example.com"), ("\u{202E}Anna\u{202C}", "Anna"),
            ("Zoë Müller", "Zoë Müller"), ("अनन्या", "अनन्या"), ("क्\u{200D}ष", "क्\u{200D}ष"), ("王小明", "王小明"),
        ] { #expect(Gmail.plain(typed) == meant) }
    }

    @Test func signingIn() async throws {
        let office = try PostOffice { Inbox.small.reply($0) }
        func login(_ address: String, _ password: String) async -> String? {
            let before = office.visits.count
            _ = await attempt(office.port, address, password)
            return office.visits.count > before ? office.heard.first : nil
        }
        #expect(await login(" anna@example.com ", "abcd efgh ijkl mnop ") == #"V1 LOGIN "anna@example.com" "abcdefghijklmnop""#)
        #expect(await login("anna@example.com", "abcd\u{A0}efgh\u{2009}ijkl\u{3000}mnop") == #"V1 LOGIN "anna@example.com" "abcdefghijklmnop""#, "other spaces come along when it is copied")
        #expect(await login(#""anna"\@example.com"#, #"a"b\c{5}"#) == #"V1 LOGIN "\"anna\"\\@example.com" "a\"b\\c{5}""#)

        // What can't be right never leaves this Mac.
        for bad in ["", " ", "ännä@example.com", "anna@example.com\r\nV2 LOGOUT", "anna\n@example.com", "\tanna@example.com", "anna@example.com\0", "anna@example.com\u{7F}", "anna\u{A0}@example.com"] {
            #expect(await login(bad, password) == nil, "\(bad.debugDescription)")
            #expect(await attempt(office.port, bad) == .failure(.refused("Please check the address. It has to be the whole one, like name@gmail.com.")))
        }
        for bad in ["", "  ", "abcd\nefgh", "abcd efgh\r\n", "\tabcd", "abcdéfgh", "abcd\0", "\u{1B}abcd", "abcd\u{7F}", "abcd\u{200B}efgh", "🕷️"] {
            #expect(await login(address, bad) == nil, "\(bad.debugDescription)")
            #expect(await attempt(office.port, address, bad) == .failure(.refused("Please copy the app password once more. It is 16 letters and nothing else.")))
        }
        #expect(office.visits.count == 3)
    }

    // MARK: What comes of it

    @Test func theVeryFirstLook() async throws {
        let office = try PostOffice { Inbox.small.reply($0) }
        #expect(await look(office, known: nil) == .success(expected([9, 8, 7], mails: [mail(9, from: "Ben", "Third")])), "only the latest one is of interest")
        #expect(office.heard.contains("V6 UID FETCH 9 (UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])"), "and nothing is asked about the others")
        #expect(await look(office, MailPicks(), known: nil) == .success(expected([8, 7], mails: [mail(8, "Second")])))
        #expect(await look(office, MailPicks(), known: [id(7), id(8), "17"]) == .success(expected([8, 7], mails: [])))
        #expect(office.heard.count { $0.contains("BODY.PEEK") } == 0, "nothing new, nothing to ask")
    }

    @Test(arguments: ["* SEARCH\r\n", "* SEARCH \r\n", "* SEARCH 0\r\n", ""]) func nothingThere(_ answer: String) async throws {
        let office = try PostOffice { $0.last?.hasPrefix("in:inbox") == true ? .say(answer) : Inbox.small.reply($0) }
        #expect(await look(office, known: nil) == .success(expected([], mails: [])))
        #expect(office.heard.count { $0.contains("FETCH") } == 0)
    }

    @Test func neverMoreThanItHasTo() async throws {
        let letters = (1000..<1300).map { Inbox.Letter($0, "Number \($0)") }, inbox = Inbox(letters.shuffled(), found: (1000..<1250).shuffled(), fromPeople: (1200..<1300).shuffled())
        let office = try PostOffice(.anywhere) { inbox.reply($0) }, latest = (1100..<1300).reversed().map { $0 }
        #expect(await look(office) == .success(expected(latest, mails: latest.prefix(50).map { mail($0, "Number \($0)") })), "the latest ones, each of them once")
        // The older half is known already, and so is everything new but 60.
        let known = Set(latest.filter { $0 < 1200 || $0 % 5 > 2 }.map(id)), new = latest.filter { !known.contains(id($0)) }
        #expect(new.count == 60)
        #expect(await look(office, known: known) == .success(expected(latest, mails: new.prefix(50).map { mail($0, "Number \($0)") })))
    }

    @Test func whatIsGoneMeanwhile() async throws {
        func office(_ first: [Int], _ second: [Int], _ end: String = "OK Success") throws -> PostOffice {
            try PostOffice { heard in
                var inbox = Inbox.small, reply: Reply
                let isFetch = heard.last?.contains("FETCH") == true
                if isFetch { inbox.letters.removeAll { !(heard.last!.contains("BODY") ? second : first).contains($0.uid) } }
                reply = inbox.reply(heard)
                if isFetch { reply.end = end }
                return reply
            }
        }
        #expect(await look(try office([7, 9], [7, 9])) == .success(expected([9, 7], mails: [mail(9, from: "Ben", "Third"), mail(7, "First")], next: 8)))
        // If it comes back, or can be had again, it has to be news.
        #expect(await look(try office([7, 8, 9], [8])) == .success(expected([8], mails: [mail(8, "Second")], next: 7)))
        #expect(await look(try office([7, 8, 9], [8]), known: [id(7)]) == .success(expected([8, 7], mails: [mail(8, "Second")], next: 9)))
        #expect(await look(try office([], [])) == .success(expected([], mails: [], next: 7)))
        // This is what Google says when one of them is damaged. The others are fine.
        #expect(await look(try office([7, 8, 9], [7, 8], "NO Some messages could not be FETCHed (Failure)")) == .success(expected([8, 7], mails: [mail(8, "Second"), mail(7, "First")], next: 9)))
    }

    /// Answers can come in between at any time, and none of these has anything to do with what was asked.
    @Test(arguments: PostOffice.Cut.allCases) private func chatterInBetween(_ cut: PostOffice.Cut) async throws {
        var inbox = Inbox.small
        inbox.chatter = Array(["* 18 EXISTS", "* 3 EXPUNGE", "* 0 RECENT", "* 2 FETCH (FLAGS (\\Seen))", "* 3 FETCH (UID 8 FLAGS (\\Seen $Phishing))", "* 3 FETCH (UID 8 MODSEQ (917162500) FLAGS ())", "* OK [HIGHESTMODSEQ 99] still here",
                               "* OK see {5}", "* NO [ALERT] almost full", "* BAD something or other", "* CAPABILITY IMAP4rev1 IDLE", "* FLAGS (\\Answered)", "* LIST (\\HasNoChildren) \"/\" \"INBOX\"", "* STATUS INBOX (MESSAGES 5)",
                               "* 99999999999999999999999 EXISTS", "* 4 FETCH (X-GM-LABELS ({9}\r\n)\r\nV5 NO \"a)\\\" (b\" \\Inbox) UID 77)", "* ESEARCH (TAG \"V3\") UID ALL 1:5", "* 5 FETCH", "* 5 FETCH ()", "* 5 FETCH UID", "* FETCH (UID", "", "*", "* ",
                               "X9 OK somebody else’s", "V99 NO not yours either", "V BAD", "Grüße"].joined(separator: "\r\n").utf8) + Array("\r\n".utf8)
        let office = try PostOffice(cut) { [inbox] in $0.isEmpty ? Inbox.hello : inbox.reply($0) }
        #expect(await look(office) == .success(expected([9, 8, 7], mails: [mail(9, from: "Ben", "Third"), mail(8, "Second"), mail(7, "First")])))
    }

    @Test(arguments: PostOffice.Cut.allCases) private func sameThingSaidDifferently(_ cut: PostOffice.Cut) async throws {
        let office = try PostOffice(cut) { heard in
            guard let last = heard.last else { return Inbox.hello }
            if last.hasPrefix("in:inbox") { return .say(last.contains("{from:") ? "* SEARCH 10 (MODSEQ 917)\r\n* search 11\r\n" : "* SEARCH 7 8 \r\n* SEARCH\r\n* SEARCH 9 8 7\r\n") }
            if last.contains("X-GM-MSGID") {
                return .say("""
                    * 2 FETCH (INTERNALDATE {26}\r\n24-Dec-2026 09:30:00 +0530 FLAGS (\\Seen (a ")" b)) UID 7 X-GM-MSGID "\(id(7))" X-GM-THRID {19}\r\n1700000000000000007)\r
                    * 3 fetch (uid 8 x-gm-msgid \(id(8)) x-gm-thrid 1700000000000000008 internaldate "24-Dec-2026 04:00:00 +0000" envelope NIL)\r
                    * 4 FETCH (UID 9 X-GM-MSGID \(id(9)))\r
                    * 4 FETCH (UID 9 X-GM-THRID 1700000000000000009 INTERNALDATE "23-Dec-2026 20:00:00 -0800" X NIL)\r
                    * 5 FETCH (UID 10 X-GM-MSGID NIL X-GM-THRID 5 INTERNALDATE "24-Dec-2026 04:00:00 +0000")\r
                    * 6 FETCH (UID 11 X-GM-MSGID 18446744073709551616 X-GM-THRID 5 INTERNALDATE "24-Dec-2026 04:00:00 +0000")\r

                    """)
            }
            if last.contains("BODY.PEEK") {
                return .say("""
                    * 2 FETCH (BODY[HEADER.FIELDS ("FROM" "SUBJECT")]<0> "Subject: \\"Quoted\\" and \\\\ so on" UID 7)\r
                    * 3 FETCH (BODY[HEADER.FIELDS ({4}\r\nFROM SUBJECT)] {29}\r\nSubject: )]} "\r\nFrom: Ben\r\n\r\n UID 8 FLAGS ())\r
                    * 4 FETCH (flags () uid 9 body[header.fields (from subject)] {0}\r\n)\r

                    """)
            }
            return Inbox.small.reply(heard)
        }
        #expect(await look(office) == .success(expected([9, 8, 7], mails: [mail(9, from: "Somebody", ""), mail(8, from: "Ben", ")]} \""), mail(7, from: "Somebody", "\"Quoted\" and \\ so on")], next: 10)))
    }

    @Test func whatMakesNoSenseIsLeftOut() async throws {
        var inbox = Inbox([Inbox.Letter(5), Inbox.Letter(6), Inbox.Letter(7), Inbox.Letter(8), Inbox.Letter(9)])
        for (i, date) in ["", "yesterday", "32-Dec-2026 09:30:00 +0530", " 4-Dec-2026 09:30:00 +0530"].enumerated() { inbox.letters[i].date = date }
        inbox.letters[4].id = inbox.letters[3].id
        let office = try PostOffice { [inbox] in inbox.reply($0) }, found = try await look(office).get()
        #expect(found.mails.map(\.id) == [id(8)] && found.ids == [id(8)], "a number belongs to one mail only")
        // One that says NIL has nothing to show.
        let empty = try PostOffice { $0.last?.contains("BODY.PEEK") == true ? .say("* 1 FETCH (UID 8 BODY[HEADER.FIELDS (FROM SUBJECT)] NIL)\r\n") : Inbox.small.reply($0) }
        #expect(await look(empty, known: [id(7), id(9)]) == .success(expected([9, 7], mails: [], next: 8)))
    }

    // MARK: Trouble

    private static let passing = MailTrouble.failed("Gmail isn’t letting anybody in right now"), wrong = MailTrouble.refused("Gmail doesn’t accept this app password. Changing your Google password ends all of them, so make a new one.")
    private static let isOff = MailTrouble.refused("IMAP is switched off for this account. If it is one from work, ask whoever looks after it.")
    private static let browser = MailTrouble.refused("Google wants you to sign in to this account in your browser once.")

    /// What Google really says, as far as others have written it down.
    @Test(arguments: [
        ("", "NO [ALERT] Application-specific password required: https://support.google.com/accounts/answer/185833 (Failure)", .refused("Google wants an app password here, not your usual one.")),
        ("", "NO [ALERT] Your account is not enabled for IMAP use. Please visit your Gmail settings page and enable your account for IMAP access. (Failure)", isOff),
        ("", "NO [ALERT] IMAP access is disabled for your domain. Please contact your domain administrator for questions about this feature. (Failure)", isOff),
        ("* NO [WEBALERT https://accounts.google.com/signin/continue?sarp=1&scc=1&plt=AKgnsbs] Web login required.\r\n", "NO [ALERT] Please log in via your web browser: https://support.google.com/mail/accounts/answer/78754 (Failure)", browser),
        ("* NO [WEBALERT https://accounts.google.com/signin/continue?sarp=1] \(address)\r\n", "NO Failure", browser),
        ("", "NO [ALERT] Please log in via your web browser: https://support.google.com/mail/accounts/answer/78754 (Failure)", browser),
        ("", "NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)", wrong), ("", "NO [ALERT] Invalid credentials (Failure)", wrong), ("", "no \(address): who is that?", wrong), ("", "NO", wrong),
        ("", "NO [ALERT] Too many simultaneous connections. (Failure)", passing), ("", "NO [UNAVAILABLE] Please try again (Failure)", passing), ("", "NO [OVERQUOTA] Slow down (Failure)", passing),
        ("", "NO [ALERT] Account exceeded command or bandwidth limits. (Failure)", passing), ("", "NO System Error (Failure)", passing), ("", "NO [ALERT] Temporary authentication failure", passing),
        ("", "BAD Could not parse command for \(address)", notWorking),
    ] as [(String, String, MailTrouble)]) func whyItIsNotLetIn(_ news: String, _ end: String, _ trouble: MailTrouble) async throws {
        for cut in PostOffice.Cut.allCases {
            let office = try Self.office(cut, at: 1) { _ in .say(news, end) }
            #expect(await look(office) == .failure(trouble), "\(end)")
            #expect(office.heard.count == 1, "nothing is tried again")
        }
    }

    @Test(arguments: steps) func saysNo(at step: Int) async throws {
        for end in ["NO [ALERT] Something about \(address) (Failure)", "BAD Could not parse command"] {
            let office = try Self.office(at: step) { _ in step == 0 ? .say("* \(end)\r\n", nil) : .say("", end) }
            #expect(await look(office) == .failure(step == 0 ? senseless : step == 1 && end.hasPrefix("NO") ? Self.wrong : notWorking), "\(end)")
            #expect(office.heard.count == step, "and nothing more is asked")
        }
    }

    @Test(arguments: steps) func endsIt(at step: Int) async throws {
        for next in [Reply.Next.hangUp, .listen] {
            let office = try Self.office(at: step) { _ in Reply(news: Array("* BYE System shutting down, \(address)\r\n".utf8), end: nil, next: next) }
            #expect(await look(office) == .failure(step == 0 ? notWorking : ended))
        }
    }

    @Test(arguments: steps) func hangsUp(at step: Int) async throws {
        for (share, next) in [(0, .hangUp), (0.5, .hangUp), (0, .breakOff), (0.5, .breakOff)] as [(Double, Reply.Next)] {
            let office = try Self.office(at: step) { var reply = $0; (reply.share, reply.next) = (share, next); return reply }
            #expect(await look(office) == .failure(dropped), "after \(share) of the answer")
            #expect(office.heard.count == step)
        }
    }

    @Test(arguments: steps) func goesQuiet(at step: Int) async throws {
        for share in [0, 0.5] {
            let office = try Self.office(at: step) { var reply = $0; (reply.share, reply.next) = (share, .sayNothing); return reply }
            #expect(await look(office, silence: 0.25) == .failure(tookTooLong), "after \(share) of the answer")
        }
    }

    @Test(arguments: steps) func saysGoOnWithoutBeingAsked(at step: Int) async throws {
        // Where it is right to say that, it says that all is done, and nobody has asked for anything yet.
        let office = try Self.office(at: step) { $0.end == nil && step > 0 ? .say("") : .say("+ idling\r\n") }
        #expect(await look(office) == .failure(senseless))
    }

    @Test func neverQuietAndNeverDone() async throws {
        let office = try Self.office(at: 2) { _ in Reply(news: Array(repeating: Array("* OK Still busy\r\n".utf8), count: 500).flatMap { $0 }, end: nil, next: .sayNothing, pause: 0.005) }, start = ContinuousClock.now
        #expect(await look(office, total: 0.5) == .failure(tookTooLong))
        #expect(ContinuousClock.now - start < .seconds(15), "it doesn’t wait for silence")
    }

    /// What counts is how long nothing was heard, and not how long it takes altogether.
    @Test func slowIsNotSilent() async throws {
        // On a Mac that is busy with other things it may really be silent for a moment, so it gets another chance with more time.
        for silence in [0.4, 1.5, 6] {
            let office = try Self.office(at: 1) { var reply = $0; reply.pause = silence / 150; return reply }, start = ContinuousClock.now
            guard case .success(let look) = await look(office, silence: silence) else { continue }
            #expect(look.ids.count == 3 && ContinuousClock.now - start > .seconds(silence), "it took longer than that")
            return
        }
        Issue.record("It gives up although something is coming in all the time")
    }

    @Test func nobodyThere() async throws {
        // Only the system could take port 1, so nobody ever answers there.
        #expect(await attempt(1) == .failure(.failed("The server refused the connection")))
        #expect(await attempt(1, isSecure: true) == .failure(.failed("The server refused the connection")))
        for error in [NWError.posix(.ENETDOWN), .posix(.ENETUNREACH)] { #expect(Gmail.explain(error) == .offline) }
        for (error, words) in [(nil, "The connection dropped"), (.posix(.ECONNRESET), "The connection dropped"), (.posix(.ENODATA), "The connection dropped"), (.posix(.ETIMEDOUT), "It took longer than 20 seconds to answer"),
                               (.posix(.EHOSTUNREACH), "The server refused the connection"), (.dns(-65554), "The address couldn’t be found"), (.tls(-9836), "The secure connection failed")] as [(NWError?, String)] {
            #expect(Gmail.explain(error) == .failed(words))
            #expect(Gmail.explain(error, isOnline: false) == .offline, "whatever it is, there is no connection")
        }
    }

    /// Without encryption nothing is said at all.
    @Test func onlySpeaksInPrivate() async throws {
        let office = try PostOffice { _ in Inbox.hello }, outcome = await attempt(office.port, isSecure: true)
        #expect(outcome == .failure(.failed("The secure connection failed")))
        #expect(office.visits.allSatisfy { !$0.heard.contains { $0.contains("LOGIN") || $0.contains("anna") } })
    }

    /// Whoever can't prove to be who they say is told nothing, least of all the password.
    @Test func strangersAreToldNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "verso-mail-\(UUID().uuidString)", directoryHint: .isDirectory), openssl = URL(filePath: "/usr/bin/openssl")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String) -> URL { folder.appending(path: name) }
        try launch(openssl, ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", file("pem").path, "-outform", "DER", "-out", file("certificate").path, "-days", "2", "-subj", "/CN=127.0.0.1"])
        try launch(openssl, ["rsa", "-in", file("pem").path, "-outform", "DER", "-out", file("key").path])
        // Put together in memory. The Keychain has nothing to do with it.
        let key = try #require(SecKeyCreateWithData(Data(contentsOf: file("key")) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, nil))
        let certificate = try #require(SecCertificateCreateWithData(nil, Data(contentsOf: file("certificate")) as CFData)), identity = try #require(SecIdentityCreate(nil, certificate, key).flatMap { sec_identity_create($0) })

        let queue = DispatchQueue(label: "verso.test.stranger"), heard = Collector<String>(), tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        let parameters = NWParameters(tls: tls)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let stranger = try NWListener(using: parameters)
        stranger.newConnectionHandler = { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1000) { data, _, _, _ in
                if let data { heard.add(String(decoding: data, as: UTF8.self)) }
                connection.cancel()
            }
            connection.start(queue: queue)
            connection.send(content: Data("* OK Gimap ready\r\n".utf8), completion: .contentProcessed { _ in })
        }
        stranger.start(queue: queue)
        defer { stranger.cancel() }
        await eventually("It isn’t there") { stranger.state == .ready }
        let port = try #require(stranger.port)
        #expect(await attempt(port.rawValue, isSecure: true) == .failure(.failed("The secure connection failed")))

        // Somebody who doesn’t look at the certificate can talk to it, so that was the reason.
        let careless = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(careless.securityProtocolOptions, { _, _, done in done(true) }, queue)
        let connection = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: careless))
        connection.start(queue: queue)
        connection.send(content: Data("Is anybody there?".utf8), completion: .contentProcessed { _ in })
        await eventually("It doesn’t listen") { heard.count > 0 }
        connection.cancel()
        #expect(heard.all == ["Is anybody there?"], "and that is all it has ever heard")
    }

    // MARK: Too much of it

    /// Anybody can send a mail like that. It must not keep the others from being seen.
    @Test func anEndlessSubject() async throws {
        var inbox = Inbox.small
        for i in 0..<2 { inbox.letters[i].header = Array("From: Anna <anna@example.com>\r\nSubject: \(String(repeating: "all work and no play ", count: 25_000))\r\n\r\n".utf8) }
        let office = try PostOffice { [inbox] in inbox.reply($0) }, mails = try await look(office).get().mails
        #expect(mails.map(\.sender) == ["Ben", "Anna", "Anna"] && mails.map(\.subject.count) == [5, 200, 200])
        #expect(mails.last?.subject.hasPrefix("all work and no play all work") == true && mails.last?.subject.hasSuffix("…") == true)
    }

    // Only the names reach the log: a line of a million characters stalls GitHub.
    private static let endless = ["no end": "* OK " + String(repeating: "x", count: 1_100_000), "too many": String(repeating: "* OK Hello\r\n", count: 200_000), "too many numbers": "* SEARCH" + String(repeating: " 7", count: 600_000) + "\r\n",
                                  "too long": "* 1 FETCH (BODY[] {2100000}\r\n", "impossible": "* 1 FETCH (BODY[] {99999999999999999999999}\r\n", "a zero": "* SEARCH 7\0 8\r\n",
                                  "too much at once": String(repeating: "* 1 FETCH (UID 7 X {60000}\r\n\(String(repeating: "x", count: 60_000)))\r\n", count: 40)]

    @Test(arguments: endless.keys.sorted())
    func tooMuch(_ name: String) async throws {
        let answer = try #require(Self.endless[name])
        let office = try Self.office(at: 4) { _ in .say(answer) }
        #expect(await look(office) == .failure(senseless), "\(name)")
    }

    @Test func aLotButNotTooMuch() async throws {
        let brackets = String(repeating: "(", count: 100_000), empty = String(repeating: " {0}\r\n", count: 20_000)
        for answer in ["* 1 FETCH (UID 7 FLAGS \(brackets)\r\n", "* 1 FETCH \(brackets))\r\n", "* 1 FETCH (BODY[\(brackets) UID 7)\r\n", "* 1 FETCH (UID 7 X\(empty))\r\n", "* 1 FETCH (UID 7 X \"\(brackets)\r\n", "* OK \(brackets)\r\n", String(repeating: "\r\n", count: 20_000)] {
            for step in [4, 7, 8] {
                let office = try Self.office(at: step) { var reply = $0; reply.news = Array(answer.utf8) + reply.news; return reply }
                #expect(try await look(office).get().mails.map(\.subject) == ["Third", "Second", "First"], "\(answer.prefix(30))")
            }
        }
    }

    /// Each of them is allowed two megabytes, and not all of them together.
    @Test func onlyOneAnswerAtATimeCounts() async throws {
        let long = Array("* OK \(String(repeating: "Hello ", count: 100_000))\r\n* OK \(String(repeating: "again ", count: 100_000))\r\n".utf8)
        let office = try PostOffice { heard in
            var reply = Inbox.small.reply(heard)
            if [1, 2].contains(heard.count) { reply.news = long + reply.news }
            return reply
        }
        #expect(try await look(office).get().mails.count == 3)
    }

    // MARK: Called off, and side by side

    @Test(arguments: steps) func stopsAtOnce(at step: Int) async throws {
        let office = try Self.office(at: step) { var reply = $0; (reply.share, reply.next) = (0.5, .sayNothing); return reply }, task = Task { await attempt(office.port) }
        await eventually("It hasn’t come that far") { office.visits.first?.heard.count == step }
        let start = ContinuousClock.now
        task.cancel()
        let outcome = await task.value
        #expect(outcome == .failure(calledOff) && ContinuousClock.now - start < .seconds(10), "nobody has to wait for that")
        await expectGoodManners(office, 0..<1, outcome)
        #expect(office.heard.count == step, "and not another word is said")
    }

    @Test func calledOffBeforeItBegins() async throws {
        let office = try PostOffice { Inbox.small.reply($0) }
        #expect(await Task { withUnsafeCurrentTask { $0?.cancel() }; return await attempt(office.port) }.value == .failure(calledOff))
        #expect(office.visits.isEmpty)
    }

    @Test func calledOffAtAnyMoment() async throws {
        let office = try PostOffice(.anywhere) { Inbox.small.reply($0) }, whole = await look(office)
        #expect((try? whole.get().mails.count) == 3)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<150 {
                group.addTask {
                    let task = Task { await attempt(office.port) }
                    try? await Task.sleep(for: .microseconds(i * 60))
                    task.cancel()
                    let outcome = await task.value
                    #expect(outcome == whole || outcome == .failure(calledOff), "all of it or nothing")
                }
            }
        }
        await expectGoodManners(office, 0..<office.visits.count, nil)
    }

    @Test func manyAtOnceDontMixUp() async throws {
        let office = try PostOffice(.anywhere) { heard in
            let number = heard.first?.firstMatch(of: /anna(\d+)@/).flatMap { Int($0.1) } ?? 0
            return Inbox([Inbox.Letter(100 + number, "For \(number)")]).reply(heard)
        }
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<60 { group.addTask { #expect(await attempt(office.port, "anna\(i)@example.com", password, MailPicks()) == .success(expected([100 + i], mails: [mail(100 + i, "For \(i)")]))) } }
        }
        await expectGoodManners(office, 0..<60, .success(expected([], mails: [])))
        #expect(office.visits.allSatisfy { $0.heard.count == 7 }, "each has a connection of its own")
    }

    @Test @MainActor func needsNothingFromTheMainThread() throws {
        let office = try PostOffice { Inbox.small.reply($0) }, port = office.port, group = DispatchGroup(), outcome = Mutex<Outcome?>(nil)
        group.enter()
        Task.detached { let result = await attempt(port); outcome.withLock { $0 = result }; group.leave() }
        #expect(group.wait(timeout: .now() + 20) == .success && outcome.withLock { (try? $0?.get())?.mails.count } == 3)
    }
}

// MARK: - Reading

@Suite("Mail headers")
struct LetterheadTests {
    private func subject(_ text: String) -> String { subject(Array(text.utf8)) }
    private func subject(_ bytes: [UInt8]) -> String { Gmail.Letterhead.read(Array("From: x@example.com\r\nSubject: ".utf8) + bytes + Array("\r\n\r\n".utf8)).subject }
    private func sender(_ text: String) -> String { sender(Array(text.utf8)) }
    private func sender(_ bytes: [UInt8]) -> String { Gmail.Letterhead.read(Array("From: ".utf8) + bytes + Array("\r\nSubject: x\r\n\r\n".utf8)).sender }

    @Test func fields() {
        func read(_ text: String) -> [String] { let header = Gmail.Letterhead.read(Array(text.utf8)); return [header.sender, header.subject] }
        #expect(read("Subject: Hello\r\nFrom: Anna <anna@example.com>\r\n\r\n") == ["Anna", "Hello"])
        #expect(read("FROM:Anna<anna@example.com>\r\nsubject :Hello") == ["Anna", "Hello"])
        #expect(read("From: Anna <anna@example.com>\nSubject: Hello\n\n") == ["Anna", "Hello"], "without the CRs")
        #expect(read("From: Anna <anna@example.com>\r\nFrom: Ben <ben@example.com>\r\nSubject: One\r\nSubject: Two\r\n\r\n") == ["Anna", "One"], "the first one counts")
        #expect(read("From: Anna\r\n <anna@example.com>\r\nFrom: Ben\r\n Schmidt <ben@example.com>\r\nSubject: a\r\n b\r\n\tc\r\n  d\r\n") == ["Anna", "a b c d"], "a line that is folded goes on, one that doesn’t count doesn’t")
        #expect(read("From: Anna <anna@example.com>\r\n\r\n") == ["Anna", ""] && read("From: Anna <anna@example.com>\r\nSubject:\r\n\r\n") == ["Anna", ""] && read("Subject: x\r\n") == ["Somebody", "x"])
        #expect(read("") == ["Somebody", ""] && read("\r\n") == ["Somebody", ""] && read(" x\r\nno colon\r\n: nothing\r\n") == ["Somebody", ""])
        #expect(read("X-Subject: no\r\nSubject-X: no\r\nReply-To: no\r\nSender: no\r\n") == ["Somebody", ""])
    }

    /// Written by something other than macOS.
    @Test(arguments: [
        ("iso-8859-1", "R3L832UgYXVzIEv2bG4=", "Grüße aus Köln"), ("iso-8859-1", "k0b8bmaUIJYgNSCA", "“Fünf” – 5 €"), ("windows-1252", "k0b8bmaUIJYgNSCA", "“Fünf” – 5 €"), ("ISO-8859-15", "NSCk", "5 €"),
        ("iso-8859-2", "o/NkvA==", "Łódź"), ("iso-8859-7", "xevr3OTh", "Ελλάδα"), ("iso-8859-8", "+ezl7Q==", "שלום"), ("iso-8859-9", "Sf79aw==", "Işık"), ("windows-1250", "jmx1nW916Gv9", "Žluťoučký"),
        ("windows-1251", "z/Do4uXyLCDs6PA=", "Привет, мир"), ("koi8-r", "8NLJ18XULCDNydI=", "Привет, мир"), ("windows-1256", "49HNyMc=", "مرحبا"), ("gb2312", "xOO6ww==", "你好"), ("gb2312", "h9bW7OlGu/k=", "囍朱镕基"),
        ("GB18030", "xOO6ww==", "你好"), ("big5", "p0Gmbg==", "你好"), ("shift_jis", "grGC8YLJgr+CzQ==", "こんにちは"), ("shift_jis", "h0Du4Iu0", "①髙橋"), ("euc-jp", "pLOk86TLpMGkzw==", "こんにちは"),
        ("iso-2022-jp", "GyRCJDMkcyRLJEEkTxsoQg==", "こんにちは"), ("euc-kr", "vsiz58fPvLy/5A==", "안녕하세요"), ("euc-kr", "jGO55rCix88=", "똠방각하"), ("ks_c_5601-1987", "jGO55rCix88=", "똠방각하"),
        ("tis-620", "ysfRyrTV", "สวัสดี"), ("utf-16be", "AEgAaQAgJyg=", "Hi ✨"), ("us-ascii", "SGVsbG8=", "Hello"), ("utf8", "R3LDvMOfZQ==", "Grüße"), ("UTF-8*de", "R3LDvMOfZQ==", "Grüße"),
        // The name is wrong, and it can be told.
        ("utf-8", "R3L832UgYXVzIEv2bG4=", "Grüße aus Köln"), ("us-ascii", "R3LDvMOfZQ==", "Grüße"), ("us-ascii", "R3L832U=", "Grüße"),
    ])
    func charsets(_ charset: String, _ base64: String, _ text: String) {
        #expect(subject("=?\(charset)?B?\(base64)?=") == text)
        let quoted = Data(base64Encoded: base64)!.map { String(format: "=%02X", $0) }.joined()
        #expect(subject("=?\(charset.lowercased())?q?\(quoted)?=") == text && subject("=?\(charset.uppercased())?Q?\(quoted.lowercased())?=") == text)
        #expect(sender("=?\(charset)?b?\(base64)?= <anna@example.com>") == text)
    }

    @Test(arguments: [
        ("Hello", "Hello"), ("  Hello  world\t ", "Hello world"), ("a?=b =? c", "a?=b =? c"), ("50% = half", "50% = half"),
        ("=?utf-8?Q?Gr=C3=BC=C3=9Fe_aus?= Köln", "Grüße aus Köln"), ("Re: =?utf-8?B?R3LDvMOfZQ==?=", "Re: Grüße"),
        // Both examples from RFC 2047
        ("=?ISO-8859-1?B?SWYgeW91IGNhbiByZWFkIHRoaXMgeW8=?=\r\n =?ISO-8859-2?B?dSB1bmRlcnN0YW5kIHRoZSBleGFtcGxlLg==?=", "If you can read this you understand the example."),
        ("=?ISO-8859-1?Q?a?= b", "a b"), ("=?ISO-8859-1?Q?a?= =?ISO-8859-1?Q?b?=", "ab"), ("=?ISO-8859-1?Q?a?=  \r\n\t =?UTF-8?B?Yg==?=", "ab"), ("=?ISO-8859-1?Q?a_b?=", "a b"), ("=?ISO-8859-1?Q?a?= =?ISO-8859-2?Q?_b?=", "a b"),
        ("=?utf-8?Q?a?= x =?utf-8?Q?b?=", "a x b"), ("=?utf-8?Q?a?==?utf-8?Q?b?=", "ab"), ("[=?utf-8?Q?Caf=C3=A9?=]", "[Café]"), ("=?utf-8?Q??= =?utf-8?B??=x", "x"),
        // A letter that is split over two of them, or three, or two that are written differently
        ("=?UTF-8?B?4pyo4pw=?= =?UTF-8?B?qA==?=", "✨✨"), ("=?utf-8?Q?=E2=9C?=\r\n =?UTF-8?Q?=A8?=", "✨"), ("=?utf-8?Q?=E2?= =?utf-8?B?nA==?= =?utf-8?Q?=A8?=", "✨"), ("=?gb18030?B?xOO6?= =?gb18030?B?ww==?=", "你好"),
        ("=?iso-2022-jp?B?GyRCJDMbKEI=?= =?iso-2022-jp?B?GyRCJHMbKEI=?=", "こん"),
        // Not quite as it should be, and clear all the same
        ("=?utf-8?B?SGk?=", "Hi"), ("=?utf-8?B?SGk===?=", "Hi"), ("=?utf-8?B?S G\r\n k=?=", "Hi"), ("=?UTF-8?Q?How are you??=", "How are you?"), ("=?utf-8?Q?50%_=E2=82=AC?=", "50% €"), ("=?utf-8?Q?Grüße?=", "Grüße"),
        // Broken ones stay as they are, and don’t spoil what is next to them
        ("=?klingon?Q?Qapla?=", "=?klingon?Q?Qapla?="), ("=?utf-8?X?abc?=", "=?utf-8?X?abc?="), ("=?utf-8?B?SG!k?=", "=?utf-8?B?SG!k?="), ("=?utf-8?B?S?=", "=?utf-8?B?S?="), ("=?utf-8?Q?=ZZ?=", "=?utf-8?Q?=ZZ?="),
        ("=?utf-8?Q?=C?=", "=?utf-8?Q?=C?="), ("=??Q?a?=", "=??Q?a?="), ("=?utf-8?Q?a", "=?utf-8?Q?a"), ("=?utf-8?Q", "=?utf-8?Q"), ("=?utf-8?", "=?utf-8?"), ("=?", "=?"), ("=?utf-8?QQ?a?=", "=?utf-8?QQ?a?="),
        ("=?utf-8?Q?abc =?utf-8?Q?d=C3=A9f?=", "=?utf-8?Q?abc déf"), ("=?klingon?Q?a?= =?utf-8?Q?b?=", "=?klingon?Q?a?= b"), ("=?shift_jis?B?gg==?= x", "=?shift_jis?B?gg==?= x"),
        // What comes out is not read a second time.
        ("=?utf-8?Q?=3D=3Futf-8=3FQ=3FHi=3F=3D?=", "=?utf-8?Q?Hi?="),
        // Nothing that upsets a window
        ("=?utf-8?Q?a=0D=0Ab=00c=1B[31m=09d=7F?=", "a b c [31m d"), ("a\u{0}b\u{8}\u{85}c\u{2028}d\u{2029}e", "a b c d e"), ("=?utf-8?Q?=0A=20?=", ""),
        ("Invoice \u{202E}fdp.exe", "Invoice fdp.exe"), ("\u{200F}\u{061C}a\u{2066}b\u{2069}\u{202A}c\u{202C}\u{200E}", "abc"), ("=?utf-8?B?4oCuYWJj?=", "abc"), ("👩\u{200D}🚀 क्\u{200D}ष", "👩\u{200D}🚀 क्\u{200D}ष"),
    ])
    func subjects(_ raw: String, _ meant: String) { #expect(subject(raw) == meant) }

    @Test func withoutACharset() {
        let latin: [UInt8] = [0x47, 0x72, 0xFC, 0xDF, 0x65], quoted: [UInt8] = [0x93, 0x48, 0x69, 0x94]
        #expect(subject(Array("Grüße".utf8)) == "Grüße" && subject(latin) == "Grüße" && subject(quoted) == "“Hi”")
        #expect(sender(latin + Array(" <x@example.com>".utf8)) == "Grüße" && sender([0x22] + latin + Array("\" <x@example.com>".utf8)) == "Grüße")
        #expect(subject(Array("Grüße".utf8).dropLast(2) + []) == "Grü\u{FFFD}", "one that was cut off is still what it was")
        #expect(subject([0x81, 0x8D, 0x41]) == "A", "bytes that mean nothing anywhere")
        #expect(subject(latin + Array(" =?utf-8?Q?=C3=A9?= ".utf8) + latin) == "Grüße é Grüße")
    }

    @Test(arguments: [
        ("Anna Schmidt <anna@example.com>", "Anna Schmidt"), ("Anna<anna@example.com>", "Anna"), ("\"Schmidt, Anna\" <anna@example.com>", "Schmidt, Anna"), (#""Anna \"Annie\" \\ Schmidt" <anna@example.com>"#, #"Anna "Annie" \ Schmidt"#),
        ("=?utf-8?Q?J=C3=BCrgen?= =?utf-8?Q?_M=C3=BCller?= <j@example.com>", "Jürgen Müller"), ("=?utf-8?B?SsO8cmdlbg==?= Müller <j@example.com>", "Jürgen Müller"), ("=?ISO-8859-1?Q?Patrik_F=E4ltstr=F6m?= <paf@example.com>", "Patrik Fältström"),
        ("=?utf-8?Q?M=C3=BCller=2C_J=C3=BCrgen?= <j@example.com>", "Müller, Jürgen"), ("=?utf-8?B?TcO8bGxlciwgSsO8cmdlbg==?= <j@example.com>, x@example.com", "Müller, Jürgen"),
        // Not allowed, and common
        ("=?utf-8?Q?M=C3=BCller,_(J=C3=BCrgen)_<3?= <j@example.com>", "Müller, (Jürgen) <3"), ("\"=?utf-8?B?SsO8cmdlbg==?=\" <j@example.com>", "Jürgen"), ("Schmidt, Anna <anna@example.com>", "Schmidt, Anna"), ("Shop: News <news@example.com>", "Shop: News"),
        // No name
        ("anna@example.com", "anna@example.com"), ("<anna@example.com>", "anna@example.com"), ("< anna@example.com >", "anna@example.com"), ("\"\" <anna@example.com>", "anna@example.com"), ("\" \" <anna@example.com>", "anna@example.com"), ("=?utf-8?Q?_?= <anna@example.com>", "anna@example.com"),
        ("<=?utf-8?Q?boss?=@example.com>", "=?utf-8?Q?boss?=@example.com"),
        // Comments, and the old way to give a name
        ("anna@example.com (Anna Schmidt)", "Anna Schmidt"), ("anna@example.com (=?utf-8?Q?J=C3=BCrgen?=)", "Jürgen"), ("<anna@example.com> (Anna (from \\) work) Schmidt)", "Anna (from ) work) Schmidt"), ("Anna (at (work) \\) now) Schmidt <anna@example.com> (x)", "Anna Schmidt"),
        ("Nathaniel Borenstein <nsb@example.com>\r\n (=?iso-8859-8?b?7eXs+SDv4SDp7Oj08A==?=)", "Nathaniel Borenstein"), ("anna@example.com ()", "anna@example.com"),
        // Several, and groups
        ("Anna <anna@example.com>, Ben <ben@example.com>", "Anna"), ("anna@example.com, ben@example.com", "anna@example.com"), (", ,Anna <anna@example.com>", "Anna"), ("Team: Anna <anna@example.com>, Ben <ben@example.com>;", "Anna"),
        ("Team: anna@example.com, ben@example.com;", "anna@example.com"), ("undisclosed-recipients:;", "undisclosed-recipients"), ("Empty:; , Ben <ben@example.com>", "Ben"),
        // Torn off
        ("\"Anna", "Anna"), ("Anna <anna@example.com", "Anna"), ("<anna@example.com", "anna@example.com"), ("(Anna", "Anna"), ("Anna\\", "Anna\\"), ("\"Anna\\", "Anna\\"), ("Anna", "Anna"),
        // Nobody
        ("", "Somebody"), ("<>", "Somebody"), ("\"\"", "Somebody"), (";", "Somebody"), (",", "Somebody"), (":", ":"), ("()", "Somebody"), ("\u{202E}", "Somebody"),
        ("\"Anna\r\n Schmidt\"\r\n\t<anna@example.com>", "Anna Schmidt"), ("\"\u{202E}Anna\0\" <anna@example.com>", "Anna"),
    ])
    func senders(_ raw: String, _ meant: String) { #expect(sender(raw) == meant) }

    /// Whoever writes a mail can repeat what is slow as often as they like. The time it takes must not grow faster than its length.
    @Test(arguments: ["=?", "=?a?Q?", "=?utf-8?Q?", "=?utf-8?Q?a?= ", "=?utf-8?Q?a ", "=?utf-8?B?a ", "=?gb18030?Q?=C4?= ", "(", "(\"", "\"", "\\", ",", "a,", "@,", ":", ";:", "<", "a ", "  ", "\r\n ", "\u{301}", "\u{202E}", "👨\u{200D}"])
    func nothingTakesForever(_ pattern: String) {
        let header = String(repeating: pattern, count: Gmail.Answers.longestLiteral / pattern.utf8.count), start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        #expect(subject(header).count <= 200 && sender(header).count <= 200)
        // Time spent on this alone, so it doesn’t matter what else the Mac is doing. A tenth of a second is normal.
        #expect(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start < 2_000_000_000)
    }

    @Test func notTooLong() {
        let letters = String(repeating: "abcdefghi ", count: 40), family = "👨\u{200D}👩\u{200D}👧\u{200D}👦", endless = "e" + String(repeating: "\u{301}", count: 20_000)
        #expect(subject(String(letters.prefix(199)) + "x") == String(letters.prefix(199)) + "x", "200 fit")
        #expect(subject(letters).count <= 200 && subject(letters).hasSuffix("…") && letters.hasPrefix(subject(letters).dropLast()) && subject(letters).count > 190)
        #expect(sender("\"\(letters)\" <x@example.com>") == subject(letters) && sender("<\(letters.filter { $0 != " " })@example.com>").count == 200)
        let families = subject(String(repeating: family, count: 300))
        #expect(families.hasSuffix(family + "…") && families.count > 100 && families.unicodeScalars.count <= 1000, "none of them is torn apart")
        #expect(subject(endless) == "…" && subject("Hello " + endless + " world") == "Hello…", "a single letter can be endless as well")
        #expect(subject(String(repeating: "नमस्ते दुनिया ", count: 40)).count == 200)
    }
}

@Suite("Mail answers")
struct AnswersTests {
    /// Hands it over in pieces, and takes out whatever is there after each of them.
    private func answers(_ bytes: [UInt8], cut: [Int] = []) throws -> [Gmail.Answer] {
        var answers = Gmail.Answers(), all: [Gmail.Answer] = [], start = 0
        for end in cut + [bytes.count] {
            answers.add(Array(bytes[start..<end]))
            while let next = try answers.next() { all.append(next) }
            start = end
        }
        return all
    }
    private func one(_ text: String) throws -> Gmail.Answer { try #require(try answers(Array(text.utf8)).first) }
    private func items(_ text: String) throws -> [String: String] { try one("* 1 FETCH \(text)\r\n").items.mapValues { String(decoding: $0, as: UTF8.self) } }

    @Test func cutAnywhere() throws {
        var inbox = Inbox([Inbox.Letter(7, from: "Jürgen <j@example.com>", "✨ Grüße"), Inbox.Letter(8)])
        inbox.chatter = Array("* 5 FETCH (X {3}\r\n)\r\n Y {0}\r\n)\r\n* OK {5}\r\n".utf8)
        let bytes = inbox.everything, whole = try answers(bytes)
        #expect(whole.count { $0.kind == "FETCH" && $0.items["UID"] != nil } == 4 && whole.last?.mark == "V5" && whole.last?.kind == "OK")
        #expect(try answers(bytes, cut: Array(1..<bytes.count)) == whole, "byte by byte")
        for i in 1..<bytes.count where i % 3 == 0 || bytes[i] < 0x20 || bytes[i] > 0x7E || bytes[i] == UInt8(ascii: "{") { #expect(try answers(bytes, cut: [i]) == whole, "cut at \(i)") }
        var random = SeededRandom(3)
        for _ in 0..<100 { #expect(try answers(bytes, cut: (0..<8).map { _ in Int.random(in: 0...bytes.count, using: &random) }.sorted()) == whole) }
    }

    @Test func words() throws {
        func says(_ text: String, _ mark: String, _ kind: String, _ rest: String) throws { let answer = try one(text + "\r\n"); #expect(answer.mark == mark && answer.kind == kind && answer.rest == Array(rest.utf8), "\(text)") }
        try says("* OK [UIDNEXT 5] Fine", "*", "OK", "[UIDNEXT 5] Fine")
        try says("* 18 EXISTS", "*", "EXISTS", "")
        try says("* 4 fetch (UID 5)", "*", "FETCH", "(UID 5)")
        try says("V12 no [ALERT] x", "V12", "NO", "[ALERT] x")
        try says("+ go ahead", "+", "GO", "ahead")
        try says("+", "+", "", "")
        try says("", "", "", "")
        try says("*", "*", "", "")
        #expect(try answers(Array("* OK a\n* OK b\r\n* OK c".utf8)).count == 2, "a line without an end is none yet")
        #expect(try one("* SEARCH 4294967295 4294967296 0 -1 x 12  7 \r\n").numbers == [4_294_967_295, 12, 7] && one("* 5 EXISTS\r\n").numbers == [])
    }

    @Test func thingsAboutAMail() throws {
        #expect(try items("(UID 5 X-GM-MSGID 17)") == ["UID": "5", "X-GM-MSGID": "17"])
        #expect(try items("(BODY[HEADER.FIELDS (FROM SUBJECT)] {3}\r\na)b UID 5)") == ["BODY": "a)b", "UID": "5"])
        #expect(try items(#"(A "x \"y\" \\ (" B "" C "NIL" D nil E NIL F 1)"#) == ["A": #"x "y" \ ("#, "B": "", "C": "NIL", "F": "1"])
        #expect(try items("(FLAGS (\\Seen (a) \")\") BODY[1.2]<0> x  Y  2)") == ["FLAGS": "(\\Seen (a) \")\")", "BODY": "x", "Y": "2"])
        #expect(try items("(X ({2}\r\n)) y) A {1}\r\nz)") == ["X": "(\0 y)", "A": "z"], "one that is inside of something else is counted")
        #expect(try items("(A 1 B") == ["A": "1"] && items("(A") == [:] && items("()") == [:] && items("A 1") == [:] && items("(A \"b") == ["A": "b"] && items("(A \"b\\") == ["A": "b\\"] && items("(A a](b B 2)") == ["A": "a](b B 2)"])
        #expect(try items("(A (\"b") == ["A": "(\"b"] && items("(A (b \"") == ["A": "(b \""] && items("(A (b \"c\\") == ["A": "(b \"c\\"] && items("(A[\"") == [:], "a quote that never ends, in a list that never ends")
    }

    @Test func sizes() throws {
        #expect(throws: senseless) { try answers(Array("* 1 FETCH (A {2097153}\r\n".utf8)) }
        #expect(throws: senseless) { try answers(Array("* 1 FETCH (A {99999999999999999999}\r\n".utf8)) }
        for text in ["* 1 FETCH (A {}\r\n", "* 1 FETCH (A {x}\r\n", "* 1 FETCH (A {-1}\r\n", "* 1 FETCH (A 5}\r\n", "}\r\n", "{5}\r\n", "* OK {5}\r\n", "V1 NO {5}\r\n", "+ {5}\r\n"] {
            // The last three are words for people, which have no literal. The one before them does, and that takes the beginning of the next line.
            #expect(try answers(Array((text + "* OK x\r\n").utf8)).count == (text == "{5}\r\n" ? 1 : 2), "\(text)")
        }
        // Everything beyond 64 KB of it is passed over, and what comes next is understood.
        let long = try answers(Array("* 1 FETCH (A {200000}\r\n\(String(repeating: "x", count: 200_000)) UID 5)\r\n* 2 EXISTS\r\n".utf8), cut: [30, 70_000, 199_999])
        #expect(long.count == 2 && long[0].items["A"]?.count == 65_536 && long[0].items["UID"] == [UInt8(ascii: "5")])
    }
}

/// Whatever a server or somebody's mail comes up with, nothing breaks and nothing odd gets through.
@Suite("Mail garbage", .timeLimit(.minutes(1)))
struct GarbageTests {
    private static let inbox = Inbox([Inbox.Letter(7, from: "\"Schmidt, \\\"Anna\\\"\" <anna@example.com>", "=?UTF-8?B?4pyo4pw=?=\r\n =?UTF-8?B?qA==?= Hello"), Inbox.Letter(8, from: "Team: =?iso-8859-1?Q?J=FCrgen?= (at (work)) <j@example.com>, x@example.com;", "Grüße ✨"),
                                      Inbox.Letter(9, from: "ben@example.com (Ben)", "Re: =?gb2312?Q?=C4=E3=BA=C3?= =?koi8-r?B?8NLJ18XU?= x")])
    private static let tokens = ["{", "}", "(", ")", "[", "]", "\"", "\\", "<", ">", ",", ":", ";", "@", "=?", "?=", "=?utf-8?Q?", "=?utf-8?B?", "\r\n", "\n", "\r", "\0", " ", "NIL", "{0}\r\n", "{5}\r\n", "{70000}\r\n", "{2000000}\r\n", "{99999999999999999999}\r\n",
                                 "* BYE\r\n", "* SEARCH 4294967296 0 -1 5\r\n", "* 1 FETCH (UID 9 ", "V3 OK\r\n", "V4 NO\r\n", "V5 BAD\r\n", "+ \r\n", "\u{202E}", "\u{301}", "From: ", "Subject: ", "UID 9", "X-GM-MSGID 18446744073709551616"].map { Array($0.utf8) }

    private static func garbled(_ bytes: [UInt8], _ random: inout SeededRandom) -> [UInt8] {
        var bytes = bytes
        for _ in 0..<Int.random(in: 1...6, using: &random) {
            let a = Int.random(in: 0...bytes.count, using: &random), b = min(bytes.count, a + Int.random(in: 0...40, using: &random))
            switch Int.random(in: 0..<7, using: &random) {
            case 0: if a < bytes.count { bytes[a] = .random(in: 0...255, using: &random) }
            case 1: bytes.removeSubrange(a..<b)
            case 2: bytes.insert(contentsOf: bytes[a..<b], at: Int.random(in: 0...bytes.count, using: &random))
            case 3: bytes.insert(contentsOf: (0..<Int.random(in: 1...30, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }, at: a)
            case 4: if Int.random(in: 0..<8, using: &random) == 0 { bytes.removeSubrange(a...) }
            default: bytes.insert(contentsOf: tokens.randomElement(using: &random)!, at: a)
            }
        }
        return bytes
    }

    private static func expectTidy(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let isTidy = text.count <= 200 && text.unicodeScalars.count <= 1000 && text.trimmingCharacters(in: .whitespacesAndNewlines) == text
            && !text.unicodeScalars.contains { $0.properties.isBidiControl || [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
        if !isTidy { Issue.record("\(text.debugDescription)", sourceLocation: sourceLocation) }
    }

    @Test(arguments: 0..<20) func pieceByPiece(_ seed: Int) {
        var random = SeededRandom(UInt64(seed)), understood = 0
        for i in 0..<250 {
            let bytes = i % 10 == 0 ? (0..<500).map { _ in UInt8.random(in: 0...255, using: &random) } : Self.garbled(Self.inbox.everything, &random)
            var answers = Gmail.Answers(), start = 0
            while start < bytes.count {
                let end = min(bytes.count, start + Int.random(in: 1...400, using: &random))
                answers.add(Array(bytes[start..<end]))
                start = end
                do {
                    while let answer = try answers.next() {
                        understood += answer.numbers.count
                        for (_, value) in answer.items {
                            understood += 1
                            let header = Gmail.Letterhead.read(value)
                            Self.expectTidy(header.sender)
                            Self.expectTidy(header.subject)
                            if header.sender.isEmpty { Issue.record("Nobody has written \(value)") }
                        }
                    }
                } catch { #expect(error == senseless); break }
            }
        }
        #expect(understood > 1000, "most of it still makes some sense")
    }

    @Test(arguments: 0..<20) func headers(_ seed: Int) {
        var random = SeededRandom(UInt64(100 + seed))
        for letter in Self.inbox.letters {
            for _ in 0..<80 {
                let header = Gmail.Letterhead.read(Self.garbled(letter.header, &random))
                Self.expectTidy(header.sender)
                Self.expectTidy(header.subject)
                if header.sender.isEmpty { Issue.record("Nobody has written it") }
            }
        }
    }

    /// The other side says all of it at once, without listening to anything, and hangs up.
    @Test(arguments: 0..<20) func wholeLooks(_ seed: Int) async throws {
        let scripts = Mutex<[[UInt8]]>([]), office = try PostOffice(.anywhere) { _ in Reply(news: scripts.withLock { $0.popLast() } ?? [], end: nil, next: .hangUp) }
        var random = SeededRandom(UInt64(200 + seed)), successes = 0
        scripts.withLock { $0 = [Self.inbox.everything] }
        #expect(await attempt(office.port, address, password, MailPicks()) == .success(expected([9, 8, 7], mails: [mail(9, from: "Ben", "Re: 你好Привет x"), mail(8, from: "Jürgen", "Grüße ✨"), mail(7, from: "Schmidt, \"Anna\"", "✨✨ Hello")])), "as long as nothing is wrong with it")
        for _ in 0..<50 {
            let bytes = Self.garbled(Self.inbox.everything, &random)
            scripts.withLock { $0 = [bytes] }
            switch await attempt(office.port, address, password, MailPicks()) {
            case .success(let look):
                successes += 1
                #expect(Set(look.ids).count == look.ids.count && look.ids.allSatisfy { UInt64($0) != nil } && look.mails.count <= 50 && Set(look.mails.map(\.id)).isSubset(of: look.ids))
                for mail in look.mails { Self.expectTidy(mail.sender); Self.expectTidy(mail.subject); #expect(UInt64(mail.thread) != nil) }
            case .failure(.offline): Issue.record("It isn’t offline")
            case .failure(.refused(let why)): #expect(why.hasPrefix("Gmail doesn’t accept this app password."))
            case .failure(let trouble): #expect([dropped, senseless, notWorking, ended].contains(trouble), "\(trouble)")
            }
        }
        #expect(successes > 0, "most of the damage is harmless")
        await expectGoodManners(office, 0..<51, nil)
    }
}
