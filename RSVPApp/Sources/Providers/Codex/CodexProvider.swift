import Foundation
import RSVPCore

/// Uses the user's Codex subscription with a disposable configuration and no model shell tools.
struct CodexProvider: RSVPCore.AIProvider {
    let kind: AIProviderKind = .codex
    private let commandProvider: @Sendable () -> String
    private let uiLanguage: @Sendable () -> ResolvedLanguage
    private let resolver: CodexLoginShellResolver

    init(
        commandProvider: @escaping @Sendable () -> String,
        uiLanguage: @escaping @Sendable () -> ResolvedLanguage = { .japanese },
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        loginShell: URL = URL(fileURLWithPath: "/bin/zsh")
    ) {
        self.uiLanguage = uiLanguage
        self.commandProvider = commandProvider
        resolver = CodexLoginShellResolver(loginShell: loginShell, baseEnvironment: baseEnvironment)
    }

    func availability() async -> ProviderAvailability {
        do {
            _ = try await resolver.resolve(command: configuredCommand)
            return .available
        } catch let error as CLICommandError {
            return .unavailable(reason: error.userMessage(uiLanguage()))
        } catch {
            return .unavailable(reason: uiLanguage() == .english ? "Could not check the Codex CLI." : "CodexのCLIを確認できませんでした。")
        }
    }

