import Foundation
import Testing
@testable import WhisperNotesLib

/// What Settings says about the speech model, derived from the backend status and the setup run.
struct SpeechModelTests {

    // MARK: - State

    @Test func eachBackendStatusGivesOneState() {
        #expect(SpeechModelState(status: .ready, run: nil) == .ready)
        #expect(SpeechModelState(status: .notInstalled, run: nil) == .notInstalled)
        #expect(SpeechModelState(status: .outdated, run: nil) == .needsUpdate)
        #expect(SpeechModelState(status: .scriptMissing, run: nil) == .damaged)
        #expect(SpeechModelState(status: .settingUp, run: nil) == .installing(.preparing))
    }

    @Test func aRunningSetupIsInstallingWhateverTheFilesSay() {
        let run = SetupRun(lines: ["Resolved 48 packages in 1.2s"])
        #expect(SpeechModelState(status: .settingUp, run: run) == .installing(.installingComponents))
        #expect(SpeechModelState(status: .ready, run: run) == .installing(.installingComponents))
    }

    @Test func aFailedSetupShowsItsCauseUntilTheModelIsReady() {
        let failed = SetupRun(lines: ["uv not found: x"], exitCode: 1)
        #expect(SpeechModelState(status: .notInstalled, run: failed) == .failed(.needsUV))
        #expect(SpeechModelState(status: .outdated, run: failed) == .failed(.needsUV))
        #expect(SpeechModelState(status: .ready, run: failed) == .ready)
        #expect(SpeechModelState(status: .ready, run: SetupRun(lines: [], exitCode: 0)) == .ready)
    }

    // MARK: - Phase

    @Test(arguments: [
        ([], InstallPhase.preparing),
        (["Using CPython 3.12.8", "Creating virtual environment at: /x/venv"], .preparing),
        (["Resolved 48 packages in 3ms"], .installingComponents),
        (["Installed 48 packages in 2.1s"], .installingComponents),
        (["Resolved 48 packages", "Loading Cohere Transcribe 2. The first run downloads about 4 GB."], .downloadingModel),
        (["Loading Cohere Transcribe 2.", "Cohere backend ready: /x/venv/bin/python"], .finishing),
    ])
    func phaseFollowsTheSetupOutput(lines: [String], phase: InstallPhase) {
        #expect(InstallPhase(lines: lines) == phase)
    }

    @Test func theSetupScriptStillPrintsThePhaseMarkers() throws {
        let script = try #require(CohereBackend.live(environment: [:]).setupScriptURL)
        let text = try String(contentsOf: script, encoding: .utf8)
        #expect(text.contains("echo \"\(InstallPhase.modelMarker)"))
        #expect(text.contains("echo \"\(InstallPhase.doneMarker)"))
        #expect(text.contains("uv not found"))
    }

    // MARK: - Failure

    @Test(arguments: [
        (["uv not found. Install it with: brew install uv"], InstallFailure.needsUV),
        (["error: Failed to download `mlx==0.29.0`", "Caused by: dns error"], .offline),
        (["Model load failed: {\"error\": \"ConnectionError: Max retries exceeded\"}"], .offline),
        (["OSError: [Errno 28] No space left on device"], .diskFull),
        (["Traceback (most recent call last):", "ValueError: bad"], .other),
    ])
    func failureNamesTheLikelyCause(lines: [String], failure: InstallFailure) {
        #expect(InstallFailure(lines: lines) == failure)
    }

    // MARK: - Facts

    @Test func theBackendLoadsTheModelTheAppNames() throws {
        let script = try CohereBackend.live(environment: [:]).scriptURL
        let text = try String(contentsOf: script, encoding: .utf8)
        #expect(text.contains("DEFAULT_MODEL_ID = \"\(SpeechModel.id)\""))
    }

    @Test func theModelSpeaksTheFourteenSupportedLanguages() {
        #expect(SpeechModel.languages.count == 14)
        #expect(!SpeechModel.languages.contains { $0.code == "auto" })
    }

    @Test func theCacheFollowsHuggingFaceLookupOrder() {
        let home = URL(fileURLWithPath: "/Users/me")
        let folder = "models--CohereLabs--cohere-transcribe-2.0"
        #expect(SpeechModel.cacheDirectory(environment: [:], home: home).path == "/Users/me/.cache/huggingface/hub/\(folder)")
        #expect(SpeechModel.cacheDirectory(environment: ["HF_HOME": "/h"], home: home).path == "/h/hub/\(folder)")
        let both = ["HF_HOME": "/h", "HF_HUB_CACHE": "/c"]
        #expect(SpeechModel.cacheDirectory(environment: both, home: home).path == "/c/\(folder)")
    }

    @Test func diskSizeCountsFilesNotTheirLinks() throws {
        let temp = try TemporaryDirectory()
        #expect(SpeechModel.diskSize(of: temp.url.appendingPathComponent("missing")) == nil)
        let blobs = temp.url.appendingPathComponent("blobs")
        let snapshots = temp.url.appendingPathComponent("snapshots")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: blobs.appendingPathComponent("weights"))
        try FileManager.default.createSymbolicLink(
            at: snapshots.appendingPathComponent("model.safetensors"), withDestinationURL: blobs.appendingPathComponent("weights")
        )

        let size = try #require(SpeechModel.diskSize(of: temp.url))
        #expect(size >= 100_000 && size < 200_000)
    }
}
