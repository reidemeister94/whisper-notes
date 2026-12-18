import Foundation
import SwiftUI

@MainActor
public final class AppState: ObservableObject {
    // Data
    @Published public var transcriptions: [Transcription] = []
    @Published public var folders: [Folder] = []
    @Published public var tags: [Tag] = []

    // Navigation
    @Published public var sidebarSelection: SidebarSelection? = .all
    @Published public var selectedTranscription: Transcription?
    @Published public var searchText = ""

    // Recording
    @Published public var showRecording = false
    @Published var isTranscribing = false

    // Delete confirmation (setting non-nil triggers the alert)
    @Published var transcriptionToDelete: Transcription?
    @Published var folderToDelete: Folder?

    /// User-facing error message (setting non-nil triggers an alert)
    @Published var errorMessage: String?

    /// Search focus trigger (increment to focus; avoids reset race condition)
    @Published public var searchFocusTrigger = 0

    // Common settings
    @Published var notesPath: String
    @Published public var language: String
    @Published public var hasCompletedSetup: Bool

    let db: Database
    var mdSync: MarkdownSync

    public init() {
        let defaults = UserDefaults.standard
        language = defaults.string(forKey: "language") ?? "auto"
        hasCompletedSetup = defaults.bool(forKey: "hasCompletedSetup")

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let notes = defaults.string(forKey: "notesPath") ?? "\(home)/Documents/Whisper Notes"
        notesPath = notes
        db = Database()
        mdSync = MarkdownSync(baseURL: URL(fileURLWithPath: notes))

        // A language saved for a removed engine may be one that Cohere does not support.
        migrateLanguageIfNeeded()

        reload()
        mdSync.rebuildIfOutdated(transcriptions: transcriptions, folders: folders)
    }

    init(db: Database, mdSync: MarkdownSync, hasCompletedSetup: Bool = true) {
        self.db = db
        self.mdSync = mdSync
        notesPath = mdSync.baseURL.path
        language = "auto"
        self.hasCompletedSetup = hasCompletedSetup
        reload()
    }

    func reload() {
        transcriptions = db.fetchTranscriptions()
        folders = db.fetchFolders()
        tags = db.fetchTags()
    }

