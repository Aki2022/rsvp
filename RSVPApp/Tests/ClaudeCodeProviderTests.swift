import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

/// Unit tests run a fake `claude` script and an isolated login shell (ZDOTDIR). No test calls the real CLI or a model.
/// The live test is opt-in and is skipped unless RSVP_RUN_CLAUDE_LIVE_TEST=1 is set.
final class ClaudeCodeProviderTests: XCTestCase {
    private let fakeCommandName = "fake-claude"
    private let syntheticKey = ["sk", "ant", "api03", "TESTONLY0000000000"].joined(separator: "-")
    private let forbiddenVariables = [
        "ANTHROPIC_API_KEY",
        "CLAUDE_CODE_USE_BEDROCK",
        "CLAUDE_CODE_USE_VERTEX",
        "CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST",
        "AWS_BEARER_TOKEN_BEDROCK",
    ]

    // MARK: - Command validation

    func testCommandValidationRejectsEmptyNewlinesSpacesAndInjection() {
        let rejected = [
            "",
            " ",
            "claude --help",
            "claude\n--help",
            "claude\r",
            "claude\0",
            "claude; rm -rf ~",
            "$(whoami)",
            "claude`id`",
            "../claude",
            "~/bin/claude",
            "-claude",
        ]
        for command in rejected {
            XCTAssertThrowsError(try LoginShellResolver.validateCommand(command), "accepted: \(command.debugDescription)") { error in
                XCTAssertEqual(error as? CLICommandError, .invalidCommand, command.debugDescription)
            }
        }
    }

    func testCommandValidationAcceptsBareNameAndExecutableAbsolutePath() throws {
        XCTAssertNoThrow(try LoginShellResolver.validateCommand("claude"))
        XCTAssertNoThrow(try LoginShellResolver.validateCommand("claude2"))
        XCTAssertNoThrow(try LoginShellResolver.validateCommand("claude-code_1.0+x"))

        let script = try makeTemporaryDirectory().appendingPathComponent("tool")
        try writeScript("#!/bin/sh\nexit 0\n", to: script)
        XCTAssertNoThrow(try LoginShellResolver.validateCommand(script.path))
    }

    func testCommandValidationReportsMissingAndNonExecutableAbsolutePaths() throws {
        let directory = try makeTemporaryDirectory()
        let plainFile = directory.appendingPathComponent("not-executable")
        try Data("text".utf8).write(to: plainFile)
        XCTAssertThrowsError(try LoginShellResolver.validateCommand(plainFile.path)) { error in
            XCTAssertEqual(error as? CLICommandError, .commandNotExecutable)
        }
        XCTAssertThrowsError(try LoginShellResolver.validateCommand(directory.appendingPathComponent("missing").path)) { error in
            XCTAssertEqual(error as? CLICommandError, .commandNotExecutable)
        }
    }

    // MARK: - Environment sanitizing

    func testSubscriptionOnlyClaudeEnvironmentRemovesBillingAndProviderVariables() {
        let environment = [
            "PATH": "/usr/bin",
            "HOME": "/home/test",
            "CLAUDE_CODE_OAUTH_TOKEN": "token",
            "ANTHROPIC_API_KEY": syntheticKey,
            "ANTHROPIC_BASE_URL": "https://example.test",
            "CLAUDE_CODE_USE_BEDROCK": "1",
            "CLAUDE_CODE_USE_VERTEX": "1",
            "CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST": "1",
            "AWS_BEARER_TOKEN_BEDROCK": syntheticKey,
        ]

        let sanitized = LoginShellResolver.subscriptionOnlyClaudeEnvironment(from: environment)

        XCTAssertEqual(Set(sanitized.keys), ["PATH", "HOME", "CLAUDE_CODE_OAUTH_TOKEN"])
    }

    // MARK: - Login shell resolution

