import Darwin
import Foundation
import Testing
@testable import VersoCore

/// Works out what the code says about real changes to real files.
@Suite("Files")
final class FileWatcherTests {
    private let folder: URL
    private let changes = Collector<String>()
    private let watcher: FileWatcher

    init() throws {
        // Deliberately the short spelling ("/var/…"), while the system reports "/private/var/…".
        folder = FileManager.default.temporaryDirectory.appending(path: "verso-files-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        watcher = FileWatcher { [changes] in changes.add(contentsOf: $0) }
    }

    deinit {
        watcher.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> String { folder.appending(path: name).path }
    private func write(_ text: String, to name: String) throws { try Data(text.utf8).write(to: folder.appending(path: name)) }
    private func append(_ text: String, to name: String) throws {
        let file = try FileHandle(forWritingTo: folder.appending(path: name))
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data(text.utf8))
    }
    /// The names that were reported and concern `target`. A folder that was only just made is reported as well, and left out
    /// here as it is in alerts.
    private func seen(_ target: String) -> [String] {
        let real = FileWatcher.realPath(path(target)), isFolder = (try? URL(filePath: real).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        return FileCheck.relevant(changes.all, to: path(target)).filter { !isFolder || $0 != real }.map { ($0 as NSString).lastPathComponent }
    }
    private func waitFor(_ target: String, _ name: String? = nil) async { await eventually("\(name ?? target) changed") { seen(target).contains(name ?? (target as NSString).lastPathComponent) } }

    /// Events come in order, so once a change made later is reported, whatever is missing by then was kept quiet.
    private func waitForAMarker(in target: String = "", _ name: String = "marker-\(UUID().uuidString)") async throws {
        try write("x", to: target.isEmpty ? name : "\(target)/\(name)")
        await eventually("the marker arrives") { changes.all.contains { $0.hasSuffix(name) } }
    }

    @Test func appendReplaceDeleteAndRename() async throws {
        try write("one\n", to: "log.txt")
        watcher.watch([path("log.txt")])
        try append("two\n", to: "log.txt")
        await waitFor("log.txt")
        changes.removeAll()
        try Data("three\n".utf8).write(to: folder.appending(path: "log.txt"), options: .atomic)
        await waitFor("log.txt")
        changes.removeAll()
        try FileManager.default.removeItem(atPath: path("log.txt"))
        await waitFor("log.txt")
        changes.removeAll()
        try write("back\n", to: "log.txt")
        await waitFor("log.txt")
        changes.removeAll()
        try FileManager.default.moveItem(atPath: path("log.txt"), toPath: path("other.txt"))
        await waitFor("log.txt")
        #expect(Set(changes.all.map { ($0 as NSString).lastPathComponent }) == ["log.txt"], "the neighbours are not our business")
    }

    @Test func aFileThatDoesNotExistYet() async throws {
        watcher.watch([path("later.txt"), path("new folder/deep/later.txt")])
        try write("x", to: "later.txt")
        try FileManager.default.createDirectory(atPath: path("new folder/deep"), withIntermediateDirectories: true)
        try write("x", to: "new folder/deep/later.txt")
        await waitFor("later.txt")
        await waitFor("new folder/deep/later.txt")
    }

    @Test func foldersAreWatchedAllTheWayDown() async throws {
        try FileManager.default.createDirectory(atPath: path("in/a/b"), withIntermediateDirectories: true)
        watcher.watch([path("in")])
        try write("x", to: "in/top.txt"); try write("x", to: "in/a/b/deep.txt"); try write("x", to: "outside.txt")
        await waitFor("in", "top.txt")
        await waitFor("in", "deep.txt")
        #expect(!seen("in").contains("outside.txt"))
    }

    @Test func taggingAFileIsNotAChange() async throws {
        for name in ["fresh.txt", "old.txt"] { try write("x", to: name) }
        utimes(path("old.txt"), [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)])
        watcher.watch([folder.path])
        try await waitForAMarker()
        changes.removeAll()
        for name in ["fresh.txt", "old.txt"] {
            setxattr(path(name), "com.apple.metadata:_kMDItemUserTags", "x", 1, 0, 0)
            chmod(path(name), 0o600)
            _ = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
        }
        try await waitForAMarker()
        #expect(seen("").allSatisfy { $0.hasPrefix("marker") }, "\(seen(""))")
    }

    /// Finder, unzip and AirDrop keep a file's own dates, so a new arrival can look years old.
    @Test(arguments: ["cp -p", "ditto"])
    func aCopyWithItsOldDatesIsStillNews(_ command: String) async throws {
        try FileManager.default.createDirectory(atPath: path("in"), withIntermediateDirectories: true)
        try write("x", to: "original.txt")
        utimes(path("original.txt"), [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)])
        watcher.watch([path("in")])
        #expect(await Shell.run("\(command) '\(path("original.txt"))' '\(path("in/copy.txt"))'").status == 0)
        await waitFor("in", "copy.txt")
    }

