import Foundation

/// Turns CLI failures into messages that are safe to show: request text, credentials,
/// URLs, identifiers and local paths are redacted. Port of the app's CLI diagnostics.
public enum CLIDiagnostics {
    private static let authenticationVariablePrefixes = ["ANTHROPIC_", "OPENAI_", "CODEX_", "CLAUDE_CODE_OAUTH", "AWS_"]
    private static let claudeExcludedPrefixes = ["ANTHROPIC_", "AWS_", "CLAUDE_CODE_USE_", "VERTEX_", "CLOUD_ML_", "FOUNDRY_", "BEDROCK_"]
    private static let codexExcludedNames: Set<String> = [
        "OPENAI_API_KEY", "CODEX_API_KEY", "AZURE_OPENAI_API_KEY", "OPENAI_BASE_URL",
        "OPENAI_ORG_ID", "OPENAI_ORGANIZATION", "OPENAI_PROJECT",
    ]
    private static let environmentNamePattern = #"(?:ANTHROPIC|OPENAI|CODEX|CLAUDE_CODE_OAUTH|AWS)_[A-Z0-9_]+"#

    /// A stderr excerpt (at most 320 characters) with the request text, secrets and local details removed.
    public static func safeStandardErrorExcerpt(
        _ standardError: String,
        request: String,
        homeDirectory: String?
    ) -> String {
        var excerpt = standardError

        if !request.isEmpty {
            excerpt = excerpt.replacingOccurrences(of: request, with: "<本文を伏せました>")
            let characters = Array(request)
            if characters.count >= 12 {
                for start in stride(from: 0, to: characters.count - 11, by: 6) {
                    let fragment = String(characters[start..<(start + 12)])
                    excerpt = excerpt.replacingOccurrences(of: fragment, with: "<本文を伏せました>")
                }
            }
        }

        excerpt = replacing(#"\u001B\[[0-9;]*[A-Za-z]"#, in: excerpt, with: " ")
        excerpt = replacing(#"(?i)https?://[^\s]+"#, in: excerpt, with: "<URL>")
        excerpt = replacing(#"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, in: excerpt, with: "<メール>")
        excerpt = replacing(#"(?i)\b"# + environmentNamePattern + #"\s*=\s*[^\s,;]+"#, in: excerpt, with: "<認証設定>")
        excerpt = replacing(#"(?i)\b"# + environmentNamePattern + #"\b"#, in: excerpt, with: "<環境変数>")
        excerpt = replacing(#"(?i)\b(?:api[-_ ]?key|access[-_ ]?token|refresh[-_ ]?token|oauth[-_ ]?token|token|secret)(?:\s*[:=]\s*|\s+)[^\s,;]+"#, in: excerpt, with: "<認証情報>")
        excerpt = replacing(#"(?i)\b(?:sk-ant-|sk-)[A-Za-z0-9_-]{8,}"#, in: excerpt, with: "<認証情報>")
        excerpt = replacing(#"(?i)\bbearer\s+[A-Za-z0-9._~+/-]+=*"#, in: excerpt, with: "Bearer <認証情報>")
        excerpt = replacing(#"\b[A-Fa-f0-9]{8}(-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}\b"#, in: excerpt, with: "<ID>")
        excerpt = replacing(#"(?<![A-Za-z0-9])/(?:Users|private|var|tmp)/[^\s]+"#, in: excerpt, with: "<ローカルパス>")
        excerpt = replacing(#"(?<![A-Za-z0-9])~/[^\s]+"#, in: excerpt, with: "<ローカルパス>")
        excerpt = replacing(#"(?i)\b[A-Za-z0-9+/=_-]{40,}\b"#, in: excerpt, with: "<文字列を伏せました>")
        if let homeDirectory, !homeDirectory.isEmpty {
            excerpt = excerpt.replacingOccurrences(of: homeDirectory, with: "<ホーム>")
        }
        excerpt = replacing(#"[\p{Cc}]+"#, in: excerpt, with: " ")
        excerpt = replacing(#"\s+"#, in: excerpt, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return String(excerpt.prefix(320))
    }

    /// A user-facing explanation of a CLI failure. Keeps the error category and byte counts, never the content.
    public static func detail(
        providerName: String = "CLI",
        status: Int32,
        standardOutput: String,
        standardError: String,
        inputFailed: Bool,
        requestByteCount: Int,
        standardOutputByteCount: Int,
        standardErrorByteCount: Int,
        authenticationContext: String,
        language: ResolvedLanguage = .japanese
    ) -> String {
        let message = (standardError.isEmpty ? standardOutput : standardError).lowercased()
        let measurements = "stdin \(byteCount(requestByteCount)) / stdout \(byteCount(standardOutputByteCount)) / stderr \(byteCount(standardErrorByteCount))"

        if inputFailed {
            return (language == .english ? "Could not send input to the CLI." : "CLIへの入力送信に失敗しました") + " · \(measurements)"
        }
        if contains(message, anyOf: [
            "keychain", "unable to obtain authorization", "securityd", "errsec",
            "not permitted to access credentials", "credential store",
        ]) {
            return (language == .english ? "\(providerName) could not access Keychain. Check how the app environment differs from Terminal." : "\(providerName)からキーチェーンを利用できません。アプリとTerminalの環境差を確認してください") + " · \(authenticationContext)"
        }
        if contains(message, anyOf: [
            "not logged in", "not signed in", "not authenticated", "authentication failed",
            "authentication error", "unauthorized", "401 unauthorized", "please log in", "please sign in",
            "sign-in is missing", "auth not active", "no credentials", "login required",
            "run /login", "oauth token", "subscription authentication",
        ]) {
            return (language == .english ? "Check your \(providerName) sign-in and compare the app environment with Terminal." : "\(providerName)の認証設定を確認してください。アプリとTerminalの環境差が考えられます") + " · \(authenticationContext)"
        }
        if contains(message, anyOf: [
            "prompt is too long", "input is too long", "request is too large",
            "maximum context length", "context window exceeded", "context length exceeded",
            "payload too large", "request entity too large",
        ]) {
            return (language == .english ? "The input was too long for the CLI." : "入力が長すぎてCLIが処理できませんでした") + " · \(measurements)"
        }
        if contains(message, anyOf: ["permission denied", "operation not permitted", "eacces"]) {
            return (language == .english ? "Access to the CLI or its configuration was denied." : "CLIまたは設定ファイルへのアクセスが拒否されました") + " · \(measurements)"
        }
        if contains(message, anyOf: ["unknown option", "unrecognized option", "invalid option", "unknown argument", "unknown tool"]) {
            return (language == .english ? "Check the \(providerName) version and settings." : "\(providerName)のバージョンまたは設定を確認してください") + " · \(measurements)"
        }
        if contains(message, anyOf: ["rate limit", "usage limit", "overloaded", "quota"]) {
            return (language == .english ? "Check your \(providerName) usage limit." : "\(providerName)の利用制限を確認してください") + " · \(measurements)"
        }
        if contains(message, anyOf: ["network", "connection", "socket", "dns", "timed out", "tls", "certificate"]) {
            return (language == .english ? "Check your connection to \(providerName)." : "\(providerName)の接続状態を確認してください") + " · \(measurements)"
        }

        return (language == .english ? "CLI exit code: \(status)" : "CLI終了コード: \(status)") + " · \(measurements)"
    }

    /// Names of authentication-related environment variables that are set, never their values.
    public static func safeAuthenticationContext(from environment: [String: String]) -> String {
        let names = environment.keys
            .filter { name in
                let uppercased = name.uppercased()
                return authenticationVariablePrefixes.contains { uppercased.hasPrefix($0) }
            }
            .sorted()
        guard !names.isEmpty else { return "認証用の環境変数: なし" }
        return "認証用の環境変数: " + names.joined(separator: ", ")
    }

    /// The environment for Claude Code with API-billing and cloud-provider variables removed, so it uses subscription login.
    public static func subscriptionOnlyClaudeEnvironment(from environment: [String: String]) -> [String: String] {
        environment.filter { name, _ in
            let uppercased = name.uppercased()
            return !claudeExcludedPrefixes.contains { uppercased.hasPrefix($0) }
        }
    }

    /// The environment for Codex with API-key, base-URL and organization variables removed, so it uses subscription login.
    public static func subscriptionOnlyCodexEnvironment(from environment: [String: String]) -> [String: String] {
        environment.filter { name, _ in
            !codexExcludedNames.contains(name.uppercased())
        }
    }

    private static func contains(_ message: String, anyOf terms: [String]) -> Bool {
        terms.contains { message.contains($0) }
    }

    private static func byteCount(_ count: Int) -> String {
        if count >= 1_048_576 {
            return String(format: "%.1fMB", Double(count) / 1_048_576)
        }
        if count >= 1_024 {
            return String(format: "%.1fKB", Double(count) / 1_024)
        }
        return "\(count)B"
    }

    private static func replacing(_ pattern: String, in value: String, with replacement: String) -> String {
        value.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
}
