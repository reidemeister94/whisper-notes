import Foundation

/// One-way export of notes to Markdown. Each note's file is `<folder>/<title> <first 8 id characters>.md`,
/// a pure function of the note, so no file is shared and nothing about the export needs storing.
struct MarkdownSync {
    let baseURL: URL

    /// Bump when `relativePath` changes, so `rebuildIfOutdated` renames the existing export once.
    static let layoutVersion = 2
    private static let layoutMarker = ".whisper-notes-export"

    init(baseURL: URL? = nil) {
        self.baseURL = baseURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Whisper Notes", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: self.baseURL, withIntermediateDirectories: true)
        } catch {
            print("MarkdownSync: failed to create base directory \(self.baseURL.path): \(error)")
        }
    }

    // MARK: - Write

    func write(
        _ transcription: Transcription,
        folderName: String?,
        previousTitle: String? = nil,
        previousFolderName: String? = nil
    ) {
        var previous = transcription
        previous.title = previousTitle ?? transcription.title
        let oldURL = fileURL(for: previous, folderName: previousFolderName)
        let fileURL = fileURL(for: transcription, folderName: folderName)
        // Remove before writing: on a case-insensitive volume a title that changes only in letter case
        // names the same file, and removing after the write would delete the new file.
        if oldURL != fileURL {
            try? FileManager.default.removeItem(at: oldURL)
        }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try render(transcription).write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            print("MarkdownSync: failed to write \(fileURL.lastPathComponent): \(error)")
        }
    }

    private func render(_ transcription: Transcription) -> String {
        var lines = ["---"]
        lines.append("id: \(transcription.id.uuidString)")
        lines.append("date: \(Self.iso.string(from: transcription.createdAt))")
        if !transcription.tags.isEmpty {
            let quoted = transcription.tags.map { tag in
                "\"" + tag.name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
            }
            lines.append("tags: [\(quoted.joined(separator: ", "))]")
        }
        if transcription.isFavorite { lines.append("favorite: true") }
        if transcription.duration > 0 {
            lines.append("duration: \(Int(transcription.duration))")
        }
        lines += ["---", "", "# \(transcription.title)", "", transcription.content, ""]
        return lines.joined(separator: "\n")
    }

    // MARK: - Delete

    func delete(_ transcription: Transcription, folderName: String?) {
        try? FileManager.default.removeItem(at: fileURL(for: transcription, folderName: folderName))
    }

    // MARK: - Folder operations

    func createFolderDir(_ name: String) {
        let dir = resolveDir(name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            print("MarkdownSync: failed to create folder directory \(dir.lastPathComponent): \(error)")
        }
    }

    /// Moves only the folder's notes: two folders can share a directory name, and the directory may hold the user's own files.
    func renameFolderDir(from oldName: String, to newName: String, notes: [Transcription]) {
        createFolderDir(newName)
        relocate(notes, from: oldName, to: newName)
    }

    func deleteFolderDir(_ name: String, notes: [Transcription]) {
        relocate(notes, from: name, to: nil)
    }

    private func relocate(_ notes: [Transcription], from oldName: String, to newName: String?) {
        for note in notes {
            write(note, folderName: newName, previousFolderName: oldName)
        }
        removeIfEmpty(resolveDir(oldName))
    }

    /// Finder's `.DS_Store` does not count as content.
    private func removeIfEmpty(_ dir: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path),
              names.allSatisfy({ $0 == ".DS_Store" })
        else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Rebuild

    /// Makes the folder match SQLite: writes every note at its current path and removes only files whose name
    /// the app creates: a note's current file name at another path and, when the folder has an older layout,
    /// the note's pre-suffix `<title>.md`. A copy the user renamed survives even if it carries a note id; one moved
    /// under the app's name cannot be told from a stale export and is removed.
    func rebuild(transcriptions: [Transcription], folders: [Folder]) {
        let folderNames = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let expected = transcriptions.map { ($0, $0.folderId.flatMap { folderNames[$0] }) }
        let keep = Set(expected.map { relativePath(for: $0.0, folderName: $0.1) })
        let currentNames = Set(keep.map { ($0 as NSString).lastPathComponent })
        // Notes sharing a title shared one old file, so the name alone identifies it.
        let oldPaths = isCurrentLayout ? [] : Set(expected.map { Self.oldLayoutPath(title: $0.0.title, folderName: $0.1) })
        for path in markdownFilePaths() where !keep.contains(path) {
            guard currentNames.contains((path as NSString).lastPathComponent) || oldPaths.contains(path) else { continue }
            try? FileManager.default.removeItem(at: baseURL.appendingPathComponent(path))
        }
        folders.forEach { createFolderDir($0.name) }
        for (note, folderName) in expected {
            write(note, folderName: folderName)
        }
        do {
            try "\(Self.layoutVersion)\n".write(to: baseURL.appendingPathComponent(Self.layoutMarker), atomically: true, encoding: .utf8)
        } catch {
            print("MarkdownSync: failed to record the export layout: \(error)")
        }
    }

    func rebuildIfOutdated(transcriptions: [Transcription], folders: [Folder]) {
        guard !isCurrentLayout else { return }
        rebuild(transcriptions: transcriptions, folders: folders)
    }

    private var isCurrentLayout: Bool {
        let marker = try? String(contentsOf: baseURL.appendingPathComponent(Self.layoutMarker), encoding: .utf8)
        return marker?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(Self.layoutVersion)"
    }

    /// The path the app wrote a note to before file names had an id suffix, with that version's name cleaning.
    private static func oldLayoutPath(title: String, folderName: String?) -> String {
        func clean(_ name: String) -> String {
            let kept = name.unicodeScalars.filter { !CharacterSet(charactersIn: "/:\\").contains($0) }
            let trimmed = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? "untitled" : String(trimmed.prefix(200))
        }
        let file = clean(title) + ".md"
        guard let folderName, !folderName.isEmpty else { return file }
        return "\(clean(folderName))/\(file)"
    }

    /// Each `.md` file at the root and one folder level down, as a relative path.
    private func markdownFilePaths() -> [String] {
        let fm = FileManager.default
        let top = (try? fm.contentsOfDirectory(atPath: baseURL.path)) ?? []
        var paths = top.filter { $0.hasSuffix(".md") }
        for dir in top where !dir.hasPrefix(".") {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: baseURL.appendingPathComponent(dir).path, isDirectory: &isDir), isDir.boolValue
            else { continue }
            let names = (try? fm.contentsOfDirectory(atPath: baseURL.appendingPathComponent(dir).path)) ?? []
            paths += names.filter { $0.hasSuffix(".md") }.map { "\(dir)/\($0)" }
        }
        return paths
    }

    // MARK: - Paths

    func fileURL(for transcription: Transcription, folderName: String?) -> URL {
        baseURL.appendingPathComponent(relativePath(for: transcription, folderName: folderName))
    }

    private func relativePath(for transcription: Transcription, folderName: String?) -> String {
        let file = "\(Self.safeName(transcription.title)) \(transcription.id.uuidString.prefix(8)).md"
        guard let folderName, !folderName.isEmpty else { return file }
        return "\(Self.safeName(folderName))/\(file)"
    }

    private func resolveDir(_ folderName: String?) -> URL {
        if let folderName, !folderName.isEmpty {
            return baseURL.appendingPathComponent(Self.safeName(folderName), isDirectory: true)
        }
        return baseURL
    }

    /// Characters that macOS, Windows-synced vaults or Obsidian refuse in file names.
    private static let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)

    /// A file-name-safe form of `name` that is visible (no leading dot) and fits the 255-byte limit with the id suffix.
    /// The limit counts decomposed UTF-8, the form Foundation passes to the file system.
    private static func safeName(_ name: String) -> String {
        let scalars = name.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { return " " }
            return forbidden.contains(scalar) ? nil : scalar
        }
        let cleaned = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        var result = ""
        var bytes = 0
        for character in cleaned {
            bytes += String(character).decomposedStringWithCanonicalMapping.utf8.count
            guard bytes <= 200 else { break }
            result.append(character)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "untitled" : result
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
