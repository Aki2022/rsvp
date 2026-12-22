import Foundation
import RSVPCore

/// The window of the model a pipeline step runs on, plus the margin applied to token estimates.
struct AFMTargetBudget: Equatable, Sendable {
    let target: AFMModelTarget
    let contextSize: Int
    let safetyFactor: Double
}

/// Runs one request on one model: a single call when the text fits, otherwise split, generate per
/// section, then combine. Splitting is also the recovery when a call reports `contextExceeded`
/// even though the estimate said it fit.
///
/// Quiz sections are always cut from the original text; a quiz is never built from a summary.
struct AFMPipeline {
    let backend: any AFMBackend
    let usage: AFMUsageCounter
    let configuration: AFMConfiguration
    let request: AIRequest
    /// Measured tokens per character of the whole source; sizes sections before they are verified.
    let tokensPerCharacter: Double
    var messageLanguage: ResolvedLanguage = .japanese

    private var language: ResolvedLanguage { request.language }

    // MARK: - Summary

    func summarize(_ text: String, stage: AFMSummaryStage = .single, budget: AFMTargetBudget, depth: Int = 0) async throws -> String {
        try Task.checkCancellation()
        let instructions = AFMPromptBuilder.summaryInstructions(userPrompt: request.userPrompt, language: language, stage: stage)
        let headroom = configuration.outputHeadroom(feature: .summary, target: budget.target, questionCount: 0)

        if try await fits(instructions: instructions, source: text, headroom: headroom, budget: budget) {
            do {
                return try nonEmpty(try await callText(instructions: instructions, prompt: text, target: budget.target))
            } catch AIError.contextExceeded {
                // The estimate was too optimistic: fall through and split.
            }
        }

        let sections = try await split(text, instructions: instructions, headroom: headroom, budget: budget, depth: depth)
        var partials: [String] = []
        for section in sections {
            partials.append(try await summarize(section, stage: .partial, budget: budget, depth: depth + 1))
        }
        return try await combine(partials, budget: budget)
    }

    /// Merges partial summaries. When they still do not fit together they are merged in batches,
    /// round after round, until one call can produce the final text.
    private func combine(_ partials: [String], budget: AFMTargetBudget) async throws -> String {
        let instructions = AFMPromptBuilder.summaryInstructions(userPrompt: request.userPrompt, language: language, stage: .combine)
        let headroom = configuration.outputHeadroom(feature: .summary, target: budget.target, questionCount: 0)
        var current = partials
        var round = 0

        while true {
            try Task.checkCancellation()
            let joined = current.joined(separator: "\n\n")
            if try await fits(instructions: instructions, source: joined, headroom: headroom, budget: budget) {
                return try nonEmpty(try await callText(instructions: instructions, prompt: joined, target: budget.target))
            }

            round += 1
            guard round <= configuration.maximumReduceRounds, current.count > 1 else {
                throw AIError.contextExceeded
            }

            var batches: [[String]] = []
            var batch: [String] = []
            for summary in current {
                if batch.isEmpty {
                    batch = [summary]
                    continue
                }
                let candidate = (batch + [summary]).joined(separator: "\n\n")
                if try await fits(instructions: instructions, source: candidate, headroom: headroom, budget: budget) {
                    batch.append(summary)
                } else {
                    batches.append(batch)
                    batch = [summary]
                }
            }
            if !batch.isEmpty { batches.append(batch) }

            // Without a smaller list the next round could never end.
            guard batches.count < current.count else { throw AIError.contextExceeded }

            var reduced: [String] = []
            for group in batches {
                if group.count == 1 {
                    reduced.append(group[0])
                } else {
                    reduced.append(try nonEmpty(try await callText(
                        instructions: instructions,
                        prompt: group.joined(separator: "\n\n"),
                        target: budget.target
                    )))
                }
            }
            current = reduced
        }
    }

    // MARK: - Quiz

    /// Candidate questions per source section. `count` is the most questions asked of each call.
    func quizBatches(_ text: String, count: Int, budget: AFMTargetBudget, depth: Int = 0) async throws -> [[QuizQuestion]] {
        try Task.checkCancellation()
        let instructions = AFMPromptBuilder.quizInstructions(userPrompt: request.userPrompt, language: language, maximumQuestions: count)
        let headroom = configuration.outputHeadroom(feature: .quiz, target: budget.target, questionCount: count)

        if try await fits(instructions: instructions, source: text, headroom: headroom, budget: budget) {
            do {
                return [try await callQuiz(instructions: instructions, prompt: text, count: count, target: budget.target)]
            } catch AIError.contextExceeded {
                // Fall through and split.
            }
        }

        let sections = try await split(text, instructions: instructions, headroom: headroom, budget: budget, depth: depth)
        let perSection = questionsPerSection(total: count, sections: sections.count)
        var batches: [[QuizQuestion]] = []
        for section in sections {
            batches.append(contentsOf: try await quizBatches(section, count: perSection, budget: budget, depth: depth + 1))
        }
        return batches
    }

