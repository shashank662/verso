import Foundation

extension Store {
    public func unreadPictures(after id: Int = 0) throws -> [Int] {
        try db.query("SELECT id FROM live_blocks WHERE needs_words = 1 AND id > ? ORDER BY id LIMIT 32", id) { $0.int(0) }
    }

    public func setPictureWords(_ text: String, for id: Int) throws {
        guard text.utf8.count <= Copied.textLimit else { throw CheckProblem("The words are too long.") }
        _ = try changeNotebook {
            try db.run("UPDATE blocks SET body = ?, needs_words = 0 WHERE id = ? AND needs_words = 1 AND file IS NOT NULL AND body = ''", text, id)
        }
    }

    public func picture(ofBlock id: Int) async throws -> Data {
        guard let name = try block(id)?.file else { throw CheckProblem("That picture is no longer here.") }
        let folder = home.notebook
        return try await Task.detached { try Pictures.read(name, in: folder) }.value
    }

    private func savePicture(_ picture: Data, width: Int, height: Int) async throws -> String {
        guard !isReadOnly, savingPictures < 4, width >= 0, height >= 0, width <= Copied.pixelLimit,
              height <= Copied.pixelLimit / max(1, width) else { throw CheckProblem("The picture couldn’t be saved.") }
        savingPictures += 1
        defer { savingPictures -= 1 }
        // Cleanup must finish before any new file can land ahead of its row.
        _ = await pictureCleanup?.result
        let folder = home.notebook
        return try await Task.detached {
            try Pictures.prepare(folder)
            return try Pictures.save(picture, in: folder)
        }.value
    }

    @discardableResult
    public func addPicture(_ picture: Data, width: Int, height: Int, to page: Int?, words: String = "",
                           needsWords: Bool = false, pinned: Bool = false, now: Date = .now) async throws -> Int {
        let name = try await savePicture(picture, width: width, height: height)
        do {
            return try insertBlock(page, .image, words, "", name, width, height, "", pinned, now, needsWords: needsWords && words.isEmpty)
        } catch {
            Pictures.remove(name, in: home.notebook)
            throw error
        }
    }

    @discardableResult
    public func pin(_ clip: Clip, from clips: Clips, now: Date = .now) async throws -> Int {
        try await file(clip, from: clips, to: nil, now: now)
    }

    /// Commit the destination before releasing the source. Even a crash between the two leaves a complete copy.
    @discardableResult
    public func file(_ clip: Clip, from clips: Clips, to page: Int?, now: Date = .now) async throws -> Int {
        guard !isReadOnly, clips.home.root == home.root, filingClips.insert(clip.id).inserted else {
            throw CheckProblem("That copy couldn’t be filed.")
        }
        defer { filingClips.remove(clip.id) }
        let name: String?
        if clip.kind == .image {
            let bytes = try await clips.picture(clip.id)
            name = try await savePicture(bytes, width: clip.width, height: clip.height)
        } else { name = nil }
        let id: Int
        do {
            guard let current = try await clips.clip(clip.id), current.file == clip.file, current.createdAt == clip.createdAt,
                  current.text == clip.text, current.kind == clip.kind else { throw CheckProblem("That copy is no longer here.") }
            id = try insertBlock(page, current.kind, current.kind == .image ? current.words : current.text, current.language,
                                 name, current.width, current.height, current.app, page == nil, now, needsWords: current.needsWords,
                                 formats: current.formats, bundleID: current.bundleID)
        } catch {
            if let name { Pictures.remove(name, in: home.notebook) }
            throw error
        }
        do { try await clips.remove(clip.id, undoAt: nil) }
        catch { problem = "Saved in the notebook. Check the clipboard for a second copy." }
        return id
    }

    /// A pin on a page already has a home. Only a loose pin goes back to the clipboard.
    @discardableResult
    public func unpin(_ id: Int, into clips: Clips, now: Date = .now) async throws -> NotebookHit.ID {
        guard !isReadOnly, clips.home.root == home.root, let original = try block(id), original.pinned,
              returningPins.insert(id).inserted else { throw CheckProblem("That pin couldn’t be moved.") }
        defer { returningPins.remove(id) }
        if original.pageID != nil { try setBlockPinned(id, false); return .item(.block(id)) }
        let data = try await original.file == nil ? nil : picture(ofBlock: id)
        guard try block(id) == original else { throw CheckProblem("That pin has changed.") }
        let unread = try db.first("SELECT needs_words FROM blocks WHERE id = ?", id) { $0.bool(0) } ?? false
        let copy = try await clips.add(kind: original.kind, text: data == nil ? original.body : "", language: original.language,
                                       app: original.app, bundleID: original.bundleID, picture: data, width: original.width, height: original.height,
                                       words: data == nil ? "" : original.body, needsWords: unread, formats: original.formats, now: now)
        guard try await clips.clip(copy.id) != nil, try block(id) == original else { throw CheckProblem("Check both copies before trying again.") }
        _ = try changeNotebook {
            try db.run("DELETE FROM blocks WHERE id = ? AND page_id IS NULL AND pinned = 1", id)
        }
        if let name = original.file { Pictures.remove(name, in: home.notebook) }
        return .clip(copy.id)
    }
}