    func generate(_ request: AIRequest) async throws -> String {
        let resolved: ResolvedCLICommand
        do {
            resolved = try await resolver.resolve(command: configuredCommand)
        } catch let error as CLICommandError {
            throw AIError.cliOrAuth(detail: error.userMessage(uiLanguage()), safeDiagnostic: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AIError.cliOrAuth(detail: CLICommandError.resolutionFailed.userMessage(uiLanguage()), safeDiagnostic: nil)
        }

        let prompt = PromptStore.assembledRequest(
            userPrompt: request.userPrompt, sourceText: request.sourceText, feature: request.feature,
            language: request.language, targetQuizCount: request.targetQuizCount
        )
        return try await CLIProcessRunner.runInBackground { session in
            guard !session.isCancelled else { throw CancellationError() }
            let isolation: CodexIsolation
            do {
                isolation = try CodexIsolation(resolved: resolved)
            } catch {
                throw AIError.other(uiLanguage() == .english ? "Could not prepare a temporary folder for Codex." : "Codexの実行用一時フォルダを準備できませんでした。")
            }
            defer { isolation.remove() }

            let result: CLIProcessResult
            do {
                result = try CLIProcessRunner.run(
                    executable: resolved.executable, arguments: isolation.arguments, environment: isolation.environment,
                    currentDirectory: isolation.workingDirectory, standardInput: Data(prompt.utf8),
                    // JSON escapes a byte into at most six ASCII bytes. Allow room for event metadata.
                    standardOutputLimit: Self.maximumOutputBytes(for: request.feature) * 6 + 64 * 1024,
                    standardErrorLimit: 8 * 1024, session: session
                )
            } catch CLIProcessError.launchFailed {
                throw AIError.cliOrAuth(detail: CLICommandError.commandNotExecutable.userMessage(uiLanguage()), safeDiagnostic: nil)
            }
            let output = try outputText(
                from: result, request: request, prompt: prompt, resolved: resolved, isolation: isolation
            )
            return try validate(output, for: request)
        }
    }

    private var configuredCommand: String {
        let command = commandProvider()
        return command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "codex" : command
    }

    private static func maximumOutputBytes(for feature: PromptFeature) -> Int {
        switch feature {
        case .summary: 1_500_000
        case .quiz: Quiz.maximumResponseBytes
        case .diagram: DiagramHTMLValidator.maximumByteCount
        }
    }

    private func outputText(
        from result: CLIProcessResult, request: AIRequest, prompt: String,
        resolved: ResolvedCLICommand, isolation: CodexIsolation
    ) throws -> String {
        if result.standardOutputTruncated {
            throw AIError.other(uiLanguage() == .english ? "Codex output exceeded the size limit." : "Codexの出力がサイズ上限を超えました。")
        }
        let decoder = JSONDecoder()
        let events = result.standardOutput.split(separator: 0x0A).map { try? decoder.decode(Event.self, from: $0) }
        let stderr = String(data: result.standardError, encoding: .utf8) ?? ""
        let eventErrors = events.compactMap { event in
            switch event?.type {
            case "error": event?.message
            case "turn.failed": event?.error?.message
            default: nil
            }
        }.joined(separator: "\n")
        if result.status == 0, !result.inputFailed, events.allSatisfy({ $0 != nil }),
           events.last.flatMap({ $0 })?.type == "turn.completed",
           let final = events.reversed().compactMap({ $0?.finalMessage }).first {
            guard final.utf8.count <= Self.maximumOutputBytes(for: request.feature) else {
                throw AIError.other(uiLanguage() == .english ? "Codex output exceeded the size limit." : "Codexの出力がサイズ上限を超えました。")
            }
            let output = final.trimmingCharacters(in: .whitespacesAndNewlines)
            if !output.isEmpty { return output }
        }

        let errorText = [eventErrors, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        let privateValues = [
            TextCleaner.removingURLs(from: request.sourceText), request.sourceText,
            request.userPrompt.trimmingCharacters(in: .whitespacesAndNewlines), prompt,
            resolved.executable.path, resolved.environment["HOME"] ?? "", resolved.environment["CODEX_HOME"] ?? "",
        ].filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        let sanitized = privateValues.reduce(errorText) { text, value in
            text.replacingOccurrences(of: value, with: "<伏せました>")
        }
        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt(
            sanitized, request: prompt, homeDirectory: isolation.environment["HOME"]
        )
        let detail = CLIDiagnostics.detail(
            providerName: "Codex", status: result.status, standardOutput: "", standardError: sanitized,
            inputFailed: result.inputFailed, requestByteCount: prompt.utf8.count,
            standardOutputByteCount: result.standardOutputByteCount,
            standardErrorByteCount: result.standardErrorByteCount,
            authenticationContext: uiLanguage() == .english
                ? (isolation.hasOAuthFile ? "OAuth file present" : "No OAuth file")
                : (isolation.hasOAuthFile ? "OAuthファイルあり" : "OAuthファイルなし"),
            language: uiLanguage()
        )
        let message = sanitized.lowercased()
        if result.status != 0, !result.inputFailed {
            if ["context length", "context window exceeded", "prompt is too long", "payload too large"].contains(where: message.contains) {
                throw AIError.contextExceeded
            }
            if ["rate limit", "usage limit", "usage_limit_reached", "overloaded", "quota"].contains(where: message.contains) {
                throw AIError.rateLimited(resetAt: nil)
            }
            if ["network", "connection", "socket", "dns", "timed out", "tls", "certificate"].contains(where: message.contains) {
                throw AIError.networkOrTimeout
            }
        }
        throw AIError.cliOrAuth(detail: detail, safeDiagnostic: excerpt.isEmpty ? nil : excerpt)
    }

    private struct Event: Decodable {
        struct Item: Decodable {
            let type: String
            let phase: String?
            let text: String?
        }

        struct Failure: Decodable {
            let message: String
        }

        let type: String
        let item: Item?
        let message: String?
        let error: Failure?

        var finalMessage: String? {
            guard type == "item.completed", let item, item.type == "agent_message",
                  item.phase == nil || item.phase == "final_answer"
            else { return nil }
            return item.text
        }
    }

    private func validate(_ output: String, for request: AIRequest) throws -> String {
        switch request.feature {
        case .summary:
            return output
        case .diagram:
            do {
                return try DiagramHTMLValidator.prepare(output)
            } catch {
                throw AIError.other(uiLanguage() == .english ? "The diagram format is invalid." : "図解の形式が正しくないため表示できませんでした。")
            }
        case .quiz:
            let quiz: Quiz
            do {
                quiz = try Quiz.decode(output)
            } catch {
                throw AIError.other(uiLanguage() == .english ? "The quiz format is invalid." : "クイズの形式が正しくないため表示できませんでした。")
            }
            switch QuizQuestionCount.outcome(target: request.targetQuizCount, generated: quiz.questions.count) {
            case .insufficient:
                throw AIError.other(uiLanguage() == .english ? "Too few questions were supported by the text to make a quiz." : "本文に根拠のある問題が足りないため、クイズを作れませんでした。")
            case .accept(let count):
                let limited = Quiz(questions: Array(quiz.questions.prefix(count)))
                guard let data = try? JSONEncoder().encode(limited) else {
                    throw AIError.other(uiLanguage() == .english ? "The quiz format is invalid." : "クイズの形式が正しくないため表示できませんでした。")
                }
                return String(decoding: data, as: UTF8.self)
            }
        }
    }
}
