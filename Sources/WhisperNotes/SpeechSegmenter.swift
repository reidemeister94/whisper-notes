import Accelerate
import Foundation

/// Cuts 16 kHz mono audio at pauses into speech segments for the live preview.
/// A 0.25 s frame is speech when its RMS is above `silenceThreshold`; silence before speech is dropped
/// except one frame of lead-in, and each segment keeps one quiet frame of tail.
struct SpeechSegmenter {
    static let frameLength = 4000
    static let frameSeconds = 0.25
    /// On a 4 min spontaneous Italian memo, 1.0 s cut more mid-phrase and dropped more speech; 2 s almost never
    /// closed a segment, as most pauses there are under 2 s.
    static let closingSilence: TimeInterval = 1.25
    /// Shorter speech (a cough, a click) is not worth a request.
    static let minSpeech: TimeInterval = 1.2
    /// Continuous speech is cut here at the quietest frame of the last half, so the preview keeps moving.
    /// On the same memo 12 s gave text every 6-12 s and 6.7% word error against the full pass; 25 s gave
    /// text every 12-25 s and 8.8%.
    static let maxSegment: TimeInterval = 12
    /// About -42 dBFS. A floor learned from the first frames was rejected: a user who speaks at once would
    /// set it from speech and lose the opening words, while a room louder than this only falls back to `maxSegment` cuts.
    static let silenceThreshold: Float = 0.008

    private struct Frame {
        let rms: Float
        let isSpeech: Bool
    }

    private static let closingFrames = Int((closingSilence / frameSeconds).rounded(.up))

    private var samples: [Float] = []
    private var frames: [Frame] = []

    /// Takes the next samples and returns the segments they finish, in order.
    mutating func append(_ input: UnsafeBufferPointer<Float>) -> [[Float]] {
        var segments: [[Float]] = []
        var rest = input[...]
        while !rest.isEmpty {
            let frameEnd = (frames.count + 1) * Self.frameLength
            let taken = rest.prefix(frameEnd - samples.count)
            samples.append(contentsOf: taken)
            rest = rest.dropFirst(taken.count)
            if samples.count == frameEnd, let segment = closeFrame() {
                segments.append(segment)
            }
        }
        return segments
    }

    private mutating func closeFrame() -> [Float]? {
        let frame = samples[(samples.count - Self.frameLength)...]
        let rms = (vDSP.sumOfSquares(frame) / Float(Self.frameLength)).squareRoot()
        frames.append(Frame(rms: rms, isSpeech: rms > Self.silenceThreshold))
        let trailingSilence = frames.reversed().prefix { !$0.isSpeech }.count
        if trailingSilence == frames.count {
            dropFirst(frames.count - 1)
            return nil
        }
        if trailingSilence >= Self.closingFrames {
            return cut(through: frames.count - trailingSilence)
        }
        if Double(frames.count) * Self.frameSeconds >= Self.maxSegment {
            // Ties go to the latest frame, so steady speech is cut at the maximum length.
            let recent = frames.indices.dropFirst(frames.count / 2)
            let quietest = recent.reduce(recent.startIndex) { frames[$1].rms <= frames[$0].rms ? $1 : $0 }
            return cut(through: quietest)
        }
        return nil
    }

    /// Takes frames up to `last` as a segment, or drops them when they hold too little speech.
    private mutating func cut(through last: Int) -> [Float]? {
        let segment = Array(samples[0 ..< (last + 1) * Self.frameLength])
        let speech = Double(frames[0 ... last].filter(\.isSpeech).count) * Self.frameSeconds
        dropFirst(last + 1)
        return speech >= Self.minSpeech ? segment : nil
    }

    private mutating func dropFirst(_ count: Int) {
        samples.removeFirst(count * Self.frameLength)
        frames.removeFirst(count)
    }
}
