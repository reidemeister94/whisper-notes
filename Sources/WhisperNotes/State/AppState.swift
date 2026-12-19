import AppKit
import Combine
import SwiftUI

@MainActor
public final class AppState: ObservableObject {
    // Data
    @Published public var transcriptions: [Transcription] = []
    @Published public var folders: [Folder] = []
    @Published public var tags: [Tag] = []
    @Published var vocabulary: [VocabularyEntry] = []

    /// Navigation
    @Published public var sidebarSelection: SidebarSelection? = .all {
        didSet { dropHiddenNotesFromSelection() }
    }

    /// The notes selected in the list, always a subset of it. Exactly one selected note is the one the editor shows.
    @Published public var selectedNoteIds: Set<UUID> = [] {
        didSet {
            guard Self.single(oldValue) != selectedTranscriptionId else { return }
            flushDraft()
            loadDraft()
        }
    }

    @Published public var searchText = "" {
        didSet { dropHiddenNotesFromSelection() }
    }

    /// The notes folded for search, kept between keystrokes.
    let searchIndex = SearchIndex()
    /// The list's last notes and when the list rebuilds.
    let noteFilter = NoteFilter()

    /// Draft of the selected note, bound to the editor. It is saved `autosaveDelay` after the last edit,
    /// and at once when the selection changes or the app quits.
    let draft = NoteDraft()

    var draftTitle: String {
        get { draft.title }
        set { draft.title = newValue }
    }

    var draftContent: String {
        get { draft.content }
        set { draft.content = newValue }
    }

    /// The note as it was when loaded into the draft; the draft has edits when it differs from it.
    private var draftBase: Transcription?
    private(set) var autosaveTask: Task<Void, Never>?
    var autosaveDelay: Duration = .seconds(3)
    private var terminationObserver: AnyCancellable?

    /// Recording
    @Published public var showRecording = false
    /// Runs every take on the app's one recorder, whether the recording sheet, the global shortcut or the menu bar
    /// starts it.
    lazy var quickCapture = LiveQuickCapture(appState: self, defaults: defaults, recorder: AudioRecorder(directory: db.audioDirectory))

    // Transcription (see AppState+Transcription.swift). Per-note state is runtime only:
    // a note with audio and no text is, by definition, not transcribed.
    @Published var transcriptionStates: [UUID: NoteTranscriptionState] = [:]
    @Published var isDownloadingModel = false
    @Published var backendStatus: BackendStatus
    @Published var setupRun: SetupRun?
    /// The note whose Transcribe sheet is open.
    @Published var transcriptionRequestNoteId: UUID?
    @Published var transcriptStyle: TranscriptStyle {
        didSet { defaults?.set(transcriptStyle.rawValue, forKey: "transcriptStyle") }
    }

    var backend: CohereBackend
    let engine: TranscriptionEngine
    var setupProcess: LineProcess?

    // Delete confirmation (setting non-nil triggers the alert)
    @Published var notesToDelete: Set<UUID>?
    @Published var folderToDelete: Folder?
    @Published var tagToDelete: Tag?
    /// The folder whose name the sidebar shows in a text field.
    @Published var folderBeingRenamed: UUID?

    /// User-facing error message (setting non-nil triggers an alert)
    @Published var errorMessage: String?

    /// Search focus trigger (increment to focus; avoids reset race condition)
    @Published public var searchFocusTrigger = 0

    // Settings: each change applies and persists at once.
    @Published var notesPath: String {
        didSet {
            guard notesPath != oldValue else { return }
            defaults?.set(notesPath, forKey: "notesPath")
            moveNotesFolder()
        }
    }

    @Published public var language: String {
        didSet { defaults?.set(language, forKey: "language") }
    }

    @Published public var hasCompletedSetup: Bool

    let db: Database
    var notesFolder: NotesFolder
    /// nil keeps settings in memory only (tests).
    private let defaults: UserDefaults?

    public init() {
        let defaults = UserDefaults.standard
        self.defaults = defaults
        language = SupportedLanguage.stored(defaults.string(forKey: "language"))
        hasCompletedSetup = defaults.bool(forKey: "hasCompletedSetup")

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let notes = defaults.string(forKey: "notesPath") ?? "\(home)/Documents/Whisper Notes"
        notesPath = notes
        db = Database()
        notesFolder = NotesFolder(baseURL: URL(fileURLWithPath: notes))
        transcriptStyle = TranscriptStyle(rawValue: defaults.string(forKey: "transcriptStyle") ?? "") ?? .clean
        backend = .live()
        backendStatus = backend.status()
        engine = TranscriptionEngine(launcher: backend.makeLauncher())

        reload()
        observeDraft()
        observeEngine()
        stopBackgroundWorkOnTermination()
        finishLaunch()
        resumeTranscriptions()
    }

