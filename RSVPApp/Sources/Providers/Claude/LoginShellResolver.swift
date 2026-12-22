import Foundation
import RSVPCore

/// Why a configured CLI command cannot run. Every message is safe to show.
enum CLICommandError: Error, Equatable, Sendable {
    case invalidCommand
    case commandNotFound
    case commandNotExecutable
    case resolutionFailed

    var userMessage: String { userMessage(.japanese) }

    func userMessage(_ language: ResolvedLanguage) -> String {
        switch self {
        case .invalidCommand:
            language == .english ? "Enter a command name or the absolute path to an executable." : "CLIのパスの形式が正しくありません。コマンド名か、実行可能ファイルの絶対パスを入力してください。"
        case .commandNotFound:
            language == .english ? "CLI not found on the login shell PATH. Enter its absolute path in Settings → AI." : "ログインシェルのPATHにCLIが見つかりません。設定画面でCLIの絶対パスを指定してください。"
        case .commandNotExecutable:
            language == .english ? "Cannot run the CLI. Check its path and execute permission." : "CLIを実行できません。設定画面のパスと実行権限を確認してください。"
        case .resolutionFailed:
            language == .english ? "Could not load the CLI environment from the login shell." : "ログインシェルからCLIの実行環境を取得できませんでした。"
        }
    }
}

/// A CLI executable and the environment it runs with.
struct ResolvedCLICommand: Equatable, Sendable {
    let executable: URL
    let environment: [String: String]
}

/// Resolves a configured CLI through the interactive login zsh, so the CLI sees the same PATH,
/// config directory and subscription OAuth values as Terminal does.
///
/// Only the allowlisted values come back, through a NUL-delimited marker block. Anything the
/// shell start-up files print before the marker is ignored. API-billing and alternate-provider
/// variables are removed from both the zsh environment and the CLI environment.
struct LoginShellResolver: Sendable {
    static let markerName = "RSVP_SHELL_ENV_V1"
    static let loginShellArguments = ["-lic"]

    /// `$1` is the command name (empty for an absolute path). Prints the marker, then seven NUL-terminated fields:
    /// PATH, HOME, CLAUDE_CONFIG_DIR, CLAUDE_CODE_OAUTH_TOKEN, CLAUDE_CODE_OAUTH_REFRESH_TOKEN,
    /// CLAUDE_CODE_OAUTH_SCOPES and the resolved command path.
    static let resolutionScript = #"command_path=""; if [[ -n "$1" ]]; then command_path="$(whence -p -- "$1")"; fi; print -r -N -- "" RSVP_SHELL_ENV_V1 "$PATH" "$HOME" "${CLAUDE_CONFIG_DIR-}" "${CLAUDE_CODE_OAUTH_TOKEN-}" "${CLAUDE_CODE_OAUTH_REFRESH_TOKEN-}" "${CLAUDE_CODE_OAUTH_SCOPES-}" "$command_path""#

    static let commandNamePattern = #"\A[A-Za-z0-9][A-Za-z0-9._+-]*\z"#
    private static let shellValueCount = 7
    private static let maximumShellOutputBytes = 256 * 1024
    private static let maximumShellErrorBytes = 8 * 1024

    let loginShell: URL
    let baseEnvironment: [String: String]

    init(
        loginShell: URL = URL(fileURLWithPath: "/bin/zsh"),
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.loginShell = loginShell
        self.baseEnvironment = baseEnvironment
    }

    /// Checks the configured command without running anything. Accepts an executable name or an existing executable absolute path.
    static func validateCommand(_ command: String) throws {
        guard !command.isEmpty,
              !command.unicodeScalars.contains(where: { $0 == "\0" || $0 == "\n" || $0 == "\r" })
        else {
            throw CLICommandError.invalidCommand
        }

        if command.hasPrefix("/") {
            guard !command.contains(where: \.isWhitespace) else { throw CLICommandError.invalidCommand }
            guard FileManager.default.isExecutableFile(atPath: command) else {
                throw CLICommandError.commandNotExecutable
            }
            return
        }

        guard command.range(of: commandNamePattern, options: .regularExpression) != nil else {
            throw CLICommandError.invalidCommand
        }
    }

