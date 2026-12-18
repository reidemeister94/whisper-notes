import Foundation
import Testing
@testable import WhisperNotesLib

/// The real pipes: bash stubs stand in for the Python worker and the setup script.
@MainActor
final class LineProcessTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("line-process-\(UUID().uuidString)")
    var lines: [String] = []
    var exitCode: Int32?

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func start(_ script: String, errorOutput: LineProcess.ErrorOutput) throws -> LineProcess {
        try LineProcess(
            executable: URL(fileURLWithPath: "/bin/bash"),
            arguments: ["-c", script],
            environment: ["PATH": "/usr/bin:/bin"],
            errorOutput: errorOutput,
            onLine: { self.lines.append($0) },
            onExit: { self.exitCode = $0 }
        )
    }

    @Test func linesComeBackInOrderAndClosingStdinEndsTheWorker() async throws {
        let log = root.appendingPathComponent("worker.log")
        let process = try start(
            #"while IFS= read -r line; do echo "got $line"; echo "log $line" >&2; done"#,
            errorOutput: .file(log)
        )

        try process.send(Data("one".utf8))
        try process.send(Data("two".utf8))
        await eventually { lines.count == 2 }
        process.closeInput()
        await eventually { exitCode != nil }

        #expect(lines == ["got one", "got two"])
        #expect(exitCode == 0)
        #expect(try String(contentsOf: log, encoding: .utf8) == "log one\nlog two\n")
    }

    @Test func plentyOfStderrNeverBlocksTheWorker() async throws {
        let log = root.appendingPathComponent("worker.log")
        // 400 KB on stderr: a pipe nobody read would block the writer at 64 KB.
        _ = try start("head -c 400000 /dev/zero | tr '\\0' x >&2; echo done", errorOutput: .file(log))

        await eventually { exitCode != nil }

        #expect(lines == ["done"])
        #expect(try FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int == 400_000)
    }

    @Test func theLogKeepsTheCrashOfThePreviousWorker() async throws {
        let log = root.appendingPathComponent("worker.log")
        try "old traceback\n".write(to: log, atomically: true, encoding: .utf8)

        _ = try start("echo new >&2", errorOutput: .file(log))
        await eventually { exitCode != nil }

        #expect(try String(contentsOf: log, encoding: .utf8) == "old traceback\nnew\n")
    }

    @Test func aLogOverTheLimitStartsOver() async throws {
        let log = root.appendingPathComponent("worker.log")
        try Data(count: LineProcess.logLimit + 1).write(to: log)

        _ = try start("echo new >&2", errorOutput: .file(log))
        await eventually { exitCode != nil }

        #expect(try String(contentsOf: log, encoding: .utf8) == "new\n")
    }

    @Test func mergedOutputSplitsCarriageReturnProgress() async throws {
        _ = try start(#"printf 'a\r'; printf 'b\n' >&2; echo c; exit 3"#, errorOutput: .merged)

        await eventually { exitCode != nil }

        #expect(Set(lines) == ["a", "b", "c"])
        #expect(exitCode == 3)
    }

    @Test func terminateStopsTheWorkerAndALaterSendThrows() async throws {
        let process = try start("sleep 30", errorOutput: .merged)

        process.terminate()
        await eventually { exitCode != nil }

        #expect(exitCode == 15)
        #expect(throws: (any Error).self) { try process.send(Data("late".utf8)) }
    }

    @Test func theEngineTalksToAStubWorkerOverRealPipes() async throws {
        let stub = root.appendingPathComponent("worker.sh")
        try """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\\1/')
          echo "{\\"id\\": $id, \\"ok\\": true, \\"text\\": \\"ciao $id\\"}"
        done
        """.write(to: stub, atomically: true, encoding: .utf8)
        let log = root.appendingPathComponent("worker.log")
        let engine = TranscriptionEngine(launcher: { onLine, onExit in
            try LineProcess(
                executable: URL(fileURLWithPath: "/bin/bash"), arguments: [stub.path],
                environment: ["PATH": "/usr/bin:/bin"], errorOutput: .file(log), onLine: onLine, onExit: onExit
            )
        })

        let first = try await engine.transcribe(audioURL: root, language: "it", verbatim: false)
        let second = try await engine.transcribe(audioURL: root, language: "it", verbatim: false)
        engine.shutdown()

        #expect(first == "ciao 1")
        #expect(second == "ciao 2")
    }
}
