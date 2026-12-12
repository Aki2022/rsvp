import Foundation
import NaturalLanguage

/// Splits text into reading chunks with Apple NaturalLanguage. OS-dependent layer:
/// NLTagger output can change between macOS versions, so
/// Fixtures/os/tokenize-macos27.json is a per-OS regression record.
public struct NaturalLanguageChunker: Sendable {
    static let maximumChunkLength = 32
    static let maximumJapanesePhraseLength = 12

    static let japaneseAuxiliaryTokens: Set<String> = [
        "だ", "です", "でし", "でした", "でしょう", "だろう",
        "ます", "まし", "ました", "ましょう", "ません",
        "た", "ない", "なかっ", "なく", "たい", "たかっ",
        "らしい", "そう", "よう", "べき", "ず", "ぬ", "ん",
    ]

    struct Token {
        var text: String
        var lexicalClass: NLTag?
    }

    public init() {}

    /// Chunks for reading, after URL removal.
    public func chunks(for source: String) -> [String] {
        let text = TextCleaner.removingURLs(from: source)
        guard !text.isEmpty else { return [] }

        let japaneseText = Self.isJapaneseText(text)
        let tagger = japaneseText ? NLTagger(tagSchemes: [.lexicalClass]) : nil
        tagger?.string = text
        if japaneseText {
            tagger?.setLanguage(.japanese, range: text.startIndex..<text.endIndex)
        }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text

        let sourceNSString = text as NSString
        var tokens: [Token] = []
        var previousEnd = 0

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let tokenRange = NSRange(range, in: text)

            if tokenRange.location > previousEnd {
                let gapRange = NSRange(location: previousEnd, length: tokenRange.location - previousEnd)
                let gap = sourceNSString.substring(with: gapRange).trimmingCharacters(in: .whitespacesAndNewlines)
                if !gap.isEmpty {
                    if tokens.isEmpty {
                        tokens.append(Token(text: gap, lexicalClass: nil))
                    } else {
                        tokens[tokens.count - 1].text += gap
                    }
                }
            }

            let token = sourceNSString.substring(with: tokenRange)
            let lexicalClass = tagger?.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass).0
            if Self.isPunctuationOnly(token), !tokens.isEmpty {
                tokens[tokens.count - 1].text += token
            } else {
                tokens.append(Token(text: token, lexicalClass: lexicalClass))
            }
            previousEnd = NSMaxRange(tokenRange)
            return true
        }

        if previousEnd < sourceNSString.length {
            let tailRange = NSRange(location: previousEnd, length: sourceNSString.length - previousEnd)
            let tail = sourceNSString.substring(with: tailRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                if tokens.isEmpty {
                    tokens.append(Token(text: tail, lexicalClass: nil))
                } else {
                    tokens[tokens.count - 1].text += tail
                }
            }
        }

        let nonemptyTokens = tokens.filter { !$0.text.isEmpty }
        let readableTokens: [String]
        if nonemptyTokens.isEmpty {
            readableTokens = text.map(String.init)
        } else if japaneseText {
            readableTokens = Self.groupJapaneseTokens(nonemptyTokens).map(\.text)
        } else {
            readableTokens = nonemptyTokens.map(\.text)
        }

        return readableTokens.flatMap(Self.splitLongChunk)
    }

    static func splitLongChunk(_ token: String) -> [String] {
        let characters = Array(token)
        guard characters.count > maximumChunkLength else { return [token] }

        return stride(from: 0, to: characters.count, by: maximumChunkLength).map { start in
            let end = min(start + maximumChunkLength, characters.count)
            return String(characters[start..<end])
        }
    }

    static func isPunctuationOnly(_ token: String) -> Bool {
        !token.isEmpty && token.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) }
    }

    static func isJapaneseText(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage == .japanese
    }

    static func shouldJoinJapaneseToken(_ token: Token, to previous: Token) -> Bool {
        let boundaryPunctuation = CharacterSet(charactersIn: ".!?。！？,;:、，；：")
        guard previous.text.rangeOfCharacter(from: boundaryPunctuation) == nil else {
            return false
        }

        if token.lexicalClass == .particle || japaneseAuxiliaryTokens.contains(token.text) {
            return true
        }

        let combinedLength = previous.text.count + token.text.count
        if previous.lexicalClass == .noun,
           token.lexicalClass == .noun,
           combinedLength <= maximumJapanesePhraseLength {
            return true
        }

        let followsVerbConnector = previous.text.hasSuffix("て") || previous.text.hasSuffix("で")
        return followsVerbConnector && token.lexicalClass == .verb
    }

    static func groupJapaneseTokens(_ tokens: [Token]) -> [Token] {
        var grouped: [Token] = []

        for token in tokens {
            guard let previous = grouped.last, shouldJoinJapaneseToken(token, to: previous) else {
                grouped.append(token)
                continue
            }

            grouped[grouped.count - 1].text += token.text
            grouped[grouped.count - 1].lexicalClass = token.lexicalClass
        }

        return grouped
    }
}