    func testLoginShellResolverCapturesAllowlistedValuesAndIgnoresStartupNoise() async throws {
        let fixture = try makeFixture()
        let resolver = LoginShellResolver(baseEnvironment: fixture.baseEnvironment)

        let resolved = try await resolver.resolve(command: fakeCommandName)

        XCTAssertEqual(
            resolved.executable.resolvingSymlinksInPath().path,
            fixture.fakeCommand.resolvingSymlinksInPath().path
        )
        XCTAssertTrue(resolved.environment["PATH"]?.hasPrefix(fixture.bin.path) == true, "login PATH was not captured")
        XCTAssertEqual(resolved.environment["HOME"], fixture.home.path)
        XCTAssertEqual(resolved.environment["CLAUDE_CONFIG_DIR"], fixture.config.path)
        XCTAssertEqual(resolved.environment["CLAUDE_CODE_OAUTH_TOKEN"], "test-access-value")
        XCTAssertEqual(resolved.environment["CLAUDE_CODE_OAUTH_REFRESH_TOKEN"], "test-refresh-value")
        XCTAssertEqual(resolved.environment["CLAUDE_CODE_OAUTH_SCOPES"], "test-scope-value")
        for name in forbiddenVariables {
            XCTAssertNil(resolved.environment[name], "\(name) leaked through the login shell")
        }
        XCTAssertFalse(resolved.environment.values.contains { $0.contains("NOISE-FROM-ZLOGIN") })
    }

    func testLoginShellResolverAcceptsAbsoluteExecutablePath() async throws {
        let fixture = try makeFixture()
        let resolver = LoginShellResolver(baseEnvironment: fixture.baseEnvironment)

        let resolved = try await resolver.resolve(command: fixture.fakeCommand.path)

        XCTAssertEqual(resolved.executable.path, fixture.fakeCommand.path)
        XCTAssertEqual(resolved.environment["CLAUDE_CONFIG_DIR"], fixture.config.path)
    }

    func testLoginShellResolverReportsMissingCommand() async throws {
        let fixture = try makeFixture()
        let resolver = LoginShellResolver(baseEnvironment: fixture.baseEnvironment)

        do {
            _ = try await resolver.resolve(command: "rsvp-missing-cli")
            XCTFail("a missing command resolved")
        } catch {
            XCTAssertEqual(error as? CLICommandError, .commandNotFound)
        }
    }

    // MARK: - Availability (no model call)

    func testBlankCommandUsesLoginShellForCheckAndGeneration() async throws {
        let fixture = try makeFixture()
        try fixture.writeResponse("ok")
        try FileManager.default.copyItem(at: fixture.fakeCommand, to: fixture.bin.appendingPathComponent("claude"))
        let provider = ClaudeCodeProvider(commandProvider: { " " }, baseEnvironment: fixture.baseEnvironment)
        let status = await provider.availability()
        XCTAssertEqual(status, .available)
        guard status == .available else { return }
        let output = try await provider.generate(sampleRequest(feature: .summary))
        XCTAssertEqual(output, "ok")
    }

    func testAvailabilityIsUnavailableForInvalidOrMissingCommands() async throws {
        let english = ClaudeCodeProvider(commandProvider: { "invalid command" }, uiLanguage: { .english })
        guard case .unavailable(let message) = await english.availability() else { return XCTFail() }
        XCTAssertTrue(message.contains("command"))
        let fixture = try makeFixture()

        let invalid = ClaudeCodeProvider(commandProvider: { "claude; rm -rf x" }, baseEnvironment: fixture.baseEnvironment)
        guard case .unavailable(let invalidReason) = await invalid.availability() else {
            return XCTFail("invalid command reported as available")
        }
        XCTAssertEqual(invalidReason, CLICommandError.invalidCommand.userMessage)

        let missing = ClaudeCodeProvider(commandProvider: { "rsvp-missing-cli" }, baseEnvironment: fixture.baseEnvironment)
        guard case .unavailable(let missingReason) = await missing.availability() else {
            return XCTFail("missing command reported as available")
        }
        XCTAssertEqual(missingReason, CLICommandError.commandNotFound.userMessage)
    }

