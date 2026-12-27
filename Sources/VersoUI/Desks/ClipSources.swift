import AppKit
import Compression
import UniformTypeIdentifiers
import VersoCore

/// Other clipboard apps whose copies Verso can bring over.
///
/// Each keeps them in its own way. They are put into tables like Maccy’s, in Verso’s private temporary folder, and from there on
/// everything is the same for all: what is private, what is here already, how much is kept. The original is only ever read.
enum ClipSource: String, CaseIterable, Identifiable, Sendable {
    case maccy, alfred, clipy, flycut, jumpcut, paste, raycast
    var id: Self { self }

    var title: String {
        switch self {
        case .maccy: "Maccy"
        case .alfred: "Alfred"
        case .clipy: "Clipy"
        case .flycut: "Flycut"
        case .jumpcut: "Jumpcut"
        case .paste: "Paste"
        case .raycast: "Raycast"
        }
    }

    var note: String? {
        switch self {
        case .flycut, .jumpcut: "Quit \(title) first, so that it saves its latest copies."
        case .raycast: "Snippets only. In Raycast, run Export Snippets and choose that file here."
        default: nil
        }
    }

    /// Raycast encrypts what it keeps. Its export is the only way.
    var needsFile: Bool { self == .raycast }

    /// Where an app may keep its copies, the likeliest first.
    private var places: [String] {
        switch self {
        case .maccy: []
        case .alfred: ["Application Support/Alfred/Databases/clipboard.alfdb", "Application Support/Alfred/Alfred.alfredpreferences"]
        case .clipy: ["Application Support/com.clipy-app.Clipy/sqlite.db", "Application Support/com.clipy-app.Clipy/default.realm"]
        case .flycut: ["Containers/com.generalarcade.flycut/Data/Library/Preferences/com.generalarcade.flycut.plist", "Preferences/com.generalarcade.flycut.plist"]
        case .jumpcut: ["Application Support/Jumpcut/JCEngine.save"]
        case .paste: ["Application Support/com.wiheads.paste-direct/db.sqlite", "Containers/com.wiheads.paste/Data/Library/Application Support/Paste/db.sqlite",
                      "Containers/com.wiheads.paste-setapp/Data/Library/Application Support/Paste/db.sqlite", "Application Support/com.wiheads.paste/db.sqlite",
                      "Application Support/com.wiheads.paste-setapp/db.sqlite", "Application Support/com.wiheads.paste/Paste.db"]
        case .raycast: ["Application Support/com.raycast.macos"]
        }
    }

    /// All that seem to be there. One that macOS keeps from us counts as well, so that reading it can say what to do.
    func places(in library: URL) -> [URL] { places.filter { Self.isThere($0, in: library) }.map { library.appending(path: $0) } }

    /// macOS tells people when one app looks into the container of another. Its name in the list of containers says enough, so nothing
    /// is touched before somebody has asked for it.
    static func isThere(_ path: String, in library: URL) -> Bool {
        let parts = path.split(separator: "/", maxSplits: 2)
        if parts.count > 1, parts[0] == "Containers" {
            return (try? FileManager.default.contentsOfDirectory(atPath: library.appending(path: "Containers").path))?.contains(String(parts[1])) == true
        }
        return access(library.appending(path: path).path, F_OK) == 0 || errno == EACCES || errno == EPERM
    }

    @concurrent static func found(in library: URL) async -> [ClipSource] { allCases.filter { !$0.places(in: library).isEmpty } }

    // MARK: Reading

    /// Fills Maccy’s tables. `private` is a folder nobody else reads, for a copy of the database.
    func fill(_ copies: Copies, from place: URL, in folder: URL) throws {
        switch self {
        case .maccy: break
        case .alfred: try alfred(copies, place, folder)
        case .clipy: try clipy(copies, place, folder)
        case .flycut: try flycut(copies, place)
        case .jumpcut: try jumpcut(copies, place)
        case .paste: try paste(copies, place, folder)
        case .raycast: try raycast(copies, place)
        }
    }

