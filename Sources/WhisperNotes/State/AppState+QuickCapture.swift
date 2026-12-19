public extension AppState {
    /// Registers the global shortcut; the app calls it once at launch.
    func activateQuickCapture() {
        quickCapture.activateHotKey()
    }

    /// The Record button and Cmd+N: one click starts the take and the sheet opens on it to name it. Nothing happens
    /// while the sheet cannot appear; the global shortcut still records without one.
    func startNewRecording() {
        guard canShowRecordingSheet else { return }
        quickCapture.record()
        showRecording = true
    }

    /// The main window shows one sheet or alert at a time: first launch, Transcribe, a delete confirmation or an error.
    internal var canShowRecordingSheet: Bool {
        hasCompletedSetup && transcriptionRequestNoteId == nil && notesToDelete == nil && folderToDelete == nil
            && tagToDelete == nil && errorMessage == nil
    }
}