    @Test func halfFinishedDownloadsAreNotNews() async throws {
        try FileManager.default.createDirectory(atPath: path("Downloads"), withIntermediateDirectories: true)
        watcher.watch([path("Downloads")])
        // Chrome writes a .crdownload and renames it. Safari writes into a .download folder and moves the file out.
        try write("half", to: "Downloads/movie.mp4.crdownload")
        try FileManager.default.createDirectory(atPath: path("Downloads/song.mp3.download"), withIntermediateDirectories: true)
        try write("half", to: "Downloads/song.mp3.download/song.mp3"); try write("info", to: "Downloads/song.mp3.download/Info.plist"); try write("x", to: "Downloads/.DS_Store")
        try await waitForAMarker(in: "Downloads")
        func news() -> Set<String> { Set(seen("Downloads").filter { !$0.hasPrefix("marker") }) }
        #expect(news() == [])
        try FileManager.default.moveItem(atPath: path("Downloads/movie.mp4.crdownload"), toPath: path("Downloads/movie.mp4"))
        try FileManager.default.moveItem(atPath: path("Downloads/song.mp3.download/song.mp3"), toPath: path("Downloads/song.mp3"))
        try FileManager.default.removeItem(atPath: path("Downloads/song.mp3.download"))
        await waitFor("Downloads", "movie.mp4")
        await waitFor("Downloads", "song.mp3")
        #expect(news() == ["movie.mp4", "song.mp3"])
    }

    @Test func watchingSomethingElseLosesNothing() async throws {
        try write("x", to: "a.txt"); try write("x", to: "b.txt")
        watcher.watch([path("a.txt"), path("marker")])
        try await waitForAMarker("marker")
        for i in 0..<5 {
            // The change is still on its way when the list of files is replaced.
            try append("\(i)", to: "a.txt")
            watcher.watch(i % 2 == 0 ? [path("a.txt"), path("b.txt")] : [path("a.txt")])
            await waitFor("a.txt")
            changes.removeAll()
        }
    }

    /// Replacing the list while a change is being handed over makes the system drop that change, although it counts as delivered.
    @Test func aChangeThatWasCutOffComesAgain() async throws {
        try write("x", to: "a.txt"); try write("x", to: "b.txt")
        let cut = Collector<String>()
        watcher.isCutOff = { paths in
            guard cut.count == 1, paths.contains(where: { $0.hasSuffix("/a.txt") }) else { return false }
            cut.add("a.txt")
            return true
        }
        watcher.watch([path("a.txt"), path("marker")])
        try await waitForAMarker("marker")
        changes.removeAll()
        cut.add("from now on")
        try append("y", to: "a.txt")
        await eventually("the change is cut off") { cut.count == 2 }
        #expect(seen("a.txt") == [])
        watcher.watch([path("a.txt"), path("b.txt")])
        await waitFor("a.txt")
    }

    /// What happened before anybody watched the folder is no news, even if the others have been quiet for long.
    @Test func aFolderAddedLaterTellsNoOldNews() async throws {
        for f in ["quiet", "busy"] { try FileManager.default.createDirectory(atPath: path(f), withIntermediateDirectories: true) }
        watcher.watch([path("quiet")])
        try await Task.sleep(for: .seconds(2))
        // Nobody watches this folder yet.
        try write("x", to: "busy/gone.txt"); try write("x", to: "busy/before.txt")
        try await Task.sleep(for: .seconds(1))
        try FileManager.default.removeItem(atPath: path("busy/gone.txt"))
        try FileManager.default.moveItem(atPath: path("busy/before.txt"), toPath: path("busy/renamed.txt"))
        try await Task.sleep(for: .seconds(3))
        watcher.watch([path("quiet"), path("busy")])
        try await waitForAMarker(in: "busy")
        #expect(seen("busy").filter { !$0.hasPrefix("marker") } == [], "what happened before it was watched is told as news")
    }

