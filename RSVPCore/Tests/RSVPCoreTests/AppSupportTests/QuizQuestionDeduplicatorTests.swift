import Testing
@testable import RSVPCore

@Suite("QuizQuestionDeduplicator: merge batches, dedupe, apply count rule")
struct QuizQuestionDeduplicatorTests {
    @Test func dedupesAcrossBatchesByNormalizedQuestionText() throws {
        let first = [AppSupportFixtures.question(1), AppSupportFixtures.question(2)]
        var duplicate = AppSupportFixtures.question(1, correct: .c)
        duplicate = QuizQuestion(
            question: "  問1\n  ",
            choices: duplicate.choices,
            correctAnswer: duplicate.correctAnswer,
            explanation: "別の解説"
        )
        let second = [duplicate, AppSupportFixtures.question(3)]

        let merged = try QuizQuestionDeduplicator.merge([first, second], targetCount: 3).get()

        #expect(merged.map(\.question) == ["問1", "問2", "問3"])
        #expect(merged[0] == AppSupportFixtures.question(1), "the first occurrence is kept")
    }

    @Test func questionTextComparisonIgnoresCaseAndWhitespaceRuns() throws {
        let batches = [[
            QuizQuestion(question: "Which  Option?", choices: QuizChoices(a: "x", b: "y", c: "z"), correctAnswer: .a, explanation: "e"),
            QuizQuestion(question: "which option?", choices: QuizChoices(a: "x", b: "y", c: "z"), correctAnswer: .b, explanation: "e"),
            AppSupportFixtures.question(9),
            AppSupportFixtures.question(10),
        ]]

        let merged = try QuizQuestionDeduplicator.merge(batches, targetCount: 3).get()

        #expect(merged.count == 3)
    }

    @Test func truncatesToTargetCountKeepingOrder() throws {
        let batch = (1...12).map { AppSupportFixtures.question($0) }

        let merged = try QuizQuestionDeduplicator.merge([batch], targetCount: 5).get()

        #expect(merged.map(\.question) == ["問1", "問2", "問3", "問4", "問5"])
    }

    @Test func returnsFewerThanTargetWhenOnlyThatManyUniqueQuestionsExist() throws {
        let merged = try QuizQuestionDeduplicator.merge([[AppSupportFixtures.question(1), AppSupportFixtures.question(2), AppSupportFixtures.question(3), AppSupportFixtures.question(4)]], targetCount: 10).get()

        #expect(merged.count == 4)
    }

    @Test func fewerThanMinimumUniqueQuestionsIsInsufficient() {
        let result = QuizQuestionDeduplicator.merge(
            [[AppSupportFixtures.question(1)], [AppSupportFixtures.question(1), AppSupportFixtures.question(2)]],
            targetCount: 5
        )

        #expect(result == .failure(.insufficient(generated: 2)))
    }

    @Test func noQuestionsIsInsufficient() {
        #expect(QuizQuestionDeduplicator.merge([], targetCount: 3) == .failure(.insufficient(generated: 0)))
        #expect(QuizQuestionDeduplicator.merge([[], []], targetCount: 3) == .failure(.insufficient(generated: 0)))
    }

    @Test func exactlyMinimumUniqueQuestionsIsAccepted() throws {
        let merged = try QuizQuestionDeduplicator.merge([[AppSupportFixtures.question(1), AppSupportFixtures.question(2), AppSupportFixtures.question(3)]], targetCount: 8).get()

        #expect(merged.count == 3)
    }
}
