import Foundation

public enum AIProviderKind: String, CaseIterable, Codable, Sendable {
    case appleFoundationModels
    case claudeCode
    case codex
}

public enum ProviderAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)
}

/// The failure categories every provider maps its errors into.
public enum AIError: Error, Equatable, Sendable {
    case contentRestricted
    case contextExceeded
    case unsupportedLanguage
    case rateLimited(resetAt: Date?)
    case networkOrTimeout
    case cliOrAuth(detail: String, safeDiagnostic: String?)
    case other(String)
}

public struct AIRequest: Equatable, Sendable {
    public let sourceText: String
    public let userPrompt: String
    public let language: ResolvedLanguage
    public let feature: PromptFeature
    public let targetQuizCount: Int

    public init(
        sourceText: String,
        userPrompt: String,
        language: ResolvedLanguage,
        feature: PromptFeature,
        targetQuizCount: Int
    ) {
        self.sourceText = sourceText
        self.userPrompt = userPrompt
        self.language = language
        self.feature = feature
        self.targetQuizCount = targetQuizCount
    }
}

public protocol AIProvider: Sendable {
    var kind: AIProviderKind { get }
    func availability() async -> ProviderAvailability
    func generate(_ request: AIRequest) async throws -> String
}

public enum AFMRouteDecision: Equatable, Sendable {
    case onDevice
    case cloud
    case onDeviceChunked
    case declinedDiagramCloudUnavailable
}

/// Chooses where Apple Foundation Models work runs. Diagrams never fall back to on-device chunking.
public enum AFMRoutePolicy {
    public static func decide(
        feature: PromptFeature,
        fitsOnDevice: Bool,
        cloudEnabled: Bool,
        isMacOS27OrLater: Bool,
        cloudAvailable: Bool
    ) -> AFMRouteDecision {
        let cloudUsable = cloudEnabled && isMacOS27OrLater && cloudAvailable

        if feature == .diagram {
            return cloudUsable ? .cloud : .declinedDiagramCloudUnavailable
        }
        if fitsOnDevice {
            return .onDevice
        }
        return cloudUsable ? .cloud : .onDeviceChunked
    }
}

/// Splits text into sections of at most `maxCharactersPerSection` characters.
/// Breaks at paragraphs first, then sentences, then characters. Keeps all non-whitespace text in order,
/// never returns an empty section, and returns [] for blank input.
public enum TextSectionSplitter {
    public static func split(_ text: String, maxCharactersPerSection: Int) -> [String] {
        let limit = max(1, maxCharactersPerSection)

        var segments: [Segment] = []
        for paragraph in paragraphs(in: text) {
            var startsParagraph = true
            for sentence in sentences(in: paragraph) {
                for chunk in chunks(of: sentence, limit: limit) {
                    segments.append(Segment(text: chunk, startsParagraph: startsParagraph))
                    startsParagraph = false
                }
            }
        }

        var sections: [String] = []
        var current = ""
        for segment in segments {
            let separator = segment.startsParagraph && !current.isEmpty ? "\n\n" : ""
            if current.count + separator.count + segment.text.count <= limit {
                current += separator + segment.text
            } else {
                appendTrimmed(current, to: &sections)
                current = segment.text
            }
        }
        appendTrimmed(current, to: &sections)
        return sections
    }

    private struct Segment {
        let text: String
        let startsParagraph: Bool
    }

    private static func paragraphs(in text: String) -> [String] {
        var result: [String] = []
        var lines: [String] = []
        for line in text.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !lines.isEmpty {
                    result.append(lines.joined(separator: "\n"))
                    lines = []
                }
            } else {
                lines.append(line)
            }
        }
        if !lines.isEmpty {
            result.append(lines.joined(separator: "\n"))
        }
        return result
    }

    /// Contiguous pieces that together reproduce the paragraph exactly.
    private static func sentences(in paragraph: String) -> [String] {
        let characters = Array(paragraph)
        var result: [String] = []
        var current = ""
        for (index, character) in characters.enumerated() {
            current.append(character)
            let nextIsBoundary = index + 1 == characters.count || characters[index + 1].isWhitespace
            let isTerminal = "。！？!?".contains(character) || (character == "." && nextIsBoundary)
            if isTerminal {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    private static func chunks(of text: String, limit: Int) -> [String] {
        guard text.count > limit else { return [text] }
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[start..<end]))
            start = end
        }
        return result
    }

    private static func appendTrimmed(_ text: String, to sections: inout [String]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            sections.append(trimmed)
        }
    }
}

public enum QuizQuestionDeduplicationError: Error, Equatable, Sendable {
    /// Fewer unique questions than the minimum; the caller shows no partial quiz.
    case insufficient(generated: Int)
}

/// Merges quiz batches generated per section into one quiz.
public enum QuizQuestionDeduplicator {
    public static func merge(
        _ batches: [[QuizQuestion]],
        targetCount: Int
    ) -> Result<[QuizQuestion], QuizQuestionDeduplicationError> {
        var seen = Set<String>()
        var unique: [QuizQuestion] = []
        for question in batches.joined() where seen.insert(normalizedKey(question.question)).inserted {
            unique.append(question)
        }

        switch QuizQuestionCount.outcome(target: targetCount, generated: unique.count) {
        case .insufficient:
            return .failure(.insufficient(generated: unique.count))
        case .accept(let count):
            return .success(Array(unique.prefix(count)))
        }
    }

    private static func normalizedKey(_ question: String) -> String {
        question
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }
}
