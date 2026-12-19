/// The launch work after the first load of the notes, shared by the app and by the launch benchmark.
extension AppState {
    func finishLaunch() {
        Signposts.interval("Finish launch") {
            prepareSearchIndex()
            prepareNotesFolder()
            recoverInterruptedRecordings()
        }
    }
}
