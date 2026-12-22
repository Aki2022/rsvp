import Foundation
import RSVPCore

/// Claude Code through its subscription CLI.
///
/// The request travels on stdin, never in arguments or environment variables. The CLI runs with no tools,
/// no session persistence, `--safe-mode` and `--restricted`, in a fresh empty directory, and without
/// API-billing or cloud-provider variables.
struct ClaudeCodeProvider: RSVPCore.AIProvider {
    let kind: AIProviderKind = .claudeCode

    static let arguments = [
        "--print",
        "--output-format", "text",
        "--safe-mode",
        "--restricted",
        "--no-session-persistence",
        "--tools", "",
    ]

    /// Largest stdout accepted for a summary. Diagrams and quizzes use their own limits.
    static let maximumSummaryBytes = 1_500_000
    private static let contextExceededTerms = [
        "prompt is too long", "input is too long", "request is too large",
        "maximum context length", "context window exceeded", "context length exceeded",
        "payload too large", "request entity too large",
    ]
    private static let rateLimitedTerms = ["rate limit", "usage limit", "overloaded", "quota"]
    private static let networkTerms = ["network", "connection", "socket", "dns", "timed out", "tls", "certificate"]
    private static let maximumDiagnosticBytes = 8 * 1024

    private let commandProvider: @Sendable () -> String
    private let uiLanguage: @Sendable () -> ResolvedLanguage
    private let resolver: LoginShellResolver

    /// - Parameters:
    ///   - commandProvider: The configured CLI command, read at each call. Blank uses claude.
    ///   - baseEnvironment: The environment the login shell and the CLI start from. Tests inject an isolated one.
    ///   - loginShell: The shell used to resolve the command and its environment.
    init(
        commandProvider: @escaping @Sendable () -> String,
        uiLanguage: @escaping @Sendable () -> ResolvedLanguage = { .japanese },
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        loginShell: URL = URL(fileURLWithPath: "/bin/zsh")
    ) {
        self.uiLanguage = uiLanguage
        self.commandProvider = commandProvider
        self.resolver = LoginShellResolver(loginShell: loginShell, baseEnvironment: baseEnvironment)
    }

    func availability() async -> ProviderAvailability {
        let command = configuredCommand
        do {
            _ = try await resolver.resolve(command: command)
            return .available
        } catch let error as CLICommandError {
            return .unavailable(reason: error.userMessage(uiLanguage()))
        } catch {
            return .unavailable(reason: uiLanguage() == .english ? "Could not check the Claude Code CLI." : "Claude CodeのCLIを確認できませんでした。")
        }
    }

    func generate(_ request: AIRequest) async throws -> String {
        let command = configuredCommand
        let resolved: ResolvedCLICommand
        do {
            resolved = try await resolver.resolve(command: command)
        } catch let error as CLICommandError {
            throw AIError.cliOrAuth(detail: error.userMessage(uiLanguage()), safeDiagnostic: nil)
        }

        let prompt = PromptStore.assembledRequest(
            userPrompt: request.userPrompt,
            sourceText: request.sourceText,
            feature: request.feature,
            language: request.language,
            targetQuizCount: request.targetQuizCount
        )
        let promptData = Data(prompt.utf8)
        let outputLimit = Self.maximumOutputBytes(for: request.feature)
        let workingDirectory = try makeWorkingDirectory()
        defer { CLIWorkingDirectory.remove(workingDirectory) }

        let result = try await CLIProcessRunner.runInBackground { session in
            do {
                return try CLIProcessRunner.run(
                    executable: resolved.executable,
                    arguments: Self.arguments,
                    environment: resolved.environment,
                    currentDirectory: workingDirectory,
                    standardInput: promptData,
                    standardOutputLimit: outputLimit,
                    standardErrorLimit: Self.maximumDiagnosticBytes,
                    session: session
                )
            } catch CLIProcessError.launchFailed {
                throw AIError.cliOrAuth(detail: CLICommandError.commandNotExecutable.userMessage(uiLanguage()), safeDiagnostic: nil)
            }
        }

        let output = try outputText(from: result, request: request, prompt: prompt, environment: resolved.environment)
        return try validated(output, for: request)
    }