    init(
        db: Database,
        notesFolder: NotesFolder,
        hasCompletedSetup: Bool = true,
        defaults: UserDefaults? = nil,
        backend: CohereBackend = .live(),
        engine: TranscriptionEngine? = nil
    ) {
        self.defaults = defaults
        self.db = db
        self.notesFolder = notesFolder
        notesPath = notesFolder.baseURL.path
        language = SupportedLanguage.defaultCode
        self.hasCompletedSetup = hasCompletedSetup
        transcriptStyle = .clean
        self.backend = backend
        backendStatus = backend.status()
        self.engine = engine ?? TranscriptionEngine(launcher: backend.makeLauncher())
        reload()
        observeDraft()
        observeEngine()
    }

    func reload() {
        Signposts.interval("Reload") {
            transcriptions = db.fetchTranscriptions()
            folders = db.fetchFolders()
            tags = db.fetchTags()
            vocabulary = db.fetchVocabulary()
        }
        // An unedited draft follows the stored note, so a later write (such as a transcription result) is not reverted.
        if !hasUnsavedDraft {
            loadDraft()
        }
    }

    // MARK: - Draft

    var hasUnsavedDraft: Bool {
        guard let draftBase else { return false }
        return draftTitle != draftBase.title || draftContent != draftBase.content
    }

    /// Writes only the edited title and content onto the current note, keeping newer favorite, tag and folder changes.
    func flushDraft() {
        autosaveTask?.cancel()
        autosaveTask = nil
        guard hasUnsavedDraft, var note = transcriptions.first(where: { $0.id == draftBase?.id }) else { return }
        if draftTitle != draftBase?.title {
            note.hasAutomaticTitle = false
        }
        note.title = draftTitle
        note.content = draftContent
        draftBase = nil
        updateTranscription(note)
    }

    func loadDraft() {
        let note = selectedTranscription
        draftBase = note
        draftTitle = note?.title ?? ""
        draftContent = note?.content ?? ""
        loadWordTimings(of: note)
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = nil
        guard hasUnsavedDraft else { return }
        autosaveTask = Task { [weak self, autosaveDelay] in
            try? await Task.sleep(for: autosaveDelay)
            guard !Task.isCancelled else { return }
            self?.flushDraft()
        }
    }

