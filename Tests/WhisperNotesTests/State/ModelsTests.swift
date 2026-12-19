import Foundation
import Testing
@testable import WhisperNotesLib

/// Swift Testing also exports a `Tag`; this module-wide alias makes `Tag` mean the app model in every test file.
typealias Tag = WhisperNotesLib.Tag

struct ModelsTests {

    // MARK: - Transcription

    @Test func transcriptionInequalityOnContent() {
        let id = UUID()
        let now = Date()
        let t1 = Transcription(
            id: id, title: "A", content: "x", folderId: nil,
            isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        var t2 = t1
        t2.content = "different"
        #expect(t1 != t2)
        t2.content = "x"
        #expect(t1 == t2)
    }

    @Test(arguments: [
        ("First line\nsecond line", "First line"),
        ("\n\n  Hello there  \nmore", "Hello there"),
        ("", ""),
        (" \n\t\n", ""),
    ])
    func previewIsTheFirstNonBlankLine(_ content: String, _ preview: String) {
        let note = Transcription(
            id: UUID(), title: "A", content: content, folderId: nil, isFavorite: false, duration: 0,
            audioFilename: nil, createdAt: Date(), updatedAt: Date(), tags: []
        )
        #expect(note.preview == preview)
    }

    @Test func previewOfAOneLineTranscriptIsCapped() {
        let note = Transcription(
            id: UUID(), title: "A", content: String(repeating: "parola ", count: 3000), folderId: nil,
            isFavorite: false, duration: 0, audioFilename: nil, createdAt: Date(), updatedAt: Date(), tags: []
        )
        #expect(note.preview.count <= Transcription.previewLength)
        #expect(note.preview.hasPrefix("parola parola"))
    }

    @Test func transcriptionInequalityOnTitle() {
        let id = UUID()
        let now = Date()
        let t1 = Transcription(
            id: id, title: "A", content: "", folderId: nil,
            isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        let t2 = Transcription(
            id: id, title: "B", content: "", folderId: nil,
            isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        #expect(t1 != t2)
    }

    @Test func transcriptionInequalityOnFavorite() {
        let id = UUID()
        let now = Date()
        let t1 = Transcription(
            id: id, title: "A", content: "", folderId: nil,
            isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        let t2 = Transcription(
            id: id, title: "A", content: "", folderId: nil,
            isFavorite: true, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        #expect(t1 != t2)
    }

    @Test func transcriptionInequalityOnFolder() {
        let id = UUID()
        let now = Date()
        let t1 = Transcription(
            id: id, title: "A", content: "", folderId: nil,
            isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        let t2 = Transcription(
            id: id, title: "A", content: "", folderId: UUID(),
            isFavorite: false, duration: 0, audioFilename: nil,
            createdAt: now, updatedAt: now, tags: []
        )
        #expect(t1 != t2)
    }

    // MARK: - Tag

    @Test func tagPresetColorsCount() {
        #expect(Tag.presetColors.count == 8)
    }

    @Test func tagPresetColorsAreValidHex() {
        for color in Tag.presetColors {
            #expect(color.hasPrefix("#"), "Color should start with #: \(color)")
            #expect(color.count == 7, "Color should be 7 chars: \(color)")
        }
    }

    // MARK: - SidebarSelection

    @Test func sidebarSelectionHashable() {
        let set: Set<SidebarSelection> = [.all, .favorites, .recent, .folder(UUID()), .tag(UUID())]
        #expect(set.count == 5)
    }

    @Test func sidebarSelectionEquality() {
        let id = UUID()
        #expect(SidebarSelection.folder(id) == SidebarSelection.folder(id))
        #expect(SidebarSelection.folder(id) != SidebarSelection.tag(id))
        #expect(SidebarSelection.all == SidebarSelection.all)
        #expect(SidebarSelection.all != SidebarSelection.favorites)
    }
}

struct TagColorNameTests {
    @Test func everyPresetHasAName() {
        #expect(Tag.presetColors.map(Tag.colorName) == ["Red", "Orange", "Yellow", "Green", "Blue", "Indigo", "Purple", "Gray"])
        #expect(Tag.colorName("#123456") == "#123456")
    }
}
