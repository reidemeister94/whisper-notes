import Foundation
import Testing
@testable import WhisperNotesLib

/// Swift Testing creates one instance per test, so init and the release of `temp` are the per-test setUp/tearDown.
final class MarkdownSyncTests {
    let temp: TemporaryDirectory
    let tempDir: URL
    let sync: MarkdownSync

    init() throws {
        temp = try TemporaryDirectory()
        tempDir = temp.url
        sync = MarkdownSync(baseURL: tempDir)
    }

    // MARK: - Write

    @Test func writeCreatesMarkdownFile() throws {
        let t = makeTranscription(id: fixedID, title: "My Note", content: "Hello world")
        sync.write(t, folderName: nil)
        let content = try String(contentsOf: tempDir.appendingPathComponent("My Note 3F2A9C1B.md"), encoding: .utf8)
        #expect(content.contains("# My Note"))
        #expect(content.contains("Hello world"))
        #expect(content.contains("id: \(t.id.uuidString)"))
    }

    @Test func writeIntoFolder() {
        let t = makeTranscription(id: fixedID, title: "FolderNote", content: "In folder")
        sync.write(t, folderName: "MyFolder")
        #expect(exists("MyFolder/FolderNote 3F2A9C1B.md"))
    }

    @Test func writeWithTags() throws {
        let tag = Tag(id: UUID(), name: "Important", color: "#FF453A")
        let t = makeTranscription(title: "Tagged", content: "x", tags: [tag])
        sync.write(t, folderName: nil)
        #expect(try text(of: t).contains("tags: [\"Important\"]"))
    }