/// Compare the original bytes, including file addresses. Page blocks belong to their page.
package actor StandingPins {
    private var reader: Database?
    private let home: Home
    package init(_ home: Home) { self.home = home }

    package func match(_ copy: Copied) throws -> Int? {
        let db = try reader ?? Database(reading: home.database.path)
        reader = db
        if let picture = copy.picture {
            var cursor = 0
            while let (id, file) = try db.first("""
                SELECT id, file FROM live_blocks WHERE page_id IS NULL AND file IS NOT NULL AND id > ?
                AND width = ? AND height = ? ORDER BY id LIMIT 1
                """, cursor, copy.width, copy.height, map: { ($0.int(0), $0.text(1)) }) {
                try Task.checkCancellation()
                if (try? Pictures.read(file, in: home.notebook)) == picture { return id }
                cursor = id
            }
            return nil
        }
        if !copy.formats.files.isEmpty { return try copy.formats.matchFiles(in: db, pins: true) }
        return try db.first("""
            SELECT id FROM live_blocks WHERE page_id IS NULL AND file IS NULL AND body = ? AND addresses = ? LIMIT 1
            """, copy.text, copy.formats.addresses()) { $0.int(0) }
    }
}

extension Store {
    /// A nil result means the notebook changed while saving the picture. Match it again.
    package func bringOverPin(_ copy: Copied, matching id: Int?, version: Int, date: Date, key: String, name: String,
                              readPictures: Bool) async throws -> Bool? {
        let file: String?
        if id == nil, let data = copy.picture {
            file = try await savePicture(data, width: copy.width ?? 0, height: copy.height ?? 0)
        } else { file = nil }
        do {
            try Task.checkCancellation()
            guard version == notebookVersion else {
                if let file { Pictures.remove(file, in: home.notebook) }
                return nil
            }
            guard !isReadOnly else { throw CheckProblem("Update Verso to change the notebook.") }
            return try db.transaction {
                let free = try Block.pinKeys.contains(key) && shortcuts()[key] == nil
                if let id {
                    let changed = try db.run("""
                        UPDATE blocks SET pin_name = CASE WHEN pin_name = '' THEN ? ELSE pin_name END,
                                          pin_key = CASE WHEN pin_key = '' THEN ? ELSE pin_key END
                        WHERE id = ? AND ((pin_name = '' AND ? <> '') OR (pin_key = '' AND ?))
                        """, name, free ? key : "", id, name, free)
                    if changed > 0 { notebookVersion += 1 }
                } else {
                    _ = try insertBlock(nil, Clip.Kind(rawValue: copy.kind.rawValue) ?? .text, copy.text, copy.language ?? "",
                                        file, copy.width ?? 0, copy.height ?? 0, copy.app ?? "", true, date,
                                        needsWords: readPictures && file != nil, formats: copy.formats, bundleID: copy.bundleID ?? "",
                                        pinName: name, pinKey: free ? key : "")
                }
                return free
            }
        } catch {
            if let file { Pictures.remove(file, in: home.notebook) }
            throw error
        }
    }
}

extension CopyFormats {
    /// Maccy doesn't store the order. Preserve Verso's original order and repeated addresses.
    func matchFiles(in db: Database, pins: Bool) throws -> Int? {
        let wanted = files.map(\.absoluteString).sorted()
        let source = pins ? "live_blocks WHERE page_id IS NULL AND" : "clips WHERE"
        var id = 0
        while let (next, saved) = try db.first("""
            SELECT id, NULL, NULL, addresses FROM \(source) file_count = ? AND id > ? ORDER BY id LIMIT 1
            """, files.count, id, map: { ($0.int(0), CopyFormats.read($0, at: 1)) }) {
            try Task.checkCancellation()
            if saved.files.map(\.absoluteString).sorted() == wanted { return next }
            id = next
        }
        return nil
    }
}
