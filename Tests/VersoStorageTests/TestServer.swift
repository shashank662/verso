import Darwin
import Foundation

/// Holds a reply back until the test says so.
final class Gate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    func open() { semaphore.signal() }
    /// Lets everyone through once open. Gives up after a while, so a failed test does not leave threads behind.
    func pass() { if semaphore.wait(timeout: .now() + 30) == .success { semaphore.signal() } }
}

/// A small web server on 127.0.0.1 that does exactly what a test tells it to, including behaving badly.
final class TestServer: @unchecked Sendable {
    struct Request: Sendable {
        var method: String
        var path: String
        /// Names in lower case.
        var headers: [String: String]
        var body = Data()
    }

    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Leaves Content-Length out, as servers that stream do.
        var hidesLength = false
        /// Sends the body in this many pieces, with a pause before each.
        var pieces = 1
        var pause = 0.0
        /// Hangs up after this many bytes of the body. -1 means without a word.
        var hangUpAfter: Int?
        var gate: Gate?

        static func text(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> Reply {
            Reply(status: status, headers: headers, body: Data(text.utf8))
        }
        static func redirect(to address: String, status: Int = 302) -> Reply { Reply(status: status, headers: ["Location": address]) }
        static let hangUp = Reply(hangUpAfter: -1)
    }

    let port: UInt16
    /// Closing the writing end tells the listening thread to stop. Only that thread ever closes the socket: closing a number
    /// twice, or while someone is still using it, hits whatever file or connection got that number next.
    private var bell: Int32
    private let isClosed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var seen: [Request] = []
    private var busy = 0
    private var most = 0
    private var respond: @Sendable (Request) -> Reply

    init(_ respond: @escaping @Sendable (Request) -> Reply) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        var bells: [Int32] = [-1, -1]
        guard listener >= 0, bound, listen(listener, 128) == 0, pipe(&bells) == 0 else { throw POSIXError(.EADDRINUSE) }
        let ring = bells[0]
        for fd in bells { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        (self.respond, bell, port) = (respond, bells[1], UInt16(bigEndian: address.sin_port))
        Thread.detachNewThread { [weak self, isClosed] in
            defer { close(listener); close(ring); isClosed.signal() }
            while true {
                var waiting = [pollfd(fd: listener, events: Int16(POLLIN), revents: 0), pollfd(fd: ring, events: Int16(POLLIN), revents: 0)]
                guard poll(&waiting, 2, -1) > 0 || errno == EINTR else { return }
                if waiting[1].revents != 0 { return }
                guard waiting[0].revents != 0 else { continue }
                let client = accept(listener, nil, nil)
                guard client >= 0 else { continue }
                guard let self else { close(client); return }
                Thread.detachNewThread { self.serve(client) }
            }
        }
    }

    // Without waiting, because the listening thread may be the last one to let go, and it cannot wait for itself.
    deinit { if bell >= 0 { close(bell) } }

    /// Stops answering. New connections are refused from here on.
    func stop() {
        guard bell >= 0 else { return }
        close(bell)
        bell = -1
        isClosed.wait()
    }

    func url(_ path: String = "/", host: String = "127.0.0.1") -> String { "http://\(host):\(port)\(path)" }

    /// Changes how requests are answered from now on.
    func answer(_ respond: @escaping @Sendable (Request) -> Reply) { lock.withLock { self.respond = respond } }

    var requests: [Request] { lock.withLock { seen } }
    func count(_ path: String) -> Int { requests.count { $0.path == path } }
    /// The largest number of requests that were being answered at the same moment.
    var peak: Int { lock.withLock { most } }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(client, F_SETFD, FD_CLOEXEC)
        guard let request = read(client) else { return }
        let respond = lock.withLock { seen.append(request); busy += 1; most = max(most, busy); return self.respond }
        defer { lock.withLock { busy -= 1 } }

        let reply = respond(request)
        reply.gate?.pass()
        if reply.hangUpAfter == -1 { return }
        var head = "HTTP/1.1 \(reply.status) Test\r\nConnection: close\r\n"
        if !reply.hidesLength { head += "Content-Length: \(reply.body.count)\r\n" }
        for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
        guard send(Data((head + "\r\n").utf8), to: client) else { return }
        let body = reply.hangUpAfter.map { reply.body.prefix($0) } ?? reply.body
        let size = max(1, (body.count + reply.pieces - 1) / reply.pieces)
        var start = 0
        while start < body.count {
            if reply.pause > 0 { usleep(UInt32(reply.pause * 1e6)) }
            guard send(body[start..<min(start + size, body.count)], to: client) else { return }
            start += size
        }
        // Closing with unread input would reset the connection and could lose the end of the reply.
        shutdown(client, SHUT_WR)
        var rest = [UInt8](repeating: 0, count: 1024)
        while Darwin.read(client, &rest, rest.count) > 0 {}
    }

    private func send(_ data: Data, to client: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(client, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    private func read(_ client: Int32) -> Request? {
        var text = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        func more() -> Bool {
            let count = Darwin.read(client, &buffer, buffer.count)
            guard count > 0, text.count < 256 * 1024 else { return false }
            text.append(contentsOf: buffer[..<count])
            return true
        }
        let gap = Data("\r\n\r\n".utf8)
        while text.range(of: gap) == nil { guard more() else { return nil } }
        guard let end = text.range(of: gap) else { return nil }
        let lines = String(decoding: text[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // What was announced to come after the headers.
        let length = headers["content-length"].flatMap(Int.init) ?? 0
        while text.count - end.upperBound < length { guard more() else { return nil } }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(text[end.upperBound...].prefix(length)))
    }
}

/// A port at which nobody answers. It is taken, so that no other test can start a server there in the meantime.
final class DeadPort {
    let number: UInt16
    private let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)

    init() throws {
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        (address.sin_family, address.sin_addr.s_addr) = (sa_family_t(AF_INET), inet_addr("127.0.0.1"))
        let socket = socket
        let isTaken = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0 }
        }
        number = UInt16(bigEndian: address.sin_port)
        guard isTaken else { throw CocoaError(.fileNoSuchFile) }
    }

    deinit { close(socket) }
}
