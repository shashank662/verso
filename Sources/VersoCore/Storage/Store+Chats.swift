import Foundation

/// A conversation with an assistant.
public struct Chat: Identifiable, Hashable, Sendable {
    public let id: Int
    public var assistant: Assistant
    /// What the assistant's own tool calls it. Empty until the first answer begins.
    public var session: String
    /// The project it is about, as a folder. Only T3 Code has one.
    public var place: String
    /// Where it can be seen, if the tool said so.
    public var link: String
    public var title: String
    /// An answer has come that nobody has looked at.
    public var isUnread: Bool
    public var updatedAt: Date
}

public struct ChatMessage: Identifiable, Hashable, Sendable {
    public enum State: String, Sendable {
        case running, done, failed
        /// The assistant has a question of its own.
        case asks
    }
    public let id: Int
    public var isMine: Bool
    public var body: String
    public var state = State.done
    /// Why there is no answer, or no complete one.
    public var problem = ""
    /// What the assistant's own tool calls this answer.
    public var run = ""
    public var date = Date.distantPast
    public init(id: Int, isMine: Bool, body: String, state: State = .done, problem: String = "", run: String = "", date: Date = .distantPast) { (self.id, self.isMine, self.body, self.state, self.problem, self.run, self.date) = (id, isMine, body, state, problem, run, date) }
}

extension Store {
    func loadChats() throws {
        chats = try db.query("SELECT id, assistant, session, place, link, title, unread, updated_at FROM chats WHERE deleted_at IS NULL ORDER BY updated_at DESC, id DESC LIMIT 300") { row in
            // One from a newer version may be with somebody this one doesn't know.
            Assistant(rawValue: row.text(1)).map { Chat(id: row.int(0), assistant: $0, session: row.text(2), place: row.text(3), link: row.text(4), title: row.text(5), isUnread: row.bool(6), updatedAt: row.date(7)) }
        }.compactMap { $0 }
    }

    private func message(_ row: Row) -> ChatMessage {
        ChatMessage(id: row.int(0), isMine: row.bool(1), body: row.text(2), state: .init(rawValue: row.text(3)) ?? .done, problem: row.text(4), run: row.text(5), date: row.date(6))
    }

    /// Keep exchanges together. Read one extra row to know whether to offer an earlier page.
    public func messagePage(of chat: Int, before id: Int = .max) -> (messages: [ChatMessage], hasEarlier: Bool) {
        let size = 200
        do {
            let rows = try db.query("""
                SELECT id, is_mine, body, state, problem, run, created_at FROM messages
                WHERE chat_id = ? AND id < ? ORDER BY id DESC LIMIT ?
                """, chat, id, size + 1, map: message)
            return (Array(rows.prefix(size).reversed()), rows.count > size)
        } catch {
            problem = "The chat couldn’t be read. Try opening it again."
            return ([], false)
        }
    }

    public func messages(of chat: Int, before id: Int = .max) -> [ChatMessage] {
        messagePage(of: chat, before: id).messages
    }

    /// Answers that were still on their way when the app was closed, and the chats they belong to.
    public func unfinishedAnswers() -> [(chat: Int, answer: ChatMessage)] {
        (try? db.query("SELECT id, is_mine, body, state, problem, run, created_at, chat_id FROM messages WHERE state = 'running' ORDER BY id") { ($0.int(7), message($0)) }) ?? []
    }

    /// An answer that nobody has looked at yet, with the chat it is in.
    public func unreadAnswer(_ id: Int) -> (chat: Chat, answer: ChatMessage)? {
        guard let found = (try? db.first("SELECT id, is_mine, body, state, problem, run, created_at, chat_id FROM messages WHERE id = ? AND is_mine = 0", id) { ($0.int(7), message($0)) }) ?? nil,
              let chat = chats.first(where: { $0.id == found.0 && $0.isUnread }) else { return nil }
        return (chat, found.1)
    }

