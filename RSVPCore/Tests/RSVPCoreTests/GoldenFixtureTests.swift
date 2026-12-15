import Foundation
import Testing
@testable import RSVPCore

/// Swift string equality uses canonical equivalence; compare Unicode scalars so a
/// chunk boundary inside a decomposed character cannot pass unnoticed.
private func scalars(_ strings: [String]) -> [[UInt32]] {
    strings.map { $0.unicodeScalars.map(\.value) }
}

/// Golden fixtures. Every fixture is platform-neutral and must match on every
/// platform. The url/markdown/timing/quiz records were captured from the legacy
/// reader; the chunking record is the expected output of BudouXChunker.
enum Fixtures {
    static func load(_ path: String) throws -> Any {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: "json"))
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    static func cases(_ path: String) throws -> [[String: Any]] {
        try #require(load(path) as? [[String: Any]])
    }
}

@Suite("Neutral golden fixtures")
struct NeutralGoldenFixtureTests {
    @Test func urlRemovalMatchesLegacy() throws {
        let cases = try Fixtures.cases("neutral/url-removal")
        #expect(!cases.isEmpty)
        for item in cases {
            let input = try #require(item["input"] as? String)
            let expected = try #require(item["output"] as? String)
            #expect(TextCleaner.removingURLs(from: input) == expected, "input: \(input)")
        }
    }

    @Test func markdownRemovalMatchesLegacy() throws {
        let cases = try Fixtures.cases("neutral/markdown-removal")
        #expect(!cases.isEmpty)
        for item in cases {
            let input = try #require(item["input"] as? String)
            let expected = try #require(item["output"] as? String)
            #expect(TextCleaner.removingMarkdownSyntax(from: input) == expected, "input: \(input)")
        }
    }

    @Test func timingMatchesLegacy() throws {
        let cases = try Fixtures.cases("neutral/timing")
        #expect(!cases.isEmpty)
        for item in cases {
            let token = try #require(item["token"] as? String)
            let wordsPerMinute = try #require(item["wordsPerMinute"] as? Int)
            let expected = try #require(item["seconds"] as? Double)
            let actual = ReadingTiming.displayDuration(for: token, wordsPerMinute: wordsPerMinute)
            #expect(abs(actual - expected) < 1e-9, "token: \(token) wpm: \(wordsPerMinute)")
        }
    }

    @Test func budouxChunkingMatchesFixture() throws {
        let cases = try Fixtures.cases("neutral/chunking-budoux")
        #expect(!cases.isEmpty)
        let chunker = try BudouXChunker()
        for item in cases {
            let input = try #require(item["input"] as? String)
            let expected = try #require(item["chunks"] as? [String])
            let actual = chunker.chunks(for: input)
            #expect(scalars(actual) == scalars(expected), "input: \(input)")
            #expect(actual == expected, "input: \(input)")
        }
    }

    @Test func quizDecodingMatchesLegacy() throws {
        let cases = try Fixtures.cases("neutral/quiz-decoding")
        #expect(!cases.isEmpty)
        for item in cases {
            let input = try #require(item["input"] as? String)
            if let expectedQuiz = item["quiz"] {
                let quiz = try Quiz.decode(input)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let actual = try JSONSerialization.jsonObject(with: encoder.encode(quiz))
                #expect(NSDictionary(dictionary: actual as? [String: Any] ?? [:])
                    .isEqual(to: expectedQuiz as? [String: Any] ?? ["missing": true]), "input: \(input)")
            } else {
                let expectedError = try #require(item["error"] as? String)
                do {
                    _ = try Quiz.decode(input)
                    Issue.record("expected \(expectedError) for input: \(input)")
                } catch {
                    #expect("\(error)" == expectedError, "input: \(input)")
                }
            }
        }
    }
}
