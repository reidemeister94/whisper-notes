import Foundation
import SQLite3
import Testing

/// A unique folder under `$TMPDIR`, removed when released. Keeping each test database inside one
/// also removes the `-wal`/`-shm` files SQLite leaves while the connection is still open.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("whisper-notes-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func path(_ name: String) -> String {
        url.appendingPathComponent(name).path
    }

    /// Settings kept in this folder: a suite named by an absolute path stores its plist at that path, while a
    /// plain suite name leaves a file in ~/Library/Preferences that `removePersistentDomain` empties but keeps.
    func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: path("defaults")))
    }
}

/// Runs SQL on its own connection, as another process would, to set up states the app cannot create.
func executeRawSQL(at path: String, _ sql: String) throws {
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    try #require(sqlite3_open(path, &handle) == SQLITE_OK)
    try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(handle)))")
}