    /// The first line, as long as it fits.
    nonisolated static func chatTitle(_ text: String) -> String {
        WatchJudge.clip(text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Chat", to: 80)
    }

    /// Begins a chat, either a new one or one that was begun in the assistant's own app. Returns nil when that could not be saved.
    public func addChat(_ assistant: Assistant, title: String, session: String = "", place: String = "", link: String = "", now: Date = .now) -> Int? {
        write {
            let id = try db.insert("INSERT INTO chats (assistant, session, place, link, title, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)", assistant.rawValue, session, place, link, Self.chatTitle(title), now, now)
            try loadChats()
            return id
        }
    }

    /// Saves a question and the place for its answer, both or neither. `begins` starts a new chat with it, and `run` says what is
    /// known of the answer before the question goes out.
    public func ask(_ text: String, in chat: Int?, begins new: (assistant: Assistant, place: String)? = nil, run: String = "", now: Date = .now) -> (chat: Int, question: Int, answer: Int)? {
        guard accepts(text, as: "question") else { return nil }
        return write {
            let id: Int
            if let chat { id = chat } else if let new {
                id = try db.insert("INSERT INTO chats (assistant, place, title, created_at, updated_at) VALUES (?, ?, ?, ?, ?)", new.assistant.rawValue, new.place, Self.chatTitle(text), now, now)
            } else { throw CheckProblem("There is no chat for it.") }
            let question = try db.insert("INSERT INTO messages (chat_id, is_mine, body, created_at) VALUES (?, 1, ?, ?)", id, text, now)
            let answer = try db.insert("INSERT INTO messages (chat_id, is_mine, body, state, run, created_at) VALUES (?, 0, '', 'running', ?, ?)", id, run, now)
            try db.run("UPDATE chats SET updated_at = ?, unread = 0 WHERE id = ?", now, id)
            try loadChats()
            return (id, question, answer)
        }
    }

    /// Where the chat and this answer go on. Kept at once, so that both can be found again after a restart.
    public func setChat(_ chat: Int, session: String, link: String = "", answer: Int? = nil, run: String = "") {
        guard let known = chats.first(where: { $0.id == chat }) else { return }
        write {
            if known.session != session || (!link.isEmpty && known.link != link) {
                try db.run("UPDATE chats SET session = ?, link = CASE WHEN ? = '' THEN link ELSE ? END WHERE id = ?", session, link, link, chat)
                try loadChats()
            }
            if let answer, !run.isEmpty { try db.run("UPDATE messages SET run = ? WHERE id = ? AND run <> ?", run, answer, run) }
        }
    }

    /// What the assistant calls its answers, in all chats.
    public func namedRuns(besides marks: Set<String> = []) -> Set<String> {
        Set((try? db.query("SELECT DISTINCT run FROM messages WHERE run <> ''") { $0.text(0) }) ?? []).subtracting(marks)
    }

    /// All of it at once, so that an answer that is on its way never lacks what is known about it. nil leaves `run` as it is.
    /// Returns false when it could not be saved.
    @discardableResult
    public func setAnswer(_ id: Int, in chat: Int, _ body: String, _ state: ChatMessage.State, problem: String = "", run: String? = nil, isUnread: Bool, now: Date = .now) -> Bool {
        write {
            try db.run("UPDATE messages SET body = ?, state = ?, problem = ?, run = COALESCE(?, run) WHERE id = ?", body, state.rawValue, problem, run, id)
            try db.run("UPDATE chats SET updated_at = ?, unread = ? WHERE id = ?", now, isUnread, chat)
            try loadChats()
            return true
        } ?? false
    }

    public func markChatRead(_ chat: Int) {
        guard chats.contains(where: { $0.id == chat && $0.isUnread }) else { return }
        write { try db.run("UPDATE chats SET unread = 0 WHERE id = ?", chat); try loadChats() }
    }

    /// Hides a chat, or brings it back within 30 days.
    @discardableResult
    public func setChatDeleted(_ chat: Int, _ isDeleted: Bool, now: Date = .now) -> Bool {
        write { try db.run("UPDATE chats SET deleted_at = ? WHERE id = ?", isDeleted ? now : nil, chat); try loadChats(); return true } ?? false
    }

    /// Chats in which something contains all of these words, as far as they are not too long ago to look through between two keys.
    public func chats(containing text: String) -> [Chat] {
        let words = text.split(separator: " ").map { "%" + $0.replacing(/[%_\\]/) { "\\" + $0.output } + "%" }.prefix(6)
        guard !words.isEmpty else { return [] }
        let found = words.map { word in Set((try? db.query("SELECT chat_id FROM messages WHERE id > (SELECT MAX(id) FROM messages) - 4000 AND body LIKE ? ESCAPE '\\' UNION SELECT id FROM chats WHERE title LIKE ? ESCAPE '\\'", String(word), String(word)) { $0.int(0) }) ?? []) }
        return chats.filter { chat in found.allSatisfy { $0.contains(chat.id) } }
    }
}