    @Test(arguments: [40, 300]) func aListReplacedWhileItCatchesUpLosesNothing(_ count: Int) async throws {
        for f in ["in", "other"] { try FileManager.default.createDirectory(atPath: path(f), withIntermediateDirectories: true) }
        final class Box: @unchecked Sendable { var watcher: FileWatcher?; var isArmed = false; let turn = NSLock() }
        let box = Box(), heard = Collector<String>(), one = path("in"), two = path("other")
        let own = FileWatcher { paths in
            heard.add(contentsOf: paths)
            // The list is replaced in this very moment. Never by two at once: the engine has a queue for that, and this has turns.
            guard paths.contains(where: { $0.contains("/in/file") }), box.turn.try() else { return }
            defer { box.turn.unlock() }
            if box.isArmed { box.isArmed = false; box.watcher?.watch([one]) }
        }
        box.watcher = own
        defer { box.watcher = nil; own.stop() }
        own.watch([one])
        try await Task.sleep(for: .seconds(2))
        for i in 0..<count { try write("x", to: "in/file\(i)") }
        box.turn.withLock {
            own.watch([one, two])
            box.isArmed = true
        }
        try await Task.sleep(for: .seconds(4))
        try write("x", to: "in/marker")
        await eventually("the marker") { heard.all.contains { $0.hasSuffix("/marker") } }
        let all = heard.all.map { ($0 as NSString).lastPathComponent }.filter { $0.hasPrefix("file") }
        #expect(Set(all).count == count, "\(count - Set(all).count) files were never told")
    }

    @Test func stoppingReallyStops() async throws {
        try write("x", to: "a.txt")
        watcher.watch([path("a.txt"), path("marker")])
        try await waitForAMarker("marker")
        watcher.stop()
        watcher.stop()
        changes.removeAll()
        let other = Collector<String>(), control = FileWatcher { other.add(contentsOf: $0) }
        control.watch([path("a.txt")])
        try append("y", to: "a.txt")
        await eventually("another watcher hears it") { !other.all.isEmpty }
        control.stop()
        #expect(changes.all == [])
        watcher.watch([])
    }

