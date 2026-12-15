import RSVPCore
import SwiftUI

/// Scrollable quiz question, answer feedback, or redacted diagnostic text.
struct QuizView: View {
    let content: ReaderQuizContent
    let palette: ReaderPalette
    @Environment(\.locale) private var locale

    private var bundle: Bundle {
        let lang: ResolvedLanguage = locale.identifier.lowercased().hasPrefix("ja") ? .japanese : .english
        return SettingsPresentation.bundle(for: lang)
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                switch content {
                case let .question(question, number, total):
                    questionBody(question, number: number, total: total)
                case let .feedback(question, selected, isCorrect, finalScore):
                    feedbackBody(question, selected: selected, isCorrect: isCorrect, finalScore: finalScore)
                case let .diagnostic(text):
                    Text("reader.quiz.diagnosticHeading")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Text(verbatim: text)
                        .font(.system(size: 18))
                        .foregroundStyle(palette.primaryText)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollIndicators(.automatic)
    }

    @ViewBuilder
    private func questionBody(_ question: QuizQuestion, number: Int, total: Int) -> some View {
        Text(String(format: String(localized: "reader.quiz.progress", bundle: bundle), number, total))
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(palette.secondaryText)
        Text(verbatim: question.question)
            .font(.system(size: 32, weight: .bold))
            .foregroundStyle(palette.primaryText)
        ForEach(QuizChoice.allCases, id: \.self) { choice in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: choice.label)
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(palette.focus)
                Text(verbatim: question.choices[choice])
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(palette.primaryText)
            }
        }
    }

    @ViewBuilder
    private func feedbackBody(
        _ question: QuizQuestion,
        selected: QuizChoice,
        isCorrect: Bool,
        finalScore: ReaderQuizContent.FinalScore?
    ) -> some View {
        Text(isCorrect ? LocalizedStringKey("reader.quiz.correct") : LocalizedStringKey("reader.quiz.incorrect"))
            .font(.system(size: 36, weight: .bold))
            .foregroundStyle(isCorrect ? Color.green : palette.focus)
        Text(String(
            format: String(localized: "reader.quiz.correctAnswer", bundle: bundle),
            question.correctAnswer.label,
            question.choices[question.correctAnswer]
        ))
        .font(.system(size: 25, weight: .semibold))
        .foregroundStyle(palette.primaryText)
        if !isCorrect {
            Text(String(
                format: String(localized: "reader.quiz.yourAnswer", bundle: bundle),
                selected.label,
                question.choices[selected]
            ))
            .font(.system(size: 23, weight: .medium))
            .foregroundStyle(palette.primaryText)
        }
        Text("reader.quiz.explanation")
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(palette.secondaryText)
        Text(verbatim: question.explanation)
            .font(.system(size: 23))
            .foregroundStyle(palette.primaryText)
        if let finalScore {
            Text(String(
                format: String(localized: "reader.quiz.score", bundle: bundle),
                finalScore.correct,
                finalScore.total
            ))
            .font(.system(size: 25, weight: .bold))
            .foregroundStyle(palette.focus)
        }
    }
}
