import Foundation
import Testing
@testable import WhisperNotesLib

/// Note first, text later: recordings become notes at once and are transcribed in the background.
@MainActor
final class AppStateTranscriptionTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()
    let appState: AppState

    init() throws {
        temp = try TemporaryDirectory()
        appState = try Self.makeAppState(in: temp, workers: workers, stamp: .matching)
    }

    static func makeAppState(in temp: TemporaryDirectory, workers: FakeWorkers, stamp: TestBackend.Stamp) throws -> AppState {
        try AppState(
            db: Database(path: temp.path("notes.db")),
            notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("Notes")),
            backend: TestBackend.make(in: temp.url.appendingPathComponent("backend"), stamp: stamp),
            engine: TranscriptionEngine(launcher: workers.launcher, audioDuration: { _ in 0 })
        )
    }

    private func makeRecording(in directory: URL? = nil) throws -> Recording {
        let folder = directory ?? appState.db.audioDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        try Data("RIFF".utf8).write(to: url)
        return Recording(url: url, duration: 4)
    }

    private func note(_ id: UUID?) -> Transcription? {
        appState.transcriptions.first { $0.id == id }
    }

    // MARK: - Note first

    @Test func stopCreatesTheNoteAtOnceThenFillsItsText() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        appState.showRecording = true
        let recording = try makeRecording()

        appState.saveRecording(recording, title: "Memo", folderId: nil, language: nil)

        let id = try #require(appState.selectedTranscriptionId)
        #expect(note(id)?.content == "")
        #expect(note(id)?.audioFilename == recording.url.lastPathComponent)
        #expect(note(id)?.duration == 4)
        #expect(!appState.showRecording)
        #expect(appState.transcriptionStates[id] == .transcribing(progress: nil))

        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
        try #require(workers.launched.first).answer(held[0], text: "ciao")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.content == "ciao")
        #expect(appState.draftContent == "ciao")
    }

    @Test func aRecordingOutsideTheAudioFolderIsMovedIntoIt() throws {
        let recording = try makeRecording(in: temp.url.appendingPathComponent("elsewhere"))

        appState.saveRecording(recording, title: "Memo", folderId: nil, language: nil)

        let stored = appState.db.audioDirectory.appendingPathComponent(recording.url.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: stored.path))
        #expect(!FileManager.default.fileExists(atPath: recording.url.path))
    }

    @Test func recordingsInARowQueueAndEachGetsItsOwnText() async throws {
        let recordings = try (0 ..< 3).map { _ in try makeRecording() }

        for (index, recording) in recordings.enumerated() {
            appState.saveRecording(recording, title: "Memo \(index)", folderId: nil, language: "en")
        }
        await eventually { appState.transcriptionStates.isEmpty }

        for recording in recordings {
            let saved = appState.transcriptions.first { $0.audioFilename == recording.url.lastPathComponent }
            #expect(saved?.content == "text of \(recording.url.path)")
        }
        #expect(workers.launched.count == 1)
        #expect(workers.requests.map(\.language) == ["en", "en", "en"])
    }

    @Test func aTitleEditedDuringTranscriptionIsKeptAndTheTextStillArrives() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)

        appState.draftTitle = "Renamed"
        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
        try #require(workers.launched.first).answer(held[0], text: "testo")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.title == "Renamed")
        #expect(note(id)?.content == "testo")
        #expect(appState.draftContent == "testo")
        #expect(!appState.hasUnsavedDraft)
    }

    @Test func longAudioShowsItsProgressUntilTheTextArrives() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        try appState.saveRecording(makeRecording(), title: "Meeting", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { held.count == 1 }
        let worker = try #require(workers.launched.first)
        try #require(!held.isEmpty)

        worker.progress(held[0], done: 4, total: 10)
        await eventually { appState.transcriptionStates[id] == .transcribing(progress: 0.4) }
        #expect(TranscriptionStatusBanner.transcribingText(0.4) == "Transcribing… 40%")
        #expect(TranscriptionStatusBanner.transcribingText(nil) == "Transcribing…")
        #expect(appState.isAwaitingText(id))

        worker.answer(held[0], text: "verbale")
        await eventually { appState.transcriptionStates[id] == nil }
        #expect(note(id)?.content == "verbale")
    }

    // MARK: - Failure, retry and re-transcribe

    @Test func aFailureMarksTheNoteAndARetryFillsIt() async throws {
        workers.respond = { worker, request in worker.fail(request, error: "Model load failed") }
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id]?.isTranscribing != true }
        #expect(appState.transcriptionStates[id] == .failed("Model load failed"))

        workers.respond = { worker, request in worker.answer(request, text: "retry ok") }
        appState.transcribe(noteId: id, language: "fr")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.content == "retry ok")
        #expect(workers.requests.last?.language == "fr")
    }

    // MARK: - Title from the first words

    @Test func aRecordingLeftUntitledIsTitledFromItsFirstWordsAndItsFolderFollows() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        try appState.saveRecording(makeRecording(), title: nil, folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        let dated = try #require(note(id))
        #expect(dated.title.hasPrefix("Recording "))
        #expect(dated.hasAutomaticTitle)
        let datedFolder = appState.markdownURL(of: dated).deletingLastPathComponent()

        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
        try #require(workers.launched.first).answer(held[0], text: "Comprare il latte. Poi chiamare Marco.")
        await eventually { appState.transcriptionStates[id] == nil }

        let titled = try #require(note(id))
        #expect(titled.title == "Comprare il latte")
        #expect(titled.hasAutomaticTitle)
        #expect(appState.draftTitle == "Comprare il latte")
        #expect(FileManager.default.fileExists(atPath: appState.markdownURL(of: titled).path))
        #expect(!FileManager.default.fileExists(atPath: datedFolder.path))
    }

    @Test func aTypedTitleIsNeverReplaced() async throws {
        try appState.saveRecording(makeRecording(), title: "Recording 2026-12-18 15:30", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.title == "Recording 2026-12-18 15:30")
        #expect(note(id)?.hasAutomaticTitle == false)
    }

    @Test func aTitleTheUserEditsBeforeTheTextArrivesIsKept() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        try appState.saveRecording(makeRecording(), title: nil, folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)

        appState.draftTitle = "Spesa"
        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
        try #require(workers.launched.first).answer(held[0], text: "Comprare il latte.")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.title == "Spesa")
        #expect(note(id)?.hasAutomaticTitle == false)
        #expect(note(id)?.content == "Comprare il latte.")
    }

    @Test func anAutomaticTitleFollowsTheTextWhenTranscribedAgain() async throws {
        workers.respond = { worker, request in worker.answer(request, text: "Prima versione.") }
        try appState.saveRecording(makeRecording(), title: nil, folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { note(id)?.title == "Prima versione" }

        workers.respond = { worker, request in worker.answer(request, text: "Seconda versione.") }
        appState.transcribe(noteId: id, language: "it")
        await eventually { note(id)?.title == "Seconda versione" }
    }

    @Test func withoutSpeechTheDatedTitleStays() async throws {
        workers.respond = { worker, request in worker.answer(request, text: "") }
        try appState.saveRecording(makeRecording(), title: nil, folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id]?.isTranscribing != true }

        #expect(note(id)?.title.hasPrefix("Recording ") == true)
    }

    // MARK: - The note's language

    @Test func aRecordingRemembersItsLanguageForRetry() async throws {
        workers.respond = { worker, request in worker.fail(request, error: "Model load failed") }
        try appState.saveRecording(makeRecording(), title: "Call", folderId: nil, language: "en")
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id]?.isTranscribing != true }

        #expect(note(id)?.language == "en")
        #expect(try appState.transcriptionLanguage(of: #require(note(id))) == "en")
    }

    @Test func aRecordingWithoutAChoiceKeepsTheAppLanguageOfThatMoment() throws {
        appState.language = "de"
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)

        appState.language = "it"

        #expect(note(id)?.language == "de")
        #expect(try appState.transcriptionLanguage(of: #require(note(id))) == "de")
    }

    @Test func transcribingInAnotherLanguageMakesItTheNotesLanguage() async throws {
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: "it")
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id] == nil }

        appState.transcribe(noteId: id, language: "es")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.language == "es")
        #expect(workers.requests.last?.language == "es")
    }

    @Test func aNoteFromBeforeLanguagesWereKeptUsesTheAppLanguage() throws {
        let recording = try makeRecording()
        let id = try #require(appState.createTranscription(
            title: "Old", content: "", folderId: nil, duration: 4, audioFilename: recording.url.lastPathComponent
        ))
        appState.language = "nl"

        #expect(try appState.transcriptionLanguage(of: #require(note(id))) == "nl")
    }

    @Test func silenceLeavesTheNoteEmptyAndSaysSo() async throws {
        workers.respond = { worker, request in worker.answer(request, text: "") }
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)

        await eventually { appState.transcriptionStates[id]?.isTranscribing != true }

        #expect(appState.transcriptionStates[id] == .failed(AppState.noSpeechMessage))
        #expect(note(id)?.content == "")
    }

    @Test func transcribingAgainReplacesTheText() async throws {
        let recording = try makeRecording()
        let id = try #require(appState.createTranscription(
            title: "Old", content: "old text", folderId: nil, duration: 4, audioFilename: recording.url.lastPathComponent
        ))
        workers.respond = { worker, request in worker.answer(request, text: "new text") }

        appState.transcribe(noteId: id, language: "en")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.content == "new text")
        #expect(workers.requests.last?.language == "en")
    }

    @Test func theVocabularyCorrectsEveryTranscript() async throws {
        appState.addVocabularyEntry(heard: "avs", written: "AWS")
        workers.respond = { worker, request in worker.answer(request, text: "deploy su avs") }
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)
        await eventually { appState.transcriptionStates[id] == nil }
        #expect(note(id)?.content == "deploy su AWS")

        appState.addVocabularyEntry(heard: "deploy", written: "rilascio")
        appState.transcribe(noteId: id, language: "it")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(note(id)?.content == "rilascio su AWS")
    }

    @Test func aResultForADeletedNoteIsDropped() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)
        let id = try #require(appState.selectedTranscriptionId)

        try appState.deleteTranscription(#require(note(id)))
        await eventually { held.count == 1 }
        try #require(!held.isEmpty)
        try #require(workers.launched.first).answer(held[0], text: "orphan")
        await eventually { appState.transcriptionStates[id] == nil }

        #expect(appState.transcriptions.isEmpty)
    }

    @Test func theTranscriptStyleIsSentToTheWorker() async throws {
        appState.transcriptStyle = .verbatim
        try appState.saveRecording(makeRecording(), title: "Memo", folderId: nil, language: nil)

        await eventually { appState.transcriptionStates.isEmpty }

        #expect(workers.requests.first?.verbatim == true)
    }

    // MARK: - Backend not ready

    @Test func withoutABackendTheRecordingIsKeptAndTheNoteSaysWhy() throws {
        let notReady = try TemporaryDirectory()
        let state = try Self.makeAppState(in: notReady, workers: workers, stamp: .stale)
        let folder = state.db.audioDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("take.wav")
        try Data("RIFF".utf8).write(to: url)

        state.saveRecording(Recording(url: url, duration: 2), title: "Memo", folderId: nil, language: nil)

        let id = try #require(state.selectedTranscriptionId)
        #expect(state.transcriptions.first?.audioFilename == "take.wav")
        #expect(state.transcriptionStates[id] == .failed(BackendStatus.outdated.message))
        #expect(workers.launched.isEmpty)
    }

    @Test func setupStopsTheWorkerAndNoTranscriptionRunsUntilItEnds() async throws {
        var held: [FakeRequest] = []
        workers.respond = { _, request in held.append(request) }
        try appState.saveRecording(makeRecording(), title: "First", folderId: nil, language: nil)
        let first = try #require(appState.selectedTranscriptionId)
        try appState.saveRecording(makeRecording(), title: "Queued", folderId: nil, language: nil)
        let queued = try #require(appState.selectedTranscriptionId)
        await eventually { held.count == 1 }
        // The stub setup runs until the test creates `go`, then stamps the venv as the real script does.
        let go = temp.url.appendingPathComponent("go")
        let stamp = try TestBackend.shasum(#require(appState.backend.requirementsURL))
        let script = temp.url.appendingPathComponent("setup.sh")
        try """
        while [ ! -e '\(go.path)' ]; do sleep 0.02; done
        echo \(stamp) > '\(appState.backend.stampURL.path)'
        """.write(to: script, atomically: true, encoding: .utf8)
        appState.backend.setupScriptURL = script

        appState.runBackendSetup(uvPath: "/opt/uv-test/uv")
        await eventually { appState.transcriptionStates.values.allSatisfy { !$0.isTranscribing } }
        appState.refreshBackendStatus()
        try appState.saveRecording(makeRecording(), title: "During setup", folderId: nil, language: nil)
        let during = try #require(appState.selectedTranscriptionId)

        #expect(workers.launched.first?.isTerminated == true)
        #expect(workers.launched.count == 1)
        #expect(appState.transcriptionStates[first]?.isTranscribing != true)
        #expect(appState.transcriptionStates[queued]?.isTranscribing != true)
        #expect(appState.backendStatus == .settingUp)
        #expect(appState.transcriptionStates[during] == .failed(BackendStatus.settingUp.message))

        FileManager.default.createFile(atPath: go.path, contents: nil)
        await eventually { appState.setupRun?.isRunning == false }
        #expect(appState.backendStatus == .ready)
    }

    @Test func openingTheRecordingSheetPreparesAReadyBackend() async {
        appState.recordingSheetOpened()

        await eventually { workers.requests.count == 1 }

        #expect(workers.requests.map(\.op) == ["load"])
        #expect(FileManager.default.fileExists(atPath: appState.db.audioDirectory.path))
    }
}

