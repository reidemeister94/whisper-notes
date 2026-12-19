import Foundation

/// The notes the list shows: the sidebar's selection, narrowed and ordered by the search.
extension AppState {
    /// The search in the toolbar, nil when the field is blank.
    var search: NoteSearch? {
        NoteSearch(searchText)
    }

    /// Without a search, newest first; with one, title matches first, then tag matches, then text matches.
    var filteredTranscriptions: [Transcription] {
        noteFilter.notes(in: transcriptions, sidebar: sidebarSelection, search: searchText) {
            if let search {
                return searchIndex.results(of: search, in: transcriptions, where: matchesSidebar)
            }
            // All Notes is the notes themselves, without a copy.
            return sidebarSelection == .all || sidebarSelection == nil ? transcriptions : transcriptions.filter(matchesSidebar)
        }
    }

    /// Called once at launch: folding 20,000 notes takes about 160 ms, which the first key would otherwise wait for.
    func prepareSearchIndex() {
        Task { [searchIndex, transcriptions] in
            await searchIndex.prepare(transcriptions)
        }
    }

    func matchesSidebar(_ t: Transcription) -> Bool {
        switch sidebarSelection {
        case .all, nil:
            true
        case .favorites:
            t.isFavorite
        case .recent:
            t.createdAt >= Date().addingTimeInterval(-7 * 86400)
        case let .folder(id):
            t.folderId == (id == SidebarSelection.uncategorizedFolderID ? nil : id)
        case let .tag(id):
            t.tags.contains { $0.id == id }
        }
    }

    /// Selects a note just made and makes the list show it, so the selection never holds a note the list hides:
    /// its folder when it has one, else All Notes when the sidebar hides it, and no search when the search hides it.
    func showNewNote(_ id: UUID) {
        guard let note = transcriptions.first(where: { $0.id == id }) else { return }
        if let folderId = note.folderId {
            sidebarSelection = .folder(folderId)
        } else if !matchesSidebar(note) {
            sidebarSelection = .all
        }
        if let search, search.rank(of: SearchableNote(note)) == nil {
            searchText = ""
        }
        selectedNoteIds = [id]
    }

    /// What the list shows and which notes are selected, so a quick capture can put both back after its note.
    struct ListPosition {
        let sidebar: SidebarSelection?
        let searchText: String
        let selection: Set<UUID>
    }

    var listPosition: ListPosition {
        get { ListPosition(sidebar: sidebarSelection, searchText: searchText, selection: selectedNoteIds) }
        set {
            sidebarSelection = newValue.sidebar
            searchText = newValue.searchText
            selectedNoteIds = newValue.selection
        }
    }
}
