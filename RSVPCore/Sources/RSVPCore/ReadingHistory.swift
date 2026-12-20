import Foundation

public struct QuizAttempt: Codable, Equatable, Sendable {
    public let correctCount: Int
    public let questionCount: Int

    public init(correctCount: Int, questionCount: Int) {
        self.correctCount = correctCount
        self.questionCount = questionCount
    }
}

/// One finished reading session. Holds numbers only: no text, title or excerpt.
public struct ReadingSession: Codable, Equatable, Sendable {
    public let finishedAt: Date
    /// Characters of the source after URL removal.
    public let characterCount: Int
    /// The speed setting in effect when the session finished.
    public let wordsPerMinute: Int
    /// Reading time excluding pauses.
    public let readingSeconds: Double
    /// Characters skipped by seeking forward.
    public let skippedCharacterCount: Int
    /// Absent for legacy and text-only sessions.
    public let speechEnabled: Bool?
    public var quizAttempts: [QuizAttempt]

    public init(
        finishedAt: Date,
        characterCount: Int,
        wordsPerMinute: Int,
        readingSeconds: Double,
        skippedCharacterCount: Int,
        quizAttempts: [QuizAttempt],
        speechEnabled: Bool = false
    ) {
        self.finishedAt = finishedAt
        self.characterCount = characterCount
        self.wordsPerMinute = wordsPerMinute
        self.readingSeconds = readingSeconds
        self.skippedCharacterCount = skippedCharacterCount
        self.speechEnabled = speechEnabled ? true : nil
        self.quizAttempts = quizAttempts
    }

    /// Characters actually shown per minute; the measure used to evaluate effect.
    public var effectiveCharactersPerMinute: Int? {
        guard readingSeconds > 0 else { return nil }
        let shown = max(characterCount - skippedCharacterCount, 0)
        return Int((Double(shown) / readingSeconds * 60).rounded())
    }
}

public enum ReadingHistoryCSV {
    public static let header = "finished_at,character_count,words_per_minute,reading_seconds,skipped_characters,effective_characters_per_minute,quiz_attempt,quiz_correct,quiz_questions"

    /// One row per quiz attempt, or one row with empty quiz columns when there was none.
    public static func make(_ sessions: [ReadingSession]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")

        var lines = [header]
        for session in sessions {
            let prefix = [
                formatter.string(from: session.finishedAt),
                String(session.characterCount),
                String(session.wordsPerMinute),
                format(session.readingSeconds),
                String(session.skippedCharacterCount),
                session.effectiveCharactersPerMinute.map(String.init) ?? "",
            ].joined(separator: ",")

            if session.quizAttempts.isEmpty {
                lines.append(prefix + ",,,")
            } else {
                for (index, attempt) in session.quizAttempts.enumerated() {
                    lines.append(prefix + ",\(index + 1),\(attempt.correctCount),\(attempt.questionCount)")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func format(_ seconds: Double) -> String {
        seconds == seconds.rounded() ? String(Int(seconds)) : String(format: "%.1f", seconds)
    }
}
