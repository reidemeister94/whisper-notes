import SwiftUI

/// Compact player for a note's audio. A new `url` stops the old file and opens the new one; leaving the view stops it.
/// A missing file shows the bar disabled. The note's view owns `playback`, so its text can play from a word.
struct AudioPlayerBar: View {
    let url: URL?
    @ObservedObject var playback: AudioPlayback
    var hasWordTimings = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: playback.skipBack) {
                Image(systemName: "gobackward.10")
            }
            .help("Back 10 seconds")
            .accessibilityLabel("Back 10 seconds")

            Button(action: playback.togglePlayPause) {
                Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                    .frame(width: 14)
            }
            .help(playHelp)
            .accessibilityLabel(playback.status == .playing ? "Pause" : "Play")

            Text(AudioPlayback.timeLabel(playback.currentTime))
                .monospacedDigit()
            Slider(
                value: Binding(get: { playback.currentTime }, set: playback.seek(to:)),
                in: 0 ... max(playback.duration, 1)
            )
            .controlSize(.small)
            .accessibilityLabel("Playback position")
            .accessibilityValue(
                "\(AudioPlayback.timeLabel(playback.currentTime)) of \(AudioPlayback.timeLabel(playback.duration))"
            )
            Text(AudioPlayback.timeLabel(playback.duration))
                .monospacedDigit()

            Button(playback.rate.label, action: playback.cycleRate)
                .monospacedDigit()
                .frame(minWidth: 32)
                .help("Playback speed")
                .accessibilityLabel("Playback speed")
                .accessibilityValue(playback.rate.label)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .buttonStyle(.borderless)
        .disabled(!playback.isReady)
        .focusable(playback.isReady)
        .onKeyPress(.space) {
            playback.togglePlayPause()
            return .handled
        }
        .task(id: url) { await playback.load(url) }
        .onDisappear { playback.stop() }
    }

    private var playHelp: String {
        let action = playback.status == .playing ? "Pause (Space)" : "Play (Space)"
        return hasWordTimings ? action + ". Option-click a word in the text to play from it." : action
    }
}
