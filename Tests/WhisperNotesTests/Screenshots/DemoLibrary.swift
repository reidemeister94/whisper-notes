import AVFoundation
import Foundation
import Testing
@testable import WhisperNotesLib

/// A fictional library for the screenshots: folders, tags and notes in English and Italian, in a temp folder.
/// Times are fixed hours on days counted back from today, because the list shows a note of today as "09:40" and an
/// older one relative to the clock. The notes in view are all from today, so the images change only in the date
/// of the note header and of the front matter, which follow the day of the run.
@MainActor
struct DemoLibrary {
    let temp: TemporaryDirectory
    let appState: AppState

    static let meetingId = UUID(uuidString: "3F2A9C1E-7B4D-4E21-9A6C-1D2E3F405162")!

    init() throws {
        temp = try TemporaryDirectory()
        let db = Database(path: temp.path("demo.db"))
        let notesFolder = NotesFolder(baseURL: temp.url.appendingPathComponent("Whisper Notes"))
        let folders = ["Work", "Ideas", "Journal"].enumerated().map { index, name in
            Folder(id: UUID(), name: name, sortOrder: index, createdAt: Self.day(-30, at: 9))
        }
        for folder in folders {
            try db.insertFolder(folder)
        }
        let tags = [("meeting", "#0A84FF"), ("follow-up", "#FF9F0A"), ("idea", "#BF5AF2"), ("personal", "#30D158")]
            .map { Tag(id: UUID(), name: $0.0, color: $0.1) }
        for tag in tags {
            try db.insertTag(tag)
        }
        try FileManager.default.createDirectory(at: db.audioDirectory, withIntermediateDirectories: true)
        for (index, note) in Self.notes.enumerated() {
            let audio = "demo-\(index).wav"
            try Self.writeSilence(seconds: note.seconds, to: db.audioDirectory.appendingPathComponent(audio))
            let date = Self.day(note.day, at: note.hour, note.minute)
            let transcription = Transcription(
                id: index == 0 ? Self.meetingId : UUID(),
                title: note.title,
                content: note.text,
                folderId: note.folder.map { folders[$0].id },
                isFavorite: note.favorite,
                duration: note.seconds,
                audioFilename: audio,
                createdAt: date,
                updatedAt: date,
                tags: note.tags.map { tags[$0] }
            )
            try db.insertTranscription(transcription)
            notesFolder.write(transcription, folderName: note.folder.map { folders[$0].name })
        }
        // A test backend, so nothing reads the real one in Application Support; no shot transcribes.
        let backend = try TestBackend.make(in: temp.url.appendingPathComponent("backend"))
        appState = AppState(db: db, notesFolder: notesFolder, backend: backend)
    }

    /// The Markdown file the app wrote for the meeting note, with its path inside the notes folder.
    func meetingMarkdown() throws -> (path: String, text: String) {
        let note = try #require(appState.transcriptions.first { $0.id == Self.meetingId })
        let url = appState.markdownURL(of: note)
        let path = url.path.replacingOccurrences(of: appState.notesFolder.baseURL.path + "/", with: "")
        return try (path, String(contentsOf: url, encoding: .utf8))
    }

    private static func day(_ offset: Int, at hour: Int, _ minute: Int = 0) -> Date {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date()))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
    }

    /// The player reads the length from the file, so each note gets a silent WAV of its duration.
    private static func writeSilence(seconds: TimeInterval, to url: URL) throws {
        let settings = AudioFixtures.pcmSettings(sampleRate: 8000, channels: 1)
        try AudioFixtures.writeTone(to: url, settings: settings, seconds: seconds, amplitudes: [0])
    }

    private struct Note {
        let title: String
        let text: String
        var folder: Int?
        var tags: [Int] = []
        var favorite = false
        let seconds: TimeInterval
        let day: Int
        let hour: Int
        let minute: Int
    }

    private static let notes = [
        Note(
            title: "Platform sync: deploy plan",
            text: """
            We move the staging deploy to Thursday, so QA gets two full days on the new build. The release goes to \
            production on Monday morning, when traffic is lowest.

            The AWS bill went up 30 percent last month, mostly from Lambda retries on the import job. We cap the \
            retries at three and add an alarm on the error rate.

            The orders table migration is ready. We run it on staging first and keep the old column for one week, \
            so a rollback needs no restore.

            Follow-ups: rotate the API keys of the payment provider, update the rollback runbook, and ask the data \
            team if the nightly export can start one hour later.
            """,
            folder: 0, tags: [0, 1], favorite: true, seconds: 252, day: 0, hour: 9, minute: 40
        ),
        Note(
            title: "Spesa per sabato",
            text: """
            Pane, due litri di latte, pomodori, basilico e mozzarella per la pizza di sabato. Ricordarsi il caffè \
            in grani e le pile per il telecomando.
            """,
            tags: [3], seconds: 24, day: 0, hour: 8, minute: 50
        ),
        Note(
            title: "Diario: nebbia sul lago",
            text: """
            Camminata fino al lago prima del lavoro: c'era ancora la nebbia e non si vedeva l'altra riva. Oggi \
            voglio chiudere il rilascio che rimandiamo da settimane. Stasera minestra e un capitolo del libro.
            """,
            folder: 2, tags: [3], seconds: 151, day: 0, hour: 7, minute: 10
        ),
        Note(
            title: "Offline mode for the field app",
            text: """
            Technicians lose signal in basements, so the app should keep working offline. Save each report on \
            the device, show how many are waiting, and sync them in order when the network comes back.
            """,
            folder: 1, tags: [2], seconds: 108, day: 0, hour: 8, minute: 20
        ),
        Note(
            title: "Customer call: onboarding",
            text: """
            They like the new import screen, but the first login still takes too many steps. Two requests: single \
            sign-on with their identity provider, and a CSV template to fill before the call.
            """,
            folder: 0, tags: [0], seconds: 365, day: -1, hour: 17, minute: 20
        ),
        Note(
            title: "Podcast: sleep and memory",
            text: """
            Memory consolidates during deep sleep, mostly in the first half of the night. A short nap after \
            studying helps more than one more hour of review.
            """,
            folder: 1, seconds: 58, day: 0, hour: 7, minute: 45
        ),
        Note(
            title: "Riunione di condominio",
            text: """
            Approvato il preventivo per il tetto, i lavori partono ad aprile. La caldaia resta accesa fino a fine \
            marzo. Chiedere all'amministratore il conto della pulizia delle scale.
            """,
            seconds: 220, day: -5, hour: 19, minute: 10
        ),
        Note(
            title: "Books for the holidays",
            text: """
            A long novel for the train, a history of maps, and a cookbook with simple bread recipes. Ask the \
            bookshop near the station to order the map book.
            """,
            folder: 2, seconds: 41, day: -9, hour: 22, minute: 0
        ),
    ]
}
