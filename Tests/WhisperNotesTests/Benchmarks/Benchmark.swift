import Foundation

/// Opt-in performance measurements, run with `make bench` (release build). Normal `make test` skips them.
/// Add a `@Test` to a suite marked `.enabled(if: Benchmark.isEnabled), .serialized` and print its rows with `report`.
enum Benchmark {
    static let isEnabled = ProcessInfo.processInfo.environment["WHISPER_NOTES_BENCH"] != nil

    struct Row {
        let name: String
        let median: Duration
        let runs: Int
    }

    static func measure(_ name: String, runs: Int = 9, _ body: () throws -> Void) rethrows -> Row {
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for _ in 0 ..< runs {
            try samples.append(clock.measure(body))
        }
        return Row(name: name, median: samples.sorted()[runs / 2], runs: runs)
    }

    static func report(_ title: String, _ rows: [Row]) {
        var lines = ["", "### \(title)", "", "| Measurement | Median ms | Runs |", "|---|---:|---:|"]
        for row in rows {
            let ms = Double(row.median.components.attoseconds) / 1e15 + Double(row.median.components.seconds) * 1000
            lines.append("| \(row.name) | \(String(format: "%.2f", ms)) | \(row.runs) |")
        }
        print(lines.joined(separator: "\n"))
    }
}
