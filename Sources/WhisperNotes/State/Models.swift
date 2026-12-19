import Foundation
import SwiftUI

public struct Transcription: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var content: String
    public var folderId: UUID?
    public var isFavorite: Bool
    public var duration: TimeInterval
    public var audioFilename: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var tags: [Tag]
    /// The language the note was recorded or last transcribed in; nil for a typed note or one from before it was kept.
    public var language: String?
    /// The title is the app's, not the user's: a dated one until the text arrives, then its first words.
    public var hasAutomaticTitle: Bool
    /// When the worker last gave a final answer for this audio, empty text included; nil until then and when the
    /// note gets new audio. Only notes without one are transcribed unattended.
    public var transcribedAt: Date?

    public init(
        id: UUID, title: String, content: String, folderId: UUID?,
        isFavorite: Bool, duration: TimeInterval, audioFilename: String?,
        createdAt: Date, updatedAt: Date, tags: [Tag],
        language: String? = nil, hasAutomaticTitle: Bool = false, transcribedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.folderId = folderId
        self.isFavorite = isFavorite
        self.duration = duration
        self.audioFilename = audioFilename
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tags = tags
        self.language = language
        self.hasAutomaticTitle = hasAutomaticTitle
        self.transcribedAt = transcribedAt
    }
}

public struct Folder: Identifiable, Hashable {
    public let id: UUID
    public var name: String
    public var sortOrder: Int
    public var createdAt: Date
    public var transcriptionCount = 0

    public init(id: UUID, name: String, sortOrder: Int, createdAt: Date, transcriptionCount: Int = 0) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.transcriptionCount = transcriptionCount
    }
}

public struct Tag: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var color: String

    public init(id: UUID, name: String, color: String) {
        self.id = id
        self.name = name
        self.color = color
    }

    public static let presetColors: [String] = [
        "#FF453A", "#FF9F0A", "#FFD60A", "#30D158",
        "#0A84FF", "#5E5CE6", "#BF5AF2", "#8E8E93",
    ]

    private static let colorNames = ["Red", "Orange", "Yellow", "Green", "Blue", "Indigo", "Purple", "Gray"]

    /// The preset's name, for the color menu and VoiceOver; a color from elsewhere reads as its hex value.
    static func colorName(_ hex: String) -> String {
        presetColors.firstIndex(of: hex).map { colorNames[$0] } ?? hex
    }
}

extension Transcription {
    /// Audio the worker has not answered for yet: the launch and install passes transcribe it.
    var isWaitingForText: Bool {
        content.isEmpty && audioFilename != nil && transcribedAt == nil
    }

    /// The worker answered for this audio with no text: it found no speech.
    var hasNoSpeech: Bool {
        content.isEmpty && audioFilename != nil && transcribedAt != nil
    }

    /// More than a list row shows; a transcript is often one 20,000-character line, too slow to lay out per row.
    static let previewLength = 200

    /// The first non-blank line of the text, for the list row. Reads only the characters it returns.
    var preview: String {
        let line = content.drop(while: \.isWhitespace).prefix { !$0.isNewline }
        return String(line.prefix(Self.previewLength)).trimmingCharacters(in: .whitespaces)
    }
}

public enum SidebarSelection: Hashable {
    case all
    case favorites
    case recent
    case folder(UUID)
    case tag(UUID)

    // swiftlint:disable:next force_unwrapping
    public static let uncategorizedFolderID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
}

struct SupportedLanguage: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String {
        code
    }

    static func == (lhs: SupportedLanguage, rhs: SupportedLanguage) -> Bool {
        lhs.code == rhs.code
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(code)
    }

    /// Languages supported by Cohere Transcribe 2. The language is a hint: with Italian set, English and French speech
    /// came out as with "auto", and "auto" lost two names on FLEURS Italian, so there is no "automatic" entry: the
    /// app's language is one of these, Italian unless the user picks another.
    static let all: [SupportedLanguage] = [
        SupportedLanguage(code: "ar", name: "Arabic"),
        SupportedLanguage(code: "de", name: "German"),
        SupportedLanguage(code: "el", name: "Greek"),
        SupportedLanguage(code: "en", name: "English"),
        SupportedLanguage(code: "es", name: "Spanish"),
        SupportedLanguage(code: "fr", name: "French"),
        SupportedLanguage(code: "it", name: "Italian"),
        SupportedLanguage(code: "ja", name: "Japanese"),
        SupportedLanguage(code: "ko", name: "Korean"),
        SupportedLanguage(code: "nl", name: "Dutch"),
        SupportedLanguage(code: "pl", name: "Polish"),
        SupportedLanguage(code: "pt", name: "Portuguese"),
        SupportedLanguage(code: "vi", name: "Vietnamese"),
        SupportedLanguage(code: "zh", name: "Chinese"),
    ]

    static let defaultCode = "it"

    static func named(_ code: String) -> SupportedLanguage? {
        all.first { $0.code == code }
    }

    /// The saved app language, or Italian when there is none or the model does not support it. Older versions
    /// saved "auto" for Italian.
    static func stored(_ code: String?) -> String {
        code.flatMap(named)?.code ?? defaultCode
    }
}
