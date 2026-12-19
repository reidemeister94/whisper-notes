import Foundation

/// A word of a transcript as the speech model wrote it, with the seconds of the recording where it is spoken.
struct TimedWord: Equatable, Sendable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
}

/// The worker's answer to a full pass: the text before the vocabulary, and its words in audio order. A word the
/// aligner could not place is missing from `words`.
struct Transcript: Equatable, Sendable {
    let text: String
    let words: [TimedWord]
}
