import Foundation

/// Reading chunks from BudouX phrases: URLs removed, text split on whitespace,
/// each piece split into phrases. The candidate replacement for
/// NaturalLanguageChunker (workstream ISSUE-03); not used by the reader until the
/// owner's comparison decides.
public struct BudouXChunker: Sendable {
    private let parser: BudouXParser

    public init(parser: BudouXParser) {
        self.parser = parser
    }

    public init() throws {
        self.init(parser: try BudouXParser.japanese())
    }

    public func chunks(for source: String) -> [String] {
        TextCleaner.removingURLs(from: source)
            .split(whereSeparator: \.isWhitespace)
            .flatMap { parser.parse(String($0)) }
    }
}
