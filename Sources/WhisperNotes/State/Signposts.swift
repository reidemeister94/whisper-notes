import os

/// Intervals on the hot paths (launch, loading notes, filtering, saving), shown by Instruments in its Points of
/// Interest track and by `Tools/profile` without Xcode. An interval costs well under a microsecond when nothing
/// records, so they stay in release builds; `docs/CONTRIBUTING.md` shows how to record them.
enum Signposts {
    static let signposter = OSSignposter(subsystem: "com.local.whisper-notes", category: .pointsOfInterest)

    /// Each interval gets its own id, so one inside another (a save during launch) still pairs its begin and end.
    static func interval<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        defer { signposter.endInterval(name, state) }
        return try body()
    }
}