    @Test func tagNamesWithQuotesStayValidYAML() throws {
        let tag = Tag(id: UUID(), name: #"say "hi" \ bye"#, color: "#FF453A")
        let t = makeTranscription(title: "Quoted", content: "x", tags: [tag])
        sync.write(t, folderName: nil)
        #expect(try text(of: t).contains(#"tags: ["say \"hi\" \\ bye"]"#))
    }

    @Test func writeWithFavorite() throws {
        let t = makeTranscription(title: "Fav", content: "x", isFavorite: true)
        sync.write(t, folderName: nil)
        #expect(try text(of: t).contains("favorite: true"))
    }

    @Test func writeWithDuration() throws {
        let t = makeTranscription(title: "Dur", content: "x", duration: 120)
        sync.write(t, folderName: nil)
        #expect(try text(of: t).contains("duration: 120"))
    }

    // MARK: - One file per note

    @Test func notesWithTheSameTitleGetOneFileEach() throws {
        let notes = (0 ..< 6).map { _ in makeTranscription(title: "Riunione", content: "x") }
        for note in notes {
            sync.write(note, folderName: "Lavoro")
        }
        #expect(try markdownFiles().count == 6)

        sync.delete(notes[0], folderName: "Lavoro")
        #expect(try markdownFiles().count == 5)
        for note in notes.dropFirst() {
            #expect(FileManager.default.fileExists(atPath: sync.fileURL(for: note, folderName: "Lavoro").path))
        }
    }

    @Test func titlesDifferingOnlyInLetterCaseGetOneFileEach() throws {
        sync.write(makeTranscription(title: "Note", content: "x"), folderName: nil)
        sync.write(makeTranscription(title: "note", content: "x"), folderName: nil)
        #expect(try markdownFiles().count == 2)
    }

    @Test func renameTouchesOnlyThatNotesFile() throws {
        let renamed = makeTranscription(title: "Same", content: "x")
        let other = makeTranscription(title: "Same", content: "x")
        sync.write(renamed, folderName: nil)
        sync.write(other, folderName: nil)
        var updated = renamed
        updated.title = "Different"
        sync.write(updated, folderName: nil, previousTitle: "Same")
        #expect(!FileManager.default.fileExists(atPath: sync.fileURL(for: renamed, folderName: nil).path))
        #expect(FileManager.default.fileExists(atPath: sync.fileURL(for: updated, folderName: nil).path))
        #expect(FileManager.default.fileExists(atPath: sync.fileURL(for: other, folderName: nil).path))
        #expect(try markdownFiles().count == 2)
    }

    @Test func renameChangingOnlyLetterCaseKeepsTheFile() throws {
        let t = makeTranscription(id: fixedID, title: "riunione", content: "x")
        sync.write(t, folderName: nil)
        var updated = t
        updated.title = "Riunione"
        sync.write(updated, folderName: nil, previousTitle: "riunione")
        #expect(try markdownFiles() == ["Riunione 3F2A9C1B.md"])
    }

    @Test func writeMovesOnFolderChange() throws {
        let t = makeTranscription(id: fixedID, title: "Note", content: "x")
        sync.write(t, folderName: "OldFolder")
        sync.write(t, folderName: "NewFolder", previousTitle: "Note", previousFolderName: "OldFolder")
        #expect(try markdownFiles() == ["NewFolder/Note 3F2A9C1B.md"])
    }

    // MARK: - File names

    @Test func illegalCharactersAreRemoved() {
        let t = makeTranscription(id: fixedID, title: #"a/b:c*d?e"f<g>h|i\j"#, content: "x")
        sync.write(t, folderName: nil)
        #expect(exists("abcdefghij 3F2A9C1B.md"))
    }

    @Test func leadingDotsAndLineBreaksCannotHideOrSplitTheName() {
        let t = makeTranscription(id: fixedID, title: "..hidden\nsecond line", content: "x")
        sync.write(t, folderName: nil)
        #expect(exists("hidden second line 3F2A9C1B.md"))
    }

    @Test func emptyTitleBecomesUntitled() {
        let t = makeTranscription(id: fixedID, title: " ", content: "x")
        sync.write(t, folderName: nil)
        #expect(exists("untitled 3F2A9C1B.md"))
    }

    @Test func overlongAccentedTitleStillGetsAFile() throws {
        let t = makeTranscription(title: String(repeating: "è", count: 250) + "🎙️", content: "x")
        sync.write(t, folderName: String(repeating: "à", count: 250))
        let files = try markdownFiles()
        #expect(files.count == 1)
        let name = try #require(files.first.map { URL(fileURLWithPath: $0).lastPathComponent })
        #expect(name.hasSuffix(" \(t.id.uuidString.prefix(8)).md"))
        #expect(name.decomposedStringWithCanonicalMapping.utf8.count <= 255)
    }

    // MARK: - Delete

    @Test func deleteRemovesFile() throws {
        let t = makeTranscription(title: "ToDelete", content: "x")
        sync.write(t, folderName: nil)
        sync.delete(t, folderName: nil)
        #expect(try markdownFiles().isEmpty)
    }

    // MARK: - Folder operations

    @Test func createFolderDir() {
        sync.createFolderDir("Work")
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Work").path, isDirectory: &isDir))
        #expect(isDir.boolValue)
    }

    @Test func renameFolderDirMovesItsNotes() throws {
        let t = makeTranscription(id: fixedID, title: "Note", content: "x")
        sync.write(t, folderName: "Old")
        sync.renameFolderDir(from: "Old", to: "New", notes: [t])
        #expect(!exists("Old"))
        #expect(try markdownFiles() == ["New/Note 3F2A9C1B.md"])
    }

    @Test func renameFolderDirOntoAnExistingDirectoryKeepsEveryNote() throws {
        let moved = makeTranscription(title: "Moved", content: "x")
        let resident = makeTranscription(title: "Resident", content: "x")
        sync.write(moved, folderName: "Old")
        sync.write(resident, folderName: "New")
        sync.renameFolderDir(from: "Old", to: "New", notes: [moved])
        #expect(try markdownFiles().count == 2)
        #expect(FileManager.default.fileExists(atPath: sync.fileURL(for: moved, folderName: "New").path))
    }

    @Test func deleteFolderDirMovesItsNotesToTheRoot() throws {
        let t = makeTranscription(id: fixedID, title: "MovedNote", content: "x")
        sync.write(t, folderName: "ToDelete")
        try Data().write(to: tempDir.appendingPathComponent("ToDelete/.DS_Store"))
        sync.deleteFolderDir("ToDelete", notes: [t])
        #expect(!exists("ToDelete"))
        #expect(try markdownFiles() == ["MovedNote 3F2A9C1B.md"])
    }

    @Test func deleteFolderDirKeepsFilesItDidNotCreate() throws {
        let t = makeTranscription(title: "Note", content: "x")
        sync.write(t, folderName: "Shared")
        try Data([1]).write(to: tempDir.appendingPathComponent("Shared/photo.png"))
        try "mine".write(to: tempDir.appendingPathComponent("Shared/Mine.md"), atomically: true, encoding: .utf8)
        sync.deleteFolderDir("Shared", notes: [t])
        #expect(exists("Shared/photo.png"))
        #expect(exists("Shared/Mine.md"))
        #expect(FileManager.default.fileExists(atPath: sync.fileURL(for: t, folderName: nil).path))
    }

    @Test func deleteFolderDirLeavesNotesOfAnotherFolderWithTheSameName() {
        let gone = makeTranscription(title: "Gone", content: "x")
        let stays = makeTranscription(title: "Stays", content: "x")
        sync.write(gone, folderName: "Twin")
        sync.write(stays, folderName: "Twin")
        sync.deleteFolderDir("Twin", notes: [gone])
        #expect(FileManager.default.fileExists(atPath: sync.fileURL(for: stays, folderName: "Twin").path))
    }

    // MARK: - Rebuild

    @Test func rebuildMigratesTheOldLayoutAndKeepsFilesOfNoNote() throws {
        let folder = Folder(id: UUID(), name: "Work", sortOrder: 0, createdAt: Date())
        let twins = (0 ..< 3).map { _ in makeTranscription(title: "Riunione", content: "x", folderId: folder.id) }
        let rootNote = makeTranscription(title: "Root", content: "x")
        try writeOldExport("Work/Riunione.md", id: twins[0].id)
        try writeOldExport("Root.md", id: rootNote.id)
        try writeOldExport("Work/Another tool.md", id: UUID())
        try writeOldExport("Work/Riunione - my copy.md", id: twins[0].id)
        try "my own note".write(to: tempDir.appendingPathComponent("Work/Mine.md"), atomically: true, encoding: .utf8)
        try Data([1]).write(to: tempDir.appendingPathComponent("Work/photo.png"))

        sync.rebuild(transcriptions: twins + [rootNote], folders: [folder])

        let expected = (twins.map { sync.fileURL(for: $0, folderName: "Work") } + [sync.fileURL(for: rootNote, folderName: nil)])
            .map { $0.path.replacingOccurrences(of: tempDir.path + "/", with: "") }
        #expect(try Set(markdownFiles()) == Set(expected + ["Work/Mine.md", "Work/Another tool.md", "Work/Riunione - my copy.md"]))
        #expect(exists("Work/photo.png"))
    }

    /// A copy that keeps the app's file name cannot be told from a stale export, so only a renamed copy survives.
    @Test func rebuildKeepsARenamedCopyAndRemovesTheAppsNameAtAnotherPath() throws {
        let note = makeTranscription(title: "Meeting", content: "x")
        sync.write(note, folderName: nil)
        let exported = sync.fileURL(for: note, folderName: nil)
        try FileManager.default.createDirectory(at: tempDir.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: exported, to: tempDir.appendingPathComponent("Projects/Meeting - my edited copy.md"))
        try FileManager.default.copyItem(at: exported, to: tempDir.appendingPathComponent("Meeting copy.md"))
        try FileManager.default.copyItem(at: exported, to: tempDir.appendingPathComponent("Projects/\(exported.lastPathComponent)"))

        sync.rebuild(transcriptions: [note], folders: [])

        #expect(exists("Projects/Meeting - my edited copy.md"))
        #expect(exists("Meeting copy.md"))
        #expect(!exists("Projects/\(exported.lastPathComponent)"))
        #expect(exists(exported.lastPathComponent))
    }

    @Test func rebuildRemovesTheCurrentFileNameAtAnOutdatedPath() throws {
        let folder = Folder(id: UUID(), name: "Work", sortOrder: 0, createdAt: Date())
        let note = makeTranscription(title: "Meeting", content: "x", folderId: folder.id)
        sync.write(note, folderName: "Old")

        sync.rebuild(transcriptions: [note], folders: [folder])

        #expect(try markdownFiles() == ["Work/" + sync.fileURL(for: note, folderName: nil).lastPathComponent])
    }

    @Test func rebuildOfACurrentExportKeepsAFileWithAnOldStyleName() throws {
        let note = makeTranscription(title: "Ideas", content: "x")
        sync.rebuild(transcriptions: [note], folders: [])
        try writeOldExport("Ideas.md", id: note.id)

        sync.rebuild(transcriptions: [note], folders: [])

        #expect(exists("Ideas.md"))
    }

    @Test func rebuildCreatesEveryFolderDirectory() {
        let folder = Folder(id: UUID(), name: "Empty", sortOrder: 0, createdAt: Date())
        sync.rebuild(transcriptions: [], folders: [folder])
        #expect(exists("Empty"))
    }

    @Test func rebuildIfOutdatedRunsOncePerLayout() throws {
        let t = makeTranscription(title: "Note", content: "x")
        sync.rebuildIfOutdated(transcriptions: [t], folders: [])
        #expect(try markdownFiles().count == 1)

        try FileManager.default.removeItem(at: sync.fileURL(for: t, folderName: nil))
        sync.rebuildIfOutdated(transcriptions: [t], folders: [])
        #expect(try markdownFiles().isEmpty)
    }

    // MARK: - Helpers

    private let fixedID = UUID(uuidString: "3F2A9C1B-0000-4000-8000-000000000000") ?? UUID()

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(relativePath).path)
    }

    private func text(of t: Transcription) throws -> String {
        try String(contentsOf: sync.fileURL(for: t, folderName: nil), encoding: .utf8)
    }

    private func markdownFiles() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: tempDir.path).filter { $0.hasSuffix(".md") }.sorted()
    }

    /// A file as the app wrote it before notes got an id suffix in their file name.
    private func writeOldExport(_ relativePath: String, id: UUID) throws {
        let url = tempDir.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = "---\nid: \(id.uuidString)\ndate: 2026-12-01T10:00:00Z\n---\n\n# Old\n\nx\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func makeTranscription(
        id: UUID = UUID(),
        title: String = "Test",
        content: String = "",
        folderId: UUID? = nil,
        isFavorite: Bool = false,
        duration: TimeInterval = 0,
        tags: [Tag] = []
    ) -> Transcription {
        Transcription(
            id: id, title: title, content: content, folderId: folderId,
            isFavorite: isFavorite, duration: duration, audioFilename: nil,
            createdAt: Date(), updatedAt: Date(), tags: tags
        )
    }
}
