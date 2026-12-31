import AppKit
import Compression
import Testing
@testable import VersoCore
@testable import VersoUI

/// Libraries made up after what each app is known to write. None of them is real.
@MainActor final class ClipSourceTests {
    private let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "sources-\(UUID())", directoryHint: .isDirectory))
    private let board = NSPasteboard(name: .init("sources-\(UUID())"))
    private let desk: NotebookDesk, clips: Clips, store: Store
    private let now = Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down) - 60)
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=")!

    init() async throws {
        store = try Store(home: home)
        desk = NotebookDesk(store, board: board)
        desk.permission = { .alwaysDeny }
        desk.change { $0.readsPictures = false }
        desk.start()
        await desk.ready()
        clips = try #require(desk.clips)
    }

    isolated deinit {
        desk.stop()
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: home.root)
    }

    private func place(_ path: String) throws -> URL {
        let url = desk.library.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    private func everything() throws -> [String: Data] {
        let files = FileManager.default.enumerator(at: desk.library, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return try Dictionary(uniqueKeysWithValues: files.filter { !$0.hasDirectoryPath }.map { ($0.path, try Data(contentsOf: $0)) })
    }

    @discardableResult private func run(_ source: ClipSource, file: URL? = nil) async throws -> String {
        let before = try everything()
        await desk.maccy.find(in: desk.library)
        if file == nil { #expect(desk.maccy.sources.contains(source)) }
        desk.maccy.start(desk, from: source, file: file)
        await (try #require(desk.maccy.task)).value
        #expect(try everything() == before, "the other app’s files stay as they are")
        return try #require(desk.maccy.message)
    }

    private func pins() throws -> [Block] { try store.pins().compactMap { if case .block(let block) = $0 { block } else { nil } } }
    private func copies() async throws -> [String] { try await clips.list().map(\.text).sorted() }

    @Test func nothingIsOfferedWithoutAnotherApp() async throws {
        await desk.maccy.find(in: desk.library)
        #expect(desk.maccy.sources.isEmpty && desk.maccy.source == nil)
        // A container is recognised by its name alone.
        _ = try place("Containers/com.wiheads.paste/x")
        await desk.maccy.find(in: desk.library)
        #expect(desk.maccy.sources == [.paste])
    }

    @Test func alfred() async throws {
        let path = try place("Application Support/Alfred/Databases/clipboard.alfdb"), db = try Database(path: path.path)
        try db.execute("CREATE TABLE clipboard (item, ts decimal, app, apppath, dataType integer, dataHash)")
        func add(_ item: String, _ type: Int, _ file: String? = nil, app: String = "") throws {
            try db.run("INSERT INTO clipboard VALUES (?, ?, 'App', ?, ?, ?)", item, now.timeIntervalSinceReferenceDate, app, type, file)
        }
        try add("Hello from Alfred", 0, app: "/System/Applications/TextEdit.app")
        try add("Image: 1x1", 1, "a.png")
        try add("File: x", 2, "b.plist")
        try add("gone", 1, "missing.png")
        try add("outside", 1, "../clipboard.alfdb")
        try add("password: from an excluded app", 0, app: "/System/Applications/Passwords.app")
        let folder = path.path + ".data"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try png.write(to: URL(filePath: folder + "/a.png"))
        try PropertyListSerialization.data(fromPropertyList: ["/tmp/one.txt", "file:///tmp/two.txt"], format: .xml, options: 0).write(to: URL(filePath: folder + "/b.plist"))
        let snippet = try place("Application Support/Alfred/Alfred.alfredpreferences/snippets/Mail/Thanks [ABC].json")
        try Data(#"{"alfredsnippet":{"snippet":"Thank you very much","uid":"ABC","name":"Thanks","keyword":"ty"}}"#.utf8).write(to: snippet)
        try Data("not a snippet".utf8).write(to: snippet.deletingLastPathComponent().appending(path: "broken.json"))
        let message = try await run(.alfred)
        #expect(message.hasPrefix("Brought over 4 copies and 1 pin.") && message.contains("3 unreadable") && !message.contains("private"), "\(message)")
        #expect(!message.contains("letter"))
        let list = try await clips.list()
        #expect(list.first { $0.text == "Hello from Alfred" }?.bundleID == "com.apple.TextEdit")
        #expect(list.contains { $0.kind == .image } && list.contains { $0.fileCount == 2 })
        let pin = try #require(pins().first)
        #expect(pin.body == "Thank you very much" && pin.pinName == "Thanks" && pin.pinKey.isEmpty)
        #expect(try await run(.alfred).contains("5 already here"))
        db.close()
    }

    @Test func alfredSnippetsFromASyncedFolder() async throws {
        let synced = home.root.appending(path: "Synced")
        _ = try place("Application Support/Alfred/Alfred.alfredpreferences/prefs.plist")
        try FileManager.default.createDirectory(at: desk.library.appending(path: "Application Support/Alfred/Alfred.alfredpreferences"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["syncfolder": synced.path], format: .binary, options: 0)
            .write(to: place("Preferences/com.runningwithcrayons.Alfred-Preferences.plist"))
        let folder = synced.appending(path: "Alfred.alfredpreferences/snippets/Work")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"alfredsnippet":{"snippet":"Best regards","name":"Bye"}}"#.utf8).write(to: folder.appending(path: "a.json"))
        #expect(try await run(.alfred).hasPrefix("Brought over 0 copies and 1 pin."))
    }

    @Test func clipy() async throws {
        let path = try place("Application Support/com.clipy-app.Clipy/sqlite.db"), db = try Database(path: path.path)
        try db.execute("""
            CREATE TABLE "pasteboardHistories" ("id" TEXT PRIMARY KEY NOT NULL, "title" TEXT NOT NULL, "pasteboardTypes" TEXT NOT NULL, "deviceID" TEXT, "updateAt" INTEGER NOT NULL) STRICT;
            CREATE TABLE "pasteboardHistoryAssets" ("id" TEXT PRIMARY KEY NOT NULL, "pasteboardHistoryID" TEXT NOT NULL, "index" INTEGER NOT NULL, "pasteboardType" TEXT NOT NULL, "data" BLOB NOT NULL) STRICT;
            CREATE TABLE "snippetFolders" ("id" TEXT PRIMARY KEY NOT NULL, "title" TEXT NOT NULL, "index" INTEGER NOT NULL, "isEnabled" INTEGER NOT NULL) STRICT;
            CREATE TABLE "snippets" ("id" TEXT PRIMARY KEY NOT NULL, "folderID" TEXT NOT NULL, "title" TEXT NOT NULL, "content" TEXT NOT NULL, "index" INTEGER NOT NULL, "isEnabled" INTEGER NOT NULL) STRICT;
            INSERT INTO snippetFolders VALUES ('f', 'Mail', 0, 1);
            INSERT INTO snippets VALUES ('s2', 'f', 'Second', 'two words', 1, 1), ('s1', 'f', 'First', 'one word', 0, 0);
            """)
        func add(_ id: String, _ parts: [(String, Data)]) throws {
            try db.run("INSERT INTO pasteboardHistories VALUES (?, '', '[]', NULL, ?)", id, Int(now.timeIntervalSince1970))
            for (i, part) in parts.enumerated() { try db.run("INSERT INTO pasteboardHistoryAssets VALUES (?, ?, ?, ?, ?)", "\(id)\(i)", id, i, part.0, part.1) }
        }
        try add("new", [("public.utf8-plain-text", Data("Copied in Clipy".utf8)), ("public.rtf", Data(#"{\rtf1 Copied in Clipy}"#.utf8))])
        try add("old", [("NSStringPboardType", Data("An old name".utf8))])
        try add("secret", [("public.utf8-plain-text", Data("hidden".utf8)), ("org.nspasteboard.ConcealedType", Data())])
        let message = try await run(.clipy)
        #expect(message.hasPrefix("Brought over 3 copies and 2 pins.") && !message.contains("private"), "\(message)")
        #expect(try await copies() == ["An old name", "Copied in Clipy", "hidden"])
        #expect(Set(try pins().map(\.pinName)) == ["First", "Second"])
        #expect(try #require(await clips.list().first).createdAt.timeIntervalSince(now) == 0)
        db.close()
    }

    @Test func anOldClipyHasToBeUpdated() async throws {
        try Data("realm".utf8).write(to: place("Application Support/com.clipy-app.Clipy/default.realm"))
        #expect(try await run(.clipy) == "Update Clipy to 1.3 or later, open it once and try again.")
    }

    @Test(arguments: ["Containers/com.generalarcade.flycut/Data/Library/Preferences/", "Preferences/"]) func flycut(_ folder: String) async throws {
        let time = Int(now.timeIntervalSince1970)
        let store: [String: Any] = ["version": "0.7", "jcList": [
            ["Contents": "From Flycut", "Type": "NSStringPboardType", "Position": 0, "AppLocalizedName": "TextEdit", "AppBundleURL": "/System/Applications/TextEdit.app", "Timestamp": time],
            ["Contents": "Without a date", "Type": "NSStringPboardType", "Position": 1], ["Type": "nothing in it"],
        ], "favoritesList": [["Contents": "A favourite", "Type": "NSStringPboardType", "Position": 0]]]
        try PropertyListSerialization.data(fromPropertyList: ["store": store, "rememberNum": 40], format: .binary, options: 0).write(to: place(folder + "com.generalarcade.flycut.plist"))
        #expect(try await run(.flycut).hasPrefix("Brought over 2 copies and 1 pin."))
        #expect(try await copies() == ["From Flycut", "Without a date"])
        #expect(try pins().map(\.body) == ["A favourite"])
    }

    @Test func jumpcut() async throws {
        let list: [String: Any] = ["jcList": [["Contents": "From Jumpcut", "Position": 0, "Type": "NSStringPboardType"]]]
        try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0).write(to: place("Application Support/Jumpcut/JCEngine.save"))
        #expect(try await run(.jumpcut).hasPrefix("Brought over 1 copy and 0 pins."))
    }

    private func pack(_ data: Data, _ algorithm: Algorithm) throws -> Data {
        var all = Data()
        let filter = try OutputFilter(.compress, using: algorithm) { if let part = $0 { all += part } }
        try filter.write(data)
        try filter.finalize()
        return all
    }

    @Test func paste() async throws {
        let path = try place("Application Support/com.wiheads.paste-direct/db.sqlite"), db = try Database(path: path.path)
        try db.execute("""
            CREATE TABLE ZLISTENTITY (Z_PK INTEGER PRIMARY KEY, ZNAME VARCHAR, ZRAWTYPE INTEGER, ZRAWISLOCKED INTEGER);
            CREATE TABLE ZAPPLICATIONENTITY (Z_PK INTEGER PRIMARY KEY, ZBUNDLEIDENTIFIER VARCHAR);
            CREATE TABLE ZITEMENTITY (Z_PK INTEGER PRIMARY KEY, ZLIST INTEGER, ZSOURCEAPPLICATION INTEGER, ZDISPLAYORDERINPINBOARD INTEGER, ZCREATEDAT TIMESTAMP, ZTIMESTAMP TIMESTAMP, ZTITLE VARCHAR, ZIDENTIFIER VARCHAR);
            CREATE TABLE ZITEMDATAENTITY (Z_PK INTEGER PRIMARY KEY, ZITEM INTEGER, ZRAWPASTEBOARDITEMS BLOB);
            INSERT INTO ZLISTENTITY VALUES (1, 'History', 1, 0), (2, 'Work', 2, 0), (3, 'Locked', 2, 1);
            INSERT INTO ZAPPLICATIONENTITY VALUES (1, 'com.apple.TextEdit');
            """)
        func plist(_ text: String) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: [["types": ["public.utf8-plain-text"], "dataByType": ["public.utf8-plain-text": Data(text.utf8)]]], format: .binary, options: 0)
        }
        func json(_ text: String) -> Data { Data(#"[{"types":["public.utf8-plain-text"],"dataByType":{"public.utf8-plain-text":"\#(Data(text.utf8).base64EncodedString())"}}]"#.utf8) }
        func add(_ data: Data, list: Int = 1, title: String? = nil, id: String = "x") throws {
            let item = try db.insert("INSERT INTO ZITEMENTITY VALUES (NULL, ?, 1, 0, ?, 0, ?, ?)", list, now.timeIntervalSinceReferenceDate, title, id)
            try db.run("INSERT INTO ZITEMDATAENTITY VALUES (NULL, ?, ?)", item, data)
        }
        try add(Data([1]) + plist("plain list"))
        try add(Data([1]) + pack(plist("packed list"), .lzfse))
        try add(Data([1]) + pack(json("packed json"), .zlib))
        let name = UUID().uuidString, extra = try place("Application Support/com.wiheads.paste-direct/.db_SUPPORT/_EXTERNAL_DATA/\(name)")
        try plist("large one").write(to: extra)
        try add(Data([2]) + Data(name.utf8) + Data([0]))
        try add(Data([2]) + Data("../../../secret".utf8) + Data([0]))
        try add(Data([1]) + Data("something new".utf8))
        try add(Data([1]) + plist("on a pinboard"), list: 2, title: "Named")
        try add(Data([1]) + plist("locked"), list: 3)
        try add(Data([1]) + plist("example"), id: "onboarding-1")
        let message = try await run(.paste)
        #expect(message.hasPrefix("Brought over 4 copies and 1 pin.") && message.contains("2 unreadable"), "\(message)")
        #expect(try await copies() == ["large one", "packed json", "packed list", "plain list"])
        #expect(try pins().map(\.pinName) == ["Named"])
        db.close()
    }

    /// Paste changes its layout now and then. That has to be said, and not look like an empty history.
    @Test func anUnknownPaste() async throws {
        let db = try Database(path: place("Application Support/com.wiheads.paste-direct/db.sqlite").path)
        try db.execute("CREATE TABLE ZSOMETHINGELSE (Z_PK INTEGER)")
        #expect(try await run(.paste) == "I can’t read copies of this version of Paste.")
        db.close()
    }

    @Test func raycast() async throws {
        _ = try place("Application Support/com.raycast.macos/x")
        try FileManager.default.createDirectory(at: desk.library.appending(path: "Application Support/com.raycast.macos"), withIntermediateDirectories: true)
        await desk.maccy.find(in: desk.library)
        #expect(desk.maccy.source == .raycast && ClipSource.raycast.needsFile)
        // Nothing happens without a file.
        desk.maccy.start(desk, from: .raycast)
        #expect(desk.maccy.task == nil)
        let file = home.root.appending(path: "Snippets.json")
        try Data(#"[{"name":"Address","text":"Main Street 1","keyword":"!a"},{"text":"No name"}]"#.utf8).write(to: file)
        #expect(try await run(.raycast, file: file).hasPrefix("Brought over 0 copies and 2 pins."))
        #expect(Set(try pins().map(\.body)) == ["Main Street 1", "No name"])
        try Data("{}".utf8).write(to: file)
        #expect(try await run(.raycast, file: file).hasPrefix("That isn’t a snippet export."))
    }

    @Test func damagedFilesSaySo() async throws {
        try Data("SQLite format 3\0 and nothing else".utf8).write(to: place("Application Support/Alfred/Databases/clipboard.alfdb"))
        #expect(try await run(.alfred) == MaccyReader.damaged("Alfred").message)
        try Data("no list".utf8).write(to: place("Preferences/com.generalarcade.flycut.plist"))
        #expect(try await run(.flycut) == MaccyReader.damaged("Flycut").message)
    }

    @Test func aRefusalNamesTheApp() async throws {
        let file = try place("Application Support/Jumpcut/JCEngine.save")
        try Data("x".utf8).write(to: file)
        chmod(file.path, 0)
        await desk.maccy.find(in: desk.library)
        desk.maccy.start(desk, from: .jumpcut)
        await desk.maccy.task?.value
        #expect(desk.maccy.message == MaccyReader.refused("Jumpcut").message)
    }

    /// Its identifier can’t be looked up any more, but its name is still in the path.
    @Test func anExcludedAppThatIsGoneStaysExcluded() async throws {
        desk.change { $0.excluded = ["com.agilebits.onepassword7": "1Password 7", "com.apple.keychainaccess": "Keychain Access"] }
        func entry(_ text: String, _ app: String) -> [String: Any] { ["Contents": text, "Type": "NSStringPboardType", "AppBundleURL": app, "Timestamp": Int(now.timeIntervalSince1970)] }
        let store: [String: Any] = ["jcList": [entry("one", "/Applications/1Password 7.app"), entry("two", "file:///Applications/Old/1Password.app/"), entry("three", "/Nowhere/Keychain Access.app"),
                                               entry("fine", "/Applications/Gone Editor.app")]]
        try PropertyListSerialization.data(fromPropertyList: ["store": store], format: .binary, options: 0).write(to: place("Preferences/com.generalarcade.flycut.plist"))
        #expect(try await run(.flycut).contains("3 private or excluded"))
        #expect(try await copies() == ["fine"])
        #expect(try await clips.list().first?.bundleID == "")
    }

    @Test func aContainerLeftBehindDoesNotHideTheData() async throws {
        _ = try place("Containers/com.generalarcade.flycut/x")
        let store: [String: Any] = ["jcList": [["Contents": "here"]]]
        try PropertyListSerialization.data(fromPropertyList: ["store": store], format: .binary, options: 0).write(to: place("Preferences/com.generalarcade.flycut.plist"))
        #expect(try await run(.flycut).hasPrefix("Brought over 1 copy"))
        try FileManager.default.removeItem(at: desk.library.appending(path: "Preferences/com.generalarcade.flycut.plist"))
        #expect(try await run(.flycut) == "I couldn’t find Flycut’s copies. Open Flycut and try again.")
    }

    @Test func whatHasNoDateIsNotNew() async throws {
        let mine = try await clips.add(text: "mine", now: now)
        let time = Int(now.timeIntervalSince1970) - 3600
        let store: [String: Any] = ["jcList": [["Contents": "undated one"], ["Contents": "dated", "Timestamp": time], ["Contents": "undated two"]]]
        try PropertyListSerialization.data(fromPropertyList: ["store": store], format: .binary, options: 0).write(to: place("Preferences/com.generalarcade.flycut.plist"))
        for _ in 0..<2 {
            try await run(.flycut)
            #expect(try await clips.list().map(\.text) == ["mine", "dated", "undated one", "undated two"])
        }
        #expect(try await clips.list().first?.id == mine.id)
        // Jumpcut never says when. Its file does, a little, and that must not lift what is here already.
        let file = try place("Application Support/Jumpcut/JCEngine.save")
        try PropertyListSerialization.data(fromPropertyList: ["jcList": [["Contents": "undated two"], ["Contents": "jump"]]], format: .xml, options: 0).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: now - 60], ofItemAtPath: file.path)
        try await run(.jumpcut)
        #expect(try await clips.list().map(\.text) == ["mine", "jump", "dated", "undated one", "undated two"])
    }

    @Test func aRepeatedNameIsReadOnce() {
        let text = Data("x".utf8).base64EncodedString()
        let json = Data(("[{\"types\":[" + Array(repeating: "\"a\"", count: 300).joined(separator: ",") + "],\"dataByType\":{\"a\":\"\(text)\"}}]").utf8)
        #expect(ClipSource.items(in: json)?.count == 1)
    }

    /// Everything the other app has lies in a folder of ours by then.
    @Test func quittingWaitsUntilTheFolderIsGone() async throws {
        _ = try place("Application Support/Maccy/x")
        await desk.maccy.find(in: desk.library)
        var gone = false
        desk.maccy.open = { _ in
            try? await Task.sleep(for: .seconds(30))
            // What was being read takes a moment to stop.
            await Task.detached { _ = usleep(200_000) }.value
            await MainActor.run { gone = true }
            throw CancellationError()
        }
        desk.maccy.start(desk)
        await Task.yield()
        desk.maccy.stop()
        #expect(desk.maccy.task == nil && desk.maccy.isBusy)
        await desk.maccy.stopForQuit()
        #expect(gone)
        await Task.yield()
        #expect(!desk.maccy.isBusy)
    }

    /// A few large pictures must not cost the text behind them.
    @Test func whatIsTooLargeLeavesRoomForTheRest() throws {
        let copies = try ClipSource.Copies(home.root.appending(path: "copies.sqlite").path, room: 1000)
        defer { copies.db.close() }
        try copies.add([("public.png", Data(count: 2000))])
        try copies.add(text: "kept")
        try copies.add([("public.utf8-plain-text", Data(count: Copied.textLimit + 1))])
        try copies.add(text: String(repeating: "x", count: 990))
        try copies.add(text: "kept too")
        #expect(try copies.db.query("SELECT ZITEM FROM ZHISTORYITEMCONTENT ORDER BY 1") { $0.int(0) } == [2, 3, 4])
        #expect(try copies.db.first("SELECT ZVALUE IS NULL FROM ZHISTORYITEMCONTENT WHERE ZITEM = 3") { $0.bool(0) } == true)
        #expect(try copies.db.first("SELECT count(*) FROM ZHISTORYITEM") { $0.int(0) } == 5)
    }

    @Test func quittingWaitsForEveryOneThatWasGivenUp() async throws {
        _ = try place("Application Support/Maccy/x")
        await desk.maccy.find(in: desk.library)
        var ended = 0, started = 0
        desk.maccy.open = { _ in
            let slow = await MainActor.run { started += 1; return started == 2 }
            try? await Task.sleep(for: .seconds(30))
            await Task.detached { _ = usleep(slow ? 400_000 : 10_000) }.value
            await MainActor.run { ended += 1 }
            throw CancellationError()
        }
        for i in 1...2 {
            desk.maccy.start(desk)
            while started < i { await Task.yield() }
            desk.maccy.stop()
        }
        while ended < 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(desk.maccy.isBusy)
        await desk.maccy.stopForQuit()
        #expect(ended == 2)
    }

    @Test func snippetsOutOfReachAreMentioned() async throws {
        let folder = try place("Application Support/Alfred/Alfred.alfredpreferences/snippets/x").deletingLastPathComponent()
        chmod(folder.path, 0)
        defer { chmod(folder.path, 0o700) }
        await desk.maccy.find(in: desk.library)
        desk.maccy.start(desk, from: .alfred)
        await desk.maccy.task?.value
        #expect(desk.maccy.message?.contains("kept the snippets from me") == true && desk.maccy.message?.contains("Files & Folders") == true)
    }
}
