import Foundation
import Testing
@testable import WhisperNotesLib

/// The notes folder: one folder per note with its Markdown and its audio copy.
/// Swift Testing creates one instance per test, so init and the release of `temp` are the per-test setUp/tearDown.
final class NotesFolderTests {
    let temp: TemporaryDirectory
    let tempDir: URL
    let sync: NotesFolder

    init() throws {
        temp = try TemporaryDirectory()
        tempDir = temp.url.appendingPathComponent("notes")
        sync = NotesFolder(baseURL: tempDir)
    }

    // MARK: - Layout

    @Test func aNoteWithoutAudioGetsAFolderWithItsMarkdown() throws {
        let t = makeTranscription(id: fixedID, title: "My Note", content: "Hello world")
        sync.write(t, folderName: nil)
        #expect(try files() == ["My Note 3F2A9C1B/My Note.md"])
        let content = try String(contentsOf: tempDir.appendingPathComponent("My Note 3F2A9C1B/My Note.md"), encoding: .utf8)
        #expect(content.contains("# My Note"))
        #expect(content.contains("Hello world"))
        #expect(content.contains("id: \(t.id.uuidString)"))
        #expect(!content.contains("audio:"))
    }

    @Test func aNoteWithAudioNamesItsCopyInTheFrontMatterAndGetsItWhenPlaced() throws {
        let t = makeTranscription(id: fixedID, title: "Memo", content: "x", audio: "take.wav")
        sync.write(t, folderName: "Work")
        #expect(try text(of: t, in: "Work").contains(#"audio: "Memo.m4a""#))

        let encoded = try writeAudio(named: "encoded.m4a")
        try sync.placeAudio(encoded, for: t, folderName: "Work")

        #expect(try files() == ["Work/Memo 3F2A9C1B/Memo.m4a", "Work/Memo 3F2A9C1B/Memo.md"])
        #expect(!FileManager.default.fileExists(atPath: encoded.path))
    }