    func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(notesPath, forKey: "notesPath")
        defaults.set(language, forKey: "language")
        guard notesPath != mdSync.baseURL.path else { return }
        mdSync = MarkdownSync(baseURL: URL(fileURLWithPath: notesPath))
        mdSync.rebuild(transcriptions: transcriptions, folders: folders)
    }

    public func completeSetup() {
        UserDefaults.standard.set(true, forKey: "hasCompletedSetup")
        hasCompletedSetup = true
        saveSettings()
    }

    private func migrateLanguageIfNeeded() {
        if SupportedLanguage.named(language) == nil {
            language = "auto"
        }
    }

    // MARK: - Filtered transcriptions

    var filteredTranscriptions: [Transcription] {
        var list = transcriptions

        switch sidebarSelection {
        case .all, nil:
            break
        case .favorites:
            list = list.filter(\.isFavorite)
        case .recent:
            let cutoff = Date().addingTimeInterval(-7 * 86400)
            list = list.filter { $0.createdAt >= cutoff }
        case let .folder(id):
            if id == SidebarSelection.uncategorizedFolderID {
                list = list.filter { $0.folderId == nil }
            } else {
                list = list.filter { $0.folderId == id }
            }
        case let .tag(id):
            list = list.filter { t in t.tags.contains { $0.id == id } }
        }

        if !searchText.isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.title.lowercased().contains(q) || $0.content.lowercased().contains(q)
            }
        }

        return list
    }

    // MARK: - Transcription CRUD

    func createTranscription(title: String, content: String, folderId: UUID?, duration: TimeInterval, audioFilename: String?) {
        let now = Date()
        let t = Transcription(
            id: UUID(), title: title, content: content, folderId: folderId,
            isFavorite: false, duration: duration, audioFilename: audioFilename,
            createdAt: now, updatedAt: now, tags: []
        )
        guard persist({ try db.insertTranscription(t) }) else { return }
        let folderName = folders.first { $0.id == folderId }?.name
        mdSync.write(t, folderName: folderName)
        reload()
        selectedTranscription = transcriptions.first { $0.id == t.id }
        if let folderId {
            sidebarSelection = .folder(folderId)
        }
    }

    func updateTranscription(_ t: Transcription) {
        let old = transcriptions.first { $0.id == t.id }
        let oldTitle = old?.title
        let oldFolderName = folderName(for: old?.folderId)

        var updated = t
        updated.updatedAt = Date()
        guard persist({ try db.updateTranscription(updated) }) else { return }

        let newFolderName = folders.first { $0.id == updated.folderId }?.name
        mdSync.write(updated, folderName: newFolderName, previousTitle: oldTitle, previousFolderName: oldFolderName)

        reload()
        selectedTranscription = transcriptions.first { $0.id == t.id }
    }

    func deleteTranscription(_ t: Transcription) {
        let folderName = folders.first { $0.id == t.folderId }?.name
        guard persist({ try db.deleteTranscription(t.id) }) else { return }
        mdSync.delete(t, folderName: folderName)
        if selectedTranscription?.id == t.id {
            selectedTranscription = nil
        }
        reload()
    }

    func toggleFavorite(_ t: Transcription) {
        var updated = t
        updated.isFavorite.toggle()
        updateTranscription(updated)
    }

    // MARK: - Folder CRUD

    @discardableResult
    public func createFolder(name: String) -> Folder {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let safeName = String(trimmed.prefix(200))
        let finalName = safeName.isEmpty ? "New Folder" : safeName
        let f = Folder(id: UUID(), name: finalName, sortOrder: folders.count, createdAt: Date())
        guard persist({ try db.insertFolder(f) }) else { return f }
        mdSync.createFolderDir(finalName)
        reload()
        return f
    }

    func renameFolder(_ folder: Folder, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let safeName = String(trimmed.prefix(200))
        guard !safeName.isEmpty else { return }
        let oldName = folder.name
        var updated = folder
        updated.name = safeName
        guard persist({ try db.updateFolder(updated) }) else { return }
        mdSync.renameFolderDir(from: oldName, to: safeName, notes: transcriptions.filter { $0.folderId == folder.id })
        reload()
    }

    func deleteFolder(_ folder: Folder) {
        guard persist({ try db.deleteFolder(folder.id) }) else { return }
        mdSync.deleteFolderDir(folder.name, notes: transcriptions.filter { $0.folderId == folder.id })
        if sidebarSelection == .folder(folder.id) {
            sidebarSelection = .all
        }
        reload()
    }

    // MARK: - Tag CRUD

    @discardableResult
    func createTag(name: String, color: String) -> Tag {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let safeName = String(trimmed.prefix(50))
        let t = Tag(id: UUID(), name: safeName.isEmpty ? "Untitled Tag" : safeName, color: color)
        guard persist({ try db.insertTag(t) }) else { return t }
        reload()
        return t
    }

    func deleteTag(_ tag: Tag) {
        guard persist({ try db.deleteTag(tag.id) }) else { return }
        if sidebarSelection == .tag(tag.id) {
            sidebarSelection = .all
        }
        reload()
    }

    func addTag(_ tag: Tag, to transcription: Transcription) {
        var updated = transcription
        if !updated.tags.contains(where: { $0.id == tag.id }) {
            updated.tags.append(tag)
            updateTranscription(updated)
        }
    }

    func removeTag(_ tag: Tag, from transcription: Transcription) {
        var updated = transcription
        updated.tags.removeAll { $0.id == tag.id }
        updateTranscription(updated)
    }

    // MARK: - Delete confirmation

    func confirmDeleteTranscription(_ t: Transcription) {
        transcriptionToDelete = t
    }

    func executeDeleteTranscription() {
        guard let t = transcriptionToDelete else { return }
        deleteTranscription(t)
        transcriptionToDelete = nil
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
        if let transcription = selectedTranscription {
            confirmDeleteTranscription(transcription)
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
        var updated = transcription
        updated.folderId = folderId
        updateTranscription(updated)
    }

    func handleDrop(uuidStrings: [String], targetFolderId: UUID?) -> Bool {
        for uuidString in uuidStrings {
            guard let uuid = UUID(uuidString: uuidString),
                  let transcription = transcriptions.first(where: { $0.id == uuid })
            else { continue }
            moveTranscriptionToFolder(transcription, folderId: targetFolderId)
        }
        return !uuidStrings.isEmpty
    }

    public func toggleFavoriteSelected() {
        guard let transcription = selectedTranscription else { return }
        toggleFavorite(transcription)
    }

    // MARK: - Helpers

    /// Runs a database write and shows its failure in the error alert; returns whether it was saved.
    private func persist(_ write: () throws -> Void) -> Bool {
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