    /// Removes API-billing, cloud-provider and managed-host variables so that the CLI uses the subscription login.
    static func subscriptionOnlyClaudeEnvironment(from environment: [String: String]) -> [String: String] {
        CLIDiagnostics.subscriptionOnlyClaudeEnvironment(from: environment).filter { name, _ in
            name.uppercased() != "CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST"
        }
    }

    /// Validates the command, then resolves its executable and environment through the login shell.
    func resolve(command: String) async throws -> ResolvedCLICommand {
        let resolver = self
        return try await CLIProcessRunner.runInBackground { session in
            try resolver.resolveBlocking(command: command, session: session)
        }
    }

    private func resolveBlocking(command: String, session: CLIProcessSession) throws -> ResolvedCLICommand {
        try Self.validateCommand(command)
        let isAbsolutePath = command.hasPrefix("/")

        let workingDirectory = try CLIWorkingDirectory.makeEmpty()
        defer { CLIWorkingDirectory.remove(workingDirectory) }

        let result: CLIProcessResult
        do {
            result = try CLIProcessRunner.run(
                executable: loginShell,
                arguments: Self.loginShellArguments + [Self.resolutionScript, "rsvp-command-resolution", isAbsolutePath ? "" : command],
                environment: Self.subscriptionOnlyClaudeEnvironment(from: baseEnvironment),
                currentDirectory: workingDirectory,
                standardInput: Data(),
                standardOutputLimit: Self.maximumShellOutputBytes,
                standardErrorLimit: Self.maximumShellErrorBytes,
                session: session
            )
        } catch CLIProcessError.launchFailed {
            throw CLICommandError.resolutionFailed
        }

        guard result.status == 0, !result.standardOutputTruncated else {
            throw CLICommandError.resolutionFailed
        }

        let fields = result.standardOutput.split(separator: 0, omittingEmptySubsequences: false)
        guard let markerIndex = fields.firstIndex(where: { String(decoding: $0, as: UTF8.self) == Self.markerName }) else {
            throw CLICommandError.resolutionFailed
        }
        let valuesStart = markerIndex + 1
        guard fields.count >= valuesStart + Self.shellValueCount else {
            throw CLICommandError.resolutionFailed
        }

        func shellValue(_ offset: Int) throws -> String {
            guard let value = String(data: Data(fields[valuesStart + offset]), encoding: .utf8) else {
                throw CLICommandError.resolutionFailed
            }
            return value
        }

        let loginPath = try shellValue(0)
        let shellHome = try shellValue(1)
        let shellConfigDirectory = try shellValue(2)
        let shellAccessToken = try shellValue(3)
        let shellRefreshToken = try shellValue(4)
        let shellScopes = try shellValue(5)
        let resolvedCommandPath = try shellValue(6)

        guard !loginPath.isEmpty else { throw CLICommandError.resolutionFailed }

        let executable: URL
        if isAbsolutePath {
            executable = URL(fileURLWithPath: command)
        } else {
            guard !resolvedCommandPath.isEmpty else { throw CLICommandError.commandNotFound }
            guard resolvedCommandPath.hasPrefix("/"),
                  FileManager.default.isExecutableFile(atPath: resolvedCommandPath)
            else {
                throw CLICommandError.commandNotExecutable
            }
            executable = URL(fileURLWithPath: resolvedCommandPath)
        }

        var environment = Self.subscriptionOnlyClaudeEnvironment(from: baseEnvironment)
        environment["PATH"] = loginPath
        if !shellHome.isEmpty {
            environment["HOME"] = shellHome
        }
        for (name, value) in [
            ("CLAUDE_CONFIG_DIR", shellConfigDirectory),
            ("CLAUDE_CODE_OAUTH_TOKEN", shellAccessToken),
            ("CLAUDE_CODE_OAUTH_REFRESH_TOKEN", shellRefreshToken),
            ("CLAUDE_CODE_OAUTH_SCOPES", shellScopes),
        ] {
            if value.isEmpty {
                environment.removeValue(forKey: name)
            } else {
                environment[name] = value
            }
        }

        return ResolvedCLICommand(executable: executable, environment: environment)
    }
}