    @Test func placingAudioAgainReplacesTheCopy() throws {
        let t = makeTranscription(id: fixedID, title: "Memo", content: "x", audio: "take.wav")
        sync.write(t, folderName: nil)
        try sync.placeAudio(writeAudio(named: "first.m4a", bytes: [1]), for: t, folderName: nil)
        try sync.placeAudio(writeAudio(named: "second.m4a", bytes: [2]), for: t, folderName: nil)
        #expect(try Data(contentsOf: sync.audioURL(for: t, folderName: nil)) == Data([2]))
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

    // MARK: - One folder per note

    @Test func notesWithTheSameTitleGetOneFolderEach() throws {
        let notes = (0 ..< 6).map { _ in makeTranscription(title: "Riunione", content: "x") }
        for note in notes {
            sync.write(note, folderName: "Lavoro")
        }
        #expect(try files().count == 6)

        sync.delete(notes[0], folderName: "Lavoro")
        #expect(try files().count == 5)
        #expect(!FileManager.default.fileExists(atPath: sync.noteFolderURL(for: notes[0], folderName: "Lavoro").path))
        for note in notes.dropFirst() {
            #expect(FileManager.default.fileExists(atPath: sync.markdownURL(for: note, folderName: "Lavoro").path))
        }
    }

    @Test func titlesDifferingOnlyInLetterCaseGetOneFolderEach() throws {
        sync.write(makeTranscription(title: "Note", content: "x"), folderName: nil)
        sync.write(makeTranscription(title: "note", content: "x"), folderName: nil)
        #expect(try files().count == 2)
    }

    @Test func renameMovesBothFilesIntoTheRenamedFolder() throws {
        let renamed = try noteWithAudio(title: "Same")
        let other = makeTranscription(title: "Same", content: "x")
        sync.write(other, folderName: nil)
        var updated = renamed
        updated.title = "Different"
        sync.write(updated, folderName: nil, previousTitle: "Same")
        let folder = "Different \(fixedID.uuidString.prefix(8))"
        #expect(try files() == [
            "\(folder)/Different.m4a", "\(folder)/Different.md",
            "Same \(other.id.uuidString.prefix(8))/Same.md",
        ].sorted())
        #expect(try Data(contentsOf: sync.audioURL(for: updated, folderName: nil)) == Data([7]))
    }

    @Test func renameLeavesTheUsersFileInTheOldFolder() throws {
        let note = try noteWithAudio(title: "Old")
        try "mine".write(to: tempDir.appendingPathComponent("Old 3F2A9C1B/draft.txt"), atomically: true, encoding: .utf8)
        var updated = note
        updated.title = "New"
        sync.write(updated, folderName: nil, previousTitle: "Old")
        #expect(try files() == ["New 3F2A9C1B/New.m4a", "New 3F2A9C1B/New.md", "Old 3F2A9C1B/draft.txt"])
    }

    @Test func renameChangingOnlyLetterCaseRenamesTheFolderAndItsFiles() throws {
        let t = try noteWithAudio(title: "riunione")
        var updated = t
        updated.title = "Riunione"
        sync.write(updated, folderName: nil, previousTitle: "riunione")
        #expect(try files() == ["Riunione 3F2A9C1B/Riunione.m4a", "Riunione 3F2A9C1B/Riunione.md"])
    }

    @Test func moveToAnotherFolderTakesBothFiles() throws {
        let t = try noteWithAudio(title: "Note", folderName: "OldFolder")
        sync.write(t, folderName: "NewFolder", previousTitle: "Note", previousFolderName: "OldFolder")
        #expect(try files() == ["NewFolder/Note 3F2A9C1B/Note.m4a", "NewFolder/Note 3F2A9C1B/Note.md"])
        #expect(exists("OldFolder"))
    }

    // MARK: - File names

    @Test func illegalCharactersAreRemoved() throws {
        let t = makeTranscription(id: fixedID, title: #"a/b:c*d?e"f<g>h|i\j"#, content: "x")
        sync.write(t, folderName: nil)
        #expect(try files() == ["abcdefghij 3F2A9C1B/abcdefghij.md"])
    }

    @Test func leadingDotsAndLineBreaksCannotHideOrSplitTheName() throws {
        let t = makeTranscription(id: fixedID, title: "..hidden\nsecond line", content: "x")
        sync.write(t, folderName: nil)
        #expect(try files() == ["hidden second line 3F2A9C1B/hidden second line.md"])
    }

    @Test func emptyTitleBecomesUntitled() throws {
        let t = makeTranscription(id: fixedID, title: " ", content: "x")
        sync.write(t, folderName: nil)
        #expect(try files() == ["untitled 3F2A9C1B/untitled.md"])
    }

    @Test func overlongAccentedTitleStillGetsAFolder() throws {
        let t = makeTranscription(title: String(repeating: "è", count: 250) + "🎙️", content: "x")
        sync.write(t, folderName: String(repeating: "à", count: 250))
        let file = try #require(try files().first)
        #expect(try files().count == 1)
        let parts = file.split(separator: "/").map(String.init)
        try #require(parts.count == 3)
        #expect(parts[1].hasSuffix(" \(t.id.uuidString.prefix(8))"))
        #expect(parts.allSatisfy { $0.decomposedStringWithCanonicalMapping.utf8.count <= 255 })
    }

    // MARK: - Delete

    @Test func deleteRemovesBothFilesAndTheFolder() throws {
        let t = try noteWithAudio(title: "ToDelete")
        sync.delete(t, folderName: nil)
        #expect(try files().isEmpty)
        #expect(!exists("ToDelete 3F2A9C1B"))
    }

    @Test func deleteKeepsTheFolderWhenTheUserPutAFileInIt() throws {
        let t = try noteWithAudio(title: "Shared")
        try Data([1]).write(to: tempDir.appendingPathComponent("Shared 3F2A9C1B/photo.png"))
        sync.delete(t, folderName: nil)
        #expect(try files() == ["Shared 3F2A9C1B/photo.png"])
    }

    // MARK: - Folder operations

    @Test func createFolderDir() {
        sync.createFolderDir("Work")
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Work").path, isDirectory: &isDir))
        #expect(isDir.boolValue)
    }

    @Test func renameFolderDirMovesItsNoteFolders() throws {
        let t = try noteWithAudio(title: "Note", folderName: "Old")
        sync.renameFolderDir(from: "Old", to: "New", notes: [t])
        #expect(!exists("Old"))
        #expect(try files() == ["New/Note 3F2A9C1B/Note.m4a", "New/Note 3F2A9C1B/Note.md"])
    }

    @Test func renameFolderDirOntoAnExistingDirectoryKeepsEveryNote() throws {
        let moved = makeTranscription(title: "Moved", content: "x")
        let resident = makeTranscription(title: "Resident", content: "x")
        sync.write(moved, folderName: "Old")
        sync.write(resident, folderName: "New")
        sync.renameFolderDir(from: "Old", to: "New", notes: [moved])
        #expect(try files().count == 2)
        #expect(FileManager.default.fileExists(atPath: sync.markdownURL(for: moved, folderName: "New").path))
    }

    @Test func deleteFolderDirMovesItsNotesToTheRoot() throws {
        let t = try noteWithAudio(title: "MovedNote", folderName: "ToDelete")
        try Data().write(to: tempDir.appendingPathComponent("ToDelete/.DS_Store"))
        sync.deleteFolderDir("ToDelete", notes: [t])
        #expect(!exists("ToDelete"))
        #expect(try files() == ["MovedNote 3F2A9C1B/MovedNote.m4a", "MovedNote 3F2A9C1B/MovedNote.md"])
    }

    @Test func deleteFolderDirKeepsFilesItDidNotCreate() throws {
        let t = makeTranscription(title: "Note", content: "x")
        sync.write(t, folderName: "Shared")
        try Data([1]).write(to: tempDir.appendingPathComponent("Shared/photo.png"))
        try "mine".write(to: tempDir.appendingPathComponent("Shared/Mine.md"), atomically: true, encoding: .utf8)
        sync.deleteFolderDir("Shared", notes: [t])
        #expect(exists("Shared/photo.png"))
        #expect(exists("Shared/Mine.md"))
        #expect(FileManager.default.fileExists(atPath: sync.markdownURL(for: t, folderName: nil).path))
    }

    @Test func deleteFolderDirLeavesNotesOfAnotherFolderWithTheSameName() {
        let gone = makeTranscription(title: "Gone", content: "x")
        let stays = makeTranscription(title: "Stays", content: "x")
        sync.write(gone, folderName: "Twin")
        sync.write(stays, folderName: "Twin")
        sync.deleteFolderDir("Twin", notes: [gone])
        #expect(FileManager.default.fileExists(atPath: sync.markdownURL(for: stays, folderName: "Twin").path))
    }

    // MARK: - Rebuild and migration

    /// A version 2 folder as the owner has it: `<title> <id8>.md` files, a renamed copy, the user's own files, and a
    /// file with a version 1 name that the version 2 migration kept because it was the user's by then.
    @Test func rebuildMigratesVersion2AndKeepsEveryFileTheAppDidNotWrite() throws {
        let folder = Folder(id: UUID(), name: "Work", sortOrder: 0, createdAt: Date())
        let twins = (0 ..< 3).map { _ in makeTranscription(title: "Riunione", content: "x", folderId: folder.id, audio: "r.wav") }
        let rootNote = makeTranscription(title: "Root", content: "x")
        try writeMarker("2")
        for twin in twins {
            try writeOldExport("Work/Riunione \(twin.id.uuidString.prefix(8)).md", id: twin.id)
        }
        try writeOldExport("Root \(rootNote.id.uuidString.prefix(8)).md", id: rootNote.id)
        try writeOldExport("Work/Riunione \(twins[0].id.uuidString.prefix(8)) - my copy.md", id: twins[0].id)
        try writeOldExport("Work/Riunione.md", id: twins[1].id)
        try writeOldExport("Work/Another tool.md", id: UUID())
        try "my own note".write(to: tempDir.appendingPathComponent("Work/Mine.md"), atomically: true, encoding: .utf8)
        try Data([1]).write(to: tempDir.appendingPathComponent("Work/photo.png"))

        sync.rebuild(transcriptions: twins + [rootNote], folders: [folder])

        let notes = twins.map { relative(sync.markdownURL(for: $0, folderName: "Work")) }
            + [relative(sync.markdownURL(for: rootNote, folderName: nil))]
        let users = [
            "Work/Riunione \(twins[0].id.uuidString.prefix(8)) - my copy.md", "Work/Riunione.md",
            "Work/Another tool.md", "Work/Mine.md", "Work/photo.png",
        ]
        #expect(try files() == (notes + users).sorted())
        #expect(try text(of: twins[0], in: "Work").contains(#"audio: "Riunione.m4a""#))
        #expect(try String(contentsOf: tempDir.appendingPathComponent(".whisper-notes-export"), encoding: .utf8) == "3\n")
    }

    @Test func rebuildMigratesVersion1AndKeepsFilesOfNoNote() throws {
        let folder = Folder(id: UUID(), name: "Work", sortOrder: 0, createdAt: Date())
        let twins = (0 ..< 3).map { _ in makeTranscription(title: "Riunione", content: "x", folderId: folder.id) }
        let rootNote = makeTranscription(title: "Root", content: "x")
        try writeOldExport("Work/Riunione.md", id: twins[0].id)
        try writeOldExport("Root.md", id: rootNote.id)
        try writeOldExport("Work/Another tool.md", id: UUID())
        try writeOldExport("Work/Riunione - my copy.md", id: twins[0].id)
        try Data([1]).write(to: tempDir.appendingPathComponent("Work/photo.png"))

        sync.rebuild(transcriptions: twins + [rootNote], folders: [folder])

        let notes = twins.map { relative(sync.markdownURL(for: $0, folderName: "Work")) }
            + [relative(sync.markdownURL(for: rootNote, folderName: nil))]
        #expect(try files() == (notes + ["Work/Another tool.md", "Work/Riunione - my copy.md", "Work/photo.png"]).sorted())
    }

    /// The note moved to Work while its folder stayed at the top level: the app's files move, the user's stays.
    @Test func rebuildMovesANoteFolderFromAnOutdatedPathAndLeavesTheUsersFile() throws {
        let folder = Folder(id: UUID(), name: "Work", sortOrder: 0, createdAt: Date())
        var note = try noteWithAudio(title: "Meeting")
        try "mine".write(to: tempDir.appendingPathComponent("Meeting 3F2A9C1B/draft.txt"), atomically: true, encoding: .utf8)
        note.folderId = folder.id

        sync.rebuild(transcriptions: [note], folders: [folder])

        #expect(try files() == ["Meeting 3F2A9C1B/draft.txt", "Work/Meeting 3F2A9C1B/Meeting.m4a", "Work/Meeting 3F2A9C1B/Meeting.md"])
    }

    /// A copy that keeps the app's folder name cannot be told from a stale export, so only a renamed copy survives.
    @Test func rebuildKeepsARenamedCopyAndRemovesTheAppsNameAtAnotherPath() throws {
        let note = makeTranscription(id: fixedID, title: "Meeting", content: "x")
        sync.write(note, folderName: nil)
        let exported = sync.markdownURL(for: note, folderName: nil)
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("Projects/Meeting 3F2A9C1B"),
            withIntermediateDirectories: true
        )
        try FileManager.default.copyItem(at: exported, to: tempDir.appendingPathComponent("Projects/Meeting - my edited copy.md"))
        try FileManager.default.copyItem(at: exported, to: tempDir.appendingPathComponent("Projects/Meeting 3F2A9C1B/Meeting.md"))

        sync.rebuild(transcriptions: [note], folders: [])

        #expect(try files() == ["Meeting 3F2A9C1B/Meeting.md", "Projects/Meeting - my edited copy.md"])
    }

    @Test func rebuildOfACurrentExportKeepsFilesWithOlderStyleNames() throws {
        let note = makeTranscription(title: "Ideas", content: "x")
        sync.rebuild(transcriptions: [note], folders: [])
        try writeOldExport("Ideas.md", id: note.id)
        try writeOldExport("Ideas 3F2A9C1B.md", id: note.id)

        sync.rebuild(transcriptions: [note], folders: [])

        #expect(exists("Ideas.md"))
        #expect(exists("Ideas 3F2A9C1B.md"))
    }

    @Test func rebuildCreatesEveryFolderDirectory() {
        let folder = Folder(id: UUID(), name: "Empty", sortOrder: 0, createdAt: Date())
        sync.rebuild(transcriptions: [], folders: [folder])
        #expect(exists("Empty"))
    }

    @Test func rebuildIfOutdatedRunsOncePerLayout() throws {
        let t = makeTranscription(title: "Note", content: "x")
        sync.rebuildIfOutdated(transcriptions: [t], folders: [])
        #expect(try files().count == 1)

        try FileManager.default.removeItem(at: sync.noteFolderURL(for: t, folderName: nil))
        sync.rebuildIfOutdated(transcriptions: [t], folders: [])
        #expect(try files().isEmpty)
    }

    // MARK: - Helpers

    private let fixedID = UUID(uuidString: "3F2A9C1B-0000-4000-8000-000000000000") ?? UUID()

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(relativePath).path)
    }

    private func relative(_ url: URL) -> String {
        url.path.replacingOccurrences(of: tempDir.path + "/", with: "")
    }

    private func text(of t: Transcription, in folderName: String? = nil) throws -> String {
        try String(contentsOf: sync.markdownURL(for: t, folderName: folderName), encoding: .utf8)
    }

    /// Every file under the notes folder, hidden ones and `.DS_Store` excluded, as sorted relative paths.
    private func files() throws -> [String] {
        let all = try FileManager.default.subpathsOfDirectory(atPath: tempDir.path)
        return all.filter { path in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(path).path, isDirectory: &isDir)
            return !isDir.boolValue && !(path as NSString).lastPathComponent.hasPrefix(".")
        }.sorted()
    }

    /// A note written with a placed audio copy of one byte, 7.
    private func noteWithAudio(title: String, folderName: String? = nil) throws -> Transcription {
        let note = makeTranscription(id: fixedID, title: title, content: "x", audio: "take.wav")
        sync.write(note, folderName: folderName)
        try sync.placeAudio(writeAudio(named: "encoded.m4a", bytes: [7]), for: note, folderName: folderName)
        return note
    }

    private func writeAudio(named name: String, bytes: [UInt8] = [0]) throws -> URL {
        let url = temp.url.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try Data(bytes).write(to: url)
        return url
    }

    private func writeMarker(_ version: String) throws {
        try "\(version)\n".write(to: tempDir.appendingPathComponent(".whisper-notes-export"), atomically: true, encoding: .utf8)
    }

    /// A file as an older version of the app wrote it.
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
        audio: String? = nil,
        tags: [Tag] = []
    ) -> Transcription {
        Transcription(
            id: id, title: title, content: content, folderId: folderId,
            isFavorite: isFavorite, duration: duration, audioFilename: audio,
            createdAt: Date(), updatedAt: Date(), tags: tags
        )
    }
}
