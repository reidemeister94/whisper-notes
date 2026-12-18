public extension AppState {
    /// Registers the global shortcut; the app calls it once at launch.
    func activateQuickCapture() {
        quickCapture.activateHotKey()
    }

    /// The Record button and Cmd+N: one click starts the take and the sheet opens on it to name it.
    func startNewRecording() {
        quickCapture.record()
        showRecording = true
    }
}
