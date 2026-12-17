import Darwin
import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

final class CodexProviderTests: XCTestCase {
    func testCommandValidationAndResolutionErrors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for invalid in ["", " ", "codex tool", "codex;echo", "$(id)", "../codex", "~/codex", "-codex",
                        "/bin/../bin/zsh", "/bin/zsh;echo", "codex\n", "codex\0"] {
            XCTAssertThrowsError(try CodexLoginShellResolver.validateCommand(invalid)) {
                XCTAssertEqual($0 as? CLICommandError, .invalidCommand)
            }
        }
        let resolver = CodexLoginShellResolver(baseEnvironment: fixture.environment)
        let notExecutable = fixture.bin.appendingPathComponent("plain")
        try Data().write(to: notExecutable)
        for (command, expected) in [
            ("missing-rsvp-codex", CLICommandError.commandNotFound),
            (fixture.bin.appendingPathComponent("missing-rsvp-codex").path, .commandNotFound),
            ("plain", .commandNotExecutable),
            (notExecutable.path, .commandNotExecutable),
        ] {
            do {
                _ = try await resolver.resolve(command: command)
                XCTFail("Unexpectedly resolved \(command)")
            } catch {
                XCTAssertEqual(error as? CLICommandError, expected)
            }
        }
    }

    func testLoginShellStripsBillingEnvironmentAndIgnoresStartupNoise() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try await CodexLoginShellResolver(baseEnvironment: fixture.environment).resolve(command: "codex")
        XCTAssertEqual(result.executable.resolvingSymlinksInPath(), fixture.executable.resolvingSymlinksInPath())
        XCTAssertEqual(Set(result.environment.keys), ["PATH", "HOME", "CODEX_HOME"])
        XCTAssertEqual(result.environment["HOME"], fixture.home.path)
        XCTAssertEqual(result.environment["CODEX_HOME"], fixture.codexHome.path)
        XCTAssertTrue(result.environment["PATH"]?.hasPrefix(fixture.bin.path + ":") == true)
        XCTAssertEqual(try fixture.read("shell-env"), "::::")
    }

    func testBlankConfigurationDefaultsToCodexWithoutInvokingIt() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let availability = await fixture.provider(command: " \t").availability()
        XCTAssertEqual(availability, .available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.url("cwd").path))
    }

    func testGenerationIsolatesHomeAuthConfigurationAndWorkingDirectory() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let request = sampleRequest()
        let result = try await fixture.provider().generate(request)
        XCTAssertEqual(result, "A summary.")
        let cwd = try fixture.read("cwd").trimmingCharacters(in: .newlines)
        let home = try fixture.read("home").trimmingCharacters(in: .newlines)
        let codexHome = try fixture.read("codex-home").trimmingCharacters(in: .newlines)
        XCTAssertNotEqual(home, fixture.home.path)
        XCTAssertNotEqual(codexHome, fixture.codexHome.path)
        XCTAssertEqual(try fixture.read("cwd-entries"), "")
        XCTAssertEqual(try fixture.read("home-entries"), "")
        XCTAssertEqual(try fixture.read("codex-entries"), "./auth.json\n")
        XCTAssertEqual(try fixture.read("permissions"), "700\n600\n")
        let copiedAuth = try fixture.read("auth-copy")
        XCTAssertTrue(copiedAuth.contains("fixture-access"))
        XCTAssertFalse(copiedAuth.contains("fixture-api"))
        XCTAssertFalse(copiedAuth.contains("extra_field"))
        XCTAssertEqual(try fixture.read("child-keys"), "::::::")
        let args = try fixture.read("args").split(separator: "\n").map(String.init)
        XCTAssertEqual(try fixture.read("cwd-matches"), "yes\n")
        let cwdArgument = try XCTUnwrap(args.dropFirst(7).first)
        XCTAssertEqual(args, [
            "--no-daemon", "-a", "never", "exec", "-s", "read-only", "-C", cwdArgument,
            "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--ignore-rules",
            "--disable", "hooks", "--disable", "plugins", "--disable", "shell_tool", "--disable", "unified_exec",
            "-c", "web_search=\"disabled\"", "-c", "forced_login_method=\"chatgpt\"",
            "-c", "cli_auth_credentials_store=\"file\"", "--color", "never", "--json", "-",
        ])
        XCTAssertEqual(try fixture.read("stdin"), PromptStore.assembledRequest(
            userPrompt: request.userPrompt, sourceText: request.sourceText, feature: request.feature,
            language: request.language, targetQuizCount: request.targetQuizCount
        ))
        XCTAssertFalse(args.contains { $0.contains(request.sourceText) })
        for path in [cwd, home, codexHome] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
    }

    func testAPIKeyLoginIsNotCopied() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(#"{"auth_mode":"apikey","OPENAI_API_KEY":"fixture-api"}"#, to: fixture.auth)
        _ = try await fixture.provider().generate(sampleRequest())
        XCTAssertEqual(try fixture.read("codex-entries"), "")
    }

    func testCancellationTerminatesChildAndRemovesDirectories() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("#!/bin/sh\n" + fixture.recordDirectories + """
        echo $$ > '\(fixture.url("pid").path)'
        exec /bin/sleep 60
        """, to: fixture.executable)
        let provider = fixture.provider()
        let request = sampleRequest()
        let task = Task { try await provider.generate(request) }
        defer { task.cancel() }
        for _ in 0..<200 {
            if (try? fixture.read("pid").contains("\n")) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let pid = try XCTUnwrap(Int32(try fixture.read("pid").trimmingCharacters(in: .newlines)))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled generation returned text")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(kill(pid, 0), -1)
        for record in ["cwd", "home", "codex-home"] {
            let path = try fixture.read(record).trimmingCharacters(in: .newlines)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
    }

    func testSummaryQuizAndDiagramValidation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let provider = fixture.provider()
        let diagram = "<!doctype html><html><head></head><body>Content</body></html>"
        try fixture.writeResponse(diagram)
        let prepared = try await provider.generate(sampleRequest(.diagram))
        XCTAssertTrue(prepared.contains("Content-Security-Policy"))
        let questions = (1...4).map {
            QuizQuestion(question: "What happens at step \($0)?",
                         choices: QuizChoices(a: "Read", b: "Stop", c: "Skip"),
                         correctAnswer: .a, explanation: "The manual says to read each step.")
        }
        func writeQuiz(_ questions: [QuizQuestion]) throws {
            let data = try JSONEncoder().encode(Quiz(questions: questions))
            try fixture.writeResponse(String(decoding: data, as: UTF8.self))
        }
        try writeQuiz(questions)
        let quiz = try await provider.generate(sampleRequest(.quiz))
        XCTAssertEqual(try Quiz.decode(quiz).questions, Array(questions.prefix(3)))

        try fixture.writeResponse(" \n")
        guard case .cliOrAuth = try await failure(provider, sampleRequest()) else {
            return XCTFail("Empty summary was not rejected")
        }
        for invalid in [Array(questions.prefix(2)), [questions[0], questions[0], questions[1]]] {
            try writeQuiz(invalid)
            guard case .other = try await failure(provider, sampleRequest(.quiz)) else {
                return XCTFail("Invalid quiz was not rejected")
            }
        }
        try fixture.writeResponse(diagram.replacingOccurrences(of: "Content", with: "<script>1</script>"))
        guard case .other = try await failure(provider, sampleRequest(.diagram)) else {
            return XCTFail("Active HTML was not rejected")
        }
        try fixture.writeResponse(String(repeating: "a", count: DiagramHTMLValidator.maximumByteCount + 1))
        _ = try await failure(provider, sampleRequest(.diagram))
    }

    func testIncompleteTurnDoesNotReturnAnEarlierMessage() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(#"{"type":"item.completed","item":{"type":"agent_message","text":"Partial answer"}}"# + "\n",
                          to: fixture.url("output"))
        guard case .cliOrAuth = try await failure(fixture.provider(), sampleRequest()) else {
            return XCTFail("An incomplete stream was accepted")
        }
    }

    func testDiagnosticsRedactPromptPathEmailAndCredentials() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let request = sampleRequest()
        let mail = ["test.reader", "example.invalid"].joined(separator: "@")
        let secret = "fixture-sensitive-value"
        try fixture.write("401 unauthorized\n\(request.sourceText)\npassword path \(fixture.home.path)\n\(mail)\nOPENAI_API_KEY=\(secret)", to: fixture.url("stderr"))
        try fixture.write("13\n", to: fixture.url("exit"))
        guard case .cliOrAuth(let detail, let diagnostic) = try await failure(fixture.provider(), request) else {
            return XCTFail("Expected a CLI/auth error")
        }
        XCTAssertTrue(detail.contains("Codex"))
        let excerpt = try XCTUnwrap(diagnostic)
        XCTAssertTrue(excerpt.contains("401 unauthorized"))
        for value in [request.sourceText, fixture.home.path, mail, secret] {
            XCTAssertFalse(detail.contains(value))
            XCTAssertFalse(excerpt.contains(value))
        }
    }

    func testClassifiesContextUsageAndNetworkErrors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("1\n", to: fixture.url("exit"))
        for (stderr, expected) in [
            ("maximum context length", AIError.contextExceeded),
            ("usage limit", .rateLimited(resetAt: nil)),
            ("connection timed out", .networkOrTimeout),
        ] {
            try fixture.write(stderr, to: fixture.url("stderr"))
            let error = try await failure(fixture.provider(), sampleRequest())
            XCTAssertEqual(error, expected)
        }
    }

    private func sampleRequest(_ feature: PromptFeature = .summary) -> AIRequest {
        AIRequest(sourceText: "Read each of the four steps in the manual.", userPrompt: "Summarize the manual.",
                  language: .english, feature: feature, targetQuizCount: 3)
    }

    private func failure(_ provider: CodexProvider, _ request: AIRequest) async throws -> AIError {
        do {
            _ = try await provider.generate(request)
            XCTFail("Expected generation to fail")
            return .other("Unexpected success")
        } catch let error as AIError {
            return error
        }
    }

    private struct Fixture {
        let root: URL
        var bin: URL { url("bin") }
        var home: URL { url("user-home") }
        var codexHome: URL { url("user-codex-home") }
        var auth: URL { codexHome.appendingPathComponent("auth.json") }
        var executable: URL { bin.appendingPathComponent("codex") }

        var environment: [String: String] {
            [
                "PATH": "/usr/bin:/bin", "HOME": home.path, "ZDOTDIR": root.path,
                "OPENAI_API_KEY": "fixture", "OPENAI_EXTRA": "fixture", "CODEX_API_KEY": "fixture",
                "CODEX_API_OTHER": "fixture", "AZURE_OPENAI_API_KEY": "fixture",
            ]
        }

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
            let fm = FileManager.default
            for directory in [bin, home, codexHome] {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            for name in ["AGENTS.md", "skills", "hooks", "rules", "config.toml", "plugins"] {
                try write("synthetic user customization", to: codexHome.appendingPathComponent(name))
                try write("synthetic user customization", to: home.appendingPathComponent(name))
            }
            try write(#"{"auth_mode":"chatgpt","tokens":{"access_token":"fixture-access","id_token":"fixture-id","refresh_token":"fixture-refresh","extra_field":"ignored"},"OPENAI_API_KEY":"fixture-api"}"#, to: auth)
            try write("""
            print -r -- 'startup noise before the marker'
            print -rn -- "$OPENAI_API_KEY:$OPENAI_EXTRA:$CODEX_API_KEY:$CODEX_API_OTHER:$AZURE_OPENAI_API_KEY" > '\(url("shell-env").path)'
            export PATH='\(bin.path)':"$PATH"
            export CODEX_HOME='\(codexHome.path)'
            export OPENAI_BASE_URL=fixture CODEX_API_KEY=fixture
            """, to: url(".zshrc"))
            try writeResponse("  A summary.\n")
            try write("", to: url("stderr"))
            try write("0\n", to: url("exit"))
            try write("#!/bin/sh\n" + recordDirectories + """
            printf '%s\\n' "$@" > '\(url("args").path)'
            if [ "$8" -ef . ]; then printf 'yes\\n' > '\(url("cwd-matches").path)'; fi
            /usr/bin/find . ! -name . -print > '\(url("cwd-entries").path)'
            (cd "$HOME" && /usr/bin/find . ! -name . -print) > '\(url("home-entries").path)'
            (cd "$CODEX_HOME" && /usr/bin/find . ! -name . -print) > '\(url("codex-entries").path)'
            /usr/bin/stat -f '%Lp' "$CODEX_HOME" "$CODEX_HOME/auth.json" > '\(url("permissions").path)' 2>/dev/null
            if [ -f "$CODEX_HOME/auth.json" ]; then /bin/cat "$CODEX_HOME/auth.json" > '\(url("auth-copy").path)'; fi
            printf '%s' "$OPENAI_API_KEY:$OPENAI_EXTRA:$CODEX_API_KEY:$CODEX_API_OTHER:$OPENAI_BASE_URL:$AZURE_OPENAI_API_KEY:$ZDOTDIR" > '\(url("child-keys").path)'
            /bin/cat > '\(url("stdin").path)'
            /bin/cat '\(url("stderr").path)' >&2
            /bin/cat '\(url("output").path)'
            exit "$(/bin/cat '\(url("exit").path)')"
            """, to: executable)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }

        var recordDirectories: String {
            """
            /bin/pwd > '\(url("cwd").path)'
            printf '%s\\n' "$HOME" > '\(url("home").path)'
            printf '%s\\n' "$CODEX_HOME" > '\(url("codex-home").path)'

            """
        }

        func url(_ name: String) -> URL { root.appendingPathComponent(name) }
        func read(_ name: String) throws -> String { try String(contentsOf: url(name), encoding: .utf8) }
        func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }
        func writeResponse(_ response: String) throws {
            let item = ["type": "agent_message", "text": response, "phase": "final_answer"]
            let event = try JSONSerialization.data(withJSONObject: ["type": "item.completed", "item": item])
            try write(String(decoding: event, as: UTF8.self) + "\n" + #"{"type":"turn.completed"}"# + "\n",
                      to: url("output"))
        }
        func provider(command: String = "") -> CodexProvider {
            CodexProvider(commandProvider: { command }, baseEnvironment: environment)
        }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }
}
