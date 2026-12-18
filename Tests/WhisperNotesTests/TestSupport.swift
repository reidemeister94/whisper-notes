import Foundation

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
}
