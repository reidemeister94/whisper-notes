import Foundation

/// Naming a folder in the sidebar, for a new folder and for Rename.
extension AppState {
    /// Cmd+Shift+N and the sidebar's +: like Finder, the folder is made at once and its name is ready to type.
    func newFolder() {
        let folder = createFolder(name: "New Folder")
        if folders.contains(where: { $0.id == folder.id }) {
            folderBeingRenamed = folder.id
        }
    }

    /// nil (Esc), an empty name or the same name leave the folder as it is.
    func finishRenamingFolder(_ id: UUID, to name: String?) {
        folderBeingRenamed = nil
        let name = name?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !name.isEmpty, let folder = folders.first(where: { $0.id == id }), name != folder.name else { return }
        renameFolder(folder, to: name)
    }
}
