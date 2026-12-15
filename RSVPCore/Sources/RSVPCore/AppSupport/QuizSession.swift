import Foundation

public enum QuizAdvance: Equatable, Sendable {
    case nextQuestion
    case completed
    case unanswered
}

/// Walks through a generated quiz one question at a time: one answer per question,
/// then advance. Platform-neutral port of the app's quiz session.
public struct QuizSession: Equatable, Sendable {
    public let questions: [QuizQuestion]
    public private(set) var questionIndex = 0
    public private(set) var selectedAnswer: QuizChoice?
    public private(set) var correctAnswerCount = 0
    public private(set) var isFinished = false

    public var questionNumber: Int { questionIndex + 1 }

    public var currentQuestion: QuizQuestion? {
        guard questions.indices.contains(questionIndex), !isFinished else { return nil }
        return questions[questionIndex]
    }

    public var isLastQuestion: Bool { questionIndex + 1 == questions.count }

    public var isAnswerCorrect: Bool? {
        guard let selectedAnswer, let currentQuestion else { return nil }
        return selectedAnswer == currentQuestion.correctAnswer
    }

    public init(questions: [QuizQuestion]) {
        self.questions = questions
    }

    /// Records the answer to the current question. Returns whether it was correct,
    /// or nil when no answer can be recorded (finished, or already answered).
    public mutating func answer(_ choice: QuizChoice) -> Bool? {
        guard !isFinished, selectedAnswer == nil, let currentQuestion else { return nil }
        selectedAnswer = choice
        let isCorrect = choice == currentQuestion.correctAnswer
        if isCorrect { correctAnswerCount += 1 }
        return isCorrect
    }

    /// Moves past the answered question. Refuses (`.unanswered`) until the current question is answered.
    @discardableResult
    public mutating func advance() -> QuizAdvance {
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
