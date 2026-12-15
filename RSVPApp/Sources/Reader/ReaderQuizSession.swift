import Foundation
import RSVPCore

/// What the quiz area of the Reader shows.
enum ReaderQuizContent: Equatable {
    struct FinalScore: Equatable {
        let correct: Int
        let total: Int
    }

    case question(QuizQuestion, number: Int, total: Int)
    case feedback(QuizQuestion, selected: QuizChoice, isCorrect: Bool, finalScore: FinalScore?)
    case diagnostic(String)
}
