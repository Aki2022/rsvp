import Foundation
import Testing
@testable import RSVPCore

@Suite("ReadingHistoryStore: JSON persistence, quiz attempts, CSV export")
struct ReadingHistoryStoreTests {
    /// Whole-second date: the store keeps ISO-8601 timestamps, which drop fractional seconds.
    private static let finishedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private static func session(
        characterCount: Int = 1_200,
        skipped: Int = 200,
        attempts: [QuizAttempt] = []
    ) -> ReadingSession {
        ReadingSession(
            finishedAt: finishedAt,
            characterCount: characterCount,
            wordsPerMinute: 300,
            readingSeconds: 60,
            skippedCharacterCount: skipped,
            quizAttempts: attempts
        )
    }

    private static func withStore(_ body: (ReadingHistoryStore, URL) throws -> Void) throws {
        let directory = try AppSupportFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("nested/history.json")
        try body(ReadingHistoryStore(fileURL: fileURL), fileURL)
    }

    @Test func loadReturnsEmptyWhenNoHistoryFileExists() throws {
        try Self.withStore { store, _ in
            try #expect(store.load().isEmpty)
        }
    }

    @Test func appendReturnsIndexesAndCreatesParentDirectory() throws {
        try Self.withStore { store, fileURL in
            #expect(!FileManager.default.fileExists(atPath: fileURL.deletingLastPathComponent().path))

            let first = try store.append(Self.session(characterCount: 100))
            let second = try store.append(Self.session(characterCount: 200))

            #expect(first == 0)
            #expect(second == 1)
            #expect(FileManager.default.fileExists(atPath: fileURL.path))
        }
    }

    @Test func sessionsRoundTripThroughJSON() throws {
        try Self.withStore { store, _ in
            let saved = Self.session(attempts: [QuizAttempt(correctCount: 2, questionCount: 3)])
            _ = try store.append(saved)
            _ = try store.append(Self.session(characterCount: 50, skipped: 0, attempts: []))

            let loaded = try ReadingHistoryStore(fileURL: store.fileURL).load()

            #expect(loaded.count == 2)
            #expect(loaded[0] == saved)
            #expect(loaded[1].characterCount == 50)
        }
    }

    @Test func storedJSONUsesISO8601Dates() throws {
        try Self.withStore { store, fileURL in
            _ = try store.append(Self.session())

            let json = try String(contentsOf: fileURL, encoding: .utf8)

            #expect(json.contains("2027-01-15T08:00:00Z"))
        }
    }

    @Test func corruptFileThrowsInsteadOfReturningEmpty() throws {
        try Self.withStore { store, fileURL in
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: fileURL)

            #expect(throws: (any Error).self) {
                try store.load()
            }
        }
    }

    @Test func appendQuizAttemptAddsAttemptToSessionAtIndex() throws {
        try Self.withStore { store, _ in
            _ = try store.append(Self.session())
            let index = try store.append(Self.session(characterCount: 900))

            try store.appendQuizAttempt(QuizAttempt(correctCount: 3, questionCount: 5), toSessionAt: index)
            try store.appendQuizAttempt(QuizAttempt(correctCount: 1, questionCount: 5), toSessionAt: index)

            let sessions = try store.load()
            #expect(sessions[0].quizAttempts.isEmpty)
            #expect(sessions[1].quizAttempts == [
                QuizAttempt(correctCount: 3, questionCount: 5),
                QuizAttempt(correctCount: 1, questionCount: 5),
            ])
        }
    }

    @Test func appendQuizAttemptRejectsUnknownIndex() throws {
        try Self.withStore { store, _ in
            _ = try store.append(Self.session())

            #expect(throws: ReadingHistoryStoreError.sessionNotFound(index: 5)) {
                try store.appendQuizAttempt(QuizAttempt(correctCount: 0, questionCount: 3), toSessionAt: 5)
            }
            try #expect(store.load().count == 1)
        }
    }

    @Test func exportCSVWritesHeaderAndOneRowWithEmptyQuizColumnsWhenNoAttempt() throws {
        try Self.withStore { store, _ in
            _ = try store.append(Self.session())

            let csv = try store.exportCSV()

            #expect(csv == """
            finished_at,character_count,words_per_minute,reading_seconds,skipped_characters,effective_characters_per_minute,quiz_attempt,quiz_correct,quiz_questions
            2027-01-15T08:00:00Z,1200,300,60,200,1000,,,

            """)
        }
    }

    @Test func exportCSVWritesOneRowPerQuizAttempt() throws {
        try Self.withStore { store, _ in
            _ = try store.append(Self.session(attempts: [
                QuizAttempt(correctCount: 2, questionCount: 3),
                QuizAttempt(correctCount: 3, questionCount: 3),
            ]))

            let rows = try store.exportCSV().split(separator: "\n").map(String.init)

            #expect(rows.count == 3)
            #expect(rows[1] == "2027-01-15T08:00:00Z,1200,300,60,200,1000,1,2,3")
            #expect(rows[2] == "2027-01-15T08:00:00Z,1200,300,60,200,1000,2,3,3")
        }
    }

    @Test func exportCSVOfEmptyHistoryIsHeaderOnly() throws {
        try Self.withStore { store, _ in
            try #expect(store.exportCSV() == ReadingHistoryCSV.header + "\n")
        }
    }

    @Test func deleteAllRemovesFileAndLoadReturnsEmpty() throws {
        try Self.withStore { store, fileURL in
            _ = try store.append(Self.session())

            try store.deleteAll()

            #expect(!FileManager.default.fileExists(atPath: fileURL.path))
            try #expect(store.load().isEmpty)
        }
    }

    @Test func deleteAllWithoutFileDoesNotThrow() throws {
        try Self.withStore { store, _ in
            try store.deleteAll()
            try store.deleteAll()
            try #expect(store.load().isEmpty)
        }
    }

    @Test func defaultFileLivesInApplicationSupportFolder() {
        let path = ReadingHistoryStore().fileURL.path

        #expect(path.hasSuffix("/Library/Application Support/RSVP Clipboard/history.json"))
    }
}
