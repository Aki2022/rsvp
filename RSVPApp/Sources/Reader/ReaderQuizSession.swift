import Foundation
import RSVPCore

enum ReaderQuizAdvance: Equatable {
    case nextQuestion
    case completed
    case unanswered
}

/// Progress through a generated quiz (port of the legacy `RSVPQuizSession`).
struct ReaderQuizSession: Equatable {
    let questions: [QuizQuestion]
    private(set) var questionIndex = 0
    private(set) var selectedAnswer: QuizChoice?
    private(set) var correctAnswerCount = 0
    private(set) var isFinished = false

    var questionNumber: Int { questionIndex + 1 }
    var currentQuestion: QuizQuestion? {
        guard questions.indices.contains(questionIndex), !isFinished else { return nil }
        return questions[questionIndex]
    }
    var isLastQuestion: Bool { questionIndex + 1 == questions.count }

    init(questions: [QuizQuestion]) {
        self.questions = questions
    }

    /// Records the answer; `nil` when there is no open question or it was already answered.
    mutating func answer(_ choice: QuizChoice) -> Bool? {
        guard !isFinished, selectedAnswer == nil, let currentQuestion else { return nil }
        selectedAnswer = choice
        let isCorrect = choice == currentQuestion.correctAnswer
        if isCorrect { correctAnswerCount += 1 }
        return isCorrect
    }

    @discardableResult
    mutating func advance() -> ReaderQuizAdvance {
        guard selectedAnswer != nil else { return .unanswered }
        guard !isFinished else { return .completed }
        guard !isLastQuestion else {
            isFinished = true
            return .completed
        }

        questionIndex += 1
        selectedAnswer = nil
        return .nextQuestion
    }
}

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
