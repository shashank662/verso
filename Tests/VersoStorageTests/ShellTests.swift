import Darwin
import Foundation
import Testing
@testable import VersoCore

@Suite("Shell")
struct ShellTests {
    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test(arguments: [("true", 0), ("false", 1), ("exit 3", 3), ("exit 255", 255), ("no-such-command-anywhere", 127), ("kill -KILL $$", 137), ("kill -TERM $$", 143), ("(", 1)] as [(String, Int32)])
    func exitCodes(_ line: String, _ code: Int32) async {
        let result = await Shell.run(line)
        #expect(result.status == code && !result.timedOut, "\(result)")
    }

    @Test func outputAndErrorsAreKeptApart() async {
        #expect(await Shell.run("echo out; echo err >&2; exit 2") == .init(status: 2, out: "out", err: "err", timedOut: false))
        #expect(await Shell.run("") == .init(status: 0, out: "", err: "", timedOut: false))
        #expect(await Shell.run("printf 'नमस्ते 🕷️ \"$HOME\"'").out == "नमस्ते 🕷️ \"$HOME\"")
        #expect(await Shell.run("pwd").out == NSHomeDirectory())
        #expect(await Shell.run("cat; echo read").out == "read", "there is nobody to type anything")
        #expect(await Shell.run("printf 'ok \\377\\376 fine'").out.contains("fine"), "bytes that are not text do no harm")
    }

    @Test func coloursAreDropped() async {
        #expect(await Shell.run(#"printf '\033[1;31mred\033[0m plain \033[38;5;200mpink\033[K\033[?25l'"#).out == "red plain pink")
    }

    /// Whatever is blocked or ignored in this process must not be handed to the command, or its own time limits and clean-up stop working.
    @Test func signalsWorkInsideACommand() async {
        #expect(await Shell.run("sleep 20 & p=$!; kill -TERM $p; wait $p; echo $?", timeout: 10).out == "143")
        #expect(await Shell.run("perl -e 'alarm 1; sleep 20; print qq(slept through it)'", timeout: 10).status == 142)
        #expect(await Shell.run("trap 'echo cleaned up; exit 0' TERM; kill -TERM $$; sleep 5", timeout: 10).out == "cleaned up")
        #expect(await Shell.run("yes | head -1", timeout: 10) == .init(status: 0, out: "y", err: "", timedOut: false))
    }