    /// Maccy’s tables, as far as they are read.
    final class Copies {
        let db: Database
        /// Snippets have no date. This keeps them in their order, the first one newest.
        private var order = 0.0
        private let start = Date.now
        init(_ path: String, room: Int = 2 << 30) throws {
            self.room = room
            db = try Database(path: path)
            try db.execute("""
                PRAGMA journal_mode = DELETE; PRAGMA synchronous = OFF;
                CREATE TABLE ZHISTORYITEM (Z_PK INTEGER PRIMARY KEY, ZFIRSTCOPIEDAT TIMESTAMP, ZLASTCOPIEDAT TIMESTAMP, ZAPPLICATION VARCHAR, ZPIN VARCHAR, ZTITLE VARCHAR);
                CREATE TABLE ZHISTORYITEMCONTENT (Z_PK INTEGER PRIMARY KEY, ZITEM INTEGER, ZTYPE VARCHAR, ZVALUE BLOB);
                CREATE INDEX parts ON ZHISTORYITEMCONTENT (ZITEM);
                """)
        }

        /// What else to say if a part of it is out of reach.
        var refused: String?

        /// Not a letter, so nothing is said about one.
        static let pinned = "•"

        /// Before the name of an app whose identifier nobody can tell.
        static let gone = "?"
        /// Somebody’s whole history can be large, but not without end.
        private var room: Int

        /// `unsure` is when it can have been at the latest, if the app doesn’t say.
        func add(_ parts: [(type: String, data: Data?)], app: String = "", date: Date? = nil, unsure: Date? = nil, isPinned: Bool = false, name: String = "") throws {
            try Task.checkCancellation()
            order += 1
            // What Verso wouldn’t take anyway must not use up the room of the others. Its name stays, because that can say “private”.
            let parts: [(type: String, data: Data?)] = parts.map { part in
                let fits = (part.data?.count ?? 0) <= MaccyReader.limit(.init(part.type))
                return (part.type, fits ? part.data : nil)
            }
            let size = parts.reduce(0) { $0 + ($1.data?.count ?? 0) }, fits = size <= room
            if fits { room -= size }
            let seconds = (date ?? (unsure ?? start) - order).timeIntervalSinceReferenceDate
            let id = try db.insert("INSERT INTO ZHISTORYITEM (ZFIRSTCOPIEDAT, ZLASTCOPIEDAT, ZAPPLICATION, ZPIN, ZTITLE) VALUES (?, ?, ?, ?, ?)",
                                   date == nil ? nil as Double? : seconds, seconds, app, isPinned ? Self.pinned : "", name)
            for part in parts where fits { try db.run("INSERT INTO ZHISTORYITEMCONTENT (ZITEM, ZTYPE, ZVALUE) VALUES (?, ?, ?)", id, part.type, part.data) }
        }

        /// Something is there that Verso can’t read. An entry without contents is counted as that.
        func addUnreadable() throws { try add([]) }

        func add(text: String, app: String = "", date: Date? = nil, unsure: Date? = nil, isPinned: Bool = false, name: String = "") throws {
            try add([(NSPasteboard.PasteboardType.string.rawValue, Data(text.utf8))], app: app, date: date, unsure: unsure, isPinned: isPinned, name: name)
        }
    }

    private var damaged: CheckProblem { MaccyReader.damaged(title) }