/// Settings and setup that live next to the transcription flow.
@MainActor
final class AppStateBackendTests {
    let temp: TemporaryDirectory
    let workers = FakeWorkers()

    init() throws {
        temp = try TemporaryDirectory()
    }

    @Test func transcriptStyleDefaultsToCleanAndPersists() throws {
        let defaults = try temp.defaults()
        let state = AppState(
            db: Database(path: temp.path("notes.db")),
            notesFolder: NotesFolder(baseURL: temp.url.appendingPathComponent("Notes")),
            defaults: defaults
        )
        #expect(state.transcriptStyle == .clean)

        state.transcriptStyle = .verbatim

        #expect(defaults.string(forKey: "transcriptStyle") == "verbatim")
    }

    @Test func setupRunsTheScriptWithLiveOutputAndRefreshesTheStatus() async throws {
        let state = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .none)
        #expect(state.backendStatus == .outdated)
        let requirements = try #require(state.backend.requirementsURL)
        let stamp = try TestBackend.shasum(requirements)
        state.backend.setupScriptURL = try writeScript("""
        echo "Resolved 12 packages"
        echo "$PATH" >&2
        echo \(stamp) > '\(state.backend.stampURL.path)'
        """)

        state.runBackendSetup(uvPath: "/opt/uv-test/uv")
        #expect(state.setupRun?.isRunning == true)
        await eventually { state.setupRun?.isRunning == false }

