import AVFoundation

/// The part of AVAudioPlayer that `AudioPlayback` drives; tests swap in a fake so no sound plays.
protocol PlaybackEngine: AnyObject {
    var duration: TimeInterval { get }
    var currentTime: TimeInterval { get set }
    var rate: Float { get set }
    var isPlaying: Bool { get }
    @discardableResult func play() -> Bool
    func pause()
}

extension AVAudioPlayer: PlaybackEngine {}

enum PlaybackRate: Float, CaseIterable {
    case normal = 1
    case fast = 1.5
    case double = 2

    var label: String {
        switch self {
        case .normal: "1x"
        case .fast: "1.5x"
        case .double: "2x"
        }
    }

    var next: PlaybackRate {
        switch self {
        case .normal: .fast
        case .fast: .double
        case .double: .normal
        }
    }
}

/// Plays one note's audio file. AVAudioPlayer seeks a PCM WAV to the exact sample and reports time synchronously,
/// so a short polling loop replaces observers.
@MainActor
final class AudioPlayback: ObservableObject {
    enum Status {
        case unavailable, loading, paused, playing
    }

    static let skipInterval: TimeInterval = 10

    @Published private(set) var status = Status.unavailable
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var rate = PlaybackRate.normal

    var isReady: Bool {
        status == .paused || status == .playing
    }

    private let openEngine: (URL) async throws -> PlaybackEngine
    private var engine: PlaybackEngine?
    private var ticker: Task<Void, Never>?
    /// Bumped by every stop, so a load that finishes after another load or a stop is dropped.
    private var generation = 0

    init(openEngine: @escaping (URL) async throws -> PlaybackEngine = AudioPlayback.openPlayer) {
        self.openEngine = openEngine
    }

    /// Opening and priming a long file reads the disk, so it runs off the main actor.
    nonisolated static func openPlayer(_ url: URL) async throws -> PlaybackEngine {
        let player = try AVAudioPlayer(contentsOf: url)
        player.enableRate = true
        player.prepareToPlay()
        return player
    }

    /// Stops the current file, then opens `url`; a missing or unreadable file leaves the player unavailable.
    func load(_ url: URL?) async {
        stop()
        guard let url else { return }
        let request = generation
        status = .loading
        let opened = try? await openEngine(url)
        guard request == generation else { return }
        guard let opened else {
            status = .unavailable
            return
        }
        opened.rate = rate.rawValue
        engine = opened
        duration = opened.duration
        status = .paused
    }

    func stop() {
        generation += 1
        engine?.pause()
        engine = nil
        setTicking(false)
        status = .unavailable
        currentTime = 0
        duration = 0
    }

    func togglePlayPause() {
        guard let engine, isReady else { return }
        if status == .playing {
            engine.pause()
            status = .paused
        } else {
            engine.play()
            status = .playing
        }
        setTicking(status == .playing)
        refresh()
    }

    func seek(to time: TimeInterval) {
        guard let engine else { return }
        engine.currentTime = min(max(time, 0), duration)
        refresh()
    }

    /// Seeks and plays; does nothing while the file is not open yet.
    func play(from time: TimeInterval) {
        guard isReady else { return }
        seek(to: time)
        if status != .playing {
            togglePlayPause()
        }
    }

    /// The engine's clock read now, finer than the 200 ms `currentTime` the bar shows.
    var playheadTime: TimeInterval {
        engine?.currentTime ?? currentTime
    }

    func skipBack() {
        seek(to: currentTime - Self.skipInterval)
    }

    func cycleRate() {
        rate = rate.next
        engine?.rate = rate.rawValue
    }

    /// Copies the engine's clock; AVAudioPlayer stops by itself at the end of the file.
    func refresh() {
        guard let engine else { return }
        currentTime = engine.currentTime
        if status == .playing, !engine.isPlaying {
            status = .paused
            setTicking(false)
        }
    }

    private func setTicking(_ on: Bool) {
        ticker?.cancel()
        ticker = nil
        guard on else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    static func timeLabel(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(Int(seconds), 0) : 0
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