    /// Saves the draft after the last edit, and at quit.
    private func observeDraft() {
        draft.onEdit = { [weak self] in self?.scheduleAutosave() }
        // Synchronous on the posting (main) thread: an async hop would run after the process is gone.
        terminationObserver = NotificationCenter.default
            .publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.flushDraft() }
            }
    }

    /// The export is one-way, so the new folder gets every note now; the old folder's files stay where they are.
    private func moveNotesFolder() {
        notesFolder = NotesFolder(baseURL: URL(fileURLWithPath: notesPath), compressAudio: notesFolder.compressAudio)
        notesFolder.rebuild(transcriptions: transcriptions, folders: folders)
        exportAudio(of: transcriptions)
    }

    public func completeSetup() {
        defaults?.set(true, forKey: "hasCompletedSetup")
        hasCompletedSetup = true
    }

    /// The note the editor shows: the selection when it holds exactly one note.
    public var selectedTranscriptionId: UUID? {
        get { Self.single(selectedNoteIds) }
        set { selectedNoteIds = newValue.map { [$0] } ?? [] }
    }

    private static func single(_ ids: Set<UUID>) -> UUID? {
        ids.count == 1 ? ids.first : nil
    }

    /// Read from `transcriptions` so a reload never leaves a stale copy selected.
    public var selectedTranscription: Transcription? {
        selectedTranscriptionId.flatMap { id in transcriptions.first { $0.id == id } }
    }

    /// Delete, Favorite and the batch actions must never reach a note the list does not show.
    private func dropHiddenNotesFromSelection() {
        guard !selectedNoteIds.isEmpty else { return }
        let visible = selectedNoteIds.intersection(filteredTranscriptions.lazy.map(\.id))
        if visible != selectedNoteIds {
            selectedNoteIds = visible
        }
    }

    // MARK: - Transcription CRUD

    /// Returns the new note's id, or nil when it could not be saved. The new note is shown and selected.
    @discardableResult
    func createTranscription(
        title: String, content: String, folderId: UUID?, duration: TimeInterval, audioFilename: String?,
        language: String? = nil, hasAutomaticTitle: Bool = false
    ) -> UUID? {
        let now = Date()
        let t = Transcription(
            id: UUID(), title: title, content: content, folderId: folderId,
            isFavorite: false, duration: duration, audioFilename: audioFilename,
            createdAt: now, updatedAt: now, tags: [], language: language, hasAutomaticTitle: hasAutomaticTitle
        )
        guard persist({ try db.insertTranscription(t) }) else { return nil }
        notesFolder.write(t, folderName: folderName(for: folderId))
        exportAudio(of: [t])
        applyInserted(t)
        showNewNote(t.id)
        return t.id
    }

    /// `words`, given by a new transcription, replace the note's word timings in the same write.
    func updateTranscription(_ t: Transcription, words: [TimedWord]? = nil) {
        let old = transcriptions.first { $0.id == t.id }
        let oldTitle = old?.title
        let oldFolderName = folderName(for: old?.folderId)

        var updated = t
        updated.updatedAt = Date()
        // New audio has had no answer from the worker yet.
        if updated.audioFilename != old?.audioFilename {
            updated.transcribedAt = nil
        }
        guard persist({ try Signposts.interval("Save note") { try db.updateTranscription(updated, words: words) } }) else { return }

        notesFolder.write(
            updated,
            folderName: folderName(for: updated.folderId),
            previousTitle: oldTitle,
            previousFolderName: oldFolderName
        )
        // An import attaches its audio once converted; a note's audio never changes after that.
        if updated.audioFilename != old?.audioFilename {
            exportAudio(of: [updated])
        }
        applyUpdated([updated])
    }

    func deleteTranscription(_ t: Transcription) {
        deleteNotes([t.id])
    }

    /// One transaction and one list update for any number of notes. Their recordings go with the rows; a note still
    /// importing or transcribing drops its result when it finds the note gone.
    func deleteNotes(_ ids: Set<UUID>) {
        // Read fresh: the autosave may have renamed a note since its id was captured.
        let notes = transcriptions.filter { ids.contains($0.id) }
        guard !notes.isEmpty, persist({ try db.deleteTranscriptions(notes.map(\.id)) }) else { return }
        for note in notes {
            notesFolder.delete(note, folderName: folderName(for: note.folderId))
        }
        if let id = selectedTranscriptionId, ids.contains(id) {
            draftBase = nil // discard edits to a note being deleted
        }
        selectedNoteIds.subtract(ids)
        applyDeleted(ids)
    }

    /// The single-note actions take the note a view rendered but change only their field of the stored note, so
    /// text that arrived since is kept.
    func toggleFavorite(_ t: Transcription) {
        toggleFavorite([t.id])
    }

    // MARK: - Delete confirmation

    func confirmDeleteNotes(_ ids: Set<UUID>) {
        notesToDelete = ids.isEmpty ? nil : ids
    }

    func executeDeleteNotes() {
        guard let ids = notesToDelete else { return }
        deleteNotes(ids)
        notesToDelete = nil
    }

    func confirmDeleteFolder(_ folder: Folder) {
        folderToDelete = folder
    }

    func executeDeleteFolder() {
        guard let folder = folderToDelete else { return }
        deleteFolder(folder)
        folderToDelete = nil
    }

    public func deleteSelectedItem() {
        if !selectedNoteIds.isEmpty {
            confirmDeleteNotes(selectedNoteIds)
            return
        }
        if case let .folder(folderId) = sidebarSelection,
           folderId != SidebarSelection.uncategorizedFolderID,
           let folder = folders.first(where: { $0.id == folderId })
        {
            confirmDeleteFolder(folder)
        }
    }

    // MARK: - Keyboard shortcut helpers

    func moveTranscriptionToFolder(_ transcription: Transcription, folderId: UUID?) {
        moveNotes([transcription.id], toFolder: folderId)
    }

    // MARK: - Helpers

    /// Runs a database write and shows its failure in the error alert; returns whether it was saved.
    func persist(_ write: () throws -> Void) -> Bool {
        do {
            try write()
            return true
        } catch {
            errorMessage = "Could not save the change: \(error.localizedDescription)"
            return false
        }
    }

    func folderName(for id: UUID?) -> String? {
        guard let id else { return nil }
        return folders.first { $0.id == id }?.name
    }
}