    /// Asks a little beyond an even share so duplicates across sections can be dropped without
    /// ending up short, while staying small enough that sections are not pushed into inventing questions.
    func questionsPerSection(total: Int, sections: Int) -> Int {
        let share = Int((Double(total) / Double(max(1, sections))).rounded(.up)) + 1
        return min(configuration.maximumQuestionsPerSection, max(2, share))
    }

    // MARK: - Diagram

    func diagram(_ text: String, budget: AFMTargetBudget) async throws -> String {
        try Task.checkCancellation()
        let instructions = AFMPromptBuilder.diagramInstructions(userPrompt: request.userPrompt, language: language)
        let headroom = configuration.outputHeadroom(feature: .diagram, target: budget.target, questionCount: 0)
        // A diagram is one document, so it is never split: too long is an error.
        guard try await fits(instructions: instructions, source: text, headroom: headroom, budget: budget) else {
            throw AIError.contextExceeded
        }
        let output = try nonEmpty(try await callText(instructions: instructions, prompt: text, target: budget.target))
        do {
            _ = try DiagramHTMLValidator.prepare(output)
        } catch let error as DiagramHTMLError {
            throw AIError.other(AFMMessages.invalidDiagram(error, language: messageLanguage))
        }
        return output
    }

    // MARK: - Calls

    private func callText(instructions: String, prompt: String, target: AFMModelTarget) async throws -> String {
        try Task.checkCancellation()
        guard usage.reserve(target) else {
            throw AIError.other(AFMMessages.cloudCallCeiling(language: messageLanguage))
        }
        do {
            return try await backend.generateText(AFMGenerationRequest(instructions: instructions, prompt: prompt, target: target))
        } catch {
            throw map(error, target: target)
        }
    }

    private func callQuiz(instructions: String, prompt: String, count: Int, target: AFMModelTarget) async throws -> [QuizQuestion] {
        try Task.checkCancellation()
        guard usage.reserve(target) else {
            throw AIError.other(AFMMessages.cloudCallCeiling(language: messageLanguage))
        }
        let questions: [QuizQuestion]
        do {
            questions = try await backend.generateQuiz(
                AFMGenerationRequest(instructions: instructions, prompt: prompt, target: target),
                maximumQuestionCount: count
            )
        } catch {
            throw map(error, target: target)
        }
        return AFMQuizValidation.validQuestions(Array(questions.prefix(count)))
    }

    private func map(_ error: Error, target: AFMModelTarget) -> Error {
        let mapped = AFMErrorMapper.map(error, target: target)
        // A cancelled task can surface as any error type from the model stack.
        return Task.isCancelled && !(mapped is CancellationError) ? CancellationError() : mapped
    }

    private func nonEmpty(_ output: String) throws -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIError.other(AFMMessages.emptyOutput(language: messageLanguage)) }
        return trimmed
    }

    // MARK: - Budgeting

    private func countTokens(_ text: String) async throws -> Int {
        try Task.checkCancellation()
        do {
            return try await backend.onDeviceTokenCount(text)
        } catch {
            let mapped = map(error, target: .onDevice)
            if let aiError = mapped as? AIError, aiError == .contextExceeded {
                // The counter refused a text that is far too large; it certainly does not fit.
                return AFMTokenEstimator.estimate(text)
            }
            throw mapped
        }
    }

    private func estimatedTokens(_ text: String, budget: AFMTargetBudget) async throws -> Int {
        Int((Double(try await countTokens(text)) * budget.safetyFactor).rounded(.up))
    }

    private func fits(instructions: String, source: String, headroom: Int, budget: AFMTargetBudget) async throws -> Bool {
        let prompt = try await estimatedTokens(instructions + "\n\n" + source, budget: budget)
        return prompt + headroom <= budget.contextSize
    }

    /// Cuts `text` into at least two sections that should each fit, using the measured token density.
    /// Sections are verified when they are processed, so an estimate error is corrected by splitting again.
    private func split(_ text: String, instructions: String, headroom: Int, budget: AFMTargetBudget, depth: Int) async throws -> [String] {
        guard depth < configuration.maximumSplitDepth,
              text.count >= configuration.minimumSplittableCharacters
        else {
            throw AIError.contextExceeded
        }

        let overhead = try await estimatedTokens(instructions, budget: budget)
        let available = budget.contextSize - headroom - overhead
        guard available > 64 else { throw AIError.contextExceeded }

        let density = max(tokensPerCharacter, 0.05) * budget.safetyFactor
        let byBudget = Int((Double(available) / density * configuration.sectionFillRatio).rounded(.down))
        // Never larger than half the text, so a text that merely overflows still ends up as two balanced sections.
        let maxCharacters = max(1, min(byBudget, (text.count + 1) / 2))

        let sections = TextSectionSplitter.split(text, maxCharactersPerSection: maxCharacters)
        guard sections.count >= 2 else { throw AIError.contextExceeded }
        return sections
    }
}
