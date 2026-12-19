import AppKit
import Combine
import Testing
@testable import WhisperNotesLib

/// Selection and the draft of the selected note: what the editor saves, and when.
@MainActor
final class AppStateDraftTests {
    let temp: TemporaryDirectory
    let tempDir: URL
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        tempDir = temp.url.appendingPathComponent("Notes")
        appState = AppState(db: Database(path: temp.path("notes.db")), notesFolder: NotesFolder(baseURL: tempDir))
    }

    // MARK: - Selection

    @Test func updatingAnotherNoteKeepsTheSelection() throws {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.createTranscription(title: "B", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let a = try #require(appState.transcriptions.first { $0.title == "A" })
        let b = try #require(appState.transcriptions.first { $0.title == "B" })
        appState.selectedTranscriptionId = b.id

        var edited = a
        edited.content = "saved later"
        appState.updateTranscription(edited)
        appState.toggleFavorite(a)
        appState.moveTranscriptionToFolder(a, folderId: appState.createFolder(name: "F").id)

        #expect(appState.selectedTranscriptionId == b.id)
    }

    /// A view passes the note it rendered; text that arrived since (a transcription result) must survive.
    @Test func tagFavoriteAndMoveChangeOnlyTheirFieldOfTheStoredNote() throws {
        let tag = appState.createTag(name: "T", color: "#FF453A")
        let folder = appState.createFolder(name: "F")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let rendered = try #require(appState.transcriptions.first)
        var arrived = rendered
        arrived.content = "the transcript"
        appState.updateTranscription(arrived)

        appState.addTag(tag, to: rendered)
        appState.toggleFavorite(rendered)
        appState.moveTranscriptionToFolder(rendered, folderId: folder.id)
        appState.removeTag(tag, from: rendered)

        let stored = try #require(appState.transcriptions.first)
        #expect(stored.content == "the transcript")
        #expect(stored.isFavorite)
        #expect(stored.folderId == folder.id)
        #expect(stored.tags.isEmpty)
    }

    @Test func sidebarChangeHidingTheSelectedNoteDeselectsIt() throws {
        let folder = appState.createFolder(name: "F")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let a = try #require(appState.selectedTranscriptionId)

        appState.sidebarSelection = .folder(SidebarSelection.uncategorizedFolderID)
        #expect(appState.selectedTranscriptionId == a)

        appState.sidebarSelection = .folder(folder.id)
        #expect(appState.selectedTranscriptionId == nil)
        appState.deleteSelectedItem()
        #expect(appState.notesToDelete == nil)
        #expect(appState.folderToDelete?.id == folder.id)
    }

    @Test func selectedNoteReflectsDeletedTag() {
        let tag = appState.createTag(name: "T", color: "#FF453A")
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.addTag(tag, to: appState.transcriptions[0])
        #expect(appState.selectedTranscription?.tags.count == 1)
        appState.deleteTag(tag)
        #expect(appState.selectedTranscription?.tags.isEmpty == true)
    }

    // MARK: - Draft of the selected note

    /// Typing re-renders only the editor: every view observing AppState (sidebar, list of 5,000 rows) stays still.
    @Test func typingNotifiesOnlyTheDraftObservers() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        var stateChanges = 0
        var draftChanges = 0
        let observers = [
            appState.objectWillChange.sink { stateChanges += 1 },
            appState.draft.objectWillChange.sink { draftChanges += 1 },
        ]

        appState.draftTitle = "B"
        appState.draftContent = "typed"

        #expect(stateChanges == 0)
        #expect(draftChanges == 2)
        withExtendedLifetime(observers) {}
    }

    @Test func editsWaitForTheAutosaveDelay() {
        appState.createTranscription(title: "A", content: "old", folderId: nil, duration: 0, audioFilename: nil)
        appState.draftContent = "edited"
        #expect(appState.hasUnsavedDraft)
        #expect(appState.selectedTranscription?.content == "old")
    }

    @Test func pendingAutosaveKeepsNewerFavoriteTagAndFolder() async throws {
        let tag = appState.createTag(name: "T", color: "#FF453A")
        let folder = appState.createFolder(name: "F")
        appState.createTranscription(title: "A", content: "old", folderId: nil, duration: 0, audioFilename: nil)
        appState.autosaveDelay = .zero
        appState.draftContent = "edited"

        try appState.toggleFavorite(#require(appState.selectedTranscription))
        try appState.addTag(tag, to: #require(appState.selectedTranscription))
        try appState.moveTranscriptionToFolder(#require(appState.selectedTranscription), folderId: folder.id)
        await appState.autosaveTask?.value

        let saved = try #require(appState.db.fetchTranscriptions().first)
        #expect(saved.content == "edited")
        #expect(saved.isFavorite)
        #expect(saved.tags.map(\.id) == [tag.id])
        #expect(saved.folderId == folder.id)
        #expect(!appState.hasUnsavedDraft)
    }

    @Test func switchingNoteSavesThePendingEdit() throws {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        let a = try #require(appState.selectedTranscriptionId)
        appState.createTranscription(title: "B", content: "b", folderId: nil, duration: 0, audioFilename: nil)
        let b = try #require(appState.selectedTranscriptionId)
        appState.selectedTranscriptionId = a
        appState.draftTitle = "A renamed"

        appState.selectedTranscriptionId = b

        #expect(appState.transcriptions.first { $0.id == a }?.title == "A renamed")
        #expect(appState.selectedTranscriptionId == b)
        #expect(appState.draftTitle == "B")
        #expect(appState.draftContent == "b")
        #expect(appState.autosaveTask == nil)
    }

    @Test func deselectingSavesThePendingEdit() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.draftContent = "typed"
        appState.selectedTranscriptionId = nil
        #expect(appState.transcriptions[0].content == "typed")
    }

    @Test func appTerminationSavesThePendingEdit() {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.draftContent = "typed before quit"
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        #expect(appState.db.fetchTranscriptions().first?.content == "typed before quit")
    }

    @Test func draftFollowsAnUpdateOfTheSelectedNoteWhenNotEdited() throws {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        var note = try #require(appState.selectedTranscription)
        note.content = "transcribed later"
        appState.updateTranscription(note)
        #expect(appState.draftContent == "transcribed later")
        appState.selectedTranscriptionId = nil
        #expect(appState.transcriptions[0].content == "transcribed later")
    }

    @Test func deletingTheSelectedNoteWithAPendingRenameLeavesNoMarkdown() throws {
        appState.createTranscription(title: "A", content: "", folderId: nil, duration: 0, audioFilename: nil)
        appState.draftTitle = "Renamed"
        try appState.deleteTranscription(#require(appState.selectedTranscription))
        let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(files.filter { $0.hasSuffix(".md") }.isEmpty)
        #expect(appState.transcriptions.isEmpty)
    }
}