    @Test func aTimeoutTakesEverythingDown() async throws {
        let list = FileManager.default.temporaryDirectory.appending(path: "verso-pids-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: list) }
        // Children, a grandchild, and one that refuses to go politely.
        let line = """
            rm -f '\(list.path)'
            sleep 300 & echo $! >> '\(list.path)'
            (sleep 300 & echo $! >> '\(list.path)'; wait) &
            (trap '' TERM; echo $$ >> '\(list.path)'; while true; do sleep 1; done) &
            echo started; wait
            """
        var pids: [pid_t] = [], timeout = 1.0
        // On a very busy Mac the shell itself can take seconds to start, so give it more until it got that far.
        while pids.count < 3, timeout < 60 {
            let start = ContinuousClock.now, result = await Shell.run(line, timeout: timeout)
            #expect(result.timedOut && result.status == -1)
            #expect(ContinuousClock.now - start < .seconds(timeout + 30))
            pids = ((try? String(contentsOf: list, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) }
            if pids.count == 3 { #expect(result.out == "started", "what it said before is kept") }
            timeout *= 2
        }
        #expect(pids.count == 3)
        await eventually("every child is gone") { pids.allSatisfy { !isAlive($0) } }
    }

    @Test func megabytesOfOutput() async {
        let result = await Shell.run("head -c 8000000 /dev/zero | tr '\\0' x; head -c 8000000 /dev/zero | tr '\\0' y >&2; exit 5")
        #expect(result.status == 5 && !result.timedOut)
        #expect(result.out == String(repeating: "x", count: Shell.maxBytes))
        #expect(result.err == String(repeating: "y", count: Shell.maxBytes))
        // Cutting at a byte limit can land inside a letter.
        let spiders = await Shell.run("for i in {1..40000}; do printf 'aaa🕷️'; done").out
        #expect(!spiders.contains("\u{FFFD}"))
        #expect(spiders.utf8.count > Shell.maxBytes - 10)
    }

    @Test func aBackgroundChildHoldingThePipeDoesNotHoldUsUp() async throws {
        let start = ContinuousClock.now
        let result = await Shell.run("sleep 30 & echo $!", timeout: 25)
        #expect(result.status == 0 && !result.timedOut)
        #expect(ContinuousClock.now - start < .seconds(20))
        let child = try #require(pid_t(result.out))
        await eventually("nothing is left behind") { kill(child, 0) != 0 }
        // Also when it let go of the pipes, so that nothing had to be waited for.
        let quiet = try #require(pid_t(await Shell.run("sleep 30 >/dev/null 2>&1 & echo $!").out))
        await eventually("nor this one") { kill(quiet, 0) != 0 }
    }

    @Test func aCommandThatClosesItsOutputIsStillWaitedFor() async {
        #expect(await Shell.run("exec >&- 2>&-; sleep 0.3; exit 9").status == 9)
    }

    @Test func callingOffACommand() async throws {
        let start = ContinuousClock.now, task = Task { await Shell.run("trap 'echo cleaned up; exit' TERM; sleep 60 & wait", timeout: 50) }
        try await Task.sleep(for: .milliseconds(400))
        task.cancel()
        let result = await task.value
        #expect(result.timedOut && result.status == -1)
        let never = Task { try? await Task.sleep(for: .seconds(1)); return await Shell.run("sleep 60", timeout: 50) }
        never.cancel()    // before it has even begun
        #expect(await never.value.timedOut)
        #expect(ContinuousClock.now - start < .seconds(40), "neither had its full time")
    }

    /// The app quits in the middle of a check. There is no time left to wait for the command, and it must not live on without us.
    @Test func quittingTakesTheCommandAlong() async throws {
        let note = FileManager.default.temporaryDirectory.appending(path: "verso-pids-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: note) }
        await #expect(processExitsWith: .exitCode(3)) { [note = note as URL] in
            let task = Task { await Shell.run("sleep 300 & echo $$ $! > '\(note.path)'; wait") }
            while (try? String(contentsOf: note, encoding: .utf8))?.contains("\n") != true { usleep(5000) }
            task.cancel()
            exit(3)
        }
        let pids = try String(contentsOf: note, encoding: .utf8).split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        #expect(pids.count == 2)
        await eventually("both are gone") { pids.allSatisfy { !isAlive($0) } }
    }

    @Test func manyAtOnce() async {
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<30 { group.addTask { #expect(await Shell.run("echo \(i); sleep 0.0\(i % 10); exit \(i)") == .init(status: Int32(i), out: "\(i)", err: "", timedOut: false)) } }
        }
    }

    /// In a process of its own, because other tests open and close files at the same time.
    @Test func nothingIsLeftBehindAfterTwoHundredRuns() async {
        await #expect(processExitsWith: .success) {
            func openFiles() -> Int { (0..<1024).count { fcntl($0, F_GETFD) != -1 } }
            _ = await Shell.run("true")
            let before = openFiles()
            await withTaskGroup(of: Void.self) { group in
                for worker in 0..<8 {
                    group.addTask {
                        for i in 0..<25 {
                            let line = switch (worker + i) % 5 { case 0: "echo hi"; case 1: "echo no >&2; exit 1"; case 2: "kill -KILL $$"; case 3: "head -c 300000 /dev/zero"; default: "true" }
                            _ = await Shell.run(line)
                        }
                    }
                }
            }
            _ = await Shell.run("sleep 60", timeout: 0.1)
            #expect(openFiles() == before)
            #expect(waitpid(-1, nil, WNOHANG) == -1 && errno == ECHILD, "a finished child was never collected")
        }
    }
}
