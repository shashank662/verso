import Foundation
import Synchronization
import Testing
@testable import VersoCore

@MainActor @Suite("Asking gh for a sign-in")
final class GitHubToolTests: HomeTest {
    private func script() throws -> String {
        try """
        #!/bin/sh
        cd "$(dirname "$0")"
        touch started
        while [ ! -f release ]; do sleep 0.05; done
        echo warning >&2 || exit 1
        echo gho_justForTesting || exit 1
        touch finished
        """.write(to: file("gh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file("gh").path)
        return file("gh").path
    }

    @Test(arguments: [true, false])
    func noDeadlineAndNoCancellationReachTheCommand(cancel: Bool) async throws {
        let tool = try script(), advanced = Mutex(false), seen = Mutex(false)
        let work = Task {
            await Shell.finish(tool, []) {
                if advanced.withLock({ $0 }) { seen.withLock { $0 = true }; return 86_400_000_000_000 }
                return 0
            }
        }
        defer { try? Data().write(to: file("release")) }
        await eventually("gh started") { FileManager.default.fileExists(atPath: file("started").path) }
        if cancel { work.cancel() }
        else {
            advanced.withLock { $0 = true }
            await eventually("the old deadline passed") { seen.withLock { $0 } }
        }
        try Data().write(to: file("release"))
        let result = await work.value
        #expect(result.status == 0 && !result.timedOut)
        #expect(FileManager.default.fileExists(atPath: file("finished").path))
    }

    @Test func quittingClosesBothPipesWhileGhStillHasSomethingToSay() async throws {
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = Shell.finishArguments(try script(), [])
        process.standardOutput = out
        process.standardError = err
        try process.run()
        defer { try? Data().write(to: file("release")) }
        await eventually("gh started") { FileManager.default.fileExists(atPath: file("started").path) }
        try out.fileHandleForReading.close()
        try err.fileHandleForReading.close()
        try Data().write(to: file("release"))
        await eventually("gh ended") { !process.isRunning }
        #expect(FileManager.default.fileExists(atPath: file("finished").path))
    }

    @Test(arguments: [false, true])
    func leavingDoesNotEndTheCommand(cancel: Bool) async throws {
        try """
        #!/bin/sh
        cd "$(dirname "$0")"
        echo "$@" >> asked
        while [ ! -f release ]; do sleep 0.05; done
        echo gho_justForTesting
        touch finished
        """.write(to: file("gh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file("gh").path)
        let calls = GitHubTool.Questions(tool: file("gh").path)
        let first = Task { try await calls.token("work.example:8443", user: "sam-2", patience: cancel ? .seconds(60) : .zero) }
        func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: file(name).path) }
        defer { if !exists("release") { try? Data().write(to: file("release")) } }
        guard await eventually("the command started", { exists("asked") }) else { return }
        if cancel { first.cancel() }
        if cancel { await #expect(throws: CancellationError.self) { try await first.value } }
        else { await #expect(throws: GitHubTool.TimedOut.self) { try await first.value } }
        let second = Task { try await calls.token("WORK.example:8443", user: "sam-2") }
        let third = Task { try await calls.token("work.example:8443", user: "sam-2") }
        await eventually("both are waiting") { await calls.waiting == 2 }
        try Data().write(to: file("release"))
        #expect(try await second.value == "gho_justForTesting")
        #expect(try await third.value == "gho_justForTesting")
        #expect(exists("finished"))
        #expect(try String(contentsOf: file("asked"), encoding: .utf8) == "auth token --hostname work.example:8443 --user sam-2\n")
    }

    /// gh would hand out such a token for any company server.
    @Test func aTokenInTheShellsSettingsStaysOut() async throws {
        let names = ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN"]
        try """
        #!/bin/sh
        env | grep -cE '^(\(names.joined(separator: "|")))='
        """.write(to: file("gh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file("gh").path)
        let process = Process(), out = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = Shell.finishArguments(file("gh").path, [])
        process.environment = Dictionary(uniqueKeysWithValues: names.map { ($0, "someOtherServers") })
        process.standardOutput = out
        try process.run()
        process.waitUntilExit()
        #expect(String(decoding: try out.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self) == "0\n")
    }

    @Test func onlyTheAccountThatWasAskedFor() async throws {
        try """
        #!/bin/sh
        case "$*" in
            'auth token --hostname work.example --user sam') echo gho_justForTesting;;
            'auth token --hostname work.example') echo gho_someOtherPerson;;
            *other) exit 1;;
            *) echo gho_justForTesting;;
        esac
        """.write(to: file("gh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file("gh").path)
        let calls = GitHubTool.Questions(tool: file("gh").path)
        #expect(try await calls.token("work.example", user: "sam") == "gho_justForTesting")
        #expect(try await calls.token("work.example", user: "other") == nil)
        #expect(try await calls.token("work.example", user: "sam_corp") == "gho_justForTesting")    // managed by a company
        for bad in ["", "sam' -x", "-sam", "sam two", "sam/", String(repeating: "a", count: 40)] {
            #expect(try await calls.token("work.example", user: bad) == nil)
        }
        #expect(try await calls.token("work.example", user: nil) == "gho_someOtherPerson")
    }
}
