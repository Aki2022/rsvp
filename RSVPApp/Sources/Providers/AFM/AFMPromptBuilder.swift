import Foundation
import RSVPCore

enum AFMSummaryStage: Equatable, Sendable {
    /// The whole text in one call.
    case single
    /// One section of a longer text.
    case partial
    /// Partial summaries of one text, merged into a single summary.
    case combine
}

/// Builds the instructions sent to the model: the editable content prompt first, then the output
/// contract the app owns (so the shape is the same whichever provider answers).
enum AFMPromptBuilder {
    /// The output contract is the shared `PromptStore.formatContract`, so every provider is told the same thing.
    static func summaryInstructions(userPrompt: String, language: ResolvedLanguage, stage: AFMSummaryStage) -> String {
        let task: String
        switch (language, stage) {
        case (_, .single):
            task = ""
        case (.japanese, .partial):
            task = "これは長い文章の一部分です。この部分の要点だけを簡潔にまとめてください。"
        case (.japanese, .combine):
            task = "以下は同じ文章を部分ごとに要約したものです。重複を除き、全体を 1 つの要約にまとめてください。"
        case (.english, .partial):
            task = "This is one part of a longer text. Summarize only the key points of this part, concisely."
        case (.english, .combine):
            task = "The following are summaries of consecutive parts of the same text. Remove repetition and merge them into one summary of the whole."
        }
        let contract = PromptStore.formatContract(for: .summary, language: language, targetQuizCount: 0)
        return join([userPrompt, task, contract])
    }

    /// Not `PromptStore.formatContract(.quiz)`: that contract asks for exactly N questions as JSON text. Here the
    /// shape is enforced by guided generation, and a section must be allowed to return fewer questions
    /// than asked, because a section that cannot support N grounded questions must not invent them.
    static func quizInstructions(userPrompt: String, language: ResolvedLanguage, maximumQuestions: Int) -> String {
        let contract: String
        switch language {
        case .japanese:
            contract = """
            出力形式: 本文だけを根拠に、理解を確かめる 3 択（a・b・c）の問題を最大 \(maximumQuestions) 問作る。\
            本文に根拠のある別々の問題だけを作り、根拠が足りなければ問題数を減らす。\
            正解は 1 つで、3 つの選択肢は互いに異なる内容にする。各問に短い解説をつける。\
            問題・選択肢・解説は日本語で書き、URL は使わない。
            """
        case .english:
            contract = """
            Output format: write at most \(maximumQuestions) three-choice (a, b, c) comprehension questions based only on the text. \
            Ask only distinct questions the text supports, and write fewer if the text supports fewer. \
            Exactly one choice is correct and the three choices must differ. Give each question a short explanation. \
            Write the questions, choices and explanations in English and use no URLs.
            """
        }
        return join([userPrompt, contract])
    }

    static func diagramInstructions(userPrompt: String, language: ResolvedLanguage) -> String {
        join([userPrompt, PromptStore.formatContract(for: .diagram, language: language, targetQuizCount: 0)])
    }

    private static func join(_ parts: [String]) -> String {
        parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}

/// Short developer-facing messages carried by `AIError.other` and by availability reasons.
enum AFMMessages {
    enum DiagramDecline: Equatable, Sendable {
        case cloudSendingOff
        case consentDeclined
        case needsMacOS27
        case missingCloudEntitlement
        case cloudUnavailable(String)
    }

    static func diagramDeclined(_ reason: DiagramDecline, language: ResolvedLanguage) -> String {
        switch (language, reason) {
        case (.japanese, .cloudSendingOff):
            return "図解は端末内モデルでは作れません。設定でクラウドモデルへの送信をオンにするか、別の接続先を選んでください。"
        case (.english, .cloudSendingOff):
            return "Diagrams cannot be made by the on-device model. Turn on sending to the cloud model in settings, or choose another provider."
        case (.japanese, .consentDeclined):
            return "クラウドモデルへの送信に同意がないため、図解は作りませんでした。本文は端末の外に送っていません。"
        case (.english, .consentDeclined):
            return "Sending to the cloud model was not approved, so no diagram was made. Nothing was sent off this device."
        case (.japanese, .needsMacOS27):
            return "図解にはクラウドモデルが必要ですが、macOS 27 以降でだけ使えます。別の接続先を選んでください。"
        case (.english, .needsMacOS27):
            return "Diagrams need the cloud model, which requires macOS 27 or later. Choose another provider."
        case (.japanese, .missingCloudEntitlement):
            return "この配布版では Apple のクラウドモデルを利用できないため、図解は作れません。設定画面で Claude Code または Codex を選んで使ってください。"
        case (.english, .missingCloudEntitlement):
            return "Diagrams are unavailable because this build does not include Apple's cloud model entitlement. Choose Claude Code or Codex in Settings to generate diagrams."
        case (.japanese, .cloudUnavailable(let detail)):
            return "図解に必要なクラウドモデルが今は使えません（\(detail)）。"
        case (.english, .cloudUnavailable(let detail)):
            return "The cloud model needed for diagrams is unavailable right now (\(detail))."
        }
    }

    static func insufficientQuestions(generated: Int, language: ResolvedLanguage) -> String {
        switch language {
        case .japanese:
            return "本文に根拠のある別々の問題が \(QuizQuestionCount.minimumCount) 問に届かなかったため（\(generated) 問）、クイズは作りませんでした。"
        case .english:
            return "Fewer than \(QuizQuestionCount.minimumCount) distinct grounded questions could be made (\(generated)), so no quiz was made."
        }
    }

    static func invalidQuiz(language: ResolvedLanguage) -> String {
        switch language {
        case .japanese: return "生成されたクイズが形式の検査に通りませんでした。"
        case .english: return "The generated quiz did not pass validation."
        }
    }

    static func invalidDiagram(_ error: DiagramHTMLError, language: ResolvedLanguage) -> String {
        switch language {
        case .japanese: return "生成された図解が検査に通りませんでした（\(error)）。"
        case .english: return "The generated diagram did not pass validation (\(error))."
        }
    }

    static func emptyOutput(language: ResolvedLanguage) -> String {
        switch language {
        case .japanese: return "モデルの出力が空でした。"
        case .english: return "The model returned no text."
        }
    }

    static func emptySource(language: ResolvedLanguage) -> String {
        switch language {
        case .japanese: return "本文が空です。"
        case .english: return "The text is empty."
        }
    }

    static func cloudCallCeiling(language: ResolvedLanguage) -> String {
        switch language {
        case .japanese: return "クラウドモデルの呼び出し回数の上限に達しました。"
        case .english: return "The cloud model call ceiling was reached."
        }
    }

    static func onDeviceUnavailable(_ availability: AFMOnDeviceAvailability, language: ResolvedLanguage) -> String {
        switch (language, availability) {
        case (.japanese, .deviceNotEligible):
            return "この Mac は Apple Intelligence に対応していません。"
        case (.english, .deviceNotEligible):
            return "This Mac does not support Apple Intelligence."
        case (.japanese, .appleIntelligenceNotEnabled):
            return "Apple Intelligence がオフです。システム設定でオンにしてください。"
        case (.english, .appleIntelligenceNotEnabled):
            return "Apple Intelligence is turned off. Turn it on in System Settings."
        case (.japanese, .modelNotReady):
            return "端末内モデルを準備中です。しばらくしてからもう一度お試しください。"
        case (.english, .modelNotReady):
            return "The on-device model is still getting ready. Try again in a while."
        case (.japanese, _):
            return "端末内モデルが今は使えません。"
        case (.english, _):
            return "The on-device model is unavailable right now."
        }
    }
}
