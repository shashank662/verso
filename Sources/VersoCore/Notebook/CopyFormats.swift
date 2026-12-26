import Foundation
import SQLite3

/// The searchable text stays separate. A list reads only the number of file addresses.
public struct CopyFormats: Sendable, Hashable {
    public static let fileLimit = 100, addressLimit = 8192
    public let rtf, html: Data
    public let files: [URL]

    public init(rtf: Data = Data(), html: Data = Data(), files: [URL] = []) {
        let fits = rtf.count <= Copied.textLimit && html.count <= Copied.textLimit - rtf.count
        self.rtf = fits && files.isEmpty ? rtf : Data()
        self.html = fits && files.isEmpty ? html : Data()
        self.files = files
    }

    public static func local(_ url: URL) -> Bool {
        url.isFileURL && url.host?.isEmpty != false && url.path.hasPrefix("/") && !url.path.utf8.contains(0)
            && url.absoluteString.utf8.count <= addressLimit
    }

    func addresses() throws -> Data {
        guard files.count <= Self.fileLimit, files.allSatisfy(Self.local) else { throw CheckProblem("Choose up to 100 local files.") }
        if files.isEmpty { return Data() }
        return try JSONEncoder().encode(files)
    }

    static func read(_ row: Row, at column: Int32) -> Self {
        // Check the lengths before making Data copies, including when opening a damaged archive.
        func length(_ offset: Int32) -> Int { Int(sqlite3_column_bytes(row.statement, column + offset)) }
        if length(2) > 0 {
            guard length(2) <= fileLimit * (addressLimit * 2 + 4),
                  let files = try? JSONDecoder().decode([URL].self, from: row.data(column + 2)),
                  files.count <= fileLimit, files.allSatisfy(local) else { return Self() }
            return Self(files: files)
        }
        guard length(0) + length(1) <= Copied.textLimit else { return Self() }
        return Self(rtf: row.data(column), html: row.data(column + 1))
    }

    static func migration(_ table: String) -> String {
        """
        ALTER TABLE \(table) ADD COLUMN rtf BLOB NOT NULL DEFAULT x'';
        ALTER TABLE \(table) ADD COLUMN html BLOB NOT NULL DEFAULT x'';
        ALTER TABLE \(table) ADD COLUMN addresses BLOB NOT NULL DEFAULT x'';
        ALTER TABLE \(table) ADD COLUMN file_count INTEGER NOT NULL DEFAULT 0;
        """
    }
}
