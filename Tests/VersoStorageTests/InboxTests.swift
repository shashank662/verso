import Darwin
import Foundation
import Testing
@testable import VersoCore

@MainActor @Suite("Inbox and the verso command")
final class InboxTests: HomeTest {
    @Test func partialsAreClearedAwayWhenTheDiskIsFull() async throws {
        await #expect(processExitsWith: .success) { [inbox = home.inbox.path as String] in
            signal(SIGXFSZ, SIG_IGN)
            var limit = rlimit(rlim_cur: 0, rlim_max: 0)
            setrlimit(RLIMIT_FSIZE, &limit)
            #expect(throws: (any Error).self) { try Inbox.drop(InboxEvent(type: .idea, title: "private words"), into: URL(filePath: inbox, directoryHint: .isDirectory)) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.inbox.path) == [])
    }

    @Test func startupOnlyClearsAbandonedPartials() throws {
        let partial = home.inbox.appending(path: ".0000000000000000-\(UUID()).partial")
        let fd = open(partial.path, O_CREAT | O_EXLOCK | O_WRONLY, 0o600)
        try #require(fd >= 0)
        _ = try openStore()
        #expect(FileManager.default.fileExists(atPath: partial.path))
        close(fd)
        _ = try openStore()
        #expect(!FileManager.default.fileExists(atPath: partial.path))
    }

