import Testing
@testable import RSVPCore

@Suite("CLIDiagnostics: safe excerpts, failure details, environment sanitization")
struct CLIDiagnosticsTests {
    // MARK: Excerpt redaction

    @Test func redactsRequestTextFromStandardError() {
        let request = "これは秘密の本文です。十二文字以上の断片も含みます。"
        let stderr = "failed while sending: \(request)"

        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt(stderr, request: request, homeDirectory: nil)

        #expect(!excerpt.contains("秘密の本文"))
        #expect(!excerpt.contains("十二文字以上"))
        #expect(excerpt.contains("<本文を伏せました>"))
    }

    @Test func redactsSecretsURLsEmailsIdentifiersAndPaths() {
        let sampleEmail = ["a", "example.test"].joined(separator: "@")
        let stderr = """
        \u{1B}[31mError\u{1B}[0m at https://api.example.test/v1?key=abc see \(sampleEmail)
        ANTHROPIC_API_KEY=sk-ant-abcdefgh12345 OPENAI_API_KEY=sk-proj-zzzzzzzz
        CLAUDE_CODE_OAUTH_TOKEN=oauth-value AWS_SECRET_ACCESS_KEY=aws-value
        Authorization: Bearer abc.def.ghi token=plainsecret
        id 123e4567-e89b-12d3-a456-426614174000 in /private/etc/rsvp/file.txt
        and ~/notes/private.txt and /tmp/cache/item in /srv/rsvp-home/notes
        """

        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt(stderr, request: "", homeDirectory: "/srv/rsvp-home")

        #expect(!excerpt.contains("\u{1B}"))
        #expect(!excerpt.contains("api.example.test"))
        #expect(!excerpt.contains(sampleEmail))
        #expect(!excerpt.contains("sk-ant-abcdefgh12345"))
        #expect(!excerpt.contains("sk-proj-zzzzzzzz"))
        #expect(!excerpt.contains("oauth-value"))
        #expect(!excerpt.contains("aws-value"))
        #expect(!excerpt.contains("abc.def.ghi"))
        #expect(!excerpt.contains("plainsecret"))
        #expect(!excerpt.contains("123e4567-e89b-12d3-a456-426614174000"))
        #expect(!excerpt.contains("/srv/rsvp-home"))
        #expect(!excerpt.contains("/private/etc"))
        #expect(excerpt.contains("<ホーム>"))
        #expect(!excerpt.contains("/tmp/cache"))
        #expect(!excerpt.contains("~/notes"))
        #expect(excerpt.contains("<URL>"))
        #expect(excerpt.contains("<メール>"))
        #expect(excerpt.contains("<認証設定>"))
        #expect(excerpt.contains("<ID>"))
        #expect(excerpt.contains("<ローカルパス>"))
    }

    @Test func redactsLongOpaqueSecrets() {
        let secret = String(repeating: "Ab3", count: 15)

        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt("token \(secret)", request: "", homeDirectory: nil)

        #expect(!excerpt.contains(secret))
    }

    @Test func excerptIsCappedAt320Characters() {
        let stderr = String(repeating: "warning text ", count: 100)

        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt(stderr, request: "", homeDirectory: nil)

        #expect(excerpt.count <= 320)
        #expect(excerpt.count == 320)
    }

    @Test func excerptCollapsesControlCharactersAndWhitespace() {
        let excerpt = CLIDiagnostics.safeStandardErrorExcerpt("line one\n\tline\u{07}   two  ", request: "", homeDirectory: nil)

        #expect(excerpt == "line one line two")
    }

    // MARK: Failure details

    private static func detail(
        stderr: String = "",
        stdout: String = "",
        status: Int32 = 1,
        inputFailed: Bool = false,
        providerName: String = "CLI",
        language: ResolvedLanguage = .japanese
    ) -> String {
        CLIDiagnostics.detail(
            providerName: providerName,
            status: status,
            standardOutput: stdout,
            standardError: stderr,
            inputFailed: inputFailed,
            requestByteCount: 2_048,
            standardOutputByteCount: 500,
            standardErrorByteCount: 10,
            authenticationContext: "認証用の環境変数: なし",
            language: language
        )
    }

    @Test(arguments: [
        ("keychain access denied", "キーチェーン"),
        ("errSecInternalComponent", "キーチェーン"),
        ("Not logged in · Run /login", "認証設定"),
        ("401 Unauthorized", "認証設定"),
        ("Prompt is too long", "入力が長すぎ"),
        ("maximum context length exceeded", "入力が長すぎ"),
        ("EACCES: permission denied, open config", "アクセスが拒否"),
        ("error: unknown option --foo", "バージョンまたは設定"),
        ("rate limit reached", "利用制限"),
        ("API overloaded", "利用制限"),
        ("connection reset by peer", "接続状態"),
        ("TLS handshake failed", "接続状態"),
    ])
    func classifiesKnownFailures(stderr: String, expectedFragment: String) {
        let message = Self.detail(stderr: stderr)

        #expect(message.contains(expectedFragment))
        #expect(!message.contains("CLI終了コード"))
    }

