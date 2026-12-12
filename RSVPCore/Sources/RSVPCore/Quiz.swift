import Foundation

public enum QuizChoice: String, CaseIterable, Codable, Equatable, Sendable {
    case a
    case b
    case c

    public var label: String { rawValue.uppercased() }
}

public struct QuizChoices: Codable, Equatable, Sendable {
    public let a: String
    public let b: String
    public let c: String

    public init(a: String, b: String, c: String) {
        self.a = a
        self.b = b
        self.c = c
    }

    public subscript(choice: QuizChoice) -> String {
        switch choice {
        case .a: a
        case .b: b
        case .c: c
        }
    }
}

public struct QuizQuestion: Codable, Equatable, Sendable {
    public let question: String
    public let choices: QuizChoices
    public let correctAnswer: QuizChoice
    public let explanation: String

    public init(question: String, choices: QuizChoices, correctAnswer: QuizChoice, explanation: String) {
        self.question = question
        self.choices = choices
        self.correctAnswer = correctAnswer
        self.explanation = explanation
    }
}

public enum QuizError: Error, Equatable, Sendable {
    case invalidResponse
    case tooManyQuestions
}

/// A generated quiz. Platform-neutral layer: decoding is fixed by
/// Fixtures/neutral/quiz-decoding.json.
public struct Quiz: Codable, Equatable, Sendable {
    public static let maximumQuestionCount = 10
    public static let maximumResponseBytes = 64 * 1024

    public let questions: [QuizQuestion]

    public init(questions: [QuizQuestion]) {
        self.questions = questions
    }

    /// Decodes a model's JSON output (optionally fenced as ```json) and rejects
    /// empty fields, duplicate choices, duplicate questions and more than ten questions.
    public static func decode(_ output: String) throws -> Quiz {
        let json = outputForDecoding(output)
        guard let data = json.data(using: .utf8) else { throw QuizError.invalidResponse }

        let quiz: Quiz
        do {
            quiz = try JSONDecoder().decode(Quiz.self, from: data)
        } catch {
            throw QuizError.invalidResponse
        }

        guard quiz.questions.count <= maximumQuestionCount else {
            throw QuizError.tooManyQuestions
        }

        var seenQuestions = Set<String>()
        for question in quiz.questions {
            let questionText = normalized(question.question)
            let explanation = normalized(question.explanation)
            let choices = QuizChoice.allCases.map { normalized(question.choices[$0]) }
            guard !questionText.isEmpty,
                  !explanation.isEmpty,
                  choices.allSatisfy({ !$0.isEmpty }),
                  Set(choices).count == choices.count,
                  seenQuestions.insert(questionText).inserted
            else {
                throw QuizError.invalidResponse
            }
        }

        return quiz
    }

    static func outputForDecoding(_ output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }

        let lines = trimmed.components(separatedBy: .newlines)
        guard lines.count >= 3,
              lines.first?.trimmingCharacters(in: .whitespaces) == "```json",
              lines.last?.trimmingCharacters(in: .whitespaces) == "```"
        else {
            return trimmed
        }
        return lines.dropFirst().dropLast().joined(separator: "\n")
    }

    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .lowercased()
    }
}

/// The question-count rule of SPEC-rsvp-mac-standalone-app.
public enum QuizQuestionCount {
    public static let minimumCount = 3

    public enum Outcome: Equatable, Sendable {
        /// Show this many questions (the first ones generated).
        case accept(Int)
        /// Fewer than the minimum grounded questions: show no partial quiz.
        case insufficient
    }

    /// Target count from the character count of the text after URL removal.
    public static func target(forCharacterCount count: Int) -> Int {
        switch count {
        case ..<1_000: 3
        case ..<3_000: 5
        case ..<8_000: 8
        default: 10
        }
    }

    public static func target(for source: String) -> Int {
        target(forCharacterCount: TextCleaner.removingURLs(from: source).count)
    }

    public static func outcome(target: Int, generated: Int) -> Outcome {
        guard generated >= minimumCount else { return .insufficient }
        return .accept(min(target, generated))
    }
}
