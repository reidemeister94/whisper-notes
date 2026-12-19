import Foundation
import SQLite3

public final class Database {
    private var db: OpaquePointer?
    let path: String

    init() {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            fatalError(
                "Application Support directory unavailable. "
                    + "FileManager.urls(for:in:) returned empty for .applicationSupportDirectory."
            )
        }
        let dir = support.appendingPathComponent("WhisperNotes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appendingPathComponent("whisper-notes.db").path
        openAndConfigure()
    }

    init(path: String) {
        self.path = path
        openAndConfigure()
    }

    /// Returns true if the Application Support directory is accessible and writable.
    public static func preflightCheck() -> Bool {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return false
        }
        let dir = support.appendingPathComponent("WhisperNotes", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return false
        }
        return FileManager.default.isWritableFile(atPath: dir.path)
    }

    private func openAndConfigure() {
        let rc = sqlite3_open(path, &db)
        guard rc == SQLITE_OK else {
            let errorMsg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            fatalError(
                "Cannot open database at \(path). "
                    + "SQLite error \(rc): \(errorMsg)"
            )
        }
        sqlite3_exec(db, "PRAGMA journal_mode=WAL", nil, nil, nil)
        sqlite3_exec(db, "PRAGMA foreign_keys=ON", nil, nil, nil)
        migrate()
    }

    deinit { sqlite3_close(db) }

    // MARK: - Schema

    /// Entry `n` upgrades the schema from version `n` to `n + 1`. Append new entries; never edit a shipped one.
    /// Version 1 uses `IF NOT EXISTS` because databases created before versioning already hold these tables.
    static let migrations = [
        """
        CREATE TABLE IF NOT EXISTS folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            sort_order INTEGER DEFAULT 0,
            created_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS tags (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL UNIQUE,
            color TEXT NOT NULL DEFAULT '#0A84FF'
        );
        CREATE TABLE IF NOT EXISTS transcriptions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            content TEXT NOT NULL DEFAULT '',
            folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
            is_favorite INTEGER DEFAULT 0,
            duration REAL DEFAULT 0,
            audio_filename TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS transcription_tags (
            transcription_id TEXT REFERENCES transcriptions(id) ON DELETE CASCADE,
            tag_id TEXT REFERENCES tags(id) ON DELETE CASCADE,
            PRIMARY KEY (transcription_id, tag_id)
        );
        CREATE INDEX IF NOT EXISTS idx_transcriptions_folder ON transcriptions(folder_id);
        CREATE INDEX IF NOT EXISTS idx_transcriptions_favorite ON transcriptions(is_favorite);
        CREATE INDEX IF NOT EXISTS idx_transcriptions_created ON transcriptions(created_at);
        """,
        """
        CREATE TABLE vocabulary (
            id TEXT PRIMARY KEY,
            heard TEXT NOT NULL,
            written TEXT NOT NULL
        );
        """,
        // Notes still waiting for their first text keep the dated or recovered title the app gave them.
        """
        ALTER TABLE transcriptions ADD COLUMN language TEXT;
        ALTER TABLE transcriptions ADD COLUMN automatic_title INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE transcriptions ADD COLUMN transcribed_at TEXT;
        UPDATE transcriptions SET automatic_title = 1
        WHERE content = '' AND audio_filename IS NOT NULL
          AND (title GLOB 'Recording [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]'
               OR title GLOB 'Recovered recording *');
        """,
        wordTimingsMigration,
    ]

    var schemaVersion: Int {
        guard let stmt = prepare("PRAGMA user_version") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
    }

    private func migrate() {
        for (version, sql) in Self.migrations.enumerated().dropFirst(schemaVersion) {
            do {
                try transaction {
                    try execute(sql)
                    try execute("PRAGMA user_version = \(version + 1)")
                }
            } catch {
                fatalError("Cannot migrate database at \(path) to version \(version + 1): \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Helpers

    // Internal, not private, so each table's extension can live in its own file (`Database+Vocabulary.swift`).

    func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw DatabaseError(db) }
    }

    /// Runs one write statement; `bindings` sets its parameters.
    func run(_ sql: String, _ bindings: (OpaquePointer?) -> Void = { _ in }) throws {
        guard let stmt = prepare(sql) else { throw DatabaseError(db) }
        defer { sqlite3_finalize(stmt) }
        bindings(stmt)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw DatabaseError(db) }
    }

    /// Runs `body` atomically: any thrown error rolls back every statement it ran.
    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            let err = String(cString: sqlite3_errmsg(db))
            print("SQL prepare error: \(err)\nSQL: \(sql)")
            return nil
        }
        return stmt
    }

    func bind(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let v = value {
            sqlite3_bind_text(stmt, index, (v as NSString).utf8String, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    func bindDouble(_ stmt: OpaquePointer?, index: Int32, value: Double) {
        sqlite3_bind_double(stmt, index, value)
    }

    func bindInt(_ stmt: OpaquePointer?, index: Int32, value: Int) {
        sqlite3_bind_int(stmt, index, Int32(value))
    }

    func column(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    /// Same text as `ISO8601DateFormatter` with fractional seconds, but parses about 100 times faster;
    /// that parser took nearly all of a 5,000-note fetch (see `make bench`).
    private static let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    func dateStr(_ date: Date) -> String {
        Self.iso.format(date)
    }

    func parseDate(_ s: String?) -> Date {
        s.flatMap { try? Self.iso.parse($0) } ?? Date()
    }

    // MARK: - Folders

    func fetchFolders() -> [Folder] {
        let sql = """
        SELECT f.id, f.name, f.sort_order, f.created_at,
               (SELECT COUNT(*) FROM transcriptions WHERE folder_id = f.id)
        FROM folders f ORDER BY f.sort_order, f.name
        """
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        var result: [Folder] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(Folder(
                id: UUID(uuidString: column(stmt, index: 0) ?? "") ?? UUID(),
                name: column(stmt, index: 1) ?? "",
                sortOrder: Int(sqlite3_column_int(stmt, 2)),
                createdAt: parseDate(column(stmt, index: 3)),
                transcriptionCount: Int(sqlite3_column_int(stmt, 4))
            ))
        }
        return result
    }

    func insertFolder(_ folder: Folder) throws {
        let sql = "INSERT INTO folders (id, name, sort_order, created_at) VALUES (?, ?, ?, ?)"
        try run(sql) { stmt in
            bind(stmt, index: 1, value: folder.id.uuidString)
            bind(stmt, index: 2, value: folder.name)
            bindInt(stmt, index: 3, value: folder.sortOrder)
            bind(stmt, index: 4, value: dateStr(folder.createdAt))
        }
    }

    func updateFolder(_ folder: Folder) throws {
        let sql = "UPDATE folders SET name = ?, sort_order = ? WHERE id = ?"
        try run(sql) { stmt in
            bind(stmt, index: 1, value: folder.name)
            bindInt(stmt, index: 2, value: folder.sortOrder)
            bind(stmt, index: 3, value: folder.id.uuidString)
        }
    }

    func deleteFolder(_ id: UUID) throws {
        let sql = "DELETE FROM folders WHERE id = ?"
        try run(sql) { stmt in
            bind(stmt, index: 1, value: id.uuidString)
        }
    }

    // MARK: - Tags

    func fetchTags() -> [Tag] {
        let sql = "SELECT id, name, color FROM tags ORDER BY name"
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        var result: [Tag] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(Tag(
                id: UUID(uuidString: column(stmt, index: 0) ?? "") ?? UUID(),
                name: column(stmt, index: 1) ?? "",
                color: column(stmt, index: 2) ?? "#0A84FF"
            ))
        }
        return result
    }

    func insertTag(_ tag: Tag) throws {
        let sql = "INSERT OR IGNORE INTO tags (id, name, color) VALUES (?, ?, ?)"
        try run(sql) { stmt in
            bind(stmt, index: 1, value: tag.id.uuidString)
            bind(stmt, index: 2, value: tag.name)
            bind(stmt, index: 3, value: tag.color)
        }
    }

    func updateTag(_ tag: Tag) throws {
        let sql = "UPDATE tags SET name = ?, color = ? WHERE id = ?"
        try run(sql) { stmt in
            bind(stmt, index: 1, value: tag.name)
            bind(stmt, index: 2, value: tag.color)
            bind(stmt, index: 3, value: tag.id.uuidString)
        }
    }

    func deleteTag(_ id: UUID) throws {
        let sql = "DELETE FROM tags WHERE id = ?"
        try run(sql) { stmt in
            bind(stmt, index: 1, value: id.uuidString)
        }
    }

    // MARK: - Transcriptions

    /// Batch-fetch all transcription→tag mappings in a single query (fixes N+1)
    private func fetchAllTranscriptionTags() -> [UUID: [Tag]] {
        let sql = """
        SELECT tt.transcription_id, t.id, t.name, t.color FROM tags t
        JOIN transcription_tags tt ON t.id = tt.tag_id
        ORDER BY t.name
        """
        guard let stmt = prepare(sql) else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var result: [UUID: [Tag]] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let tid = UUID(uuidString: column(stmt, index: 0) ?? "") ?? UUID()
            let tag = Tag(
                id: UUID(uuidString: column(stmt, index: 1) ?? "") ?? UUID(),
                name: column(stmt, index: 2) ?? "",
                color: column(stmt, index: 3) ?? "#0A84FF"
            )
            result[tid, default: []].append(tag)
        }
        return result
    }

    func fetchTranscriptions() -> [Transcription] {
        let tagMap = fetchAllTranscriptionTags()

        let sql = """
        SELECT id, title, content, folder_id, is_favorite, duration, audio_filename, created_at, updated_at,
               language, automatic_title, transcribed_at
        FROM transcriptions ORDER BY created_at DESC
        """
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        var result: [Transcription] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let tid = UUID(uuidString: column(stmt, index: 0) ?? "") ?? UUID()
            result.append(Transcription(
                id: tid,
                title: column(stmt, index: 1) ?? "",
                content: column(stmt, index: 2) ?? "",
                folderId: column(stmt, index: 3).flatMap { UUID(uuidString: $0) },
                isFavorite: sqlite3_column_int(stmt, 4) != 0,
                duration: sqlite3_column_double(stmt, 5),
                audioFilename: column(stmt, index: 6),
                createdAt: parseDate(column(stmt, index: 7)),
                updatedAt: parseDate(column(stmt, index: 8)),
                tags: tagMap[tid] ?? [],
                language: column(stmt, index: 9),
                hasAutomaticTitle: sqlite3_column_int(stmt, 10) != 0,
                transcribedAt: column(stmt, index: 11).map(parseDate)
            ))
        }
        return result
    }

    func insertTranscription(_ t: Transcription) throws {
        try transaction {
            let sql = """
            INSERT INTO transcriptions (id, title, content, folder_id, is_favorite, duration, audio_filename, created_at, updated_at,
                                        language, automatic_title, transcribed_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """
            try run(sql) { stmt in
                bind(stmt, index: 1, value: t.id.uuidString)
                bind(stmt, index: 2, value: t.title)
                bind(stmt, index: 3, value: t.content)
                bind(stmt, index: 4, value: t.folderId?.uuidString)
                bindInt(stmt, index: 5, value: t.isFavorite ? 1 : 0)
                bindDouble(stmt, index: 6, value: t.duration)
                bind(stmt, index: 7, value: t.audioFilename)
                bind(stmt, index: 8, value: dateStr(t.createdAt))
                bind(stmt, index: 9, value: dateStr(t.updatedAt))
                bind(stmt, index: 10, value: t.language)
                bindInt(stmt, index: 11, value: t.hasAutomaticTitle ? 1 : 0)
                bind(stmt, index: 12, value: t.transcribedAt.map(dateStr))
            }
            try syncTags(transcriptionId: t.id, tags: t.tags)
        }
    }

    /// `words` replaces the note's word timings in the same transaction (a new transcription); nil keeps them.
    func updateTranscription(_ t: Transcription, words: [TimedWord]? = nil) throws {
        try transaction {
            try writeUpdate(t)
            if let words { try replaceWordTimings(noteId: t.id, words) }
        }
    }

    /// All or none: a batch change never leaves some of the notes changed.
    func updateTranscriptions(_ notes: [Transcription]) throws {
        try transaction {
            for t in notes {
                try writeUpdate(t)
            }
        }
    }

    private func writeUpdate(_ t: Transcription) throws {
        let sql = """
        UPDATE transcriptions SET title=?, content=?, folder_id=?, is_favorite=?, duration=?, audio_filename=?, updated_at=?,
                                  language=?, automatic_title=?, transcribed_at=?
        WHERE id=?
        """
        try run(sql) { stmt in
            bind(stmt, index: 1, value: t.title)
            bind(stmt, index: 2, value: t.content)
            bind(stmt, index: 3, value: t.folderId?.uuidString)
            bindInt(stmt, index: 4, value: t.isFavorite ? 1 : 0)
            bindDouble(stmt, index: 5, value: t.duration)
            bind(stmt, index: 6, value: t.audioFilename)
            bind(stmt, index: 7, value: dateStr(t.updatedAt))
            bind(stmt, index: 8, value: t.language)
            bindInt(stmt, index: 9, value: t.hasAutomaticTitle ? 1 : 0)
            bind(stmt, index: 10, value: t.transcribedAt.map(dateStr))
            bind(stmt, index: 11, value: t.id.uuidString)
        }
        try syncTags(transcriptionId: t.id, tags: t.tags)
    }

    func deleteTranscription(_ id: UUID) throws {
        try deleteTranscriptions([id])
    }

    /// Deletes the notes in one transaction, then their recordings. A recording that cannot be removed stays as an
    /// orphan (see `orphanedAudioFiles`) instead of failing a delete that already happened.
    func deleteTranscriptions(_ ids: [UUID]) throws {
        var audio: [String] = []
        try transaction {
            for id in ids {
                audio += strings("SELECT audio_filename FROM transcriptions WHERE id = ?") { stmt in
                    bind(stmt, index: 1, value: id.uuidString)
                }
                try run("DELETE FROM transcriptions WHERE id = ?") { stmt in
                    bind(stmt, index: 1, value: id.uuidString)
                }
            }
        }
        for name in audio {
            try? FileManager.default.removeItem(at: audioDirectory.appendingPathComponent(name))
        }
    }

    // MARK: - Audio files

    /// Recordings live next to the database, so a test database gets its own audio folder.
    var audioDirectory: URL {
        URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("Audio", isDirectory: true)
    }

    /// Recordings that no note references, such as one left by a quit during transcription. They are kept for recovery.
    func orphanedAudioFiles() -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: audioDirectory.path) else { return [] }
        let referenced = Set(strings("SELECT audio_filename FROM transcriptions WHERE audio_filename IS NOT NULL"))
        return files.filter { !$0.hasPrefix(".") && !referenced.contains($0) }.sorted()
    }

    func strings(_ sql: String, _ bindings: (OpaquePointer?) -> Void = { _ in }) -> [String] {
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindings(stmt)
        var result: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let value = column(stmt, index: 0) { result.append(value) }
        }
        return result
    }

    /// Must run inside the caller's transaction, so the row and its tags are saved together or not at all.
    private func syncTags(transcriptionId: UUID, tags: [Tag]) throws {
        try run("DELETE FROM transcription_tags WHERE transcription_id = ?") { stmt in
            bind(stmt, index: 1, value: transcriptionId.uuidString)
        }
        for tag in tags {
            try run("INSERT OR IGNORE INTO transcription_tags (transcription_id, tag_id) VALUES (?, ?)") { stmt in
                bind(stmt, index: 1, value: transcriptionId.uuidString)
                bind(stmt, index: 2, value: tag.id.uuidString)
            }
        }
    }
}

/// A failed SQLite call, carrying SQLite's own message so the user sees why a change was not saved.
struct DatabaseError: LocalizedError {
    let message: String

    init(_ db: OpaquePointer?) {
        message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown SQLite error"
    }

    var errorDescription: String? {
        message
    }
}
