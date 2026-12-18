import CryptoKit
import Foundation

/// Whether the bundled backend can transcribe now. Checked from files only, so it costs nothing at launch.
enum BackendStatus: Equatable {
    case ready
    case scriptMissing
    case notInstalled
    case outdated
    /// Setup is replacing the venv: set by the app, never derived from files.
    case settingUp

    var isReady: Bool {
        self == .ready
    }

    var message: String {
        switch self {
        case .ready: "Ready to transcribe."
        case .scriptMissing: "WhisperNotes is missing its speech components. Reinstall the app."
        case .notInstalled: "The speech model is not installed yet. Download it in Settings."
        case .outdated: "The speech model needs an update after the app update. Update it in Settings."
        case .settingUp: "The speech model is being installed. Transcription works once it finishes."
        }
    }
}

/// Where the bundled Cohere backend, its venv and its log live.
struct CohereBackend {
    var pythonPath: String
    var scriptURL: URL
    var setupScriptURL: URL?
    var requirementsURL: URL?
    var workerLogURL: URL

    static let pythonOverrideKey = "WHISPER_NOTES_COHERE_PYTHON"

    /// The app venv made by the setup script; `WHISPER_NOTES_COHERE_PYTHON` points at another one (tests).
    static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> CohereBackend {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let home = support.appendingPathComponent("WhisperNotes/CohereBackend", isDirectory: true)
        let bundled = Bundle.module.url(forResource: "CohereBackend", withExtension: nil)
            ?? URL(fileURLWithPath: "/nonexistent/WhisperNotes/CohereBackend")
        return CohereBackend(
            pythonPath: environment[pythonOverrideKey] ?? home.appendingPathComponent("venv/bin/python").path,
            scriptURL: bundled.appendingPathComponent("cohere_transcribe.py"),
            setupScriptURL: bundled.appendingPathComponent("setup_cohere_backend.sh"),
            requirementsURL: bundled.appendingPathComponent("requirements.txt"),
            workerLogURL: home.appendingPathComponent("worker.log")
        )
    }

    /// `<venv>/bin/python` gives `<venv>`.
    var venvDirectory: URL {
        URL(fileURLWithPath: pythonPath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Written by the setup script after the venv matches requirements.txt: that file's SHA-256.
    var stampURL: URL {
        venvDirectory.appendingPathComponent("requirements.sha256")
    }

    var setupCommand: String {
        guard let setupScriptURL else { return "The setup script is missing from the app." }
        return "bash '" + setupScriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func status() -> BackendStatus {
        let fm = FileManager.default
        guard fm.fileExists(atPath: scriptURL.path) else { return .scriptMissing }
        guard fm.fileExists(atPath: pythonPath) else { return .notInstalled }
        // An app update can bring new requirements (a venv on mlx-audio 0.6.9 cannot load the current model).
        guard let requirementsURL,
              let requirements = try? Data(contentsOf: requirementsURL),
              let stamp = try? String(contentsOf: stampURL, encoding: .utf8),
              stamp.trimmingCharacters(in: .whitespacesAndNewlines) == Self.sha256(requirements)
        else { return .outdated }
        return .ready
    }

    func makeLauncher() -> WorkerLauncher {
        { [self] onLine, onExit in
            var environment = ProcessInfo.processInfo.environment
            // stderr goes to the log; the progress bars of a first download would only bloat it.
            environment["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
            environment["TQDM_DISABLE"] = "1"
            return try LineProcess(
                executable: URL(fileURLWithPath: pythonPath),
                arguments: [scriptURL.path, "--serve"],
                environment: environment,
                errorOutput: .file(workerLogURL),
                onLine: onLine,
                onExit: onExit
            )
        }
    }

    /// A GUI app gets no shell PATH, so uv is looked up where its installers put it.
    static func uvPath(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        let candidates = [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            home.appendingPathComponent(".local/bin/uv").path,
            home.appendingPathComponent(".cargo/bin/uv").path,
        ]
        return candidates.first(where: isExecutable)
    }

    static func setupEnvironment(
        uvPath: String,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = base
        let uvDirectory = URL(fileURLWithPath: uvPath).deletingLastPathComponent().path
        environment["PATH"] = "\(uvDirectory):/usr/bin:/bin:/usr/sbin:/sbin"
        return environment
    }

    /// Cohere does not detect the language, so the "auto" entry means Italian.
    static func backendLanguage(_ code: String) -> String {
        code == "auto" ? "it" : code
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
