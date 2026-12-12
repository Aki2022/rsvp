import Foundation
import Testing
@testable import RSVPCore

@Suite("Reading history aggregation")
struct ReadingStatsTests {
    @Test func effectiveSpeedIsDisplayedCharactersPerMinute() {
        let session = ReadingSession(
            finishedAt: Date(timeIntervalSince1970: 0),
            characterCount: 1_200,
            wordsPerMinute: 400,
            readingSeconds: 120,
            skippedCharacterCount: 200,
            quizAttempts: []
        )
        // (1200 - 200) characters shown in 120 seconds = 500 characters per minute.
        #expect(session.effectiveCharactersPerMinute == 500)
    }

    @Test func effectiveSpeedIsNilWithoutReadingTime() {
        let session = ReadingSession(
            finishedAt: Date(timeIntervalSince1970: 0),
            characterCount: 100,
            wordsPerMinute: 300,
            readingSeconds: 0,
            skippedCharacterCount: 0,
            quizAttempts: []
        )
        #expect(session.effectiveCharactersPerMinute == nil)
    }

    @Test func csvHasNumbersOnlyAndOneRowPerQuizAttempt() {
        let sessions = [
            ReadingSession(
                finishedAt: Date(timeIntervalSince1970: 1_700_000_000),
                characterCount: 1_200,
                wordsPerMinute: 400,
                readingSeconds: 120,
                skippedCharacterCount: 200,
                quizAttempts: [QuizAttempt(correctCount: 4, questionCount: 5), QuizAttempt(correctCount: 5, questionCount: 5)]
            ),
            ReadingSession(
                finishedAt: Date(timeIntervalSince1970: 1_700_000_600),
                characterCount: 300,
                wordsPerMinute: 300,
                readingSeconds: 60,
                skippedCharacterCount: 0,
                quizAttempts: []
            ),
        ]
        let lines = ReadingHistoryCSV.make(sessions).split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.first == "finished_at,character_count,words_per_minute,reading_seconds,skipped_characters,effective_characters_per_minute,quiz_attempt,quiz_correct,quiz_questions")
        #expect(lines.count == 5) // header + 2 attempts + 1 session without quiz + trailing newline
        #expect(lines[1] == "2023-11-14T22:13:20Z,1200,400,120,200,500,1,4,5")
        #expect(lines[2] == "2023-11-14T22:13:20Z,1200,400,120,200,500,2,5,5")
        #expect(lines[3] == "2023-11-14T22:23:20Z,300,300,60,0,300,,,")
        #expect(lines[4] == "")
    }
}
