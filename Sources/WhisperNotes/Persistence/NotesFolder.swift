import Foundation

/// The one-way export of the notes, one folder per note: `<category folder>/<title> <first 8 id characters>/` holds
/// `<title>.md` and, when the note has audio, `<title>.m4a`, a compressed copy of its WAV. Every path is a pure
/// function of the note, so nothing about the export needs storing, and the app never reads the folder back.
struct NotesFolder {
    let baseURL: URL
    /// Encodes a WAV into an `.m4a`. It blocks, so it runs on a dispatch queue; tests replace it.
    let compressAudio: @Sendable (URL, URL) throws -> Void

    /// Bump when the layout changes, so `rebuildIfOutdated` moves the existing export once.
    static let layoutVersion = 3
    private static let layoutMarker = ".whisper-notes-export"

    init(baseURL: URL? = nil, compressAudio: @escaping @Sendable (URL, URL) throws -> Void = AudioCompressor.compress) {
        self.baseURL = baseURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Whisper Notes", isDirectory: true)
        self.compressAudio = compressAudio
        do {
            try FileManager.default.createDirectory(at: self.baseURL, withIntermediateDirectories: true)
        } catch {
            print("NotesFolder: failed to create base directory \(self.baseURL.path): \(error)")
        }
    }

    // MARK: - Write

