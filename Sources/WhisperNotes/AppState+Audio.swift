import Foundation

extension AppState {
    /// Where the note's recording is stored, or nil for a note without audio.
    func audioURL(for note: Transcription) -> URL? {
        note.audioFilename.map { db.audioDirectory.appendingPathComponent($0) }
    }
}