        #expect(state.setupRun?.succeeded == true)
        #expect(state.setupRun?.lines.contains("Resolved 12 packages") == true)
        #expect(state.setupRun?.lines.contains { $0.hasPrefix("/opt/uv-test:") } == true)
        #expect(state.backendStatus == .ready)
    }

    @Test func aFailedSetupSaysSoAndKeepsTheStatus() async throws {
        let state = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .none)
        state.backend.setupScriptURL = try writeScript("echo 'uv: no network' >&2; exit 1")

        state.runBackendSetup(uvPath: "/opt/uv-test/uv")
        await eventually { state.setupRun?.isRunning == false }

        #expect(state.setupRun?.succeeded == false)
        #expect(state.setupRun?.lines == ["uv: no network"])
        #expect(state.backendStatus == .outdated)
    }

    @Test func setupWithoutUvExplainsHowToInstallIt() throws {
        let state = try AppStateTranscriptionTests.makeAppState(in: temp, workers: workers, stamp: .none)

        state.runBackendSetup(uvPath: nil)

        #expect(state.setupRun?.succeeded == false)
        #expect(state.setupRun?.lines.first?.contains(InstallFailure.uvInstallCommand) == true)
        #expect(state.speechModelState == .failed(.needsUV))
    }

    private func writeScript(_ body: String) throws -> URL {
        let url = temp.url.appendingPathComponent("setup-\(UUID().uuidString).sh")
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
