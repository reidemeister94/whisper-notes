import Foundation
import SwiftUI

extension AppState {

    // MARK: - Recording + Transcription

    func recordAndTranscribe(title: String, folderId: UUID?, audioURL: URL, duration: TimeInterval, languageOverride: String? = nil) {
        isTranscribing = true

        guard let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            errorMessage = "Cannot access Application Support directory."
            isTranscribing = false
            return
        }
        let audioDir = supportDir.appendingPathComponent("WhisperNotes/Audio", isDirectory: true)
        var audioFilename: String?
        do {
            try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
            let filename = "\(UUID().uuidString).wav"
            let permanentURL = audioDir.appendingPathComponent(filename)
            try FileManager.default.copyItem(at: audioURL, to: permanentURL)
            audioFilename = filename
        } catch {
            print("Audio file storage error: \(error)")
        }

        var service = CohereService()
        service.language = languageOverride ?? language

        Task {
            do {
                let text = try await service.transcribe(audioURL: audioURL)
                createTranscription(
                    title: title, content: text, folderId: folderId,
                    duration: duration, audioFilename: audioFilename
                )
            } catch {
                print("Cohere transcription error: \(error)")
                errorMessage = "Cohere transcription failed: \(error.localizedDescription). "
                    + "A note was created with the audio file — you can retry transcription later."
                createTranscription(
                    title: title, content: "",
                    folderId: folderId, duration: duration, audioFilename: audioFilename
                )
            }
            isTranscribing = false
            showRecording = false
        }
    }
}
