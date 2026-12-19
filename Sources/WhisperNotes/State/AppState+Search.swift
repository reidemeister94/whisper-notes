import Foundation

/// The notes the list shows: the sidebar's selection, narrowed and ordered by the search.
extension AppState {
    /// The search in the toolbar, nil when the field is blank.
    var search: NoteSearch? {
        NoteSearch(searchText)
    }

    /// Without a search, newest first; with one, title matches first, then tag matches, then text matches.
    var filteredTranscriptions: [Transcription] {
        guard let search else { return transcriptions.filter(matchesSidebar) }
        return searchIndex.results(of: search, in: transcriptions, where: matchesSidebar)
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
}
