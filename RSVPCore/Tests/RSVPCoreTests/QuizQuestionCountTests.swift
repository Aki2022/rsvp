import Testing
@testable import RSVPCore

@Suite("Quiz question count (SPEC-rsvp-mac-standalone-app)")
struct QuizQuestionCountTests {
    @Test(arguments: [
        (0, 3), (999, 3),
        (1_000, 5), (2_999, 5),
        (3_000, 8), (7_999, 8),
        (8_000, 10), (50_000, 10),
    ])
    func targetCountByLength(characters: Int, expected: Int) {
        #expect(QuizQuestionCount.target(forCharacterCount: characters) == expected)
    }

    @Test func targetCountUsesTextAfterURLRemoval() {
        let text = String(repeating: "あ", count: 990) + " https://example.com/" + String(repeating: "x", count: 40)
        #expect(QuizQuestionCount.target(for: text) == 3)
    }

    @Test(arguments: [
        (target: 10, generated: 10, expected: QuizQuestionCount.Outcome.accept(10)),
        (target: 10, generated: 12, expected: .accept(10)),
        (target: 8, generated: 5, expected: .accept(5)),
        (target: 5, generated: 3, expected: .accept(3)),
        (target: 5, generated: 2, expected: .insufficient),
        (target: 3, generated: 0, expected: .insufficient),
    ])
    func outcomeForGeneratedCount(target: Int, generated: Int, expected: QuizQuestionCount.Outcome) {
        #expect(QuizQuestionCount.outcome(target: target, generated: generated) == expected)
    }
}