    /// The last one to let go of a watcher may be its own callback.
    @Test func lettingGoDuringACallbackIsSafe() async throws {
        let entered = DispatchSemaphore(value: 0), leave = DispatchSemaphore(value: 0)
        var short: FileWatcher? = FileWatcher { _ in entered.signal(); leave.wait() }
        weak let still = short
        short?.watch([folder.path])
        try write("x", to: "x.txt")
        await withCheckedContinuation { done in DispatchQueue.global().async { #expect(entered.wait(timeout: .now() + 20) == .success); done.resume() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { leave.signal(); leave.signal() }
        short = nil
        await eventually("it is gone") { still == nil }
    }

    @Test func theWholeFolderMayComeAndGo() async throws {
        try FileManager.default.createDirectory(atPath: path("sub"), withIntermediateDirectories: true)
        try write("x", to: "sub/a.txt")
        watcher.watch([path("sub/a.txt")])
        try FileManager.default.removeItem(atPath: path("sub"))
        await eventually("it is gone") { !FileCheck.relevant(changes.all, to: path("sub/a.txt")).isEmpty }
        changes.removeAll()
        try FileManager.default.createDirectory(atPath: path("sub"), withIntermediateDirectories: true)
        try write("back", to: "sub/a.txt")
        await waitFor("sub/a.txt")
    }

    /// Opening a download or tagging it, seconds after it arrived.
    @Test func whatWasReportedOnceIsNotReportedAgainForATag() async throws {
        try FileManager.default.createDirectory(atPath: path("Downloads"), withIntermediateDirectories: true)
        watcher.watch([path("Downloads")])
        try write("done", to: "Downloads/a.part"); try FileManager.default.moveItem(atPath: path("Downloads/a.part"), toPath: path("Downloads/a.zip"))
        await waitFor("Downloads", "a.zip")
        changes.removeAll()
        setxattr(path("Downloads/a.zip"), "com.apple.lastuseddate#PS", "x", 1, 0, 0)
        try await waitForAMarker(in: "Downloads")
        #expect(!seen("Downloads").contains("a.zip"))
        try append("more", to: "Downloads/a.zip")
        await waitFor("Downloads", "a.zip")
    }

    @Test func aTemporaryFileThatCameAndWentWasNeverNews() async throws {
        try write("old", to: "kept.txt")
        watcher.watch([folder.path])
        for name in ["4913", "sedA1b2C3"] { try write("x", to: name); try FileManager.default.removeItem(atPath: path(name)) }
        try Data("new".utf8).write(to: folder.appending(path: "kept.txt"), options: .atomic)
        try await waitForAMarker()
        #expect(Set(seen("")).subtracting(["kept.txt"]).allSatisfy { $0.hasPrefix("marker") }, "\(seen(""))")
        #expect(seen("").contains("kept.txt"))
        changes.removeAll()
        try FileManager.default.removeItem(atPath: path("kept.txt"))
        await waitFor("", "kept.txt")
    }

    @Test func howOldAChangeMayBe() {
        func oldest(_ start: Double, _ last: Double, _ now: Double) -> Double { FileWatcher.oldest(start: start, lastDelivery: last, now: now) }
        #expect(oldest(1000, 5000, 5001) == 4971, "events may take a moment")
        #expect(oldest(1000, 2000, 9000) == 2000, "or a night, when the Mac slept in between")
        #expect(oldest(4990, 4990, 5001) == 4990, "but not from before the watch began")
        #expect(oldest(9000, 9000, 5000) == 4970, "unless the clock was set back since")
    }

    // MARK: Paths

    @Test func realPaths() throws {
        try write("x", to: "file.txt")
        let real = "/private" + folder.path
        #expect(FileWatcher.realPath(path("file.txt")) == real + "/file.txt")
        #expect(FileWatcher.realPath(path("missing.txt")) == real + "/missing.txt")
        #expect(FileWatcher.realPath(path("no/such/folder/missing.txt")) == real + "/no/such/folder/missing.txt", "also when the whole folder is gone")
        #expect(FileWatcher.realPath("~/x-\(folder.lastPathComponent)") == FileWatcher.realPath(NSHomeDirectory()) + "/x-\(folder.lastPathComponent)")
        #expect(FileWatcher.realPath("/") == "/")
        #expect(FileWatcher.realPath("") == "")
        try FileManager.default.createSymbolicLink(atPath: path("link.txt"), withDestinationPath: path("file.txt"))
        #expect(FileWatcher.realPath(path("link.txt")) == real + "/file.txt")
    }

    @Test func whatConcernsAWatch() {
        let target = "/nowhere/real/app"
        func relevant(_ paths: [String]) -> [String] { FileCheck.relevant(paths, to: target) }
        #expect(relevant(["/nowhere/real/app", "/nowhere/real/app/x", "/nowhere/real/apple", "/nowhere/real"]) == ["/nowhere/real/app", "/nowhere/real/app/x"])
        #expect(relevant(["/nowhere/real/app/x", "/nowhere/real/app/x"]) == ["/nowhere/real/app/x"], "once each")
        #expect(relevant(["/nowhere/real/"]) == ["/nowhere/real/"])
        #expect(relevant(["/nowhere/real/app/", "/nowhere/real/app/sub/"]) == ["/nowhere/real/app/", "/nowhere/real/app/sub/"])
        #expect(relevant(["/nowhere/re/", "/nowhere/real/apple/"]) == [])
        #expect(relevant(["/nowhere/real/app/.DS_Store", "/nowhere/real/app/~$doc.docx", "/nowhere/real/app/.x.swp", "/nowhere/real/app/f.txt.sb-1a2b-Xy", "/nowhere/real/app/a.zip.download/a.zip"]) == [])
        #expect(FileCheck.relevant(["/nowhere/real/notes.tmp"], to: "/nowhere/real/notes.tmp") == ["/nowhere/real/notes.tmp"], "asked for by name")
    }

    // MARK: What to say

    private func say(_ name: String, matching: String = "", changed: [String]? = nil, offset: Int?) -> (AlertDraft?, Int?) {
        FileCheck.alert(for: "Log", path: path(name), matching: matching, changed: changed ?? [FileWatcher.realPath(path(name))], offset: offset)
    }

    @Test func plainFiles() throws {
        try write("one\ntwo\n", to: "a.txt")
        let (draft, offset) = say("a.txt", offset: 4)
        #expect(draft?.title == "Log changed" && draft?.body == "two" && offset == 8)
        #expect(draft?.details.map(\.label) == ["Size", "Was", "Last line"])
        #expect(draft?.link == URL(fileURLWithPath: FileWatcher.realPath(path("a.txt"))).absoluteString)
        try Data([0, 1, 2, 3, 0xFF, 10]).write(to: folder.appending(path: "b.bin"))
        #expect(say("b.bin", offset: 0).0?.details.map(\.label) == ["Size", "Was"], "binary files have no last line")
        try FileManager.default.removeItem(atPath: path("a.txt"))
        let gone = say("a.txt", offset: 8)
        #expect(gone.0?.title == "Log is gone" && gone.0?.level == .warning && gone.1 == nil)
        #expect(say("a.txt", offset: nil).0 == nil, "nothing to say if it was never there")
        #expect(FileCheck.stamp(path("a.txt")) == nil)
    }

    /// When the system loses track, it asks to look at a whole folder again. A file that is as it was has nothing to say.
    @Test func lookingAgainFindsOnlyWhatChanged() throws {
        try write("same", to: "a.txt"); try write("an error\n", to: "log.txt")
        let again = [FileCheck.inside(FileWatcher.realPath(folder.path))]
        for (name, matching) in [("a.txt", ""), ("log.txt", "error")] {
            var known = FileCheck.remember(path(name), matching, WatchState())
            #expect(FileCheck.look(at: path(name), name: "x", matching: matching, changed: again, known: known) == (nil, known))
            try append("error\n", to: name)
            let seen = FileCheck.look(at: path(name), name: "x", matching: matching, changed: again, known: known)
            #expect(seen.draft != nil && seen.state != known)
            known = seen.state
            #expect(FileCheck.look(at: path(name), name: "x", matching: matching, changed: again, known: known) == (nil, known))
        }
    }

    @Test func aLogThatCouldNotBeReadForAWhileIsNotReadTwice() throws {
        try write("error one\n", to: "log.txt")
        func look(_ known: WatchState) -> (draft: AlertDraft?, state: WatchState) { FileCheck.look(at: path("log.txt"), name: "x", matching: "error", changed: [], known: known) }
        chmod(path("log.txt"), 0o200)
        var state = FileCheck.remember(path("log.txt"), "error", WatchState())
        try append("fine\n", to: "log.txt")
        state = look(state).state
        chmod(path("log.txt"), 0o600)
        try append("error two\n", to: "log.txt")
        #expect(look(state).draft?.body == "error two" && look(state).draft?.details.count == 1)
    }

    @Test func matchingLines() throws {
        try write("start\nERROR one\nfine\nan error two\n", to: "log.txt")
        let all = say("log.txt", matching: "error", offset: 0)
        #expect(all.0?.title == "“error” ×2 in Log" && all.0?.body == "an error two" && all.0?.details.map(\.value) == ["ERROR one", "an error two"])
        let end = try #require(all.1)
        #expect(say("log.txt", matching: "error", offset: end).0 == nil, "each line is news once")
        try append("fine\n", to: "log.txt")
        #expect(say("log.txt", matching: "error", offset: end).0 == nil)
        try append("Error three\n", to: "log.txt")
        #expect(say("log.txt", matching: "error", offset: end).0?.title == "“error” in Log")
        try write("error after rotation\n", to: "log.txt")
        #expect(say("log.txt", matching: "error", offset: 500).0?.body == "error after rotation", "a smaller file is a new one")
    }

    @Test func aLineIsReadWholeEvenWhenItArrivesInPieces() throws {
        try write("fine\nsome ERR", to: "log.txt")
        let first = say("log.txt", matching: "error", offset: 0)
        #expect(first.0 == nil)
        try append("OR here\nnext\n", to: "log.txt")
        let second = say("log.txt", matching: "error", offset: first.1)
        #expect(second.0?.body == "some ERROR here")
        #expect(say("log.txt", matching: "error", offset: second.1).0 == nil)
        // One that never gets its line break still counts, once.
        try append("last error", to: "log.txt")
        let third = say("log.txt", matching: "error", offset: second.1)
        #expect(third.0?.body == "last error")
        #expect(say("log.txt", matching: "error", offset: third.1).0 == nil)
    }

    @Test func aBusyLogIsReadToTheEnd() throws {
        try write("ERROR at the very start\n" + String(repeating: "chatter chatter chatter\n", count: 40_000) + "ERROR at the end\n", to: "log.txt")
        #expect(say("log.txt", matching: "error", offset: 0).0?.title == "“error” ×2 in Log")
    }

    @Test func folders() throws {
        try FileManager.default.createDirectory(atPath: path("in"), withIntermediateDirectories: true)
        try write("x", to: "in/a.txt")
        let a = FileWatcher.realPath(path("in/a.txt")), gone = FileWatcher.realPath(path("in/gone.txt"))
        #expect(say("in", changed: [a], offset: 0).0?.title == "a.txt changed")
        #expect(say("in", changed: [gone], offset: 0).0?.title == "gone.txt was removed")
        let both = say("in", changed: [a, gone], offset: 0).0
        #expect(both?.title == "2 files changed" && both?.body == "In Log: a.txt, gone.txt" && both?.details == [Detail("Changed", "a.txt"), Detail("Removed", "gone.txt")])
        #expect(say("in", changed: [FileWatcher.realPath(path("in")) + "/"], offset: 0).0 == nil)
        #expect(say("in", offset: 0).0 == nil, "the folder itself is not a file in it")
        #expect(FileCheck.stamp(path("in"))?.size == 0)
    }
}
