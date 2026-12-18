import Foundation
import Testing
@testable import WhisperNotesLib

/// Paths, setup command and the readiness check, on a backend laid out in a temp folder.
final class CohereBackendTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cohere-backend-\(UUID().uuidString)")

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func liveBackendUsesTheAppVenvAndTheBundledScripts() {
        let backend = CohereBackend.live(environment: [:])

        #expect(backend.pythonPath.hasSuffix("WhisperNotes/CohereBackend/venv/bin/python"))
        #expect(backend.scriptURL.path.hasSuffix("CohereBackend/cohere_transcribe.py"))
        #expect(backend.setupScriptURL?.lastPathComponent == "setup_cohere_backend.sh")
        #expect(backend.requirementsURL?.lastPathComponent == "requirements.txt")
        #expect(backend.workerLogURL.path.hasSuffix("WhisperNotes/CohereBackend/worker.log"))
    }

    @Test func pythonEnvironmentOverride() {
        let backend = CohereBackend.live(environment: ["WHISPER_NOTES_COHERE_PYTHON": "/custom/venv/bin/python"])

        #expect(backend.pythonPath == "/custom/venv/bin/python")
        #expect(backend.stampURL.path == "/custom/venv/requirements.sha256")
    }

    @Test func setupCommandRunsTheBundledSetupScript() {
        let command = CohereBackend.live(environment: [:]).setupCommand

        #expect(command.hasPrefix("bash '"))
        #expect(command.contains("setup_cohere_backend.sh"))
    }

    @Test func readyWhenScriptVenvAndStampMatch() throws {
        let backend = try makeBackend(stamp: .matching)
        #expect(backend.status() == .ready)
    }

    @Test func outdatedWhenTheStampIsMissing() throws {
        let backend = try makeBackend(stamp: .none)
        #expect(backend.status() == .outdated)
    }

    @Test func outdatedWhenTheStampIsFromOtherRequirements() throws {
        let backend = try makeBackend(stamp: .stale)
        #expect(backend.status() == .outdated)
    }

    @Test func notInstalledWithoutTheVenvPython() throws {
        var backend = try makeBackend(stamp: .matching)
        backend.pythonPath = root.appendingPathComponent("missing/bin/python").path
        #expect(backend.status() == .notInstalled)
    }

    @Test func scriptMissingComesFirst() throws {
        var backend = try makeBackend(stamp: .matching)
        backend.scriptURL = root.appendingPathComponent("nope.py")
        #expect(backend.status() == .scriptMissing)
    }

    @Test func uvIsFoundInTheFirstKnownInstallFolder() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let installed: Set = ["/Users/someone/.local/bin/uv", "/Users/someone/.cargo/bin/uv"]

        let uv = CohereBackend.uvPath(home: home) { installed.contains($0) }

        #expect(uv == "/Users/someone/.local/bin/uv")
        #expect(CohereBackend.uvPath(home: home) { _ in false } == nil)
        #expect(CohereBackend.uvPath(home: home) { $0 == "/opt/homebrew/bin/uv" } == "/opt/homebrew/bin/uv")
    }

    @Test func setupEnvironmentPutsUvOnThePath() {
        let environment = CohereBackend.setupEnvironment(uvPath: "/opt/homebrew/bin/uv", base: ["HOME": "/h", "PATH": "/x"])

        #expect(environment["PATH"] == "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(environment["HOME"] == "/h")
    }

    @Test func autoLanguageMeansItalian() {
        #expect(CohereBackend.backendLanguage("auto") == "it")
        #expect(CohereBackend.backendLanguage("en") == "en")
    }

    private func makeBackend(stamp: TestBackend.Stamp) throws -> CohereBackend {
        try TestBackend.make(in: root, stamp: stamp)
    }
}
