import Foundation

/// Opt-in performance measurements, run with `make bench` (release build, one suite at a time). Normal `make test`
/// skips them. Add a `@Test` to a suite marked `.enabled(if: Benchmark.isEnabled), .serialized` and print its rows
/// with `report`.
enum Benchmark {
    static let isEnabled = ProcessInfo.processInfo.environment["WHISPER_NOTES_BENCH"] != nil

    struct Row {
        let name: String
        let median: Duration
        let max: Duration
        let runs: Int
    }

    static func measure(_ name: String, runs: Int = 9, _ body: () throws -> Void) rethrows -> Row {
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for _ in 0 ..< runs {
            try samples.append(clock.measure(body))
        }
        return row(name, samples)
    }

    /// One sample per step of each run, for a sequence such as keystrokes or arrow presses; `reset` runs untimed
    /// before each run.
    static func measureSteps<Step>(
        _ name: String, runs: Int = 5, steps: [Step], reset: () -> Void = {}, _ body: (Step) throws -> Void
    ) rethrows -> Row {
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for _ in 0 ..< runs {
            reset()
            for step in steps {
                try samples.append(clock.measure { try body(step) })
            }
        }
        return row(name, samples)
    }

    static func row(_ name: String, _ samples: [Duration]) -> Row {
        let sorted = samples.sorted()
        return Row(name: name, median: sorted[sorted.count / 2], max: sorted[sorted.count - 1], runs: sorted.count)
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000
    }

    static func report(_ title: String, _ rows: [Row]) {
        var lines = ["", "### \(title)", "", "| Measurement | Median ms | Max ms | Samples |", "|---|---:|---:|---:|"]
        for row in rows {
            let median = String(format: "%.2f", milliseconds(row.median))
            lines.append("| \(row.name) | \(median) | \(String(format: "%.2f", milliseconds(row.max))) | \(row.runs) |")
        }
        print(lines.joined(separator: "\n"))
    }
}
