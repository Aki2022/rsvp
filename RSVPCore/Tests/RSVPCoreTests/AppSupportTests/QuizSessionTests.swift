import Testing
@testable import RSVPCore

@Suite("QuizSession: one answer per question, then advance")
struct QuizSessionTests {
    @Test func startsOnFirstQuestionWithNoAnswer() {
        let session = QuizSession(questions: [AppSupportFixtures.question(1), AppSupportFixtures.question(2)])

        #expect(session.questionNumber == 1)
        #expect(session.currentQuestion == AppSupportFixtures.question(1))
        #expect(session.isLastQuestion == false)
        #expect(session.isAnswerCorrect == nil)
        #expect(session.correctAnswerCount == 0)
        #expect(session.isFinished == false)
    }

    @Test func answerReportsCorrectnessAndCountsCorrectAnswers() {
        var session = QuizSession(questions: [AppSupportFixtures.question(1, correct: .b)])

        #expect(session.answer(.a) == false)
        #expect(session.isAnswerCorrect == false)
        #expect(session.correctAnswerCount == 0)
    }

    @Test func correctAnswerIncrementsCount() {
        var session = QuizSession(questions: [AppSupportFixtures.question(1, correct: .c)])

        #expect(session.answer(.c) == true)
        #expect(session.isAnswerCorrect == true)
        #expect(session.correctAnswerCount == 1)
    }

    @Test func secondAnswerForSameQuestionIsRejected() {
        var session = QuizSession(questions: [AppSupportFixtures.question(1, correct: .a)])

        #expect(session.answer(.b) == false)
        #expect(session.answer(.a) == nil)
        #expect(session.selectedAnswer == .b)
        #expect(session.correctAnswerCount == 0)
    }

    @Test func advanceBeforeAnsweringIsRefused() {
        var session = QuizSession(questions: [AppSupportFixtures.question(1), AppSupportFixtures.question(2)])

        #expect(session.advance() == .unanswered)
        #expect(session.questionNumber == 1)
    }

    @Test func advanceMovesToNextQuestionAndClearsAnswer() {
        var session = QuizSession(questions: [AppSupportFixtures.question(1), AppSupportFixtures.question(2)])
        _ = session.answer(.a)

        #expect(session.advance() == .nextQuestion)
        #expect(session.questionNumber == 2)
        #expect(session.currentQuestion == AppSupportFixtures.question(2))
        #expect(session.selectedAnswer == nil)
        #expect(session.isLastQuestion == true)
    }

    @Test func advancingPastLastQuestionCompletesSession() {
        var session = QuizSession(questions: [AppSupportFixtures.question(1, correct: .a)])
        _ = session.answer(.a)

        #expect(session.advance() == .completed)
        #expect(session.isFinished == true)
        #expect(session.currentQuestion == nil)
        #expect(session.answer(.a) == nil)
        #expect(session.advance() == .completed)
        #expect(session.correctAnswerCount == 1)
    }

    @Test func fullRunCountsOnlyCorrectAnswers() {
        let questions = [
            AppSupportFixtures.question(1, correct: .a),
            AppSupportFixtures.question(2, correct: .b),
            AppSupportFixtures.question(3, correct: .c),
        ]
        var session = QuizSession(questions: questions)
        let picks: [QuizChoice] = [.a, .a, .c]
        for pick in picks {
            _ = session.answer(pick)
            session.advance()
        }

        #expect(session.isFinished == true)
        #expect(session.correctAnswerCount == 2)
    }

    @Test func emptySessionHasNoCurrentQuestionAndCannotAdvance() {
        var session = QuizSession(questions: [])

        #expect(session.currentQuestion == nil)
        #expect(session.isLastQuestion == false)
        #expect(session.answer(.a) == nil)
        #expect(session.advance() == .unanswered)
        #expect(session.isFinished == false)
    }
}
