import Foundation

/// Why a note file could not be turned into readable text. Each case has its own message in the app.
public enum NoteLoadFailure: Error, Equatable, Sendable {
    case notFound
    /// Not a `.md` / `.txt` file, or a folder.
    case unsupportedType
    case tooLarge(maximumBytes: Int)
    case notUTF8
    case permissionDenied
    /// Any other read error (for example a cloud file that failed to download).
    case unreadable
    /// Nothing is left after removing front matter, syntax and URLs.
    case nothingReadable
    /// Obsidian's own vault list could not be read.
    case vaultConfigUnreadable
    case vaultNotFound
    /// The link points outside every known vault.
    case outsideVault
    /// An `obsidian://` link that names no file.
    case missingTarget
    /// Reading did not finish in time (set by the app, which owns the clock).
    case timedOut
}

/// The file types this app reads. Everything else is refused.
public enum NoteFileKind: Equatable, Sendable {
    case markdown
    case plainText

    public init?(fileURL: URL) {
        switch fileURL.pathExtension.lowercased() {
        case "md": self = .markdown
        case "txt": self = .plainText
        default: return nil
        }
    }

    static func hasSupportedExtension(_ path: String) -> Bool {
        NoteFileKind(fileURL: URL(fileURLWithPath: path, isDirectory: false)) != nil
    }
}

/// An `obsidian://` link, as written. Resolve it with `ObsidianVaultResolver`.
public struct ObsidianLink: Equatable, Sendable {
    public let vault: String?
    public let file: String?
    public let path: String?

    public init(vault: String?, file: String?, path: String?) {
        self.vault = vault
        self.file = file
        self.path = path
    }
}

/// Clipboard text that names a file instead of being the text to read.
public enum ClipboardFileReference: Equatable, Sendable {
    case file(URL)
    case obsidian(ObsidianLink)

    /// Returns `nil` for ordinary text. A reference is a single line that is an absolute path
    /// with an extension (`/…` or `~/…`, optionally quoted or shell-escaped), a `file://` URL,
    /// or an `obsidian://open` / `obsidian://vault/…` link.
    public static func parse(_ text: String, homeDirectory: URL) -> ClipboardFileReference? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) else { return nil }

        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("obsidian://") {
            return obsidianLink(trimmed).map(ClipboardFileReference.obsidian)
        }
        if lowered.hasPrefix("file://") {
            guard let url = URL(string: trimmed), url.isFileURL, !url.path.isEmpty else { return nil }
            return .file(URL(fileURLWithPath: url.path, isDirectory: false))
        }
        return absolutePath(trimmed, homeDirectory: homeDirectory)
            .map { .file(URL(fileURLWithPath: $0, isDirectory: false)) }
    }

    private static func absolutePath(_ text: String, homeDirectory: URL) -> String? {
        var candidate = text
        for quote in ["\"", "'"] where candidate.count >= 2 && candidate.hasPrefix(quote) && candidate.hasSuffix(quote) {
            candidate = String(candidate.dropFirst().dropLast())
        }
        // Paths dragged into a terminal escape spaces and other characters with a backslash.
        candidate = candidate.replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)

        if candidate.hasPrefix("~/") {
            let home = homeDirectory.path.hasSuffix("/") ? String(homeDirectory.path.dropLast()) : homeDirectory.path
            candidate = home + "/" + candidate.dropFirst(2)
        }
        guard candidate.hasPrefix("/") else { return nil }
        guard !URL(fileURLWithPath: candidate, isDirectory: false).pathExtension.isEmpty else { return nil }
        return candidate
    }

    private static func obsidianLink(_ text: String) -> ObsidianLink? {
        guard let components = URLComponents(string: text) else { return nil }
        switch components.host?.lowercased() {
        case "open":
            func value(_ name: String) -> String? {
                components.queryItems?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
            }
            return ObsidianLink(vault: value("vault"), file: value("file"), path: value("path"))
        case "vault":
            let parts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard let vault = parts.first else { return nil }
            let file = parts.dropFirst().joined(separator: "/")
            return ObsidianLink(vault: vault, file: file.isEmpty ? nil : file, path: nil)
        default:
            return nil
        }
    }
}

