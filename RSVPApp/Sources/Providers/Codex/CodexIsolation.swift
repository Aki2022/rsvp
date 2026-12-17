import Foundation
import RSVPCore

/// Only the executable and the three login-shell values needed for a Codex run cross the resolution boundary.
struct CodexLoginShellResolver: Sendable {
    static let markerName = "CODEX_SHELL_ENV_V1"
    private static let resolutionScript = #"command_path=""; if [[ -n "$1" ]]; then command_path="$(whence -p -- "$1")"; fi; print -r -N -- "" CODEX_SHELL_ENV_V1 "$PATH" "$HOME" "$CODEX_HOME" "$command_path""#

    let loginShell: URL
    let baseEnvironment: [String: String]

    init(
        loginShell: URL = URL(fileURLWithPath: "/bin/zsh"),
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.loginShell = loginShell
        self.baseEnvironment = baseEnvironment
    }

    static func validateCommand(_ command: String) throws {
        if command.hasPrefix("/") {
            let segments = command.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
            guard segments.allSatisfy({ $0.range(of: #"\A[A-Za-z0-9._+-]+\z"#, options: .regularExpression) != nil
                && $0 != "." && $0 != ".."
            }) else { throw CLICommandError.invalidCommand }
            try requireExecutable(at: command)
        } else if command.range(of: LoginShellResolver.commandNamePattern, options: .regularExpression) == nil {
            throw CLICommandError.invalidCommand
        }
    }

    static func subscriptionEnvironment(_ environment: [String: String]) -> [String: String] {
        CLIDiagnostics.subscriptionOnlyCodexEnvironment(from: environment).filter { name, _ in
            let upper = name.uppercased()
            return !upper.hasPrefix("OPENAI_") && !upper.hasPrefix("CODEX_API_")
        }
    }

    func resolve(command: String) async throws -> ResolvedCLICommand {
        try await CLIProcessRunner.runInBackground { session in
            try resolveBlocking(command: command, session: session)
        }
    }

    private func resolveBlocking(command: String, session: CLIProcessSession) throws -> ResolvedCLICommand {
        try Self.validateCommand(command)
        let absolute = command.hasPrefix("/")
        let directory = try CLIWorkingDirectory.makeEmpty()
        defer { CLIWorkingDirectory.remove(directory) }

        let result: CLIProcessResult
        do {
            result = try CLIProcessRunner.run(
                executable: loginShell,
                arguments: ["-lic", Self.resolutionScript, "rsvp-codex-resolution", absolute ? "" : command],
                environment: Self.subscriptionEnvironment(baseEnvironment),
                currentDirectory: directory,
                standardInput: Data(),
                standardOutputLimit: 256 * 1024,
                standardErrorLimit: 8 * 1024,
                session: session
            )
        } catch CLIProcessError.launchFailed {
            throw CLICommandError.resolutionFailed
        }
        guard result.status == 0, !result.standardOutputTruncated else {
            throw CLICommandError.resolutionFailed
        }

        let fields = result.standardOutput.split(separator: 0, omittingEmptySubsequences: false)
        guard let marker = fields.firstIndex(where: { $0.elementsEqual(Self.markerName.utf8) }),
              fields.count > marker + 5,
              fields[marker + 5].isEmpty,
              let path = String(bytes: fields[marker + 1], encoding: .utf8), !path.isEmpty,
              let home = String(bytes: fields[marker + 2], encoding: .utf8), home.hasPrefix("/"),
              let codexHome = String(bytes: fields[marker + 3], encoding: .utf8),
              codexHome.isEmpty || codexHome.hasPrefix("/"),
              let commandPath = String(bytes: fields[marker + 4], encoding: .utf8)
        else { throw CLICommandError.resolutionFailed }

        if !absolute && commandPath.isEmpty {
            // whence -p skips non-executable files. Distinguish those from an absent command.
            for directory in path.split(separator: ":") where directory.hasPrefix("/") {
                if FileManager.default.fileExists(atPath: "\(directory)/\(command)") {
                    throw CLICommandError.commandNotExecutable
                }
            }
            throw CLICommandError.commandNotFound
        }
        let executable = absolute ? command : commandPath
        guard executable.hasPrefix("/") else { throw CLICommandError.commandNotExecutable }
        try Self.requireExecutable(at: executable)
        return ResolvedCLICommand(
            executable: URL(fileURLWithPath: executable),
            environment: ["PATH": path, "HOME": home, "CODEX_HOME": codexHome]
        )
    }

    private static func requireExecutable(at path: String) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw CLICommandError.commandNotFound
        }
        guard !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: path) else {
            throw CLICommandError.commandNotExecutable
        }
    }
}