    // MARK: - Configuration

    private var configuredCommand: String {
        let command = commandProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        return command.isEmpty ? "claude" : command
    }

    private func makeWorkingDirectory() throws -> URL {
        do {
            return try CLIWorkingDirectory.makeEmpty()
        } catch {
            throw AIError.other(uiLanguage() == .english ? "Could not create a temporary working folder." : "作業用の一時フォルダを作れませんでした。")
        }
    }

    static func maximumOutputBytes(for feature: PromptFeature) -> Int {
        switch feature {
        case .summary: maximumSummaryBytes
        case .quiz: Quiz.maximumResponseBytes
        case .diagram: DiagramHTMLValidator.maximumByteCount
        }
    }

    // MARK: - Result mapping

    /// Returns the stdout text for a successful run. Every other outcome becomes an `AIError` with a redacted diagnostic.
    private func outputText(
        from result: CLIProcessResult,
        request: AIRequest,
        prompt: String,
        environment: [String: String]
    ) throws -> String {
        let standardOutput = String(data: result.standardOutput, encoding: .utf8) ?? ""
        let standardError = String(data: result.standardError, encoding: .utf8) ?? ""
        let trimmedOutput = standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)

        let succeeded = result.status == 0
            && !result.inputFailed
            && !result.standardOutputTruncated
            && String(data: result.standardOutput, encoding: .utf8) != nil
            && !trimmedOutput.isEmpty
        if succeeded {
            return trimmedOutput
        }

        let detail = CLIDiagnostics.detail(
            providerName: "Claude Code",
            status: result.status,
            standardOutput: standardOutput,
            standardError: standardError,
            inputFailed: result.inputFailed,
            requestByteCount: prompt.utf8.count,
            standardOutputByteCount: result.standardOutputByteCount,
            standardErrorByteCount: result.standardErrorByteCount,
            authenticationContext: Self.authenticationContext(from: environment, language: uiLanguage()),
            language: uiLanguage()
        )
        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt(
            standardError,
            request: prompt,
            homeDirectory: environment["HOME"]
        )
        let safeDiagnostic = excerpt.isEmpty ? nil : excerpt

        let message = (standardError.isEmpty ? standardOutput : standardError).lowercased()
        if Self.containsAny(message, Self.contextExceededTerms) { throw AIError.contextExceeded }
        if Self.containsAny(message, Self.rateLimitedTerms) { throw AIError.rateLimited(resetAt: nil) }
        if Self.containsAny(message, Self.networkTerms) { throw AIError.networkOrTimeout }
        throw AIError.cliOrAuth(detail: detail, safeDiagnostic: safeDiagnostic)
    }

    /// Checks the output for its feature. A partial or malformed result is never returned.
    private func validated(_ output: String, for request: AIRequest) throws -> String {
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

    /// Says where the login came from, never the names or values of the variables.
    static func authenticationContext(from environment: [String: String], language: ResolvedLanguage = .japanese) -> String {
        let configDirectory = environment["CLAUDE_CONFIG_DIR"]?.isEmpty == false ? "custom" : "default"
        let hasAccessToken = environment["CLAUDE_CODE_OAUTH_TOKEN"]?.isEmpty == false
        let hasRefreshToken = environment["CLAUDE_CODE_OAUTH_REFRESH_TOKEN"]?.isEmpty == false
        let oauth: String
        switch (hasAccessToken, hasRefreshToken) {
        case (true, true): oauth = "access+refresh"
        case (true, false): oauth = "access-only"
        case (false, true): oauth = "refresh-only"
        case (false, false): oauth = "none"
        }
        return "login-zsh · config=\(configDirectory) · OAuth env=\(oauth) · Keychain=\(language == .english ? "unchecked" : "未確認")"
    }

    private static func containsAny(_ message: String, _ terms: [String]) -> Bool {
        terms.contains { message.contains($0) }
    }
}
