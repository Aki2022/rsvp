import Foundation
@testable import RSVPCore

enum AppSupportFixtures {
    static func question(_ number: Int, correct: QuizChoice = .a) -> QuizQuestion {
        QuizQuestion(
            question: "問\(number)",
            choices: QuizChoices(a: "A\(number)", b: "B\(number)", c: "C\(number)"),
            correctAnswer: correct,
            explanation: "解説\(number)"
        )
    }

    /// A fresh directory under the system temporary folder. Tests remove it when they finish.
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-app-support-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
