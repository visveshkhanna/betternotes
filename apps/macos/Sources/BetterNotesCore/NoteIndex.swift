import CryptoKit
import Foundation

/// A copy of what the files say, kept so that launch and search are fast.
/// Deleting it loses nothing: the next scan rebuilds it.
final class NoteIndex {
    /// Raise this when the tables, or what goes in them, change. Old indexes are then rebuilt.
    private static let version: Int64 = 1

    private let database: Database

    static func location(for root: URL) -> URL {
        let name = SHA256.hash(data: Data(root.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return .cachesDirectory.appending(path: "\(AppIdentity.bundleID)/\(name).sqlite")
    }

    /// Opens the index for writing, making or rebuilding it if needed.
    init(file: URL) throws {
        do {
            database = try Self.open(file)
        } catch let error as DatabaseError where error.isDamage {
            Self.delete(file)
            database = try Self.open(file)
        }
    }

    /// Opens an index that is already there. Searching must never create or replace one,
    /// because the scanner may be doing that at the same moment.
    init(readingFrom file: URL) throws {
        database = try Database(file: file, createIfMissing: false)
        guard try Self.version(of: database) == Self.version else {
            throw DatabaseError(code: 0, message: "The index isn't ready yet")
        }
    }

    private static func version(of database: Database) throws -> Int64 {
        var found: Int64 = 0
        try database.run("PRAGMA user_version") { found = $0.int(0) }
        return found
    }

    static func delete(_ file: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: file.path + suffix)
        }
    }

    private static func open(_ file: URL) throws -> Database {
        let database = try Database(file: file, createIfMissing: true)
        try database.transaction {
            guard try Self.version(of: database) != version else { return }
            try database.run("DROP TABLE IF EXISTS notes")
            try database.run("DROP TABLE IF EXISTS bodies")
            try database.run("""
                CREATE TABLE notes (
                    id INTEGER PRIMARY KEY, in_trash INTEGER, path TEXT, title TEXT, preview TEXT, tags TEXT,
                    status TEXT, pinned INTEGER, created REAL, modified REAL, tasks_done INTEGER, tasks_total INTEGER,
                    file_number INTEGER, size INTEGER, mtime INTEGER, mtime_ns INTEGER, ctime INTEGER, ctime_ns INTEGER,
                    UNIQUE (in_trash, path))
                """)
            // Contentless: it stores the words' positions but not a second copy of every note.
            try database.run("""
                CREATE VIRTUAL TABLE bodies USING fts5(
                    body, content='', contentless_delete=1, tokenize='unicode61 remove_diacritics 2', prefix='1 2 3')
                """)
            try database.run("PRAGMA user_version = \(version)")
        }
        return database
    }

    func load() throws -> [NoteSummary] {
        var notes: [NoteSummary] = []
        try database.run("""
            SELECT in_trash, path, title, preview, tags, status, pinned, created, modified, tasks_done, tasks_total,
                   file_number, size, mtime, mtime_ns, ctime, ctime_ns FROM notes
            """) { row in
            guard let path = NotePath(area: row.int(0) == 0 ? .library : .trash, row.text(1)) else { return }
            notes.append(NoteSummary(
                path: path, title: row.text(2), preview: row.text(3),
                tags: row.text(4).split(separator: "\n").map(String.init),
                status: NoteStatus(rawValue: row.text(5)) ?? .none, pinned: row.int(6) != 0,
                created: Date(timeIntervalSinceReferenceDate: row.real(7)),
                modified: Date(timeIntervalSinceReferenceDate: row.real(8)),
                tasksDone: Int(row.int(9)), tasksTotal: Int(row.int(10)),
                signature: FileSignature(
                    fileNumber: UInt64(bitPattern: row.int(11)), size: row.int(12),
                    modifiedSeconds: Int(row.int(13)), modifiedNanoseconds: Int(row.int(14)),
                    changedSeconds: Int(row.int(15)), changedNanoseconds: Int(row.int(16)))))
        }
        return notes
    }

    func update(changed: [(note: NoteSummary, body: String)], removed: [NotePath]) throws {
        try database.transaction {
            for path in removed { try remove(path) }
            for (note, body) in changed {
                try remove(note.path)
                let signature = note.signature
                try database.run("INSERT INTO notes VALUES (NULL,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", [
                    .int(note.path.area == .trash ? 1 : 0), .text(note.path.relativePath), .text(note.title),
                    .text(note.preview), .text(note.tags.joined(separator: "\n")), .text(note.status.rawValue),
                    .int(note.pinned ? 1 : 0), .real(note.created.timeIntervalSinceReferenceDate),
                    .real(note.modified.timeIntervalSinceReferenceDate), .int(Int64(note.tasksDone)),
                    .int(Int64(note.tasksTotal)), .int(Int64(bitPattern: signature.fileNumber)), .int(signature.size),
                    .int(Int64(signature.modifiedSeconds)), .int(Int64(signature.modifiedNanoseconds)),
                    .int(Int64(signature.changedSeconds)), .int(Int64(signature.changedNanoseconds)),
                ])
                try database.run("INSERT INTO bodies(rowid, body) VALUES (last_insert_rowid(), ?)", [.text(body)])
            }
        }
    }

    private func remove(_ path: NotePath) throws {
        let key: [Database.Value] = [.int(path.area == .trash ? 1 : 0), .text(path.relativePath)]
        var id: Int64?
        try database.run("SELECT id FROM notes WHERE in_trash = ? AND path = ?", key) { id = $0.int(0) }
        guard let id else { return }
        try database.run("DELETE FROM bodies WHERE rowid = ?", [.int(id)])
        try database.run("DELETE FROM notes WHERE id = ?", [.int(id)])
    }

    /// Notes whose body has these words in this order. The last word may be unfinished.
    func paths(withBody text: String, allowsUnfinishedWord: Bool, area: NotePath.Area) throws -> Set<String> {
        let phrase = "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" + (allowsUnfinishedWord ? "*" : "")
        var paths = Set<String>()
        try database.run("""
            SELECT notes.path FROM bodies JOIN notes ON notes.id = bodies.rowid
            WHERE bodies MATCH ? AND notes.in_trash = ?
            """, [.text(phrase), .int(area == .trash ? 1 : 0)]) { paths.insert($0.text(0)) }
        return paths
    }
}