    /// Writes the note's Markdown. With a previous title or folder, it first moves the note's own files there;
    /// files the user added to the old note folder stay where they are.
    func write(
        _ transcription: Transcription,
        folderName: String?,
        previousTitle: String? = nil,
        previousFolderName: String? = nil
    ) {
        if previousTitle != nil || previousFolderName != nil {
            var previous = transcription
            previous.title = previousTitle ?? transcription.title
            move(previous, from: previousFolderName, to: transcription, in: folderName)
        }
        let fileURL = markdownURL(for: transcription, folderName: folderName)
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try render(transcription).write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            print("NotesFolder: failed to write \(fileURL.lastPathComponent): \(error)")
        }
    }

    /// Puts a finished audio copy in the note's folder under its final name, so no partial file ever has that name.
    func placeAudio(_ encoded: URL, for transcription: Transcription, folderName: String?) throws {
        let destination = audioURL(for: transcription, folderName: folderName)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: encoded, to: destination)
    }

    private func render(_ transcription: Transcription) -> String {
        var lines = ["---"]
        lines.append("id: \(transcription.id.uuidString)")
        lines.append("date: \(Self.iso.string(from: transcription.createdAt))")
        if !transcription.tags.isEmpty {
            lines.append("tags: [\(transcription.tags.map { Self.quoted($0.name) }.joined(separator: ", "))]")
        }
        if transcription.isFavorite { lines.append("favorite: true") }
        if transcription.duration > 0 {
            lines.append("duration: \(Int(transcription.duration))")
        }
        if transcription.audioFilename != nil {
            lines.append("audio: \(Self.quoted(Self.fileName(transcription, "m4a")))")
        }
        lines += ["---", "", "# \(transcription.title)", "", transcription.content, ""]
        return lines.joined(separator: "\n")
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: - Move and delete

    /// Moves the note's two files from their old folder to the new one and removes the old folder once empty.
    private func move(_ previous: Transcription, from previousFolderName: String?, to note: Transcription, in folderName: String?) {
        let fm = FileManager.default
        let old = noteFolderURL(for: previous, folderName: previousFolderName)
        let new = noteFolderURL(for: note, folderName: folderName)
        guard old.path != new.path, fm.fileExists(atPath: old.path) else { return }
        // A title that changes only in letter case names the same folder on a case-insensitive volume: rename it.
        let caseOnly = old.path.caseInsensitiveCompare(new.path) == .orderedSame
        let source = caseOnly && (try? fm.moveItem(at: old, to: new)) != nil ? new : old
        if !caseOnly {
            try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        }
        Self.moveFile(
            source.appendingPathComponent(Self.fileName(previous, "m4a")),
            to: new.appendingPathComponent(Self.fileName(note, "m4a"))
        )
        // Removed before the new one is written: on a case-insensitive volume both names can be the same file.
        try? fm.removeItem(at: source.appendingPathComponent(Self.fileName(previous, "md")))
        removeIfEmpty(source)
    }

    private static func moveFile(_ source: URL, to destination: URL) {
        let fm = FileManager.default
        guard source.path != destination.path, fm.fileExists(atPath: source.path) else { return }
        if source.path.caseInsensitiveCompare(destination.path) != .orderedSame {
            try? fm.removeItem(at: destination)
        }
        try? fm.moveItem(at: source, to: destination)
    }

    /// Removes the note's own two files, and its folder only when nothing else is left in it.
    func delete(_ transcription: Transcription, folderName: String?) {
        try? FileManager.default.removeItem(at: markdownURL(for: transcription, folderName: folderName))
        try? FileManager.default.removeItem(at: audioURL(for: transcription, folderName: folderName))
        removeIfEmpty(noteFolderURL(for: transcription, folderName: folderName))
    }

    // MARK: - Folder operations

    func createFolderDir(_ name: String) {
        let dir = categoryURL(name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            print("NotesFolder: failed to create folder directory \(dir.lastPathComponent): \(error)")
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
        removeIfEmpty(categoryURL(oldName))
    }

    /// Finder's `.DS_Store` does not count as content.
    private func removeIfEmpty(_ dir: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path),
              names.allSatisfy({ $0 == ".DS_Store" })
        else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Rebuild

    /// Makes the folder match SQLite. It writes every note at its current path and removes only what the app wrote:
    /// a note folder's own files found at another path (the audio copy moves to the current path), and, when the
    /// folder holds an older layout, the files of that layout. A copy the user renamed survives even if it carries a
    /// note id; one that keeps the app's name cannot be told from a stale export and is removed.
    func rebuild(transcriptions: [Transcription], folders: [Folder]) {
        let folderNames = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let expected = transcriptions.map { ($0, $0.folderId.flatMap { folderNames[$0] }) }
        let byFolderName = Dictionary(expected.map { (Self.noteFolderName($0.0), $0) }, uniquingKeysWith: { first, _ in first })
        let stored = storedLayout
        // Notes sharing a title shared one version 1 file, so the name alone identifies it.
        let version1Paths = stored < 2 ? Set(expected.map { Self.version1Path(title: $0.0.title, folderName: $0.1) }) : []
        for entry in entries(skipping: Set(byFolderName.keys)) {
            let name = entry.url.lastPathComponent
            if entry.isDirectory, case let (note, folderName)? = byFolderName[name], entry.category != folderName.map(Self.safeName) {
                move(note, from: entry.category, to: note, in: folderName)
            } else if name.hasSuffix(".md"), stored < Self.layoutVersion,
                      byFolderName[String(name.dropLast(3))] != nil || version1Paths.contains(entry.relativePath)
            {
                try? FileManager.default.removeItem(at: entry.url)
            }
        }
        folders.forEach { createFolderDir($0.name) }
        for (note, folderName) in expected {
            write(note, folderName: folderName)
        }
        do {
            try "\(Self.layoutVersion)\n".write(to: baseURL.appendingPathComponent(Self.layoutMarker), atomically: true, encoding: .utf8)
        } catch {
            print("NotesFolder: failed to record the export layout: \(error)")
        }
    }

    func rebuildIfOutdated(transcriptions: [Transcription], folders: [Folder]) {
        guard storedLayout != Self.layoutVersion else { return }
        rebuild(transcriptions: transcriptions, folders: folders)
    }

    /// The layout the folder was last written with; version 1 wrote no marker.
    private var storedLayout: Int {
        let marker = try? String(contentsOf: baseURL.appendingPathComponent(Self.layoutMarker), encoding: .utf8)
        return marker.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
    }

    /// The path the app wrote a note to before file names had an id suffix, with that version's name cleaning.
    private static func version1Path(title: String, folderName: String?) -> String {
        func clean(_ name: String) -> String {
            let kept = name.unicodeScalars.filter { !CharacterSet(charactersIn: "/:\\").contains($0) }
            let trimmed = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? "untitled" : String(trimmed.prefix(200))
        }
        let file = clean(title) + ".md"
        guard let folderName, !folderName.isEmpty else { return file }
        return "\(clean(folderName))/\(file)"
    }

    private struct Entry {
        let url: URL
        /// The category directory that holds it, nil at the top level.
        let category: String?
        let isDirectory: Bool

        var relativePath: String {
            category.map { "\($0)/\(url.lastPathComponent)" } ?? url.lastPathComponent
        }
    }

    /// Every visible item at the top level and inside each category directory. Note folders, named in
    /// `noteFolders`, are not entered, so a rebuild lists one directory per category, not one per note.
    private func entries(skipping noteFolders: Set<String>) -> [Entry] {
        func list(_ dir: URL, category: String?) -> [Entry] {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
            )) ?? []
            return urls.map { url in
                Entry(url: url, category: category, isDirectory: (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
            }
        }
        let top = list(baseURL, category: nil)
        return top + top.filter { $0.isDirectory && !noteFolders.contains($0.url.lastPathComponent) }
            .flatMap { list($0.url, category: $0.url.lastPathComponent) }
    }

    // MARK: - Paths

    func noteFolderURL(for transcription: Transcription, folderName: String?) -> URL {
        categoryURL(folderName).appendingPathComponent(Self.noteFolderName(transcription), isDirectory: true)
    }

    func markdownURL(for transcription: Transcription, folderName: String?) -> URL {
        noteFolderURL(for: transcription, folderName: folderName).appendingPathComponent(Self.fileName(transcription, "md"))
    }

    func audioURL(for transcription: Transcription, folderName: String?) -> URL {
        noteFolderURL(for: transcription, folderName: folderName).appendingPathComponent(Self.fileName(transcription, "m4a"))
    }

    /// The id keeps two notes with the same title apart; the files inside carry the clean title.
    private static func noteFolderName(_ transcription: Transcription) -> String {
        "\(safeName(transcription.title)) \(transcription.id.uuidString.prefix(8))"
    }

    private static func fileName(_ transcription: Transcription, _ pathExtension: String) -> String {
        "\(safeName(transcription.title)).\(pathExtension)"
    }

    /// Two folder names with the same key share one directory: the export drops the characters a file name cannot
    /// hold, and the notes folder's volume ignores letter case and Unicode normalization (APFS by default), not accents.
    static func directoryKey(_ folderName: String) -> String {
        safeName(folderName).precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
    }

    private func categoryURL(_ folderName: String?) -> URL {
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
