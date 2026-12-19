import Foundation

/// Folders: creating, naming in the sidebar and deleting. Two folders never share a name the notes folder would store
/// as one directory, because their notes would then mix on disk.
extension AppState {
    /// The name as stored: trimmed and at most 200 characters; nil when nothing is left.
    private static func folderName(from typed: String) -> String? {
        let name = String(typed.trimmingCharacters(in: .whitespaces).prefix(200))
        return name.isEmpty ? nil : name
    }

    /// The folder whose notes would go to the same directory as a folder named `name`, other than `id`.
    func folder(sharingDirectoryWith name: String, except id: UUID? = nil) -> Folder? {
        let key = NotesFolder.directoryKey(name)
        return folders.first { $0.id != id && NotesFolder.directoryKey($0.name) == key }
    }

    /// A name that exists already means that folder, as when the recording sheet's new-folder field names one.
    @discardableResult
    public func createFolder(name: String) -> Folder {
        let name = Self.folderName(from: name) ?? "New Folder"
        if let existing = folder(sharingDirectoryWith: name) {
            return existing
        }
        let f = Folder(id: UUID(), name: name, sortOrder: folders.count, createdAt: Date())
        guard persist({ try db.insertFolder(f) }) else { return f }
        notesFolder.createFolderDir(name)
        reload()
        return f
    }

    /// Cmd+Shift+N and the sidebar's +: like Finder, the folder is made at once, as "New Folder" or the next free
    /// "New Folder 2", and its name is ready to type.
    func newFolder() {
        var name = "New Folder"
        var number = 1
        while folder(sharingDirectoryWith: name) != nil {
            number += 1
            name = "New Folder \(number)"
        }
        let created = createFolder(name: name)
        if folders.contains(where: { $0.id == created.id }) {
            folderBeingRenamed = created.id
        }
    }

    /// nil (Esc), an empty name or the same name leave the folder as it is.
    func finishRenamingFolder(_ id: UUID, to name: String?) {
        folderBeingRenamed = nil
        guard let name = name.flatMap(Self.folderName), let folder = folders.first(where: { $0.id == id }), name != folder.name
        else { return }
        renameFolder(folder, to: name)
    }

    /// Refused, with the reason, when another folder has a name the notes folder would store as the same directory.
    func renameFolder(_ folder: Folder, to typed: String) {
        guard let name = Self.folderName(from: typed) else { return }
        if let other = self.folder(sharingDirectoryWith: name, except: folder.id) {
            errorMessage = "There is already a folder named \u{201C}\(other.name)\u{201D}. "
                + "Folder names must differ by more than capital letters or the characters / \\ : * ? \" < > |, "
                + "because each folder is also a folder on disk in the notes folder. Choose another name."
            return
        }
        let oldName = folder.name
        var updated = folder
        updated.name = name
        guard persist({ try db.updateFolder(updated) }) else { return }
        notesFolder.renameFolderDir(from: oldName, to: name, notes: transcriptions.filter { $0.folderId == folder.id })
        reload()
    }

    func deleteFolder(_ folder: Folder) {
        guard persist({ try db.deleteFolder(folder.id) }) else { return }
        notesFolder.deleteFolderDir(folder.name, notes: transcriptions.filter { $0.folderId == folder.id })
        if sidebarSelection == .folder(folder.id) {
            sidebarSelection = .all
        }
        reload()
    }
}
