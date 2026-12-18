import Foundation
import Testing
@testable import WhisperNotesLib

/// Stands in for AVAudioPlayer so no test plays sound.
private final class FakeEngine: PlaybackEngine {
    var duration: TimeInterval
    var currentTime: TimeInterval = 0
    var rate: Float = 1
    var isPlaying = false

    init(duration: TimeInterval = 120) {
        self.duration = duration
    }

    func play() -> Bool {
        isPlaying = true
        return true
    }

    func pause() {
        isPlaying = false
    }
}

/// Swift Testing creates one instance per test, so init/deinit are the per-test setUp/tearDown.
@MainActor
final class AudioPlaybackTests {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("whisper-playback-test-\(UUID().uuidString)")
    let note = URL(fileURLWithPath: "/notes/a.wav")
    private let engine = FakeEngine()

    init() throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func loaded() async -> AudioPlayback {
        let engine = engine
        let playback = AudioPlayback { _ in engine }
        await playback.load(note)
        return playback
    }

    // MARK: - Loading

    @Test func startsUnavailable() {
        #expect(AudioPlayback().status == .unavailable)
    }

    @Test func noFileIsUnavailable() async {
        let playback = AudioPlayback()
        await playback.load(nil)
        #expect(playback.status == .unavailable)
    }

    @Test func missingFileIsUnavailable() async {
        let playback = AudioPlayback()
        await playback.load(tempDir.appendingPathComponent("missing.wav"))
        #expect(playback.status == .unavailable)
        #expect(!playback.isReady)
    }

    @Test func realWavLoadsPausedWithItsDurationAndSeeks() async throws {
        let wav = tempDir.appendingPathComponent("tone.wav")
        try AudioFixtures.writeTone(
            to: wav,
            settings: AudioFixtures.pcmSettings(sampleRate: 16000, channels: 1),
            amplitudes: [0.5]
        )
        let playback = AudioPlayback()

        await playback.load(wav)
        playback.seek(to: 1.5)

        #expect(playback.status == .paused)
        #expect(abs(playback.duration - 2) < 0.01)
        #expect(abs(playback.currentTime - 1.5) < 0.01)
    }

    @Test func failedLoadIsUnavailable() async {
        struct LoadError: Error {}
        let playback = AudioPlayback { _ in throw LoadError() }
        await playback.load(note)
        #expect(playback.status == .unavailable)
    }

    @Test func loadReadsDurationAndStartsPausedAtZero() async {
        let playback = await loaded()
        #expect(playback.status == .paused)
        #expect(playback.duration == 120)
        #expect(playback.currentTime == 0)
        #expect(playback.isReady)
    }

    @Test func loadingAnotherNoteStopsThePreviousOne() async {
        let playback = await loaded()
        playback.togglePlayPause()

        await playback.load(nil)

        #expect(!engine.isPlaying)
        #expect(playback.status == .unavailable)
        #expect(playback.duration == 0)
    }

    @Test func aLoadThatFinishesLateIsDiscarded() async {
        let slow = URL(fileURLWithPath: "/notes/slow.wav")
        let playback = AudioPlayback { url in
            if url == slow { try await Task.sleep(for: .milliseconds(100)) }
            return FakeEngine(duration: url == slow ? 1 : 2)
        }
        let slowLoad = Task { await playback.load(slow) }
        while playback.status != .loading {
            await Task.yield()
        }

        await playback.load(note)
        await slowLoad.value

        #expect(playback.duration == 2)
    }

    @Test func stopDuringLoadKeepsItUnavailable() async {
        let playback = AudioPlayback { _ in
            try await Task.sleep(for: .milliseconds(50))
            return FakeEngine()
        }
        let load = Task { await playback.load(self.note) }
        while playback.status != .loading {
            await Task.yield()
        }

        playback.stop()
        await load.value

        #expect(playback.status == .unavailable)
    }

    // MARK: - Transport

    @Test func toggleAlternatesPlayAndPause() async {
        let playback = await loaded()

        playback.togglePlayPause()
        #expect(playback.status == .playing)
        #expect(engine.isPlaying)

        playback.togglePlayPause()
        #expect(playback.status == .paused)
        #expect(!engine.isPlaying)
    }

    @Test func toggleDoesNothingWithoutAFile() {
        let playback = AudioPlayback()
        playback.togglePlayPause()
        #expect(playback.status == .unavailable)
    }

    @Test func stopPausesAndClears() async {
        let playback = await loaded()
        playback.togglePlayPause()

        playback.stop()

        #expect(!engine.isPlaying)
        #expect(playback.status == .unavailable)
    }

    @Test func refreshFollowsTheEngineAndPausesAtTheEnd() async {
        let playback = await loaded()
        playback.togglePlayPause()

        engine.currentTime = 42
        playback.refresh()
        #expect(playback.currentTime == 42)

        engine.isPlaying = false
        engine.currentTime = 0
        playback.refresh()
        #expect(playback.status == .paused)
        #expect(playback.currentTime == 0)
    }

    @Test func seekClampsToTheFile() async {
        let playback = await loaded()

        playback.seek(to: 500)
        #expect(engine.currentTime == 120)

        playback.seek(to: -3)
        #expect(engine.currentTime == 0)
        #expect(playback.currentTime == 0)
    }

    @Test func skipBackGoesTenSecondsBackButNotBeforeTheStart() async {
        let playback = await loaded()
        playback.seek(to: 25)

        playback.skipBack()
        #expect(playback.currentTime == 15)

        playback.seek(to: 4)
        playback.skipBack()
        #expect(playback.currentTime == 0)
    }

    // MARK: - Rate

    @Test func rateCyclesAndAppliesAtOnce() async {
        let playback = await loaded()
        playback.togglePlayPause()

        playback.cycleRate()
        #expect(playback.rate == .fast)
        #expect(engine.rate == 1.5)

        playback.cycleRate()
        #expect(engine.rate == 2)

        playback.cycleRate()
        #expect(playback.rate == .normal)
        #expect(engine.rate == 1)
    }

    @Test func chosenRateCarriesOverToTheNextNote() async {
        let next = URL(fileURLWithPath: "/notes/b.wav")
        let first = engine
        let second = FakeEngine()
        let playback = AudioPlayback { url in url == next ? second : first }
        await playback.load(note)
        playback.cycleRate()

        await playback.load(next)

        #expect(playback.rate == .fast)
        #expect(second.rate == 1.5)
    }

    @Test func rateLabels() {
        #expect(PlaybackRate.allCases.map(\.label) == ["1x", "1.5x", "2x"])
    }

    // MARK: - Time labels

    @Test(arguments: [
        (0.0, "0:00"), (7.9, "0:07"), (65, "1:05"), (600, "10:00"), (3723, "1:02:03"), (-4, "0:00"), (.nan, "0:00"),
    ])
    func timeLabel(_ seconds: TimeInterval, _ expected: String) {
        #expect(AudioPlayback.timeLabel(seconds) == expected)
    }
}
