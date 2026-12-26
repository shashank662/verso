import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Asking gh for a sign-in")
final class GitHubToolTests: HomeTest {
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
        let first = Task { await calls.token("work.example:8443", user: "sam-2", patience: cancel ? .seconds(60) : .zero) }
        func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: file(name).path) }
        defer { if !exists("release") { try? Data().write(to: file("release")) } }
        guard await eventually("the command started", { exists("asked") }) else { return }
        if cancel { first.cancel() }
        #expect(await first.value == nil)
        let second = Task { await calls.token("WORK.example:8443", user: "sam-2") }
        let third = Task { await calls.token("work.example:8443", user: "sam-2") }
        await eventually("both are waiting") { await calls.waiting == 2 }
        try Data().write(to: file("release"))
        #expect(await second.value == "gho_justForTesting")
        #expect(await third.value == "gho_justForTesting")
        #expect(exists("finished"))
        #expect(try String(contentsOf: file("asked"), encoding: .utf8) == "auth token --hostname work.example:8443 --user sam-2\n")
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
        #expect(await calls.token("work.example", user: "sam") == "gho_justForTesting")
        #expect(await calls.token("work.example", user: "other") == nil)
        #expect(await calls.token("work.example", user: "sam_corp") == "gho_justForTesting")    // managed by a company
        for bad in ["", "sam' -x", "-sam", "sam two", "sam/", String(repeating: "a", count: 40)] {
            #expect(await calls.token("work.example", user: bad) == nil)
        }
        #expect(await calls.token("work.example", user: nil) == "gho_someOtherPerson")
    }
}
