import Foundation
import RSVPCore

/// Numbers the History window shows, derived from the stored sessions. Pure and testable.
struct ReadingHistorySummary: Equatable, Sendable {
    /// One point of the speed trend, one per session.
    struct SpeedPoint: Identifiable, Equatable, Sendable {
        let id: Int
        let finishedAt: Date
        let wordsPerMinute: Int
        let effectiveCharactersPerMinute: Int?
    }

    /// One point of the quiz trend, one per quiz attempt.
    struct QuizPoint: Identifiable, Equatable, Sendable {
        let id: Int
        let finishedAt: Date
        let correctCount: Int
        let questionCount: Int

        var accuracy: Double {
            Double(correctCount) / Double(questionCount)
        }
    }

    let totalSessions: Int
    let averageEffectiveCharactersPerMinute: Int?
    let averageWordsPerMinute: Int?
    /// Accuracy (0...1) of the most recent quiz attempt, or `nil` when no quiz was taken.
    let latestQuizAccuracy: Double?
    let speedPoints: [SpeedPoint]
    let quizPoints: [QuizPoint]

    init(sessions: [ReadingSession]) {
        totalSessions = sessions.count
        speedPoints = sessions.enumerated().map { offset, session in
            SpeedPoint(
                id: offset,
                finishedAt: session.finishedAt,
                wordsPerMinute: session.wordsPerMinute,
                effectiveCharactersPerMinute: session.effectiveCharactersPerMinute
            )
        }
        averageEffectiveCharactersPerMinute = Self.average(sessions.compactMap(\.effectiveCharactersPerMinute))
        averageWordsPerMinute = Self.average(sessions.map(\.wordsPerMinute))

        var points: [QuizPoint] = []
        for session in sessions {
            for attempt in session.quizAttempts where attempt.questionCount > 0 {
                points.append(QuizPoint(
                    id: points.count,
                    finishedAt: session.finishedAt,
                    correctCount: attempt.correctCount,
                    questionCount: attempt.questionCount
                ))
            }
        }
        quizPoints = points
        latestQuizAccuracy = points.last?.accuracy
    }

    /// Mean of `values`, rounded to the nearest integer; `nil` when there are none.
    private static func average(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let total = values.reduce(0, +)
        return Int((Double(total) / Double(values.count)).rounded())
    }
}
