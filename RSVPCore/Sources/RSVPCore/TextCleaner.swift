import Foundation

/// Text clean-up shared by reading and AI requests. Platform-neutral layer:
/// behavior is fixed by Fixtures/neutral/url-removal.json and markdown-removal.json.
public enum TextCleaner {
    private static let urlPattern = #"(?i)(?:https?://|www\.)[^\s<>「」『』。、，！？；：]+|(?<![@\w.-])(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}(?::\d+)?(?:[/?#][^\s<>「」『』。、，！？；：]*)?(?![@\w-])"#

    /// Replaces URLs and bare domains with a space, keeping trailing punctuation.
    /// Returns the source unchanged when it contains no URL.
    public static func removingURLs(from source: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: urlPattern) else { return source }

        let sourceNSString = source as NSString
        let matches = expression.matches(
            in: source,
            range: NSRange(location: 0, length: sourceNSString.length)
        )
        guard !matches.isEmpty else { return source }

        let trailingPunctuation = CharacterSet(charactersIn: ".,!?;:、。，；：！？")
        var cleaned = source
        for match in matches.reversed() {
            var range = match.range
            while range.length > 0 {
                let lastCharacterRange = NSRange(location: NSMaxRange(range) - 1, length: 1)
                let lastCharacter = sourceNSString.substring(with: lastCharacterRange)
                guard
                    let scalar = lastCharacter.unicodeScalars.first,
                    trailingPunctuation.contains(scalar)
                else {
                    break
                }
                range.length -= 1
            }

            guard range.length > 0 else { continue }
            cleaned = (cleaned as NSString).replacingCharacters(in: range, with: " ")
        }

        return cleaned
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes Markdown syntax from generated text (used before reading a summary).
    public static func removingMarkdownSyntax(from source: String) -> String {
        let linkPattern = #"\[([^\]]+)\]\([^)]*\)"#
        var cleaned = source
        if let links = try? NSRegularExpression(pattern: linkPattern) {
            let range = NSRange(location: 0, length: (cleaned as NSString).length)
            cleaned = links.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "$1")
        }

        let syntaxPatterns = [
            #"(?m)^\s{0,3}#{1,6}\s*"#,
            #"(?m)^\s*>\s?"#,
            #"(?m)^\s*[-+*]\s+"#,
            #"(?m)^\s*\d+[.)]\s+"#,
            #"```[^\n]*"#,
            #"\*\*|__|~~|[*_`]"#,
        ]
        for pattern in syntaxPatterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(location: 0, length: (cleaned as NSString).length)
            cleaned = expression.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
        }

        return cleaned
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
