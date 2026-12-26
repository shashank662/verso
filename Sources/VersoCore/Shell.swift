import Darwin
import Foundation
import Synchronization

/// Runs one shell command with a time limit and an output limit.
public enum Shell {
    public struct Output: Sendable, Hashable {
        public var status: Int32
        public var out: String
        public var err: String
        public var timedOut: Bool
    }

    public static let commandLimit: TimeInterval = 60
    static let maxBytes = 256 * 1024

    /// Lets another thread end a command that is running.
    private final class Leash: Sendable {
        private let state = Mutex((isCalledOff: false, group: pid_t(0)))
        var isCalledOff: Bool { state.withLock { $0.isCalledOff } }

        /// Tells the command at once instead of leaving it to the thread that waits for it: when the app is quitting, that
        /// thread is gone in a moment, and the command would go on forever.
        func pull() { state.withLock { $0.isCalledOff = true; if $0.group > 0 { kill(-$0.group, SIGTERM) } } }
        func attach(_ group: pid_t) { state.withLock { $0.group = group; if $0.isCalledOff { kill(-group, SIGTERM) } } }
        func detach() { state.withLock { $0.group = 0 } }
    }

    /// Cancelling the task ends the command early, as if its time was up.
    public static func run(_ line: String, timeout: TimeInterval = commandLimit) async -> Output {
        let leash = Leash()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // A real thread, because this blocks. Utility keeps it on the efficiency cores when they are free.
                DispatchQueue.global(qos: .utility).async { continuation.resume(returning: runBlocking(line, timeout: timeout, leash)) }
            }
        } onCancel: { leash.pull() }
    }

    // A login shell, so tools installed by Homebrew and friends are found.
    private static func runBlocking(_ line: String, timeout: TimeInterval, _ leash: Leash) -> Output {
        spawn("/bin/zsh", ["-lc", line], input: nil, timeout: timeout, QOS_CLASS_UTILITY, leash)
    }

    /// A token in the shell's settings counts for every company server in gh, whichever one was asked for.
    private static let ambient = ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN"].map { "-u " + $0 }.joined(separator: " ")

    // cat keeps the reading end of the command's pipe open after we leave. A warning must not end it either.
    static func finishArguments(_ tool: String, _ arguments: [String]) -> [String] {
        [tool.hasPrefix("/") ? "-fc" : "-lc", #"set -o pipefail; /usr/bin/env \#(ambient) "$@" 2>/dev/null | /bin/cat"#, "verso", tool] + arguments
    }

    /// A sign-in may be halfway through replacing its token. Let the command finish even if Verso quits.
    static func finish(_ tool: String, _ arguments: [String], uptime: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) async -> Output {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                let words = finishArguments(tool, arguments)
                continuation.resume(returning: spawn("/bin/zsh", words, input: nil, timeout: nil, QOS_CLASS_UTILITY, Leash(), uptime: uptime))
            }
        }
    }

    /// Runs a tool that comes with macOS and waits for it. For something that takes a moment only, since it blocks. What is given
    /// as `input` is not visible to anybody, unlike arguments, which every program on this Mac can read.
    static func call(_ tool: String, _ arguments: [String], input: String? = nil, timeout: TimeInterval = 15) -> Output {
        spawn(tool, arguments, input: input, timeout: timeout, QOS_CLASS_USER_INITIATED, Leash())
    }

    /// A thread report is one document. Count bytes at the pipe, including newlines, before decoding any of it.
    static func report(_ tool: String, _ arguments: [String], input: String, environment: [String: String], isUrgent: Bool, limit: Int) async -> Output {
        let leash = Leash()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Thread.detachNewThread {
                    let output = spawn(tool, arguments, input: input, timeout: 60, isUrgent ? QOS_CLASS_USER_INITIATED : QOS_CLASS_UTILITY,
                                       leash, environment: environment, reportLimit: limit)
                    continuation.resume(returning: output)
                }
            }
        } onCancel: { leash.pull() }
    }

    /// Runs a tool that talks while it works, and hands over every line as it comes. Cancelling the task ends the tool, and so does
    /// `heard` when it returns false. Without a listener, both streams go straight to /dev/null.
    static func talk(_ tool: String, _ arguments: [String], input: String, in folder: String, environment: [String: String], timeout: TimeInterval, isUrgent: Bool = true, heard: (@Sendable (String) -> Bool)? = nil) async -> Output {
        let leash = Leash()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // A thread of its own. This can take minutes, and the shared ones are few.
                Thread.detachNewThread {
                    var rest = Data(), isEnough = false
                    let output = spawn(tool, arguments, input: input, timeout: timeout, isUrgent ? QOS_CLASS_USER_INITIATED : QOS_CLASS_UTILITY, leash, folder: folder, environment: environment, discardOutput: heard == nil, heard: { chunk in
                        guard let heard else { return true }
                        rest.append(contentsOf: chunk)
                        while !isEnough, let end = rest.firstIndex(of: 10) {
                            isEnough = !heard(String(decoding: rest[..<end], as: UTF8.self))
                            rest = Data(rest[rest.index(after: end)...])
                        }
                        if rest.count > 8 * 1024 * 1024 { rest = Data() }    // that is no line any more
                        return !isEnough
                    })
                    if let heard, !isEnough, !rest.isEmpty { _ = heard(String(decoding: rest, as: UTF8.self)) }
                    continuation.resume(returning: output)
                }
            }
        } onCancel: { leash.pull() }
    }

    private static func spawn(_ program: String, _ words: [String], input: String?, timeout: TimeInterval?, _ priority: qos_class_t, _ leash: Leash,
                              folder: String = NSHomeDirectory(), environment own: [String: String]? = nil, discardOutput: Bool = false, reportLimit: Int? = nil,
                              uptime: () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }, heard: ((ArraySlice<UInt8>) -> Bool)? = nil) -> Output {
        var inPipe: [Int32] = [-1, -1]
        defer { for fd in inPipe where fd >= 0 { close(fd) } }
        var outPipe: [Int32] = [-1, -1], errPipe: [Int32] = [-1, -1]
        defer { for fd in outPipe + errPipe where fd >= 0 { close(fd) } }
        guard discardOutput || (pipe(&outPipe) == 0 && pipe(&errPipe) == 0), input == nil || pipe(&inPipe) == 0 else { return failure("Could not start the command") }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if input == nil { posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0) } else { posix_spawn_file_actions_adddup2(&actions, inPipe[0], 0) }
        if discardOutput {
            for fd: Int32 in [1, 2] { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_WRONLY, 0) }
        } else {
            posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
            posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        }
        posix_spawn_file_actions_addchdir(&actions, folder)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own process group, so a timeout takes down whatever the command started too.
        posix_spawnattr_setpgroup(&attributes, 0)
        // The threads this runs on block most signals, and a command inherits that. `kill`, `timeout` and alarms would do
        // nothing inside it, so it starts with everything set back to normal.
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none); sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        if priority == QOS_CLASS_UTILITY { posix_spawnattr_set_qos_class_np(&attributes, priority) }

        let arguments: [UnsafeMutablePointer<CChar>?] = ([program] + words).map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        let environment: [UnsafeMutablePointer<CChar>?] = (own ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { environment.forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, program, &actions, &attributes, arguments, environment) == 0 else { return failure("Could not start the command") }
        leash.attach(pid)
        defer { leash.detach() }
        if !discardOutput {
            close(outPipe[1]); outPipe[1] = -1
            close(errPipe[1]); errPipe[1] = -1
        }
        var toWrite = Array((input ?? "").utf8)[...]
        if input != nil {
            // Only the command holds the reading end now, so writing fails once it has ended. That must not take the app down,
            // and one that doesn't listen must not hold it up.
            close(inPipe[0]); inPipe[0] = -1
            _ = fcntl(inPipe[1], F_SETNOSIGPIPE, 1)
            _ = fcntl(inPipe[1], F_SETFL, O_NONBLOCK)
        }

        var out = Data(), err = Data()
        var status: Int32 = 0
        var exited = false, timedOut = false, isEnough = false, pause: UInt64 = 1
        var deadline = timeout.map { uptime() + UInt64($0 * 1e9) } ?? UInt64.max
        var open: [Int32] = discardOutput ? [] : [outPipe[0], errPipe[0]]
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)

        while !open.isEmpty || !exited {
            let now = uptime()
            if now >= deadline || leash.isCalledOff || isEnough {
                if exited { break }    // finished, but something it left behind still holds the pipe
                timedOut = true
                kill(-pid, SIGTERM)
                usleep(300_000)
                kill(-pid, SIGKILL)
                while waitpid(pid, &status, 0) == -1, errno == EINTR {}
                break
            }
            if inPipe[1] >= 0, toWrite.isEmpty { close(inPipe[1]); inPipe[1] = -1 }    // that was all of it
            var fds = open.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            if inPipe[1] >= 0 { fds.append(pollfd(fd: inPipe[1], events: Int16(POLLOUT), revents: 0)) }
            // Wakes for output. Otherwise looks every 100 ms whether the command itself has ended, and sooner just after it closed
            // its output, because that is usually the end.
            poll(&fds, nfds_t(fds.count), Int32(min(open.isEmpty ? pause : timeout == nil ? 1000 : 100, (deadline - now) / 1_000_000 + 1)))
            if open.isEmpty { pause = min(pause * 2, 100) }
            for entry in fds where entry.revents != 0 {
                if entry.fd == inPipe[1] {
                    let count = toWrite.withUnsafeBytes { write(entry.fd, $0.baseAddress, $0.count) }
                    if count > 0 { toWrite = toWrite.dropFirst(count) } else if errno != EINTR, errno != EAGAIN { toWrite = [] }    // nobody is listening
                    continue
                }
                let count = read(entry.fd, &buffer, buffer.count)
                if count > 0 {
                    // Past the limit, keep reading and throw it away, so the command is not left blocked on a full pipe.
                    if entry.fd == outPipe[0] {
                        if let reportLimit, count > reportLimit - out.count { isEnough = true; break }
                        if heard?(buffer[..<count]) == false { isEnough = true }
                        if out.count < (reportLimit ?? maxBytes) { out.append(contentsOf: buffer[..<count]) }
                    } else if err.count < maxBytes { err.append(contentsOf: buffer[..<count]) }
                } else if count == 0 || errno != EINTR {
                    open.removeAll { $0 == entry.fd }
                }
            }
            // ECHILD: something else in this process collected it already, so there is nothing left to wait for.
            if !exited, case let ended = waitpid(pid, &status, WNOHANG), ended == pid || (ended == -1 && errno == ECHILD) {
                exited = true
                deadline = min(deadline, uptime() + 500_000_000)
            }
        }
        // Whatever it left running goes too, or a command that is checked every minute would leave one more behind each time.
        // Real background services put themselves into a group of their own and stay.
        if timeout != nil, !timedOut, kill(-pid, SIGTERM) == 0 {
            usleep(200_000)
            kill(-pid, SIGKILL)
        }
        if leash.isCalledOff { timedOut = true }    // even when it went quietly
        let code = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        if reportLimit != nil, isEnough { return failure("The thread is too large to read. Open it in T3 Code.") }
        let words = reportLimit == nil ? text(out) : timedOut ? "" : String(decoding: out, as: UTF8.self)
        return Output(status: timedOut ? -1 : code, out: words, err: text(err), timedOut: timedOut)
    }

    private static func failure(_ message: String) -> Output { Output(status: -1, out: "", err: message, timedOut: false) }

    /// Drops colour codes, which many tools print even when nobody is looking.
    private static func text(_ data: Data) -> String {
        var end = min(data.count, maxBytes)
        while end > 0, end < data.count, data[end] & 0xC0 == 0x80 { end -= 1 }    // not in the middle of a letter
        return String(decoding: data.prefix(end), as: UTF8.self)
            .replacing(/\u{1B}\[[0-9;?]*[ -\/]*[@-~]/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
