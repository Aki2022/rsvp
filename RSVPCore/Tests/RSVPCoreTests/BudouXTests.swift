import CryptoKit
import Foundation
import Testing
@testable import RSVPCore

/// Swift strings compare by canonical equivalence ("か\u{3099}" == "が"), which
/// would hide a chunk boundary placed inside a decomposed character. Compare
/// Unicode scalars instead.
private func scalars(_ strings: [String]) -> [[UInt32]] {
    strings.map { $0.unicodeScalars.map(\.value) }
}

private func scalars(_ string: String) -> [UInt32] {
    string.unicodeScalars.map(\.value)
}

/// Expected values transcribed from google/budoux tests (see the fixture's
/// `source`); the upstream code itself was not executed.
@Suite("BudouX parser")
struct BudouXParserTests {
    static func fixture() throws -> [String: Any] {
        try #require(Fixtures.load("neutral/budoux-ja") as? [String: Any])
    }

    @Test func customModelCasesMatchUpstreamTests() throws {
        let cases = try #require(Self.fixture()["custom_model_cases"] as? [[String: Any]])
        #expect(cases.count >= 20)
        for item in cases {
            let model = try #require(item["model"] as? [String: [String: Int]])
            let input = try #require(item["input"] as? String)
            let expected = try #require(item["chunks"] as? [String])
            let actual = BudouXParser(model: model).parse(input)
            #expect(scalars(actual) == scalars(expected), "input scalars: \(scalars(input))")
        }
    }

    @Test func boundariesCountUnicodeScalarsAndSkipZeroWidthSpace() {
        let parser = BudouXParser(model: ["UW4": ["d": 1000, "e": 1000], "UW2": ["c": -2000]])
        #expect(parser.boundaries(in: "abc\u{200B}def") == [4])
    }

    /// One entry per feature pins each window position and the doubled score:
    /// with a single score s, the boundary score is -s + 2s > 0 only where the key
    /// matches. In "abcdef" a boundary at i sits before chars[i]. The upstream
    /// quality data alone left a dropped factor of 2 on TW2 undetected.
    struct FeatureCase: Sendable, CustomTestStringConvertible {
        let feature: String
        let key: String
        let expected: [Int]
        var testDescription: String { "\(feature) \(key)" }
    }

    static let featureCases: [FeatureCase] = [
        FeatureCase(feature: "UW1", key: "a", expected: [3]),
        FeatureCase(feature: "UW2", key: "a", expected: [2]),
        FeatureCase(feature: "UW3", key: "a", expected: [1]),
        FeatureCase(feature: "UW4", key: "b", expected: [1]),
        FeatureCase(feature: "UW5", key: "c", expected: [1]),
        FeatureCase(feature: "UW6", key: "d", expected: [1]),
        FeatureCase(feature: "BW1", key: "ab", expected: [2]),
        FeatureCase(feature: "BW2", key: "ab", expected: [1]),
        FeatureCase(feature: "BW3", key: "bc", expected: [1]),
        FeatureCase(feature: "TW1", key: "abc", expected: [3]),
        FeatureCase(feature: "TW2", key: "abc", expected: [2]),
        FeatureCase(feature: "TW3", key: "abc", expected: [1]),
        FeatureCase(feature: "TW4", key: "bcd", expected: [1]),
        FeatureCase(feature: "UW6", key: "f", expected: [3]),
        FeatureCase(feature: "TW4", key: "def", expected: [3]),
    ]

    @Test(arguments: featureCases)
    func eachFeatureWindow(_ item: FeatureCase) {
        let parser = BudouXParser(model: [item.feature: [item.key: 100]])
        #expect(parser.boundaries(in: "abcdef") == item.expected)
    }

    @Test func modelIsCopiedAtInit() {
        var raw: BudouXParser.Model = ["UW4": ["a": 10000]]
        let parser = BudouXParser(model: raw)
        raw["UW4"]?["a"] = -10000
        #expect(parser.boundaries(in: "abcdeabcd") == [5])
    }

