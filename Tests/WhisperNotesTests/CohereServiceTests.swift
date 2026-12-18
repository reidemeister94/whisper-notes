import Foundation
import Testing
@testable import WhisperNotesLib

struct CohereServiceTests {
    @Test func pythonPathIsTheAppVenvByDefault() {
        #expect(CohereService.pythonPath(environment: [:]) == CohereService.applicationSupportPythonPath)
        #expect(CohereService.applicationSupportPythonPath.hasSuffix("CohereBackend/venv/bin/python"))
    }

    @Test func pythonPathEnvironmentOverride() {
        #expect(
            CohereService.pythonPath(environment: ["WHISPER_NOTES_COHERE_PYTHON": "/custom/python"]) == "/custom/python"
        )
    }

    @Test func bundledBackendScriptPathPointsToCohereBackend() {
        let path = CohereService.defaultBackendScriptURL.path

        #expect(path.contains("CohereBackend"))
        #expect(path.hasSuffix("/cohere_transcribe.py"))
    }

    @Test func setupCommandUsesBundledSetupScript() {
        let command = CohereService.setupCommand

        #expect(command.hasPrefix("bash "))
        #expect(command.contains("setup_cohere_backend.sh"))
    }

    @Test func argumentsIncludeAudioPathAndLanguage() {
        let service = CohereService(
            pythonPath: "/fake/python",
            backendScriptURL: URL(fileURLWithPath: "/fake/cohere_transcribe.py"),
            language: "it"
        )
        let args = service.arguments(audioURL: URL(fileURLWithPath: "/tmp/audio.wav"))

        #expect(args == ["/fake/cohere_transcribe.py", "/tmp/audio.wav", "--language", "it"])
    }

    @Test func autoLanguageFallsBackToItalian() {
        let service = CohereService(
            pythonPath: "/fake/python",
            backendScriptURL: URL(fileURLWithPath: "/fake/cohere_transcribe.py"),
            language: "auto"
        )
        let args = service.arguments(audioURL: URL(fileURLWithPath: "/tmp/audio.wav"))

        #expect(args == ["/fake/cohere_transcribe.py", "/tmp/audio.wav", "--language", "it"])
    }

    @Test func transcribeThrowsBackendNotFound() async {
        let service = CohereService(
            pythonPath: "/bin/bash",
            backendScriptURL: URL(fileURLWithPath: "/nonexistent/cohere_transcribe.py")
        )
        let error = await #expect(throws: CohereError.self) {
            try await service.transcribe(audioURL: URL(fileURLWithPath: "/tmp/audio.wav"))
        }
        guard case let .backendNotFound(path) = error else {
            Issue.record("Expected backendNotFound, got \(String(describing: error))")
            return
        }
        #expect(path == "/nonexistent/cohere_transcribe.py")
    }

    @Test func transcribeThrowsPythonNotFound() async throws {
        let scriptURL = try makeBackendScript(
            """
            #!/usr/bin/env bash
            echo "unused"
            """
        )
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let service = CohereService(
            pythonPath: "/nonexistent/python",
            backendScriptURL: scriptURL
        )

        let error = await #expect(throws: CohereError.self) {
            try await service.transcribe(audioURL: URL(fileURLWithPath: "/tmp/audio.wav"))
        }
        guard case let .pythonNotFound(path) = error else {
            Issue.record("Expected pythonNotFound, got \(String(describing: error))")
            return
        }
        #expect(path == "/nonexistent/python")
    }

    @Test func transcribeReturnsStdoutFromBackend() async throws {
        let scriptURL = try makeBackendScript(
            """
            #!/usr/bin/env bash
            echo "ciao dal modello"
            """
        )
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let service = CohereService(
            pythonPath: "/bin/bash",
            backendScriptURL: scriptURL,
            language: "it",
            timeoutSeconds: 5
        )
        let text = try await service.transcribe(audioURL: URL(fileURLWithPath: "/tmp/audio.wav"))

        #expect(text == "ciao dal modello")
    }

    @Test func transcribeReportsBackendStderrOnFailure() async throws {
        let scriptURL = try makeBackendScript(
            """
            #!/usr/bin/env bash
            echo "boom" >&2
            exit 7
            """
        )
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let service = CohereService(
            pythonPath: "/bin/bash",
            backendScriptURL: scriptURL,
            language: "it",
            timeoutSeconds: 5
        )

        let error = await #expect(throws: CohereError.self) {
            try await service.transcribe(audioURL: URL(fileURLWithPath: "/tmp/audio.wav"))
        }
        #expect(error?.errorDescription == "Cohere transcription failed: boom")
    }

    @Test func cohereErrorDescriptions() {
        #expect(CohereError.backendNotFound("/a").errorDescription == "Cohere backend not found in WhisperNotes: /a")
        #expect(CohereError.pythonNotFound("/python").errorDescription == "Python executable not found at: /python")
        #expect(CohereError.processFailed("oops").errorDescription == "Cohere transcription failed: oops")
    }

    private func makeBackendScript(_ script: String) throws -> URL {
        let scriptURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("fake-cohere-backend-\(UUID().uuidString)")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: scriptURL.path
        )
        return scriptURL
    }
}
