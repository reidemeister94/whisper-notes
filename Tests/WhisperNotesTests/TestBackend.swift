import Foundation
@testable import WhisperNotesLib

/// A backend laid out in a temp folder: script, venv Python, requirements and, optionally, the setup stamp.
enum TestBackend {
    enum Stamp { case none, matching, stale }

    static func make(in root: URL, stamp: Stamp = .matching) throws -> CohereBackend {
        let fm = FileManager.default
        let venvBin = root.appendingPathComponent("venv/bin")
        try fm.createDirectory(at: venvBin, withIntermediateDirectories: true)
        let python = venvBin.appendingPathComponent("python")
        let script = root.appendingPathComponent("cohere_transcribe.py")
        let requirements = root.appendingPathComponent("requirements.txt")
        try "#!/bin/sh\n".write(to: python, atomically: true, encoding: .utf8)
        try "".write(to: script, atomically: true, encoding: .utf8)
        try "mlx-audio==0.6.12\n".write(to: requirements, atomically: true, encoding: .utf8)
        let backend = CohereBackend(
            pythonPath: python.path,
            scriptURL: script,
            setupScriptURL: nil,
            requirementsURL: requirements,
            workerLogURL: root.appendingPathComponent("worker.log")
        )
        switch stamp {
        case .none:
            break
        case .matching:
            try "\(shasum(requirements))\n".write(to: backend.stampURL, atomically: true, encoding: .utf8)
        case .stale:
            try "0123abcd\n".write(to: backend.stampURL, atomically: true, encoding: .utf8)
        }
        return backend
    }

    /// What the setup script writes: `shasum -a 256 requirements.txt | cut -d ' ' -f 1`.
    static func shasum(_ file: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", file.path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return String(text.prefix { $0 != " " })
    }
}