    /// A file somebody else may be writing, or one that is much too large.
    private func contents(_ url: URL, limit: Int = 100 << 20) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw MaccyReader.failure(title) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { throw damaged }
        return try file.read(upToCount: limit) ?? Data()
    }

    private func columns(_ table: String, _ db: Database) throws -> Set<String> {
        Set(try db.query("SELECT name FROM pragma_table_info(?)", table) { $0.text(0) })
    }

    private func bundle(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let url = path.hasPrefix("file://") ? URL(string: path) ?? URL(filePath: path) : URL(filePath: path)
        return Bundle(url: url)?.bundleIdentifier ?? Copies.gone + url.deletingPathExtension().lastPathComponent
    }

    // MARK: Alfred

    private func alfred(_ copies: Copies, _ place: URL, _ folder: URL) throws {
        let library = place.path.components(separatedBy: "/Application Support/Alfred/")[0]
        // Its settings, with the snippets, can live in a folder that is synced.
        var settings = [URL(filePath: library + "/Application Support/Alfred")]
        if let data = try? contents(URL(filePath: library + "/Preferences/com.runningwithcrayons.Alfred-Preferences.plist")),
           let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let synced = list["syncfolder"] as? String {
            settings.insert(URL(filePath: (synced as NSString).expandingTildeInPath), at: 0)
        }
        struct File: Decodable { struct Snippet: Decodable { var snippet: String; var name: String? }; var alfredsnippet: Snippet }
        for home in settings {
            let snippets = home.appending(path: "Alfred.alfredpreferences/snippets")
            var names: [String] = []
            do { names = try FileManager.default.subpathsOfDirectory(atPath: snippets.path) }
            catch let error as CocoaError {
                if error.code == .fileReadNoPermission { copies.refused = "macOS kept the snippets from me. \(MaccyReader.permission)" }
                else if error.code != .fileReadNoSuchFile { try copies.addUnreadable() }
            }
            for name in names.sorted().prefix(5000) where name.hasSuffix(".json") {
                guard let data = try? contents(snippets.appending(path: name), limit: 2 << 20), let file = try? JSONDecoder().decode(File.self, from: data) else { try copies.addUnreadable(); continue }
                try copies.add(text: file.alfredsnippet.snippet, isPinned: true, name: file.alfredsnippet.name ?? "")
            }
            if !names.isEmpty { break }
        }
        guard place.pathExtension == "alfdb" else { return }
        let db = try MaccyReader.copy(place, to: folder.appending(path: "alfred.sqlite"), title)
        defer { db.close() }
        let has = try columns("clipboard", db)
        guard has.isSuperset(of: ["item", "ts"]) else { throw damaged }
        func column(_ name: String) -> String { has.contains(name) ? name : "NULL" }
        let next = try db.cursor("SELECT item, ts, \(column("apppath")), \(column("dataType")), \(column("dataHash")) FROM clipboard ORDER BY ts DESC LIMIT 2000") {
            (item: $0.text(0), time: $0.double(1), app: $0.text(2), type: $0.int(3), file: $0.text(4))
        }
        let extra = URL(filePath: place.path + ".data")
        while let row = try next() {
            let date = Date(timeIntervalSinceReferenceDate: row.time), app = bundle(row.app)
            // Pictures and lists of files lie next to the database.
            let data = row.file.isEmpty || row.file.contains("/") ? nil : try? contents(extra.appending(path: row.file), limit: Copied.tiffLimit)
            switch row.type {
            case 0: try copies.add(text: row.item, app: app, date: date)
            case 1:
                guard let data, let type = picture(data) else { try copies.addUnreadable(); continue }
                try copies.add([(type, data)], app: app, date: date)
            case 2:
                var paths = row.item.hasPrefix("/") ? [row.item] : []
                if let data, let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] { paths = list }
                try copies.add(paths.compactMap { path in
                    let url = path.hasPrefix("file://") ? URL(string: path) : path.hasPrefix("/") ? URL(filePath: path) : nil
                    return url.map { (NSPasteboard.PasteboardType.fileURL.rawValue, Data($0.absoluteString.utf8)) }
                }, app: app, date: date)
            default: try copies.addUnreadable()
            }
        }
    }

    private func picture(_ data: Data) -> String? {
        CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary).flatMap { CGImageSourceGetType($0) as String? }
    }

    // MARK: Clipy

    private func clipy(_ copies: Copies, _ place: URL, _ folder: URL) throws {
        guard place.lastPathComponent == "sqlite.db" else { throw CheckProblem("Update Clipy to 1.3 or later, open it once and try again.") }
        let db = try MaccyReader.copy(place, to: folder.appending(path: "clipy.sqlite"), title)
        defer { db.close() }
        guard try columns("snippets", db).isSuperset(of: ["folderID", "title", "content", "index"]),
              try columns("pasteboardHistories", db).isSuperset(of: ["id", "updateAt"]),
              try columns("pasteboardHistoryAssets", db).isSuperset(of: ["pasteboardHistoryID", "index", "pasteboardType", "data"]) else { throw damaged }
        for (name, text) in try db.query("""
            SELECT s.title, s.content FROM snippets s LEFT JOIN snippetFolders f ON f.id = s.folderID ORDER BY f."index", s."index" LIMIT 5000
            """, map: { ($0.text(0), $0.text(1)) }) { try copies.add(text: text, isPinned: true, name: name) }
        let next = try db.cursor("SELECT id, updateAt FROM pasteboardHistories ORDER BY updateAt DESC LIMIT 2000") { ($0.text(0), $0.double(1)) }
        while let (id, time) = try next() {
            let parts = try db.query("""
                SELECT pasteboardType, CASE WHEN length(data) <= \(Copied.tiffLimit) THEN data END FROM pasteboardHistoryAssets
                WHERE pasteboardHistoryID = ? ORDER BY "index"
                """, id) { (type: Self.modern($0.text(0)), data: $0.data(1)) }
            try copies.add(parts, date: Date(timeIntervalSince1970: time))
        }
    }

    /// Names from before macOS 10.6 are still about.
    private static func modern(_ type: String) -> String {
        switch type {
        case "NSStringPboardType": NSPasteboard.PasteboardType.string.rawValue
        case "NSRTFPboardType", "NeXT Rich Text Format v1.0 pasteboard type": NSPasteboard.PasteboardType.rtf.rawValue
        case "NSHTMLPboardType", "Apple HTML pasteboard type": NSPasteboard.PasteboardType.html.rawValue
        case "NSTIFFPboardType", "NeXT TIFF v4.0 pasteboard type": NSPasteboard.PasteboardType.tiff.rawValue
        case "NSURLPboardType", "Apple URL pasteboard type": NSPasteboard.PasteboardType.URL.rawValue
        default: type
        }
    }

    // MARK: Flycut and Jumpcut

    private func flycut(_ copies: Copies, _ place: URL) throws {
        let data = try contents(place)
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw damaged }
        guard let store = list["store"] as? [String: Any] else { throw CheckProblem("Flycut hasn’t saved any copies. Quit it and try again.") }
        try add(store["favoritesList"], copies, place, isPinned: true)
        try add(store["jcList"], copies, place)
    }

    private func jumpcut(_ copies: Copies, _ place: URL) throws {
        let data = try contents(place)
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw damaged }
        try add(list["jcList"], copies, place)
    }

    /// Flycut grew out of Jumpcut, and both still write the same list. What has no date can’t be newer than the oldest that has one, or
    /// than the file.
    private func add(_ list: Any?, _ copies: Copies, _ place: URL, isPinned: Bool = false) throws {
        let entries = (list as? [[String: Any]] ?? []).prefix(2000).map { entry in
            let time = (entry["Timestamp"] as? NSNumber)?.doubleValue ?? 0
            return (text: entry["Contents"] as? String, app: entry["AppBundleURL"] as? String ?? "", date: time > 0 ? Date(timeIntervalSince1970: time) : nil)
        }
        let saved = (try? FileManager.default.attributesOfItem(atPath: place.path))?[.modificationDate] as? Date
        let unsure = entries.compactMap(\.date).min() ?? saved
        for entry in entries {
            guard let text = entry.text else { try copies.addUnreadable(); continue }
            try copies.add(text: text, app: bundle(entry.app), date: entry.date, unsure: unsure, isPinned: isPinned)
        }
    }

    // MARK: Paste

    private func paste(_ copies: Copies, _ place: URL, _ folder: URL) throws {
        let db = try MaccyReader.copy(place, to: folder.appending(path: "paste.sqlite"), title)
        defer { db.close() }
        let lists = try columns("ZLISTENTITY", db), items = try columns("ZITEMENTITY", db)
        guard items.isSuperset(of: ["ZLIST", "ZSOURCEAPPLICATION", "ZDISPLAYORDERINPINBOARD", "ZCREATEDAT", "ZTIMESTAMP", "ZTITLE"]),
              try columns("ZITEMDATAENTITY", db).isSuperset(of: ["ZITEM", "ZRAWPASTEBOARDITEMS"]), lists.isSuperset(of: ["ZNAME", "ZRAWTYPE"]),
              try columns("ZAPPLICATIONENTITY", db).contains("ZBUNDLEIDENTIFIER") else { throw CheckProblem("I can’t read copies of this version of Paste.") }
        // Sort only ids and dates, never pictures. What is locked there stays there. So do the examples Paste itself brings.
        let mine = (lists.contains("ZRAWISLOCKED") ? "coalesce(l.ZRAWISLOCKED, 0) = 0" : "1") +
            (items.contains("ZIDENTIFIER") ? " AND coalesce(s.ZIDENTIFIER NOT LIKE 'onboarding-%', 1)" : "")
        let next = try db.cursor("""
            SELECT coalesce(l.ZRAWTYPE, 0) = 2, coalesce(s.ZCREATEDAT, s.ZTIMESTAMP), s.ZTITLE, a.ZBUNDLEIDENTIFIER, d.rowid
            FROM ZITEMENTITY s JOIN ZITEMDATAENTITY d ON d.ZITEM = s.Z_PK LEFT JOIN ZLISTENTITY l ON l.Z_PK = s.ZLIST
            LEFT JOIN ZAPPLICATIONENTITY a ON a.Z_PK = s.ZSOURCEAPPLICATION
            WHERE \(mine)
            ORDER BY 1 DESC, CASE WHEN l.ZRAWTYPE = 2 THEN l.Z_PK END, CASE WHEN l.ZRAWTYPE = 2 THEN s.ZDISPLAYORDERINPINBOARD END, 2 DESC, d.rowid LIMIT 3000
            """) { (isPinned: $0.bool(0), time: $0.double(1), name: $0.text(2), app: $0.text(3), id: $0.int(4)) }
        let extra = place.deletingLastPathComponent().appending(path: ".db_SUPPORT/_EXTERNAL_DATA")
        var seen = 0, understood = 0
        while let row = try next() {
            seen += 1
            let data = try db.first("SELECT CASE WHEN length(ZRAWPASTEBOARDITEMS) <= 50000000 THEN ZRAWPASTEBOARDITEMS END FROM ZITEMDATAENTITY WHERE rowid = ?", row.id) { $0.data(0) }
            guard let data, let content = external(data, extra), let parts = Self.items(in: content) else { try copies.addUnreadable(); continue }
            understood += 1
            // Pinboards have an order and no letters.
            try copies.add(parts, app: row.app, date: row.isPinned ? nil : Date(timeIntervalSinceReferenceDate: row.time), isPinned: row.isPinned, name: row.name)
        }
        guard seen == 0 || understood > 0 else { throw CheckProblem("I can’t read copies of this version of Paste.") }
    }

    /// Core Data puts a 1 before a value it keeps in the row, and a 2 before the name of a file when it is large.
    private func external(_ data: Data, _ folder: URL) -> Data? {
        switch data.first {
        case 1: return data.dropFirst()
        case 2 where data.count < 64:
            let name = String(decoding: data.dropFirst().prefix { $0 != 0 }, as: UTF8.self)
            return UUID(uuidString: name) == nil ? nil : try? contents(folder.appending(path: name), limit: 50_000_000)
        default: return data
        }
    }

    /// A list of items with `types` and `dataByType`: as a property list, plain or packed, or as packed JSON.
    static func items(in data: Data) -> [(type: String, data: Data?)]? {
        func plist(_ data: Data) -> Any? { try? PropertyListSerialization.propertyList(from: data, format: nil) }
        func json(_ data: Data) -> Any? { try? JSONSerialization.jsonObject(with: data) }
        let data = Data(data), found: Any?
        if data.starts(with: Data("bplist".utf8)) { found = plist(data) }
        else if data.starts(with: Data("bvx".utf8)) { found = unpacked(data, .lzfse).flatMap(plist) }
        else if data.first == UInt8(ascii: "[") { found = json(data) }
        else { found = unpacked(data, .zlib).flatMap(json) }
        guard let items = found as? [[String: Any]], items.count <= 1000 else { return nil }
        return items.flatMap { item -> [(type: String, data: Data?)] in
            let values = item["dataByType"] as? [String: Any] ?? [:]
            var seen = Set<String>()
            // The same name a second time would only be the same bytes again.
            return (item["types"] as? [String] ?? []).filter { seen.insert($0).inserted }.map { type in
                (type, values[type] as? Data ?? (values[type] as? String).flatMap { Data(base64Encoded: $0) })
            }
        }
    }

    /// A small file can unpack to an enormous one.
    private static func unpacked(_ data: Data, _ algorithm: Algorithm, limit: Int = 100 << 20) -> Data? {
        var at = 0, all = Data()
        guard let filter = try? InputFilter(.decompress, using: algorithm, readingFrom: { count -> Data? in
            let part = data[at..<min(data.count, at + count)]
            at += part.count
            return part.isEmpty ? nil : Data(part)
        }) else { return nil }
        do {
            while let part = try filter.readData(ofLength: 65536), !part.isEmpty {
                all += part
                guard all.count <= limit else { return nil }
            }
        } catch { return nil }
        return all
    }

    // MARK: Raycast

    private func raycast(_ copies: Copies, _ file: URL) throws {
        struct Snippet: Decodable { var name: String?; var text: String }
        let data = try contents(file)
        guard let snippets = try? JSONDecoder().decode([Snippet].self, from: data) else {
            throw CheckProblem("That isn’t a snippet export. In Raycast, run Export Snippets and choose that file.")
        }
        for snippet in snippets.prefix(5000) { try copies.add(text: snippet.text, isPinned: true, name: snippet.name ?? "") }
    }
}

extension NotebookDesk {
    /// For an app that only hands out what it keeps as a file.
    func chooseExport(_ use: @escaping (URL) -> Void) {
        guard let model else { return }
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.json]
        dialog.message = "Choose the exported snippets"
        dialog.prompt = "Bring over"
        model.presentPicker(dialog) { response in
            if response == .OK, let file = dialog.url { use(file) }
        }
    }
}