    @Test func englishFailureDoesNotExposeStderr() {
        let message = Self.detail(stderr: "permission denied: private example", language: .english)
        #expect(message.contains("Access"))
        #expect(!message.contains("private example"))
    }

    @Test func inputFailureTakesPrecedenceOverStderrCategory() {
        let message = Self.detail(stderr: "rate limit", inputFailed: true)

        #expect(message.contains("入力送信に失敗"))
    }

    @Test func unknownFailureReportsExitStatusAndByteCounts() {
        let message = Self.detail(stderr: "something odd", status: 7)

        #expect(message == "CLI終了コード: 7 · stdin 2.0KB / stdout 500B / stderr 10B")
    }

    @Test func categoryFallsBackToStdoutWhenStderrIsEmpty() {
        let message = Self.detail(stderr: "", stdout: "rate limit exceeded")

        #expect(message.contains("利用制限"))
    }

    @Test func providerNameAppearsInMessage() {
        #expect(Self.detail(stderr: "rate limit", providerName: "Codex").contains("Codexの利用制限"))
    }

    @Test func providerNameDefaultsToCLI() {
        let message = CLIDiagnostics.detail(
            status: 1,
            standardOutput: "",
            standardError: "rate limit",
            inputFailed: false,
            requestByteCount: 0,
            standardOutputByteCount: 0,
            standardErrorByteCount: 10,
            authenticationContext: ""
        )

        #expect(message.hasPrefix("CLIの利用制限"))
    }

    @Test func authenticationContextIsIncludedForAuthFailures() {
        let message = CLIDiagnostics.detail(
            status: 1,
            standardOutput: "",
            standardError: "not logged in",
            inputFailed: false,
            requestByteCount: 0,
            standardOutputByteCount: 0,
            standardErrorByteCount: 14,
            authenticationContext: "認証用の環境変数: ANTHROPIC_API_KEY"
        )

        #expect(message.hasSuffix("認証用の環境変数: ANTHROPIC_API_KEY"))
    }

    @Test func byteCountsUseMegabytesAndKilobytes() {
        let message = CLIDiagnostics.detail(
            status: 3,
            standardOutput: "",
            standardError: "",
            inputFailed: false,
            requestByteCount: 2_097_152,
            standardOutputByteCount: 1_536,
            standardErrorByteCount: 0,
            authenticationContext: ""
        )

        #expect(message.contains("stdin 2.0MB / stdout 1.5KB / stderr 0B"))
    }

    // MARK: Authentication context

    @Test func authenticationContextListsNamesNeverValues() {
        let context = CLIDiagnostics.safeAuthenticationContext(from: [
            "ANTHROPIC_API_KEY": "sk-ant-very-secret-value",
            "AWS_PROFILE": "work-profile",
            "HOME": "/srv/rsvp-home",
        ])

        #expect(context == "認証用の環境変数: ANTHROPIC_API_KEY, AWS_PROFILE")
        #expect(!context.contains("sk-ant-very-secret-value"))
        #expect(!context.contains("work-profile"))
        #expect(!context.contains("HOME"))
    }

    @Test func authenticationContextWithoutRelevantVariables() {
        #expect(CLIDiagnostics.safeAuthenticationContext(from: ["PATH": "/bin"]) == "認証用の環境変数: なし")
    }

    // MARK: Environment sanitization

    @Test func claudeEnvironmentDropsAPIAndCloudProviderVariables() {
        let environment = [
            "ANTHROPIC_API_KEY": "key",
            "ANTHROPIC_BASE_URL": "https://proxy.example",
            "AWS_ACCESS_KEY_ID": "id",
            "CLAUDE_CODE_USE_BEDROCK": "1",
            "CLAUDE_CODE_USE_VERTEX": "1",
            "VERTEX_PROJECT": "p",
            "FOUNDRY_API_KEY": "f",
            "BEDROCK_REGION": "r",
            "PATH": "/usr/bin",
            "HOME": "/srv/rsvp-home",
            "CLAUDE_CODE_OAUTH_TOKEN": "subscription",
        ]

        let sanitized = CLIDiagnostics.subscriptionOnlyClaudeEnvironment(from: environment)

        #expect(Set(sanitized.keys) == ["PATH", "HOME", "CLAUDE_CODE_OAUTH_TOKEN"])
        #expect(sanitized["PATH"] == "/usr/bin")
    }

    @Test func codexEnvironmentDropsAPIKeysAndEndpointOverrides() {
        let environment = [
            "OPENAI_API_KEY": "k1",
            "CODEX_API_KEY": "k2",
            "AZURE_OPENAI_API_KEY": "k3",
            "OPENAI_BASE_URL": "https://proxy.example",
            "OPENAI_ORG_ID": "org",
            "OPENAI_ORGANIZATION": "org",
            "OPENAI_PROJECT": "proj",
            "CODEX_HOME": "/srv/codex-home",
            "PATH": "/usr/bin",
        ]

        let sanitized = CLIDiagnostics.subscriptionOnlyCodexEnvironment(from: environment)

        #expect(Set(sanitized.keys) == ["CODEX_HOME", "PATH"])
    }
}
