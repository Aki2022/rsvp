import Foundation

public enum DiagramHTMLError: Error, Equatable, Sendable {
    case empty
    case tooLarge
    case invalidDocument
    case activeContent
}

/// Validates model-generated diagram HTML and injects a restrictive Content-Security-Policy.
/// Port of the app's diagram HTML preparation.
public enum DiagramHTMLValidator {
    public static let maximumByteCount = 1_500_000

    private static let contentSecurityPolicy = "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; script-src 'none'; connect-src 'none'; media-src 'none'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"

    private static let forbiddenPatterns = [
        #"<\s*script\b"#,
        #"<\s*iframe\b"#,
        #"<\s*object\b"#,
        #"<\s*embed\b"#,
        #"<\s*form\b"#,
        #"<\s*a\b"#,
        #"\bhref\s*="#,
        #"javascript\s*:"#,
        #"(?is)<meta\b[^>]*http-equiv\s*=\s*["']?\s*refresh\b"#,
    ]

    /// Strips an optional Markdown code fence, validates the document, and returns it with the CSP meta tag injected.
    public static func prepare(_ output: String) throws -> String {
        var html = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if html.hasPrefix("```"), let firstNewline = html.firstIndex(of: "\n"), html.hasSuffix("```") {
            html = String(html[html.index(after: firstNewline)..<html.index(html.endIndex, offsetBy: -3)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !html.isEmpty else { throw DiagramHTMLError.empty }
        guard html.utf8.count <= maximumByteCount else { throw DiagramHTMLError.tooLarge }

        let lowercased = html.lowercased()
        guard lowercased.contains("<!doctype html"),
              lowercased.contains("<html"), lowercased.contains("</html>"),
              lowercased.contains("<head"), lowercased.contains("<body"), lowercased.contains("</body>")
        else {
            throw DiagramHTMLError.invalidDocument
        }

        for pattern in forbiddenPatterns {
            // Case-insensitive: HTML tag and attribute names are not case-sensitive (<SCRIPT> must be rejected too).
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  expression.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) == nil
            else {
                throw DiagramHTMLError.activeContent
            }
        }

        guard let headExpression = try? NSRegularExpression(pattern: #"<head\b[^>]*>"#, options: [.caseInsensitive]),
              let headMatch = headExpression.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let headRange = Range(headMatch.range, in: html)
        else {
            throw DiagramHTMLError.invalidDocument
        }

        let policyTag = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\"><meta charset=\"utf-8\">"
        html.insert(contentsOf: policyTag, at: headRange.upperBound)
        guard html.utf8.count <= maximumByteCount else { throw DiagramHTMLError.tooLarge }
        return html
    }
}
