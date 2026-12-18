import Foundation

/// A child process spoken to in lines: the transcription worker, and the setup script for its live output.
@MainActor
final class LineProcess: WorkerProcess {
    enum ErrorOutput {
        /// stderr is appended straight to this file: a file never fills up and blocks the child the way an unread
        /// pipe does, and a retry keeps the crashed worker's traceback. A file over `logLimit` starts over when a worker starts.
        case file(URL)
        /// stderr joins stdout and is read as lines too.
        case merged
    }

    static let logLimit = 1_000_000

    private let process = Process()
    private let input = Pipe()
    private var isInputClosed = false

    /// `onLine` and then `onExit` are called on the main actor; `onExit` comes after the last line.
    init(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        errorOutput: ErrorOutput,
        onLine: @escaping @MainActor (String) -> Void,
        onExit: @escaping @MainActor (Int32) -> Void
    ) throws {
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        let errorFile = try Self.attach(errorOutput, to: process, output: output)
        // A write after the child died must fail with EPIPE, not kill the app with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let finished = DispatchGroup()
        finished.enter()
        finished.enter()
        process.terminationHandler = { _ in finished.leave() }
        try process.run()
        try errorFile?.close()

        let lines = LineSplitter()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                finished.leave()
                return
            }
            for line in lines.append(data) {
                // The main queue is FIFO, so lines keep their order and the exit below comes last.
                DispatchQueue.main.async { MainActor.assumeIsolated { onLine(line) } }
            }
        }
        finished.notify(queue: .main) { [process] in
            MainActor.assumeIsolated { onExit(process.terminationStatus) }
        }
    }

    func send(_ line: Data) throws {
        guard !isInputClosed else { throw CocoaError(.fileWriteUnknown) }
        try input.fileHandleForWriting.write(contentsOf: line + Data("\n".utf8))
    }

    /// The worker exits on its own when stdin closes.
    func closeInput() {
        guard !isInputClosed else { return }
        isInputClosed = true
        try? input.fileHandleForWriting.close()
    }

    func terminate() {
        if process.isRunning { process.terminate() }
        closeInput()
    }

    private static func attach(_ errorOutput: ErrorOutput, to process: Process, output: Pipe) throws -> FileHandle? {
        switch errorOutput {
        case .merged:
            process.standardError = output
            return nil
        case let .file(url):
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
            if size.map({ $0 > logLimit }) ?? true {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            process.standardError = handle
            return handle
        }
    }
}

/// Cuts a byte stream into lines at `\n` or `\r` (progress bars redraw with `\r`); used on one reader queue.
final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()

    func append(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let end = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = String(bytes: buffer[buffer.startIndex ..< end], encoding: .utf8) ?? ""
            buffer.removeSubrange(buffer.startIndex ... end)
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }
}
