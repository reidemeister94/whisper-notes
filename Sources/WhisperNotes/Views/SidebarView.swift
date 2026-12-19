import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @State private var newTagColor = Tag.presetColors[4]
    @State private var isAddingTag = false
    @State private var tagBeingRenamed: UUID?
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
                    if state.folderBeingRenamed == folder.id {
                        InlineNameField("Folder name", text: folder.name) { name in
                            state.finishRenamingFolder(folder.id, to: name)
                        }
                    } else {
                        sidebarRow(folder.name, icon: "folder", count: folder.transcriptionCount)
                            .tag(SidebarSelection.folder(folder.id))
                            .dropDestination(for: String.self) { items, _ in
                                state.handleDrop(uuidStrings: items, targetFolderId: folder.id)
                            }
                            .contextMenu {
                                Button("Rename") {
                                    state.folderBeingRenamed = folder.id
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    state.confirmDeleteFolder(folder)
                                }
                            }
                    }
                }
            } header: {
                HStack {
                    Text("Folders")
                    Spacer()
                    Button {
                        state.newFolder()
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
                    if tagBeingRenamed == tag.id {
                        InlineNameField("Tag name", text: tag.name) { name in
                            tagBeingRenamed = nil
                            state.finishRenamingTag(tag.id, to: name)
                        }
                    } else {
                        tagRow(tag)
                    }
                }

                if isAddingTag {
                    HStack(spacing: 6) {
                        // Not saved on focus loss: choosing the color next to it takes the focus.
                        InlineNameField("Tag name", savesOnFocusLoss: false) { name in
                            let name = name?.trimmingCharacters(in: .whitespaces) ?? ""
                            if !name.isEmpty {
                                state.createTag(name: name, color: newTagColor)
                            }
                            isAddingTag = false
                        }

                        Menu {
                            TagColorChoices(selected: newTagColor) { newTagColor = $0 }
                        } label: {
                            Circle()
                                .fill(Color(hex: newTagColor))
                                .frame(width: 14, height: 14)
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 24)
                        .accessibilityLabel("Tag color")
                        .accessibilityValue(Tag.colorName(newTagColor))
                        .accessibilityHint("Choose a color for the new tag")
                    }
                }
            } header: {
                HStack {
                    Text("Tags")
                    Spacer()
                    Button {
                        newTagColor = Tag.presetColors.randomElement() ?? Tag.presetColors[4]
                        isTagsSectionExpanded = true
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
        // Cmd+Shift+N names its folder here, also when the section was collapsed.
        .onChange(of: state.folderBeingRenamed) { _, id in
            if id != nil {
                isFoldersSectionExpanded = true
            }
        }
    }

    private func tagRow(_ tag: Tag) -> some View {
        Label {
            Text(tag.name)
        } icon: {
            // The tag's color is its meaning, so it is kept; every other icon follows the accent color.
            Image(systemName: "tag.fill")
                .foregroundStyle(Color(hex: tag.color))
        }
        .badge(state.noteCount(withTag: tag.id))
        .tag(SidebarSelection.tag(tag.id))
        .contextMenu {
            Button("Rename") {
                tagBeingRenamed = tag.id
            }
            Menu("Color") {
                TagColorChoices(selected: tag.color) { state.recolorTag(tag, to: $0) }
            }
            Divider()
            Button("Delete\u{2026}", role: .destructive) {
                state.confirmDeleteTag(tag)
            }
        }
    }

    private func sidebarRow(_ title: String, icon: String, count: Int) -> some View {
        Label(title, systemImage: icon)
            .badge(count)
    }

    private var recentCount: Int {
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        return state.transcriptions.filter { $0.createdAt >= cutoff }.count
    }
}

/// The preset colors as menu items, the current one checked; the name is what VoiceOver reads, the swatch the icon.
struct TagColorChoices: View {
    let selected: String
    let choose: (String) -> Void

    var body: some View {
        ForEach(Tag.presetColors, id: \.self) { color in
            Button {
                choose(color)
            } label: {
                Label(Tag.colorName(color), systemImage: color == selected ? "checkmark.circle.fill" : "circle.fill")
            }
            .tint(Color(hex: color))
        }
    }
}
