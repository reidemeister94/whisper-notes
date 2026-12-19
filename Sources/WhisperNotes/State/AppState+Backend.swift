import Foundation

/// Live output and result of the setup script run from Settings.
struct SetupRun: Equatable {
    /// Enough for the whole uv log; a model download's progress lines beyond it are dropped from the top.
    static let maxLines = 500

    var lines: [String] = []
    var exitCode: Int32?

    var isRunning: Bool {
        exitCode == nil
    }

    var succeeded: Bool {
        exitCode == 0
    }

    mutating func append(_ line: String) {
        lines.append(line)
        if lines.count > Self.maxLines {
            lines.removeFirst(lines.count - Self.maxLines)
        }
    }
}

extension AppState {
    var speechModelState: SpeechModelState {
        SpeechModelState(status: backendStatus, run: setupRun)
    }

    func refreshBackendStatus() {
        backendStatus = setupProcess == nil ? backend.status() : .settingUp
    }

    /// Runs the bundled setup script inside the app; `uvPath` is found where installers put uv.
    func runBackendSetup(uvPath: String? = CohereBackend.uvPath()) {
        guard setupRun?.isRunning != true else { return }
        guard let uvPath else {
            setupRun = SetupRun(lines: ["uv not found: \(InstallFailure.uvInstallCommand)"], exitCode: 1)
            return
        }
        guard let script = backend.setupScriptURL else {
            setupRun = SetupRun(lines: [BackendStatus.scriptMissing.message], exitCode: 1)
            return
        }
        var environment = CohereBackend.setupEnvironment(uvPath: uvPath)
        // The script builds the venv the app checks, also when WHISPER_NOTES_COHERE_PYTHON moved it.
        environment["WHISPER_NOTES_COHERE_HOME"] = backend.venvDirectory.deletingLastPathComponent().path
        setupRun = SetupRun()
        // The worker would run on a venv being replaced, next to the second model copy setup loads.
        engine.stop()
        do {
            let process = try LineProcess(
                executable: URL(fileURLWithPath: "/bin/bash"),
                arguments: [script.path],
                environment: environment,
                errorOutput: .merged,
                onLine: { [weak self] line in self?.setupRun?.append(line) },
                onExit: { [weak self] code in self?.finishSetup(exitCode: code) }
            )
            process.closeInput()
            setupProcess = process
            refreshBackendStatus()
        } catch {
            setupRun = SetupRun(lines: [error.localizedDescription], exitCode: 1)
        }
    }

    /// A successful install also transcribes the notes that waited for it.
    private func finishSetup(exitCode: Int32) {
        setupRun?.exitCode = exitCode
        setupProcess = nil
        refreshBackendStatus()
        if exitCode == 0 {
            resumeTranscriptions()
        }
    }
}
