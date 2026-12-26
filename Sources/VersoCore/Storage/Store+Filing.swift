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