/// Finds the file an `obsidian://` link names, using Obsidian's own vault list
/// (`obsidian.json`: `{"vaults": {"<id>": {"path": "/…"}}}`). Never returns a path outside a vault.
public enum ObsidianVaultResolver {
    public static func resolve(_ link: ObsidianLink, vaultConfig: Data?) -> Result<URL, NoteLoadFailure> {
        guard
            let vaultConfig,
            let object = try? JSONSerialization.jsonObject(with: vaultConfig) as? [String: Any],
            let vaults = object["vaults"] as? [String: Any]
        else {
            return .failure(.vaultConfigUnreadable)
        }
        let roots: [(id: String, root: URL)] = vaults.compactMap { id, value in
            guard let path = (value as? [String: Any])?["path"] as? String, path.hasPrefix("/") else { return nil }
            return (id, URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
        }

        if let path = link.path {
            let candidate = withNoteExtension(URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL)
            guard roots.contains(where: { isInside(candidate, root: $0.root) }) else { return .failure(.outsideVault) }
            return .success(candidate)
        }

        guard let vault = link.vault else { return .failure(.missingTarget) }
        guard let root = roots.first(where: { $0.id == vault })?.root
            ?? roots.first(where: { $0.root.lastPathComponent == vault })?.root
        else {
            return .failure(.vaultNotFound)
        }
        guard let file = link.file else { return .failure(.missingTarget) }

        let joined = URL(fileURLWithPath: rootPath(root) + "/" + file, isDirectory: false).standardizedFileURL
        let candidate = withNoteExtension(joined)
        guard isInside(candidate, root: root) else { return .failure(.outsideVault) }
        return .success(candidate)
    }

    /// Obsidian links usually omit `.md`.
    private static func withNoteExtension(_ url: URL) -> URL {
        NoteFileKind(fileURL: url) != nil ? url : URL(fileURLWithPath: url.path + ".md", isDirectory: false)
    }

    private static func rootPath(_ root: URL) -> String {
        let path = root.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    private static func isInside(_ candidate: URL, root: URL) -> Bool {
        candidate.path.hasPrefix(rootPath(root) + "/")
    }
}

/// Turns a note's raw text into text worth reading. Plain text only loses its front matter;
/// Markdown also loses its syntax and Obsidian's (wiki links keep their visible text, tags keep the word).
public enum NoteTextCleaner {
    public static func readableText(_ source: String, kind: NoteFileKind) -> String {
        var text = source.hasPrefix("\u{FEFF}") ? String(source.dropFirst()) : source
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = removingFrontMatter(text)
        switch kind {
        case .plainText:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .markdown:
            return plainText(fromMarkdown: text)
        }
    }

    /// Removes a leading YAML block delimited by `---` and a closing `---` or `...` line.
    /// An unclosed block is not front matter and is kept.
    static func removingFrontMatter(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return text }
        guard let closing = lines.dropFirst().firstIndex(where: {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line == "---" || line == "..."
        }) else {
            return text
        }
        lines.removeSubrange(0...closing)
        return lines.joined(separator: "\n")
    }

    private static let obsidianRules: [(pattern: String, template: String)] = [
        (#"(?s)%%.*?%%"#, ""),                                   // Obsidian comments
        (#"(?s)<!--.*?-->"#, ""),                                // HTML comments
        (#"!\[\[[^\]\n]*\]\]"#, ""),                             // embeds
        (#"!\[[^\]\n]*\]\([^)\n]*\)"#, ""),                      // Markdown images
        (#"\[\[[^\]|\n]*\|([^\]\n]*)\]\]"#, "$1"),               // [[note|alias]] → alias
        (#"(?m)^\[\^[^\]\n]+\]:[ \t]*"#, ""),                    // footnote definition markers
        (#"\[\^[^\]\n]+\]"#, ""),                                // footnote references
        (#"(?m)^([ \t]*>[ \t]*)\[![^\]\n]+\][+-]?[ \t]*"#, "$1"), // callout types
        (#"(?m)^([ \t]*[-+*][ \t]+)\[[ xX/-]\][ \t]+"#, "$1"),   // task checkboxes
        (#"==([^=\n]+)=="#, "$1"),                               // highlights
        (#"(?m)^[ \t]{0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*(?:\n|$)"#, ""), // horizontal rules
        (#"(?m)^[ \t]*\|?[ \t]*:?-{3,}:?[ \t]*(?:\|[ \t]*:?-{3,}:?[ \t]*)*\|?[ \t]*(?:\n|$)"#, ""), // table separators
        (#"(?m)^[ \t]*\|(.*)\|[ \t]*$"#, "$1"),                   // table row edges
        (#"(?<![\p{L}\p{N}_&/#\]\)\\])#(?=[\p{L}\p{N}_/-]*[\p{L}_/-])([\p{L}\p{N}_/-]+)"#, "$1"), // #tag → tag
    ]

    static func plainText(fromMarkdown source: String) -> String {
        var text = source
        for rule in obsidianRules {
            text = text.replacingOccurrences(of: rule.pattern, with: rule.template, options: .regularExpression)
        }
        text = replacingWikiLinks(in: text)
        text = text.replacingOccurrences(of: "|", with: " ")
        text = removingUnderscoreAndCodeMarkup(text)
        // The shared cleaner deletes every `_`; the ones still here belong to words (file names, snake_case).
        text = text.replacingOccurrences(of: "_", with: keptUnderscore)
        text = TextCleaner.removingMarkdownSyntax(from: text)
        text = text.replacingOccurrences(of: keptUnderscore, with: "_")
        return text
            .replacingOccurrences(of: #"(?m)^[ \t]+|[ \t]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Private-use character that stands in for a kept `_` while the shared cleaner runs.
    private static let keptUnderscore = "\u{E000}"

    /// Unwraps inline code and `_`/`__` emphasis the way CommonMark reads them: an underscore run
    /// only opens or closes emphasis when no letter or digit touches its outer side.
    private static func removingUnderscoreAndCodeMarkup(_ text: String) -> String {
        var result = ""
        var rest = Substring(text)
        // Inline code keeps its content verbatim; `_` inside it is never emphasis.
        while let open = rest.range(of: #"`(?!`)"#, options: .regularExpression),
              let close = rest[open.upperBound...].range(of: "`"),
              !rest[open.upperBound..<close.lowerBound].contains("\n"),
              !rest[open.upperBound..<close.lowerBound].isEmpty {
            result += unwrappingUnderscoreEmphasis(String(rest[..<open.lowerBound]))
            result += rest[open.upperBound..<close.lowerBound].replacingOccurrences(of: "_", with: keptUnderscore)
            rest = rest[close.upperBound...]
        }
        return result + unwrappingUnderscoreEmphasis(String(rest))
    }

    private static func unwrappingUnderscoreEmphasis(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?<![\p{L}\p{N}_])(__?)(?=\S)(.+?)(?<=\S)\1(?![\p{L}\p{N}_])"#,
            with: "$2",
            options: .regularExpression
        )
    }

    /// `[[note]]` → `note`, `[[note#heading]]` → `note heading`, `[[note#^block]]` → `note`.
    private static func replacingWikiLinks(in text: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: #"\[\[([^\]\n]*)\]\]"#) else { return text }
        var result = text
        let matches = expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        for match in matches.reversed() {
            let target = (text as NSString).substring(with: match.range(at: 1))
            let visible = target
                .replacingOccurrences(of: #"#\^[^#]*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "#", with: " ")
                .trimmingCharacters(in: .whitespaces)
            result = (result as NSString).replacingCharacters(in: match.range, with: visible)
        }
        return result
    }
}

/// Reads a `.md` / `.txt` file and returns its readable text.
public struct NoteFileLoader: Sendable {
    /// Notes larger than this are refused rather than loaded into the Reader.
    public static let defaultMaximumBytes = 2 * 1024 * 1024

    public let maximumBytes: Int

    public init(maximumBytes: Int = NoteFileLoader.defaultMaximumBytes) {
        self.maximumBytes = maximumBytes
    }

    public func load(_ url: URL) -> Result<String, NoteLoadFailure> {
        guard let kind = NoteFileKind(fileURL: url) else { return .failure(.unsupportedType) }

        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            return .failure(Self.failure(for: error))
        }
        if let type = attributes[.type] as? FileAttributeType, type == .typeDirectory {
            return .failure(.unsupportedType)
        }
        if let size = attributes[.size] as? NSNumber, size.intValue > maximumBytes {
            return .failure(.tooLarge(maximumBytes: maximumBytes))
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure(Self.failure(for: error))
        }
        guard data.count <= maximumBytes else { return .failure(.tooLarge(maximumBytes: maximumBytes)) }
        guard let raw = String(data: data, encoding: .utf8) else { return .failure(.notUTF8) }

        let text = NoteTextCleaner.readableText(raw, kind: kind)
        guard !TextCleaner.removingURLs(from: text).isEmpty else { return .failure(.nothingReadable) }
        return .success(text)
    }

    private static func failure(for error: any Error) -> NoteLoadFailure {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError: return .notFound
            case NSFileReadNoPermissionError: return .permissionDenied
            default: break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch Int32(nsError.code) {
            case ENOENT: return .notFound
            case EACCES, EPERM: return .permissionDenied
            default: break
            }
        }
        return .unreadable
    }
}

/// Loads any clipboard file reference, resolving `obsidian://` links through Obsidian's vault list.
public struct NoteReferenceLoader: Sendable {
    /// Where Obsidian keeps its vault list on macOS.
    public static var defaultObsidianConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
    }

    public let obsidianConfigURL: URL
    public let fileLoader: NoteFileLoader

    public init(obsidianConfigURL: URL = NoteReferenceLoader.defaultObsidianConfigURL, fileLoader: NoteFileLoader = NoteFileLoader()) {
        self.obsidianConfigURL = obsidianConfigURL
        self.fileLoader = fileLoader
    }

    public func load(_ reference: ClipboardFileReference) -> Result<String, NoteLoadFailure> {
        switch reference {
        case let .file(url):
            return fileLoader.load(url)
        case let .obsidian(link):
            let config = try? Data(contentsOf: obsidianConfigURL)
            return ObsidianVaultResolver.resolve(link, vaultConfig: config).flatMap(fileLoader.load)
        }
    }
}