    private func drain() -> [InboxEvent] {
        var events: [InboxEvent] = []
        Inbox.drain(home.inbox) { events.append($0); return true }
        return events
    }
    private func put(_ text: String, as name: String) throws { try Data(text.utf8).write(to: home.inbox.appending(path: name)) }
    private var waiting: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: home.inbox.path)) ?? []).filter { $0 != "Rejected" }.sorted() }
    private var rejected: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: home.inbox.appending(path: "Rejected").path)) ?? []).sorted() }

    @Test func eventsArriveWholeAndInOrder() throws {
        var event = InboxEvent(type: .notify, title: "Build \"done\" 🕷️")
        (event.body, event.hook, event.link, event.level, event.details) = ("line 1\nline 2\u{0}", "build", "https://example.com/a?b=c", .warning, [Detail("Branch", "main"), Detail("", "")])
        try Inbox.drop(event, into: home.inbox, now: thisSecond)
        for i in 1..<40 { try Inbox.drop(InboxEvent(type: .idea, title: "\(i)"), into: home.inbox, now: thisSecond + Double(i) / 1000) }
        let events = drain()
        var first = try #require(events.first)
        #expect(first.at == thisSecond)
        first.at = nil
        #expect(first == event)
        #expect(events.dropFirst().map(\.title) == (1..<40).map(String.init))
        #expect(waiting == [])
    }

    @Test func theFolderIsMadeWhenMissing() throws {
        let folder = file("fresh/Inbox")
        try Inbox.drop(InboxEvent(type: .idea, title: "x"), into: folder)
        #expect(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        #expect(Inbox.drain(file("not there")) { _ in true }, "no folder means nothing is waiting")
        let locked = file("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        chmod(locked.path, 0o000)
        #expect(!Inbox.drain(locked) { _ in true }, "one that can't be read has to be looked at again")
        chmod(locked.path, 0o700)
    }

    @Test(arguments: ["../../escape", "a/b", "/etc/passwd", "", ".hidden", String(repeating: "long", count: 200), "nul\u{0}", "🕷️ %d %@"])
    func strangeIdsStayInTheFolderAndArrive(_ id: String) throws {
        try Inbox.drop(InboxEvent(id: id, type: .idea, title: "x"), into: home.inbox)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.root.path).allSatisfy { !$0.contains("escape") })
        #expect(drain().map(\.id) == [id] || id.isEmpty)
        #expect(waiting == [])
    }

    @Test(arguments: [
        "", "{", "null", "[]", "\"text\"", "[{\"title\": \"x\"}]", "{\"title\": 5}", "{\"title\": \"  \\n \"}", "{\"type\": \"idea\"}", "{\"title\": \"x\", \"type\": \"explode\"}", "\u{0}\u{0}\u{0}",
        String(repeating: "[", count: 50_000),
    ])
    func malformedFilesAreSetAside(_ text: String) throws {
        try put(text, as: "1.json"); try put("{\"title\": \"good\"}", as: "2.json")
        #expect(drain().map(\.title) == ["good"])
        #expect(waiting == [])
        #expect(rejected == ["1.json"])
    }

    @Test func forgivingWithTheRest() throws {
        try put(#"{"title": " t ", "url": "example.com/x", "level": "purple", "details": {"b": 2, "a": "one", "c": null, "d": [1]}, "body": 5, "hook": "  ", "extra": {}}"#, as: "1.json")
        try put(#"{"title": "t", "link": "javascript:alert(1)", "details": [["a", "b"], ["only one"]], "at": 1e300}"#, as: "2.json")
        let events = drain()
        #expect(events.count == 2)
        #expect(events[0].title == "t" && events[0].type == .notify && events[0].link == "https://example.com/x" && events[0].level == .info && events[0].hook == nil)
        #expect(events[0].details.map(\.label) == ["a", "b", "c", "d"])
        #expect(events[1].link == nil)
        #expect(events[1].details == [Detail("a", "b")])
    }

    @Test func tooLarge() throws {
        #expect(throws: CheckProblem.self) { try Inbox.drop(InboxEvent(type: .idea, title: String(repeating: "x", count: 70_000)), into: self.home.inbox) }
        #expect(waiting == [], "a refused event leaves nothing behind")
        try put("{\"title\": \"" + String(repeating: "x", count: Inbox.maxBytes) + "\"}", as: "big.json")
        let sparse = open(home.inbox.appending(path: "huge.json").path, O_CREAT | O_WRONLY, 0o600)
        ftruncate(sparse, 20 << 30); close(sparse)
        #expect(drain() == [])
        #expect(rejected == ["big.json", "huge.json"])
        let long = String(repeating: "y", count: 60_000)
        try Inbox.drop(InboxEvent(type: .idea, title: long), into: home.inbox)
        #expect(drain().map(\.title) == [long])
    }

    @Test func linksPipesAndFoldersAreRefusedWithoutHanging() async throws {
        let secret = file("secret.json"), pipe = home.inbox.appending(path: "2-pipe.json").path
        try Data("{\"title\": \"secret\"}".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: home.inbox.appending(path: "1-link.json"), withDestinationURL: secret)
        #expect(mkfifo(pipe, 0o600) == 0)
        try FileManager.default.createDirectory(at: home.inbox.appending(path: "3-folder.json/inside"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home.inbox.appending(path: "4-dangling.json").path, withDestinationPath: "/nowhere")
        try put("{\"title\": \"good\"}", as: "5.json")
        // On a thread of its own, because one that hangs can’t report it. A time limit for the whole test would also count the
        // minutes in which other tests keep the main thread busy.
        let read = Collector<[String]>()
        Thread.detachNewThread { [inbox = home.inbox] in
            var titles: [String] = []
            Inbox.drain(inbox) { titles.append($0.title); return true }
            read.add(titles)
        }
        guard await eventually("the inbox has been read", { read.count == 1 }) else {
            // Somebody who writes lets go of the thread that waits at the pipe.
            close(open(pipe, O_RDWR | O_NONBLOCK))
            return
        }
        #expect(read.all == [["good"]])
        #expect(waiting == [])
        #expect(FileManager.default.fileExists(atPath: secret.path), "what a link points to is not touched")
    }

    @Test func onlyTheLatestRejectsAreKept() throws {
        for i in 100..<150 { try put("bad", as: "\(i).json") }
        #expect(drain() == [])
        #expect(rejected == (130..<150).map { "\($0).json" })
    }

    @Test func aFailedSaveLeavesTheFileForLater() async throws {
        let store = try openStore(), engine = WatchEngine(store: store, secrets: MemorySecrets())
        defer { engine.stop() }
        try Inbox.drop(InboxEvent(type: .idea, title: "Keep me"), into: home.inbox)
        try store.db.execute("PRAGMA query_only = ON")
        engine.retryDelay = 0.05
        engine.start()
        await eventually("the save failed") { store.problem != nil }
        #expect(waiting.count == 1 && store.ideas.isEmpty)
        try store.db.execute("PRAGMA query_only = OFF")
        await eventually("the file is removed after the scheduled retry") { waiting.isEmpty }
        #expect(store.ideas.map(\.body) == ["Keep me"])
    }

    /// Running out of file handles says nothing about the event, so it must not be thrown out as a bad one.
    @Test func aFileThatCannotBeOpenedRightNowWaits() async throws {
        try put("{\"title\": \"patience\"}", as: "1.json")
        await #expect(processExitsWith: .success) { [inbox = home.inbox.path as String] in
            var limit = rlimit()
            getrlimit(RLIMIT_NOFILE, &limit)
            limit.rlim_cur = 64
            setrlimit(RLIMIT_NOFILE, &limit)
            var taken: [Int32] = []
            while case let fd = open("/dev/null", O_RDONLY), fd >= 0 { taken.append(fd) }
            #expect(Inbox.read(inbox + "/1.json") == .notNow)
            taken.forEach { close($0) }
            #expect(Inbox.read(inbox + "/1.json") != .notNow)
            #expect(Inbox.read(inbox + "/gone.json") == .notNow, "someone else was faster")
        }
        #expect(drain().map(\.title) == ["patience"])
    }

    @Test func manyWritersAtOnce() async throws {
        let inbox = home.inbox
        await withTaskGroup(of: Void.self) { group in
            for writer in 0..<8 {
                group.addTask { for i in 0..<50 { try? Inbox.drop(InboxEvent(id: "\(writer)-\(i)", type: .idea, title: "x"), into: inbox) } }
            }
        }
        // Read by two at the same time as well, as when an old copy of the app is still quitting.
        let first = WatchEngine(store: try openStore(), secrets: MemorySecrets())
        let second = WatchEngine(store: try openStore(), secrets: MemorySecrets())
        defer { first.stop(); second.stop() }
        var seen = [String]()
        first.added = { seen += $0.map(\.id) }
        second.added = first.added
        first.start()
        second.start()
        await eventually("both readers finish") { waiting.isEmpty }
        #expect(seen.count == 400 && Set(seen).count == 400)
        #expect(try openStore().ideas.count == 400)
        #expect(rejected == [])
    }

    // MARK: Filing

    @Test func theSameEventIsFiledOnce() throws {
        let store = try openStore()
        for type in [InboxEvent.Kind.idea, .task, .remind, .notify] {
            let event = InboxEvent(type: type, title: "\(type.rawValue)")
            #expect(store.receive(event).stored)
            let again = store.receive(event)
            #expect(again.stored && again.alert == nil, "stored, so its file goes away, but nothing new")
        }
        let counts: [Int] = [store.ideas.count, store.issues.count, store.reminders.count, store.alerts.count]
        #expect(counts == [1, 1, 1, 1])
        #expect(try openStore().receive(InboxEvent(id: "after a restart", type: .idea, title: "x")).stored)
        try expectScreenMatchesDisk(try openStore())
    }

    /// The app may stop between saving an event and removing its file.
    @Test func anEventReadAgainAfterACrashIsNotFiledTwice() async throws {
        try put("{\"title\": \"no id\", \"type\": \"idea\"}", as: "1.json"); try put("{\"id\": \"mine\", \"title\": \"with id\", \"type\": \"idea\"}", as: "2.json")
        let first = WatchEngine(store: try openStore(), secrets: MemorySecrets())
        var added = [String]()
        first.added = { [weak first] events in
            added += events.map(\.title)
            first?.stop()    // after the commit, before removal
        }
        first.start()
        await eventually("both ideas are filed") { added.count == 2 }
        #expect(waiting == ["1.json", "2.json"])
        let store = try openStore(), next = WatchEngine(store: store, secrets: MemorySecrets())
        defer { next.stop() }
        next.added = { added += $0.map(\.title) }
        next.start()
        await eventually("the receipts allow cleanup") { waiting.isEmpty }
        #expect(added == ["no id", "with id"])
        #expect(store.ideas.map(\.body).sorted() == ["no id", "with id"])
        // A script that reuses its file name still sends a new event each time.
        try put(#"{"title": "no id", "type": "idea"}"#, as: "1.json")
        next.drainInbox()
        await eventually("a new file has a new receipt") { waiting.isEmpty }
        #expect(store.ideas.count == 3)
    }

    @Test func eventsBecomeTheRightThings() throws {
        let store = try openStore()
        let when = thisSecond - 3600
        func send(_ type: InboxEvent.Kind, _ title: String, body: String = "") {
            var event = InboxEvent(type: type, title: title)
            (event.body, event.at) = (body, when)
            #expect(store.receive(event, now: thisSecond).stored)
        }
        send(.idea, "an idea #fun"); send(.task, "Fix login !high #auth", body: "details"); send(.remind, "call mom at 23:59 #family", body: "note")
        #expect(store.ideas.map(\.body) == ["An idea"] && store.ideas[0].labels == ["fun"] && store.ideas[0].createdAt == when)
        #expect(store.issues.map(\.title) == ["Fix login"] && store.issues[0].priority == .high && store.issues[0].labels == ["auth"] && store.issues[0].details == "details")
        #expect(store.reminders.map(\.title) == ["Call mom"] && store.reminders[0].notes == "note" && store.reminders[0].due?.minutes == 23 * 60 + 59)
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func anIdeaThatIsOnlyALabelIsNotLost() throws {
        let store = try openStore()
        #expect(store.receive(InboxEvent(type: .idea, title: "#groceries")).stored)
        #expect(store.ideas.count == 1)
        #expect(store.ideas.first?.body.isEmpty == false, "a blank row says nothing")
    }

    /// "Tomorrow" is the day after it was said, not the day after the app was next opened.
    @Test func datesCountFromWhenTheyWereSaid() throws {
        let store = try openStore(), calendar = store.calendar
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!, said = calendar.date(byAdding: .day, value: -1, to: noon)!
        for (type, title) in [(InboxEvent.Kind.remind, "call mom tomorrow at 6 pm"), (.remind, "stretch in 20 minutes"), (.task, "report by tomorrow")] {
            var event = InboxEvent(type: type, title: title)
            event.at = said
            #expect(store.receive(event, now: noon).stored)
        }
        let today = Due(noon, hasTime: false, calendar: calendar)
        #expect(store.reminders.first { $0.title == "Call mom" }?.due == Due(year: today.year, month: today.month, day: today.day, minutes: 18 * 60))
        let missed = store.reminders.first { $0.title == "Stretch" }
        #expect(missed?.due == Due(said + 1200, hasTime: true, calendar: calendar))
        #expect(missed?.snoozedUntil == noon + 10, "its time passed before the app was opened, so it rings now instead of never")
        #expect(store.reminders.first { $0.title == "Call mom" }?.snoozedUntil == nil)
        #expect(store.issues.first?.due == today)
    }

    @Test(arguments: [-1e300, -1e18, -1, 0, 5, 4e18, 1e300])
    func nonsenseDatesBecomeNow(_ at: Double) throws {
        let store = try openStore()
        for type in [InboxEvent.Kind.idea, .task, .remind, .notify] {
            var event = InboxEvent(type: type, title: "tomorrow \(type.rawValue)")
            event.at = Date(timeIntervalSince1970: at)
            #expect(store.receive(event, now: thisSecond).stored)
        }
        #expect(store.ideas.first?.createdAt == thisSecond)
        #expect(store.issues.first?.createdAt == thisSecond)
        #expect(store.alerts.first?.createdAt == thisSecond)
        try expectScreenMatchesDisk(store)
    }

    @Test func hooks() throws {
        let store = try openStore()
        var changes = 0
        store.watchesChanged = { changes += 1 }
        func send(_ title: String, hook: String = "Deploy") -> Alert? {
            var event = InboxEvent(type: .notify, title: title)
            event.hook = hook
            let result = store.receive(event, now: thisSecond)
            #expect(result.stored)
            return result.alert
        }
        #expect(send("one")?.title == "one")
        #expect(store.watches.map(\.name) == ["Deploy"])
        #expect(changes == 1)
        #expect(send("two", hook: "deploy")?.watchID == store.watches[0].id, "the name is not case-sensitive")
        #expect(store.watches.count == 1 && changes == 1)
        var watch = store.watches[0]
        (watch.name, watch.paused) = ("Deployments", true)
        store.updateWatch(watch)
        #expect(send("while paused") == nil)
        #expect(store.alerts.count == 2)
        watch = store.watches[0]
        watch.paused = false
        store.updateWatch(watch)
        for i in 0..<10 { _ = send("burst \(i)") }
        #expect(store.alerts.count == 12, "all are listed")
        #expect(send("one too many") == nil, "but a noisy one stops announcing")
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    // MARK: The real command

    private func verso(_ arguments: String..., input: String? = nil) throws -> (status: Int32, out: String, err: String) {
        try launch(versoCommand(), arguments, environment: ["VERSO_HOME": home.root.path], input: input)
    }

    @Test func theCommandDeliversEverythingWhileTheAppIsClosed() throws {
        #expect(try verso("notify", "Build failed", "3 tests", "broke", "--hook", "ci", "--detail", "Branch=main=x", "--link", "example.com/build", "--warning").status == 0)
        #expect(try verso("idea", "sing", "\"loudly\"", "🕷️").status == 0)
        #expect(try verso("task", "Fix login !high #auth").status == 0)
        #expect(try verso("remind", "call mom tomorrow at 6").status == 0)
        #expect(try verso("note", input: "piped\nin").status == 0)
        #expect(try verso("idea", "--", "--not-an-option").status == 0)
        #expect(waiting.count == 6)

        let store = try openStore()
        var alerts: [Alert] = []
        Inbox.drain(home.inbox) { let r = store.receive($0); if let a = r.alert { alerts.append(a) }; return r.stored }
        #expect(alerts.map(\.title) == ["Build failed"])
        #expect(alerts.first?.body == "3 tests broke" && alerts.first?.level == .warning && alerts.first?.link == "https://example.com/build")
        #expect(alerts.first?.details == [Detail("Branch", "main=x")])
        #expect(store.ideas.map(\.body) == ["--not-an-option", "piped\nin", "sing \"loudly\" 🕷️"])
        #expect(store.issues.map(\.title) == ["Fix login"])
        #expect(store.reminders.map(\.title) == ["Call mom"])
        #expect(store.reminders.first?.due?.minutes == 18 * 60)
        #expect(waiting == [])
    }

    @Test func theCommandExplainsItsMistakes() throws {
        #expect(try verso().out.contains("verso notify"))
        for (arguments, complaint) in [(["explode", "x"], "unknown command"), (["notify"], "nothing to send"), (["notify", "x", "--nope"], "unknown option"), (["notify", "x", "--hook"], "needs a value"),
                                       (["notify", "x", "--detail", "novalue"], "key=value"), (["notify", "x", "--link", "ftp://x"], "web address"), (["idea", "x", "--hook", "y"], "only work with notify"),
                                       (["idea", String(repeating: "x", count: 70_000)], "64 KB")] {
            let result = try launch(versoCommand(), arguments, environment: ["VERSO_HOME": home.root.path])
            #expect(result.status == 2 && result.err.contains(complaint), "\(arguments.first ?? ""): \(result)")
        }
        #expect(waiting == [])
    }

    @Test func tooMuchPipedTextIsRefusedBeforeThePipeCloses() async throws {
        let process = Process(), input = Pipe(), error = Pipe()
        process.executableURL = try versoCommand()
        process.arguments = ["idea"]
        process.environment = ["VERSO_HOME": home.root.path]
        process.standardInput = input
        process.standardError = error
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(repeating: 32, count: Inbox.maxBytes + 1))
        let end = Date.now + 2
        while process.isRunning, Date.now < end { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!process.isRunning, "there may never be an end to the input")
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 2)
        #expect(String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "verso: That’s too long. The limit is 64 KB.\n")
        #expect(waiting.isEmpty)
    }

    @Test func manyCommandsAtOnce() async throws {
        let tool = try versoCommand(), root = home.root.path
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                group.addTask {
                    await withCheckedContinuation { done in
                        DispatchQueue.global().async {
                            let result = try? launch(tool, ["idea", "number \(i)"], environment: ["VERSO_HOME": root])
                            #expect(result?.status == 0)
                            done.resume()
                        }
                    }
                }
            }
        }
        let store = try openStore()
        Inbox.drain(home.inbox) { store.receive($0).stored }
        #expect(store.ideas.map(\.body).sorted() == (0..<40).map { "number \($0)" }.sorted())
    }
}
