import Foundation

struct CohereService {
    var pythonPath = Self.pythonPath(environment: ProcessInfo.processInfo.environment)
    var backendScriptURL: URL = Self.defaultBackendScriptURL
    var language = "it"
    var timeoutSeconds: TimeInterval = 900

    static var applicationSupportBackendDirectory: URL {
        let supportDir = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return supportDir.appendingPathComponent("WhisperNotes/CohereBackend", isDirectory: true)
    }

    static var applicationSupportPythonPath: String {
        applicationSupportBackendDirectory
            .appendingPathComponent("venv/bin/python")
            .path
    }

    /// The app venv created by the setup script. `WHISPER_NOTES_COHERE_PYTHON` overrides it
    /// for the recording smoke test.
    static func pythonPath(environment: [String: String]) -> String {
        environment["WHISPER_NOTES_COHERE_PYTHON"] ?? applicationSupportPythonPath
    }

    static var bundledBackendDirectoryURL: URL? {
        Bundle.module.url(forResource: "CohereBackend", withExtension: nil)
    }

    static var defaultBackendScriptURL: URL {
        bundledBackendDirectoryURL?.appendingPathComponent("cohere_transcribe.py")
            ?? URL(fileURLWithPath: "/nonexistent/WhisperNotes/CohereBackend/cohere_transcribe.py")
    }

    static var setupScriptURL: URL? {
        bundledBackendDirectoryURL?.appendingPathComponent("setup_cohere_backend.sh")
    }

    static var setupCommand: String {
        guard let setupScriptURL else {
            return "Cohere backend not found in the app bundle."
        }
        return "bash \(shellQuoted(setupScriptURL.path))"
    }

    func arguments(audioURL: URL) -> [String] {
        [
            backendScriptURL.path,
            audioURL.path,
            "--language", resolvedLanguage,
        ]
    }

    func transcribe(audioURL: URL) async throws -> String {
        guard FileManager.default.fileExists(atPath: backendScriptURL.path) else {
            throw CohereError.backendNotFound(backendScriptURL.path)
        }
        guard FileManager.default.fileExists(atPath: pythonPath) else {
            throw CohereError.pythonNotFound(pythonPath)
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: pythonPath)
                process.arguments = arguments(audioURL: audioURL)
                process.environment = Self.processEnvironment()

                let stdout = Pipe()
                let stderr = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr

                do {
                    try process.run()

                    let timeout = DispatchWorkItem {
                        if process.isRunning {
                            process.terminate()
                        }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds, execute: timeout)

                    let stdoutData = stdout.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderr.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    timeout.cancel()

                    guard process.terminationStatus == 0 else {
                        let stderrText = String(data: stderrData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let message = stderrText?.isEmpty == false
                            ? stderrText!
                            : "Cohere backend exited with code \(process.terminationStatus)"
                        continuation.resume(throwing: CohereError.processFailed(message))
                        return
                    }

                    let text = String(data: stdoutData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(returning: text)
                } catch {
                    continuation.resume(throwing: CohereError.processFailed(error.localizedDescription))
                }
            }
        }
    }

    private var resolvedLanguage: String {
        language == "auto" ? "it" : language
    }

    private static func processEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        // stdout is read to the end before stderr. The first run downloads about 4 GB, and its
        // progress bars could fill the 64 KB stderr pipe and block the backend until the timeout.
        env["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
        env["TQDM_DISABLE"] = "1"
        return env
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

enum CohereError: LocalizedError {
    case backendNotFound(String)
    case pythonNotFound(String)
    case processFailed(String)

    var errorDescription: String? {
        switch self {
        case let .backendNotFound(path): "Cohere backend not found in WhisperNotes: \(path)"
        case let .pythonNotFound(path): "Python executable not found at: \(path)"
        case let .processFailed(message): "Cohere transcription failed: \(message)"
        }
    }
}
