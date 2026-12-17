import Foundation
import FoundationModels
import RSVPCore

/// One generated question. Guided generation guarantees the shape (three choices, one answer letter
/// from a fixed set); `AFMQuizValidation` applies the app's own quiz rules afterwards.
@Generable(description: "One multiple-choice comprehension question about the text.")
struct AFMQuizQuestionOutput {
    @Guide(description: "The question. It must be answerable from the text alone.")
    var question: String

    @Guide(description: "Choice a.")
    var choiceA: String

    @Guide(description: "Choice b. It must differ from the other choices.")
    var choiceB: String

    @Guide(description: "Choice c. It must differ from the other choices.")
    var choiceC: String

    @Guide(description: "The letter of the single correct choice.", .anyOf(["a", "b", "c"]))
    var correctAnswer: String

    @Guide(description: "A one or two sentence explanation that points to the text.")
    var explanation: String
}

@Generable(description: "Comprehension questions generated from the given text only.")
struct AFMQuizOutput {
    @Guide(description: "Questions about the text. Fewer is fine when the text supports fewer.", .maximumCount(10))
    var questions: [AFMQuizQuestionOutput]
}

extension AFMQuizQuestionOutput {
    /// nil when the answer letter is not one of a, b, c.
    var quizQuestion: QuizQuestion? {
        guard let answer = QuizChoice(rawValue: correctAnswer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
            return nil
        }
        return QuizQuestion(
            question: question,
            choices: QuizChoices(a: choiceA, b: choiceB, c: choiceC),
            correctAnswer: answer,
            explanation: explanation
        )
    }
}

extension AFMQuizOutput {
    /// The questions that convert cleanly, in order, capped at `limit`. Rule checks come later.
    func candidateQuestions(limit: Int) -> [QuizQuestion] {
        Array(questions.compactMap(\.quizQuestion).prefix(max(0, limit)))
    }
}

/// Applies the shared `Quiz` rules (non-empty fields, three distinct choices) so no provider invents its own.
enum AFMQuizValidation {
    /// Keeps the questions that pass `Quiz.decode` on their own. Duplicates across questions are the
    /// merge step's job, so each question is checked alone.
    static func validQuestions(_ questions: [QuizQuestion]) -> [QuizQuestion] {
        questions.filter { question in
            guard let json = encode(Quiz(questions: [question])) else { return false }
            return (try? Quiz.decode(json)) != nil
        }
    }

    /// The final quiz as the JSON every provider returns, validated by `Quiz.decode`.
    static func validatedJSON(for questions: [QuizQuestion]) throws -> String {
        guard let json = encode(Quiz(questions: questions)) else { throw QuizError.invalidResponse }
        _ = try Quiz.decode(json)
        return json
    }

    private static func encode(_ quiz: Quiz) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(quiz) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
