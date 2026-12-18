import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @State private var newFolderName = ""
    @State private var isAddingFolder = false
    @State private var newTagName = ""
    @State private var newTagColor = Tag.presetColors[4]
    @State private var isAddingTag = false
    @State private var renamingFolder: Folder?
    @State private var renameText = ""
    @State private var isFoldersSectionExpanded = true
    @State private var isTagsSectionExpanded = true

    var body: some View {
        List(selection: $state.sidebarSelection) {
            Section("Library") {
                sidebarRow("All Notes", icon: "tray.full", count: state.transcriptions.count)
                    .tag(SidebarSelection.all)
                sidebarRow("Favorites", icon: "star", count: state.transcriptions.filter(\.isFavorite).count)
                    .tag(SidebarSelection.favorites)
                sidebarRow("Recent", icon: "clock", count: recentCount)
                    .tag(SidebarSelection.recent)
                sidebarRow("Uncategorized", icon: "tray", count: state.transcriptions.filter { $0.folderId == nil }.count)
                    .tag(SidebarSelection.folder(SidebarSelection.uncategorizedFolderID))
                    .dropDestination(for: String.self) { items, _ in
                        state.handleDrop(uuidStrings: items, targetFolderId: nil)
                    }
            }

            // Folders
            Section(isExpanded: $isFoldersSectionExpanded) {
                ForEach(state.folders) { folder in
                    if renamingFolder?.id == folder.id {
                        TextField("Folder name", text: $renameText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                if !renameText.isEmpty {
                                    state.renameFolder(folder, to: renameText)
                                }
                                renamingFolder = nil
                            }
                    } else {
                        sidebarRow(folder.name, icon: "folder", count: folder.transcriptionCount)
                            .tag(SidebarSelection.folder(folder.id))
                            .dropDestination(for: String.self) { items, _ in
                                state.handleDrop(uuidStrings: items, targetFolderId: folder.id)
                            }
                            .contextMenu {
                                Button("Rename") {
                                    renameText = folder.name
                                    renamingFolder = folder
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    state.confirmDeleteFolder(folder)
                                }
                            }
                    }
                }

                if isAddingFolder {
                    TextField("Folder name", text: $newFolderName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if !newFolderName.isEmpty {
                                state.createFolder(name: newFolderName)
                                isFoldersSectionExpanded = true
                            }
                            newFolderName = ""
                            isAddingFolder = false
                        }
                }
            } header: {
                HStack {
                    Text("Folders")
                    Spacer()
                    Button {
                        isAddingFolder = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("New Folder")
                    .accessibilityLabel("New folder")
                }
            }

            // Tags
            Section(isExpanded: $isTagsSectionExpanded) {
                ForEach(state.tags) { tag in
                    Label {
                        Text(tag.name)
                    } icon: {
                        // The tag's color is its meaning, so it is kept; every other icon follows the accent color.
                        Image(systemName: "tag.fill")
                            .foregroundStyle(Color(hex: tag.color))
                    }
                    .badge(tagCount(tag.id))
                    .tag(SidebarSelection.tag(tag.id))
                    .contextMenu {
                        Button("Delete", role: .destructive) {
                            state.deleteTag(tag)
                        }
                    }
                }

                if isAddingTag {
                    HStack(spacing: 6) {
                        TextField("Tag name", text: $newTagName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                if !newTagName.isEmpty {
                                    state.createTag(name: newTagName, color: newTagColor)
                                    isTagsSectionExpanded = true
                                }
                                newTagName = ""
                                isAddingTag = false
                            }

                        Menu {
                            ForEach(Tag.presetColors, id: \.self) { color in
                                Button {
                                    newTagColor = color
                                } label: {
                                    Label(
                                        color == newTagColor ? "Selected" : "",
                                        systemImage: color == newTagColor ? "checkmark.circle.fill" : "circle.fill"
                                    )
                                }
                                .tint(Color(hex: color))
                            }
                        } label: {
                            Circle()
                                .fill(Color(hex: newTagColor))
                                .frame(width: 14, height: 14)
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 24)
                        .accessibilityLabel("Tag color")
                        .accessibilityHint("Choose a color for the new tag")
                    }
                }
            } header: {
                HStack {
                    Text("Tags")
                    Spacer()
                    Button {
                        newTagColor = Tag.presetColors.randomElement() ?? Tag.presetColors[4]
                        isAddingTag = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("New Tag")
                    .accessibilityLabel("New tag")
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(_ title: String, icon: String, count: Int) -> some View {
        Label(title, systemImage: icon)
            .badge(count)
    }

    private var recentCount: Int {
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        return state.transcriptions.filter { $0.createdAt >= cutoff }.count
    }

    private func tagCount(_ tagId: UUID) -> Int {
        state.transcriptions.filter { t in t.tags.contains { $0.id == tagId } }.count
    }
}