    @Test func japaneseModelMatchesUpstreamTest() throws {
        let parser = try BudouXParser.japanese()
        let cases = try #require(Self.fixture()["japanese_model_cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let input = try #require(item["input"] as? String)
            let expected = try #require(item["chunks"] as? [String])
            #expect(scalars(parser.parse(input)) == scalars(expected))
        }
    }

    /// tests/quality/ja.tsv from upstream, verbatim: each sentence split by U+2581.
    @Test func japaneseModelPassesUpstreamQualityData() throws {
        let parser = try BudouXParser.japanese()
        let url = try #require(Bundle.module.url(forResource: "Fixtures/neutral/budoux-ja-quality", withExtension: "tsv"))
        let lines = try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        #expect(lines.count >= 60)
        for line in lines {
            let sentence = try #require(line.split(separator: "\t").last.map(String.init))
            let expected = sentence.components(separatedBy: "\u{2581}")
            let actual = parser.parse(expected.joined())
            #expect(scalars(actual) == scalars(expected), "\(sentence)")
        }
    }

    @Test func decomposedTextNeverStartsAPhraseWithAMark() throws {
        let parser = try BudouXParser.japanese()
        let sentence = "今日はとても良い天気です。".decomposedStringWithCanonicalMapping
        let phrases = parser.parse(sentence)
        #expect(scalars(phrases.joined()) == scalars(sentence))
        for phrase in phrases {
            let first = try #require(phrase.unicodeScalars.first)
            #expect(![.nonspacingMark, .spacingMark, .enclosingMark].contains(first.properties.generalCategory))
        }
    }

    @Test func bundledModelIsTheRecordedUpstreamModel() throws {
        let source = try #require(Self.fixture()["source"] as? [String: Any])
        let expected = try #require(source["model_sha256"] as? String)
        let data = try Data(contentsOf: BudouXParser.japaneseModelURL())
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(actual == expected)
    }

    @Test func licenseIsBundledWithTheModel() throws {
        let modelURL = try BudouXParser.japaneseModelURL()
        let license = try String(contentsOf: modelURL.deletingLastPathComponent().appendingPathComponent("LICENSE"), encoding: .utf8)
        #expect(license.contains("Apache License"))
        #expect(license.contains("Version 2.0"))
    }
}

@Suite("BudouX chunker")
struct BudouXChunkerTests {
    @Test func removesURLsAndSplitsOnWhitespaceBeforeParsing() throws {
        let chunker = try BudouXChunker()
        let chunks = chunker.chunks(for: "詳細は https://example.com を見てください。\n今日は良い天気です。")
        #expect(!chunks.contains { $0.contains("http") })
        #expect(!chunks.contains { $0.contains(where: \.isWhitespace) })
        #expect(chunks.joined() == "詳細はを見てください。今日は良い天気です。")
        #expect(chunks.count > 2)
    }

    @Test func emptyAndWhitespaceOnlyInputGiveNoChunks() throws {
        let chunker = try BudouXChunker()
        #expect(chunker.chunks(for: "").isEmpty)
        #expect(chunker.chunks(for: " \n\t ").isEmpty)
    }

    @Test func unbrokenTokenLongerThanMaximumSplitsIntoBoundedChunks() throws {
        let chunker = try BudouXChunker()
        let token = "Antidisestablishmentarianismisaverylongwordthatkeepsgoingonandon"
        #expect(token.count > BudouXChunker.maximumChunkLength)
        let chunks = chunker.chunks(for: token + " end.")
        #expect(chunks.allSatisfy { $0.count <= BudouXChunker.maximumChunkLength })
        #expect(chunks.allSatisfy { !$0.isEmpty })
        #expect(scalars(chunks.joined()) == scalars(token + "end."))
        #expect(chunks.count >= 3)
    }
}
