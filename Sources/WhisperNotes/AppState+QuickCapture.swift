public extension AppState {
    /// Registers the global shortcut; the app calls it once at launch.
    func activateQuickCapture() {
        quickCapture.activateHotKey()
    }
}
