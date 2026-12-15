import Foundation

/// Reading chunks from BudouX phrases: URLs removed, text split on whitespace,
/// each piece split into phrases, and phrases longer than `maximumChunkLength`
/// split into fixed-size slices. Platform-neutral: the same input gives the same
/// chunks on every OS, which is what the golden fixtures rely on.
public struct BudouXChunker: Sendable {
    public static let maximumChunkLength = 32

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
            .flatMap(Self.splitLongChunk)
    }

    static func splitLongChunk(_ token: String) -> [String] {
        let characters = Array(token)
        guard characters.count > maximumChunkLength else { return [token] }

        return stride(from: 0, to: characters.count, by: maximumChunkLength).map { start in
            let end = min(start + maximumChunkLength, characters.count)
            return String(characters[start..<end])
        }
    }
}