    func testAvailabilityIsAvailableWithoutCallingTheModel() async throws {
        let fixture = try makeFixture()
        let provider = makeProvider(fixture)

        let availability = await provider.availability()

        XCTAssertEqual(availability, .available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.record.appendingPathComponent("called.txt").path))
    }

    // MARK: - Process contract

    func testFakeCLIReceivesExactArgumentsRequestOnStdinCleanDirectoryAndSanitizedEnvironment() async throws {
        let fixture = try makeFixture()
        try fixture.writeResponse("要約の本文です。\n")
        let provider = makeProvider(fixture)
        let request = sampleRequest(feature: .summary)

        let output = try await provider.generate(request)

        XCTAssertEqual(output, "要約の本文です。")

        let arguments = try readLines(fixture.record.appendingPathComponent("args.txt"))
        XCTAssertEqual(arguments, ClaudeCodeProvider.arguments)

        let expectedRequest = PromptStore.assembledRequest(
            userPrompt: request.userPrompt,
            sourceText: request.sourceText,
            feature: request.feature,
            language: request.language,
            targetQuizCount: request.targetQuizCount
        )
        let stdin = try String(contentsOf: fixture.record.appendingPathComponent("stdin.txt"), encoding: .utf8)
        XCTAssertEqual(stdin, expectedRequest)

        let workingDirectory = try String(contentsOf: fixture.record.appendingPathComponent("cwd.txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(workingDirectory.contains("rsvp-cli-"), workingDirectory)
        XCTAssertFalse(workingDirectory.hasPrefix(testsDirectory.path), "CLI ran inside the repository")
        XCTAssertEqual(try readLines(fixture.record.appendingPathComponent("cwd-listing.txt")), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: workingDirectory), "temporary directory was not removed")

        let environment = try readLines(fixture.record.appendingPathComponent("env.txt"))
        let names = environment.compactMap { $0.split(separator: "=", maxSplits: 1).first.map(String.init) }
        XCTAssertFalse(names.contains { $0.uppercased().hasPrefix("ANTHROPIC_") }, "ANTHROPIC_* reached the CLI")
        for name in forbiddenVariables {
            XCTAssertFalse(names.contains(name), "\(name) reached the CLI")
        }
        XCTAssertTrue(environment.contains { $0.hasPrefix("CLAUDE_CONFIG_DIR=\(fixture.config.path)") })
    }

    func testRequestIsNeverPassedInArgumentsOrEnvironment() async throws {
        let fixture = try makeFixture()
        try fixture.writeResponse("ok")
        let provider = makeProvider(fixture)
        let secretSentence = "confidential-sentence-zebra-quartz-41"

        _ = try await provider.generate(sampleRequest(feature: .summary, sourceText: "本文 \(secretSentence) 本文"))

        let arguments = try String(contentsOf: fixture.record.appendingPathComponent("args.txt"), encoding: .utf8)
        let environment = try String(contentsOf: fixture.record.appendingPathComponent("env.txt"), encoding: .utf8)
        XCTAssertFalse(arguments.contains(secretSentence))
        XCTAssertFalse(environment.contains(secretSentence))
    }

    func testCancellationTerminatesSleepingChild() async throws {
        let fixture = try makeFixture()
        let pidFile = fixture.record.appendingPathComponent("pid.txt")
        try writeScript("#!/bin/sh\necho $$ > '\(pidFile.path)'\nexec sleep 60\n", to: fixture.fakeCommand)
        let provider = makeProvider(fixture)
        let request = sampleRequest(feature: .summary)

        let task = Task { try await provider.generate(request) }
        try await waitForFile(pidFile)
        let pid = try XCTUnwrap(Int32(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))

        let started = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("cancelled generation returned a value")
        } catch {
            XCTAssertTrue(error is CancellationError, "unexpected error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "cancellation did not return promptly")
        let probe = kill(pid, 0)
        let probeError = errno
        XCTAssertEqual(probe, -1, "child process is still alive")
        XCTAssertEqual(probeError, ESRCH)
    }

    // MARK: - Failure mapping and redaction

    func testFailureDiagnosticIsRedactedOfRequestTextSecretsPathsAndEmail() async throws {
        let fixture = try makeFixture()
        let request = sampleRequest(feature: .summary, sourceText: "Confidential sentence zebra-quartz-41 about the budget.")
        let prompt = PromptStore.assembledRequest(
            userPrompt: request.userPrompt,
            sourceText: request.sourceText,
            feature: request.feature,
            language: request.language,
            targetQuizCount: request.targetQuizCount
        )
        let email = ["a", "example.test"].joined(separator: "@")
        let leakedPath = "/" + "private" + "/var/folders/example/leak.txt"
        let stderr = [
            "authentication failed while reading the request:",
            prompt,
            "login failed for \(email)",
            "token \(syntheticKey)",
            "ANTHROPIC_API_KEY=\(syntheticKey)",
            "cannot read \(leakedPath)",
        ].joined(separator: "\n")
        try fixture.writeStandardError(stderr)
        try fixture.writeExitStatus(1)
        let provider = makeProvider(fixture)

        do {
            _ = try await provider.generate(request)
            XCTFail("failing CLI produced output")
        } catch AIError.cliOrAuth(let detail, let diagnostic) {
            let diagnosticText = try XCTUnwrap(diagnostic)
            XCTAssertTrue(diagnosticText.contains("<認証情報>"), diagnosticText)
            for leaked in ["zebra-quartz-41", syntheticKey, email, "/private/", "leak.txt", fixture.root.path] {
                XCTAssertFalse(diagnosticText.contains(leaked), "diagnostic leaked \(leaked)")
                XCTAssertFalse(detail.contains(leaked), "detail leaked \(leaked)")
            }
            XCTAssertTrue(detail.contains("認証設定"), detail)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testRateLimitAndContextFailuresMapToTheirCategories() async throws {
        let fixture = try makeFixture()
        try fixture.writeExitStatus(1)
        let provider = makeProvider(fixture)

        try fixture.writeStandardError("Error: rate limit reached")
        await assertGenerateThrows(provider, AIError.rateLimited(resetAt: nil))

        try fixture.writeStandardError("Error: prompt is too long for this model")
        await assertGenerateThrows(provider, AIError.contextExceeded)
    }

    func testEmptySummaryOutputIsAFailure() async throws {
        let fixture = try makeFixture()
        try fixture.writeResponse("   \n")
        let provider = makeProvider(fixture)

        do {
            _ = try await provider.generate(sampleRequest(feature: .summary))
            XCTFail("empty output succeeded")
        } catch AIError.cliOrAuth(_, let diagnostic) {
            XCTAssertNil(diagnostic)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testOversizedOutputIsAFailureAndNotReturnedPartially() async throws {
        let fixture = try makeFixture()
        try fixture.writeResponse(String(repeating: "a", count: DiagramHTMLValidator.maximumByteCount + 100_000))
        let provider = makeProvider(fixture)

        do {
            _ = try await provider.generate(sampleRequest(feature: .diagram))
            XCTFail("oversized output succeeded")
        } catch AIError.cliOrAuth {
            // Expected: the child is stopped and the partial output is never shown.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - Output validation

    func testDiagramOutputIsValidatedAndPrepared() async throws {
        let fixture = try makeFixture()
        let provider = makeProvider(fixture)

        try fixture.writeResponse("<!DOCTYPE html><html><head><title>t</title></head><body><p>ok</p></body></html>")
        let prepared = try await provider.generate(sampleRequest(feature: .diagram))
        XCTAssertTrue(prepared.contains("Content-Security-Policy"))

        try fixture.writeResponse("<!DOCTYPE html><html><head></head><body><script>alert(1)</script></body></html>")
        await assertGenerateThrows(provider, AIError.other("図解の形式が正しくないため表示できませんでした。"), feature: .diagram)
    }

    func testQuizOutputDecodesAndIsLimitedToTheTargetCount() async throws {
        let fixture = try makeFixture()
        let provider = makeProvider(fixture)
        try fixture.writeResponse(try encodeQuiz(questionCount: 4))

        let output = try await provider.generate(sampleRequest(feature: .quiz, targetQuizCount: 3))

        let quiz = try Quiz.decode(output)
        XCTAssertEqual(quiz.questions.count, 3)
    }

    func testQuizWithTooFewGroundedQuestionsIsNotShownPartially() async throws {
        let fixture = try makeFixture()
        let provider = makeProvider(fixture)
        try fixture.writeResponse(try encodeQuiz(questionCount: 2))

        await assertGenerateThrows(provider, AIError.other("本文に根拠のある問題が足りないため、クイズを作れませんでした。"), feature: .quiz)
    }

    func testQuizWithDuplicateChoicesIsRejected() async throws {
        let fixture = try makeFixture()
        let provider = makeProvider(fixture)
        let duplicate = QuizQuestion(
            question: "Q1",
            choices: QuizChoices(a: "same", b: "same", c: "other"),
            correctAnswer: .a,
            explanation: "E"
        )
        try fixture.writeResponse(String(decoding: try JSONEncoder().encode(Quiz(questions: [duplicate, duplicate, duplicate])), as: UTF8.self))

        await assertGenerateThrows(provider, AIError.other("クイズの形式が正しくないため表示できませんでした。"), feature: .quiz)
    }

    // MARK: - Opt-in live test (never runs by default; no live call in unit runs)

    func testLiveClaudeCodeEndToEnd() async throws {
        let environment = ProcessInfo.processInfo.environment
        let liveEnabled = environment["RSVP_RUN_CLAUDE_LIVE_TEST"] == "1"
            || environment["TEST_RUNNER_RSVP_RUN_CLAUDE_LIVE_TEST"] == "1"
        try XCTSkipIf(!liveEnabled, "Set RSVP_RUN_CLAUDE_LIVE_TEST=1 to run the live Claude Code test (3 model calls).")

        let candidates = environment["RSVP_CLAUDE_LIVE_COMMAND"].map { [$0] } ?? ["claude2", "claude"]
        var provider: ClaudeCodeProvider?
        for candidate in candidates {
            let trial = ClaudeCodeProvider(commandProvider: { candidate })
            if case .available = await trial.availability() {
                provider = trial
                break
            }
        }
        let live = try XCTUnwrap(provider, "no live Claude Code command resolved from the login shell")

        let passage = """
        実験では、読書速度を上げても理解が落ちないかを確かめた。参加者は同じ文章を異なる速度で読み、
        読了後に三問のクイズに答えた。速度を上げた群でも正答率は大きく下がらず、特に結論を問う問題で差は小さかった。
        """
        let summary = try await live.generate(AIRequest(
            sourceText: passage,
            userPrompt: "要約してください。",
            language: .japanese,
            feature: .summary,
            targetQuizCount: 3
        ))
        XCTAssertFalse(summary.isEmpty)

        let quizOutput = try await live.generate(AIRequest(
            sourceText: passage,
            userPrompt: "内容理解のクイズを作ってください。",
            language: .japanese,
            feature: .quiz,
            targetQuizCount: QuizQuestionCount.target(for: passage)
        ))
        XCTAssertGreaterThanOrEqual(try Quiz.decode(quizOutput).questions.count, QuizQuestionCount.minimumCount)

        let diagram = try await live.generate(AIRequest(
            sourceText: passage,
            userPrompt: "図解にしてください。",
            language: .japanese,
            feature: .diagram,
            targetQuizCount: 3
        ))
        XCTAssertNoThrow(try DiagramHTMLValidator.prepare(diagram))
    }

    // MARK: - Helpers

    private var testsDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    }

    private func makeProvider(_ fixture: Fixture) -> ClaudeCodeProvider {
        let command = fakeCommandName
        return ClaudeCodeProvider(commandProvider: { command }, baseEnvironment: fixture.baseEnvironment)
    }

    private func sampleRequest(
        feature: PromptFeature,
        sourceText: String = "本文の一文です。URL https://example.test/page も含みます。",
        targetQuizCount: Int = 3
    ) -> AIRequest {
        AIRequest(
            sourceText: sourceText,
            userPrompt: "テスト用の指示です。",
            language: .japanese,
            feature: feature,
            targetQuizCount: targetQuizCount
        )
    }

    private func assertGenerateThrows(
        _ provider: ClaudeCodeProvider,
        _ expected: AIError,
        feature: PromptFeature = .summary,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await provider.generate(sampleRequest(feature: feature, targetQuizCount: 3))
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as AIError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected error: \(error)", file: file, line: line)
        }
    }

    private func encodeQuiz(questionCount: Int) throws -> String {
        let questions = (1...questionCount).map { index in
            QuizQuestion(
                question: "問題 \(index)：本文の内容は何か？",
                choices: QuizChoices(a: "選択肢A\(index)", b: "選択肢B\(index)", c: "選択肢C\(index)"),
                correctAnswer: .a,
                explanation: "解説 \(index)"
            )
        }
        return String(decoding: try JSONEncoder().encode(Quiz(questions: questions)), as: UTF8.self)
    }

    private func readLines(_ url: URL) throws -> [String] {
        var lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    private func waitForFile(_ url: URL) async throws {
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "child never started")
    }

    private func writeScript(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-claude-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeFixture() throws -> Fixture {
        let root = try makeTemporaryDirectory()
        let fixture = Fixture(root: root)
        for directory in [fixture.zdotdir, fixture.bin, fixture.home, fixture.config, fixture.record] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        // Start-up files of the isolated login shell. ZDOTDIR points here, so the real ~/.zshrc is never read.
        try Data().write(to: fixture.zdotdir.appendingPathComponent(".zshenv"))
        try Data().write(to: fixture.zdotdir.appendingPathComponent(".zshrc"))
        try Data("""
        export PATH="\(fixture.bin.path):$PATH"
        export CLAUDE_CONFIG_DIR="\(fixture.config.path)"
        export CLAUDE_CODE_OAUTH_TOKEN="test-access-value"
        export CLAUDE_CODE_OAUTH_REFRESH_TOKEN="test-refresh-value"
        export CLAUDE_CODE_OAUTH_SCOPES="test-scope-value"
        export ANTHROPIC_API_KEY="\(syntheticKey)"
        export CLAUDE_CODE_USE_BEDROCK=1
        export CLAUDE_CODE_USE_VERTEX=1
        export CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST=1
        export AWS_BEARER_TOKEN_BEDROCK="\(syntheticKey)"
        """.utf8).write(to: fixture.zdotdir.appendingPathComponent(".zprofile"))
        try Data("""
        print -r -- "NOISE-FROM-ZLOGIN"
        export ANTHROPIC_API_KEY="\(syntheticKey)-from-zlogin"
        """.utf8).write(to: fixture.zdotdir.appendingPathComponent(".zlogin"))

        try writeScript(fixture.recordingScript(), to: fixture.fakeCommand)
        return fixture
    }

    /// One isolated world: a ZDOTDIR with rc files, a bin directory with the fake CLI, a home, a config dir and a record dir.
    private struct Fixture {
        let root: URL
        var zdotdir: URL { root.appendingPathComponent("zdotdir", isDirectory: true) }
        var bin: URL { root.appendingPathComponent("bin", isDirectory: true) }
        var home: URL { root.appendingPathComponent("home", isDirectory: true) }
        var config: URL { root.appendingPathComponent("config", isDirectory: true) }
        var record: URL { root.appendingPathComponent("record", isDirectory: true) }
        var fakeCommand: URL { bin.appendingPathComponent("fake-claude") }

        var baseEnvironment: [String: String] {
            [
                "ZDOTDIR": zdotdir.path,
                "HOME": home.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "LANG": "en_US.UTF-8",
                "CLAUDE_CONFIG_DIR": "/stale-app-value",
                "ANTHROPIC_API_KEY": "app-value-that-must-not-pass",
                "CLAUDE_CODE_USE_BEDROCK": "1",
                "CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST": "1",
                "AWS_BEARER_TOKEN_BEDROCK": "app-value-that-must-not-pass",
            ]
        }

        /// Records what the CLI received, then prints `stdout.txt`, prints `stderr.txt` and exits with `exit-status.txt`.
        func recordingScript() -> String {
            """
            #!/bin/sh
            RECORD='\(record.path)'
            echo called > "$RECORD/called.txt"
            printf '%s\\n' "$@" > "$RECORD/args.txt"
            pwd -P > "$RECORD/cwd.txt"
            ls -A > "$RECORD/cwd-listing.txt"
            cat > "$RECORD/stdin.txt"
            env > "$RECORD/env.txt"
            if [ -f "$RECORD/stderr.txt" ]; then cat "$RECORD/stderr.txt" >&2; fi
            if [ -f "$RECORD/stdout.txt" ]; then cat "$RECORD/stdout.txt"; fi
            if [ -f "$RECORD/exit-status.txt" ]; then exit "$(cat "$RECORD/exit-status.txt")"; fi
            exit 0

            """
        }

        func writeResponse(_ text: String) throws {
            try Data(text.utf8).write(to: record.appendingPathComponent("stdout.txt"))
        }

        func writeStandardError(_ text: String) throws {
            try Data(text.utf8).write(to: record.appendingPathComponent("stderr.txt"))
        }

        func writeExitStatus(_ status: Int) throws {
            try Data("\(status)".utf8).write(to: record.appendingPathComponent("exit-status.txt"))
        }
    }
}
