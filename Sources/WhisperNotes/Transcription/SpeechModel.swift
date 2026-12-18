import Foundation

/// The speech-to-text model the bundled backend runs: the one place for the facts the app shows about it.
/// `cohere_transcribe.py` loads the same id by default (a test keeps the two equal).
enum SpeechModel {
    static let name = "Cohere Transcribe 2"
    static let id = "CohereLabs/cohere-transcribe-2.0"
    static let license = "Apache 2.0"
    /// The download, from the backend README; the real size is read from the cache once the model is there.
    static let approximateSize = "about 4.3 GB"
    // swiftlint:disable:next force_unwrapping
    static let pageURL = URL(string: "https://huggingface.co/\(id)")!

    /// The languages the model transcribes, without the app's "auto" entry.
    static var languages: [SupportedLanguage] {
        SupportedLanguage.all.filter { $0.code != "auto" }
    }

    /// Where huggingface_hub keeps the model, by its own lookup order. The worker inherits the app's environment.
    static func cacheDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let hub: URL = if let cache = environment["HF_HUB_CACHE"] {
            URL(fileURLWithPath: cache)
        } else if let hfHome = environment["HF_HOME"] {
            URL(fileURLWithPath: hfHome).appendingPathComponent("hub")
        } else if let xdg = environment["XDG_CACHE_HOME"] {
            URL(fileURLWithPath: xdg).appendingPathComponent("huggingface/hub")
        } else {
            home.appendingPathComponent(".cache/huggingface/hub")
        }
        return hub.appendingPathComponent("models--" + id.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
    }

    /// Bytes the model takes on disk, or nil when it is not downloaded. Walks the folder: call it off the main thread.
    static func diskSize(of directory: URL) -> Int64? {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return nil }
        var total: Int64 = 0
        for case let url as URL in files {
            // Snapshots are symlinks into blobs/, so only regular files count.
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total > 0 ? total : nil
    }
}

/// What Settings shows about the speech model: one state, with the one action that fixes it.
enum SpeechModelState: Equatable {
    case ready
    case notInstalled
    /// An app update changed what the model needs; the downloaded model itself is kept.
    case needsUpdate
    case installing(InstallPhase)
    case failed(InstallFailure)
    /// The app bundle lacks the backend files: only reinstalling the app helps.
    case damaged

    init(status: BackendStatus, run: SetupRun?) {
        if let run, run.isRunning {
            self = .installing(InstallPhase(lines: run.lines))
            return
        }
        switch status {
        case .scriptMissing: self = .damaged
        case .ready: self = .ready
        case .settingUp: self = .installing(.preparing)
        case .notInstalled, .outdated:
            if let run, !run.succeeded {
                self = .failed(InstallFailure(lines: run.lines))
            } else {
                self = status == .outdated ? .needsUpdate : .notInstalled
            }
        }
    }
}

/// How far the install is, read from the setup script's own output.
enum InstallPhase: Equatable {
    case preparing
    case installingComponents
    case downloadingModel
    case finishing

    /// Lines the setup script prints itself; a test checks the script still prints them.
    static let modelMarker = "Loading Cohere Transcribe 2"
    static let doneMarker = "Cohere backend ready"
    /// uv's own progress lines while it installs packages.
    private static let componentMarkers = ["Resolved ", "Prepared ", "Installed ", "Downloading ", "Audited "]

    init(lines: [String]) {
        if lines.contains(where: { $0.hasPrefix(Self.doneMarker) }) {
            self = .finishing
        } else if lines.contains(where: { $0.hasPrefix(Self.modelMarker) }) {
            self = .downloadingModel
        } else if lines.contains(where: { line in Self.componentMarkers.contains { line.hasPrefix($0) } }) {
            self = .installingComponents
        } else {
            self = .preparing
        }
    }

    var text: String {
        switch self {
        case .preparing: "Preparing…"
        case .installingComponents: "Installing the components it needs…"
        case .downloadingModel: "Downloading the speech model, \(SpeechModel.approximateSize). This can take a while."
        case .finishing: "Almost done…"
        }
    }
}

/// The likely cause of a failed install, told in plain words with the next step.
enum InstallFailure: Equatable {
    /// The one prerequisite the user may have to install.
    case needsUV
    case offline
    case diskFull
    case other

    static let uvInstallCommand = "curl -LsSf https://astral.sh/uv/install.sh | sh"

    init(lines: [String]) {
        let log = lines.joined(separator: "\n").lowercased()
        if log.contains("uv not found") {
            self = .needsUV
        } else if log.contains("no space left") {
            self = .diskFull
        } else if [
            "failed to download",
            "error sending request",
            "dns error",
            "network is unreachable",
            "timed out",
            "could not resolve",
            "connection",
        ].contains(where: log.contains) {
            self = .offline
        } else {
            self = .other
        }
    }

    var text: String {
        switch self {
        case .needsUV:
            "WhisperNotes needs uv, a free installer for its speech components. Install it in Terminal with this command, "
                + "then try again."
        case .offline: "The download stopped: WhisperNotes could not reach the internet. Check the connection, then try again."
        case .diskFull: "There is not enough free space on this Mac for the model (\(SpeechModel.approximateSize)). Free some space, then try again."
        case .other: "The installation stopped before it finished. Try again; the log under Troubleshooting shows the cause."
        }
    }
}