/// One disposable run. HOME is isolated as well because Codex can discover skills outside CODEX_HOME.
struct CodexIsolation: Sendable {
    private let root: URL
    let workingDirectory: URL
    let environment: [String: String]
    let hasOAuthFile: Bool

    init(resolved: ResolvedCLICommand) throws {
        let root = try CLIWorkingDirectory.makeEmpty().resolvingSymlinksInPath()
        let privateDirectory: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        do {
            let fm = FileManager.default
            try fm.setAttributes(privateDirectory, ofItemAtPath: root.path)
            let home = root.appendingPathComponent("home", isDirectory: true)
            let codexHome = root.appendingPathComponent("codex", isDirectory: true)
            let cwd = root.appendingPathComponent("work", isDirectory: true)
            for directory in [home, codexHome, cwd] {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: privateDirectory)
            }

            self.root = root
            workingDirectory = cwd
            hasOAuthFile = try Self.stageOAuth(from: resolved.environment, to: codexHome)
            environment = CodexLoginShellResolver.subscriptionEnvironment([
                "PATH": resolved.environment["PATH"] ?? "/usr/bin:/bin",
                "HOME": home.path,
                "CODEX_HOME": codexHome.path,
            ])
        } catch {
            CLIWorkingDirectory.remove(root)
            throw error
        }
    }

    var arguments: [String] {
        // Keep the live verification script's isolated invocation in sync.
        [
            "--no-daemon", "-a", "never", "exec", "-s", "read-only", "-C", workingDirectory.path,
            "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--ignore-rules",
            "--disable", "hooks", "--disable", "plugins", "--disable", "shell_tool", "--disable", "unified_exec",
            "-c", "web_search=\"disabled\"", "-c", "forced_login_method=\"chatgpt\"",
            "-c", "cli_auth_credentials_store=\"file\"", "--color", "never", "--json", "-",
        ]
    }

    func remove() {
        CLIWorkingDirectory.remove(root)
    }

    /// Copy only ChatGPT OAuth fields into the private run directory. In particular, a login
    /// file can contain an API key even when ChatGPT tokens are present.
    private static func stageOAuth(from environment: [String: String], to directory: URL) throws -> Bool {
        guard let home = environment["HOME"] else { return false }
        let configuredHome = environment["CODEX_HOME"] ?? ""
        let source = URL(fileURLWithPath: configuredHome.isEmpty ? home : configuredHome)
            .appendingPathComponent(configuredHome.isEmpty ? ".codex/auth.json" : "auth.json")
            .resolvingSymlinksInPath()
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return false }
        guard let attributes = try? fm.attributesOfItem(atPath: source.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let data = try? Data(contentsOf: source),
              let auth = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              auth["auth_mode"] == nil || auth["auth_mode"] as? String == "chatgpt",
              let tokens = auth["tokens"] as? [String: Any],
              ["id_token", "access_token", "refresh_token"].allSatisfy({ (tokens[$0] as? String)?.isEmpty == false })
        else { return false }

        let allowedTokenFields: Set<String> = [
            "id_token", "access_token", "refresh_token", "account_id", "oauth_provenance", "login_owner_id",
        ]
        var isolatedAuth: [String: Any] = [
            "auth_mode": "chatgpt",
            "tokens": tokens.filter { allowedTokenFields.contains($0.key) },
        ]
        isolatedAuth["last_refresh"] = auth["last_refresh"]

        let destination = directory.appendingPathComponent("auth.json")
        try JSONSerialization.data(withJSONObject: isolatedAuth).write(to: destination, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        return true
    }
}
